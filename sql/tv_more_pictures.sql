-- =====================================================================
-- tv_more_pictures.sql — pickups and dock to docks on the floor TV (25 Dec 2026)
-- Run order 77. Needs tv_photos.sql, trip_types.sql and metal_cut.sql's
-- tv_snapshot. Safe to run twice. Ends with its own check: 6 rows of PASS.
--
-- Until now only a finished white glove delivery's site photos went on the
-- floor TV. Luke, 25 Dec: pickups and dock to docks too.
--   White glove      each table at the site, as before
--   Dock to dock     each table at our dock, before it leaves
--   BOL pickup       each table before it's wrapped
--   Customer pickup  each table as it's handed over
-- Never the truck, a wrapped pallet, a page of the BOL, the drop at their
-- dock, or an item typed in by hand. Everything else about the pictures is
-- unchanged: one per kind of table on a job, the newest (a white glove
-- picture of the same kind first), the jobs taking turns, real jobs only,
-- once the trip is finished, for 14 days, and a manager's hide switch.
--
-- WHAT IT DOES
--   add_tv_copy()       the phone sends the TV's small copy after such a
--                       photo is saved. The photo itself goes exactly as it
--                       did: add_loadout_photo() isn't touched.
--   tv_home_pictures()  the one gate, with the three kinds added
--   tv_job_pictures()   the office's hide switch covers them too
--   tv_snapshot()       each picture says its kind of trip, so the TV can
--                       say Picked up. Added in place; nothing else in it
--                       changes. If metal_cut.sql is ever run again, run
--                       this again after it (the check says so).
-- Only photos taken after the phone has the new page have a copy, so older
-- pickups don't appear.
-- =====================================================================

do $$ begin
  if to_regprocedure('public.sql_file_register(text,numeric,text,text,text[])') is not null then
    perform sql_file_register('tv_more_pictures.sql', 77, 'add_tv_copy', 'check_tv_more_pictures', '{tv_photos.sql}');
  end if;
  if to_regprocedure('public.sql_file_start(text,text[])') is not null then perform sql_file_start('tv_more_pictures.sql', '{tv_photos.sql}'); end if;
end $$;

do $$ begin
  if to_regprocedure('public.tv_home_pictures()') is null or to_regprocedure('public.tv_copies_ceiling_bytes()') is null
     or to_regprocedure('public.add_loadout_photo(uuid,uuid,integer,integer,integer,text,integer,integer)') is null
     or to_regprocedure('public.new_tv_link()') is null or to_regprocedure('public.check_row(integer,text,boolean,text)') is null then
    raise exception 'Run the earlier files first (up to metal_cut.sql). This file builds on them.';
  end if;
end $$;

-- ---------------------------------------------------------------------
-- 1. Which photos count: one place, used by the gate, the copy and the office
-- ---------------------------------------------------------------------
create or replace function tv_picture_ok(p photos, l loadouts) returns boolean
language sql immutable set search_path = public as $$
  select p.kind = 'loadout' and p.sheet_number is not null and p.piece is not null and p.truck is null and p.pallet is null
     and p.voided_at is null and l.voided_at is null
     and case when l.kind = 'delivery' then p.stage = 'site'
              when l.kind in ('dock', 'shipping', 'customer_pickup') then p.stage is null
              else false end
$$;
revoke all on function tv_picture_ok(photos, loadouts) from public, anon, authenticated;

create or replace function tv_picture_kind(p_photo uuid) returns text
language sql stable security definer set search_path = public as $$
  select l.kind from photos p join loadouts l on l.id = p.loadout_id where p.id = p_photo
$$;
revoke all on function tv_picture_kind(uuid) from public, anon, authenticated;

-- ---------------------------------------------------------------------
-- 2. The phone's small copy, sent after the photo is saved. The same limits
--    as a white glove copy; anything else answers false and nothing happens.
-- ---------------------------------------------------------------------
create or replace function add_tv_copy(p_client_id uuid, p_tv text) returns boolean
language plpgsql security definer set search_path = public as $$
declare p photos; l loadouts; v_copy bytea;
begin
  if my_role() is null or not owns_dept('delivery') then      -- the same logins that can add the photo; never a look-up login
    raise exception 'This login can''t make entries for Delivery.' using errcode = 'insufficient_privilege';
  end if;
  select * into p from photos where client_id = p_client_id;
  if p.id is null or p.taken_by is distinct from auth.uid() or p.is_test then return false; end if;      -- your own photo, on a real job
  select * into l from loadouts where id = p.loadout_id;
  if l.id is null or l.is_test or l.kind = 'delivery' or not coalesce(tv_picture_ok(p, l), false) then return false; end if;      -- white glove's comes with its photo
  begin v_copy := decode(p_tv, 'base64'); exception when others then return false; end;
  if v_copy is null or length(v_copy) not between 200 and 204800 or substring(v_copy from 1 for 3) <> '\xffd8ff'::bytea
     or pg_total_relation_size('public.tv_photo_copies') >= tv_copies_ceiling_bytes() then return false; end if;
  insert into tv_photo_copies (photo_id, jpeg, bytes) values (p.id, v_copy, length(v_copy)) on conflict (photo_id) do nothing;
  perform clear_tv_photo_copies();
  return true;
end $$;
revoke all on function add_tv_copy(uuid, text) from public, anon;
grant execute on function add_tv_copy(uuid, text) to authenticated;

-- ---------------------------------------------------------------------
-- 3. The gate, and the office's list for the hide switch
-- ---------------------------------------------------------------------
create or replace function tv_home_pictures()
returns table (photo_id uuid, job_id uuid, project_id text, delivered_on date, tables int, item text, ord int)
language sql stable security definer set search_path = public as $$
  with cand as (
    select p.id as photo_id, p.job_id, j.project_id, l.id as loadout_id, l.completed_at, p.stage,
           (l.completed_at at time zone 'America/Indiana/Indianapolis')::date as delivered_on,
           coalesce(p.shot_at, p.taken_at) as taken_at,      -- when the phone took it: photos sent together share taken_at
           coalesce(nullif(trim(s.item_code), ''), 'sheet ' || p.sheet_number) as item
      from tv_photo_copies c
      join photos p   on p.id = c.photo_id and not p.is_test
      join loadouts l on l.id = p.loadout_id and l.completed_at is not null and not l.is_test and tv_picture_ok(p, l)
      join jobs j     on j.id = p.job_id and not j.is_test and j.monday_item_id is not null
      left join work_orders w on w.job_id = p.job_id and w.is_current
      left join sheets s      on s.work_order_id = w.id and s.sheet_number = p.sheet_number
     where c.jpeg is not null
       and (l.completed_at at time zone 'America/Indiana/Indianapolis')::date >= (now() at time zone 'America/Indiana/Indianapolis')::date - 14
       and not coalesce((select h.hidden from tv_hides h where h.photo_id = p.id order by h.set_at desc limit 1), false)
       and not coalesce((select h.hidden from tv_hides h where h.job_id = p.job_id order by h.set_at desc limit 1), false)
  ),
  one_per_kind as (      -- a table in place beats one on its way out
    select distinct on (job_id, item) * from cand order by job_id, item, (stage is not distinct from 'site') desc, taken_at desc, photo_id
  ),
  ranked as (
    select o.*,
           row_number() over (partition by o.job_id order by o.item) as rk,
           (select count(distinct (p2.sheet_number, p2.piece)) from photos p2
             where p2.loadout_id = o.loadout_id and p2.stage is not distinct from o.stage and p2.voided_at is null and p2.sheet_number is not null and p2.piece is not null)::int as tables
      from one_per_kind o
  )
  select photo_id, job_id, project_id, delivered_on, tables, item,
         row_number() over (order by rk, completed_at desc, project_id, item)::int as ord
    from ranked
   order by ord
$$;
revoke all on function tv_home_pictures() from public, anon, authenticated;

create or replace function tv_job_pictures(p_job uuid)
returns table (photo_id uuid, sheet_number int, piece int, item text, taken_at timestamptz, delivered_on date,
               has_copy boolean, hidden boolean, job_hidden boolean, showing boolean)
language sql stable security definer set search_path = public as $$
  select p.id, p.sheet_number, p.piece,
         coalesce(nullif(trim(s.item_code), ''), 'sheet ' || p.sheet_number),
         p.taken_at,
         (l.completed_at at time zone 'America/Indiana/Indianapolis')::date,
         c.jpeg is not null,
         coalesce((select h.hidden from tv_hides h where h.photo_id = p.id order by h.set_at desc limit 1), false),
         coalesce((select h.hidden from tv_hides h where h.job_id = p.job_id order by h.set_at desc limit 1), false),
         exists (select 1 from tv_home_pictures() t where t.photo_id = p.id)
    from photos p
    join loadouts l on l.id = p.loadout_id
    left join tv_photo_copies c on c.photo_id = p.id
    left join work_orders w on w.job_id = p.job_id and w.is_current
    left join sheets s on s.work_order_id = w.id and s.sheet_number = p.sheet_number
   where office_ok() and p.job_id = p_job and p.kind = 'loadout' and p.sheet_number is not null and p.voided_at is null
     and ((l.kind = 'delivery' and p.stage = 'site') or (c.photo_id is not null and tv_picture_ok(p, l)))      -- the others from before 25 Dec have no copy: nothing to say
   order by l.completed_at desc nulls last, p.sheet_number, p.piece
$$;
revoke all on function tv_job_pictures(uuid) from public, anon;
grant execute on function tv_job_pictures(uuid) to authenticated;

-- ---------------------------------------------------------------------
-- 4. The TV's list says each picture's kind of trip
-- ---------------------------------------------------------------------
do $$
declare d text := pg_get_functiondef('public.tv_snapshot(text)'::regprocedure);
        was constant text := '''tables'', h.tables)'; now_ constant text := '''tables'', h.tables, ''kind'', tv_picture_kind(h.photo_id))';
begin
  if position('tv_picture_kind(h.photo_id)' in d) > 0 then return; end if;
  if (length(d) - length(replace(d, was, ''))) / length(was) <> 1 then raise exception 'Stop: tv_snapshot isn''t the version this file knows. Nothing was changed. Bring this message to a chat.'; end if;
  execute replace(d, was, now_);
end $$;

-- ---------------------------------------------------------------------
-- 5. The check (it undoes everything it tries)
-- ---------------------------------------------------------------------
create or replace function check_tv_more_pictures()
returns table (step int, check_name text, result text, if_it_failed text)
language plpgsql set search_path = public as $$   -- not security definer: it switches role to test as Delivery, a manager and the TV
declare
  res jsonb := '[]'; ok boolean; msg text; r jsonb; v jsonb; n int; b boolean; k text; i int;
  mgr uuid := '00000000-0000-4000-8000-00000000c771'; dlv uuid := '00000000-0000-4000-8000-00000000c772'; oth uuid := '00000000-0000-4000-8000-00000000c773'; mil uuid := '00000000-0000-4000-8000-00000000c774';
  as_mgr text; as_dlv text; as_oth text; v_key text;
  kinds constant text[] := '{dock,shipping,customer_pickup}';
  jobs_ uuid[] := '{}'; trips uuid[] := '{}'; pics uuid[] := '{}'; ids uuid[] := '{}'; jt uuid; lt uuid; lw uuid; w uuid; x uuid; pw uuid := gen_random_uuid(); idw uuid; extra uuid[];
  jpg constant text := '/9j/' || rpad('4AAQSkZJRgABAQAAAQABAAD/2wBDABALDA4MChAODQ4SERATGCgaGBYWGDEjJR0oOjM9PDkzODdASFxOQERXRTc4UG1RV19iZ2hnPk1xeXBkeFxlZ2P', 400, 'A');
  png constant text := rpad('iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAIAAAD91JpzAAAAFklEQVR4nGNk2LKJgYGBiYGBgYGBAQAQQAFqlmjkSwAAAABJRU5ErkJggg', 400, 'A');
begin
  -- ---- 1. who can call what ---------------------------------------------------------------
  msg := null;
  foreach k in array array['public.tv_home_pictures()', 'public.tv_picture_kind(uuid)', 'public.tv_picture_ok(photos,loadouts)'] loop
    if has_function_privilege('anon', k, 'execute') or has_function_privilege('authenticated', k, 'execute') then msg := concat_ws('; ', msg, k || ' is open'); end if;
  end loop;
  if has_function_privilege('anon', 'public.add_tv_copy(uuid,text)', 'execute') then msg := concat_ws('; ', msg, 'add_tv_copy is open without a login'); end if;
  if has_function_privilege('anon', 'public.tv_job_pictures(uuid)', 'execute') then msg := concat_ws('; ', msg, 'tv_job_pictures is open without a login'); end if;
  if not has_function_privilege('authenticated', 'public.add_tv_copy(uuid,text)', 'execute') then msg := concat_ws('; ', msg, 'the phone can''t send a copy'); end if;
  if not has_function_privilege('anon', 'public.tv_snapshot(text)', 'execute') then msg := concat_ws('; ', msg, 'the TV lost its list'); end if;
  res := res || check_row(1, 'Nothing new is open without a login', msg is null, msg);

  begin   -- everything below is undone at the end
    insert into auth.users (id, email) values (mgr, 'check-tvm-mgr@example.com'), (dlv, 'check-tvm-dlv@example.com'), (oth, 'check-tvm-oth@example.com'), (mil, 'check-tvm-mil@example.com');
    insert into profiles (id, full_name, role, departments) values (mgr, 'TV pictures check (manager)', 'manager', '{}'), (dlv, 'TV pictures check (delivery)', 'supervisor', '{delivery}'), (oth, 'TV pictures check (delivery 2)', 'supervisor', '{delivery}'), (mil, 'TV pictures check (milling)', 'supervisor', '{milling}');
    as_mgr := json_build_object('sub', mgr, 'role', 'authenticated')::text; as_dlv := json_build_object('sub', dlv, 'role', 'authenticated')::text; as_oth := json_build_object('sub', oth, 'role', 'authenticated')::text;
    perform set_config('request.jwt.claims', as_mgr, true); execute 'set local role authenticated'; v_key := new_tv_link()->>'key'; execute 'reset role';

    -- a job and a finished-to-be trip of each kind (3 tables on one sheet), and a test one
    for i in 1..3 loop
      insert into jobs (monday_item_id, project_id, name, is_active, phase, delivery_date) values (-999960 - i, 'TVMORE-' || i, 'TV pictures check', true, 'In Production', local_today()) returning id into x; jobs_ := jobs_ || x;
      insert into work_orders (job_id) values (x) returning id into w;
      insert into sheets (work_order_id, sheet_number, qty, item_code) values (w, 1, 3, 'TVM-ROUND');
      insert into loadouts (job_id, kind, scheduled_for, ready_at) values (x, kinds[i], case when i = 1 then now() - interval '3 hours' end, case when i > 1 then now() - interval '3 hours' end) returning id into x; trips := trips || x;
      pics := pics || gen_random_uuid() || gen_random_uuid();
    end loop;
    insert into jobs (monday_item_id, project_id, name, is_active, phase, delivery_date, is_test) values (null, 'TEST-TVMORE', 'TV pictures check', true, 'In Production', local_today(), true) returning id into jt;
    insert into work_orders (job_id) values (jt) returning id into w; insert into sheets (work_order_id, sheet_number, qty, item_code) values (w, 1, 1, 'TVM-TEST');
    insert into loadouts (job_id, kind, ready_at, is_test) values (jt, 'customer_pickup', now(), true) returning id into lt;
    extra := array(select gen_random_uuid() from generate_series(1, 7));
    insert into storage.objects (bucket_id, name, metadata)
      select 'photos', 'TVMORE-' || ((n_ + 1) / 2) || '/' || pics[n_] || '.jpg', '{"size": 1}'::jsonb from generate_series(1, 6) n_
      union all select 'photos', 'TVMORE-' || case when n_ in (3, 7) then 1 else 2 end || '/' || extra[n_] || '.jpg', '{"size": 1}'::jsonb from generate_series(1, 7) n_ where n_ <> 6
      union all select 'photos', 'TVMORE-1/' || pw || '.jpg', '{"size": 1}'::jsonb;

    -- ---- 2. a table's photo takes a copy; nothing else does -----------------------------------
    begin
      msg := null; perform set_config('request.jwt.claims', as_dlv, true); execute 'set local role authenticated';
      for i in 1..6 loop
        r := add_loadout_photo(pics[i], trips[(i + 1) / 2], 1, 2 - i % 2);
        ids := ids || (r->>'id')::uuid;
        if not (r->>'ok')::boolean then msg := concat_ws('; ', msg, 'a photo didn''t save'); end if;
        if i % 2 = 1 and add_tv_copy(pics[i], png) then msg := concat_ws('; ', msg, 'a picture that isn''t a JPEG was kept'); end if;
        if not add_tv_copy(pics[i], jpg) then msg := concat_ws('; ', msg, kinds[(i + 1) / 2] || ': no copy kept'); end if;
      end loop;
      perform add_loadout_photo(extra[1], trips[2], null, null, 1);                          -- a wrapped pallet
      perform add_loadout_photo(extra[2], trips[2], null, null, null, 'Box of hardware');      -- typed in by hand
      perform add_delivery_photo(extra[3], trips[1], 'dock', null, null, 1);                  -- the truck
      perform add_bol_photo(extra[4], trips[2]);                                              -- the BOL
      perform add_loadout_photo(extra[5], trips[2], 1);                                       -- a whole sheet, no one table
      perform add_delivery_photo(extra[7], trips[1], 'site', 1, 3);                           -- at someone else's dock
      foreach i in array '{1,2,3,4,5,7}'::int[] loop if add_tv_copy(extra[i], jpg) then msg := concat_ws('; ', msg, 'kept a copy of the ' || (array['pallet', 'typed-in item', 'truck', 'BOL', 'whole sheet', '', 'drop at their dock'])[i]); end if; end loop;
      if add_tv_copy(gen_random_uuid(), jpg) then msg := concat_ws('; ', msg, 'kept a copy of no photo'); end if;
      execute 'reset role';
      select count(*) into n from tv_photo_copies c join photos p on p.id = c.photo_id where p.job_id = any (jobs_);
      if n <> 6 then msg := concat_ws('; ', msg, n || ' copies kept, not 6'); end if;
    exception when others then execute 'reset role'; msg := concat_ws('; ', msg, 'Error: ' || sqlerrm); end;
    res := res || check_row(2, 'Each table''s photo on a dock to dock, a BOL pickup and a customer pickup keeps a copy; a pallet, a BOL, the truck and typed-in items never do', msg is null, msg);

    -- ---- 3. your own photo, a real job ----------------------------------------------------------
    begin
      msg := null; delete from tv_photo_copies where photo_id = ids[1];
      perform set_config('request.jwt.claims', as_oth, true); execute 'set local role authenticated';
      if add_tv_copy(pics[1], jpg) then msg := 'someone else''s photo took a copy'; end if;
      execute 'reset role'; perform set_config('request.jwt.claims', json_build_object('sub', mil, 'role', 'authenticated')::text, true); execute 'set local role authenticated';
      begin perform add_tv_copy(pics[1], jpg); msg := concat_ws('; ', msg, 'a login that isn''t Delivery''s got in'); exception when insufficient_privilege then null; end;
      execute 'reset role';
      insert into photos (client_id, job_id, sheet_number, department, kind, loadout_id, storage_path, is_test, taken_by, taken_by_name, piece) values (extra[6], jt, 1, 'delivery', 'loadout', lt, 'TEST-TVMORE/x.jpg', true, dlv, 'check', 1);
      perform set_config('request.jwt.claims', as_dlv, true); execute 'set local role authenticated';
      if add_tv_copy(extra[6], jpg) then msg := concat_ws('; ', msg, 'a test job''s photo took a copy'); end if;
      if not add_tv_copy(pics[1], jpg) then msg := concat_ws('; ', msg, 'its own photo didn''t'); end if;
      execute 'reset role';
    exception when others then execute 'reset role'; msg := concat_ws('; ', msg, 'Error: ' || sqlerrm); end;
    res := res || check_row(3, 'Only a Delivery login can send a copy, only of a photo it took, and never on a test job', msg is null, msg);

    -- ---- 4. on the TV once the trip is finished, one a kind, saying which kind of trip ------------
    begin
      msg := null; perform set_config('request.jwt.claims', '', true);
      execute 'set local role anon'; v := tv_snapshot(v_key) -> 'home'; execute 'reset role';
      if v::text like '%TVMORE%' then msg := 'a trip not finished yet is on the TV'; end if;
      update loadouts set completed_at = now() - interval '5 minutes', signed_name = 'A Customer', signed_at = now() where id = any (trips);
      insert into tv_photo_copies (photo_id, jpeg, bytes) select id, decode(jpg, 'base64'), 300 from photos where client_id = any (extra) on conflict do nothing;      -- even with copies put in by hand
      update loadouts set completed_at = now() where id = lt;
      execute 'set local role anon'; v := tv_snapshot(v_key) -> 'home'; execute 'reset role';
      select count(*) into n from jsonb_array_elements(v) h where h->>'project_id' like '%TVMORE%';
      if n <> 3 then msg := concat_ws('; ', msg, n || ' pictures, not 3'); end if;
      for i in 1..3 loop
        select h into r from jsonb_array_elements(v) h where h->>'project_id' = 'TVMORE-' || i;
        if r->>'kind' is distinct from kinds[i] or (r->>'tables')::int is distinct from 2 or not ((r->>'id')::uuid = any (ids)) then msg := concat_ws('; ', msg, kinds[i] || ' came out as ' || coalesce(r::text, 'nothing')); end if;
        if (select count(*) from jsonb_object_keys(r)) <> 5 then msg := concat_ws('; ', msg, 'the TV is told more than it needs'); end if;
        execute 'set local role anon'; r := tv_photo(v_key, (r->>'id')::uuid); execute 'reset role';
        if r->>'ok' is distinct from 'true' then msg := concat_ws('; ', msg, 'the picture itself isn''t handed over'); end if;
      end loop;
      delete from tv_photo_copies c using photos p where p.id = c.photo_id and p.client_id = any (extra);
    exception when others then execute 'reset role'; msg := concat_ws('; ', msg, 'Error: ' || sqlerrm); end;
    res := res || check_row(4, 'Once the trip is finished the TV gets one picture a kind of table, with how many went and which kind of trip; never before, never a test job', msg is null, coalesce(msg, '') || '. If metal_cut.sql was run again, run tv_more_pictures.sql after it.');

    -- ---- 5. a white glove picture of the same table comes first -----------------------------------
    begin
      msg := null; insert into loadouts (job_id, kind, scheduled_for) values (jobs_[1], 'delivery', now() - interval '2 hours') returning id into lw;
      perform set_config('request.jwt.claims', as_dlv, true); execute 'set local role authenticated';
      r := add_delivery_photo(pw, lw, 'site', 1, 3, null, 39.77, -86.16, 8, now() - interval '1 day', 800, 600, jpg); idw := (r->>'id')::uuid;
      execute 'reset role'; update loadouts set completed_at = now(), signed_name = 'A Customer', signed_at = now() where id = lw;
      perform set_config('request.jwt.claims', '', true); execute 'set local role anon'; v := tv_snapshot(v_key) -> 'home'; execute 'reset role';
      select count(*), bool_and((h->>'id')::uuid = idw and h->>'kind' = 'delivery' and (h->>'tables')::int = 1) into n, b from jsonb_array_elements(v) h where h->>'project_id' = 'TVMORE-1';
      if n <> 1 or not b then msg := 'got ' || v::text; end if;
    exception when others then execute 'reset role'; msg := 'Error: ' || sqlerrm; end;
    res := res || check_row(5, 'A table in its new home is shown before the same kind of table on its way out', msg is null, msg);

    -- ---- 6. a manager's hide switch, entered by mistake, and 14 days --------------------------------
    begin
      msg := null; perform set_config('request.jwt.claims', as_mgr, true); execute 'set local role authenticated';
      select count(*) filter (where showing), count(*) into i, n from tv_job_pictures(jobs_[3]);
      if i <> 1 or n <> 2 then msg := format('the office sees %s pictures, %s showing (2 and 1 expected)', n, i); end if;
      perform hide_from_tv(ids[5], null, true); perform hide_from_tv(ids[6], null, true);
      execute 'reset role';
      select count(*) into n from tv_home_pictures() where project_id = 'TVMORE-3'; if n <> 0 then msg := concat_ws('; ', msg, 'a hidden picture still shows'); end if;
      update loadouts set voided_at = now(), void_reason = 'check' where id in (trips[1], lw);
      update loadouts set completed_at = now() - interval '15 days' where id = trips[2];
      select count(*) into n from tv_home_pictures() where photo_id = any (ids || idw); if n <> 0 then msg := concat_ws('; ', msg, 'a cancelled or old trip still shows'); end if;
      perform clear_tv_photo_copies();
      select count(*) into n from tv_photo_copies where photo_id = any (ids[1:4]) and jpeg is not null; if n <> 0 then msg := concat_ws('; ', msg, n || ' old copies not cleared'); end if;
      select count(*) into n from photos where id = any (ids); if n <> 6 then msg := concat_ws('; ', msg, 'a photo went missing'); end if;
    exception when others then execute 'reset role'; msg := concat_ws('; ', msg, 'Error: ' || sqlerrm); end;
    res := res || check_row(6, 'A manager can hide them; a cancelled trip leaves the TV, and after 14 days the copy is cleared and the photo kept', msg is null, msg);

    raise exception using errcode = 'SF002', message = 'undo';
  exception
    when sqlstate 'SF002' then null;
    when others then
      begin execute 'reset role'; exception when others then null; end;
      res := res || check_row(99, 'The check ran to the end', false, 'It stopped early: ' || sqlerrm);
  end;
  perform set_config('request.jwt.claims', '', true);
  return query select (q ->> 'step')::int, q ->> 'name', q ->> 'result', q ->> 'msg' from jsonb_array_elements(res) q;
end $$;
revoke all on function check_tv_more_pictures() from public, anon, authenticated;

select * from check_tv_more_pictures();
