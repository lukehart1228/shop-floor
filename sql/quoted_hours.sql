-- =====================================================================
-- quoted_hours.sql — each job's quoted hours, from its zip (21 Dec 2026)
-- HOW TO USE: paste this whole file into a NEW, empty query in the
-- Supabase SQL Editor and click Run. Run order 74. Safe to run twice.
-- Registers itself: one paste, no need to run install_log.sql after it.
-- The last result is the PASS/FAIL table: every row should say PASS.
--
-- WHAT IT DOES (design: the Backlog's Quoted hours from the PCS;
-- the file's format: QUOTED_HOURS.md v2, given to the Outputs project)
-- A job's zip may carry Files/Other/Quoted hours.json: the hours quoted
-- on the job's PCS, per unit, by the PCS's six departments. Until now
-- Project Handoff only filed it. Now it also saves it here.
--   quoted_hours          one row per version of a job's hours
--   quoted_hours_lines    its lines, one per PCS item, per unit
--   quoted_hours_save()   Project Handoff, after a drop. The same hours
--                         again are kept once; changed hours are a new
--                         version. Nothing is overwritten or deleted.
--   v_quoted_hours        every line of each job's newest hours, times
--                         its quantity
--   v_quoted_hours_jobs   one row per job: its hours by department, the
--                         first quote's total, how many versions
-- NEWEST = the version from the zip made last (made_at), so dropping an
-- older zip again never brings old hours back. The first one is kept as
-- the original quote.
-- A line's quantity is qty_work_order (the PCS's units, not pieces
-- built). A delivery line has no sheet, so it takes the quantity
-- ordered, or quoted. A line whose quantity isn't clear counts no hours
-- and is named in lines_without_quantity.
-- WHO: managers read; only a login let in to drop zips saves, through
-- the function. No supervisor, look-up or machine login sees any of it.
-- Estimates only: no rates, costs or prices, and nobody's time.
-- To look (live or test):  select * from v_quoted_hours_jobs;
-- Nothing existing changes, and nothing on the floor reads it.
-- =====================================================================

do $$ begin
  if to_regprocedure('public.sql_file_register(text,numeric,text,text,text[])') is not null then
    perform sql_file_register('quoted_hours.sql', 74, 'quoted_hours_save', 'check_quoted_hours', '{}');
  end if;
  if to_regprocedure('public.sql_file_start(text,text[])') is not null then perform sql_file_start('quoted_hours.sql', '{}'); end if;
end $$;

do $$ begin
  if to_regclass('public.parked_files') is null or to_regprocedure('public.lab_allowed()') is null
     or to_regprocedure('public.has_profile()') is null or to_regprocedure('public.zip_bendtech_kind(text)') is null then
    raise exception 'Run the earlier files first (up to dragon_parts.sql). This file builds on them.';
  end if;
end $$;


-- ---------------------------------------------------------------------
-- 1. What's kept
-- ---------------------------------------------------------------------
create table if not exists quoted_hours (
  id           uuid        primary key default gen_random_uuid(),
  project_id   text        not null check (project_id ~ '^(PROJ|TEST)-[0-9]{5}$'),
  drop_id      uuid        not null references zip_drops(id),      -- the zip that first brought these hours
  made_at      timestamptz not null,                                -- when that zip was made
  last_made_at timestamptz not null,                                -- the latest zip that carried the same hours
  source       text        check (length(source) <= 200),           -- the PCS's file name
  fingerprint  text        not null,                                -- of the lines, so the same hours are kept once
  saved_by     uuid        not null,
  saved_by_name text       not null,
  saved_at     timestamptz not null default now(),
  check (last_made_at >= made_at)
);
create index if not exists quoted_hours_job_idx on quoted_hours (project_id, last_made_at desc);

create table if not exists quoted_hours_lines (
  hours_id       uuid not null references quoted_hours(id),
  n              int  not null check (n between 1 and 300),
  pcs_item       text not null check (length(pcs_item) between 1 and 80),
  item_codes     text[] not null default '{}',                      -- the work order sheets' item codes it covers
  lane           text check (length(lane) <= 80),
  category       text check (length(category) <= 80),
  qty_work_order numeric check (qty_work_order >= 0),
  qty_quoted     numeric check (qty_quoted >= 0),
  qty_ordered    numeric check (qty_ordered >= 0),
  -- per unit, as the PCS has them; empty = blank or an error there
  wood           numeric check (wood >= 0),
  caseworks      numeric check (caseworks >= 0),
  metal          numeric check (metal >= 0),
  finish         numeric check (finish >= 0),
  assembly       numeric check (assembly >= 0),
  delivery       numeric check (delivery >= 0),
  total_per_unit numeric check (total_per_unit >= 0),               -- the PCS's own total
  primary key (hours_id, n)
);

do $$
declare t text;
begin
  foreach t in array array['quoted_hours', 'quoted_hours_lines'] loop
    execute format('alter table %I enable row level security', t);
    execute format('drop policy if exists %I on %I', t || '_read', t);
    execute format('create policy %I on %I for select to authenticated using ((select is_manager()))', t || '_read', t);
    execute format('drop policy if exists profile_first on %I', t);
    execute format('create policy profile_first on %I as restrictive for select to authenticated using ((select has_profile()))', t);
    execute format('revoke all on %I from anon, authenticated', t);
    execute format('grant select on %I to authenticated', t);
  end loop;
end $$;


-- ---------------------------------------------------------------------
-- 2. Reading the file: its lines, tidied, or the reason it can't be read
-- ---------------------------------------------------------------------
-- a number in the file: null stays null; text, a minus or a silly size is refused
create or replace function quoted_hours_num(p jsonb, p_what text) returns numeric
language plpgsql immutable set search_path = public as $$
declare v numeric;
begin
  if p is null or jsonb_typeof(p) = 'null' then return null; end if;
  if jsonb_typeof(p) <> 'number' then raise exception '% should be a number', p_what; end if;
  v := (p #>> '{}')::numeric;
  if v < 0 or v > 100000 then raise exception '% should be 0 or more, and at most 100000', p_what; end if;
  return v;
end $$;
revoke all on function quoted_hours_num(jsonb, text) from public, anon, authenticated;

create or replace function quoted_hours_read(p_file jsonb, p_project text) returns jsonb
language plpgsql immutable set search_path = public as $$
declare l jsonb; h jsonb; c jsonb; out jsonb := '[]'; one jsonb; k int := 0; at text; d text; q text;
begin
  if jsonb_typeof(p_file) is distinct from 'object' or p_file ->> 'kind' is distinct from 'shop-floor-quoted-hours' then
    raise exception 'it isn''t a quoted hours file (its kind isn''t shop-floor-quoted-hours)';
  end if;
  if p_file -> 'format' is distinct from '1'::jsonb then
    raise exception 'it says format %, and this reads format 1', coalesce(p_file ->> 'format', 'nothing');
  end if;
  if p_file ->> 'project_id' is distinct from p_project then
    raise exception 'it is for %, and the zip is for %', coalesce(p_file ->> 'project_id', 'no job'), p_project;
  end if;
  if p_file ? 'source' and jsonb_typeof(p_file -> 'source') not in ('string', 'null') then raise exception 'its source should be the PCS''s file name'; end if;
  if jsonb_typeof(p_file -> 'lines') is distinct from 'array' or jsonb_array_length(p_file -> 'lines') = 0 then raise exception 'it has no lines'; end if;
  if jsonb_array_length(p_file -> 'lines') > 300 then raise exception 'it has more than 300 lines'; end if;

  for l in select * from jsonb_array_elements(p_file -> 'lines') loop
    k := k + 1; at := 'line ' || k;
    if jsonb_typeof(l) <> 'object' then raise exception '% isn''t an object', at; end if;
    if jsonb_typeof(l -> 'pcs_item') is distinct from 'string' or length(btrim(l ->> 'pcs_item')) not between 1 and 80 then
      raise exception '% has no pcs_item', at;
    end if;
    at := at || ' (' || btrim(l ->> 'pcs_item') || ')';
    if l ? 'item_codes' and jsonb_typeof(l -> 'item_codes') not in ('array', 'null') then raise exception '%''s item_codes should be a list', at; end if;
    if jsonb_typeof(l -> 'item_codes') = 'array' then
      if jsonb_array_length(l -> 'item_codes') > 200 then raise exception '% has more than 200 item codes', at; end if;
      for c in select * from jsonb_array_elements(l -> 'item_codes') loop
        if jsonb_typeof(c) <> 'string' or length(btrim(c #>> '{}')) not between 1 and 80 then raise exception '%''s item_codes should be words', at; end if;
      end loop;
    end if;
    foreach q in array array['lane', 'category'] loop
      if l ? q and jsonb_typeof(l -> q) not in ('string', 'null') then raise exception '%''s % should be words', at, q; end if;
      if length(btrim(coalesce(l ->> q, ''))) > 80 then raise exception '%''s % is over 80 letters', at, q; end if;
    end loop;
    h := l -> 'hours_per_unit';
    if jsonb_typeof(h) is distinct from 'object' then raise exception '% has no hours_per_unit', at; end if;
    one := jsonb_build_object('pcs_item', btrim(l ->> 'pcs_item'),
      'item_codes', coalesce((select jsonb_agg(distinct btrim(x)) from jsonb_array_elements_text(case when jsonb_typeof(l -> 'item_codes') = 'array' then l -> 'item_codes' else '[]' end) x), '[]'),
      'lane', nullif(btrim(coalesce(l ->> 'lane', '')), ''), 'category', nullif(btrim(coalesce(l ->> 'category', '')), ''));
    foreach q in array array['qty_work_order', 'qty_quoted', 'qty_ordered', 'total_per_unit'] loop
      one := one || jsonb_build_object(q, quoted_hours_num(l -> q, at || '''s ' || q));
    end loop;
    foreach d in array array['wood', 'caseworks', 'metal', 'finish', 'assembly', 'delivery'] loop
      if not h ? d then raise exception '% has no % hours (0 when there are none)', at, d; end if;
      one := one || jsonb_build_object(d, quoted_hours_num(h -> d, at || '''s ' || d || ' hours'));
    end loop;
    out := out || jsonb_build_array(one);
  end loop;
  return out;
end $$;
revoke all on function quoted_hours_read(jsonb, text) from public, anon, authenticated;

-- a line's quantity: the work order's units; a line with no sheet and only delivery hours takes the PCS's ordered, or quoted
create or replace function quoted_hours_qty(p_work_order numeric, p_ordered numeric, p_quoted numeric, p_codes text[], p_shop_hours numeric) returns numeric
language sql immutable set search_path = public as $$
  select case when p_work_order is not null then p_work_order
              when coalesce(cardinality(p_codes), 0) = 0 and p_shop_hours = 0 then coalesce(p_ordered, p_quoted) end;
$$;
revoke all on function quoted_hours_qty(numeric, numeric, numeric, text[], numeric) from public, anon;
grant execute on function quoted_hours_qty(numeric, numeric, numeric, text[], numeric) to authenticated;    -- the views run as the login


-- ---------------------------------------------------------------------
-- 3. Looking at them (managers; the tables' own rules decide)
-- ---------------------------------------------------------------------
create or replace view v_quoted_hours with (security_invoker = true) as
with ranked as (
  select h.*, row_number() over (partition by project_id order by last_made_at desc, saved_at desc, id) as r from quoted_hours h
)
select h.project_id, l.n as line, l.pcs_item, l.item_codes, l.lane, l.category, l.qty_work_order, l.qty_quoted, l.qty_ordered, q.qty,
       l.wood, l.caseworks, l.metal, l.finish, l.assembly, l.delivery, l.total_per_unit,
       q.qty * coalesce(l.wood, 0) as wood_hours, q.qty * coalesce(l.caseworks, 0) as caseworks_hours, q.qty * coalesce(l.metal, 0) as metal_hours,
       q.qty * coalesce(l.finish, 0) as finish_hours, q.qty * coalesce(l.assembly, 0) as assembly_hours, q.qty * coalesce(l.delivery, 0) as delivery_hours,
       q.qty * s.per_unit as total_hours,
       (l.total_per_unit is not null and abs(l.total_per_unit - s.per_unit) > 0.01) as total_disagrees,
       h.id as hours_id, h.source, h.made_at, h.saved_at
  from ranked h
  join quoted_hours_lines l on l.hours_id = h.id
  cross join lateral (select coalesce(l.wood, 0) + coalesce(l.caseworks, 0) + coalesce(l.metal, 0) + coalesce(l.finish, 0) + coalesce(l.assembly, 0) as shop,
                             coalesce(l.wood, 0) + coalesce(l.caseworks, 0) + coalesce(l.metal, 0) + coalesce(l.finish, 0) + coalesce(l.assembly, 0) + coalesce(l.delivery, 0) as per_unit) s
  cross join lateral (select quoted_hours_qty(l.qty_work_order, l.qty_ordered, l.qty_quoted, l.item_codes, s.shop) as qty) q
 where h.r = 1;

create or replace view v_quoted_hours_jobs with (security_invoker = true) as
with first_one as (
  select distinct on (project_id) project_id, id from quoted_hours order by project_id, made_at, saved_at, id
), first_total as (
  select f.project_id,
         sum(quoted_hours_qty(l.qty_work_order, l.qty_ordered, l.qty_quoted, l.item_codes,
               coalesce(l.wood, 0) + coalesce(l.caseworks, 0) + coalesce(l.metal, 0) + coalesce(l.finish, 0) + coalesce(l.assembly, 0))
             * (coalesce(l.wood, 0) + coalesce(l.caseworks, 0) + coalesce(l.metal, 0) + coalesce(l.finish, 0) + coalesce(l.assembly, 0) + coalesce(l.delivery, 0))) as hours
    from first_one f join quoted_hours_lines l on l.hours_id = f.id group by f.project_id
)
select v.project_id,
       (select j.name from jobs j where j.project_id = v.project_id order by (j.monday_item_id is not null) desc, j.created_at limit 1) as job_name,
       round(sum(v.total_hours), 2) as total_hours,
       round(sum(v.wood_hours), 2) as wood, round(sum(v.caseworks_hours), 2) as caseworks, round(sum(v.metal_hours), 2) as metal,
       round(sum(v.finish_hours), 2) as finish, round(sum(v.assembly_hours), 2) as assembly, round(sum(v.delivery_hours), 2) as delivery,
       round((select f.hours from first_total f where f.project_id = v.project_id), 2) as first_quote_hours,
       (select count(*) from quoted_hours h where h.project_id = v.project_id)::int as versions,
       count(*)::int as lines,
       string_agg(v.pcs_item, ', ' order by v.line) filter (where v.qty is null) as lines_without_quantity,
       max(v.source) as source, max(v.made_at) as zip_made, max(v.saved_at) as saved
  from v_quoted_hours v
 group by v.project_id;

revoke all on v_quoted_hours, v_quoted_hours_jobs from anon, authenticated;
grant select on v_quoted_hours, v_quoted_hours_jobs to authenticated;


-- ---------------------------------------------------------------------
-- 4. Saving them: Project Handoff, after a drop
-- ---------------------------------------------------------------------
-- p_drop is the drop just made: its job and the time its zip was made come from the database's own record of it, and the
-- zip must have carried the file. Dropped again, or in a later zip with the same hours, they're kept once.
create or replace function quoted_hours_save(p_drop uuid, p_file jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare d zip_drops; v_lines jsonb; v_fp text; v_new quoted_hours; v_last quoted_hours; v_id uuid; v_had int; v_state text; r record;
begin
  if not lab_allowed() then raise exception 'Only a login let in to drop zips can save quoted hours.' using errcode = 'insufficient_privilege'; end if;
  select * into d from zip_drops where id = p_drop and dropped_by = auth.uid();
  if d.id is null then raise exception 'There''s no such drop of yours.'; end if;
  if d.project_id is null then raise exception 'A library-only zip has no quoted hours.'; end if;
  if not exists (select 1 from parked_files f where f.drop_id = d.id and f.zip_path = 'Files/Other/Quoted hours.json') then
    raise exception 'That zip had no Files/Other/Quoted hours.json.';
  end if;
  begin v_lines := quoted_hours_read(p_file, d.project_id);
  exception when others then raise exception 'The quoted hours can''t be read: %.', sqlerrm; end;
  v_fp := md5(v_lines::text);
  perform pg_advisory_xact_lock(hashtext('quoted_hours ' || d.project_id));
  select count(*) into v_had from quoted_hours where project_id = d.project_id;
  select * into v_last from quoted_hours where project_id = d.project_id order by last_made_at desc, saved_at desc, id limit 1;

  -- the same hours, from a zip made while they stood: kept already
  select * into v_new from quoted_hours where project_id = d.project_id and fingerprint = v_fp and d.made_at between made_at and last_made_at limit 1;
  if v_new.id is not null then
    v_id := v_new.id; v_state := 'already';
  elsif v_last.id is not null and v_last.fingerprint = v_fp and d.made_at > v_last.last_made_at then
    update quoted_hours set last_made_at = d.made_at where id = v_last.id;        -- a later zip, the same hours
    v_id := v_last.id; v_state := 'already';
  else
    insert into quoted_hours (project_id, drop_id, made_at, last_made_at, source, fingerprint, saved_by, saved_by_name)
    values (d.project_id, d.id, d.made_at, d.made_at, left(nullif(btrim(coalesce(p_file ->> 'source', '')), ''), 200), v_fp, auth.uid(), coalesce(my_name(), 'A manager'))
    returning id into v_id;
    insert into quoted_hours_lines (hours_id, n, pcs_item, item_codes, lane, category, qty_work_order, qty_quoted, qty_ordered,
                                    wood, caseworks, metal, finish, assembly, delivery, total_per_unit)
    select v_id, x.n, x.l ->> 'pcs_item', array(select jsonb_array_elements_text(x.l -> 'item_codes')), x.l ->> 'lane', x.l ->> 'category',
           (x.l ->> 'qty_work_order')::numeric, (x.l ->> 'qty_quoted')::numeric, (x.l ->> 'qty_ordered')::numeric,
           (x.l ->> 'wood')::numeric, (x.l ->> 'caseworks')::numeric, (x.l ->> 'metal')::numeric, (x.l ->> 'finish')::numeric,
           (x.l ->> 'assembly')::numeric, (x.l ->> 'delivery')::numeric, (x.l ->> 'total_per_unit')::numeric
      from jsonb_array_elements(v_lines) with ordinality as x(l, n);
    v_state := case when v_had = 0 then 'first' when d.made_at >= v_last.last_made_at then 'changed' else 'older' end;
  end if;
  select j.total_hours, j.first_quote_hours, j.versions into r from v_quoted_hours_jobs j where j.project_id = d.project_id;
  return jsonb_build_object('ok', true, 'state', v_state, 'id', v_id, 'lines', jsonb_array_length(v_lines),
    'total_hours', r.total_hours, 'first_quote_hours', r.first_quote_hours, 'versions', r.versions);
end $$;
revoke all on function quoted_hours_save(uuid, jsonb) from public, anon;
grant execute on function quoted_hours_save(uuid, jsonb) to authenticated;


-- ---------------------------------------------------------------------
-- 5. The check (makes its own logins, drops and hours, and undoes them)
-- ---------------------------------------------------------------------
create or replace function check_quoted_hours()
returns table (step int, check_name text, result text, if_it_failed text)
language plpgsql set search_path = public as $$   -- not security definer: it switches role to test as a login
declare
  res jsonb := '[]'; ok boolean; msg text; n int; v jsonb; r record; t record;
  lab uuid := '00000000-0000-4000-8000-00000000c741'; mgr uuid := '00000000-0000-4000-8000-00000000c742'; sup uuid := '00000000-0000-4000-8000-00000000c743';
  f1 jsonb; f2 jsonb; d1 uuid; d2 uuid; d3 uuid; d4 uuid; as_lab text; as_mgr text; as_sup text;
  job text := 'PROJ-99974'; path text := 'Files/Other/Quoted hours.json';
begin
  -- ---- 1. the walls ----------------------------------------------------------
  select count(*) into n from information_schema.role_table_grants
   where table_schema = 'public' and table_name in ('quoted_hours', 'quoted_hours_lines', 'v_quoted_hours', 'v_quoted_hours_jobs')
     and (grantee = 'anon' or (grantee = 'authenticated' and privilege_type <> 'SELECT'));
  ok := n = 0 and (select bool_and(relrowsecurity) from pg_class where oid in ('public.quoted_hours'::regclass, 'public.quoted_hours_lines'::regclass))
    and (select count(*) from pg_policies where schemaname = 'public' and tablename in ('quoted_hours', 'quoted_hours_lines') and policyname = 'profile_first' and permissive = 'RESTRICTIVE') = 2
    and (select bool_and('security_invoker=true' = any (coalesce(reloptions, '{}'))) from pg_class where oid in ('public.v_quoted_hours'::regclass, 'public.v_quoted_hours_jobs'::regclass));
  res := res || check_row(1, 'The hours tables have their security rules on, and no login writes to them directly', ok, 'A rule is off, or a login can write. Run quoted_hours.sql again.');
  ok := not has_function_privilege('anon', 'public.quoted_hours_save(uuid,jsonb)', 'execute') and has_function_privilege('authenticated', 'public.quoted_hours_save(uuid,jsonb)', 'execute')
    and not has_function_privilege('authenticated', 'public.quoted_hours_read(jsonb,text)', 'execute');
  res := res || check_row(2, 'Saving needs a login', ok, 'A function''s permissions are wrong. Run quoted_hours.sql again.');

  begin   -- everything below is undone at the end
    insert into auth.users (id, email) values (lab, 'check-hours-lab@example.com'), (mgr, 'check-hours-mgr@example.com'), (sup, 'check-hours-sup@example.com');
    insert into profiles (id, full_name, role, departments) values (lab, 'Hours check (drops zips)', 'manager', '{}'), (mgr, 'Hours check (manager)', 'manager', '{}'),
      (sup, 'Hours check (supervisor)', 'supervisor', '{milling}');
    insert into lab_users (user_id) values (lab);
    as_lab := json_build_object('sub', lab, 'role', 'authenticated')::text; as_mgr := json_build_object('sub', mgr, 'role', 'authenticated')::text; as_sup := json_build_object('sub', sup, 'role', 'authenticated')::text;
    -- a table (2 of them), a console built as several sheets (1 unit), a delivery
    f1 := jsonb_build_object('kind', 'shop-floor-quoted-hours', 'format', 1, 'project_id', job, 'source', 'PCS check.xlsx', 'lines', jsonb_build_array(
      '{"pcs_item":"T-02","item_codes":["T-02"],"lane":"Semi-Custom","category":"Tables","qty_work_order":2,"qty_quoted":2,"qty_ordered":2,"hours_per_unit":{"wood":0.731,"caseworks":0,"metal":1.5,"finish":0.165,"assembly":0.104,"delivery":0},"total_per_unit":2.5}'::jsonb,
      '{"pcs_item":"M-01","item_codes":["M-01A","M-01B","M-01C"],"lane":"Custom","category":"Other Furniture","qty_work_order":1,"qty_quoted":1,"qty_ordered":null,"hours_per_unit":{"wood":21.7113,"caseworks":18.5,"metal":0,"finish":5.4155,"assembly":1,"delivery":0},"total_per_unit":46.6268}'::jsonb,
      '{"pcs_item":"DEL-01","item_codes":[],"lane":"Delivery","category":"Delivery","qty_work_order":null,"qty_quoted":1,"qty_ordered":1,"hours_per_unit":{"wood":0,"caseworks":0,"metal":0,"finish":0,"assembly":0,"delivery":4},"total_per_unit":4}'::jsonb));
    f2 := jsonb_set(f1, '{lines,0,hours_per_unit,metal}', '2.5');
    -- four drops of this job's zip, as Project Handoff makes them: made on the 1st, 5th, 9th and 3rd
    perform set_config('request.jwt.claims', as_lab, true);
    execute 'set local role authenticated';
    d1 := (zip_drop_new('c1.zip', jsonb_build_object('kind', 'shop-floor-zip', 'format', 4, 'job', job, 'made_at', '2026-12-01T09:00:00-05:00', 'files', jsonb_build_array(jsonb_build_object('path', path, 'what', 'quoted hours', 'bytes', 900))),
           jsonb_build_array(jsonb_build_object('path', path, 'bytes', 900, 'sha256', repeat('1', 64)))) ->> 'id')::uuid;
    d2 := (zip_drop_new('c2.zip', jsonb_build_object('kind', 'shop-floor-zip', 'format', 4, 'job', job, 'made_at', '2026-12-05T09:00:00-05:00', 'files', jsonb_build_array(jsonb_build_object('path', path, 'what', 'quoted hours', 'bytes', 900))),
           jsonb_build_array(jsonb_build_object('path', path, 'bytes', 900, 'sha256', repeat('1', 64)))) ->> 'id')::uuid;
    d3 := (zip_drop_new('c3.zip', jsonb_build_object('kind', 'shop-floor-zip', 'format', 4, 'job', job, 'made_at', '2026-12-09T09:00:00-05:00', 'files', jsonb_build_array(jsonb_build_object('path', path, 'what', 'quoted hours', 'bytes', 901))),
           jsonb_build_array(jsonb_build_object('path', path, 'bytes', 901, 'sha256', repeat('2', 64)))) ->> 'id')::uuid;
    d4 := (zip_drop_new('c4.zip', jsonb_build_object('kind', 'shop-floor-zip', 'format', 4, 'job', job, 'made_at', '2026-12-03T09:00:00-05:00', 'files', jsonb_build_array(jsonb_build_object('path', 'Files/Other/Note.pdf', 'what', 'note', 'bytes', 900))),
           jsonb_build_array(jsonb_build_object('path', 'Files/Other/Note.pdf', 'bytes', 900, 'sha256', repeat('3', 64)))) ->> 'id')::uuid;
    execute 'reset role';

    -- ---- 3. files that can't be read, and drops without one -------------------
    msg := null;
    for t in select * from (values
        ('hours as text',       jsonb_set(f1, '{lines,0,hours_per_unit,wood}', '"0.731"'), d1, 'line 1 (T-02)''s wood hours should be a number'),
        ('hours below 0',       jsonb_set(f1, '{lines,0,hours_per_unit,wood}', '-1'),      d1, 'should be 0 or more'),
        ('a missing department', f1 #- '{lines,1,hours_per_unit,metal}',                   d1, 'line 2 (M-01) has no metal hours'),
        ('another job',         jsonb_set(f1, '{project_id}', '"PROJ-99975"'),             d1, 'it is for PROJ-99975, and the zip is for PROJ-99974'),
        ('a newer format',      jsonb_set(f1, '{format}', '2'),                            d1, 'it says format 2'),
        ('no lines',            jsonb_set(f1, '{lines}', '[]'),                            d1, 'it has no lines'),
        ('another kind of file', '{"kind":"shop-floor-zip"}'::jsonb,                       d1, 'isn''t a quoted hours file'),
        ('a zip without one',   f1,                                                        d4, 'had no Files/Other/Quoted hours.json')) as x(what, f, d, says) loop
      begin
        execute 'set local role authenticated'; v := quoted_hours_save(t.d, t.f); execute 'reset role';
        msg := concat_ws('; ', msg, 'saved: ' || t.what);
      exception when others then execute 'reset role';
        if position(t.says in sqlerrm) = 0 then msg := concat_ws('; ', msg, t.what || ' refused, but saying: ' || sqlerrm); end if;
      end;
    end loop;
    if exists (select 1 from quoted_hours where project_id = job) then msg := concat_ws('; ', msg, 'something was kept'); end if;
    res := res || check_row(3, 'A file that can''t be read is refused whole, with the reason, and nothing of it is kept', msg is null, msg);

    -- ---- 4. saved, and worked out ----------------------------------------------
    begin
      execute 'set local role authenticated'; v := quoted_hours_save(d1, f1);
      select * into r from v_quoted_hours_jobs where project_id = job; execute 'reset role';
      ok := v ->> 'state' = 'first' and r.total_hours = 55.63 and r.wood = 23.17 and r.caseworks = 18.5 and r.metal = 3 and r.delivery = 4 and r.lines = 3
        and r.lines_without_quantity is null and r.versions = 1 and r.first_quote_hours = 55.63;
      msg := v::text || ' ' || row_to_json(r)::text;
    exception when others then execute 'reset role'; ok := false; msg := 'Error: ' || sqlerrm; end;
    res := res || check_row(4, 'A job''s hours are saved and multiplied by the PCS''s units: 2 tables, 1 console however many sheets it is, 1 delivery', ok, msg);

    -- ---- 5. kept once, versions, newest and first ------------------------------
    begin
      msg := null;
      execute 'set local role authenticated';
      v := quoted_hours_save(d1, f1); if v ->> 'state' <> 'already' then msg := concat_ws('; ', msg, 'the same zip again: ' || v::text); end if;
      v := quoted_hours_save(d3, f2); if v ->> 'state' <> 'changed' or (v ->> 'total_hours')::numeric <> 57.63 or (v ->> 'first_quote_hours')::numeric <> 55.63 then msg := concat_ws('; ', msg, 'changed hours: ' || v::text); end if;
      v := quoted_hours_save(d2, f1); if v ->> 'state' <> 'older' or (v ->> 'total_hours')::numeric <> 57.63 then msg := concat_ws('; ', msg, 'an older zip dropped late: ' || v::text); end if;
      v := quoted_hours_save(d3, f2); if v ->> 'state' <> 'already' then msg := concat_ws('; ', msg, 'the newest again: ' || v::text); end if;
      select * into r from v_quoted_hours_jobs where project_id = job; execute 'reset role';
      if r.total_hours <> 57.63 or r.metal <> 5 or r.first_quote_hours <> 55.63 then msg := concat_ws('; ', msg, row_to_json(r)::text); end if;
    exception when others then execute 'reset role'; msg := 'Error: ' || sqlerrm; end;
    res := res || check_row(5, 'The same hours are kept once; changed hours are a new version; the newest zip''s count, the first stays as the original quote, and an older zip dropped late doesn''t take over', msg is null, msg);

    -- ---- 6. a quantity that isn't clear -----------------------------------------
    begin
      v := quoted_hours_read(jsonb_set(jsonb_set(f1, '{lines,1,qty_work_order}', 'null'), '{lines,1,item_codes}', '[]'), job);
      ok := quoted_hours_qty(null, null, 1, '{}', 45.6) is null and quoted_hours_qty(null, null, 1, '{}', 0) = 1 and quoted_hours_qty(null, 3, 1, '{}', 0) = 3
        and quoted_hours_qty(null, 3, 1, '{T-02}', 0) is null and quoted_hours_qty(2, 3, 1, '{T-02}', 5) = 2 and v #> '{1,qty_work_order}' = 'null'::jsonb;
    exception when others then ok := false; msg := 'Error: ' || sqlerrm; end;
    res := res || check_row(6, 'A line whose quantity isn''t clear counts no hours instead of a guess; a delivery line takes the quantity ordered, or quoted', ok, msg);

    -- ---- 7. who sees them --------------------------------------------------------
    begin
      msg := null;
      perform set_config('request.jwt.claims', as_sup, true); execute 'set local role authenticated';
      select (select count(*) from quoted_hours) + (select count(*) from quoted_hours_lines) + (select count(*) from v_quoted_hours) + (select count(*) from v_quoted_hours_jobs) into n;
      if n > 0 then msg := 'a supervisor reads ' || n || ' rows'; end if;
      begin v := quoted_hours_save(d1, f1); msg := concat_ws('; ', msg, 'a supervisor saved hours'); exception when insufficient_privilege then null; end;
      execute 'reset role';
      perform set_config('request.jwt.claims', as_mgr, true); execute 'set local role authenticated';
      select count(*) into n from v_quoted_hours_jobs where project_id = job; if n <> 1 then msg := concat_ws('; ', msg, 'a manager can''t read them'); end if;
      begin v := quoted_hours_save(d1, f1); msg := concat_ws('; ', msg, 'a manager not let in to drop zips saved hours'); exception when insufficient_privilege then null; end;
      execute 'reset role';
    exception when others then execute 'reset role'; msg := 'Error: ' || sqlerrm; end;
    res := res || check_row(7, 'Managers read the hours, a supervisor sees none, and only a login let in to drop zips saves them', msg is null, msg);

    raise exception using errcode = 'SF002', message = 'undo';
  exception
    when sqlstate 'SF002' then null;
    when others then
      begin execute 'reset role'; exception when others then null; end;
      res := res || check_row(99, 'The check ran to the end', false, 'It stopped early: ' || sqlerrm);
  end;
  perform set_config('request.jwt.claims', '', true);
  return query select (x ->> 'step')::int, x ->> 'name', x ->> 'result', x ->> 'msg' from jsonb_array_elements(res) x;
end $$;
revoke all on function check_quoted_hours() from public, anon, authenticated;

select * from check_quoted_hours();
