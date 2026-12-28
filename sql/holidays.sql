-- =====================================================================
-- holidays.sql — holiday looks for the tablets and the floor TV (25 Dec 2026)
-- HOW TO USE: paste this whole file into a NEW, empty query in the
-- Supabase SQL Editor and click Run. Run order 76. Safe to run twice.
-- Registers itself: one paste, no need to run install_log.sql after it.
-- The last result is the PASS/FAIL table: every row should say PASS.
--
-- WHAT IT DOES (design: the spec's Animations tab)
-- Eight holidays dress the confetti, the table, the truck and the floor
-- TV. Each starts and ends by itself, every year:
--   holiday_span()       a holiday's first and last day in a year
--   celebrations_now()   what's on today: is it all on, which holiday,
--                        until when. The one place that decides.
--   celebrations()       the same, for the tablets and the office (a
--                        manager also gets the list with each switch)
--   set_celebration()    managers: one holiday on or off, or all of it
--   tv_celebrations()    the same for the floor TV, with the TV's own
--                        link, and the jobs finished in the last 20
--                        minutes: PROJ number and name, nothing else
--   try_holiday()        the TEST project only, from this editor: shows a
--                        holiday today. select try_holiday('newyear');
--                        select try_holiday(); goes back to the real days
-- The switches are one row in app_settings. Everything starts on.
-- WHO: any login with a profile reads what's on; only managers switch;
-- the TV gets in with its secret link and one plain refusal otherwise.
-- It adds the second thing the TV may ask for beside its snapshot and its
-- pictures, so the two safety checks that list those get its name. Nothing
-- else existing changes, and no count is ever written.
-- =====================================================================

do $$ begin
  if to_regprocedure('public.sql_file_register(text,numeric,text,text,text[])') is not null then
    perform sql_file_register('holidays.sql', 76, 'tv_celebrations', 'check_holidays', '{}');
  end if;
  if to_regprocedure('public.sql_file_start(text,text[])') is not null then perform sql_file_start('holidays.sql', '{}'); end if;
end $$;

do $$ begin
  if to_regprocedure('public.which_database()') is null or to_regprocedure('public.has_profile()') is null
     or to_regprocedure('public.tv_photo(text,uuid)') is null then
    raise exception 'Run the earlier files first (up to profile_first.sql). This file builds on them.';
  end if;
end $$;

-- ---------------------------------------------------------------------
-- 1. The days. A one-day holiday runs from the Monday of its week, and New
--    Year's from the 27th to the 5th, so a weekend or a day off never hides it.
-- ---------------------------------------------------------------------
create or replace function holiday_names() returns table (holiday text, sort_order int, name text)
language sql immutable set search_path = public as $$
  values ('newyear', 1, 'New Year''s'), ('valentine', 2, 'Valentine''s Day'), ('patrick', 3, 'St. Patrick''s Day'), ('easter', 4, 'Easter'),
         ('july', 5, 'Fourth of July'), ('halloween', 6, 'Halloween'), ('thanks', 7, 'Thanksgiving'), ('xmas', 8, 'Christmas')
$$;

create or replace function easter_day(p_year int) returns date
language plpgsql immutable set search_path = public as $$
declare a int := p_year % 19; b int := p_year / 100; c int := p_year % 100; h int; l int; m int; n int;
begin   -- the Gregorian calendar's rule
  h := (19 * a + b - b / 4 - (b - (b + 8) / 25 + 1) / 3 + 15) % 30;
  l := (32 + 2 * (b % 4) + 2 * (c / 4) - h - c % 4) % 7;
  m := (a + 11 * h + 22 * l) / 451;
  n := h + l - 7 * m + 114;
  return make_date(p_year, n / 31, n % 31 + 1);
end $$;

/* first and last day of the run that starts in p_year (New Year's 2026 starts 27 Dec 2026) */
create or replace function holiday_span(p_holiday text, p_year int, out first_day date, out last_day date)
language plpgsql immutable set search_path = public as $$
declare d date;
begin
  case p_holiday
    when 'newyear'   then first_day := make_date(p_year, 12, 27); last_day := make_date(p_year + 1, 1, 5);
    when 'valentine' then last_day := make_date(p_year, 2, 14); first_day := date_trunc('week', last_day)::date;
    when 'patrick'   then last_day := make_date(p_year, 3, 17); first_day := date_trunc('week', last_day)::date;
    when 'easter'    then last_day := easter_day(p_year); first_day := last_day - 6;
    when 'july'      then first_day := make_date(p_year, 7, 1); last_day := make_date(p_year, 7, 5);
    when 'halloween' then first_day := make_date(p_year, 10, 25); last_day := make_date(p_year, 10, 31);
    when 'thanks'    then d := make_date(p_year, 11, 1); d := d + (4 - extract(isodow from d)::int + 7) % 7 + 21;   -- the fourth Thursday
                          first_day := d - 3; last_day := d + 2;
    when 'xmas'      then first_day := make_date(p_year, 12, 1); last_day := make_date(p_year, 12, 26);
    else null;
  end case;
end $$;

-- ---------------------------------------------------------------------
-- 2. What's on
-- ---------------------------------------------------------------------
insert into app_settings (key, value) values ('celebrations', '{"all": true, "off": []}') on conflict (key) do nothing;

create or replace function celebrations_now(p_today date default null) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare v_day date := coalesce(p_today, local_today()); v_set jsonb; v_all boolean; v_try jsonb; r record;
begin
  select value into v_set from app_settings where key = 'celebrations';
  v_all := coalesce((v_set ->> 'all')::boolean, true);
  if v_all and p_today is null and which_database() = 'test' then      -- a try on the test project, for the day it was asked for
    select value into v_try from app_settings where key = 'celebrations_try';
    if v_try ->> 'day' = v_day::text then return jsonb_build_object('all', true, 'holiday', v_try ->> 'holiday', 'until', v_day, 'today', v_day); end if;
  end if;
  if v_all then
    select h.holiday, s.last_day into r
      from holiday_names() h cross join generate_series(extract(year from v_day)::int - 1, extract(year from v_day)::int) y cross join lateral holiday_span(h.holiday, y) s
     where v_day between s.first_day and s.last_day and not coalesce(v_set -> 'off', '[]') ? h.holiday
     order by s.last_day limit 1;
  end if;
  return jsonb_build_object('all', v_all, 'holiday', case when v_all then r.holiday end, 'until', case when v_all then r.last_day end, 'today', v_day);
exception when undefined_column or object_not_in_prerequisite_state then      -- all off: r was never filled
  return jsonb_build_object('all', v_all, 'holiday', null, 'until', null, 'today', v_day);
end $$;

create or replace function celebrations() returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare v jsonb; v_day date := local_today(); v_y int := extract(year from local_today())::int; v_off jsonb;
begin
  if not has_profile() then raise exception 'This login has no place in the app yet. Ask the office.' using errcode = 'insufficient_privilege'; end if;
  v := celebrations_now();
  if is_manager() then
    select coalesce(value -> 'off', '[]') into v_off from app_settings where key = 'celebrations';
    v := v || jsonb_build_object('list', (select jsonb_agg(jsonb_build_object('holiday', h.holiday, 'name', h.name, 'on', not coalesce(v_off, '[]') ? h.holiday, 'first_day', n.first_day, 'last_day', n.last_day)
                                                           order by n.last_day)
      from holiday_names() h cross join lateral (select s.first_day, s.last_day from generate_series(v_y - 1, v_y + 1) y cross join lateral holiday_span(h.holiday, y) s
                                                  where s.last_day >= v_day order by s.last_day limit 1) n));      -- each one's next run, soonest first
  end if;
  return v;
end $$;

create or replace function set_celebration(p_what text, p_on boolean) returns text
language plpgsql security definer set search_path = public as $$
declare v jsonb; v_name text;
begin
  if not is_manager() then raise exception 'Only managers switch the celebrations.' using errcode = 'insufficient_privilege'; end if;
  if p_on is null then raise exception 'Say on or off.'; end if;
  select value into v from app_settings where key = 'celebrations' for update;
  v := coalesce(v, '{"all": true, "off": []}');
  if p_what = 'all' then
    v := jsonb_set(v, '{all}', to_jsonb(p_on));
  else
    select h.name into v_name from holiday_names() h where h.holiday = p_what;
    if v_name is null then raise exception 'There is no holiday called %.', coalesce(p_what, 'nothing'); end if;
    v := jsonb_set(v, '{off}', coalesce((select jsonb_agg(x order by x) from (select jsonb_array_elements_text(coalesce(v -> 'off', '[]')) x union select p_what) o where p_on is false or x <> p_what), '[]'));
  end if;
  insert into app_settings (key, value, updated_by_name, updated_at) values ('celebrations', v, my_name(), now())
    on conflict (key) do update set value = excluded.value, updated_by_name = excluded.updated_by_name, updated_at = excluded.updated_at;
  return case when p_what = 'all' then 'The celebrations are ' else v_name || ' is ' end || case when p_on then 'on.' else 'off.' end;
end $$;

-- ---------------------------------------------------------------------
-- 3. The floor TV: the same key check and the same plain refusal as tv_photo()
-- ---------------------------------------------------------------------
create or replace function tv_celebrations(p_key text) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare v_hash text; v jsonb;
begin
  select value #>> '{}' into v_hash from app_settings where key = 'secret_tv_key_hash';
  if v_hash is null or nullif(p_key, '') is null or encode(sha256(convert_to(p_key, 'UTF8')), 'hex') <> v_hash then
    return jsonb_build_object('ok', false);
  end if;
  v := celebrations_now();
  return jsonb_build_object('ok', true) || v || jsonb_build_object('finished', case when (v ->> 'all')::boolean then coalesce((
    select jsonb_agg(jsonb_build_object('project_id', f.project_id, 'job_name', f.name) order by f.at) from (
      select j.project_id, j.name, max(sp.completed_at) as at      -- the jobs tv_snapshot counts: real, in production, with a current work order
        from jobs j join work_orders w on w.job_id = j.id and w.is_current join sheets s on s.work_order_id = w.id
        join sheet_progress sp on sp.sheet_id = s.id join departments d on d.key = sp.department and d.is_live and not d.log_only
       where j.is_active and not j.is_test and j.monday_item_id is not null
       group by j.id, j.project_id, j.name
      having bool_and(sp.qty_done >= sp.qty_required) and max(sp.completed_at) > now() - interval '20 minutes'
       order by max(sp.completed_at) desc limit 5) f), '[]') else '[]' end);
end $$;

-- ---------------------------------------------------------------------
-- 4. Trying one on the test project
-- ---------------------------------------------------------------------
create or replace function try_holiday(p_holiday text default null) returns text
language plpgsql security definer set search_path = public as $$
declare v_name text;
begin
  if which_database() <> 'test' then raise exception 'This is the live project. A holiday can only be tried on the test project.'; end if;
  if p_holiday is null then
    delete from app_settings where key = 'celebrations_try';
    return 'Back to the real days.';
  end if;
  select h.name into v_name from holiday_names() h where h.holiday = p_holiday;
  if v_name is null then raise exception 'There is no holiday called %. They are: %.', p_holiday, (select string_agg(holiday, ', ' order by sort_order) from holiday_names()); end if;
  insert into app_settings (key, value, updated_by_name, updated_at) values ('celebrations_try', jsonb_build_object('holiday', p_holiday, 'day', local_today()), 'the SQL Editor', now())
    on conflict (key) do update set value = excluded.value, updated_at = excluded.updated_at;
  return v_name || ' shows on the test tablet and the test TV page until midnight. The TV page picks it up within a minute, the tablet within five; reopening the app is quicker.';
end $$;

revoke all on function holiday_names(), easter_day(int), holiday_span(text, int), celebrations_now(date), try_holiday(text) from public, anon, authenticated;
revoke all on function celebrations(), set_celebration(text, boolean), tv_celebrations(text) from public, anon, authenticated;
grant execute on function celebrations(), set_celebration(text, boolean) to authenticated;
grant execute on function tv_celebrations(text) to anon, authenticated;

-- ---------------------------------------------------------------------
-- 5. Two safety checks keep a list of what may be asked without a login
--    (check_connector_safety, check_tv_coming). The TV's new question joins
--    it, by name, so anything else that opens up still fails them.
-- ---------------------------------------------------------------------
do $$ declare f text; d text; was constant text := '''tv_snapshot'', ''tv_photo'''; begin
  foreach f in array array['check_connector_safety', 'check_tv_coming'] loop
    d := pg_get_functiondef(to_regprocedure('public.' || f || '()'));
    if position('tv_celebrations' in d) > 0 then continue; end if;
    if d is null or position(was in d) = 0 then raise exception 'Stop: % isn''t the version this file knows. Bring this message to a chat.', f; end if;
    execute replace(d, was, was || ', ''tv_celebrations''');
  end loop;
end $$;

-- ---------------------------------------------------------------------
-- 6. The check (it undoes everything it tries)
-- ---------------------------------------------------------------------
create or replace function check_holidays()
returns table (step int, check_name text, result text, if_it_failed text)
language plpgsql set search_path = public as $$   -- not security definer: it switches role to test as a login
declare
  res jsonb := '[]'; ok boolean; msg text; v jsonb; v2 jsonb; n int; yr int; d date; seen text[];
  mgr uuid := '00000000-0000-4000-8000-00000000c761'; sup uuid := '00000000-0000-4000-8000-00000000c762'; nob uuid := '00000000-0000-4000-8000-00000000c763';
  as_mgr text; as_sup text; as_nob text; k text := 'check-holidays-key'; jb uuid; j2 uuid; wo uuid; sh uuid; dep text;
begin
  -- ---- 1. the days, against the calendar -------------------------------------
  select string_agg(format('%s %s: %s to %s', c.h, c.y, s.first_day, s.last_day), '; ') into msg
    from (values ('newyear', 2026, '2026-12-27'::date, '2027-01-05'::date), ('valentine', 2027, '2027-02-08', '2027-02-14'), ('patrick', 2027, '2027-03-15', '2027-03-17'),
                 ('easter', 2027, '2027-03-22', '2027-03-28'), ('easter', 2028, '2028-04-10', '2028-04-16'), ('easter', 2038, '2038-04-19', '2038-04-25'),
                 ('july', 2027, '2027-07-01', '2027-07-05'), ('halloween', 2027, '2027-10-25', '2027-10-31'), ('thanks', 2027, '2027-11-22', '2027-11-27'),
                 ('thanks', 2030, '2030-11-25', '2030-11-30'), ('xmas', 2027, '2027-12-01', '2027-12-26')) c(h, y, f, l)
    cross join lateral holiday_span(c.h, c.y) s where (s.first_day, s.last_day) is distinct from (c.f, c.l);
  res := res || check_row(1, 'Each holiday''s days are right, Easter and Thanksgiving included', msg is null, msg);

  begin   -- everything below is undone at the end
    insert into auth.users (id, email) values (mgr, 'check-hol-mgr@example.com'), (sup, 'check-hol-sup@example.com'), (nob, 'check-hol-nob@example.com');
    insert into profiles (id, full_name, role, departments) values (mgr, 'Holiday check (manager)', 'manager', '{}'), (sup, 'Holiday check (supervisor)', 'supervisor', '{milling}');
    as_mgr := json_build_object('sub', mgr, 'role', 'authenticated')::text; as_sup := json_build_object('sub', sup, 'role', 'authenticated')::text; as_nob := json_build_object('sub', nob, 'role', 'authenticated')::text;
    delete from app_settings where key = 'celebrations_try';
    update app_settings set value = '{"all": true, "off": []}' where key = 'celebrations';

    -- ---- 2. one at a time, all year, for ten years --------------------------------
    msg := null; seen := '{}';
    for yr in 2026..2035 loop
      select count(*) into n from generate_series(make_date(yr, 1, 1), make_date(yr, 12, 31), interval '1 day') g(x)
        where (select count(*) from holiday_names() h cross join generate_series(yr - 1, yr) y cross join lateral holiday_span(h.holiday, y) s where g.x::date between s.first_day and s.last_day) > 1;
      if n > 0 then msg := concat_ws('; ', msg, yr || ' has ' || n || ' days with two holidays'); end if;
    end loop;
    if celebrations_now('2027-01-03') ->> 'holiday' is distinct from 'newyear' or celebrations_now('2026-12-26') ->> 'holiday' is distinct from 'xmas' or celebrations_now('2026-12-27') ->> 'holiday' is distinct from 'newyear'
       or celebrations_now('2027-01-06') ->> 'holiday' is not null or celebrations_now('2027-06-10') ->> 'holiday' is not null or celebrations_now('2027-11-25') ->> 'holiday' is distinct from 'thanks' then
      msg := concat_ws('; ', msg, 'a day has the wrong holiday'); end if;
    res := res || check_row(2, 'Never two holidays on one day, New Year''s carries over into January, and an ordinary day has none', msg is null, msg);

    -- ---- 3. the switches --------------------------------------------------------
    perform set_config('request.jwt.claims', as_mgr, true);
    perform set_celebration('halloween', false); perform set_celebration('halloween', false); perform set_celebration('xmas', false);
    ok := celebrations_now('2027-10-30') ->> 'holiday' is null and celebrations_now('2027-12-10') ->> 'holiday' is null and celebrations_now('2027-07-04') ->> 'holiday' = 'july';
    perform set_celebration('xmas', true);
    ok := ok and celebrations_now('2027-12-10') ->> 'holiday' = 'xmas' and celebrations_now('2027-10-30') ->> 'holiday' is null;
    perform set_celebration('all', false);
    ok := ok and celebrations_now('2027-12-10') = '{"all": false, "holiday": null, "until": null, "today": "2027-12-10"}'::jsonb;
    perform set_celebration('all', true);
    ok := ok and celebrations_now('2027-12-10') ->> 'holiday' = 'xmas' and celebrations_now('2027-10-30') ->> 'holiday' is null;
    res := res || check_row(3, 'A holiday switched off never shows, the rest carry on, and all off then on again keeps each switch', ok, 'A switch did the wrong thing. Run holidays.sql again.');
    v := celebrations() -> 'list';
    ok := jsonb_array_length(v) = 8 and (select bool_and((x ->> 'last_day')::date >= local_today() and (x ->> 'first_day')::date <= (x ->> 'last_day')::date) from jsonb_array_elements(v) x)
      and (select count(*) from jsonb_array_elements(v) x where not (x ->> 'on')::boolean) = 1;
    res := res || check_row(4, 'The office''s list has all eight, each with its next days and its switch', ok, 'The list is wrong: ' || left(v::text, 200));

    -- ---- 5. who -----------------------------------------------------------------
    begin
      msg := null;
      perform set_config('request.jwt.claims', as_sup, true); execute 'set local role authenticated';
      v := celebrations(); if v ? 'list' or not v ? 'holiday' then msg := 'a supervisor gets the wrong answer'; end if;
      begin perform set_celebration('all', false); msg := concat_ws('; ', msg, 'a supervisor switched it'); exception when insufficient_privilege then null; end;
      update app_settings set value = '{"all": false}' where key = 'celebrations'; get diagnostics n = row_count; if n > 0 then msg := concat_ws('; ', msg, 'a supervisor wrote the setting directly'); end if;
      execute 'reset role';
    exception when insufficient_privilege then execute 'reset role'; when others then execute 'reset role'; msg := 'Error: ' || sqlerrm; end;
    begin
      perform set_config('request.jwt.claims', as_nob, true); execute 'set local role authenticated';
      begin v := celebrations(); msg := concat_ws('; ', msg, 'a login with no profile reads it'); exception when insufficient_privilege then null; end;
      execute 'reset role';
    exception when others then execute 'reset role'; msg := concat_ws('; ', msg, 'Error: ' || sqlerrm); end;
    if has_function_privilege('anon', 'public.celebrations()', 'execute') or has_function_privilege('anon', 'public.set_celebration(text,boolean)', 'execute')
       or has_function_privilege('authenticated', 'public.try_holiday(text)', 'execute') or has_function_privilege('authenticated', 'public.celebrations_now(date)', 'execute')
       or has_function_privilege('anon', 'public.celebrations_now(date)', 'execute') then msg := concat_ws('; ', msg, 'a function is open to the wrong people'); end if;
    res := res || check_row(5, 'Any floor login reads what''s on, only managers switch it, and nobody without a place in the app gets in', msg is null, msg);

    -- ---- 6. the TV ----------------------------------------------------------------
    perform set_config('request.jwt.claims', '', true);
    insert into app_settings (key, value) values ('secret_tv_key_hash', to_jsonb(encode(sha256(convert_to(k, 'UTF8')), 'hex'))) on conflict (key) do update set value = excluded.value;
    select key into dep from departments where is_live and not log_only order by sort_order limit 1;
    insert into jobs (monday_item_id, project_id, name, is_active, phase, delivery_date) values (-999976, 'PROJ-99976', 'Holiday check', true, 'In Production', local_today()) returning id into jb;
    insert into work_orders (job_id) values (jb) returning id into wo;
    insert into sheets (work_order_id, sheet_number, qty, item_code, width, length) values (wo, 1, 3, 'HC-1', 30, 60) returning id into sh;
    insert into sheet_progress (sheet_id, department, qty_required, qty_done) values (sh, dep, 3, 2);
    v := tv_celebrations(k);
    ok := v ->> 'ok' = 'true' and not (v -> 'finished')::text like '%PROJ-99976%';
    update sheet_progress set qty_done = 3 where sheet_id = sh;
    v := tv_celebrations(k);
    ok := ok and v -> 'finished' @> '[{"project_id": "PROJ-99976", "job_name": "Holiday check"}]' and (select bool_and((select count(*) from jsonb_object_keys(x)) = 2) from jsonb_array_elements(v -> 'finished') x)
      and (select array_agg(key order by key) from jsonb_object_keys(v) key) = '{all,finished,holiday,ok,today,until}';
    res := res || check_row(6, 'The TV gets a job once every piece of it is done, by number and name only', ok, 'It sent: ' || left(v::text, 200));
    insert into jobs (monday_item_id, project_id, name, is_active, phase, delivery_date) values (-999977, 'PROJ-99977', 'Holiday check, an hour ago', true, 'In Production', local_today()) returning id into j2;
    insert into work_orders (job_id) values (j2) returning id into wo;
    insert into sheets (work_order_id, sheet_number, qty, item_code, width, length) values (wo, 1, 3, 'HC-1', 30, 60) returning id into sh;
    insert into sheet_progress (sheet_id, department, qty_required, qty_done, completed_at) values (sh, dep, 3, 3, now() - interval '1 hour');
    update jobs set is_test = true where id = jb; v := tv_celebrations(k);
    ok := not (v -> 'finished')::text like '%PROJ-9997%';
    update jobs set is_test = false, is_active = false where id = jb; v := tv_celebrations(k);
    ok := ok and not (v -> 'finished')::text like '%PROJ-9997%';
    v := tv_celebrations('wrong'); v2 := tv_celebrations(null);
    ok := ok and v = '{"ok": false}' and v2 = '{"ok": false}';
    res := res || check_row(7, 'Not an old one, never a test job or one out of production, and nothing at all without the TV''s link', ok, 'The TV was told too much.');

    -- ---- 8. trying one -------------------------------------------------------------
    if which_database() = 'test' then
      perform try_holiday('halloween'); ok := celebrations_now() ->> 'holiday' = 'halloween'; perform try_holiday(); ok := ok and (celebrations_now() ->> 'holiday') is not distinct from (celebrations_now(local_today()) ->> 'holiday');
      msg := 'The try didn''t show, or didn''t end.';
    else
      begin perform try_holiday('halloween'); ok := false; msg := 'A holiday was tried on live.'; exception when raise_exception then ok := true; end;
    end if;
    res := res || check_row(8, 'A holiday can be tried on the test project only', ok, msg);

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
revoke all on function check_holidays() from public, anon, authenticated;

select * from check_holidays();
