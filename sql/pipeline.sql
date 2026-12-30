-- =====================================================================
-- pipeline.sql — the work that's sold or likely, for Operations (29 Dec 2026)
-- HOW TO USE: paste this whole file into a NEW, empty query in the
-- Supabase SQL Editor and click Run. Run order 80. Safe to run twice.
-- Registers itself: one paste, no need to run install_log.sql after it.
-- The last result is the PASS/FAIL table: every row should say PASS.
--
-- WHAT IT DOES (design: the spec's Pipeline on Operations tab)
-- Office lane: only office.html reads it. Nothing on the floor changes.
--   pipeline_quotes      Monday's Quotes board, copied twice an hour:
--                        number, name, phase, deal, probability, need-by
--                        date and Monday's hours. Never a price.
--   pipeline_board       one row: when the board was last read, and how
--                        it went
--   run_pipeline_sync()  reads the board (its own timer, at :25 and :55).
--                        Only reads: nothing is ever written to Monday.
--                        Paste-only: no login can run it.
--   pipeline_hours       each job's hours by department, as the office
--                        page read them from its PCS. The same hours are
--                        kept once; changed hours are a new row.
--   pipeline_save()      the office page saves a reading (managers only)
--   v_pipeline           what Operations shows: one row per job
--   pipeline_marks       the day each quote was first given High, Mid or
--                        Low while it was still undecided. Kept from now
--                        on by the reading above; the past comes once from
--                        Monday's own log of changes (back to 26 Mar 2026,
--                        when Probability was added)
--   run_pipeline_history()  reads that log, by its own timer at :40, until
--                        it has worked once. Only reads; no login runs it
--   v_pipeline_history   of the quotes marked High, Mid or Low: how many
--                        came in, fell through, or are still undecided
-- WHICH JOBS: not lost, not combined, not already on the Orders board.
--   sold = Phase is Approvals, whatever the need-by date
--   high, mid = that Probability, needed within the next 4 months
-- WHO: managers read and save. No supervisor, look-up or machine login
-- sees any of it.
-- To look:  select * from v_pipeline;   To read the board now:
--           select run_pipeline_sync();
-- To read the past again:  select run_pipeline_history(p_again => true);
-- =====================================================================

do $$ begin
  if to_regprocedure('public.sql_file_register(text,numeric,text,text,text[])') is not null then
    perform sql_file_register('pipeline.sql', 80, 'pipeline_save', 'check_pipeline', '{}');
  end if;
  if to_regprocedure('public.sql_file_start(text,text[])') is not null then perform sql_file_start('pipeline.sql', '{}'); end if;
end $$;

do $$ begin
  if to_regprocedure('public.monday_request(text,text)') is null or to_regprocedure('public.has_profile()') is null
     or to_regprocedure('public.is_manager()') is null or to_regprocedure('public.my_name()') is null
     or to_regprocedure('public.local_today()') is null then
    raise exception 'Run the earlier files first (up to profile_first.sql). This file builds on them.';
  end if;
end $$;


-- ---------------------------------------------------------------------
-- 1. What's kept
-- ---------------------------------------------------------------------
create table if not exists pipeline_quotes (
  monday_item_id bigint      primary key,
  project_id     text        check (project_id ~ '^PROJ-[0-9]+$'),      -- empty: the quote has no PROJ number yet
  name           text        not null,
  phase          text,
  deal           text,
  probability    text,
  need_by        date,
  monday_hours   numeric     check (monday_hours >= 0),
  on_board       boolean     not null default true,                     -- false: it has left the Quotes board
  seen_at        timestamptz not null default now()
);
create index if not exists pipeline_quotes_job_idx on pipeline_quotes (project_id);

create table if not exists pipeline_board (
  id       boolean     primary key default true check (id),             -- one row
  tried_at timestamptz,
  good_at  timestamptz,
  quotes   int,
  problem  text                                                         -- why the last try didn't work; empty when it did
);
insert into pipeline_board (id) values (true) on conflict do nothing;
alter table pipeline_board add column if not exists past_at timestamptz;          -- when the past was read from Monday's log; empty: not yet
alter table pipeline_board add column if not exists past_tried_at timestamptz;
alter table pipeline_board add column if not exists past_problem text;

create table if not exists pipeline_marks (
  monday_item_id bigint      not null references pipeline_quotes(monday_item_id),
  grade          text        not null check (grade in ('high', 'mid', 'low')),
  marked_at      timestamptz not null default now(),                    -- the first time, while it was still undecided
  primary key (monday_item_id, grade)
);

-- how a quote stands: 'in' (sold: in Approvals, on Orders, or combined into another order), 'lost', or 'open'
create or replace function pipeline_outcome(p_phase text, p_deal text) returns text
language sql immutable set search_path = public as $$
  select case when lower(p_deal) = 'lost / closed' or lower(p_phase) = 'closed; lost' then 'lost'
              when lower(p_deal) = 'won' or lower(p_phase) in ('approvals', 'approved; see ''orders''', 'won- combined with another order') then 'in'
              else 'open' end;
$$;
revoke all on function pipeline_outcome(text, text) from public, anon;
grant execute on function pipeline_outcome(text, text) to authenticated;

create table if not exists pipeline_hours (
  id            uuid        primary key default gen_random_uuid(),
  project_id    text        not null check (project_id ~ '^PROJ-[0-9]+$'),
  state         text        not null check (state in ('hours', 'not_quoted', 'no_pcs')),
  wood          numeric     not null default 0 check (wood >= 0),
  casework      numeric     not null default 0 check (casework >= 0),
  metal         numeric     not null default 0 check (metal >= 0),
  finish        numeric     not null default 0 check (finish >= 0),
  assembly      numeric     not null default 0 check (assembly >= 0),
  delivery      numeric     not null default 0 check (delivery >= 0),
  one_option    boolean     not null default false,                     -- quoted with options, and one of them is counted
  source        text        check (length(source) <= 200),              -- the PCS's file name
  first_read_at timestamptz not null default now(),
  last_read_at  timestamptz not null default now(),
  read_by       uuid        not null,
  read_by_name  text        not null
);
create index if not exists pipeline_hours_job_idx on pipeline_hours (project_id, last_read_at desc);

do $$
declare t text;
begin
  foreach t in array array['pipeline_quotes', 'pipeline_board', 'pipeline_hours', 'pipeline_marks'] loop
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
-- 2. Reading Monday's Quotes board (its own timer; never a login)
-- ---------------------------------------------------------------------
create or replace function run_pipeline_sync(p_endpoint text default 'https://api.monday.com/v2') returns text
language plpgsql security definer set search_path = public as $$
declare
  c_board constant bigint := 9819879260;                                -- Quotes
  c_proj  constant text := 'text_mkvk7n4s';                             -- Project ID
  c_phase constant text := 'color_mkwp4yzk';                            -- Phase
  c_deal  constant text := 'color_mkvmm895';                            -- Deal Status
  c_prob  constant text := 'color_mm1tjjjh';                            -- Probability
  c_need  constant text := 'date_mm1td5yq';                             -- Need By
  c_hours constant text := 'numeric_mm1t3jk';                           -- Estimated Hours
  v_fields text; v_cursor text; v_page int := 0; v_body jsonb; v_batch jsonb; v_items jsonb := '[]'; v_seen bigint[]; v_err text; n int; v_jobs int;
begin
  begin   -- all or nothing: a reading that stops partway changes nothing
    v_fields := format('id name column_values(ids: [%s]) { id text }',
      (select string_agg(to_json(x)::text, ',') from unnest(array[c_proj, c_phase, c_deal, c_prob, c_need, c_hours]) x));
    loop
      v_page := v_page + 1;
      if v_page > 40 then raise exception 'Monday kept sending more pages (over 4,000 quotes). Stopped to be safe.'; end if;
      v_body := monday_request(p_endpoint, case when v_cursor is null
        then format('query { boards(ids: [%s]) { items_page(limit: 100) { cursor items { %s } } } }', c_board, v_fields)
        else format('query { next_items_page(limit: 100, cursor: %s) { cursor items { %s } } }', to_json(v_cursor)::text, v_fields) end);
      if v_body ? 'errors' or v_body ? 'error_message' then
        raise exception 'Monday reported a problem: %', left(coalesce(v_body ->> 'error_message', (v_body -> 'errors')::text), 300);
      end if;
      v_batch := case when v_cursor is null then v_body #> '{data,boards,0,items_page}' else v_body #> '{data,next_items_page}' end;
      if v_batch is null then
        raise exception 'Monday didn''t show the Quotes board. The Monday account the app reads with can''t see it: in Monday, share the Quotes board with that account (viewing is enough).';
      end if;
      v_items := v_items || coalesce(v_batch -> 'items', '[]');
      v_cursor := nullif(v_batch ->> 'cursor', '');
      exit when v_cursor is null;
    end loop;
    if jsonb_array_length(v_items) = 0 then
      raise exception 'Monday sent an empty Quotes board. Nothing was changed, in case that''s a mistake on Monday''s end.';
    end if;
    -- a column that was deleted or made again comes back on no quote at all: say so, rather than quietly showing no jobs
    select string_agg(x.what, ', ') into v_err from (values (c_proj, 'Project ID'), (c_phase, 'Phase'), (c_deal, 'Deal Status'), (c_prob, 'Probability'), (c_need, 'Need By'), (c_hours, 'Estimated Hours')) x(id, what)
     where not exists (select 1 from jsonb_array_elements(v_items) i, jsonb_array_elements(coalesce(i -> 'column_values', '[]')) c where c ->> 'id' = x.id);
    if v_err is not null then raise exception 'These columns didn''t come back from the Quotes board: %. If one was deleted or made again in Monday, bring this line to Claude in a chat.', v_err; end if;

    with cells as (
      select (i ->> 'id')::bigint as mid, i ->> 'name' as nm,
             (select jsonb_object_agg(c ->> 'id', btrim(coalesce(c ->> 'text', ''))) from jsonb_array_elements(coalesce(i -> 'column_values', '[]')) c) as v
        from jsonb_array_elements(v_items) i
    ), tidy as (
      select distinct on (mid) mid, upper(coalesce(substring(v ->> c_proj from '(?i)PROJ-[0-9]+'), substring(nm from '(?i)PROJ-[0-9]+'))) as pid,
             coalesce(nullif(btrim(regexp_replace(nm, '^\s*PROJ-[0-9]+\s*[-–:]?\s*', '', 'i')), ''), nm, '(no name)') as nm,
             nullif(v ->> c_phase, '') as phase, nullif(v ->> c_deal, '') as deal, nullif(v ->> c_prob, '') as prob,
             case when v ->> c_need ~ '^\d{4}-\d{2}-\d{2}' then left(v ->> c_need, 10)::date end as need,
             case when replace(v ->> c_hours, ',', '') ~ '^\d+(\.\d+)?$' then replace(v ->> c_hours, ',', '')::numeric end as hrs
        from cells order by mid
    ), put as (
      insert into pipeline_quotes as q (monday_item_id, project_id, name, phase, deal, probability, need_by, monday_hours, on_board, seen_at)
      select mid, pid, nm, phase, deal, prob, need, hrs, true, now() from tidy
      on conflict (monday_item_id) do update set project_id = excluded.project_id, name = excluded.name, phase = excluded.phase, deal = excluded.deal,
        probability = excluded.probability, need_by = excluded.need_by, monday_hours = excluded.monday_hours, on_board = true, seen_at = excluded.seen_at
      returning q.monday_item_id
    )
    select array_agg(monday_item_id), count(*) into v_seen, n from put;
    update pipeline_quotes set on_board = false where on_board and not (monday_item_id = any (v_seen));
    insert into pipeline_marks (monday_item_id, grade)                  -- a grade given once it's decided is hindsight, and isn't kept
      select q.monday_item_id, lower(q.probability) from pipeline_quotes q
       where q.on_board and lower(q.probability) in ('high', 'mid', 'low') and pipeline_outcome(q.phase, q.deal) = 'open'
      on conflict do nothing;
  exception when others then v_err := sqlerrm; n := null;
  end;
  if n is null then
    update pipeline_board set tried_at = now(), problem = left(v_err, 500) where id;
    return 'The Quotes board wasn''t read: ' || v_err;
  end if;
  update pipeline_board set tried_at = now(), good_at = now(), quotes = n, problem = null where id;
  select count(*) into v_jobs from v_pipeline;
  return format('%s quotes read. %s jobs are sold or likely.', n, v_jobs);
end $$;
revoke all on function run_pipeline_sync(text) from public, anon, authenticated;


-- The past, once, from Monday's log of changes: every time Probability, Phase or Deal Status changed, and when. A grade counts
-- only if the quote was undecided at that moment. It has its own timer, apart from the reading above, so neither can stop the other.
create or replace function run_pipeline_history(p_endpoint text default 'https://api.monday.com/v2', p_again boolean default false) returns text
language plpgsql security definer set search_path = public as $$
declare
  c_board constant bigint := 9819879260; c_prob constant text := 'color_mm1tjjjh'; c_phase constant text := 'color_mkwp4yzk'; c_deal constant text := 'color_mkvmm895';
  b pipeline_board; v_col text; v_page int; v_body jsonb; v_batch jsonb; v_ev jsonb := '[]'; v_err text; n int;
begin
  select * into b from pipeline_board;
  if b.good_at is null then return 'The Quotes board hasn''t been read yet, so its past can''t be either.'; end if;
  if not p_again and b.past_at is not null then return 'The past is read already.'; end if;
  begin   -- all or nothing
    foreach v_col in array array[c_prob, c_phase, c_deal] loop
      v_page := 0;
      loop
        v_page := v_page + 1;
        if v_page > 60 then raise exception 'Monday kept sending more pages of changes. Stopped to be safe.'; end if;
        v_body := monday_request(p_endpoint, format('query { boards(ids: [%s]) { activity_logs(limit: 500, page: %s, column_ids: [%s], from: "2025-08-01T00:00:00Z") { event created_at data } } }', c_board, v_page, to_json(v_col)::text));
        if v_body ? 'errors' or v_body ? 'error_message' then
          raise exception 'Monday reported a problem: %', left(coalesce(v_body ->> 'error_message', (v_body -> 'errors')::text), 300);
        end if;
        v_batch := v_body #> '{data,boards,0,activity_logs}';
        if jsonb_typeof(v_batch) is distinct from 'array' then raise exception 'Monday didn''t show the Quotes board''s log of changes to the account the app reads with.'; end if;
        select v_ev || coalesce(jsonb_agg(jsonb_build_array(d.j ->> 'pulse_id', v_col, d.j #>> '{value,label,text}', (l ->> 'created_at')::numeric / 10000000)), '[]') into v_ev
          from jsonb_array_elements(v_batch) l cross join lateral (select (l ->> 'data')::jsonb as j) d
         where l ->> 'event' = 'update_column_value' and d.j ->> 'pulse_id' ~ '^[0-9]+$';
        exit when jsonb_array_length(v_batch) < 500;
      end loop;
      if v_col = c_prob and jsonb_array_length(v_ev) = 0 then raise exception 'Monday''s log has no Probability changes in it.'; end if;
    end loop;

    with ev as materialized (select (e ->> 0)::bigint as mid, e ->> 1 as col, e ->> 2 as label, to_timestamp((e ->> 3)::numeric) as at from jsonb_array_elements(v_ev) e),
    given as (
      select g.mid, lower(g.label) as grade, min(g.at) as at from ev g
       where g.col = c_prob and lower(g.label) in ('high', 'mid', 'low') and exists (select 1 from pipeline_quotes q where q.monday_item_id = g.mid)
         and pipeline_outcome((select p.label from ev p where p.mid = g.mid and p.col = c_phase and p.at <= g.at order by p.at desc limit 1),
                              (select d.label from ev d where d.mid = g.mid and d.col = c_deal and d.at <= g.at order by d.at desc limit 1)) = 'open'
       group by 1, 2
    )
    insert into pipeline_marks as m (monday_item_id, grade, marked_at) select mid, grade, at from given
      on conflict (monday_item_id, grade) do update set marked_at = least(m.marked_at, excluded.marked_at);
    get diagnostics n = row_count;
  exception when others then v_err := sqlerrm;
  end;
  update pipeline_board set past_tried_at = now(), past_at = case when v_err is null then now() else past_at end, past_problem = left(v_err, 500) where id;
  return coalesce('The past wasn''t read: ' || v_err, format('%s marks read from Monday''s log.', n));
end $$;
revoke all on function run_pipeline_history(text, boolean) from public, anon, authenticated;


-- ---------------------------------------------------------------------
-- 3. What Operations shows (managers; the tables' own rules decide)
-- ---------------------------------------------------------------------
create or replace view v_pipeline with (security_invoker = true) as
with grouped as (
  select q.*,
         case when lower(q.phase) = 'approvals' then 'sold'
              when lower(q.probability) in ('high', 'mid') and q.need_by >= local_today() and q.need_by <= (local_today() + interval '4 months')::date then lower(q.probability) end as grp
    from pipeline_quotes q
   where q.on_board and q.project_id is not null
     and lower(coalesce(q.deal, '')) <> 'lost / closed'
     and lower(coalesce(q.phase, '')) not in ('won- combined with another order', 'closed; lost', 'approved; see ''orders''')
     and not exists (select 1 from jobs j where j.project_id = q.project_id and j.monday_item_id is not null)     -- it's on the Orders board
), one as (                                                                                                        -- a number used on two quotes counts once
  select distinct on (project_id) * from grouped where grp is not null
   order by project_id, (grp = 'sold') desc, (grp = 'high') desc, monday_item_id desc
)
select o.project_id, o.name as job_name, o.grp as job_group, o.need_by, o.monday_hours,
       h.state, h.wood, h.casework, h.metal, h.finish, h.assembly, h.delivery,
       h.wood + h.casework + h.metal + h.finish + h.assembly + h.delivery as total_hours,
       h.one_option, h.source, h.last_read_at
  from one o
  left join lateral (select * from pipeline_hours p where p.project_id = o.project_id order by p.last_read_at desc, p.first_read_at desc, p.id limit 1) h on true;
revoke all on v_pipeline from anon, authenticated;
grant select on v_pipeline to authenticated;

-- A quote that was High and Mid at different times is in both rows. One that left the board undecided is in neither.
create or replace view v_pipeline_history with (security_invoker = true) as
select m.grade,
       count(*) filter (where o.ended = 'in')::int as came_in,
       count(*) filter (where o.ended = 'lost')::int as fell_through,
       count(*) filter (where o.ended = 'open')::int as undecided,
       count(*) filter (where o.ended = 'open' and m.marked_at < now() - interval '4 months')::int as undecided_long,
       min(m.marked_at) as since
  from pipeline_marks m join pipeline_quotes q on q.monday_item_id = m.monday_item_id
  cross join lateral (select pipeline_outcome(q.phase, q.deal) as ended) o
 where q.on_board or o.ended <> 'open'
 group by m.grade;
revoke all on v_pipeline_history from anon, authenticated;
grant select on v_pipeline_history to authenticated;


-- ---------------------------------------------------------------------
-- 4. Saving a reading of the PCS files (the office page, a manager)
-- ---------------------------------------------------------------------
-- p_rows: [{project_id, state, wood, casework, metal, finish, assembly, delivery, one_option, source}, …]. The numbers themselves,
-- never a change. All of it is saved or none of it.
create or replace function pipeline_save(p_rows jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare r jsonb; k text; v numeric; h numeric[]; last pipeline_hours; n_new int := 0; n_same int := 0; pid text; st text; opt boolean; src text;
begin
  if not coalesce(is_manager(), false) or not has_profile() then raise exception 'Only a manager can save the pipeline''s hours.' using errcode = 'insufficient_privilege'; end if;
  if jsonb_typeof(p_rows) is distinct from 'array' or jsonb_array_length(p_rows) not between 1 and 500 then raise exception 'That isn''t a list of 1 to 500 jobs.'; end if;
  perform pg_advisory_xact_lock(hashtext('pipeline_hours'));
  for r in select * from jsonb_array_elements(p_rows) loop
    if jsonb_typeof(r) <> 'object' then raise exception 'A line isn''t a job.'; end if;
    pid := r ->> 'project_id'; st := r ->> 'state'; src := left(nullif(btrim(coalesce(r ->> 'source', '')), ''), 200);
    if not exists (select 1 from pipeline_quotes q where q.project_id = pid) then raise exception '% isn''t on the Quotes board.', coalesce(pid, 'A line with no number'); end if;
    if st is null or st not in ('hours', 'not_quoted', 'no_pcs') then raise exception '%''s state isn''t one of hours, not_quoted, no_pcs.', pid; end if;
    h := '{}';
    foreach k in array array['wood', 'casework', 'metal', 'finish', 'assembly', 'delivery'] loop
      if st = 'hours' and jsonb_typeof(r -> k) is distinct from 'number' then raise exception '%''s % hours should be a number.', pid, k; end if;
      v := case when st = 'hours' then round((r ->> k)::numeric, 2) else 0 end;
      if v < 0 or v > 100000 then raise exception '%''s % hours should be 0 to 100000.', pid, k; end if;
      h := h || v;
    end loop;
    opt := st = 'hours' and coalesce(r -> 'one_option' = 'true'::jsonb, false);
    select * into last from pipeline_hours p where p.project_id = pid order by p.last_read_at desc, p.first_read_at desc, p.id limit 1;
    if last.id is not null and last.state = st and array[last.wood, last.casework, last.metal, last.finish, last.assembly, last.delivery] = h
       and last.one_option = opt and last.source is not distinct from src then
      update pipeline_hours set last_read_at = clock_timestamp() where id = last.id;
      n_same := n_same + 1;
    else
      insert into pipeline_hours (project_id, state, wood, casework, metal, finish, assembly, delivery, one_option, source, first_read_at, last_read_at, read_by, read_by_name)
      values (pid, st, h[1], h[2], h[3], h[4], h[5], h[6], opt, src, clock_timestamp(), clock_timestamp(), auth.uid(), coalesce(my_name(), 'A manager'));
      n_new := n_new + 1;
    end if;
  end loop;
  return jsonb_build_object('ok', true, 'saved', n_new, 'same', n_same);
end $$;
revoke all on function pipeline_save(jsonb) from public, anon;
grant execute on function pipeline_save(jsonb) to authenticated;


-- ---------------------------------------------------------------------
-- 5. The timer, and the first reading
-- ---------------------------------------------------------------------
select cron.schedule('shop-floor-pipeline', '25,55 * * * *', 'select public.run_pipeline_sync()');
select cron.schedule('shop-floor-pipeline-past', '40 * * * *', 'select public.run_pipeline_history()');      -- once it has worked, it asks Monday nothing


-- ---------------------------------------------------------------------
-- 6. The check (makes its own logins, quotes and hours, and undoes them;
--    it never calls Monday)
-- ---------------------------------------------------------------------
create or replace function check_pipeline()
returns table (step int, check_name text, result text, if_it_failed text)
language plpgsql set search_path = public as $$   -- not security definer: it switches role to test as a login
declare
  res jsonb := '[]'; ok boolean; msg text; n int; v jsonb; r record; t record; b pipeline_board; have_token boolean;
  mgr uuid := '00000000-0000-4000-8000-00000000e741'; sup uuid := '00000000-0000-4000-8000-00000000e742'; d date := local_today();
  row1 jsonb := '{"project_id":"PROJ-9997401","state":"hours","wood":10.5,"casework":0,"metal":4,"finish":2,"assembly":1,"delivery":3,"one_option":true,"source":"PCS check.xlsx"}';
begin
  -- ---- 1. the walls ----------------------------------------------------------
  select count(*) into n from information_schema.role_table_grants
   where table_schema = 'public' and table_name in ('pipeline_quotes', 'pipeline_board', 'pipeline_hours', 'pipeline_marks', 'v_pipeline', 'v_pipeline_history')
     and (grantee in ('anon', 'PUBLIC') or (grantee = 'authenticated' and privilege_type <> 'SELECT'));
  ok := n = 0 and (select bool_and(relrowsecurity) from pg_class where oid in ('public.pipeline_quotes'::regclass, 'public.pipeline_board'::regclass, 'public.pipeline_hours'::regclass, 'public.pipeline_marks'::regclass))
    and (select count(*) from pg_policies where schemaname = 'public' and tablename in ('pipeline_quotes', 'pipeline_board', 'pipeline_hours', 'pipeline_marks') and policyname = 'profile_first' and permissive = 'RESTRICTIVE') = 4
    and (select bool_and('security_invoker=true' = any (coalesce(reloptions, '{}'))) from pg_class where oid in ('public.v_pipeline'::regclass, 'public.v_pipeline_history'::regclass));
  res := res || check_row(1, 'The pipeline''s tables have their security rules on, and no login writes to them directly', ok, 'A rule is off, or a login can write. Run pipeline.sql again.');
  ok := not has_function_privilege('authenticated', 'public.run_pipeline_history(text,boolean)', 'execute') and not has_function_privilege('anon', 'public.run_pipeline_history(text,boolean)', 'execute')
    and not has_function_privilege('authenticated', 'public.run_pipeline_sync(text)', 'execute') and not has_function_privilege('anon', 'public.run_pipeline_sync(text)', 'execute')
    and not has_function_privilege('anon', 'public.pipeline_save(jsonb)', 'execute') and has_function_privilege('authenticated', 'public.pipeline_save(jsonb)', 'execute');
  res := res || check_row(2, 'No login can reach Monday through it, and saving hours needs a login', ok, 'A function''s permissions are wrong. Run pipeline.sql again.');

  -- ---- 3. the Quotes board is being read ---------------------------------------
  select * into b from pipeline_board;
  begin select exists (select 1 from vault.decrypted_secrets where name = 'monday_token' and btrim(coalesce(decrypted_secret, '')) <> '') into have_token;
  exception when others then have_token := false; end;
  msg := case when not have_token then null                                -- a database that doesn't read Monday
              when not exists (select 1 from cron.job where jobname = 'shop-floor-pipeline' and active) then 'Its timer is missing. Run pipeline.sql again.'
              when b.good_at is null then 'It hasn''t been read yet. ' || coalesce(b.problem, 'Run: select run_pipeline_sync();')
              when b.good_at < now() - interval '3 hours' then 'It was last read ' || to_char(b.good_at at time zone 'America/Indiana/Indianapolis', 'Mon DD, HH12:MI am') || '. ' || coalesce(b.problem, 'Run: select run_pipeline_sync();') end;
  res := res || check_row(3, 'Monday''s Quotes board is read twice an hour, and the last reading worked', msg is null, msg);

  begin   -- everything below is undone at the end
    insert into auth.users (id, email) values (mgr, 'check-pipe-mgr@example.com'), (sup, 'check-pipe-sup@example.com');
    insert into profiles (id, full_name, role, departments) values (mgr, 'Pipeline check (manager)', 'manager', '{}'), (sup, 'Pipeline check (supervisor)', 'supervisor', '{milling}');
    insert into jobs (monday_item_id, project_id, name, is_active, phase) values (-9997409, 'PROJ-9997409', 'Pipeline check - undone automatically', false, 'Pre-Production');
    insert into pipeline_quotes (monday_item_id, project_id, name, phase, deal, probability, need_by, monday_hours, on_board) values
      (-1,  'PROJ-9997401', 'sold, date passed',     'Approvals',                        'Won',           'High', d - 60,  20, true),
      (-2,  'PROJ-9997402', 'sold, no date',         'Approvals',                        'In process',    null,   null,    null, true),
      (-3,  'PROJ-9997403', 'high, soon',            'Quote Sent to Customer',           'In process',    'High', d + 10,  5, true),
      (-4,  'PROJ-9997404', 'mid, today',            'Quote Sent to Customer',           'In process',    'Mid',  d,       5, true),
      (-5,  'PROJ-9997405', 'high, too far off',     'Quote Sent to Customer',           'In process',    'High', (d + interval '4 months')::date + 1, 5, true),
      (-6,  'PROJ-9997406', 'high, date passed',     'Quote Sent to Customer',           'In process',    'High', d - 1,   5, true),
      (-7,  'PROJ-9997407', 'low',                   'Quote Sent to Customer',           'In process',    'Low',  d + 10,  5, true),
      (-8,  'PROJ-9997408', 'lost',                  'Approvals',                        'Lost / Closed', 'High', d + 10,  5, true),
      (-9,  'PROJ-9997409', 'on the Orders board',   'Approvals',                        'Won',           'High', d + 10,  5, true),
      (-10, 'PROJ-9997410', 'combined',              'Won- Combined with another order', 'Won',           'High', d + 10,  5, true),
      (-11, 'PROJ-9997411', 'closed',                'Closed; Lost',                     'In process',    'High', d + 10,  5, true),
      (-12, 'PROJ-9997412', 'approved',              'Approved; See ''Orders''',         'Won',           'High', d + 10,  5, true),
      (-13, 'PROJ-9997413', 'left the Quotes board', 'Approvals',                        'Won',           'High', d + 10,  5, false),
      (-14, 'PROJ-9997414', 'high, the last day',    'Quote Sent to Customer',           'In process',    'High', (d + interval '4 months')::date, 5, true),
      (-15, 'PROJ-9997401', 'the same number again', 'Quote Sent to Customer',           'In process',    'High', d + 10,  5, true);

    -- ---- 4. which jobs ----------------------------------------------------------
    perform set_config('request.jwt.claims', json_build_object('sub', mgr, 'role', 'authenticated')::text, true);
    execute 'set local role authenticated';
    select string_agg(right(project_id, 2) || ' ' || job_group, ', ' order by project_id) into msg from v_pipeline where project_id like 'PROJ-99974__';
    execute 'reset role';
    ok := msg = '01 sold, 02 sold, 03 high, 04 mid, 14 high';
    res := res || check_row(4, 'Sold is Phase Approvals whatever its date; High and Mid are needed within 4 months; lost, combined, closed and already on Orders are left out, and a number counts once', ok, 'It picked: ' || coalesce(msg, 'nothing'));

    -- ---- 5. saving the hours -----------------------------------------------------
    msg := null;
    begin
      execute 'set local role authenticated';
      v := pipeline_save(jsonb_build_array(row1, '{"project_id":"PROJ-9997402","state":"not_quoted"}'::jsonb, '{"project_id":"PROJ-9997403","state":"no_pcs"}'::jsonb));
      if (v ->> 'saved')::int <> 3 then msg := concat_ws('; ', msg, 'the first reading: ' || v::text); end if;
      v := pipeline_save(jsonb_build_array(row1));
      if (v ->> 'same')::int <> 1 or (select count(*) from pipeline_hours where project_id = 'PROJ-9997401') <> 1 then msg := concat_ws('; ', msg, 'the same hours were kept twice'); end if;
      select * into r from v_pipeline where project_id = 'PROJ-9997401';
      if r.total_hours <> 20.5 or r.metal <> 4 or not r.one_option or r.monday_hours <> 20 then msg := concat_ws('; ', msg, 'read back: ' || row_to_json(r)::text); end if;
      v := pipeline_save(jsonb_build_array(jsonb_set(row1, '{metal}', '6')));
      if (select total_hours from v_pipeline where project_id = 'PROJ-9997401') <> 22.5 or (select count(*) from pipeline_hours where project_id = 'PROJ-9997401') <> 2 then msg := concat_ws('; ', msg, 'changed hours don''t show, or the old ones weren''t kept'); end if;
      if (select state from v_pipeline where project_id = 'PROJ-9997402') <> 'not_quoted' then msg := concat_ws('; ', msg, 'a job with no hours in its PCS'); end if;
      execute 'reset role';
    exception when others then execute 'reset role'; msg := concat_ws('; ', msg, 'Error: ' || sqlerrm); end;
    for t in select * from (values
        ('hours as text',         jsonb_set(row1, '{wood}', '"10.5"')), ('hours below 0', jsonb_set(row1, '{wood}', '-1')), ('a missing department', row1 - 'metal'),
        ('a job not on the board', jsonb_set(row1, '{project_id}', '"PROJ-9997499"')), ('another state', jsonb_set(row1, '{state}', '"maybe"'))) x(what, j) loop
      begin
        execute 'set local role authenticated'; v := pipeline_save(jsonb_build_array(jsonb_set(row1, '{metal}', '99'), t.j)); execute 'reset role';
        msg := concat_ws('; ', msg, 'saved: ' || t.what);
      exception when others then execute 'reset role'; end;
    end loop;
    if exists (select 1 from pipeline_hours where project_id = 'PROJ-9997401' and metal = 99) then msg := concat_ws('; ', msg, 'part of a refused reading was kept'); end if;
    res := res || check_row(5, 'A reading is saved whole or not at all, the same hours are kept once, changed hours show and the old ones stay', msg is null, msg);

    -- ---- 6. who sees it -----------------------------------------------------------
    msg := null;
    begin
      perform set_config('request.jwt.claims', json_build_object('sub', sup, 'role', 'authenticated')::text, true); execute 'set local role authenticated';
      select (select count(*) from pipeline_quotes) + (select count(*) from pipeline_board) + (select count(*) from pipeline_hours) + (select count(*) from v_pipeline) + (select count(*) from pipeline_marks) + (select count(*) from v_pipeline_history) into n;
      if n > 0 then msg := 'a supervisor reads ' || n || ' rows'; end if;
      begin v := pipeline_save(jsonb_build_array(row1)); msg := concat_ws('; ', msg, 'a supervisor saved hours'); exception when insufficient_privilege then null; end;
      execute 'reset role';
    exception when others then execute 'reset role'; msg := concat_ws('; ', msg, 'Error: ' || sqlerrm); end;
    res := res || check_row(6, 'Managers only: a supervisor sees none of it and saves nothing', msg is null, msg);

    -- ---- 7. how it turned out ------------------------------------------------------
    perform set_config('request.jwt.claims', '', true); delete from pipeline_marks where true;
    insert into pipeline_marks (monday_item_id, grade, marked_at) values (-1, 'high', now() - interval '9 days'), (-3, 'high', now() - interval '5 months'), (-4, 'mid', now()), (-4, 'high', now()), (-8, 'high', now()),
      (-10, 'mid', now()), (-11, 'mid', now()), (-12, 'high', now()), (-9, 'high', now());
    insert into pipeline_quotes (monday_item_id, name, phase, deal, probability, on_board) values (-16, 'left undecided', 'Quoting', 'In process', 'High', false);
    insert into pipeline_marks (monday_item_id, grade) values (-16, 'high');
    perform set_config('request.jwt.claims', json_build_object('sub', mgr, 'role', 'authenticated')::text, true); execute 'set local role authenticated';
    select string_agg(concat_ws(' ', grade, came_in, fell_through, undecided, undecided_long), ', ' order by grade) into msg from v_pipeline_history;
    execute 'reset role';
    res := res || check_row(7, 'Of the quotes marked High or Mid: how many came in, fell through or are undecided; one that was both is in both', msg = 'high 3 1 2 1, mid 1 1 1 0', 'It counted: ' || coalesce(msg, 'nothing'));

    raise exception using errcode = 'SF002', message = 'undo';
  exception
    when sqlstate 'SF002' then null;
    when others then
      begin execute 'reset role'; exception when others then null; end;
      res := res || check_row(99, 'The check ran to the end', false, 'It stopped early: ' || sqlerrm);
  end;
  perform set_config('request.jwt.claims', '', true);
  msg := case when have_token and b.past_at is null and b.past_problem is not null then b.past_problem
              when have_token and b.past_at is null and not exists (select 1 from cron.job where jobname = 'shop-floor-pipeline-past' and active) then 'Its timer is missing. Run pipeline.sql again.' end;
  res := res || check_row(8, case when b.past_at is null then 'How past quotes turned out is read from Monday''s log at 20 to the hour (not yet)' else 'How past quotes turned out was read from Monday''s log on ' || to_char(b.past_at at time zone 'America/Indiana/Indianapolis', 'FMMon FMDD') end, msg is null, msg);
  return query select (x ->> 'step')::int, x ->> 'name', x ->> 'result', x ->> 'msg' from jsonb_array_elements(res) x;
end $$;
revoke all on function check_pipeline() from public, anon, authenticated;

-- the first reading, so the page has jobs to show straight away (a database that doesn't read Monday just notes it can't)
do $$ begin perform run_pipeline_sync(); end $$;

select * from check_pipeline();
