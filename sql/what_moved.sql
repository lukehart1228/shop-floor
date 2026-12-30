-- =====================================================================
-- what_moved.sql — what each department counted, day by day, for Data (29 Dec 2026)
-- HOW TO USE: paste this whole file into a NEW, empty query in the
-- Supabase SQL Editor and click Run. Run order 81. Safe to run twice.
-- Registers itself: one paste, no need to run install_log.sql after it.
-- The last result is the PASS/FAIL table: every row should say PASS.
--
-- WHAT IT DOES (design: the spec's What moved tab)
-- Office lane: only pace.html (Data) reads it. Nothing on the floor
-- changes, and no page writes anything.
--   what_moved(from, to)   every count and send between two days, for
--                          the office page. With no days
--                          it answers for the last day with tablet
--                          counts. One answer, never cut off at 1,000
--                          rows.
--   moved_lines(from, to)  the lines behind it. No login can run it.
-- WHO: managers, and the logins named with set_sees_moved(), who get this
-- one screen and nothing else new (29 Dec: two of the bosses have look-up
-- logins). Paste-only, and the addresses never go in this file:
--   select set_sees_moved('their login''s address');
--   select set_sees_moved('their login''s address', false);   takes it back
--   moved_viewers          who has been given it
--   sees_moved()           may this login open it? (Job status asks, to
--                          show its link)
-- WHAT COUNTS (progress_events, by Indianapolis date, from 1 Oct 2026):
--   counted   a count made on a tablet; put back down = a minus line
--   adjusted  a manager's adjustment, always kept apart
--   sent      Metal and Full Custom sending a sheet on (sheet_sends): the
--             pieces that send added; undone = a minus line on that day
-- LEFT OUT: test jobs, what a work order upload brings with it, Monday
-- catch-up, and counts the app filled in by itself.
-- To look:  select what_moved('2026-12-23', '2026-12-23');
-- =====================================================================

do $$ begin
  if to_regprocedure('public.sql_file_register(text,numeric,text,text,text[])') is not null then
    perform sql_file_register('what_moved.sql', 81, 'what_moved', 'check_what_moved', '{}');
  end if;
  if to_regprocedure('public.sql_file_start(text,text[])') is not null then perform sql_file_start('what_moved.sql', '{}'); end if;
end $$;

do $$ begin
  if to_regprocedure('public.office_ok()') is null or to_regprocedure('public.has_profile()') is null or to_regprocedure('public.local_today()') is null
     or not exists (select 1 from information_schema.columns where table_schema = 'public' and table_name = 'sheet_sends' and column_name = 'qty_sent')
     or not exists (select 1 from information_schema.columns where table_schema = 'public' and table_name = 'progress_events' and column_name = 'source') then
    raise exception 'Run the earlier files first (up to profile_first.sql). This file builds on them.';
  end if;
end $$;


-- ---------------------------------------------------------------------
-- 1. Who else may look
-- ---------------------------------------------------------------------
create table if not exists moved_viewers (
  profile_id uuid        primary key references profiles(id) on delete cascade,
  is_on      boolean     not null default true,
  changed_at timestamptz not null default now()
);
alter table moved_viewers enable row level security;
drop policy if exists profile_first on moved_viewers;
create policy profile_first on moved_viewers as restrictive for select to authenticated using ((select has_profile()));
revoke all on moved_viewers from public, anon, authenticated;      -- no login reads or writes it; the two functions below do

create or replace function sees_moved() returns boolean
language sql stable security definer set search_path = public as $$
  select office_ok() or (has_profile() and exists (select 1 from moved_viewers where profile_id = auth.uid() and is_on));
$$;
revoke all on function sees_moved() from public, anon;
grant execute on function sees_moved() to authenticated;

create or replace function set_sees_moved(p_email text, p_on boolean default true)
returns text language plpgsql set search_path = public as $$
declare v profiles;
begin
  select p.* into v from auth.users u join profiles p on p.id = u.id where lower(u.email) = lower(trim(p_email));
  if v.id is null then raise exception 'No login with a profile has the address %. Check the spelling against Supabase, Authentication, Users.', p_email; end if;
  if v.role in ('manager', 'admin') then return format('%s is a manager and sees What moved already. Nothing changed.', v.full_name); end if;
  if v.is_test then raise exception '% is a test login. What moved is for real people.', v.full_name; end if;
  insert into moved_viewers (profile_id, is_on) values (v.id, coalesce(p_on, true))
    on conflict (profile_id) do update set is_on = excluded.is_on, changed_at = now();
  return case when coalesce(p_on, true) then format('%s can now open What moved. Nothing else about the login changed.', v.full_name)
              else format('%s can no longer open What moved.', v.full_name) end;
end $$;
revoke all on function set_sees_moved(text, boolean) from public, anon, authenticated;


-- ---------------------------------------------------------------------
-- 2. One line for every count and every send
-- ---------------------------------------------------------------------
create or replace function moved_lines(p_from date, p_to date)
returns table (at timestamptz, seq bigint, department text, kind text, sheet_id uuid, pieces int, was int, now_at int, of int, who text, by_manager boolean, route text)
language sql stable security definer set search_path = public as $$
  with span as (
    select greatest(p_from, date '2026-10-01')::timestamp at time zone 'America/Indiana/Indianapolis' as t0,
           (p_to + 1)::timestamp at time zone 'America/Indiana/Indianapolis' as t1
  ),
  sends as (      -- a send holds the running total sent; what it added is that less the send in force before it
    select ss.*, t.total, t.req, greatest(t.total - coalesce(b.total, 0), 0) as added
      from sheet_sends ss
      cross join lateral (select coalesce(ss.qty_sent, sp.qty_required, s.qty) as total, coalesce(sp.qty_required, s.qty) as req
                            from sheets s left join sheet_progress sp on sp.sheet_id = s.id and sp.department = ss.from_dept
                           where s.id = ss.sheet_id) t
      left join lateral (select coalesce(p.qty_sent, sp.qty_required, s.qty) as total
                           from sheet_sends p join sheets s on s.id = p.sheet_id left join sheet_progress sp on sp.sheet_id = s.id and sp.department = p.from_dept
                          where p.job_id = ss.job_id and p.sheet_number = ss.sheet_number and p.from_dept = ss.from_dept
                            and p.spec_hash is not distinct from ss.spec_hash and p.id <> ss.id and (p.sent_at, p.id) < (ss.sent_at, ss.id)
                            and (p.undone_at is null or p.undone_at > ss.sent_at)
                          order by p.sent_at desc, p.id desc limit 1) b on true
      cross join span
     where ss.route <> 'before' and ss.source <> 'Before send routes' and not ss.is_test
       and ((ss.sent_at >= span.t0 and ss.sent_at < span.t1) or (ss.undone_at >= span.t0 and ss.undone_at < span.t1))
  )
  select e.occurred_at, e.id, e.department, case when e.source = 'Manager adjustment' then 'adjusted' else 'counted' end,
         e.sheet_id, coalesce(e.qty_to, 0) - coalesce(e.qty_from, 0), coalesce(e.qty_from, 0), coalesce(e.qty_to, 0), coalesce(sp.qty_required, s.qty),
         p.full_name, e.source = 'Manager adjustment' and e.source is not null, null::text
    from span
    join progress_events e on e.occurred_at >= span.t0 and e.occurred_at < span.t1
    join sheets s on s.id = e.sheet_id
    join work_orders w on w.id = s.work_order_id
    join jobs j on j.id = w.job_id and not j.is_test
    left join sheet_progress sp on sp.sheet_id = e.sheet_id and sp.department = e.department
    left join profiles p on p.id = e.actor
   where (e.source in ('Tablet', 'Manager adjustment') or (e.source is null and e.qty_from is not null))      -- no label: a count from before labels
     and coalesce(e.qty_to, 0) <> coalesce(e.qty_from, 0)
  union all
  select sd.sent_at, 0, sd.from_dept, 'sent', sd.sheet_id, sd.added, sd.total - sd.added, sd.total, sd.req, sd.sent_by_name, sd.source = 'Manager adjustment', sd.route
    from sends sd, span where sd.added > 0 and sd.sent_at >= span.t0 and sd.sent_at < span.t1
  union all
  select sd.undone_at, 0, sd.from_dept, 'sent', sd.sheet_id, -sd.added, sd.total, sd.total - sd.added, sd.req, sd.undone_by_name, sd.source = 'Manager adjustment', sd.route
    from sends sd, span where sd.added > 0 and sd.undone_at >= span.t0 and sd.undone_at < span.t1;
$$;
revoke all on function moved_lines(date, date) from public, anon, authenticated;


-- ---------------------------------------------------------------------
-- 3. What the office page asks for
-- ---------------------------------------------------------------------
create or replace function what_moved(p_from date default null, p_to date default null)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  tz constant text := 'America/Indiana/Indianapolis'; v_start constant date := date '2026-10-01';
  a date := coalesce(p_from, p_to); b date := coalesce(p_to, p_from); v_last date; v_before date; v_after date; v_out jsonb;
begin
  if not sees_moved() then
    raise exception 'Only a manager, or someone a manager has given it to, can see What moved.' using errcode = 'insufficient_privilege';
  end if;
  select (e.occurred_at at time zone tz)::date into v_last
    from progress_events e join sheets s on s.id = e.sheet_id join work_orders w on w.id = s.work_order_id join jobs j on j.id = w.job_id and not j.is_test
   where (e.source = 'Tablet' or (e.source is null and e.qty_from is not null)) and e.qty_to is distinct from e.qty_from
     and e.occurred_at >= v_start::timestamp at time zone tz
   order by e.occurred_at desc limit 1;
  if a is null then a := coalesce(v_last, local_today()); b := a; end if;
  if b < a then select b, a into a, b; end if;
  a := greatest(a, v_start); b := greatest(b, v_start);
  select (e.occurred_at at time zone tz)::date into v_before          -- the days with counts either side, so a weekend is one tap
    from progress_events e join sheets s on s.id = e.sheet_id join work_orders w on w.id = s.work_order_id join jobs j on j.id = w.job_id and not j.is_test
   where (e.source = 'Tablet' or (e.source is null and e.qty_from is not null)) and e.qty_to is distinct from e.qty_from
     and e.occurred_at >= v_start::timestamp at time zone tz and e.occurred_at < a::timestamp at time zone tz
   order by e.occurred_at desc limit 1;
  select (e.occurred_at at time zone tz)::date into v_after
    from progress_events e join sheets s on s.id = e.sheet_id join work_orders w on w.id = s.work_order_id join jobs j on j.id = w.job_id and not j.is_test
   where (e.source = 'Tablet' or (e.source is null and e.qty_from is not null)) and e.qty_to is distinct from e.qty_from
     and e.occurred_at >= (b + 1)::timestamp at time zone tz
   order by e.occurred_at limit 1;

  with l as materialized (select * from moved_lines(a, b)),
  sh as (select s.id, s.sheet_number, s.item_code, w.job_id, w.version, w.is_current from sheets s join work_orders w on w.id = s.work_order_id where s.id in (select l.sheet_id from l))
  select jsonb_build_object(
      'from', a, 'to', b, 'start', v_start, 'today', local_today(), 'last_day', v_last, 'day_before', v_before, 'day_after', v_after,
      'departments', (select coalesce(jsonb_agg(jsonb_build_object('key', d.key, 'name', d.name) order by d.sort_order, d.key), '[]') from departments d where not d.log_only),
      'jobs', (select coalesce(jsonb_object_agg(j.id, jsonb_build_object('project_id', j.project_id, 'name', j.name)), '{}') from jobs j where j.id in (select sh.job_id from sh)),
      'sheets', (select coalesce(jsonb_object_agg(sh.id, jsonb_build_object('job', sh.job_id, 'n', sh.sheet_number, 'item', sh.item_code, 'v', case when not sh.is_current then sh.version end)), '{}') from sh),
      'lines', (select coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('d', l.department, 'k', l.kind, 's', l.sheet_id, 'p', l.pieces, 'a', l.was, 'b', l.now_at, 'q', l.of,
                  't', to_char(l.at at time zone tz, 'YYYY-MM-DD"T"HH24:MI'), 'w', l.who, 'm', nullif(l.by_manager, false), 'r', l.route)) order by l.at, l.seq), '[]') from l))
    into v_out;
  return v_out;
end $$;
revoke all on function what_moved(date, date) from public, anon;
grant execute on function what_moved(date, date) to authenticated;


-- ---------------------------------------------------------------------
-- 4. The check
-- ---------------------------------------------------------------------
create or replace function check_what_moved()
returns table (step int, check_name text, result text, if_it_failed text)
language plpgsql set search_path = public as $$   -- not security definer: it switches role to test as a login
declare
  res jsonb := '[]'; msg text; ok boolean; v jsonb; mark bigint; tz constant text := 'America/Indiana/Indianapolis'; dd date := date '2031-03-04';   -- a day nothing real is on
  mgr uuid := '00000000-0000-4000-8000-00000000e751'; sup uuid := '00000000-0000-4000-8000-00000000e752'; bos uuid := '00000000-0000-4000-8000-00000000e753';
  jb uuid; jt uuid; w1 uuid; w2 uuid; wt uuid; s1 uuid; s2 uuid; st uuid; n int;
begin
  ok := not has_function_privilege('anon', 'public.what_moved(date,date)', 'execute') and has_function_privilege('authenticated', 'public.what_moved(date,date)', 'execute')
    and not has_function_privilege('anon', 'public.moved_lines(date,date)', 'execute') and not has_function_privilege('authenticated', 'public.moved_lines(date,date)', 'execute')
    and (select bool_and(provolatile = 's') from pg_proc where oid in ('public.what_moved(date,date)'::regprocedure, 'public.moved_lines(date,date)'::regprocedure));
  ok := ok and not has_function_privilege('authenticated', 'public.set_sees_moved(text,boolean)', 'execute') and not has_function_privilege('anon', 'public.set_sees_moved(text,boolean)', 'execute')
    and (select relrowsecurity from pg_class where oid = 'public.moved_viewers'::regclass)
    and not exists (select 1 from information_schema.role_table_grants where table_schema = 'public' and table_name = 'moved_viewers' and grantee in ('anon', 'authenticated', 'PUBLIC'));
  res := res || check_row(1, 'It needs a login, it can only read, and no login reaches the lines behind it or gives itself the screen', ok, 'A function''s permissions are wrong. Run what_moved.sql again.');

  begin   -- everything below is undone at the end
    insert into auth.users (id, email) values (mgr, 'check-moved-mgr@example.com'), (sup, 'check-moved-sup@example.com'), (bos, 'check-moved-look@example.com');
    insert into profiles (id, full_name, role, departments) values (mgr, 'Moved check (manager)', 'manager', '{}'), (sup, 'Moved check (supervisor)', 'supervisor', '{cnc,full_custom}'), (bos, 'Moved check (look-up)', 'supervisor', '{}');
    update profiles set look_up = true where id = bos;
    insert into jobs (monday_item_id, project_id, name, is_active, phase) values (-9997501, 'PROJ-9997501', 'What moved check - undone automatically', true, 'In Production') returning id into jb;
    insert into jobs (monday_item_id, project_id, name, is_active, phase, is_test) values (-9997502, 'TEST-MOVED', 'What moved check', true, 'In Production', true) returning id into jt;
    insert into work_orders (job_id, version, is_current) values (jb, 1, false) returning id into w1;
    insert into work_orders (job_id, version, is_current) values (jb, 2, true) returning id into w2;
    insert into work_orders (job_id) values (jt) returning id into wt;
    insert into sheets (work_order_id, sheet_number, qty, item_code) values (w1, 1, 9, 'OLD-01') returning id into s1;
    insert into sheets (work_order_id, sheet_number, qty, item_code) values (w2, 1, 9, 'NEW-01') returning id into s2;
    insert into sheets (work_order_id, sheet_number, qty) values (wt, 1, 9) returning id into st;
    insert into progress_events (sheet_id, department, qty_from, qty_to, actor, source, occurred_at) values
      (s1, 'cnc', 0, 5,    sup, 'Tablet',               (dd + time '00:05') at time zone tz),       -- just inside the day, an older work order
      (s2, 'cnc', null, 5, sup, 'Work order upload',    (dd + time '08:00') at time zone tz),       -- came with an upload
      (s2, 'cnc', 5, 9,    sup, 'Tablet',               (dd + time '08:01') at time zone tz),
      (s2, 'cnc', 9, 7,    sup, 'Tablet',               (dd + time '09:00') at time zone tz),       -- put back down
      (s2, 'cnc', 7, 9,    mgr, 'Manager adjustment',   (dd + time '10:00') at time zone tz),
      (s2, 'cnc', 0, 9,    null, 'Catch-up from Monday', (dd + time '11:00') at time zone tz),
      (s2, 'sanding', 0, 9, sup, 'Not needed — sent straight to Finishing', (dd + time '11:00') at time zone tz),
      (s2, 'cnc', 9, 9,    sup, 'Tablet',               (dd + time '11:30') at time zone tz),       -- nothing moved
      (st, 'cnc', 0, 9,    sup, 'Tablet',               (dd + time '12:00') at time zone tz),       -- a test job
      (s2, 'full_custom', 0, 9, sup, 'Tablet',          (dd + time '23:55') at time zone tz),       -- just inside the day
      (s2, 'cnc', 0, 3,    sup, 'Tablet',               (dd + 1 + time '00:05') at time zone tz);   -- the next day
    insert into sheet_sends (job_id, sheet_id, sheet_number, from_dept, route, qty_sent, sent_by_name, sent_at, undone_at, undone_by_name) values
      (jb, s2, 1, 'full_custom', 'sanding', 4,    'Sender', (dd + time '13:00') at time zone tz, null, null),
      (jb, s2, 1, 'full_custom', 'sanding', 6,    'Sender', (dd + time '14:00') at time zone tz, (dd + time '14:30') at time zone tz, 'Undoer'),
      (jb, s2, 1, 'full_custom', 'sanding', null, 'Sender', (dd + time '15:00') at time zone tz, null, null);

    perform set_config('request.jwt.claims', json_build_object('sub', mgr, 'role', 'authenticated')::text, true);
    execute 'set local role authenticated'; v := what_moved(dd, dd); execute 'reset role';
    select string_agg(concat_ws(' ', right(x ->> 't', 5), x ->> 'k', x ->> 'p'), ', ' order by i) into msg from jsonb_array_elements(v -> 'lines') with ordinality t(x, i) where x ->> 'd' = 'cnc';
    res := res || check_row(2, 'A day''s counts by Indianapolis time: older work orders are in, a count put back is a minus, a manager''s adjustment is marked; uploads, catch-up and test jobs are out',
      msg = '00:05 counted 5, 08:01 counted 4, 09:00 counted -2, 10:00 adjusted 2' and not exists (select 1 from jsonb_array_elements(v -> 'lines') x where x ->> 'd' = 'sanding'), 'It gave: ' || coalesce(msg, 'nothing'));

    select string_agg(concat_ws(' ', right(x ->> 't', 5), x ->> 'k', x ->> 'p', x ->> 'w'), ', ' order by i) into msg from jsonb_array_elements(v -> 'lines') with ordinality t(x, i) where x ->> 'd' = 'full_custom';
    res := res || check_row(3, 'Counted and sent are separate; a send shows only the pieces it added, and an undone one comes back off',
      msg = '13:00 sent 4 Sender, 14:00 sent 2 Sender, 14:30 sent -2 Undoer, 15:00 sent 5 Sender, 23:55 counted 9 Moved check (supervisor)', 'It gave: ' || coalesce(msg, 'nothing'));

    -- ---- more than 1,000 lines, and the last day with counts
    insert into progress_events (sheet_id, department, qty_from, qty_to, actor, source, occurred_at)
      select s2, 'cnc', 0, 1, sup, 'Tablet', (dd + 7 + time '08:00') at time zone tz + g * interval '10 seconds' from generate_series(1, 2500) g;
    execute 'set local role authenticated'; v := what_moved(); execute 'reset role';
    n := jsonb_array_length(v -> 'lines');
    res := res || check_row(4, 'It opens on the last day with counts, and a long list comes whole', v ->> 'from' = (dd + 7)::text and v ->> 'day_before' = (dd + 1)::text and n = 2500, format('It opened on %s with %s lines.', v ->> 'from', n));

    msg := null;
    begin
      perform set_config('request.jwt.claims', json_build_object('sub', sup, 'role', 'authenticated')::text, true); execute 'set local role authenticated';
      v := what_moved(dd, dd); execute 'reset role'; msg := 'a supervisor can read it';
    exception when insufficient_privilege then execute 'reset role'; end;
    res := res || check_row(5, 'A supervisor is refused, even for their own department', msg is null, msg);

    -- ---- a login that's been given it: this and nothing more, until it's taken back
    msg := null;
    begin
      perform set_config('request.jwt.claims', json_build_object('sub', bos, 'role', 'authenticated')::text, true); execute 'set local role authenticated';
      if sees_moved() then msg := 'a look-up login had it before it was given'; end if;
      begin v := what_moved(dd, dd); msg := concat_ws('; ', msg, 'it read it before it was given'); exception when insufficient_privilege then null; end;
      execute 'reset role'; perform set_config('request.jwt.claims', '', true);
      perform set_sees_moved('Check-Moved-Look@example.com');
      perform set_config('request.jwt.claims', json_build_object('sub', bos, 'role', 'authenticated')::text, true); execute 'set local role authenticated';
      if not sees_moved() or jsonb_array_length(what_moved(dd, dd) -> 'lines') <> 9 then msg := concat_ws('; ', msg, 'it can''t read it once given'); end if;
      select count(*) into n from progress_events; if n > 0 then msg := concat_ws('; ', msg, 'it reads the count history itself'); end if;
      if is_manager() then msg := concat_ws('; ', msg, 'it became a manager'); end if;
      execute 'reset role'; perform set_config('request.jwt.claims', '', true);
      perform set_sees_moved('check-moved-look@example.com', false);
      perform set_config('request.jwt.claims', json_build_object('sub', bos, 'role', 'authenticated')::text, true); execute 'set local role authenticated';
      begin v := what_moved(dd, dd); msg := concat_ws('; ', msg, 'it still reads it after it was taken back'); exception when insufficient_privilege then null; end;
      execute 'reset role';
    exception when others then execute 'reset role'; msg := concat_ws('; ', msg, 'Error: ' || sqlerrm); end;
    res := res || check_row(6, 'A login given What moved gets that and nothing else, and it can be taken back', msg is null, msg);

    raise exception using errcode = 'SF002', message = 'undo';
  exception
    when sqlstate 'SF002' then null;
    when others then
      begin execute 'reset role'; exception when others then null; end;
      res := res || check_row(99, 'The check ran to the end', false, 'It stopped early: ' || sqlerrm);
  end;
  perform set_config('request.jwt.claims', '', true);
  select string_agg(p.full_name, ', ' order by p.full_name) into msg from moved_viewers m join profiles p on p.id = m.profile_id where m.is_on and p.role not in ('manager', 'admin');
  res := res || check_row(7, 'Besides managers, What moved is open to: ' || coalesce(msg, 'nobody yet'), true, null);
  return query select (x ->> 'step')::int, x ->> 'name', x ->> 'result', x ->> 'msg' from jsonb_array_elements(res) x;
end $$;
revoke all on function check_what_moved() from public, anon, authenticated;

select * from check_what_moved();
