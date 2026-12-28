-- =====================================================================
-- tv_week.sql — Finished this week, on the floor TV (28 Dec 2026)
-- HOW TO USE: paste this whole file into a NEW, empty query in the
-- Supabase SQL Editor and click Run. Run order 78. Safe to run twice.
-- Registers itself: one paste, no need to run install_log.sql after it.
-- The last result is the PASS/FAIL table: every row should say PASS.
-- Needs which_database.sql or later (tv_snapshot version 4) and pace.sql.
-- It doesn't matter whether holidays.sql or tv_more_pictures.sql is in yet.
--
-- WHY (Luke, 28 Dec): All work on the floor always got a "huh?". Its
-- percent went down when a job was finished or a new one came in, and a
-- table counted once for every department it goes through.
--
-- WHAT IT DOES
--   tv_week()       the pieces finished this week, day by day, and how many
--                   last week. A piece is finished when the last department
--                   on its sheet (nearly always Assembly / QC) counts it.
--                   Counted once, on the day it was counted; a count put
--                   back takes the piece off the day it was on.
--   tv_snapshot()   sends it, as "week". Added in place; nothing else in it
--                   changes. If metal_cut.sql is ever run again, run this
--                   again after it (the check says so).
-- Not counted, as on the Pace page: a catch-up from Monday, a manager's
-- Advance, a work order upload, test jobs. No names, no department, nothing
-- per person. No table changes and no count is ever written.
-- =====================================================================

do $$ begin
  if to_regprocedure('public.sql_file_register(text,numeric,text,text,text[])') is not null then
    perform sql_file_register('tv_week.sql', 78, 'tv_week', 'check_tv_week', '{}');
  end if;
  if to_regprocedure('public.sql_file_start(text,text[])') is not null then perform sql_file_start('tv_week.sql', '{}'); end if;
end $$;

do $$ begin
  if to_regprocedure('public.pace_week(timestamptz)') is null or to_regclass('public.v_pace_schedules') is null
     or to_regprocedure('public.tv_snapshot(text)') is null or to_regprocedure('public.check_row(integer,text,boolean,text)') is null then
    raise exception 'Run the earlier files first (up to which_database.sql). This file builds on them.';
  end if;
end $$;

-- ---------------------------------------------------------------------
-- 1. The pieces finished, day by day
--    Every piece done now carries the last time its count was reached, so
--    the days always add up to the total and none is ever below zero.
-- ---------------------------------------------------------------------
create or replace function tv_week() returns jsonb
language sql stable security definer set search_path = public as $$
  with w as (select pace_week(now()) as monday),
  touched as (      -- sheets counted since last week's Monday; an old work order's too, so a change order doesn't take finished pieces away
    select distinct e.sheet_id
      from w, progress_events e join sheets s on s.id = e.sheet_id join work_orders o on o.id = s.work_order_id
      join jobs j on j.id = o.job_id and not j.is_test and j.monday_item_id is not null
     where e.occurred_at >= ((w.monday - 7)::timestamp at time zone 'America/Indiana/Indianapolis')
  ),
  last_dept as (    -- metal paint shares Metal's place in the order and comes after it
    select distinct on (sp.sheet_id) sp.sheet_id, sp.department, sp.qty_done
      from touched t join sheet_progress sp on sp.sheet_id = t.sheet_id join departments d on d.key = sp.department and not d.log_only
     order by sp.sheet_id, d.sort_order desc, (d.key = 'metal_paint') desc
  ),
  piece as (
    select distinct on (e.sheet_id, k.n) e.occurred_at, e.source, e.qty_from
      from w, last_dept l
      join progress_events e on e.sheet_id = l.sheet_id and e.department = l.department
      cross join lateral generate_series(coalesce(e.qty_from, 0) + 1, least(e.qty_to, l.qty_done)) k(n)
     where e.occurred_at >= ((w.monday - 7)::timestamp at time zone 'America/Indiana/Indianapolis')
     order by e.sheet_id, k.n, e.id desc
  ),
  per_day as (
    select (occurred_at at time zone 'America/Indiana/Indianapolis')::date as day, count(*)::int as n
      from piece where source = 'Tablet' or (source is null and qty_from is not null)
     group by 1
  ),
  days as (         -- Assembly / QC's working days, and any other day something was finished
    select (w.monday + g.i)::date as day, coalesce(p.n, 0) as n
      from w cross join generate_series(0, 6) g(i) left join per_day p on p.day = w.monday + g.i
     where p.n > 0 or (g.i + 1) = any (coalesce((select s.days from v_pace_schedules s where s.department = 'assembly_qc'), '{1,2,3,4}'))
  )
  select jsonb_build_object(
    'total', (select coalesce(sum(n), 0) from days),
    'last',  (select coalesce(sum(p.n), 0) from per_day p, w where p.day < w.monday),
    'days',  coalesce((select jsonb_agg(jsonb_build_object('day', day, 'n', n) order by day) from days), '[]'::jsonb))
$$;
revoke all on function tv_week() from public, anon, authenticated;      -- only tv_snapshot() asks it, once the TV's link is checked

-- ---------------------------------------------------------------------
-- 2. The TV's snapshot sends it
-- ---------------------------------------------------------------------
do $$
declare d text := pg_get_functiondef('public.tv_snapshot(text)'::regprocedure);
        was constant text := '''version'', 4,'; now_ constant text := '''version'', 4, ''week'', tv_week(),';
begin
  if position('tv_week()' in d) > 0 then return; end if;
  if (length(d) - length(replace(d, was, ''))) / length(was) <> 1 then raise exception 'Stop: tv_snapshot isn''t the version this file knows. Nothing was changed. Bring this message to a chat.'; end if;
  execute replace(d, was, now_);
end $$;

-- ---------------------------------------------------------------------
-- 3. The check (it undoes everything it tries)
-- ---------------------------------------------------------------------
create or replace function check_tv_week()
returns table (step int, check_name text, result text, if_it_failed text)
language plpgsql set search_path = public as $$   -- not security definer: it switches role to test as the TV
declare
  res jsonb := '[]'; msg text; v jsonb; b jsonb; n int; i int;
  mon date := pace_week(now()); tz constant text := 'America/Indiana/Indianapolis';
  k text := 'check-tv-week-key'; jb uuid; jt uuid; w1 uuid; w2 uuid; s1 uuid; s2 uuid; s3 uuid; s4 uuid; st uuid; mark bigint;
begin
  msg := null;
  if has_function_privilege('anon', 'public.tv_week()', 'execute') or has_function_privilege('authenticated', 'public.tv_week()', 'execute') then msg := 'tv_week is open'; end if;
  if not has_function_privilege('anon', 'public.tv_snapshot(text)', 'execute') then msg := concat_ws('; ', msg, 'the TV lost its list'); end if;
  res := res || check_row(1, 'Nothing new is open without the TV''s link', msg is null, msg);

  begin   -- everything below is undone at the end
    b := tv_week();      -- what's really finished: the check looks only at what it adds to that
    insert into jobs (monday_item_id, project_id, name, is_active, phase) values (-999971, 'TVWEEK-1', 'TV week check', true, 'In Production') returning id into jb;
    insert into jobs (monday_item_id, project_id, name, is_active, phase, is_test) values (-999972, 'TEST-TVWEEK', 'TV week check', true, 'In Production', true) returning id into jt;
    insert into work_orders (job_id) values (jb) returning id into w1;
    insert into sheets (work_order_id, sheet_number, qty) values (w1, 1, 6) returning id into s1;
    insert into sheets (work_order_id, sheet_number, qty) values (w1, 2, 4) returning id into s2;
    insert into sheets (work_order_id, sheet_number, qty) values (w1, 3, 5) returning id into s3;
    insert into work_orders (job_id) values (jt) returning id into w2;
    insert into sheets (work_order_id, sheet_number, qty) values (w2, 1, 9) returning id into st;
    perform set_config('shopfloor.source', '', true);
    insert into sheet_progress (sheet_id, department, qty_required, qty_done) values (s1, 'finishing', 6, 0), (s1, 'assembly_qc', 6, 0), (s2, 'milling', 4, 0), (s2, 'finishing', 4, 0),
      (s3, 'assembly_qc', 5, 2), (st, 'assembly_qc', 9, 0);      -- s2 stops at Finishing; s3 arrives with 2 done, as after a change order

    -- ---- 2. the last department counts, on its own day ------------------------------------
    select coalesce(max(id), 0) into mark from progress_events;
    update sheet_progress set qty_done = 6 where sheet_id = s1 and department = 'finishing';       -- not the last department
    update sheet_progress set qty_done = 2 where sheet_id = s1 and department = 'assembly_qc';
    update sheet_progress set qty_done = 4 where sheet_id = s2 and department = 'milling';
    update progress_events set occurred_at = (mon + time '10:00') at time zone tz where id > mark; select max(id) into mark from progress_events;
    update sheet_progress set qty_done = 5 where sheet_id = s1 and department = 'assembly_qc';
    update sheet_progress set qty_done = 4 where sheet_id = s2 and department = 'finishing';       -- the last one on this sheet
    update progress_events set occurred_at = (mon + 1 + time '10:00') at time zone tz where id > mark; select max(id) into mark from progress_events;
    v := tv_week();
    msg := case when (v ->> 'total')::int - (b ->> 'total')::int <> 9 then 'counted ' || ((v ->> 'total')::int - (b ->> 'total')::int) || ', not 9' end;
    for i in 0..1 loop
      n := coalesce((select (x ->> 'n')::int from jsonb_array_elements(v -> 'days') x where x ->> 'day' = (mon + i)::text), 0) - coalesce((select (x ->> 'n')::int from jsonb_array_elements(b -> 'days') x where x ->> 'day' = (mon + i)::text), 0);
      if n <> (array[2, 7])[i + 1] then msg := concat_ws('; ', msg, (array['Monday', 'Tuesday'])[i + 1] || ' has ' || n || ', not ' || (array[2, 7])[i + 1]); end if;
    end loop;
    res := res || check_row(2, 'A piece counts once, when the last department on its sheet counts it, on the day it did', msg is null, msg);

    -- ---- 3. a count put back ---------------------------------------------------------------
    update sheet_progress set qty_done = 3 where sheet_id = s1 and department = 'assembly_qc';
    update progress_events set occurred_at = (mon + 2 + time '10:00') at time zone tz where id > mark; select max(id) into mark from progress_events;
    v := tv_week(); msg := null;
    if (v ->> 'total')::int - (b ->> 'total')::int <> 7 then msg := 'counted ' || ((v ->> 'total')::int - (b ->> 'total')::int) || ', not 7'; end if;
    if exists (select 1 from jsonb_array_elements(v -> 'days') x where (x ->> 'n')::int < 0) or (v ->> 'total')::int <> (select sum((x ->> 'n')::int) from jsonb_array_elements(v -> 'days') x) then msg := concat_ws('; ', msg, 'the days don''t add up'); end if;
    res := res || check_row(3, 'A count put back comes off the day it was on; no day goes below zero and the days add up', msg is null, msg);

    -- ---- 4. what isn't the floor finishing something ------------------------------------------
    b := v;
    perform set_config('shopfloor.source', 'Catch-up from Monday', true); update sheet_progress set qty_done = 4 where sheet_id = s1 and department = 'assembly_qc';
    perform set_config('shopfloor.source', 'Manager adjustment', true);  update sheet_progress set qty_done = 6 where sheet_id = s1 and department = 'assembly_qc';
    perform set_config('shopfloor.source', '', true);
    update sheet_progress set qty_done = 9 where sheet_id = st;
    msg := case when tv_week() is distinct from b then 'it counted one of them' end;
    res := res || check_row(4, 'Not counted: a catch-up from Monday, a manager''s Advance, pieces that came with an upload, test jobs', msg is null, msg);

    -- ---- 5. last week, and a change order -------------------------------------------------------
    select max(id) into mark from progress_events;
    update sheet_progress set qty_done = 5 where sheet_id = s3;
    update progress_events set occurred_at = (mon - 4 + time '10:00') at time zone tz where id > mark;
    v := tv_week(); msg := null;
    if (v ->> 'last')::int - (b ->> 'last')::int <> 3 or v ->> 'total' <> b ->> 'total' then msg := 'last week''s pieces are in the wrong week'; end if;
    update work_orders set is_current = false where id = w1; update jobs set is_active = false where id = jb;
    if tv_week() is distinct from v then msg := concat_ws('; ', msg, 'a change order or a delivered job took finished pieces away'); end if;
    res := res || check_row(5, 'Last week''s pieces stay in last week, and a change order or a delivery takes nothing away', msg is null, msg);

    -- ---- 6. the TV gets it, with its link only ------------------------------------------------------
    insert into app_settings (key, value) values ('secret_tv_key_hash', to_jsonb(encode(sha256(convert_to(k, 'UTF8')), 'hex')))
      on conflict (key) do update set value = excluded.value;
    execute 'set local role anon'; v := tv_snapshot(k); b := tv_snapshot('wrong'); execute 'reset role';
    msg := null;
    if v -> 'week' is null or v -> 'week' is distinct from tv_week() then msg := 'tv_snapshot doesn''t send it. If metal_cut.sql was run again, run tv_week.sql again'; end if;
    if not (v ?& array['ok', 'donut', 'live', 'critical', 'stopped', 'trips', 'home', 'coming', 'pace']) then msg := concat_ws('; ', msg, 'something else is missing from the TV''s list'); end if;
    if b ? 'week' then msg := concat_ws('; ', msg, 'it answers without the link'); end if;
    res := res || check_row(6, 'The floor TV gets it with its own link, beside everything it had', msg is null, msg);

    raise exception 'undo' using errcode = 'P0099';
  exception
    when sqlstate 'P0099' then null;
    when others then
      begin execute 'reset role'; exception when others then null; end;
      res := res || check_row(7, 'The check ran to its end', false, 'It stopped: ' || sqlerrm);
  end;
  perform set_config('shopfloor.source', '', true);
  return query select (q ->> 'step')::int, q ->> 'name', q ->> 'result', q ->> 'msg' from jsonb_array_elements(res) q;
end $$;
revoke all on function check_tv_week() from public, anon, authenticated;

select * from check_tv_week();
