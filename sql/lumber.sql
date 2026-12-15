-- =====================================================================
-- lumber.sql — lumber pulls: the database for Sam's page (12 Dec 2026)
--
-- Build 1 of the Lumber pulls tab in the build spec. Every table is
-- started at the lumber tablet: the page lists the tables waiting for
-- lumber by Milling's finish-by date, plans a cut list for the one in
-- hand against every job waiting, the offcut rack and the history, and
-- records what was really pulled. This file is the database under it:
--
--  1. Three switches, per database: on for test, off for live until Luke
--     turns each one on (select lumber_switch('inventory', true);).
--       inventory  — Inventory's month-end comes from the pulls (the Not
--                    pulled ticks go for sheets uploaded after the switch
--                    went on), Full Custom's pulls come out of Milling's
--                    scrap rate, and deliveries take a bundle range
--       drop       — the drop page saves each top's sizes from the job zip
--       purchasing — Purchasing shows the buying estimate and reorder flag
--  2. The Lumber login: a login of its own, made with
--     select set_lumber_login('address');  It has no floor department, so
--     the TV, Pace, finish-by dates and the checks don't change. It reads
--     what the lumber page needs and records pulls, nothing else.
--     Who's pulling wood: a list the managers keep; every pull names one.
--     (14 Dec) The Lumber tab: select set_lumber_tab('address'); gives a
--     floor login (Sam's) a Lumber tab on the tablet app, first in its list,
--     that opens the same page inside the app; it keeps its departments.
--     Managers have it too. It shows while the inventory switch is on.
--  3. Bundle ranges (7/8', 11/12' …), the rules to tune (13% allowance,
--     6 weeks, long-stock premiums …), and the 13'+ minimums.
--  4. The table history and the offcut sizes it gives (rack targets).
--  5. Each top's sizes, from the job zip (sheet_tops); a sheet without
--     them falls back to the sizes Inventory's scrap rate reads.
--  6. On hand by bundle range = the latest count + deliveries since −
--     pulls since. Pulls, the offcut rack, Can't use these and releases
--     are entries: nothing is deleted; Undo and Entered by mistake mark
--     them, and they stop counting.
--  7. The list of tables waiting and everything the page needs, in one
--     call: lumber_data().
--  8. The page's writes: a cut list pulled, Undo, Entered by mistake, the
--     rack (Not there, That's all there was, Add an offcut), a release.
--  9. The office's flags and the export (one row per cut-list line), and
--     Purchasing's buying estimate (lumber_buying(), from Purchasing's own buys).
-- 10. Month-end from the pulls (behind the inventory switch).
-- 11. check_lumber(): every row should say PASS.
-- 12. Extra tops (build 3, 13 Dec): a top that failed or was left over gets
--     the next S- number from a manager (lumber_extra_log(); never reused),
--     a label and a place on the extra-tops rack. The lumber page offers one
--     that fits before any lumber: the same wood, at least as thick (any
--     thicker), each way the same size or at least ½" bigger (the extra_trim
--     rule), grain never turned, rounds counted across, least waste first.
--     Use it is a pull line of its own (source extra): the sheet counts as
--     started, nothing comes off on hand, Undo and Entered by mistake put the
--     top back. Won't work (one table) and Not there are the floor's; only a
--     manager logs or throws out a top. lumber_extra_tally(): the count, the
--     reclaimed percentage first. Logging is a record only: remakes are made
--     as before and no sheet's count changes.
--
-- On the test database only, on hand starts from the 30 Nov count file.
-- On live it starts from the latest lumber count marked done on the
-- Inventory page, and every later count resets it.
--
-- Floor lane. Run order 69. Replaces v_inv_pool, v_inv_scrap and
-- inv_close_month_now() from inventory.sql (which already stops) and
-- check_inventory() from checks_clean.sql: with the inventory switch on,
-- check_inventory() tries the Not pulled ticks with the switch off.
-- Safe to run twice. Registers itself: one paste. Ends with check_lumber().
-- =====================================================================

do $$ begin
  if to_regprocedure('public.sql_file_register(text,numeric,text,text,text[])') is not null then
    perform sql_file_register('lumber.sql', 69, 'lumber_pull_save', 'check_lumber', '{inventory.sql,checks_clean.sql}');
  end if;
  if to_regprocedure('public.sql_file_start(text,text[])') is not null then perform sql_file_start('lumber.sql', '{inventory.sql,checks_clean.sql}'); end if;
end $$;

do $$ begin
  if to_regprocedure('public.which_database()') is null or to_regprocedure('public.has_profile()') is null
     or to_regprocedure('public.inv_top(text,text,text,text,integer)') is null then
    raise exception 'Run the earlier files first (up to profile_first.sql). This file builds on them.';
  end if;
end $$;


-- ---------------------------------------------------------------------
-- 1. The switches
-- ---------------------------------------------------------------------
create table if not exists lumber_switches (
  key         text primary key check (key in ('inventory', 'drop', 'purchasing')),
  is_on       boolean not null,
  set_by_name text not null,
  set_at      timestamptz not null default now()
);
-- on for test, off for live; a second run never changes a switch Luke has set
insert into lumber_switches (key, is_on, set_by_name)
select k, which_database() = 'test', 'Starting value (on for test, off for live)'
  from unnest(array['inventory', 'drop', 'purchasing']) k
on conflict (key) do nothing;

create or replace function lumber_on(p_key text) returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce((select is_on from lumber_switches where key = p_key), false);
$$;
-- when a switch was last turned on (null while it's off)
create or replace function lumber_on_since(p_key text) returns timestamptz
language sql stable security definer set search_path = public as $$
  select set_at from lumber_switches where key = p_key and is_on;
$$;

-- SQL Editor only:  select lumber_switch('inventory', true);
create or replace function lumber_switch(p_key text, p_on boolean) returns text
language plpgsql security definer set search_path = public as $$
begin
  if not exists (select 1 from lumber_switches where key = p_key) then
    raise exception 'There''s no switch called %. The switches are inventory, drop and purchasing.', coalesce(p_key, '(blank)');
  end if;
  update lumber_switches set is_on = coalesce(p_on, false), set_by_name = my_name(), set_at = now() where key = p_key;
  return case p_key
    when 'inventory' then case when p_on then 'Inventory now takes month-end from the lumber pulls for sheets uploaded from now on, takes Full Custom''s pulls out of Milling''s scrap rate, and asks each lumber delivery for its bundle range.'
                               else 'Inventory is back to the Not pulled ticks, and deliveries need no bundle range.' end
    when 'drop' then case when p_on then 'The drop page now saves each top''s sizes from a job''s zip.' else 'The drop page no longer saves tops'' sizes.' end
    else case when p_on then 'Purchasing now shows the lumber buying estimate and the reorder flag.' else 'Purchasing no longer shows the lumber buying estimate.' end
  end;
end $$;


-- ---------------------------------------------------------------------
-- 2. The Lumber login, and who's pulling wood
-- ---------------------------------------------------------------------
create table if not exists lumber_logins (
  user_id     uuid primary key references profiles(id),
  active      boolean not null default true,
  set_by_name text not null,
  set_at      timestamptz not null default now()
);

create or replace function am_lumber() returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from lumber_logins l join profiles p on p.id = l.user_id
                  where l.user_id = auth.uid() and l.active and p.active);
$$;
-- 14 Dec: the Lumber tab. A floor login (Sam's, say) can be given a Lumber tab on the tablet app, first in its list, beside
-- its own departments: it opens the same lumber page inside the app. Lumber isn't a floor department (no counts, no TV,
-- Pace or finish-by dates), and the login keeps its departments. Managers have the tab too. It shows while the inventory
-- switch is on, so live's tablets don't change until Luke turns lumber on.   select set_lumber_tab('address');
create table if not exists lumber_tabs (
  user_id     uuid primary key references profiles(id),
  active      boolean not null default true,
  set_by_name text not null,
  set_at      timestamptz not null default now()
);
create or replace function lumber_tab() returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from lumber_tabs t join profiles p on p.id = t.user_id
                  where t.user_id = auth.uid() and t.active and p.active);
$$;
-- the lumber page: the Lumber login, a login given the Lumber tab, or a manager
create or replace function lumber_ok() returns boolean
language sql stable security definer set search_path = public as $$
  select am_lumber() or lumber_tab() or is_manager();
$$;

-- SQL Editor only. Make the login in Supabase first (Authentication, Add user), then:
--   select set_lumber_login('lumber@…');
create or replace function set_lumber_login(p_email text, p_on boolean default true) returns text
language plpgsql security definer set search_path = public as $$
declare v_user uuid; v profiles;
begin
  select id into v_user from auth.users where lower(email) = lower(trim(p_email));
  if v_user is null then
    raise exception 'No login has the address %. Make it in Supabase first (Authentication, Add user), then run this again.', p_email;
  end if;
  if not coalesce(p_on, true) then
    update lumber_logins set active = false, set_by_name = my_name(), set_at = now() where user_id = v_user;
    return 'That login no longer opens the lumber page.';
  end if;
  select * into v from profiles where id = v_user;
  if v.id is null then
    insert into profiles (id, full_name, role, departments) values (v_user, 'Lumber tablet', 'supervisor', '{}');
  else
    if v.role in ('manager', 'admin') then raise exception '% is a manager. The Lumber login is its own login.', v.full_name; end if;
    if cardinality(coalesce(v.departments, '{}')) > 0 or cardinality(coalesce(v.look_departments, '{}')) > 0 then
      raise exception '% works in or looks at a department on the tablet. The Lumber login has no department: use a login of its own.', v.full_name;
    end if;
    if coalesce(v.look_up, false) then raise exception '% is a look-up login. The Lumber login is its own login.', v.full_name; end if;
    if coalesce(v.schedules_deliveries, false) then raise exception '% schedules deliveries. The Lumber login is its own login.', v.full_name; end if;
    update profiles set active = true where id = v_user;
  end if;
  insert into lumber_logins (user_id, active, set_by_name) values (v_user, true, my_name())
  on conflict (user_id) do update set active = true, set_by_name = excluded.set_by_name, set_at = now();
  return format('%s now opens the lumber page (lumber.html) and nothing else. Add the names of who pulls wood on the lumber page''s Settings, signed in as a manager.',
                coalesce(v.full_name, 'Lumber tablet'));
end $$;

-- SQL Editor only. A floor login gets a Lumber tab on the tablet app (it keeps its departments):
--   select set_lumber_tab('sam@…');          and to take it away:   select set_lumber_tab('sam@…', false);
create or replace function set_lumber_tab(p_email text, p_on boolean default true) returns text
language plpgsql security definer set search_path = public as $$
declare v_user uuid; v profiles;
begin
  select id into v_user from auth.users where lower(email) = lower(trim(p_email));
  if v_user is null then
    raise exception 'No login has the address %. Check the address (it is the one the login signs in with).', p_email;
  end if;
  select * into v from profiles where id = v_user;
  if not coalesce(p_on, true) then
    update lumber_tabs set active = false, set_by_name = my_name(), set_at = now() where user_id = v_user and active;
    return format('%s no longer has the Lumber tab. It goes from the tablet the next time the app is opened.', coalesce(v.full_name, p_email));
  end if;
  if v.id is null then raise exception 'That login has no profile yet. Give it its departments first, then run this again.'; end if;
  if v.role in ('manager', 'admin') then raise exception '% is a manager. Managers already have the Lumber tab.', v.full_name; end if;
  if exists (select 1 from lumber_logins l where l.user_id = v_user and l.active) then
    raise exception '% is the Lumber login. It opens the lumber page by itself.', v.full_name;
  end if;
  if coalesce(v.look_up, false) then raise exception '% is a look-up login. The Lumber tab is for a login that works on the floor.', v.full_name; end if;
  if cardinality(coalesce(v.departments, '{}')) = 0 then
    raise exception '% has no department of its own on the tablet. Give it one first, or make a Lumber login of its own with set_lumber_login.', v.full_name;
  end if;
  if not v.active then raise exception '% is switched off. Switch the login back on first.', v.full_name; end if;
  insert into lumber_tabs (user_id, active, set_by_name) values (v_user, true, my_name())
  on conflict (user_id) do update set active = true, set_by_name = excluded.set_by_name, set_at = now();
  return format('%s now has a Lumber tab on the tablet app, first in its list, beside its own departments. %s',
                v.full_name, case when lumber_on('inventory') then 'It shows the next time the app is opened (or within a few minutes).'
                                  else 'It shows once the inventory switch is on: select lumber_switch(''inventory'', true);' end);
end $$;

-- the tablet app: does this login get the Lumber tab now? (The Lumber login is sent to the lumber page instead.)
create or replace function lumber_tab_shows() returns boolean
language sql stable security definer set search_path = public as $$
  select not am_lumber() and (lumber_tab() or is_manager()) and lumber_on('inventory');
$$;

create table if not exists lumber_pullers (
  id              uuid primary key default gen_random_uuid(),
  name            text not null check (length(trim(name)) between 1 and 40),
  active          boolean not null default true,
  sort_order      int not null default 0,
  added_by_name   text not null,
  added_at        timestamptz not null default now(),
  changed_by_name text,
  changed_at      timestamptz
);
create unique index if not exists lumber_pullers_name_idx on lumber_pullers (lower(trim(name))) where active;

-- managers: add a name (p_id null), rename, or take a name off the list (p_active false). Nothing is deleted.
create or replace function lumber_puller_save(p_id uuid, p_name text, p_active boolean default true) returns jsonb
language plpgsql security definer set search_path = public as $$
declare v lumber_pullers; v_name text := trim(coalesce(p_name, ''));
begin
  if not is_manager() then raise exception 'Only a manager keeps the list of who pulls wood.' using errcode = 'insufficient_privilege'; end if;
  if length(v_name) not between 1 and 40 then raise exception 'Type a name of 1 to 40 letters.'; end if;
  if coalesce(p_active, true) and exists (select 1 from lumber_pullers where active and lower(trim(name)) = lower(v_name) and id is distinct from p_id) then
    raise exception '% is already on the list.', v_name;
  end if;
  if p_id is null then
    insert into lumber_pullers (name, active, sort_order, added_by_name)
    values (v_name, coalesce(p_active, true), coalesce((select max(sort_order) + 1 from lumber_pullers), 1), my_name())
    returning * into v;
  else
    update lumber_pullers set name = v_name, active = coalesce(p_active, true), changed_by_name = my_name(), changed_at = now()
     where id = p_id returning * into v;
    if v.id is null then raise exception 'That name isn''t on the list.'; end if;
  end if;
  return jsonb_build_object('ok', true, 'id', v.id, 'name', v.name, 'active', v.active);
end $$;


-- ---------------------------------------------------------------------
-- 3. Bundle ranges, the rules, the 13'+ minimums
-- ---------------------------------------------------------------------
-- A range is a bundle's lengths: 9/10' (mostly 10', about a fifth 9'), or one length, 8'.
create table if not exists lumber_ranges (
  key        text primary key,
  long_ft    int not null check (long_ft between 3 and 24),
  short_ft   int not null check (short_ft between 3 and 24 and short_ft <= long_ft),
  sort_order int not null
);
insert into lumber_ranges (key, long_ft, short_ft, sort_order)
select k, l, s, l * 10 + (case when l = s then 1 else 0 end)
  from (select n || '''' as k, n as l, n as s from generate_series(4, 20) n
        union all select n || '/' || (n + 1) || '''', n + 1, n from generate_series(4, 19) n) r
on conflict (key) do nothing;

-- the range a counted length belongs to: a whole number of feet is one length (96" → 8'),
-- a half is the bundle either side (114" = 9.5' → 9/10'), the way the count sheets write racks
create or replace function lumber_range_key(p_length_in numeric) returns text
language sql immutable as $$
  select case when p_length_in is null or p_length_in <= 0 then null
              when round(p_length_in / 6) % 2 = 0 then (round(p_length_in / 6) / 2)::int || ''''
              else floor(round(p_length_in / 6) / 2)::int || '/' || ceil(round(p_length_in / 6) / 2)::int || '''' end;
$$;

create table if not exists lumber_rules (
  id          bigint generated always as identity primary key,
  key         text not null,
  value       numeric not null,
  set_by_name text not null,
  set_at      timestamptz not null default clock_timestamp()
);
create index if not exists lumber_rules_key_idx on lumber_rules (key, set_at desc, id desc);

-- the starting values (Lumber pulls tab, 12 Dec), only for a rule that has none yet
create or replace function lumber_rule_limits() returns table (key text, starting numeric, low numeric, high numeric, words text)
language sql immutable as $$
  values ('allowance',  0.13, 0,    0.5, 'Extra width pulled for ripping, jointing and defects (0.13 = 13%)'),
         ('trim',       4,    0,    12,  'Inches lost from each board''s length (usable = length − this)'),
         ('short_share',0.22, 0,    0.5, 'Share of the shorter length in a mixed bundle (0.22 = 22%)'),
         ('keep_weeks', 6,    0,    52,  'Offcut rack target: weeks of each size''s usual use'),
         ('keep_queue', 0.9,  0,    1,   'What a saved end counts for when a waiting job needs that size'),
         ('keep',       0.75, 0,    1,   'What a saved end counts for, for a size the shop makes often, until its rack is half way to its target'),
         ('rack_price', 0.5,  0,    1,   'What cutting from the rack costs against fresh board (the part used)'),
         ('min_line',   4,    0,    24,  'The narrowest cut-list line worth making, in inches of width'),
         ('small_max',  44,   0,    144, 'Thicker offcuts may be planed down only for pieces this long or shorter (inches)'),
         ('prem_11',    0.05, 0,    1,   'Extra cost of 11'' boards (rarer)'),
         ('prem_12',    0.05, 0,    1,   'Extra cost of 12'' boards'),
         ('prem_13',    0.12, 0,    1,   'Extra cost of 13'' boards'),
         ('prem_14',    0.12, 0,    1,   'Extra cost of 14'' boards'),
         ('prem_15',    0.20, 0,    1,   'Extra cost of 15'' boards'),
         ('prem_16',    0.20, 0,    1,   'Extra cost of 16'' boards'),
         ('long_piece', 140,  60,   240, 'Pieces longer than this (inches) may use 13''+ while it is held'),
         ('extra_trim', 0.5,  0,    6,   'An extra top must be at least this much bigger each way than a top cut from it, unless that way is the same size (inches)')
$$;
insert into lumber_rules (key, value, set_by_name)
select l.key, l.starting, 'Starting value' from lumber_rule_limits() l
 where not exists (select 1 from lumber_rules r where r.key = l.key);
-- 14 Dec (Luke): the width allowance starts at 13%, not 15%. A database still on the old starting value moves to 13%;
-- one where a manager has set the allowance on the lumber page keeps theirs. A second run changes nothing.
insert into lumber_rules (key, value, set_by_name)
select 'allowance', 0.13, 'Starting value (13%, 14 Dec)'
  from (select value, set_by_name from lumber_rules where key = 'allowance' order by set_at desc, id desc limit 1) cur
 where cur.value = 0.15 and cur.set_by_name = 'Starting value';

create or replace view v_lumber_rules with (security_invoker = true) as
select distinct on (r.key) r.key, r.value, r.set_by_name, r.set_at, l.starting, l.low, l.high, l.words,
       (select count(*) from lumber_rules h where h.key = r.key) - 1 as changes
  from lumber_rules r join lumber_rule_limits() l on l.key = r.key
 order by r.key, r.set_at desc, r.id desc;

create or replace function lumber_rule(p_key text) returns numeric
language sql stable security definer set search_path = public as $$
  select value from lumber_rules where key = p_key order by set_at desc, id desc limit 1;
$$;

create or replace function lumber_rule_save(p_key text, p_value numeric) returns jsonb
language plpgsql security definer set search_path = public as $$
declare l record;
begin
  if not is_manager() then raise exception 'Only a manager changes the lumber rules.' using errcode = 'insufficient_privilege'; end if;
  select * into l from lumber_rule_limits() x where x.key = p_key;
  if l.key is null then raise exception 'There''s no rule called %.', coalesce(p_key, '(blank)'); end if;
  if p_value is null or p_value < l.low or p_value > l.high then
    raise exception '% has to be between % and %.', l.words, l.low, l.high;
  end if;
  insert into lumber_rules (key, value, set_by_name) values (p_key, p_value, my_name());
  return jsonb_build_object('ok', true, 'key', p_key, 'value', p_value);
end $$;

create table if not exists lumber_minimums (
  id          bigint generated always as identity primary key,
  item_id     uuid not null references inv_items(id),
  board_feet  numeric not null check (board_feet >= 0 and board_feet < 100000),
  set_by_name text not null,
  set_at      timestamptz not null default clock_timestamp()
);
create index if not exists lumber_minimums_idx on lumber_minimums (item_id, set_at desc, id desc);

create or replace view v_lumber_minimums with (security_invoker = true) as
select distinct on (item_id) item_id, board_feet, set_by_name, set_at
  from lumber_minimums order by item_id, set_at desc, id desc;

create or replace function lumber_minimum_save(p_item uuid, p_board_feet numeric) returns jsonb
language plpgsql security definer set search_path = public as $$
declare it inv_items;
begin
  if not is_manager() then raise exception 'Only a manager sets the 13''+ minimums.' using errcode = 'insufficient_privilege'; end if;
  select * into it from inv_items where id = p_item and list_key = 'lumber';
  if it.id is null then raise exception 'Choose a species and thickness.'; end if;
  if p_board_feet is null or p_board_feet < 0 or p_board_feet >= 100000 then raise exception 'Type the board feet of 13''+ to keep back (0 for none).'; end if;
  insert into lumber_minimums (item_id, board_feet, set_by_name) values (p_item, p_board_feet, my_name());
  return jsonb_build_object('ok', true, 'item', it.name, 'board_feet', p_board_feet);
end $$;


-- ---------------------------------------------------------------------
-- 4. The table history and the offcut sizes it gives
-- ---------------------------------------------------------------------
-- Luke's combined history (old records plus the app), 18 Apr 2024 – 7 Dec 2026, grouped by
-- species, shape, size and thickness. Kept in its own table, never as job rows.
create table if not exists lumber_history (
  id              bigint generated always as identity primary key,
  species         text not null,
  shape           text,
  width_in        numeric,
  length_in       numeric,
  thickness_in    numeric,
  thickness_group text,
  start_length_in numeric,
  tops            int not null,
  jobs            int not null,
  first_seen      date,
  last_seen       date
);
insert into lumber_history (species, shape, width_in, length_in, thickness_in, thickness_group, start_length_in, tops, jobs, first_seen, last_seen)
select v.sp, v.shape, v.w, v.l, v.t, v.g, v.s, v.tops, v.jobs, v.f::date, v.la::date
  from (values
  ('Ash', 'Rectangle', 20, 30, 1, '1.0', 32, 430, 2, '2024-05-06', '2025-05-21'),
  ('Maple / Walnut', 'Cutting board', 14, 20, 1.25, '1.18-1.25', 22, 237, 3, '2024-11-07', '2026-06-17'),
  ('Maple', 'Cutting board', 14, 20, 1.25, '1.18-1.25', 22, 195, 3, '2024-11-07', '2026-07-02'),
  ('Maple', 'Rectangle', 30, 60, 1.25, '1.18-1.25', 62, 191, 17, '2025-03-10', '2026-11-11'),
  ('Maple', 'Rectangle', 18, 60, 1.25, '1.18-1.25', 62, 103, 7, '2025-08-11', '2026-11-11'),
  ('Maple', 'Rectangle', 24, 60, 1.25, '1.18-1.25', 62, 89, 10, '2024-08-19', '2026-01-07'),
  ('Ash', 'Rectangle', 12, 36, 1.5, '1.5', 38, 84, 1, '2024-09-25', '2024-09-25'),
  ('Various Species', 'Cutting board', 10, 15, null, '', 17, 80, 1, '2024-08-07', '2024-08-07'),
  ('Maple', 'Rectangle', 30, 84, 1.5, '1.5', 86, 68, 3, '2025-12-31', '2026-11-23'),
  ('Ash', 'Square', 30, 30, 1.25, '1.18-1.25', 32, 54, 2, '2024-12-02', '2026-05-12'),
  ('Ash', 'Rectangle', 30, 60, 1.25, '1.18-1.25', 62, 53, 8, '2024-05-06', '2026-05-19'),
  ('Ash', 'Rectangle', 18, 66, 1.5, '1.5', 68, 51, 1, '2024-06-12', '2024-06-12'),
  ('Ash', 'Round', 36, 36, 1.25, '1.18-1.25', 38, 51, 17, '2024-05-06', '2026-11-09'),
  ('Ash', 'Rectangle', 16, 17, 1, '1.0', 19, 50, 2, '2025-07-07', '2025-11-05'),
  ('Ash', 'Round', 30, 30, 1.25, '1.18-1.25', 32, 45, 10, '2024-12-02', '2026-11-24'),
  ('Maple', 'Square', 36, 36, 1.25, '1.18-1.25', 38, 44, 13, '2024-09-24', '2026-10-16'),
  ('Ash', 'Square', 36, 36, 1.25, '1.18-1.25', 38, 43, 9, '2024-07-09', '2026-09-28'),
  ('Ash', 'Square', 42, 42, 1, '1.0', 44, 42, 1, '2024-04-25', '2024-04-25'),
  ('Maple', 'Rectangle', 24, 72, 1.25, '1.18-1.25', 74, 42, 6, '2025-02-24', '2026-11-11'),
  ('Maple', 'Square', 42, 42, 1.25, '1.18-1.25', 44, 42, 5, '2025-08-11', '2026-11-11'),
  ('Maple / Walnut', 'Cutting board', 12, 18, null, '', 20, 40, 1, '2026-08-20', '2026-08-20'),
  ('Maple', 'Rectangle', 30, 72, 1.25, '1.18-1.25', 74, 37, 14, '2025-01-20', '2026-09-28'),
  ('Ash', 'Round', 24, 24, 1.25, '1.18-1.25', 26, 35, 7, '2025-09-24', '2026-11-04'),
  ('Maple', 'Rectangle', 48, 84, 1.5, '1.5', 86, 32, 4, '2026-04-28', '2026-04-28'),
  ('Ash', 'Rectangle', 36, 84, 1.25, '1.18-1.25', 86, 31, 9, '2025-05-07', '2026-12-02'),
  ('Maple', 'Round', 48, 48, 1.25, '1.18-1.25', 50, 30, 8, '2025-03-06', '2026-11-11'),
  ('Maple', 'Square', 30, 30, 1.25, '1.18-1.25', 32, 29, 3, '2025-01-09', '2025-12-22'),
  ('Maple', 'Round', 54, 54, 1.25, '1.18-1.25', 56, 29, 2, '2025-03-20', '2026-09-28'),
  ('Rift Cut White Oak', 'Rectangle', 30, 72, 1.25, '1.18-1.25', 74, 29, 1, '2026-09-22', '2026-09-22'),
  ('Maple', 'Round', 15, 15, 1.25, '1.18-1.25', 17, 28, 1, '2026-02-02', '2026-02-02'),
  ('Maple', 'Rectangle', 36, 60, 1.25, '1.18-1.25', 62, 28, 3, '2025-01-20', '2025-07-31'),
  ('Rift Cut White Oak', 'Square', 42, 42, 1.25, '1.18-1.25', 44, 27, 1, '2026-02-05', '2026-02-05'),
  ('Maple', 'Round', 42, 42, 1.25, '1.18-1.25', 44, 26, 7, '2025-02-24', '2026-11-23'),
  ('Ash', 'Rectangle', 36, 72, 1.25, '1.18-1.25', 74, 25, 8, '2024-04-25', '2026-07-27'),
  ('Ash', 'Rectangle', 24, 96, 1.25, '1.18-1.25', 98, 24, 2, '2024-12-18', '2025-06-10'),
  ('Maple', 'Round', 40, 40, 1.25, '1.18-1.25', 42, 24, 3, '2024-05-14', '2026-04-30'),
  ('Flat Sawn White Oak', 'Round', 30, 30, 1.25, '1.18-1.25', 32, 23, 5, '2025-09-04', '2026-05-19'),
  ('Ash', 'Rectangle', 14, 18, 1, '1.0', 20, 22, 1, '2026-02-11', '2026-02-11'),
  ('Ash', 'Rectangle', 23, 70, 1.25, '1.18-1.25', 72, 22, 1, '2026-11-24', '2026-11-24'),
  ('Ash', 'Rectangle', 36, 60, 1.5, '1.5', 62, 22, 3, '2024-12-05', '2026-11-09'),
  ('Ash', 'Rectangle', 24, 48, 1.25, '1.18-1.25', 50, 20, 3, '2024-04-18', '2025-05-22'),
  ('Rift Cut White Oak', 'Round', 20, 20, 1.25, '1.18-1.25', 22, 20, 2, '2026-09-22', '2026-09-23'),
  ('Ash', 'Rectangle', 30, 72, 1.25, '1.18-1.25', 74, 19, 5, '2024-05-15', '2026-09-23'),
  ('Ash', 'Round', 42, 42, 1.25, '1.18-1.25', 44, 19, 9, '2024-12-02', '2026-11-24'),
  ('Ash', 'Round', 48, 48, 1.5, '1.5', 50, 18, 3, '2024-04-18', '2025-04-23'),
  ('Maple', 'Round', 14, 14, 1, '1.0', 16, 18, 1, '2026-09-23', '2026-09-23'),
  ('Ash', 'Rectangle', 18, 40, 1, '1.0', 42, 17, 2, '2025-05-21', '2026-12-02'),
  ('Ash', 'Rectangle', 30, 60, 1.5, '1.5', 62, 17, 4, '2025-04-10', '2026-05-12'),
  ('Rift Cut White Oak', 'Square', 30, 30, 1.25, '1.18-1.25', 32, 17, 2, '2026-09-22', '2026-09-23'),
  ('Ash', 'Rectangle', 16, 70, 1.5, '1.5', 72, 16, 1, '2025-03-06', '2025-03-06'),
  ('Ash', 'Square', 19, 19, 1, '1.0', 21, 16, 2, '2025-10-13', '2026-02-10'),
  ('Ash', 'Rectangle', 30, 84, 1.5, '1.5', 86, 16, 2, '2025-04-23', '2025-05-21'),
  ('Ash', 'Rectangle', 36, 96, 1.25, '1.18-1.25', 98, 16, 8, '2024-04-25', '2026-09-28'),
  ('Ash', 'Round', 48, 48, 1, '1.0', 50, 16, 2, '2024-08-14', '2026-03-30'),
  ('Rift Cut White Oak', 'Rectangle', 30, 66, 1.25, '1.18-1.25', 68, 16, 2, '2026-09-22', '2026-09-23'),
  ('Ash', 'Round', 23.75, 23.75, 1.25, '1.18-1.25', 25.75, 15, 1, '2024-12-02', '2024-12-02'),
  ('Ash', 'Rectangle', 36, 60, 1.25, '1.18-1.25', 62, 15, 4, '2024-09-26', '2026-09-23'),
  ('Ash', 'Round', 60, 60, 1.25, '1.18-1.25', 62, 15, 3, '2024-09-04', '2026-06-11'),
  ('Maple', 'Rectangle', 24, 48, 1.25, '1.18-1.25', 50, 15, 6, '2025-01-20', '2026-07-30'),
  ('Quarter Sawn Red Oak', 'Rectangle', 36, 48, 1.25, '1.18-1.25', 50, 15, 1, '2025-02-05', '2025-02-05'),
  ('Ash', 'Rectangle', 12, 150, 1.5, '1.5', 152, 14, 1, '2025-04-10', '2025-04-10'),
  ('Cherry', 'Rectangle', 30, 60, 1.25, '1.18-1.25', 62, 14, 1, '2025-05-01', '2025-05-01'),
  ('Maple', 'Square', 24, 24, null, '', 26, 14, 2, '2025-01-20', '2025-02-24'),
  ('Maple', 'Round', 24, 24, 1.25, '1.18-1.25', 26, 14, 7, '2025-03-04', '2026-12-07'),
  ('Maple', 'Round', 36, 36, 1.25, '1.18-1.25', 38, 14, 9, '2025-03-10', '2026-09-24'),
  ('Ash', 'Rectangle', 18, 100, 1.5, '1.5', 102, 13, 1, '2024-04-25', '2024-04-25'),
  ('Ash', 'Round', 22, 22, 1.25, '1.18-1.25', 24, 13, 1, '2024-12-02', '2024-12-02'),
  ('Ash', 'Round', 60, 60, 1.5, '1.5', 62, 13, 3, '2024-04-18', '2026-01-13'),
  ('Maple', 'Round', 60, 60, 1.25, '1.18-1.25', 62, 13, 5, '2025-07-31', '2026-11-11'),
  ('Ash', 'Round', 15, 15, 1, '1.0', 17, 12, 1, '2024-12-20', '2024-12-20'),
  ('Ash', 'Rectangle', 20, 72, 1.5, '1.5', 74, 12, 2, '2024-10-30', '2025-10-13'),
  ('Maple', 'Rectangle', 21, 40, 1.25, '1.18-1.25', 42, 12, 1, '2025-03-17', '2025-03-17'),
  ('Maple', 'Rectangle', 36, 72, 1.25, '1.18-1.25', 74, 12, 6, '2025-02-24', '2026-10-20'),
  ('Maple', 'Rectangle', 48, 72, 1.25, '1.18-1.25', 74, 12, 5, '2025-06-17', '2025-08-11'),
  ('Ash', 'Rectangle', 20, 96, 1.25, '1.18-1.25', 98, 11, 3, '2024-05-07', '2025-11-14'),
  ('Ash', 'Square', 42, 42, 1.25, '1.18-1.25', 44, 11, 4, '2024-04-26', '2026-09-28'),
  ('Flat Sawn White Oak', 'Rectangle', 14, 18, 1, '1.0', 20, 11, 1, '2026-01-21', '2026-01-21'),
  ('Maple', 'Round', 30, 30, 1.25, '1.18-1.25', 32, 11, 8, '2025-03-04', '2026-10-20'),
  ('Maple', 'Rectangle', 30, 72, 1, '1.0', 74, 11, 2, '2024-09-16', '2026-09-23'),
  ('Maple', 'Square', 48, 48, 1.25, '1.18-1.25', 50, 11, 4, '2024-06-04', '2026-01-23'),
  ('Ash', 'Rectangle', 24, 30, 1, '1.0', 32, 10, 1, '2025-11-05', '2025-11-05'),
  ('Flat Sawn White Oak', 'Round', 24, 24, 1.25, '1.18-1.25', 26, 10, 1, '2025-01-23', '2025-01-23'),
  ('Maple', 'Rectangle', 12, 36, 1, '1.0', 38, 10, 1, '2026-01-23', '2026-01-23'),
  ('Maple', 'Rectangle', 14.6875, 40.125, 0.75, '0.75', 42.125, 10, 1, '2026-08-25', '2026-08-25'),
  ('Maple', 'Rectangle', 18.5, 36, 1.25, '1.18-1.25', 38, 10, 1, '2026-04-30', '2026-04-30'),
  ('Maple', 'Rectangle', 40.125, 14.6875, 0.75, '0.75', 16.6875, 10, 1, '2025-03-26', '2025-03-26'),
  ('Ash', 'Round', 18, 18, 1, '1.0', 20, 9, 3, '2024-05-29', '2026-02-10'),
  ('Ash', 'Rectangle', 30, 60, 1, '1.0', 62, 9, 1, '2024-09-25', '2024-09-25'),
  ('Ash', 'Rectangle', 33, 84, 1.25, '1.18-1.25', 86, 9, 1, '2024-05-07', '2024-05-07'),
  ('Ash', 'Round', 36, 36, 1.5, '1.5', 38, 9, 3, '2024-04-22', '2025-12-30'),
  ('Maple', 'Rectangle', 18, 72, 1.25, '1.18-1.25', 74, 9, 3, '2025-12-31', '2026-09-28'),
  ('Ash', 'Rectangle', 14.5, 96, null, '', 98, 8, 1, '2024-05-07', '2024-05-07'),
  ('Ash', 'Round', 18, 18, 1.25, '1.18-1.25', 20, 8, 2, '2025-10-29', '2026-05-12'),
  ('Ash', 'Rectangle', 18, 42, 1.5, '1.5', 44, 8, 2, '2025-03-20', '2026-06-01'),
  ('Ash', 'Rectangle', 36, 48, 1.25, '1.18-1.25', 50, 8, 3, '2024-12-02', '2026-11-09'),
  ('Cherry', 'Square', 42, 42, 1.5, '1.5', 44, 8, 1, '2026-04-29', '2026-04-29'),
  ('Maple', 'Rectangle', 12, 72, 1.25, '1.18-1.25', 74, 8, 1, '2025-02-24', '2025-02-24'),
  ('Maple', '', 14, 14, 1, '1.0', 16, 8, 1, '2026-05-13', '2026-05-13'),
  ('Maple', 'Rectangle', 18, 72, 1.5, '1.5', 74, 8, 2, '2025-09-08', '2026-07-01'),
  ('Maple', 'Rectangle', 30, 60, 1, '1.0', 62, 8, 1, '2025-08-11', '2025-08-11'),
  ('Maple', 'Rectangle', 48, 96, 1.25, '1.18-1.25', 98, 8, 3, '2025-07-07', '2026-01-07'),
  ('Red Oak', 'Rectangle', 24, 60, 1, '1.0', 62, 8, 1, '2025-06-17', '2025-06-17'),
  ('Walnut', 'Round', 14, 14, 1.25, '1.18-1.25', 16, 8, 1, '2025-06-30', '2025-06-30'),
  ('Walnut', 'Rectangle', 20, 30, 1.5, '1.5', 32, 8, 1, '2026-03-02', '2026-03-02'),
  ('Walnut', 'Rectangle', 20, 42, 1.5, '1.5', 44, 8, 1, '2026-03-02', '2026-03-02'),
  ('Ash', 'Rectangle', 15, 24, null, '', 26, 7, 1, '2025-04-10', '2025-04-10'),
  ('Ash', 'Rectangle', 24, 150, 1.5, '1.5', 152, 7, 1, '2025-04-10', '2025-04-10'),
  ('Ash', 'Rectangle', 42, 96, 1.25, '1.18-1.25', 98, 7, 6, '2025-04-03', '2026-09-28'),
  ('Flat Sawn White Oak', 'Rectangle', 28, 51, 1.25, '1.18-1.25', 53, 7, 2, '2024-05-29', '2026-07-07'),
  ('Flat Sawn White Oak', 'Square', 36, 36, 1.25, '1.18-1.25', 38, 7, 1, '2025-10-01', '2025-10-01'),
  ('Flat Sawn White Oak', 'Round', 36, 36, 1.5, '1.5', 38, 7, 1, '2026-04-06', '2026-04-06'),
  ('Maple', 'Rectangle', 14, 18, 1, '1.0', 20, 7, 2, '2025-10-21', '2026-01-23'),
  ('Maple', 'Round', 20, 20, 1.25, '1.18-1.25', 22, 7, 3, '2026-04-09', '2026-05-11'),
  ('Maple', 'Rectangle', 20, 60, 1, '1.0', 62, 7, 2, '2026-09-23', '2026-09-28'),
  ('Maple', 'Rectangle', 24, 84, 1.25, '1.18-1.25', 86, 7, 2, '2025-03-26', '2026-05-13'),
  ('Maple', 'Rectangle', 36, 96, 1.25, '1.18-1.25', 98, 7, 3, '2025-03-20', '2026-04-08'),
  ('Red Oak', 'Rectangle', 30, 48, 1, '1.0', 50, 7, 1, '2025-06-18', '2025-06-18'),
  ('Ash', 'Rectangle', 20, 168, 1.25, '1.18-1.25', 170, 6, 2, '2024-07-09', '2024-10-28'),
  ('Ash', 'Square', 36, 36, 1, '1.0', 38, 6, 1, '2025-07-24', '2025-07-24'),
  ('Ash', 'Rectangle', 42, 100, 1.5, '1.5', 102, 6, 1, '2024-04-25', '2024-04-25'),
  ('Ash', 'Round', 54, 54, 1.25, '1.18-1.25', 56, 6, 1, '2024-05-14', '2024-05-14'),
  ('Flat Sawn White Oak', 'Hexagon', 15, 15, 1, '1.0', 17, 6, 1, '2026-03-26', '2026-03-26'),
  ('Maple', 'Round', 16, 16, 1, '1.0', 18, 6, 2, '2025-01-09', '2025-11-13'),
  ('Maple', 'Rectangle', 16, 60, 1.5, '1.5', 62, 6, 1, '2026-09-23', '2026-09-23'),
  ('Maple', 'Square', 19, 19, 1, '1.0', 21, 6, 1, '2025-08-11', '2025-08-11'),
  ('Maple', 'Square', 25, 24.5, 1, '1.0', 26.5, 6, 1, '2026-04-06', '2026-04-06'),
  ('Maple', 'Rectangle', 42, 96, 1.25, '1.18-1.25', 98, 6, 4, '2025-04-23', '2026-01-07'),
  ('Quarter Sawn Red Oak', 'Rectangle', 36, 72, 1.25, '1.18-1.25', 74, 6, 1, '2025-02-05', '2025-02-05'),
  ('Red Oak', 'Rectangle', 24, 72, 1, '1.0', 74, 6, 1, '2025-06-18', '2025-06-18'),
  ('Walnut', 'Rectangle', 14, 18, null, '', 20, 6, 1, '2025-02-27', '2025-02-27'),
  ('Ash', 'Square', 24, 24, 1.25, '1.18-1.25', 26, 5, 2, '2024-04-18', '2026-09-28'),
  ('Ash', 'Rectangle', 27.5, 32.5, 1.25, '1.18-1.25', 34.5, 5, 1, '2026-11-24', '2026-11-24'),
  ('Ash', 'Rectangle', 27.5, 72, 1.25, '1.18-1.25', 74, 5, 1, '2026-11-24', '2026-11-24'),
  ('Ash', 'Round', 30, 30, 1, '1.0', 32, 5, 4, '2024-04-22', '2025-07-24'),
  ('Ash', 'Rectangle', 42, 120, 1.25, '1.18-1.25', 122, 5, 3, '2026-05-12', '2026-09-28'),
  ('Ash', 'Rectangle', 42, 180, 1.5, '1.5', 182, 5, 2, '2024-12-02', '2025-04-10'),
  ('Cherry', 'Round', 20, 20, 1.25, '1.18-1.25', 22, 5, 1, '2025-04-24', '2025-04-24'),
  ('Cherry', 'Rectangle', 36, 72, 1.25, '1.18-1.25', 74, 5, 2, '2025-11-18', '2026-09-28'),
  ('Maple', 'Rectangle', 18, 108, 1, '1.0', 110, 5, 1, '2026-09-23', '2026-09-23'),
  ('Maple', 'Square', 24, 24, 0.75, '0.75', 26, 5, 3, '2025-04-23', '2025-08-11'),
  ('Maple', 'Rectangle', 30, 48, 1.25, '1.18-1.25', 50, 5, 2, '2025-04-16', '2026-05-11'),
  ('Maple', 'Rectangle', 30, 66, 1.25, '1.18-1.25', 68, 5, 3, '2025-04-23', '2025-08-20'),
  ('Maple', 'Rectangle', 36, 66, 1.25, '1.18-1.25', 68, 5, 3, '2025-08-11', '2026-10-16'),
  ('Maple', 'Rectangle', 42, 96, 1.5, '1.5', 98, 5, 3, '2025-01-23', '2025-08-20'),
  ('Rift Cut White Oak', 'Round', 30, 30, 1.25, '1.18-1.25', 32, 5, 1, '2026-09-22', '2026-09-22'),
  ('Ash', 'L-desk: return', 18, 36, 1.5, '1.5', 38, 4, 1, '2026-09-28', '2026-09-28'),
  ('Ash', 'Rectangle', 18, 60, 1.5, '1.5', 62, 4, 2, '2024-09-18', '2025-06-18'),
  ('Ash', 'Rectangle', 19, 84, 1.25, '1.18-1.25', 86, 4, 1, '2026-04-09', '2026-04-09'),
  ('Ash', 'Round', 20, 20, 1.25, '1.18-1.25', 22, 4, 2, '2026-03-05', '2026-09-28'),
  ('Ash', 'Rectangle', 20, 60, 1.25, '1.18-1.25', 62, 4, 1, '2024-05-07', '2024-05-07'),
  ('Ash', 'Round', 24, 24, 1, '1.0', 26, 4, 4, '2024-04-26', '2026-03-30'),
  ('Ash', 'Rectangle', 24, 30, 1.25, '1.18-1.25', 32, 4, 1, '2026-09-28', '2026-09-28'),
  ('Ash', 'Rectangle', 24, 72, 1.25, '1.18-1.25', 74, 4, 1, '2025-09-08', '2025-09-08'),
  ('Ash', 'L-desk: main', 28, 60, 1.5, '1.5', 62, 4, 1, '2026-09-28', '2026-09-28'),
  ('Ash', 'Rectangle', 28, 132, 1.5, '1.5', 134, 4, 1, '2025-10-01', '2025-10-01'),
  ('Ash', 'Rectangle', 29, 60, 1.25, '1.18-1.25', 62, 4, 1, '2026-11-24', '2026-11-24'),
  ('Ash', 'Rectangle', 30, 48, 1.25, '1.18-1.25', 50, 4, 1, '2024-05-06', '2024-05-06'),
  ('Ash', 'Rectangle', 30, 66, 1.5, '1.5', 68, 4, 3, '2024-04-26', '2026-03-30'),
  ('Ash', 'Rectangle', 32.5, 96, 1.5, '1.5', 98, 4, 1, '2025-05-13', '2025-05-13'),
  ('Ash', 'Rectangle', 32.5, 102, 1.5, '1.5', 104, 4, 1, '2025-05-13', '2025-05-13'),
  ('Ash', 'Round', 36, 36, 1, '1.0', 38, 4, 2, '2025-08-11', '2025-11-05'),
  ('Ash', 'Round', 42, 42, 1, '1.0', 44, 4, 1, '2025-07-24', '2025-07-24'),
  ('Ash', 'Rectangle', 42, 144, 1.5, '1.5', 146, 4, 1, '2025-03-06', '2025-03-06'),
  ('Ash', 'Rectangle', 48, 72, 1.25, '1.18-1.25', 74, 4, 1, '2025-08-11', '2025-08-11'),
  ('Ash', 'Rectangle', 48, 120, 1.5, '1.5', 122, 4, 4, '2024-07-17', '2026-07-27'),
  ('Flat Sawn White Oak', 'Round', 14, 14, 1, '1.0', 16, 4, 1, '2025-12-17', '2025-12-17'),
  ('Maple', '', 12, 19.5, 1, '1.0', 21.5, 4, 1, '2026-02-26', '2026-02-26'),
  ('Maple', 'Rectangle', 15, 42, 1.25, '1.18-1.25', 44, 4, 1, '2026-09-23', '2026-09-23'),
  ('Maple', 'Square', 16.25, 17.5, 1, '1.0', 19.5, 4, 1, '2026-09-23', '2026-09-23'),
  ('Maple', 'Round', 18, 18, 1.25, '1.18-1.25', 20, 4, 3, '2025-03-04', '2026-08-31'),
  ('Maple', 'Rectangle', 20, 20, 1, '1.0', 22, 4, 1, '2026-01-23', '2026-01-23'),
  ('Maple', 'Square', 24, 24, 1.25, '1.18-1.25', 26, 4, 2, '2025-03-26', '2026-09-28'),
  ('Maple', 'U Shaped', 24, 40, 1.25, '1.18-1.25', 42, 4, 1, '2025-04-17', '2025-04-17'),
  ('Maple', '', 24, 72, 1.25, '1.18-1.25', 74, 4, 1, '2025-09-08', '2025-09-08'),
  ('Maple', 'Rectangle', 24, 78, 1.25, '1.18-1.25', 80, 4, 1, '2026-09-24', '2026-09-24'),
  ('Maple', 'Round', 30, 30, 1.5, '1.5', 32, 4, 2, '2025-03-04', '2025-09-17'),
  ('Maple', 'Rectangle', 36, 12, 1.25, '1.18-1.25', 14, 4, 1, '2026-05-11', '2026-05-11'),
  ('Maple', 'Rectangle', 36, 84, 1.5, '1.5', 86, 4, 1, '2026-12-07', '2026-12-07'),
  ('Maple', 'Rectangle', 42, 90, 1.25, '1.18-1.25', 92, 4, 1, '2025-02-24', '2025-02-24'),
  ('Quarter Sawn Red Oak', 'Round', 36, 36, 1.25, '1.18-1.25', 38, 4, 1, '2025-02-05', '2025-02-05'),
  ('Rift Cut White Oak', 'Square', 36, 36, 1.25, '1.18-1.25', 38, 4, 1, '2026-09-22', '2026-09-22'),
  ('Rift Cut White Oak', 'Round', 48, 48, 1.25, '1.18-1.25', 50, 4, 2, '2026-05-26', '2026-09-22'),
  ('Walnut', 'Rectangle', 20, 96, 1.5, '1.5', 98, 4, 1, '2026-03-02', '2026-03-02'),
  ('Walnut', 'Round', 21, 21, 1.25, '1.18-1.25', 23, 4, 1, '2026-03-19', '2026-03-19'),
  ('Walnut', 'Round', 30, 30, 1.25, '1.18-1.25', 32, 4, 4, '2025-09-04', '2026-08-31'),
  ('Ash', 'Rectangle', 15, 93, 1.25, '1.18-1.25', 95, 3, 1, '2024-11-26', '2024-11-26'),
  ('Ash', 'Square', 18, 18, 1.25, '1.18-1.25', 20, 3, 1, '2026-04-27', '2026-04-27'),
  ('Ash', 'Rectangle', 18, 48, null, '', 50, 3, 1, '2024-04-22', '2024-04-22'),
  ('Ash', 'Rectangle', 18, 48, 1.25, '1.18-1.25', 50, 3, 2, '2026-05-12', '2026-11-04'),
  ('Ash', 'Square', 21, 21, 1, '1.0', 23, 3, 1, '2024-04-22', '2024-04-22'),
  ('Ash', 'Rectangle', 24, 36, 1.25, '1.18-1.25', 38, 3, 1, '2026-09-28', '2026-09-28'),
  ('Ash', 'Rectangle', 24, 60, 1.5, '1.5', 62, 3, 3, '2025-04-23', '2026-07-17'),
  ('Ash', 'Rectangle', 24, 70, 1.5, '1.5', 72, 3, 2, '2025-04-30', '2026-07-28'),
  ('Ash', 'Rectangle', 30, 42, 1.5, '1.5', 44, 3, 3, '2025-05-01', '2026-01-22'),
  ('Ash', 'Rectangle', 30, 48, 1.5, '1.5', 50, 3, 2, '2024-07-17', '2025-03-13'),
  ('Ash', 'Rectangle', 36, 72, 1.5, '1.5', 74, 3, 2, '2024-12-02', '2025-12-30'),
  ('Ash', 'Round', 42, 42, 1.5, '1.5', 44, 3, 2, '2024-04-22', '2025-12-22'),
  ('Ash', 'Rectangle', 42, 144, 1.25, '1.18-1.25', 146, 3, 2, '2025-04-10', '2025-08-18'),
  ('Ash', 'Round', 48, 48, 1.25, '1.18-1.25', 50, 3, 3, '2025-05-07', '2026-05-19'),
  ('Ash', 'Rectangle', 48, 144, 1.5, '1.5', 146, 3, 3, '2024-04-25', '2025-08-11'),
  ('Ash', 'Rectangle', 54, 156, 1.25, '1.18-1.25', 158, 3, 1, '2026-07-27', '2026-07-27'),
  ('Cherry', 'Rectangle', 24, 42, 1.5, '1.5', 44, 3, 1, '2025-04-24', '2025-04-24'),
  ('Cherry', 'Rectangle', 36, 120, 1.5, '1.5', 122, 3, 1, '2025-05-01', '2025-05-01'),
  ('Cherry', 'Round', 42, 42, 1.5, '1.5', 44, 3, 1, '2025-05-01', '2025-05-01'),
  ('Cherry', 'Round', 48, 48, 1.5, '1.5', 50, 3, 1, '2025-05-01', '2025-05-01'),
  ('Flat Sawn White Oak', 'Rectangle', 4, 85, 1, '1.0', 87, 3, 1, '2025-02-03', '2025-02-03'),
  ('Flat Sawn White Oak', 'Rectangle', 18, 96, 1.5, '1.5', 98, 3, 1, '2026-05-19', '2026-05-19'),
  ('Flat Sawn White Oak', 'Rectangle', 36, 96, 1.5, '1.5', 98, 3, 3, '2025-01-27', '2025-08-20'),
  ('Maple', 'Rectangle', 18, 66, 1.25, '1.18-1.25', 68, 3, 1, '2026-11-03', '2026-11-03'),
  ('Maple', 'Rectangle', 20, 60, 1.5, '1.5', 62, 3, 2, '2025-03-04', '2025-08-13'),
  ('Maple', 'Rectangle', 24, 36, 1.25, '1.18-1.25', 38, 3, 1, '2026-09-28', '2026-09-28'),
  ('Maple', 'Rectangle', 24, 48, 1, '1.0', 50, 3, 2, '2024-04-23', '2026-01-23'),
  ('Maple', 'Rectangle', 30, 56, 1.25, '1.18-1.25', 58, 3, 1, '2025-05-01', '2025-05-01'),
  ('Maple', 'Rectangle', 30, 72, 1.5, '1.5', 74, 3, 2, '2024-10-14', '2025-07-24'),
  ('Maple', 'Rectangle', 42, 72, 1.25, '1.18-1.25', 74, 3, 2, '2025-07-31', '2026-08-05'),
  ('Maple', 'Boat', 42, 84, 1.25, '1.18-1.25', 86, 3, 1, '2025-12-22', '2025-12-22'),
  ('Maple', 'Rectangle', 48, 120, 1.25, '1.18-1.25', 122, 3, 2, '2024-06-11', '2026-09-23'),
  ('Maple', 'Rectangle', 50, 144, 1.5, '1.5', 146, 3, 1, '2025-03-04', '2025-03-04'),
  ('Maple', 'Rectangle', 60, 132, 1.5, '1.5', 134, 3, 1, '2024-11-22', '2024-11-22'),
  ('Maple', 'Round', 72, 72, 1.25, '1.18-1.25', 74, 3, 1, '2025-12-22', '2025-12-22'),
  ('Red Oak', 'Round', 18, 18, 1, '1.0', 20, 3, 1, '2025-06-18', '2025-06-18'),
  ('Rift Cut White Oak', 'Rectangle', 18, 60, 1.25, '1.18-1.25', 62, 3, 1, '2026-02-05', '2026-02-05'),
  ('Rift Cut White Oak', 'Round', 36, 36, 1.25, '1.18-1.25', 38, 3, 1, '2026-09-22', '2026-09-22'),
  ('Rift Cut White Oak', 'Rectangle', 36, 96, 1.25, '1.18-1.25', 98, 3, 1, '2026-09-22', '2026-09-22'),
  ('Tulip', 'Round', 22, 22, 1.5, '1.5', 24, 3, 1, '2024-07-09', '2024-07-09'),
  ('Walnut', 'Round', 36, 36, 1.5, '1.5', 38, 3, 1, '2024-11-07', '2024-11-07'),
  ('Ash', 'Rectangle', 12.25, 115, 1.25, '1.18-1.25', 117, 2, 1, '2024-11-26', '2024-11-26'),
  ('Ash', 'Rectangle', 14.5, 118.5, null, '', 120.5, 2, 1, '2024-05-07', '2024-05-07'),
  ('Ash', 'Rectangle', 18, 72, 1.5, '1.5', 74, 2, 1, '2024-12-02', '2024-12-02'),
  ('Ash', 'Rectangle', 18, 84, 1.25, '1.18-1.25', 86, 2, 1, '2025-10-29', '2025-10-29'),
  ('Ash', 'Rectangle', 18, 118, 1.5, '1.5', 120, 2, 1, '2026-05-13', '2026-05-13'),
  ('Ash', 'Rectangle', 20, 192, 1.25, '1.18-1.25', 194, 2, 1, '2024-07-09', '2024-07-09'),
  ('Ash', 'Rectangle', 24, 30, null, '', 32, 2, 1, '2025-02-19', '2025-02-19'),
  ('Ash', 'Rectangle', 24, 42, 1, '1.0', 44, 2, 1, '2024-04-22', '2024-04-22'),
  ('Ash', 'Rectangle', 24, 42, 1.25, '1.18-1.25', 44, 2, 1, '2024-08-14', '2024-08-14'),
  ('Ash', 'Rectangle', 24, 90, 1.25, '1.18-1.25', 92, 2, 1, '2024-09-25', '2024-09-25'),
  ('Ash', 'Rectangle', 25.5, 25, 1.25, '1.18-1.25', 27, 2, 1, '2025-01-08', '2025-01-08'),
  ('Ash', 'Round', 28, 28, 1.25, '1.18-1.25', 30, 2, 1, '2025-10-29', '2025-10-29'),
  ('Ash', 'Square', 30, 30, 1.5, '1.5', 32, 2, 2, '2025-03-13', '2025-12-30'),
  ('Ash', 'Rectangle', 30, 54, 1.25, '1.18-1.25', 56, 2, 1, '2025-06-06', '2025-06-06'),
  ('Ash', 'Rectangle', 30, 72, 1, '1.0', 74, 2, 1, '2025-08-11', '2025-08-11'),
  ('Ash', 'Rectangle', 33, 60, 1.25, '1.18-1.25', 62, 2, 1, '2025-06-06', '2025-06-06'),
  ('Ash', 'Rectangle', 33, 108, 1.25, '1.18-1.25', 110, 2, 1, '2024-05-07', '2024-05-07'),
  ('Ash', 'Square', 36, 36, 1.5, '1.5', 38, 2, 1, '2026-06-26', '2026-06-26'),
  ('Ash', 'Rectangle', 36, 70, 1.5, '1.5', 72, 2, 1, '2025-08-27', '2025-08-27'),
  ('Ash', 'Rectangle', 36, 81, 1.5, '1.5', 83, 2, 1, '2024-10-23', '2024-10-23'),
  ('Ash', 'Rectangle', 36, 90, 1.5, '1.5', 92, 2, 1, '2025-10-29', '2025-10-29'),
  ('Ash', 'Custom', 36, 102, 1.25, '1.18-1.25', 104, 2, 1, '2025-11-05', '2025-11-05'),
  ('Ash', 'Rectangle', 40, 82, 1, '1.0', 84, 2, 1, '2025-08-18', '2025-08-18'),
  ('Ash', 'Square', 42, 42, 1.5, '1.5', 44, 2, 1, '2025-06-09', '2025-06-09'),
  ('Ash', 'Rectangle', 42, 60, 1.25, '1.18-1.25', 62, 2, 1, '2025-06-23', '2025-06-23'),
  ('Ash', 'Rectangle', 42, 92, 1.25, '1.18-1.25', 94, 2, 1, '2025-01-22', '2025-01-22'),
  ('Ash', 'Rectangle', 42, 96, 1.5, '1.5', 98, 2, 1, '2024-11-19', '2024-11-19'),
  ('Ash', 'Rectangle', 47, 81.5, 1.5, '1.5', 83.5, 2, 1, '2026-08-13', '2026-08-13'),
  ('Ash', 'Rectangle', 48, 120, 1.25, '1.18-1.25', 122, 2, 2, '2025-05-28', '2026-07-27'),
  ('Ash', 'Rectangle', 48, 144, 1.25, '1.18-1.25', 146, 2, 1, '2025-06-23', '2025-06-23'),
  ('Ash', 'Rectangle', 54, 111, 1.5, '1.5', 113, 2, 1, '2025-04-03', '2025-04-03'),
  ('Ash', 'Rectangle', 54, 168, 1.5, '1.5', 170, 2, 1, '2026-09-28', '2026-09-28'),
  ('Ash', 'D', 60, 60, 1.25, '1.18-1.25', 62, 2, 1, '2025-08-18', '2025-08-18'),
  ('Ash', 'Rectangle', 60, 144, 1.5, '1.5', 146, 2, 1, '2026-04-27', '2026-04-27'),
  ('Ash', 'Rectangle', 60, 168, 1.5, '1.5', 170, 2, 1, '2026-09-23', '2026-09-23'),
  ('Ash', 'Round', 84, 84, 1.25, '1.18-1.25', 86, 2, 1, '2025-02-28', '2025-02-28'),
  ('Cherry', 'Rectangle', 15.5, 44.75, 1.25, '1.18-1.25', 46.75, 2, 1, '2025-05-05', '2025-05-05'),
  ('Cherry', 'Rectangle', 25, 70, 1.25, '1.18-1.25', 72, 2, 1, '2026-02-26', '2026-02-26'),
  ('Cherry', 'Rectangle', 36, 48, 1.5, '1.5', 50, 2, 1, '2025-10-13', '2025-10-13'),
  ('Flat Sawn White Oak', 'Rectangle', 24, 52, 1.25, '1.18-1.25', 54, 2, 1, '2026-10-20', '2026-10-20'),
  ('Flat Sawn White Oak', 'Rectangle', 24, 56, 1.25, '1.18-1.25', 58, 2, 1, '2026-10-20', '2026-10-20'),
  ('Flat Sawn White Oak', 'Rectangle', 24, 60, 1.25, '1.18-1.25', 62, 2, 1, '2026-10-20', '2026-10-20'),
  ('Flat Sawn White Oak', 'Rectangle', 24, 144, 1.5, '1.5', 146, 2, 1, '2024-07-17', '2024-07-17'),
  ('Flat Sawn White Oak', 'Rectangle', 30, 102, 1.25, '1.18-1.25', 104, 2, 1, '2025-09-08', '2025-09-08'),
  ('Flat Sawn White Oak', 'Rectangle', 36, 88, null, '', 90, 2, 2, '2024-08-14', '2025-04-03'),
  ('Flat Sawn White Oak', 'Rectangle', 36, 96, 1.25, '1.18-1.25', 98, 2, 2, '2025-10-21', '2026-01-21'),
  ('Flat Sawn White Oak', 'Rectangle', 42, 72, 1.25, '1.18-1.25', 74, 2, 1, '2026-01-21', '2026-01-21'),
  ('Flat Sawn White Oak', 'Rectangle', 42, 96, 1.5, '1.5', 98, 2, 1, '2026-09-23', '2026-09-23'),
  ('Flat Sawn White Oak', 'Round', 60, 60, 1.25, '1.18-1.25', 62, 2, 1, '2026-05-19', '2026-05-19'),
  ('Hickory', 'Round', 60, 60, 1.5, '1.5', 62, 2, 1, '2025-06-09', '2025-06-09'),
  ('Hickory (Client Provided)', 'Round', 19, 19, 2, '2.0', 21, 2, 2, '2024-08-13', '2024-12-13'),
  ('Maple', 'Round', 16, 16, 1.25, '1.18-1.25', 18, 2, 1, '2026-08-18', '2026-08-18'),
  ('Maple', 'Rectangle', 18, 42, 1.5, '1.5', 44, 2, 1, '2026-04-09', '2026-04-09'),
  ('Maple', 'Rectangle', 18, 48, 1.25, '1.18-1.25', 50, 2, 1, '2026-01-23', '2026-01-23'),
  ('Maple', 'Rectangle', 18, 108, 1.5, '1.5', 110, 2, 1, '2025-09-08', '2025-09-08'),
  ('Maple', 'Rectangle', 18, 264, 1.5, '1.5', 266, 2, 1, '2025-09-08', '2025-09-08'),
  ('Maple', 'Rectangle', 18.5, 91.5, 1.5, '1.5', 93.5, 2, 1, '2025-05-14', '2025-05-14'),
  ('Maple', 'Rectangle', 21, 53, 1.25, '1.18-1.25', 55, 2, 1, '2026-02-26', '2026-02-26'),
  ('Maple', 'Rectangle', 22, 60, 1, '1.0', 62, 2, 1, '2026-09-28', '2026-09-28'),
  ('Maple', 'Rectangle', 24, 85, 1.25, '1.18-1.25', 87, 2, 1, '2025-03-26', '2025-03-26'),
  ('Maple', '', 25.5, 72.5, null, '', 74.5, 2, 1, '2024-04-23', '2024-04-23'),
  ('Maple', 'Rectangle', 30, 54, 1.25, '1.18-1.25', 56, 2, 1, '2026-10-20', '2026-10-20'),
  ('Maple', 'Rectangle', 30, 56, 1, '1.0', 58, 2, 1, '2025-04-16', '2025-04-16'),
  ('Maple', 'Round', 32, 32, 1, '1.0', 34, 2, 2, '2025-01-09', '2025-11-13'),
  ('Maple', 'Rectangle', 36, 120, 1.5, '1.5', 122, 2, 2, '2025-03-06', '2025-07-24'),
  ('Maple', 'Square', 40, 40, 1.25, '1.18-1.25', 42, 2, 1, '2025-03-06', '2025-03-06'),
  ('Maple', 'Rectangle', 42, 66, 1.25, '1.18-1.25', 68, 2, 1, '2025-04-23', '2025-04-23'),
  ('Maple', 'Rectangle', 42, 78, 1.25, '1.18-1.25', 80, 2, 1, '2026-09-28', '2026-09-28'),
  ('Maple', 'Rectangle', 42, 120, 1.5, '1.5', 122, 2, 2, '2025-03-04', '2025-04-28'),
  ('Maple', 'Indiana', 44, 94, 1.5, '1.5', 96, 2, 1, '2024-11-06', '2024-11-06'),
  ('Maple', 'Round', 48, 48, 1.5, '1.5', 50, 2, 2, '2025-06-25', '2025-07-24'),
  ('Maple', 'Rectangle', 48, 96, 1.5, '1.5', 98, 2, 2, '2024-09-18', '2026-05-13'),
  ('Maple', 'Rectangle', 48, 144, 1.5, '1.5', 146, 2, 2, '2025-02-27', '2025-08-11'),
  ('Maple', 'Boat', 54, 144, 1.5, '1.5', 146, 2, 1, '2025-02-24', '2025-02-24'),
  ('Maple', 'Rectangle', 60, 17.5, null, '', 19.5, 2, 2, '2026-04-20', '2026-06-08'),
  ('Quarter Sawn Red Oak', 'Rectangle', 42, 114, 1.25, '1.18-1.25', 116, 2, 1, '2025-02-19', '2025-02-19'),
  ('Rift Cut White Oak', 'Rectangle', 18, 36, 1.25, '1.18-1.25', 38, 2, 1, '2026-02-05', '2026-02-05'),
  ('Rift Cut White Oak', 'Organic', 19, 23, 1, '1.0', 25, 2, 2, '2026-09-22', '2026-09-23'),
  ('Walnut', 'Round', 16, 16, 1, '1.0', 18, 2, 1, '2026-11-18', '2026-11-18'),
  ('Walnut', 'River Rock', 30, 47, 1.25, '1.18-1.25', 49, 2, 2, '2026-02-09', '2026-08-18'),
  ('Walnut', 'Rectangle', 36, 40, null, '', 42, 2, 1, '2024-11-20', '2024-11-20'),
  ('Walnut', 'Rectangle', 36, 72, null, '', 74, 2, 1, '2024-11-20', '2024-11-20'),
  ('Walnut', 'Rectangle', 40, 96, 1.5, '1.5', 98, 2, 1, '2024-05-14', '2024-05-14'),
  ('Walnut', 'Rectangle', 42, 96, 1.5, '1.5', 98, 2, 2, '2024-09-18', '2025-03-26'),
  ('Walnut', 'Rectangle', 42, 120, 1.5, '1.5', 122, 2, 1, '2024-05-14', '2024-05-14'),
  ('Walnut', 'Rectangle', 50, 144, 1.5, '1.5', 146, 2, 1, '2024-05-14', '2024-05-14'),
  ('Ash', 'Rectangle', 12, 22, 1.25, '1.18-1.25', 24, 1, 1, '2026-05-26', '2026-05-26'),
  ('Ash', 'Rectangle', 14, 72, 1.25, '1.18-1.25', 74, 1, 1, '2025-05-29', '2025-05-29'),
  ('Ash', 'Rectangle', 14.5, 72, null, '', 74, 1, 1, '2024-05-07', '2024-05-07'),
  ('Ash', 'Rectangle', 14.75, 33.5, 1.5, '1.5', 35.5, 1, 1, '2026-08-26', '2026-08-26'),
  ('Ash', 'Custom', 15, 82, 1.5, '1.5', 84, 1, 1, '2026-07-15', '2026-07-15'),
  ('Ash', 'Rectangle', 15, 92, 1, '1.0', 94, 1, 1, '2026-07-27', '2026-07-27'),
  ('Ash', 'Round', 16, 16, 1.25, '1.18-1.25', 18, 1, 1, '2025-04-03', '2025-04-03'),
  ('Ash', 'Square', 16.25, 17.5, 1, '1.0', 19.5, 1, 1, '2026-08-24', '2026-08-24'),
  ('Ash', 'Rectangle', 18, 42, null, '', 44, 1, 1, '2025-03-20', '2025-03-20'),
  ('Ash', 'Rectangle', 18, 48, 1.5, '1.5', 50, 1, 1, '2024-12-17', '2024-12-17'),
  ('Ash', 'Rectangle', 18, 56, 1.5, '1.5', 58, 1, 1, '2026-02-23', '2026-02-23'),
  ('Ash', 'Rectangle', 18, 62, 1, '1.0', 64, 1, 1, '2025-04-14', '2025-04-14'),
  ('Ash', 'Rectangle', 18, 96, 1.5, '1.5', 98, 1, 1, '2024-12-02', '2024-12-02'),
  ('Ash', 'Rectangle', 20, 90, 1.25, '1.18-1.25', 92, 1, 1, '2024-05-07', '2024-05-07'),
  ('Ash', 'Rectangle', 22, 42, 1.25, '1.18-1.25', 44, 1, 1, '2025-05-29', '2025-05-29'),
  ('Ash', 'Rectangle', 24, 90, 1.5, '1.5', 92, 1, 1, '2025-05-22', '2025-05-22'),
  ('Ash', 'Rectangle', 24, 100, 1.5, '1.5', 102, 1, 1, '2025-05-22', '2025-05-22'),
  ('Ash', 'Rectangle', 24, 115, 1.25, '1.18-1.25', 117, 1, 1, '2024-11-26', '2024-11-26'),
  ('Ash', 'Rectangle', 24, 123.5, 1, '1.0', 125.5, 1, 1, '2024-04-30', '2024-04-30'),
  ('Ash', 'Rectangle', 24, 137.5, 1.25, '1.18-1.25', 139.5, 1, 1, '2025-03-12', '2025-03-12'),
  ('Ash', 'Rectangle', 25.5, 26, null, '', 28, 1, 1, '2025-04-10', '2025-04-10'),
  ('Ash', 'Rectangle', 25.5, 58, 1.25, '1.18-1.25', 60, 1, 1, '2025-01-08', '2025-01-08'),
  ('Ash', 'Rectangle', 25.5, 60, 1.25, '1.18-1.25', 62, 1, 1, '2025-01-08', '2025-01-08'),
  ('Ash', 'Half Moon', 27.25, 40.1875, 1.25, '1.18-1.25', 42.1875, 1, 1, '2025-07-02', '2025-07-02'),
  ('Ash', 'Racetrack', 30, 54, 1.5, '1.5', 56, 1, 1, '2026-05-12', '2026-05-12'),
  ('Ash', 'Rectangle', 30, 137.5, 1.25, '1.18-1.25', 139.5, 1, 1, '2025-03-12', '2025-03-12'),
  ('Ash', 'Rectangle', 30, 144, 1.25, '1.18-1.25', 146, 1, 1, '2025-06-23', '2025-06-23'),
  ('Ash', 'Rectangle', 36, 12, 1.5, '1.5', 14, 1, 1, '2026-07-31', '2026-07-31'),
  ('Ash', 'Rectangle', 36, 63, 1.5, '1.5', 65, 1, 1, '2025-08-27', '2025-08-27'),
  ('Ash', 'Rectangle', 36, 82, 1.25, '1.18-1.25', 84, 1, 1, '2026-09-28', '2026-09-28'),
  ('Ash', 'Rectangle', 36, 100, 1.5, '1.5', 102, 1, 1, '2024-04-25', '2024-04-25'),
  ('Ash', 'Rectangle', 36, 144, 1.25, '1.18-1.25', 146, 1, 1, '2026-06-04', '2026-06-04'),
  ('Ash', 'Rectangle', 40, 80, 1.5, '1.5', 82, 1, 1, '2024-06-13', '2024-06-13'),
  ('Ash', 'Rectangle', 40, 96, 1.5, '1.5', 98, 1, 1, '2026-05-13', '2026-05-13'),
  ('Ash', 'Rectangle', 40, 100, 1.25, '1.18-1.25', 102, 1, 1, '2026-04-01', '2026-04-01'),
  ('Ash', 'Rectangle', 42, 84, 1.5, '1.5', 86, 1, 1, '2025-06-09', '2025-06-09'),
  ('Ash', 'Rectangle', 42, 102, 1.25, '1.18-1.25', 104, 1, 1, '2025-08-18', '2025-08-18'),
  ('Ash', 'Rectangle', 42, 120, 1.5, '1.5', 122, 1, 1, '2025-04-21', '2025-04-21'),
  ('Ash', 'Rectangle', 44, 76, 1.5, '1.5', 78, 1, 1, '2025-03-13', '2025-03-13'),
  ('Ash', 'Rectangle', 46, 108, 1, '1.0', 110, 1, 1, '2025-07-24', '2025-07-24'),
  ('Ash', 'Rectangle', 47, 137.5, 1.25, '1.18-1.25', 139.5, 1, 1, '2025-03-12', '2025-03-12'),
  ('Ash', 'Rectangle', 48, 108, 1.25, '1.18-1.25', 110, 1, 1, '2026-02-26', '2026-02-26'),
  ('Ash', 'Boat', 48, 120, 1.25, '1.18-1.25', 122, 1, 1, '2025-03-20', '2025-03-20'),
  ('Ash', 'Boat', 48, 144, 1.5, '1.5', 146, 1, 1, '2024-05-29', '2024-05-29'),
  ('Ash', 'Racetrack', 48, 144, 1.5, '1.5', 146, 1, 1, '2026-06-01', '2026-06-01'),
  ('Ash', 'Rectangle', 48, 168, 1.5, '1.5', 170, 1, 1, '2024-11-19', '2024-11-19'),
  ('Ash', 'Rectangle', 48, 192, 1.25, '1.18-1.25', 194, 1, 1, '2026-02-26', '2026-02-26'),
  ('Ash', 'Boat', 52, 144, 1.5, '1.5', 146, 1, 1, '2026-05-19', '2026-05-19'),
  ('Ash', 'Rectangle', 52, 156, 1.5, '1.5', 158, 1, 1, '2025-10-23', '2025-10-23'),
  ('Ash', 'Racetrack', 54, 120, 1.25, '1.18-1.25', 122, 1, 1, '2025-03-04', '2025-03-04'),
  ('Ash', 'Racetrack', 54, 168, 1.25, '1.18-1.25', 170, 1, 1, '2025-07-24', '2025-07-24'),
  ('Ash', 'Boat', 54, 180, 1.25, '1.18-1.25', 182, 1, 1, '2025-06-30', '2025-06-30'),
  ('Ash', 'Rectangle', 60, 204, 1.5, '1.5', 206, 1, 1, '2026-07-03', '2026-07-03'),
  ('Ash', 'Rectangle', 60, 240, 1.25, '1.18-1.25', 242, 1, 1, '2026-02-09', '2026-02-09'),
  ('Ash', 'Round', 72, 72, 1.25, '1.18-1.25', 74, 1, 1, '2026-04-06', '2026-04-06'),
  ('Ash', 'Round', 78, 78, 1.5, '1.5', 80, 1, 1, '2024-09-23', '2024-09-23'),
  ('Ash', 'Rectangle', 84, 180, 1.5, '1.5', 182, 1, 1, '2024-09-23', '2024-09-23'),
  ('Ash', 'Rectangle', 96, 132, 1.5, '1.5', 134, 1, 1, '2024-09-23', '2024-09-23'),
  ('Ash', 'Rectangle', 96, 156, 1.5, '1.5', 158, 1, 1, '2024-09-23', '2024-09-23'),
  ('Ash', 'Rectangle', 96, 204, 1.25, '1.18-1.25', 206, 1, 1, '2025-02-19', '2025-02-19'),
  ('Ash', 'Round', 120, 120, 1.5, '1.5', 122, 1, 1, '2026-07-29', '2026-07-29'),
  ('Cherry', 'Racetrack', 36, 84, 1.25, '1.18-1.25', 86, 1, 1, '2026-08-11', '2026-08-11'),
  ('Cherry', 'Rectangle', 42, 98.5, 1.5, '1.5', 100.5, 1, 1, '2025-06-26', '2025-06-26'),
  ('Cherry', 'V Shaped', 144, 240, 1.25, '1.18-1.25', 242, 1, 1, '2025-09-24', '2025-09-24'),
  ('English Elm', 'Rectangle', 48, 96, 1.5, '1.5', 98, 1, 1, '2025-03-04', '2025-03-04'),
  ('Flat Sawn Red Oak', '', 3.5, 96, 1.5, '1.5', 98, 1, 1, '2025-06-25', '2025-06-25'),
  ('Flat Sawn Red Oak', '', 3.5, 108, 1.5, '1.5', 110, 1, 1, '2025-06-25', '2025-06-25'),
  ('Flat Sawn White Oak', 'Rectangle', 15.875, 18, null, '', 20, 1, 1, '2024-09-09', '2024-09-09'),
  ('Flat Sawn White Oak', 'Rectangle', 20, 48, 1.5, '1.5', 50, 1, 1, '2026-07-13', '2026-07-13'),
  ('Flat Sawn White Oak', 'Rectangle', 20, 84, 1.25, '1.18-1.25', 86, 1, 1, '2026-05-19', '2026-05-19'),
  ('Flat Sawn White Oak', 'Rectangle', 24, 81.25, 1.25, '1.18-1.25', 83.25, 1, 1, '2025-03-06', '2025-03-06'),
  ('Flat Sawn White Oak', 'Rectangle', 26, 24, 1.5, '1.5', 26, 1, 1, '2025-06-25', '2025-06-25'),
  ('Flat Sawn White Oak', 'Rectangle', 30, 48, 1.5, '1.5', 50, 1, 1, '2024-09-30', '2024-09-30'),
  ('Flat Sawn White Oak', 'Rectangle', 36, 77, 1, '1.0', 79, 1, 1, '2024-09-09', '2024-09-09'),
  ('Flat Sawn White Oak', 'Rectangle', 36, 90, 1.5, '1.5', 92, 1, 1, '2026-01-27', '2026-01-27'),
  ('Flat Sawn White Oak', 'Rectangle', 42, 84, 1.5, '1.5', 86, 1, 1, '2026-01-27', '2026-01-27'),
  ('Flat Sawn White Oak', 'Rectangle', 42, 96, 1.25, '1.18-1.25', 98, 1, 1, '2026-01-21', '2026-01-21'),
  ('Flat Sawn White Oak', 'Rectangle', 48, 72, 1.5, '1.5', 74, 1, 1, '2024-07-17', '2024-07-17'),
  ('Flat Sawn White Oak', 'Rectangle', 48, 72, 1.25, '1.18-1.25', 74, 1, 1, '2025-08-11', '2025-08-11'),
  ('Flat Sawn White Oak', 'Boat', 48, 120, 1.5, '1.5', 122, 1, 1, '2024-05-15', '2024-05-15'),
  ('Flat Sawn White Oak', 'Rectangle', 48, 120, 1.5, '1.5', 122, 1, 1, '2024-11-07', '2024-11-07'),
  ('Flat Sawn White Oak', 'Rectangle', 48, 168, null, '', 170, 1, 1, '2026-05-19', '2026-05-19'),
  ('Flat Sawn White Oak', 'Rectangle', 48, 168, 1.25, '1.18-1.25', 170, 1, 1, '2026-07-15', '2026-07-15'),
  ('Flat Sawn White Oak', 'Rectangle', 48, 168, 1.5, '1.5', 170, 1, 1, '2026-07-27', '2026-07-27'),
  ('Flat Sawn White Oak', 'Round', 60, 60, 1.5, '1.5', 62, 1, 1, '2026-04-06', '2026-04-06'),
  ('Flat Sawn White Oak', 'Rectangle', 84, 180, 1.5, '1.5', 182, 1, 1, '2024-11-07', '2024-11-07'),
  ('Flat Sawn White Oak', 'Round', 96, 96, 1.5, '1.5', 98, 1, 1, '2025-07-24', '2025-07-24'),
  ('Hickory', 'Square', 42, 42, 1.5, '1.5', 44, 1, 1, '2025-06-09', '2025-06-09'),
  ('Hickory (Client Provided)', 'Rectangle', 38, 62, 1.875, '1.875', 64, 1, 1, '2024-08-13', '2024-08-13'),
  ('Maple', 'Rectangle', 12, 56, 1.5, '1.5', 58, 1, 1, '2025-04-10', '2025-04-10'),
  ('Maple', 'Rectangle', 15, 48, null, '', 50, 1, 1, '2024-04-23', '2024-04-23'),
  ('Maple', 'Rectangle', 18, 76, 1.25, '1.18-1.25', 78, 1, 1, '2026-05-13', '2026-05-13'),
  ('Maple', 'Square', 19, 19, 1.25, '1.18-1.25', 21, 1, 1, '2026-04-01', '2026-04-01'),
  ('Maple', 'Rectangle', 19, 121.625, 1.25, '1.18-1.25', 123.625, 1, 1, '2025-03-10', '2025-03-10'),
  ('Maple', 'Rectangle', 19.5, 40, 1, '1.0', 42, 1, 1, '2026-04-01', '2026-04-01'),
  ('Maple', 'Rectangle', 19.5, 47.625, 1.25, '1.18-1.25', 49.625, 1, 1, '2025-08-05', '2025-08-05'),
  ('Maple', 'Rectangle', 19.5, 91.4375, 1.25, '1.18-1.25', 93.4375, 1, 1, '2025-08-05', '2025-08-05'),
  ('Maple', 'Rectangle', 20, 36, 1.25, '1.18-1.25', 38, 1, 1, '2025-04-16', '2025-04-16'),
  ('Maple', 'Rectangle', 20, 65, 1.25, '1.18-1.25', 67, 1, 1, '2025-04-16', '2025-04-16'),
  ('Maple', 'Rectangle', 20, 70, 1.25, '1.18-1.25', 72, 1, 1, '2026-04-30', '2026-04-30'),
  ('Maple', 'Rectangle', 20, 78.375, 1.25, '1.18-1.25', 80.375, 1, 1, '2025-09-24', '2025-09-24'),
  ('Maple', 'Rectangle', 20.5, 49, 1.5, '1.5', 51, 1, 1, '2026-01-21', '2026-01-21'),
  ('Maple', 'Rectangle', 21, 264, 1.5, '1.5', 266, 1, 1, '2025-09-08', '2025-09-08'),
  ('Maple', 'Rectangle', 21, 400, 1.5, '1.5', 402, 1, 1, '2025-09-08', '2025-09-08'),
  ('Maple', 'Rectangle', 22, 88, 1.25, '1.18-1.25', 90, 1, 1, '2026-03-06', '2026-03-06'),
  ('Maple', 'Rectangle', 22, 98, 1.25, '1.18-1.25', 100, 1, 1, '2026-04-30', '2026-04-30'),
  ('Maple', 'Rectangle', 23.5, 36, 1, '1.0', 38, 1, 1, '2025-07-29', '2025-07-29'),
  ('Maple', 'Rectangle', 23.875, 72, 1.5, '1.5', 74, 1, 1, '2026-04-22', '2026-04-22'),
  ('Maple', 'Rectangle', 23.875, 144, 1.5, '1.5', 146, 1, 1, '2025-10-17', '2025-10-17'),
  ('Maple', 'Rectangle', 24, 34, 1, '1.0', 36, 1, 1, '2026-05-13', '2026-05-13'),
  ('Maple', 'Rectangle', 24, 46, 1.25, '1.18-1.25', 48, 1, 1, '2026-06-16', '2026-06-16'),
  ('Maple', 'Rectangle', 24, 60, 1, '1.0', 62, 1, 1, '2026-05-11', '2026-05-11'),
  ('Maple', 'Rectangle', 24, 70, 1.5, '1.5', 72, 1, 1, '2026-01-21', '2026-01-21'),
  ('Maple', 'Rectangle', 24, 73, 1.5, '1.5', 75, 1, 1, '2026-01-21', '2026-01-21'),
  ('Maple', 'Rectangle', 24, 89, 1.5, '1.5', 91, 1, 1, '2026-01-21', '2026-01-21'),
  ('Maple', 'Rectangle', 24, 120, 1.25, '1.18-1.25', 122, 1, 1, '2025-03-26', '2025-03-26'),
  ('Maple', 'Square', 25, 25, 1.5, '1.5', 27, 1, 1, '2025-09-17', '2025-09-17'),
  ('Maple', 'Rectangle', 25.5, 64.875, 1.25, '1.18-1.25', 66.875, 1, 1, '2026-10-28', '2026-10-28'),
  ('Maple', 'Rectangle', 25.5, 75.9375, 1.25, '1.18-1.25', 77.9375, 1, 1, '2026-10-28', '2026-10-28'),
  ('Maple', 'Rectangle', 28, 42, 1.25, '1.18-1.25', 44, 1, 1, '2025-10-02', '2025-10-02'),
  ('Maple', 'Round', 30, 30, 1, '1.0', 32, 1, 1, '2025-05-22', '2025-05-22'),
  ('Maple', 'Square', 30, 30, 1, '1.0', 32, 1, 1, '2025-05-22', '2025-05-22'),
  ('Maple', 'Rectangle', 30, 36, 1.25, '1.18-1.25', 38, 1, 1, '2026-12-07', '2026-12-07'),
  ('Maple', 'River Rock', 30, 47, 1.25, '1.18-1.25', 49, 1, 1, '2026-08-25', '2026-08-25'),
  ('Maple', 'Rectangle', 30, 96, 1.25, '1.18-1.25', 98, 1, 1, '2025-10-27', '2025-10-27'),
  ('Maple', 'Rectangle', 30, 116, 1.25, '1.18-1.25', 118, 1, 1, '2025-05-01', '2025-05-01'),
  ('Maple', 'Rectangle', 31.5, 114.875, 1.5, '1.5', 116.875, 1, 1, '2026-06-30', '2026-06-30'),
  ('Maple', 'Indiana', 32, 46, 1.5, '1.5', 48, 1, 1, '2025-03-04', '2025-03-04'),
  ('Maple', 'Rectangle', 32, 96, 1.25, '1.18-1.25', 98, 1, 1, '2026-02-26', '2026-02-26'),
  ('Maple', 'Round', 36, 36, 1.5, '1.5', 38, 1, 1, '2025-11-06', '2025-11-06'),
  ('Maple', 'Rectangle', 36, 68, 1.25, '1.18-1.25', 70, 1, 1, '2025-12-08', '2025-12-08'),
  ('Maple', 'Rectangle', 36, 72, 1.5, '1.5', 74, 1, 1, '2025-03-04', '2025-03-04'),
  ('Maple', 'Rectangle', 36, 132, 1.5, '1.5', 134, 1, 1, '2025-03-04', '2025-03-04'),
  ('Maple', 'Rectangle', 39, 126, 1.25, '1.18-1.25', 128, 1, 1, '2026-04-08', '2026-04-08'),
  ('Maple', 'Rectangle', 40, 80, 1.5, '1.5', 82, 1, 1, '2026-04-27', '2026-04-27'),
  ('Maple', 'Rectangle', 40, 84, 1.25, '1.18-1.25', 86, 1, 1, '2026-05-11', '2026-05-11'),
  ('Maple', 'Rectangle', 40, 85, 1.5, '1.5', 87, 1, 1, '2025-09-03', '2025-09-03'),
  ('Maple', 'Rectangle', 40, 90, 1.5, '1.5', 92, 1, 1, '2025-04-14', '2025-04-14'),
  ('Maple', 'Indiana', 44, 96, 1.25, '1.18-1.25', 98, 1, 1, '2025-04-17', '2025-04-17'),
  ('Maple', 'Rectangle', 45, 72.5, 1.25, '1.18-1.25', 74.5, 1, 1, '2026-05-11', '2026-05-11'),
  ('Maple', 'Rectangle', 46, 96, 1.25, '1.18-1.25', 98, 1, 1, '2025-08-11', '2025-08-11'),
  ('Maple', 'Rectangle', 48, 60, 1.5, '1.5', 62, 1, 1, '2024-06-06', '2024-06-06'),
  ('Maple', 'Boat', 48, 84, 1.25, '1.18-1.25', 86, 1, 1, '2025-12-22', '2025-12-22'),
  ('Maple', 'Rectangle', 48, 94, 1.25, '1.18-1.25', 96, 1, 1, '2025-04-16', '2025-04-16'),
  ('Maple', 'Boat', 48, 96, 1.25, '1.18-1.25', 98, 1, 1, '2025-12-22', '2025-12-22'),
  ('Maple', 'Boat', 48, 120, 1.5, '1.5', 122, 1, 1, '2025-12-22', '2025-12-22'),
  ('Maple', 'Rectangle', 48, 132, 1.25, '1.18-1.25', 134, 1, 1, '2025-01-02', '2025-01-02'),
  ('Maple', 'Rectangle', 48, 144, 1.25, '1.18-1.25', 146, 1, 1, '2025-07-07', '2025-07-07'),
  ('Maple', 'Racetrack', 48, 144, 1.5, '1.5', 146, 1, 1, '2025-07-24', '2025-07-24'),
  ('Maple', 'Boat', 48, 144, 1.5, '1.5', 146, 1, 1, '2025-08-11', '2025-08-11'),
  ('Maple', 'Rectangle', 48, 180, 1.5, '1.5', 182, 1, 1, '2025-09-08', '2025-09-08'),
  ('Maple', 'Rectangle', 50, 180, 1.5, '1.5', 182, 1, 1, '2025-08-13', '2025-08-13'),
  ('Maple', 'Pill', 54, 108, 1.25, '1.18-1.25', 110, 1, 1, '2026-05-26', '2026-05-26'),
  ('Maple', 'Boat', 54, 120, 1.25, '1.18-1.25', 122, 1, 1, '2025-04-17', '2025-04-17'),
  ('Maple', 'Rectangle', 54, 120, 1.5, '1.5', 122, 1, 1, '2026-04-30', '2026-04-30'),
  ('Maple', 'Rectangle', 54, 144, 1.5, '1.5', 146, 1, 1, '2025-03-20', '2025-03-20'),
  ('Maple', 'Boat', 58, 96, 1.5, '1.5', 98, 1, 1, '2026-03-06', '2026-03-06'),
  ('Maple', 'Rectangle', 60, 120, 1.25, '1.18-1.25', 122, 1, 1, '2025-04-17', '2025-04-17'),
  ('Maple', 'Boat', 60, 192, 1.25, '1.18-1.25', 194, 1, 1, '2025-12-22', '2025-12-22'),
  ('Maple', 'Rectangle', 60, 240, 1.5, '1.5', 242, 1, 1, '2026-04-09', '2026-04-09'),
  ('Maple', 'Round', 120, 120, 1.25, '1.18-1.25', 122, 1, 1, '2026-06-29', '2026-06-29'),
  ('Quarter Sawn Red Oak', 'Rectangle', 4, 72, 1, '1.0', 74, 1, 1, '2025-11-03', '2025-11-03'),
  ('Quarter Sawn Red Oak', 'Rectangle', 14, 54, 1.5, '1.5', 56, 1, 1, '2025-12-22', '2025-12-22'),
  ('Quarter Sawn Red Oak', 'Rectangle', 20, 40, 0.75, '0.75', 42, 1, 1, '2025-05-21', '2025-05-21'),
  ('Quarter Sawn Red Oak', 'Rectangle', 36, 62, 1.25, '1.18-1.25', 64, 1, 1, '2025-02-05', '2025-02-05'),
  ('Quarter Sawn Red Oak', 'Rectangle', 40, 64, 1.25, '1.18-1.25', 66, 1, 1, '2026-04-22', '2026-04-22'),
  ('Walnut', 'Round', 18, 18, 1, '1.0', 20, 1, 1, '2024-04-18', '2024-04-18'),
  ('Walnut', 'Rectangle', 18, 151, 0.75, '0.75', 153, 1, 1, '2025-09-18', '2025-09-18'),
  ('Walnut', 'Rectangle', 20, 48, 3, '3.0', 50, 1, 1, '2026-03-02', '2026-03-02'),
  ('Walnut', 'Rectangle', 20, 60, 1.25, '1.18-1.25', 62, 1, 1, '2026-02-09', '2026-02-09'),
  ('Walnut', 'Rectangle', 20, 90, 3, '3.0', 92, 1, 1, '2026-03-02', '2026-03-02'),
  ('Walnut', 'Round', 24, 24, 1.25, '1.18-1.25', 26, 1, 1, '2026-03-19', '2026-03-19'),
  ('Walnut', 'Rectangle', 24, 60, 1.5, '1.5', 62, 1, 1, '2024-09-24', '2024-09-24'),
  ('Walnut', 'Rectangle', 24, 72, 1.25, '1.18-1.25', 74, 1, 1, '2026-08-14', '2026-08-14'),
  ('Walnut', 'Rectangle', 25, 84.5, 1.25, '1.18-1.25', 86.5, 1, 1, '2025-09-15', '2025-09-15'),
  ('Walnut', 'Rectangle', 25, 151, 1.5, '1.5', 153, 1, 1, '2025-09-18', '2025-09-18'),
  ('Walnut', 'Round', 30, 30, 1, '1.0', 32, 1, 1, '2024-09-24', '2024-09-24'),
  ('Walnut', 'Rectangle', 30, 54, 1.5, '1.5', 56, 1, 1, '2024-09-24', '2024-09-24'),
  ('Walnut', 'Rectangle', 30, 72, 1.25, '1.18-1.25', 74, 1, 1, '2026-05-26', '2026-05-26'),
  ('Walnut', 'Rectangle', 30, 72, 1, '1.0', 74, 1, 1, '2026-06-23', '2026-06-23'),
  ('Walnut', 'Rectangle', 30, 82, 1.25, '1.18-1.25', 84, 1, 1, '2025-01-08', '2025-01-08'),
  ('Walnut', 'V Shaped', 30, 360, 1.5, '1.5', 362, 1, 1, '2025-10-29', '2025-10-29'),
  ('Walnut', 'Racetrack', 32, 76.5, 1.5, '1.5', 78.5, 1, 1, '2025-07-09', '2025-07-09'),
  ('Walnut', 'Round', 36, 36, 1.25, '1.18-1.25', 38, 1, 1, '2026-03-25', '2026-03-25'),
  ('Walnut', 'Rectangle', 36, 76, 1.25, '1.18-1.25', 78, 1, 1, '2025-09-09', '2025-09-09'),
  ('Walnut', 'Rectangle', 36, 80, 1.5, '1.5', 82, 1, 1, '2024-05-14', '2024-05-14'),
  ('Walnut', 'Rectangle', 36, 84, 1.5, '1.5', 86, 1, 1, '2025-05-28', '2025-05-28'),
  ('Walnut', 'Rectangle', 36, 96, 1.5, '1.5', 98, 1, 1, '2024-07-17', '2024-07-17'),
  ('Walnut', 'Rectangle', 36, 158, 1.5, '1.5', 160, 1, 1, '2025-06-30', '2025-06-30'),
  ('Walnut', 'Square', 36.34, 36.34, 1, '1.0', 38.34, 1, 1, '2026-03-19', '2026-03-19'),
  ('Walnut', '', 42, 78, null, '', 80, 1, 1, '2024-08-26', '2024-08-26'),
  ('Walnut', 'Rectangle', 42, 84, 1.5, '1.5', 86, 1, 1, '2025-01-27', '2025-01-27'),
  ('Walnut', 'Rectangle', 42, 84, 1.25, '1.18-1.25', 86, 1, 1, '2025-10-29', '2025-10-29'),
  ('Walnut', 'Rectangle', 42, 102, 1.5, '1.5', 104, 1, 1, '2024-12-11', '2024-12-11'),
  ('Walnut', 'Rectangle', 42, 144, 1.5, '1.5', 146, 1, 1, '2025-12-03', '2025-12-03'),
  ('Walnut', 'Square', 48, 48, 1.25, '1.18-1.25', 50, 1, 1, '2026-03-19', '2026-03-19'),
  ('Walnut', 'Rectangle', 48, 72, 1.25, '1.18-1.25', 74, 1, 1, '2025-08-11', '2025-08-11'),
  ('Walnut', 'Rectangle', 48, 96, 1.25, '1.18-1.25', 98, 1, 1, '2025-12-11', '2025-12-11'),
  ('Walnut', 'Rectangle', 48, 144, 1.5, '1.5', 146, 1, 1, '2025-11-13', '2025-11-13'),
  ('Walnut', 'Boat', 48, 144, 1.5, '1.5', 146, 1, 1, '2026-04-07', '2026-04-07'),
  ('Walnut', 'Rectangle', 50, 160, 1.5, '1.5', 162, 1, 1, '2024-05-14', '2024-05-14'),
  ('Walnut', 'Round', 54, 54, 1.5, '1.5', 56, 1, 1, '2026-06-23', '2026-06-23'),
  ('Walnut', 'Rectangle', 54, 144, 1.5, '1.5', 146, 1, 1, '2025-02-27', '2025-02-27'),
  ('Walnut', 'Boat', 60, 132, 1.5, '1.5', 134, 1, 1, '2024-09-24', '2024-09-24'),
  ('Walnut', 'Racetrack', 60, 144, 1.25, '1.18-1.25', 146, 1, 1, '2025-09-18', '2025-09-18'),
  ('Walnut', 'Round', 84, 84, 1.625, '1.625', 86, 1, 1, '2025-02-27', '2025-02-27')
  ) v(sp, shape, w, l, t, g, s, tops, jobs, f, la)
 where not exists (select 1 from lumber_history);

-- The sizes an offcut may be saved for (from that history: 3+ jobs and seen in the last year, 2+ jobs for
-- sizes 42" and under, plus cutting boards). weekly = inches of top width a week; the rack target is
-- weekly × keep_weeks. sp is the history's species, matched to Inventory's when read.
create table if not exists lumber_homes (
  id        bigint generated always as identity primary key,
  species   text not null,
  grp       text not null check (grp in ('1"', '1.18–1.25"', '1.5"')),
  start_in  numeric not null check (start_in > 0),
  weekly    numeric not null check (weekly >= 0),
  avg_w     numeric not null check (avg_w > 0),
  name      text not null,
  one       text not null,
  small     boolean not null,
  jobs      int not null,
  retired_at timestamptz
);
insert into lumber_homes (species, grp, start_in, weekly, avg_w, name, one, small, jobs)
select * from (values
  ('Ash', '1"', 20, 1.18, 15.2, '18" tops at 1"', '18" top at 1"', true, 4),
  ('Ash', '1"', 21, 2.21, 19.0, '19" tops at 1"', '19" top at 1"', true, 2),
  ('Ash', '1"', 26, 0.7, 24.0, '24" tops at 1"', '24" top at 1"', true, 4),
  ('Ash', '1"', 42, 2.23, 18.0, '40" tops at 1"', '40" top at 1"', true, 2),
  ('Ash', '1.18–1.25"', 20, 1.44, 18.0, '18" tops at 1.25"', '18" top at 1.25"', true, 3),
  ('Ash', '1.18–1.25"', 22, 0.58, 20.0, '20" tops at 1.25"', '20" top at 1.25"', true, 2),
  ('Ash', '1.18–1.25"', 24, 2.17, 21.3, '22" tops at 1.25"', '22" top at 1.25"', true, 2),
  ('Ash', '1.18–1.25"', 26, 6.99, 24.0, '24" tops at 1.25"', '24" top at 1.25"', true, 9),
  ('Ash', '1.18–1.25"', 32, 22.33, 29.8, '30" tops at 1.25"', '30" top at 1.25"', true, 13),
  ('Ash', '1.18–1.25"', 38, 25.17, 35.6, '36" tops at 1.25"', '36" top at 1.25"', true, 27),
  ('Ash', '1.18–1.25"', 44, 9.69, 40.3, '42" tops at 1.25"', '42" top at 1.25"', true, 15),
  ('Ash', '1.18–1.25"', 50, 7.91, 28.6, '48" tops at 1.25"', '48" top at 1.25"', false, 12),
  ('Ash', '1.18–1.25"', 62, 25.65, 35.9, '60" tops at 1.25"', '60" top at 1.25"', false, 21),
  ('Ash', '1.18–1.25"', 74, 14.43, 33.6, '72" tops at 1.25"', '72" top at 1.25"', false, 18),
  ('Ash', '1.18–1.25"', 86, 14.87, 32.9, '84" tops at 1.25"', '84" top at 1.25"', false, 16),
  ('Ash', '1.18–1.25"', 98, 13.42, 28.8, '96" tops at 1.25"', '96" top at 1.25"', false, 21),
  ('Ash', '1.18–1.25"', 122, 3.85, 48.0, '120" tops at 1.25"', '120" top at 1.25"', false, 8),
  ('Ash', '1.18–1.25"', 146, 2.1, 41.1, '144" tops at 1.25"', '144" top at 1.25"', false, 5),
  ('Ash', '1.5"', 32, 0.44, 30.0, '30" tops at 1.5"', '30" top at 1.5"', true, 2),
  ('Ash', '1.5"', 38, 10.75, 14.9, '36" tops at 1.5"', '36" top at 1.5"', true, 6),
  ('Ash', '1.5"', 44, 3.23, 27.8, '42" tops at 1.5"', '42" top at 1.5"', true, 8),
  ('Ash', '1.5"', 62, 17.03, 37.1, '60" tops at 1.5"', '60" top at 1.5"', false, 16),
  ('Ash', '1.5"', 68, 7.56, 18.9, '66" tops at 1.5"', '66" top at 1.5"', false, 4),
  ('Ash', '1.5"', 72, 2.91, 19.0, '70" tops at 1.5"', '70" top at 1.5"', false, 4),
  ('Ash', '1.5"', 74, 2.8, 22.6, '72" tops at 1.5"', '72" top at 1.5"', false, 5),
  ('Ash', '1.5"', 86, 7.82, 39.8, '84" tops at 1.5"', '84" top at 1.5"', false, 6),
  ('Ash', '1.5"', 98, 1.98, 34.0, '96" tops at 1.5"', '96" top at 1.5"', false, 4),
  ('Ash', '1.5"', 122, 2.58, 59.0, '120" tops at 1.5"', '120" top at 1.5"', false, 6),
  ('Ash', '1.5"', 146, 4.22, 48.3, '144" tops at 1.5"', '144" top at 1.5"', false, 8),
  ('Cherry', '1.5"', 44, 3.89, 38.1, '42" tops at 1.5"', '42" top at 1.5"', true, 3),
  ('Flat Sawn White Oak', '1.18–1.25"', 32, 5.03, 30.0, '30" tops at 1.25"', '30" top at 1.25"', true, 5),
  ('Flat Sawn White Oak', '1.18–1.25"', 98, 0.83, 38.0, '96" tops at 1.25"', '96" top at 1.25"', false, 3),
  ('Flat Sawn White Oak', '1.5"', 98, 2.49, 38.0, '96" tops at 1.5"', '96" top at 1.5"', false, 6),
  ('Maple', '1"', 16, 0.82, 14.0, '14" tops at 1"', '14" top at 1"', true, 2),
  ('Maple', '1"', 20, 0.71, 14.0, '18" tops at 1"', '18" top at 1"', true, 2),
  ('Maple', '1"', 38, 0.17, 13.0, '36" tops at 1"', '36" top at 1"', true, 2),
  ('Maple', '1"', 62, 3.26, 24.9, '60" tops at 1"', '60" top at 1"', false, 5),
  ('Maple', '1.18–1.25"', 20, 0.52, 18.0, '18" tops at 1.25"', '18" top at 1.25"', true, 3),
  ('Maple', '1.18–1.25"', 22, 32.99, 14.0, 'cutting boards', 'cutting board', true, 9),
  ('Maple', '1.18–1.25"', 26, 3.15, 24.0, '24" tops at 1.25"', '24" top at 1.25"', true, 9),
  ('Maple', '1.18–1.25"', 32, 8.74, 30.0, '30" tops at 1.25"', '30" top at 1.25"', true, 11),
  ('Maple', '1.18–1.25"', 38, 17.45, 32.8, '36" tops at 1.25"', '36" top at 1.25"', true, 26),
  ('Maple', '1.18–1.25"', 42, 10.11, 33.0, '40" tops at 1.25"', '40" top at 1.25"', true, 6),
  ('Maple', '1.18–1.25"', 44, 21.45, 40.3, '42" tops at 1.25"', '42" top at 1.25"', true, 14),
  ('Maple', '1.18–1.25"', 50, 18.31, 39.9, '48" tops at 1.25"', '48" top at 1.25"', false, 21),
  ('Maple', '1.18–1.25"', 56, 11.84, 52.5, '54" tops at 1.25"', '54" top at 1.25"', false, 3),
  ('Maple', '1.18–1.25"', 62, 83.83, 27.1, '60" tops at 1.25"', '60" top at 1.25"', false, 42),
  ('Maple', '1.18–1.25"', 68, 3.41, 31.2, '66" tops at 1.25"', '66" top at 1.25"', false, 8),
  ('Maple', '1.18–1.25"', 74, 27.84, 29.4, '72" tops at 1.25"', '72" top at 1.25"', false, 39),
  ('Maple', '1.18–1.25"', 86, 2.78, 31.8, '84" tops at 1.25"', '84" top at 1.25"', false, 5),
  ('Maple', '1.18–1.25"', 98, 8.8, 43.1, '96" tops at 1.25"', '96" top at 1.25"', false, 16),
  ('Maple', '1.18–1.25"', 122, 2.93, 57.4, '120" tops at 1.25"', '120" top at 1.25"', false, 6),
  ('Maple', '1.5"', 62, 1.49, 20.4, '60" tops at 1.5"', '60" top at 1.5"', false, 4),
  ('Maple', '1.5"', 74, 2.14, 22.6, '72" tops at 1.5"', '72" top at 1.5"', false, 6),
  ('Maple', '1.5"', 86, 27.1, 35.8, '84" tops at 1.5"', '84" top at 1.5"', false, 8),
  ('Maple', '1.5"', 98, 2.65, 45.5, '96" tops at 1.5"', '96" top at 1.5"', false, 6),
  ('Maple', '1.5"', 122, 2.75, 47.2, '120" tops at 1.5"', '120" top at 1.5"', false, 7),
  ('Rift Cut White Oak', '1"', 25, 0.28, 19.0, '23" tops at 1"', '23" top at 1"', true, 2),
  ('Rift Cut White Oak', '1.18–1.25"', 32, 4.81, 30.0, '30" tops at 1.25"', '30" top at 1.25"', true, 3),
  ('Rift Cut White Oak', '1.18–1.25"', 38, 2.1, 32.0, '36" tops at 1.25"', '36" top at 1.25"', true, 3),
  ('Walnut', '1.18–1.25"', 22, 12.08, 14.0, 'cutting boards', 'cutting board', true, 3),
  ('Walnut', '1.18–1.25"', 32, 0.87, 30.0, '30" tops at 1.25"', '30" top at 1.25"', true, 4),
  ('Walnut', '1.18–1.25"', 74, 0.74, 34.0, '72" tops at 1.25"', '72" top at 1.25"', false, 3),
  ('Walnut', '1.5"', 98, 2.04, 31.1, '96" tops at 1.5"', '96" top at 1.5"', false, 5),
  ('Walnut', '1.5"', 146, 2.13, 48.7, '144" tops at 1.5"', '144" top at 1.5"', false, 5)
  ) v(sp, g, c, weekly, avgw, name, one, small, jobs)
 where not exists (select 1 from lumber_homes);


-- ---------------------------------------------------------------------
-- 5. Each top's sizes, from the job zip
-- ---------------------------------------------------------------------
-- The upload file's sheets may carry "tops": [{species, shape, thickness, width, length, qty}],
-- length after splits (11_SHOP_FLOOR_ZIP.md). Saved by the drop page once per sheet row; a change
-- order makes new sheet rows and so new tops.
create table if not exists sheet_tops (
  id           bigint generated always as identity primary key,
  sheet_id     uuid not null references sheets(id),
  n            int  not null check (n between 1 and 50),
  species      text not null check (length(species) between 1 and 80),
  shape        text not null default 'Rectangle' check (length(shape) between 1 and 40),
  thickness_in numeric not null check (thickness_in > 0 and thickness_in <= 4),
  width_in     numeric not null check (width_in > 0 and width_in <= 120),
  length_in    numeric not null check (length_in > 0 and length_in <= 480),
  qty          int not null check (qty between 1 and 9999),
  saved_by     uuid,
  saved_at     timestamptz not null default now(),
  unique (sheet_id, n)
);

create or replace function set_sheet_tops(p_work_order uuid, p_sheets jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare s jsonb; t jsonb; v_num int; v_sheet uuid; n_saved int := 0; n_already int := 0; n_none int := 0; k int;
  v_th numeric; v_w numeric; v_l numeric; v_q int; v_sp text; v_shape text; at text;
begin
  if not (is_manager() or (auth.uid() is null and session_user in ('postgres', 'supabase_admin'))) then
    raise exception 'Only a manager login can save tops'' sizes.' using errcode = 'insufficient_privilege';
  end if;
  if not lumber_on('drop') then return jsonb_build_object('ok', true, 'off', true, 'saved', 0); end if;
  if not exists (select 1 from work_orders where id = p_work_order) then raise exception 'There''s no such work order.'; end if;
  if jsonb_typeof(p_sheets) is distinct from 'array' then raise exception 'Send the upload file''s sheets list.'; end if;
  for s in select * from jsonb_array_elements(p_sheets) loop
    v_num := (s ->> 'sheet_number')::int;
    select id into v_sheet from sheets where work_order_id = p_work_order and sheet_number = v_num;
    if v_sheet is null then raise exception 'Sheet % isn''t on that work order.', coalesce(s ->> 'sheet_number', '?'); end if;
    if jsonb_typeof(s -> 'tops') is distinct from 'array' or jsonb_array_length(s -> 'tops') = 0 then n_none := n_none + 1; continue; end if;
    if exists (select 1 from sheet_tops where sheet_id = v_sheet) then n_already := n_already + 1; continue; end if;
    k := 0;
    for t in select * from jsonb_array_elements(s -> 'tops') loop
      k := k + 1; at := format('Sheet %s, top %s in the upload file', v_num, k);
      begin
        v_th := (t ->> 'thickness')::numeric; v_w := (t ->> 'width')::numeric; v_l := (t ->> 'length')::numeric; v_q := (t ->> 'qty')::int;
      exception when others then raise exception '%: thickness, width, length and qty should be numbers.', at;
      end;
      v_sp := trim(coalesce(t ->> 'species', '')); v_shape := coalesce(nullif(trim(coalesce(t ->> 'shape', '')), ''), 'Rectangle');
      if length(v_sp) not between 1 and 80 then raise exception '%: species is missing.', at; end if;
      if v_th is null or v_th <= 0 or v_th > 4 then raise exception '%: thickness should be in inches, over 0 and up to 4.', at; end if;
      if v_w is null or v_w <= 0 or v_w > 120 then raise exception '%: width should be in inches, over 0 and up to 120.', at; end if;
      if v_l is null or v_l <= 0 or v_l > 480 then raise exception '%: length (after splits) should be in inches, over 0 and up to 480.', at; end if;
      if v_q is null or v_q < 1 or v_q > 9999 then raise exception '%: qty should be a whole number, 1 or more.', at; end if;
      insert into sheet_tops (sheet_id, n, species, shape, thickness_in, width_in, length_in, qty, saved_by)
      values (v_sheet, k, v_sp, left(v_shape, 40), v_th, v_w, v_l, v_q, auth.uid());
    end loop;
    n_saved := n_saved + 1;
  end loop;
  return jsonb_build_object('ok', true, 'saved', n_saved, 'already', n_already, 'none', n_none);
end $$;

-- A sheet's tops for the planner: from the job zip when it sent them, else one top from the sheet's own
-- sizes, read the way Inventory's scrap rate reads them (a round as its diameter both ways, a taper as its wide end).
create or replace function lumber_tops_for(p_sheet uuid) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare s sheets; r jsonb; t record;
begin
  select coalesce(jsonb_agg(jsonb_build_object(
           'n', st.n, 'species', st.species, 'inv_species', m.inventory_species, 'sp', inv_norm(m.inventory_species), 'leave_out', coalesce(m.leave_out, false),
           'shape', st.shape, 'thickness', st.thickness_in, 'width', st.width_in, 'length', st.length_in, 'qty', st.qty, 'from', 'zip') order by st.n), '[]')
    into r
    from sheet_tops st cross join lateral inv_species_for(st.species) m
   where st.sheet_id = p_sheet;
  if jsonb_array_length(r) > 0 then return r; end if;
  select * into s from sheets where id = p_sheet;
  if s.id is null then return '[]'; end if;
  select * into t from inv_top(s.species, s.width, s.length, s.thickness, s.qty);
  return jsonb_build_array(jsonb_build_object(
    'n', 1, 'species', s.species, 'inv_species', t.inventory_species, 'sp', inv_norm(t.inventory_species), 'leave_out', coalesce(t.leave_out, false),
    'shape', coalesce(s.shape, 'Rectangle'), 'thickness', t.thickness_in, 'width', t.width_in, 'length', t.length_in, 'qty', s.qty,
    'from', 'sizes', 'problem', t.problem));
end $$;


-- ---------------------------------------------------------------------
-- 6. On hand by bundle range, and everything that moves it
-- ---------------------------------------------------------------------
-- A starting point that isn't an Inventory count: on the test database, the 30 Nov 2026 count file.
create table if not exists lumber_start (
  id          bigint generated always as identity primary key,
  item_id     uuid not null references inv_items(id),
  range_key   text not null references lumber_ranges(key),
  board_feet  numeric not null check (board_feet >= 0),
  as_of       date not null,
  source      text not null,
  unique (as_of, item_id, range_key)
);

do $$
declare n int;
begin
  if which_database() <> 'test' or exists (select 1 from lumber_start) then return; end if;
  -- the count has Ash 7/4; the test database's lists came from the August workbooks, which don't
  insert into inv_items (list_key, section, name, unit, gl_account, species, stock, sort_order, changed_by_name)
  select 'lumber', a.section, 'Ash 7/4', a.unit, a.gl_account, 'Ash', '7/4', a.sort_order + 5, 'lumber.sql (test only)'
    from inv_items a where a.list_key = 'lumber' and a.name = 'Ash 8/4'
     and not exists (select 1 from inv_items x where x.list_key = 'lumber' and inv_norm(x.species) = 'ash' and x.stock = '7/4');
  insert into lumber_start (item_id, range_key, board_feet, as_of, source)
  select i.id, v.r, v.bf, date '2026-11-30', '30 Nov 2026 count file (test only)'
    from (values
  ('African Mahogany 8/4', '9/10''', 166.25),
  ('Ash 4/4', '6/7''', 227.5),
  ('Ash 4/4', '9/10''', 365.75),
  ('Ash 6/4', '11/12''', 2128.22),
  ('Ash 6/4', '13/14''', 372.09),
  ('Ash 6/4', '7/8''', 649.69),
  ('Ash 6/4', '9/10''', 985.03),
  ('Ash 7/4', '10''', 2495.94),
  ('Ash 7/4', '7''', 1564.94),
  ('Ash 7/4', '7/8''', 884.3),
  ('Ash 7/4', '8''', 931.0),
  ('Ash 7/4', '9''', 992.25),
  ('Ash 8/4', '11/12''', 80.5),
  ('Ash 8/4', '15/16''', 868.0),
  ('Cherry 4/4', '10''', 350.0),
  ('Cherry 4/4', '8''', 784.0),
  ('Cherry 6/4', '9/10''', 311.72),
  ('Cherry 8/4', '9/10''', 532.0),
  ('Flat-sawn White Oak 6/4', '11/12''', 3079.12),
  ('Flat-sawn White Oak 6/4', '7/8''', 945.0),
  ('Flat-sawn White Oak 6/4', '8''', 1008.0),
  ('Flat-sawn White Oak 6/4', '9/10''', 1359.09),
  ('Flat-sawn White Oak 8/4', '11/12''', 2535.75),
  ('Flat-sawn White Oak 8/4', '7/8''', 997.5),
  ('Flat-sawn White Oak 8/4', '9/10''', 2244.38),
  ('Hickory 8/4', '9/10''', 232.75),
  ('Maple (soft) 4/4 1C', '7/8''', 321.56),
  ('Maple (soft) 4/4 1C', '9/10''', 232.75),
  ('Maple 6/4', '11/12''', 2701.78),
  ('Maple 6/4', '13/14''', 1187.16),
  ('Maple 6/4', '15/16''', 427.22),
  ('Maple 6/4', '7/8''', 2460.94),
  ('Maple 6/4', '8''', 1218.0),
  ('Maple 6/4', '9/10''', 1396.5),
  ('Maple 8/4', '11/12''', 402.5),
  ('Maple 8/4', '13/14''', 661.5),
  ('Maple 8/4', '15/16''', 1681.75),
  ('Maple 8/4', '9/10''', 2111.38),
  ('Quarter-sawn Red Oak 6/4', '7''', 73.5),
  ('Quarter-sawn Red Oak 6/4', '9/10''', 286.78),
  ('Quarter-sawn Red Oak 8/4', '9/10''', 66.5),
  ('Rift cut White Oak 6/4', '8''', 126.0),
  ('Thermally Modified RO 4/4', '11/12''', 201.25),
  ('Thermally Modified RO 4/4', '9/10''', 133.0),
  ('Thermally Modified RO 6/4', '9/10''', 74.81),
  ('Walnut 4/4 SB', '11/12''', 402.5),
  ('Walnut 6/4', '11/12''', 1947.09),
  ('Walnut 6/4', '7''', 698.25),
  ('Walnut 6/4', '7/8''', 669.38),
  ('Walnut 6/4', '8''', 882.0),
  ('Walnut 6/4', '9/10''', 1246.88),
  ('Walnut 8/4', '11/12''', 1127.0),
  ('Walnut 8/4', '15/16''', 976.5),
  ('Walnut 8/4', '7/8''', 997.5),
  ('Walnut 8/4', '8''', 476.0),
  ('Walnut 8/4', '9/10''', 1379.88)
    ) v(item, r, bf)
    join inv_items i on i.list_key = 'lumber' and lower(i.name) = lower(v.item)
  on conflict do nothing;
  get diagnostics n = row_count;
  raise notice 'Test database: on hand starts from the 30 Nov count, % lines.', n;
end $$;

-- a lumber delivery's bundle range (Inventory's Deliveries in); the newest row for a slip is the one in use
create table if not exists lumber_receipt_ranges (
  id          bigint generated always as identity primary key,
  receipt_id  uuid not null references inv_receipts(id),
  range_key   text not null references lumber_ranges(key),
  set_by_name text not null,
  set_at      timestamptz not null default clock_timestamp()
);
create index if not exists lumber_receipt_ranges_idx on lumber_receipt_ranges (receipt_id, set_at desc, id desc);

-- the page's pulls: one row per cut-list line (pulled, or not used and why), and Full Custom's pulls
-- Extra tops (build 3, 13 Dec): a top that failed or was left over, kept on the extra-tops rack by number. Its sizes are
-- the usable size as measured; its length runs with the grain. Managers log them (lumber_extra_log()). The number is the
-- next one, never reused: a top entered by mistake keeps its row and its number.
create table if not exists lumber_extra_tops (
  id                uuid primary key default gen_random_uuid(),
  client_id         uuid not null unique,                  -- the page's id for the entry: sent twice, kept once
  number            int  not null unique check (number between 1 and 999999),
  species           text not null check (length(trim(species)) between 1 and 60),
  thickness_in      numeric not null check (thickness_in >= 0.5 and thickness_in <= 3),    -- what it will clean up to
  width_in          numeric not null check (width_in > 0 and width_in <= 120),
  length_in         numeric not null check (length_in > 0 and length_in <= 288),
  why               text not null check (why in ('sanded_through', 'glue_line', 'tear_out', 'wrong_size', 'wont_clean_up',
                                                 'finish', 'extra_made', 'order_changed', 'other')),
  note              text check (length(note) <= 300),
  from_job_id       uuid references jobs(id),
  from_sheet_number int,
  from_sheet_id     uuid references sheets(id),
  logged_at         timestamptz not null default now(),
  by_id             uuid references profiles(id),
  by_name           text not null,
  voided_at         timestamptz,
  voided_by_name    text,
  void_reason       text check (length(void_reason) <= 300),
  constraint lumber_extra_tops_other check (why <> 'other' or length(trim(coalesce(note, ''))) > 0)
);

-- why a top is on the rack: failures and extras are one list and one count (Luke, 12 Dec)
create or replace function lumber_extra_why() returns table (key text, words text, sort int)
language sql immutable as $$
  values ('sanded_through', 'Sanded through', 1), ('glue_line', 'Glue line', 2), ('tear_out', 'Tear-out or chip', 3),
         ('wrong_size', 'Wrong size', 4), ('wont_clean_up', 'Would not clean up', 5), ('finish', 'Finish', 6),
         ('extra_made', 'Extra made', 7), ('order_changed', 'Order changed', 8), ('other', 'Other', 9)
$$;
-- S-007, S-123, S-1234
create or replace function lumber_extra_label(p_number int) returns text
language sql immutable as $$ select 'S-' || case when p_number < 1000 then lpad(p_number::text, 3, '0') else p_number::text end $$;
-- the lumber a top of this thickness is made from, in inches: 1" from 5/4, 1.18–1.25" from 6/4, 1.5" from 7/4
-- (sf-lumber.js GROUP_OWN, the first of each); the board feet a table reclaims are counted at it
create or replace function lumber_extra_lumber_in(p_th numeric) returns numeric
language sql immutable as $$ select case when p_th <= 1 then 1.25 when p_th < 1.5 then 1.5 else 1.75 end $$;
-- How many of a top (p_tw × p_tl) one extra top (p_w × p_l) makes. The fit rule (Luke, 13 Dec; use them quickly, not
-- perfectly): each way, the extra top is the same size (to 1/16") or at least p_trim bigger per piece, with no upper limit,
-- so a big top can make one smaller table or several. Grain runs the length, so a rectangle is never turned; a round is
-- counted across the piece (a 30 × 60 makes three 18" rounds). The same wood and at least as thick (any thicker) are the
-- caller's. sf-lumber.js extraFit() is the same rule, word for word.
create or replace function lumber_extra_fit(p_w numeric, p_l numeric, p_tw numeric, p_tl numeric, p_round boolean, p_trim numeric) returns int
language sql immutable as $$
  with way(x, t, k) as (values (p_w, p_tw, 1), (p_l, p_tl, 2), (p_w, p_tl, 3), (p_l, p_tw, 4)),
       n as (select k, case when abs(x - t) <= 0.07 then 1 else coalesce(floor(x / nullif(t + greatest(coalesce(p_trim, 0), 0), 0))::int, 0) end as c from way)
  select case when coalesce(p_w, 0) <= 0 or coalesce(p_l, 0) <= 0 or coalesce(p_tw, 0) <= 0 or coalesce(p_tl, 0) <= 0 then 0
              when coalesce(p_round, false) then greatest((select c from n where k = 1) * (select c from n where k = 2),
                                                          (select c from n where k = 3) * (select c from n where k = 4))
              else (select c from n where k = 1) * (select c from n where k = 2) end
$$;

create table if not exists lumber_pulls (
  id                 uuid primary key default gen_random_uuid(),
  client_id          uuid not null unique,                 -- the tablet's id for the line: a resend can't record it twice
  list_id            uuid not null,                        -- one press of Pulled; Undo takes back the whole list
  line_no            int  not null check (line_no between 1 and 200),
  kind               text not null check (kind in ('pull', 'skip', 'full_custom')),
  source             text not null check (source in ('bundle', 'rack', 'extra')),   -- extra: an extra top used instead of lumber (build 3)
  item_id            uuid not null references inv_items(id),
  range_key          text references lumber_ranges(key),
  board_ft           int  check (board_ft is null or board_ft between 3 and 24),
  rack_len_in        numeric check (rack_len_in is null or (rack_len_in > 0 and rack_len_in <= 288)),
  width_in           numeric check (width_in is null or (width_in >= 0 and width_in <= 2000)),
  boards             int  check (boards is null or boards between 0 and 500),
  suggested_width_in numeric check (suggested_width_in is null or suggested_width_in >= 0),
  board_feet         numeric not null default 0,           -- worked out here from the width, the length and the stock
  cut                jsonb not null default '[]',          -- the pattern planned: [{"start": 74, "n": 1}, {"start": 62, "n": 1}]
  leftover_in        numeric,
  end_action         text check (end_action in ('saved', 'scrap')),
  end_len_in         numeric,
  end_for            text check (length(end_for) <= 200),
  reason             text check (reason in ('out', 'bad', 'short', 'other')),
  note               text check (length(note) <= 300),
  plan_bf            numeric,                              -- the whole plan's board feet
  one_size_bf        numeric,                              -- what one size per board would have taken
  allowance          numeric,
  held_released      boolean not null default false,
  pulled_at          timestamptz not null default now(),
  by_id              uuid references profiles(id),
  by_name            text not null,
  puller_id          uuid references lumber_pullers(id),
  puller_name        text,
  voided_at          timestamptz,
  voided_by_name     text,
  void_kind          text check (void_kind in ('undo', 'mistake')),
  void_reason        text check (length(void_reason) <= 300),
  extra_top_id       uuid references lumber_extra_tops(id),    -- source extra: the top used; cut holds the tops it made [{"w","l","th","n","round"}]
  reclaimed_bf       numeric check (reclaimed_bf is null or reclaimed_bf >= 0),   -- source extra: those tops' board feet at lumber thickness
  constraint lumber_pulls_where check ((source = 'bundle' and range_key is not null and board_ft is not null and rack_len_in is null and extra_top_id is null)
                                    or (source = 'rack' and rack_len_in is not null and range_key is null and board_ft is null and extra_top_id is null)
                                    or (source = 'extra' and kind = 'pull' and extra_top_id is not null and reclaimed_bf is not null
                                        and range_key is null and board_ft is null and rack_len_in is null)),
  constraint lumber_pulls_skip check (kind <> 'skip' or reason is not null),
  constraint lumber_pulls_width check (kind = 'skip' or width_in > 0)
);
create index if not exists lumber_pulls_list_idx on lumber_pulls (list_id);
create index if not exists lumber_pulls_at_idx on lumber_pulls (pulled_at);

create table if not exists lumber_pull_sheets (
  pull_id      uuid not null references lumber_pulls(id),
  job_id       uuid not null references jobs(id),
  sheet_number int  not null,
  sheet_id     uuid references sheets(id),
  primary key (pull_id, job_id, sheet_number)
);
create index if not exists lumber_pull_sheets_sheet_idx on lumber_pull_sheets (job_id, sheet_number);
create index if not exists lumber_pulls_extra_idx on lumber_pulls (extra_top_id) where extra_top_id is not null;

-- What happened to an extra top other than being used (that is a pull line, source extra): Won't work, for one table;
-- Not there, off the rack (both the lumber page's); Thrown out, a manager's. Entered by mistake marks one; nothing is deleted.
create table if not exists lumber_extra_events (
  id             uuid primary key default gen_random_uuid(),
  client_id      uuid not null unique,
  top_id         uuid not null references lumber_extra_tops(id),
  kind           text not null check (kind in ('wont_work', 'not_there', 'tossed')),
  job_id         uuid references jobs(id),                  -- won't work: the table it won't work for
  sheet_number   int,
  sheet_id       uuid references sheets(id),
  note           text check (length(note) <= 300),
  at             timestamptz not null default now(),
  by_id          uuid references profiles(id),
  by_name        text not null,
  puller_id      uuid references lumber_pullers(id),
  puller_name    text,
  voided_at      timestamptz,
  voided_by_name text,
  void_kind      text check (void_kind in ('undo', 'mistake')),
  void_reason    text check (length(void_reason) <= 300),
  constraint lumber_extra_events_sheet check (kind <> 'wont_work' or (job_id is not null and sheet_number is not null))
);
create index if not exists lumber_extra_events_top_idx on lumber_extra_events (top_id);

-- the offcut rack: every end saved, offcut used, added, or found not there
create table if not exists lumber_rack (
  id             uuid primary key default gen_random_uuid(),
  client_id      uuid not null unique,
  item_id        uuid not null references inv_items(id),
  len_in         numeric not null check (len_in > 0 and len_in <= 288),
  width_in       numeric not null check (width_in <> 0 and abs(width_in) <= 5000),   -- + on the rack, − off it
  kind           text not null check (kind in ('saved', 'added', 'used', 'found', 'not_there', 'all_gone')),
  pull_id        uuid references lumber_pulls(id),
  home           text check (length(home) <= 200),
  note           text check (length(note) <= 300),
  at             timestamptz not null default now(),
  by_id          uuid references profiles(id),
  by_name        text not null,
  puller_id      uuid references lumber_pullers(id),
  puller_name    text,
  voided_at      timestamptz,
  voided_by_name text,
  void_kind      text check (void_kind in ('undo', 'mistake')),
  void_reason    text check (length(void_reason) <= 300)
);
create index if not exists lumber_rack_lot_idx on lumber_rack (item_id, len_in);

-- bundle on hand set by hand: "out of those boards" on a one-length rack sets it to 0
create table if not exists lumber_adjust (
  id             uuid primary key default gen_random_uuid(),
  item_id        uuid not null references inv_items(id),
  range_key      text not null references lumber_ranges(key),
  board_feet     numeric not null,
  kind           text not null check (kind in ('out')),
  pull_id        uuid references lumber_pulls(id),
  at             timestamptz not null default now(),
  by_name        text not null,
  puller_name    text,
  voided_at      timestamptz,
  voided_by_name text
);

-- 13'+ held at or below its minimum, released by a lead for one cut list
create table if not exists lumber_releases (
  id          uuid primary key default gen_random_uuid(),
  client_id   uuid not null unique,
  item_id     uuid not null references inv_items(id),
  lead_name   text not null check (length(trim(lead_name)) between 1 and 40),
  reason      text not null check (length(trim(reason)) between 1 and 300),
  sheets      jsonb not null default '[]',
  at          timestamptz not null default now(),
  by_id       uuid references profiles(id),
  by_name     text not null
);

-- the end of a day, shop time: pulls on a count's own day are taken as counted
create or replace function lumber_day_end(p date) returns timestamptz
language sql stable as $$ select ((p + 1)::timestamp at time zone 'America/Indiana/Indianapolis') $$;

-- What on hand starts from: the later of the latest lumber count (marked done on Inventory, or the
-- starting count) and lumber_start. Every item has a row per range it was counted in.
create or replace view v_lumber_base with (security_invoker = true) as
with cnt as (
  select max(m.month_end) as as_of from inv_months m
   where (m.lumber_done_at is not null or m.kind = 'starting')
     and exists (select 1 from inv_lumber_lines l where l.month_end = m.month_end and cardinality(l.bundles) > 0)
), st as (select max(as_of) as as_of from lumber_start), pick as (
  select case when st.as_of is not null and (cnt.as_of is null or st.as_of > cnt.as_of) then 'start' else 'count' end as source,
         case when st.as_of is not null and (cnt.as_of is null or st.as_of > cnt.as_of) then st.as_of else cnt.as_of end as as_of
    from cnt, st
)
select p.as_of, p.source, l.item_id, lumber_range_key(l.length_in) as range_key,
       round(sum(l.length_in * l.width_in * (select coalesce(sum(b), 0) from unnest(l.bundles) b) * inv_stock_in(i.stock) / 144), 2) as board_feet
  from pick p join inv_lumber_lines l on p.source = 'count' and l.month_end = p.as_of
  join inv_items i on i.id = l.item_id
 group by p.as_of, p.source, l.item_id, lumber_range_key(l.length_in)
union all
select p.as_of, p.source, s.item_id, s.range_key, s.board_feet
  from pick p join lumber_start s on p.source = 'start' and s.as_of = p.as_of;

-- the newest range given to each delivery
create or replace view v_lumber_receipts with (security_invoker = true) as
select r.id as receipt_id, r.received_on, r.supplier, r.item_id, r.board_feet, r.note, r.entered_by_name, r.entered_at,
       (select x.range_key from lumber_receipt_ranges x where x.receipt_id = r.id order by x.set_at desc, x.id desc limit 1) as range_key
  from inv_receipts r
 where r.kind = 'lumber' and r.mistake_at is null;

-- On hand by species, thickness and bundle range: base + deliveries since − pulls since ± set by hand.
-- A delivery with no range yet shows as range null (on hand, but the cut list can't plan with it).
create or replace view v_lumber_on_hand with (security_invoker = true) as
with b as (select distinct as_of, source from v_lumber_base), moves as (
  select item_id, range_key, board_feet as base_bf, 0::numeric as in_bf, 0::numeric as out_bf, 0::numeric as adj_bf from v_lumber_base
  union all
  select r.item_id, r.range_key, 0, r.board_feet, 0, 0 from v_lumber_receipts r, b where r.received_on > b.as_of
  union all
  select p.item_id, p.range_key, 0, 0, p.board_feet, 0 from lumber_pulls p, b
   where p.source = 'bundle' and p.kind in ('pull', 'full_custom') and p.voided_at is null and p.pulled_at >= lumber_day_end(b.as_of)
  union all
  select a.item_id, a.range_key, 0, 0, 0, a.board_feet from lumber_adjust a, b where a.voided_at is null and a.at >= lumber_day_end(b.as_of)
)
select i.id as item_id, i.name, i.species, inv_norm(i.species) as sp, i.stock, m.range_key,
       rg.long_ft, rg.short_ft, (rg.short_ft >= 13) as is_long,
       round(sum(m.base_bf), 2) as base_bf, round(sum(m.in_bf), 2) as received_bf, round(sum(m.out_bf), 2) as pulled_bf, round(sum(m.adj_bf), 2) as set_bf,
       round(sum(m.base_bf + m.in_bf - m.out_bf + m.adj_bf), 2) as board_feet,
       (select as_of from b) as as_of, (select source from b) as base_source
  from moves m join inv_items i on i.id = m.item_id
  left join lumber_ranges rg on rg.key = m.range_key
 group by i.id, i.name, i.species, i.stock, m.range_key, rg.long_ft, rg.short_ft;

-- the offcut rack, lot by lot (a lot = a wood and a length)
create or replace view v_lumber_rack with (security_invoker = true) as
select r.item_id, i.name, i.species, inv_norm(i.species) as sp, i.stock, r.len_in,
       round(sum(r.width_in), 2) as width_in,
       round(sum(r.width_in) * r.len_in * inv_stock_in(i.stock) / 144, 2) as board_feet,
       (array_agg(r.home order by r.at desc) filter (where r.kind = 'saved' and r.home is not null))[1] as home,
       max(r.at) as last_at
  from lumber_rack r join inv_items i on i.id = r.item_id
 where r.voided_at is null
 group by r.item_id, i.name, i.species, i.stock, r.len_in
having sum(r.width_in) > 0.01;

-- Every extra top logged (not entered by mistake) and where it stands: on the rack, used (on which sheet, and the board feet
-- that table reclaimed), thrown out, or not there when looked for. Board feet at the lumber thickness its own thickness comes from.
create or replace view v_lumber_extra_tops with (security_invoker = true) as
select t.id, t.number, lumber_extra_label(t.number) as label, t.species, inv_norm(t.species) as sp,
       t.thickness_in, t.width_in, t.length_in, t.why, w.words as why_words, t.note,
       t.from_job_id, t.from_sheet_number, fj.project_id as from_project, fs.item_code as from_item_code,
       t.logged_at, t.by_name, extract(year from t.logged_at at time zone 'America/Indiana/Indianapolis')::int as logged_year,
       round(lumber_extra_lumber_in(t.thickness_in) * t.width_in * t.length_in / 144, 2) as board_feet,
       u.id as use_id, u.list_id as use_list_id, u.pulled_at as used_at, u.reclaimed_bf, coalesce(u.puller_name, u.by_name) as used_by, u.cut as used_cut,
       uj.project_id as used_project, us.item_code as used_item_code, ups.sheet_number as used_sheet_number,
       g.id as gone_id, g.kind as gone_kind, g.at as gone_at, coalesce(g.puller_name, g.by_name) as gone_by, g.note as gone_note,
       case when u.id is not null then 'used' when g.kind = 'tossed' then 'tossed' when g.kind = 'not_there' then 'not_there' else 'rack' end as status
  from lumber_extra_tops t
  join lumber_extra_why() w on w.key = t.why
  left join jobs fj on fj.id = t.from_job_id
  left join sheets fs on fs.id = t.from_sheet_id
  left join lateral (select p.* from lumber_pulls p where p.extra_top_id = t.id and p.voided_at is null order by p.pulled_at desc limit 1) u on true
  left join lateral (select ps.* from lumber_pull_sheets ps where ps.pull_id = u.id limit 1) ups on true
  left join jobs uj on uj.id = ups.job_id
  left join sheets us on us.id = ups.sheet_id
  left join lateral (select e.* from lumber_extra_events e where e.top_id = t.id and e.kind in ('tossed', 'not_there') and e.voided_at is null
                      order by e.at desc limit 1) g on true
 where t.voided_at is null;

-- each lumber count against what on hand said that day: the gap, by wood and range
create or replace view v_lumber_count_gaps with (security_invoker = true) as
with counts as (
  select m.month_end as as_of from inv_months m
   where m.lumber_done_at is not null and m.kind = 'count'
     and exists (select 1 from inv_lumber_lines l where l.month_end = m.month_end and cardinality(l.bundles) > 0)
), prev as (
  select c.as_of, greatest((select max(m2.month_end) from inv_months m2 where m2.month_end < c.as_of and (m2.lumber_done_at is not null or m2.kind = 'starting')),
                           (select max(s.as_of) from lumber_start s where s.as_of < c.as_of)) as from_date
    from counts c
), was as (
  select p.as_of, l.item_id, lumber_range_key(l.length_in) as range_key,
         sum(l.length_in * l.width_in * (select coalesce(sum(b), 0) from unnest(l.bundles) b) * inv_stock_in(i.stock) / 144) as bf, 'base' as what
    from prev p join inv_lumber_lines l on l.month_end = p.from_date join inv_items i on i.id = l.item_id
   where not exists (select 1 from lumber_start s where s.as_of = p.from_date)
   group by 1, 2, 3
  union all
  select p.as_of, s.item_id, s.range_key, s.board_feet, 'base' from prev p join lumber_start s on s.as_of = p.from_date
  union all
  select p.as_of, r.item_id, r.range_key, r.board_feet, 'in' from prev p join v_lumber_receipts r on r.received_on > p.from_date and r.received_on <= p.as_of
  union all
  select p.as_of, x.item_id, x.range_key, -x.board_feet, 'out' from prev p join lumber_pulls x
      on x.source = 'bundle' and x.kind in ('pull', 'full_custom') and x.voided_at is null
     and x.pulled_at >= lumber_day_end(p.from_date) and x.pulled_at < lumber_day_end(p.as_of)
  union all
  select p.as_of, a.item_id, a.range_key, a.board_feet, 'set' from prev p join lumber_adjust a
      on a.voided_at is null and a.at >= lumber_day_end(p.from_date) and a.at < lumber_day_end(p.as_of)
  union all
  select c.as_of, l.item_id, lumber_range_key(l.length_in),
         -sum(l.length_in * l.width_in * (select coalesce(sum(b), 0) from unnest(l.bundles) b) * inv_stock_in(i.stock) / 144), 'counted'
    from counts c join inv_lumber_lines l on l.month_end = c.as_of join inv_items i on i.id = l.item_id
   group by 1, 2, 3
)
select w.as_of, i.name, w.range_key,
       round(sum(w.bf) filter (where w.what <> 'counted'), 2) as on_hand_said,
       round(-sum(w.bf) filter (where w.what = 'counted'), 2) as counted,
       round(sum(w.bf), 2) as gap        -- on hand said − counted: more than 0 means less was there than the pulls left
  from was w join inv_items i on i.id = w.item_id
 where (select from_date from prev p where p.as_of = w.as_of) is not null
 group by w.as_of, i.name, w.range_key;


-- ---------------------------------------------------------------------
-- 7. The list of tables waiting, and everything the page needs
-- ---------------------------------------------------------------------
-- Every sheet In Production that goes through Milling and still needs lumber: no pull yet, and Milling
-- hasn't counted any of its pieces. held = Monday hasn't said Handed Off, so Milling doesn't see it yet:
-- the page lists the rest by Milling's finish-by date, and plans every one as a job waiting.
create or replace function lumber_queue() returns jsonb
language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(x order by x.finish_by nulls last, x.project_id, x.sheet_number), '[]')
    from (
      select j.id as job_id, j.project_id, j.name as job_name, j.delivery_date,
             j.delivery_date - (select f.days from v_finish_by_days f where f.department = 'milling') as finish_by,
             (not j.is_test and j.handed_off is false) as held,
             s.id as sheet_id, s.sheet_number, s.item_code, s.species, s.shape, s.width, s.length, s.thickness, s.qty,
             (s.pdf_path is not null) as has_page, s.png_path, (s.pdf_uploaded_at is not null) as pages_ready,
             (select count(*) from sheets s2 where s2.work_order_id = w.id) as job_sheets,
             lumber_tops_for(s.id) as tops
        from jobs j
        join work_orders w on w.job_id = j.id and w.is_current
        join sheets s on s.work_order_id = w.id
        join sheet_progress sp on sp.sheet_id = s.id and sp.department = 'milling'
       where j.is_active and sees_lane(j.is_test) and sp.qty_done = 0
         and not exists (select 1 from lumber_pull_sheets ps join lumber_pulls p on p.id = ps.pull_id
                          where ps.job_id = j.id and ps.sheet_number = s.sheet_number and p.kind = 'pull' and p.voided_at is null)
    ) x
$$;

-- Full Custom's sheets (and every other sheet in production, behind a link on the page)
create or replace function lumber_sheets() returns jsonb
language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(x order by x.full_custom desc, x.delivery_date nulls last, x.project_id, x.sheet_number), '[]')
    from (
      select j.id as job_id, j.project_id, j.name as job_name, j.delivery_date,
             s.id as sheet_id, s.sheet_number, s.item_code, s.species, s.shape, s.width, s.length, s.thickness, s.qty,
             (s.pdf_path is not null) as has_page, s.png_path, (s.pdf_uploaded_at is not null) as pages_ready,
             exists (select 1 from sheet_progress p where p.sheet_id = s.id and p.department = 'full_custom') as full_custom
        from jobs j
        join work_orders w on w.job_id = j.id and w.is_current
        join sheets s on s.work_order_id = w.id
       where j.is_active and sees_lane(j.is_test)
    ) x
$$;

-- what the page shows on its Today tab: the last day's pulls and rack moves, newest first
create or replace function lumber_today() returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object(
    'pulls', coalesce((select jsonb_agg(jsonb_build_object(
        'id', p.id, 'list_id', p.list_id, 'line_no', p.line_no, 'kind', p.kind, 'source', p.source, 'item_id', p.item_id, 'item', i.name,
        'range_key', p.range_key, 'board_ft', p.board_ft, 'rack_len_in', p.rack_len_in, 'width_in', p.width_in, 'suggested_width_in', p.suggested_width_in,
        'board_feet', p.board_feet, 'cut', p.cut, 'leftover_in', p.leftover_in, 'end_action', p.end_action, 'end_len_in', p.end_len_in, 'end_for', p.end_for,
        'reason', p.reason, 'note', p.note, 'pulled_at', p.pulled_at, 'puller_name', p.puller_name, 'by_name', p.by_name,
        'voided_at', p.voided_at, 'void_kind', p.void_kind,
        'extra_top_id', p.extra_top_id, 'reclaimed_bf', p.reclaimed_bf,
        'extra_label', (select lumber_extra_label(x.number) from lumber_extra_tops x where x.id = p.extra_top_id),
        'sheets', (select coalesce(jsonb_agg(jsonb_build_object('job_id', ps.job_id, 'sheet_number', ps.sheet_number, 'project_id', j.project_id, 'item_code', s.item_code)), '[]')
                     from lumber_pull_sheets ps join jobs j on j.id = ps.job_id left join sheets s on s.id = ps.sheet_id where ps.pull_id = p.id))
        order by p.pulled_at desc, p.line_no)
        from lumber_pulls p join inv_items i on i.id = p.item_id where p.pulled_at > now() - interval '24 hours'), '[]'),
    'rack', coalesce((select jsonb_agg(jsonb_build_object('id', r.id, 'kind', r.kind, 'item', i.name, 'item_id', r.item_id, 'len_in', r.len_in,
        'width_in', r.width_in, 'pull_id', r.pull_id, 'home', r.home, 'note', r.note, 'at', r.at, 'puller_name', r.puller_name,
        'voided_at', r.voided_at, 'void_kind', r.void_kind) order by r.at desc)
        from lumber_rack r join inv_items i on i.id = r.item_id where r.at > now() - interval '24 hours'), '[]'),
    -- extra tops: Won't work, Not there, Thrown out (build 3)
    'extras', coalesce((select jsonb_agg(jsonb_build_object('id', e.id, 'kind', e.kind, 'top_id', e.top_id, 'label', lumber_extra_label(t.number),
        'species', t.species, 'width_in', t.width_in, 'length_in', t.length_in, 'thickness_in', t.thickness_in,
        'job_id', e.job_id, 'sheet_number', e.sheet_number, 'project_id', j.project_id, 'item_code', s.item_code, 'note', e.note,
        'at', e.at, 'puller_name', e.puller_name, 'by_name', e.by_name, 'voided_at', e.voided_at, 'void_kind', e.void_kind) order by e.at desc)
        from lumber_extra_events e join lumber_extra_tops t on t.id = e.top_id left join jobs j on j.id = e.job_id left join sheets s on s.id = e.sheet_id
       where e.at > now() - interval '24 hours'), '[]'));
$$;

-- Everything the lumber page needs, in one call. The planner runs on the page.
create or replace function lumber_data() returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  if not lumber_ok() then raise exception 'The lumber page is for the Lumber login and the office.' using errcode = 'insufficient_privilege'; end if;
  return jsonb_build_object(
    'who', jsonb_build_object('name', my_name(), 'lumber', am_lumber(), 'manager', is_manager(), 'database', which_database()),
    'switches', (select jsonb_object_agg(key, is_on) from lumber_switches),
    'rules', (select jsonb_object_agg(key, value) from v_lumber_rules),
    'ranges', (select jsonb_agg(jsonb_build_object('key', key, 'long_ft', long_ft, 'short_ft', short_ft) order by sort_order) from lumber_ranges),
    'items', (select coalesce(jsonb_agg(jsonb_build_object('id', i.id, 'name', i.name, 'species', i.species, 'sp', inv_norm(i.species), 'stock', i.stock,
                     'nom', inv_stock_in(i.stock), 'min_bf', m.board_feet) order by i.sort_order, i.name), '[]')
                from inv_items i left join v_lumber_minimums m on m.item_id = i.id where i.list_key = 'lumber' and not i.retired),
    'on_hand', (select coalesce(jsonb_agg(jsonb_build_object('item_id', item_id, 'range_key', range_key, 'board_feet', board_feet)), '[]')
                  from v_lumber_on_hand where board_feet <> 0),
    'base', (select jsonb_build_object('as_of', as_of, 'source', source) from v_lumber_base limit 1),
    'rack', (select coalesce(jsonb_agg(jsonb_build_object('item_id', item_id, 'sp', sp, 'stock', stock, 'len_in', len_in, 'width_in', width_in, 'home', home)
                     order by name, len_in), '[]') from v_lumber_rack),
    'homes', (select coalesce(jsonb_agg(jsonb_build_object('species', h.species, 'sp', inv_norm(coalesce(m.inventory_species, h.species)), 'g', h.grp,
                     'C', h.start_in, 'weekly', h.weekly, 'avgW', h.avg_w, 'name', h.name, 'one', h.one, 'small', h.small, 'jobs', h.jobs)), '[]')
                from lumber_homes h cross join lateral inv_species_for(h.species) m where h.retired_at is null),
    'pullers', (select coalesce(jsonb_agg(jsonb_build_object('id', id, 'name', name) order by sort_order, name), '[]') from lumber_pullers where active),
    -- extra tops on the rack (build 3), each with the tables it won't work for ("job id|sheet number")
    'extras', (select coalesce(jsonb_agg(jsonb_build_object('id', x.id, 'number', x.number, 'label', x.label, 'species', x.species, 'sp', x.sp,
                     'thickness_in', x.thickness_in, 'width_in', x.width_in, 'length_in', x.length_in, 'why', x.why, 'why_words', x.why_words,
                     'note', x.note, 'logged_at', x.logged_at, 'by_name', x.by_name, 'from_project', x.from_project, 'from_item_code', x.from_item_code,
                     'board_feet', x.board_feet,
                     'no', (select coalesce(jsonb_agg(e.job_id::text || '|' || e.sheet_number), '[]') from lumber_extra_events e
                             where e.top_id = x.id and e.kind = 'wont_work' and e.voided_at is null)) order by x.number), '[]')
                from v_lumber_extra_tops x where x.status = 'rack'),
    'extra_whys', (select jsonb_agg(jsonb_build_object('key', key, 'words', words) order by sort) from lumber_extra_why()),
    'queue', lumber_queue(),
    'sheets', lumber_sheets(),
    'today', lumber_today(),
    'now', now());
end $$;


-- ---------------------------------------------------------------------
-- 8. The page's writes
-- ---------------------------------------------------------------------
-- the rack lot's width now (locked by the caller's transaction order)
create or replace function lumber_rack_width(p_item uuid, p_len numeric) returns numeric
language sql stable security definer set search_path = public as $$
  select coalesce(sum(width_in), 0) from lumber_rack where item_id = p_item and len_in = p_len and voided_at is null;
$$;

create or replace function lumber_puller(p_id uuid) returns lumber_pullers
language plpgsql stable security definer set search_path = public as $$
declare v lumber_pullers;
begin
  select * into v from lumber_pullers where id = p_id and active;
  if v.id is null then raise exception 'Pick who''s pulling wood first.'; end if;
  return v;
end $$;

-- One cut list, pulled. p = {puller_id, sheets: [{job_id, sheet_number}], plan_bf, one_size_bf, allowance, held_released,
--   lines: [{client_id, line_no, kind, source, item_id, range_key, board_ft, rack_len_in, width_in, boards, suggested_width_in,
--            cut, leftover_in, end_action, end_len_in, end_for, reason, note, all_gone}]}
--   all_gone (a rack line): "that's all there was of these", so the rest of that lot comes off the rack with the pull.
-- Sent twice, it is kept once. Everything it records stays; Undo and Entered by mistake mark it.
create or replace function lumber_pull_save(p_list_id uuid, p jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_puller lumber_pullers; l jsonb; s jsonb; v_id uuid; it inv_items; rg lumber_ranges; v_job jobs; v_sheet uuid;
  v_bf numeric; v_total numeric := 0; v_n int := 0; v_len numeric; v_have numeric; v_w numeric; v_kind text; v_end numeric;
  v_sheets jsonb := '[]'; v_onhand numeric; v_notes jsonb := '[]';
begin
  if not lumber_ok() then raise exception 'The lumber page is for the Lumber login and the office.' using errcode = 'insufficient_privilege'; end if;
  if p_list_id is null then raise exception 'The page sent no id for the cut list. Reload the page.'; end if;
  if exists (select 1 from lumber_pulls where list_id = p_list_id) then
    return jsonb_build_object('ok', true, 'already', true, 'list_id', p_list_id);
  end if;
  v_puller := lumber_puller((p ->> 'puller_id')::uuid);
  if jsonb_typeof(p -> 'lines') is distinct from 'array' or jsonb_array_length(p -> 'lines') = 0 then raise exception 'There are no lines to record.'; end if;
  if jsonb_array_length(p -> 'lines') > 200 then raise exception 'A cut list has at most 200 lines.'; end if;

  -- the sheets it was for
  for s in select * from jsonb_array_elements(coalesce(p -> 'sheets', '[]')) loop
    select * into v_job from jobs where id = (s ->> 'job_id')::uuid;
    if v_job.id is null or not sees_lane(v_job.is_test) then raise exception 'One of the sheets isn''t a job this login can see.'; end if;
    select sh.id into v_sheet from work_orders w join sheets sh on sh.work_order_id = w.id
     where w.job_id = v_job.id and w.is_current and sh.sheet_number = (s ->> 'sheet_number')::int;
    if v_sheet is null then raise exception '% has no sheet %.', coalesce(v_job.project_id, v_job.name), s ->> 'sheet_number'; end if;
    v_sheets := v_sheets || jsonb_build_object('job_id', v_job.id, 'sheet_number', (s ->> 'sheet_number')::int, 'sheet_id', v_sheet);
  end loop;

  for l in select * from jsonb_array_elements(p -> 'lines') loop
    v_kind := l ->> 'kind';
    if v_kind not in ('pull', 'skip', 'full_custom') then raise exception 'A line is a pull, a line not used, or a Full Custom pull.'; end if;
    if v_kind <> 'skip' and jsonb_array_length(v_sheets) = 0 then raise exception 'Say which sheet the wood is for.'; end if;
    select * into it from inv_items where id = (l ->> 'item_id')::uuid and list_key = 'lumber';
    if it.id is null then raise exception 'A line''s wood isn''t on the lumber list.'; end if;
    v_w := nullif(l ->> 'width_in', '')::numeric;
    if v_kind <> 'skip' and (v_w is null or v_w <= 0 or v_w > 2000) then raise exception 'Type the width pulled, in inches.'; end if;
    if v_kind = 'skip' and coalesce(l ->> 'reason', '') not in ('out', 'bad', 'short', 'other') then raise exception 'Say why a line wasn''t used.'; end if;
    if v_kind = 'skip' and l ->> 'reason' = 'other' and length(trim(coalesce(l ->> 'note', ''))) = 0 then raise exception 'Say in a few words why the line wasn''t used.'; end if;
    if l ->> 'source' = 'bundle' then
      select * into rg from lumber_ranges where key = l ->> 'range_key';
      if rg.key is null then raise exception 'A line''s bundle range isn''t one the page knows.'; end if;
      if (l ->> 'board_ft')::int not in (rg.long_ft, rg.short_ft) then raise exception 'A % bundle has % boards, not %.', rg.key,
        case when rg.long_ft = rg.short_ft then rg.long_ft || '''' else rg.short_ft || ''' and ' || rg.long_ft || '''' end, (l ->> 'board_ft') || ''''; end if;
      v_len := (l ->> 'board_ft')::int * 12;
    elsif l ->> 'source' = 'rack' then
      v_len := round((l ->> 'rack_len_in')::numeric * 2) / 2;
      if v_len is null or v_len <= 0 then raise exception 'A rack line has no length.'; end if;
    else raise exception 'A line comes from a bundle or the offcut rack.';
    end if;
    v_bf := case when v_kind = 'skip' then 0 else round(v_w * v_len * inv_stock_in(it.stock) / 144, 2) end;
    insert into lumber_pulls (client_id, list_id, line_no, kind, source, item_id, range_key, board_ft, rack_len_in, width_in, boards,
                              suggested_width_in, board_feet, cut, leftover_in, end_action, end_len_in, end_for, reason, note,
                              plan_bf, one_size_bf, allowance, held_released, by_id, by_name, puller_id, puller_name)
    values ((l ->> 'client_id')::uuid, p_list_id, coalesce((l ->> 'line_no')::int, v_n + 1), v_kind, l ->> 'source', it.id,
            case when l ->> 'source' = 'bundle' then rg.key end, case when l ->> 'source' = 'bundle' then (l ->> 'board_ft')::int end,
            case when l ->> 'source' = 'rack' then v_len end, case when v_kind = 'skip' then null else v_w end,
            nullif(l ->> 'boards', '')::int, nullif(l ->> 'suggested_width_in', '')::numeric, v_bf, coalesce(l -> 'cut', '[]'),
            nullif(l ->> 'leftover_in', '')::numeric, case when v_kind = 'skip' then null else nullif(l ->> 'end_action', '') end,
            nullif(l ->> 'end_len_in', '')::numeric, left(nullif(trim(coalesce(l ->> 'end_for', '')), ''), 200),
            case when v_kind = 'skip' then l ->> 'reason' end, left(nullif(trim(coalesce(l ->> 'note', '')), ''), 300),
            nullif(p ->> 'plan_bf', '')::numeric, nullif(p ->> 'one_size_bf', '')::numeric, nullif(p ->> 'allowance', '')::numeric,
            coalesce((p ->> 'held_released')::boolean, false), auth.uid(), my_name(), v_puller.id, v_puller.name)
    returning id into v_id;
    insert into lumber_pull_sheets (pull_id, job_id, sheet_number, sheet_id)
    select v_id, (x ->> 'job_id')::uuid, (x ->> 'sheet_number')::int, (x ->> 'sheet_id')::uuid from jsonb_array_elements(v_sheets) x;
    v_n := v_n + 1; v_total := v_total + v_bf;

    if v_kind <> 'skip' and l ->> 'source' = 'rack' then
      -- the offcut used comes off the rack; a rack that held less than was used held at least that much
      perform 1 from inv_items where id = it.id for update;
      v_have := lumber_rack_width(it.id, v_len);
      if v_have < v_w then
        insert into lumber_rack (client_id, item_id, len_in, width_in, kind, pull_id, by_id, by_name, puller_id, puller_name, note)
        values (gen_random_uuid(), it.id, v_len, v_w - v_have, 'found', v_id, auth.uid(), my_name(), v_puller.id, v_puller.name, 'More was there than the page knew');
      end if;
      insert into lumber_rack (client_id, item_id, len_in, width_in, kind, pull_id, by_id, by_name, puller_id, puller_name)
      values (gen_random_uuid(), it.id, v_len, -v_w, 'used', v_id, auth.uid(), my_name(), v_puller.id, v_puller.name);
      -- "That's all there was of these": what the count still holds of that lot comes off with the pull (and back with its Undo)
      if coalesce((l ->> 'all_gone')::boolean, false) then
        v_have := lumber_rack_width(it.id, v_len);
        if v_have > 0.01 then
          insert into lumber_rack (client_id, item_id, len_in, width_in, kind, pull_id, by_id, by_name, puller_id, puller_name, note)
          values (gen_random_uuid(), it.id, v_len, -v_have, 'all_gone', v_id, auth.uid(), my_name(), v_puller.id, v_puller.name, 'That''s all there was of these');
        end if;
      end if;
    end if;
    if v_kind <> 'skip' and l ->> 'source' = 'bundle' and l ->> 'end_action' = 'saved' then
      v_end := round(nullif(l ->> 'end_len_in', '')::numeric * 2) / 2;
      if v_end is null or v_end <= 0 or v_end >= v_len then raise exception 'A saved end needs its length, shorter than the board.'; end if;
      insert into lumber_rack (client_id, item_id, len_in, width_in, kind, pull_id, home, by_id, by_name, puller_id, puller_name)
      values (gen_random_uuid(), it.id, v_end, v_w, 'saved', v_id, left(nullif(trim(coalesce(l ->> 'end_for', '')), ''), 200),
              auth.uid(), my_name(), v_puller.id, v_puller.name);
    end if;
    -- out of those boards: a one-length rack goes to 0 (a mixed bundle can't be, as its split isn't known); the office is flagged either way
    if v_kind = 'skip' and l ->> 'reason' = 'out' and l ->> 'source' = 'bundle' and rg.long_ft = rg.short_ft then
      select coalesce(sum(board_feet), 0) into v_onhand from v_lumber_on_hand where item_id = it.id and range_key = rg.key;
      if v_onhand <> 0 then
        insert into lumber_adjust (item_id, range_key, board_feet, kind, pull_id, by_name, puller_name)
        values (it.id, rg.key, -v_onhand, 'out', v_id, my_name(), v_puller.name);
        v_notes := v_notes || to_jsonb(format('%s %s set to 0.', it.name, rg.key));
      end if;
    end if;
  end loop;
  return jsonb_build_object('ok', true, 'list_id', p_list_id, 'lines', v_n, 'board_feet', round(v_total, 2), 'notes', v_notes);
exception when unique_violation then
  if exists (select 1 from lumber_pulls where list_id = p_list_id) then return jsonb_build_object('ok', true, 'already', true, 'list_id', p_list_id); end if;
  raise;
end $$;

-- marks a list's lines, their rack moves and settings by hand as not counting
create or replace function lumber_void(p_ids uuid[], p_kind text, p_reason text) returns int
language plpgsql security definer set search_path = public as $$
declare n int;
begin
  update lumber_pulls set voided_at = now(), voided_by_name = my_name(), void_kind = p_kind, void_reason = left(nullif(trim(coalesce(p_reason, '')), ''), 300)
   where id = any(p_ids) and voided_at is null;
  get diagnostics n = row_count;
  update lumber_rack set voided_at = now(), voided_by_name = my_name(), void_kind = p_kind, void_reason = left(nullif(trim(coalesce(p_reason, '')), ''), 300)
   where pull_id = any(p_ids) and voided_at is null;
  update lumber_adjust set voided_at = now(), voided_by_name = my_name() where pull_id = any(p_ids) and voided_at is null;
  return n;
end $$;
revoke all on function lumber_void(uuid[], text, text) from public, anon, authenticated;

-- Undo: the whole list, within a couple of minutes of pulling it (the page offers it for 8 seconds)
create or replace function lumber_undo(p_list_id uuid) returns jsonb
language plpgsql security definer set search_path = public as $$
declare ids uuid[]; v_at timestamptz; n int;
begin
  if not lumber_ok() then raise exception 'The lumber page is for the Lumber login and the office.' using errcode = 'insufficient_privilege'; end if;
  select array_agg(id), min(pulled_at) into ids, v_at from lumber_pulls where list_id = p_list_id and voided_at is null;
  if ids is null then
    if exists (select 1 from lumber_pulls where list_id = p_list_id) then return jsonb_build_object('ok', true, 'already', true); end if;
    raise exception 'That cut list isn''t recorded.';
  end if;
  if v_at < now() - interval '2 minutes' then raise exception 'It''s too late to undo. Use Entered by mistake on the Today tab.'; end if;
  n := lumber_void(ids, 'undo', 'Undo');
  return jsonb_build_object('ok', true, 'lines', n);
end $$;

-- Entered by mistake: one pulled line (and its offcuts), a whole list, or one rack entry
create or replace function lumber_mistake(p_what text, p_id uuid, p_reason text default null) returns jsonb
language plpgsql security definer set search_path = public as $$
declare ids uuid[]; n int := 0; r lumber_rack;
begin
  if not lumber_ok() then raise exception 'The lumber page is for the Lumber login and the office.' using errcode = 'insufficient_privilege'; end if;
  if p_what = 'line' then
    select array_agg(id) into ids from lumber_pulls where id = p_id;
  elsif p_what = 'list' then
    select array_agg(id) into ids from lumber_pulls where list_id = p_id;
  elsif p_what = 'rack' then
    select * into r from lumber_rack where id = p_id;
    if r.id is null then raise exception 'That rack entry isn''t recorded.'; end if;
    if r.pull_id is not null then raise exception 'That offcut came with a pull: use Entered by mistake on the pull.'; end if;
    update lumber_rack set voided_at = now(), voided_by_name = my_name(), void_kind = 'mistake', void_reason = left(nullif(trim(coalesce(p_reason, '')), ''), 300)
     where id = p_id and voided_at is null;
    get diagnostics n = row_count;
    return jsonb_build_object('ok', true, 'entries', n);
  else raise exception 'Say whether it''s a line, a list or a rack entry.';
  end if;
  if ids is null then raise exception 'That pull isn''t recorded.'; end if;
  n := lumber_void(ids, 'mistake', p_reason);
  return jsonb_build_object('ok', true, 'lines', n);
end $$;

-- The rack by hand. p = {puller_id, kind: added | not_there | all_gone, item_id, len_in, width_in (added), note}
--   not_there: the offcuts the page thought were there aren't; all_gone: "that's all there was of these"
create or replace function lumber_rack_save(p_client_id uuid, p jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare v_puller lumber_pullers; it inv_items; v_len numeric; v_w numeric; v_have numeric; v_kind text := p ->> 'kind'; v_id uuid;
begin
  if not lumber_ok() then raise exception 'The lumber page is for the Lumber login and the office.' using errcode = 'insufficient_privilege'; end if;
  if p_client_id is null then raise exception 'The page sent no id. Reload the page.'; end if;
  select id into v_id from lumber_rack where client_id = p_client_id;
  if v_id is not null then return jsonb_build_object('ok', true, 'already', true, 'id', v_id); end if;
  v_puller := lumber_puller((p ->> 'puller_id')::uuid);
  select * into it from inv_items where id = (p ->> 'item_id')::uuid and list_key = 'lumber';
  if it.id is null then raise exception 'Choose the wood.'; end if;
  v_len := round((p ->> 'len_in')::numeric * 2) / 2;
  if v_len is null or v_len <= 0 or v_len > 288 then raise exception 'Type the offcut''s length in inches.'; end if;
  perform 1 from inv_items where id = it.id for update;
  v_have := lumber_rack_width(it.id, v_len);
  if v_kind = 'added' then
    v_w := (p ->> 'width_in')::numeric;
    if v_w is null or v_w <= 0 or v_w > 5000 then raise exception 'Type the total width of the offcuts, in inches.'; end if;
  elsif v_kind in ('not_there', 'all_gone') then
    if v_have <= 0.01 then return jsonb_build_object('ok', true, 'nothing', true, 'width_in', 0); end if;
    v_w := -v_have;
  else raise exception 'A rack entry is added, not there, or that''s all there was.';
  end if;
  insert into lumber_rack (client_id, item_id, len_in, width_in, kind, note, by_id, by_name, puller_id, puller_name)
  values (p_client_id, it.id, v_len, v_w, v_kind, left(nullif(trim(coalesce(p ->> 'note', '')), ''), 300), auth.uid(), my_name(), v_puller.id, v_puller.name)
  returning id into v_id;
  return jsonb_build_object('ok', true, 'id', v_id, 'width_in', round(v_have + v_w, 2));
exception when unique_violation then
  select id into v_id from lumber_rack where client_id = p_client_id;
  return jsonb_build_object('ok', true, 'already', true, 'id', v_id);
end $$;

-- A lead releases held 13'+ for one cut list: a name and a reason, logged
create or replace function lumber_release_save(p_client_id uuid, p jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare it inv_items; v_id uuid;
begin
  if not lumber_ok() then raise exception 'The lumber page is for the Lumber login and the office.' using errcode = 'insufficient_privilege'; end if;
  select id into v_id from lumber_releases where client_id = p_client_id;
  if v_id is not null then return jsonb_build_object('ok', true, 'already', true, 'id', v_id); end if;
  select * into it from inv_items where id = (p ->> 'item_id')::uuid and list_key = 'lumber';
  if it.id is null then raise exception 'Choose the wood.'; end if;
  if length(trim(coalesce(p ->> 'lead_name', ''))) not between 1 and 40 then raise exception 'The lead who releases it types their name.'; end if;
  if length(trim(coalesce(p ->> 'reason', ''))) not between 1 and 300 then raise exception 'Say why 13''+ is being used.'; end if;
  insert into lumber_releases (client_id, item_id, lead_name, reason, sheets, by_id, by_name)
  values (p_client_id, it.id, trim(p ->> 'lead_name'), trim(p ->> 'reason'), coalesce(p -> 'sheets', '[]'), auth.uid(), my_name())
  returning id into v_id;
  return jsonb_build_object('ok', true, 'id', v_id);
end $$;

-- Inventory's Deliveries in (inventory switch): a lumber delivery and its bundle range in one step
create or replace function add_lumber_receipt(p_date date, p_supplier text, p_item uuid, p_board_feet numeric, p_range text,
                                              p_note text default null, p_client_id uuid default null) returns jsonb
language plpgsql security definer set search_path = public as $$
declare r jsonb;
begin
  if not office_ok() then raise exception 'Only a manager adds deliveries.' using errcode = 'insufficient_privilege'; end if;
  if not exists (select 1 from lumber_ranges where key = p_range) then raise exception 'Choose the bundle range on the slip (11/12'', 9/10'' …).'; end if;
  r := add_inventory_receipt('lumber', p_date, p_supplier, p_item, p_board_feet, null, p_note, p_client_id);
  if not coalesce((r ->> 'already')::boolean, false) then
    insert into lumber_receipt_ranges (receipt_id, range_key, set_by_name) values ((r ->> 'id')::uuid, p_range, my_name());
  end if;
  return r || jsonb_build_object('range_key', p_range);
end $$;

-- a range given (or changed) on a delivery already entered
create or replace function lumber_receipt_range_save(p_receipt uuid, p_range text) returns jsonb
language plpgsql security definer set search_path = public as $$
begin
  if not office_ok() then raise exception 'Only a manager changes a delivery.' using errcode = 'insufficient_privilege'; end if;
  if not exists (select 1 from inv_receipts where id = p_receipt and kind = 'lumber') then raise exception 'That isn''t a lumber delivery.'; end if;
  if not exists (select 1 from lumber_ranges where key = p_range) then raise exception 'Choose the bundle range on the slip.'; end if;
  insert into lumber_receipt_ranges (receipt_id, range_key, set_by_name) values (p_receipt, p_range, my_name());
  return jsonb_build_object('ok', true, 'range_key', p_range);
end $$;


-- ---------------------------------------------------------------------
-- 8b. Extra tops (build 3, 13 Dec)
-- ---------------------------------------------------------------------
-- A manager logs a top. p = {species, thickness_in, width_in, length_in, why, note, job_id, sheet_number (the sheet it came
-- from; both may be left out)}. It gets the next number, never reused; the page then says to write it on the underside.
-- A record only: remakes are made as before and no sheet's count changes (Luke, 13 Dec). Sent twice, it is kept once.
create or replace function lumber_extra_log(p_client_id uuid, p jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v lumber_extra_tops; v_species text; v_job jobs; v_sheet uuid; v_sn int; v_th numeric; v_w numeric; v_l numeric; v_why text; v_note text; v_n int;
begin
  if not is_manager() then raise exception 'Only a manager logs an extra top.' using errcode = 'insufficient_privilege'; end if;
  if p_client_id is null then raise exception 'The page sent no id for the entry. Reload the page.'; end if;
  select * into v from lumber_extra_tops where client_id = p_client_id;
  if v.id is not null then return jsonb_build_object('ok', true, 'already', true, 'id', v.id, 'number', v.number, 'label', lumber_extra_label(v.number)); end if;
  select i.species into v_species from inv_items i
   where i.list_key = 'lumber' and inv_norm(i.species) = inv_norm(p ->> 'species') order by i.retired, i.sort_order limit 1;
  if v_species is null then raise exception 'Pick the wood from the list.'; end if;
  v_w := nullif(p ->> 'width_in', '')::numeric; v_l := nullif(p ->> 'length_in', '')::numeric; v_th := nullif(p ->> 'thickness_in', '')::numeric;
  if v_w is null or v_w <= 0 or v_w > 120 then raise exception 'Type the usable width, in inches (up to 120).'; end if;
  if v_l is null or v_l <= 0 or v_l > 288 then raise exception 'Type the usable length, in inches (up to 288).'; end if;
  if v_th is null or v_th < 0.5 or v_th > 3 then raise exception 'Type the thickness it will clean up to, in inches (0.5 to 3).'; end if;
  v_why := p ->> 'why';
  if not exists (select 1 from lumber_extra_why() w where w.key = v_why) then raise exception 'Pick why it''s on the rack.'; end if;
  v_note := left(nullif(trim(coalesce(p ->> 'note', '')), ''), 300);
  if v_why = 'other' and v_note is null then raise exception 'Say in a few words why it''s on the rack.'; end if;
  if nullif(p ->> 'job_id', '') is not null then
    select * into v_job from jobs where id = (p ->> 'job_id')::uuid;
    if v_job.id is null then raise exception 'That job isn''t one the app knows.'; end if;
    v_sn := nullif(p ->> 'sheet_number', '')::int;
    select sh.id into v_sheet from work_orders w join sheets sh on sh.work_order_id = w.id
     where w.job_id = v_job.id and w.is_current and sh.sheet_number = v_sn;
    if v_sheet is null then raise exception '% has no sheet %.', coalesce(v_job.project_id, v_job.name), coalesce(v_sn::text, '(none)'); end if;
  end if;
  lock table lumber_extra_tops in share row exclusive mode;      -- one number at a time
  select coalesce(max(number), 0) + 1 into v_n from lumber_extra_tops;
  insert into lumber_extra_tops (client_id, number, species, thickness_in, width_in, length_in, why, note, from_job_id, from_sheet_number, from_sheet_id, by_id, by_name)
  values (p_client_id, v_n, v_species, round(v_th, 3), round(v_w, 3), round(v_l, 3), v_why, v_note, v_job.id, case when v_job.id is not null then v_sn end, v_sheet,
          auth.uid(), my_name())
  returning * into v;
  return jsonb_build_object('ok', true, 'id', v.id, 'number', v.number, 'label', lumber_extra_label(v.number));
exception when unique_violation then
  select * into v from lumber_extra_tops where client_id = p_client_id;
  if v.id is not null then return jsonb_build_object('ok', true, 'already', true, 'id', v.id, 'number', v.number, 'label', lumber_extra_label(v.number)); end if;
  raise;
end $$;

-- where an extra top stands (rack, used, tossed, not_there), or null for none / entered by mistake
create or replace function lumber_extra_status(p_top uuid) returns text
language sql stable security definer set search_path = public as $$ select status from v_lumber_extra_tops where id = p_top $$;

-- the sheet a page names, if it is a job in production this login can see
create or replace function lumber_extra_sheet(p_job uuid, p_sheet_number int) returns uuid
language plpgsql stable security definer set search_path = public as $$
declare v_job jobs; v_sheet uuid;
begin
  select * into v_job from jobs where id = p_job;
  if v_job.id is null or not v_job.is_active or not sees_lane(v_job.is_test) then raise exception 'That sheet isn''t on a job in production this login can see.'; end if;
  select sh.id into v_sheet from work_orders w join sheets sh on sh.work_order_id = w.id
   where w.job_id = v_job.id and w.is_current and sh.sheet_number = p_sheet_number;
  if v_sheet is null then raise exception '% has no sheet %.', coalesce(v_job.project_id, v_job.name), coalesce(p_sheet_number::text, '(none)'); end if;
  return v_sheet;
end $$;

-- Use it, on the lumber page: the extra top goes into a table instead of lumber. p = {puller_id, client_id, top_id, job_id,
--   sheet_number, width_in, length_in, thickness_in, round, n, allowance}: the size of the sheet's top it makes, and how many.
-- One pull line of its own (source extra): the sheet counts as started, nothing comes off on hand, the top leaves the rack.
-- The fit rule is checked here too (lumber_extra_fit()). Undo and Entered by mistake put the top back. Sent twice, kept once.
create or replace function lumber_extra_use(p_list_id uuid, p jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_puller lumber_pullers; x lumber_extra_tops; v_sheet uuid; v_sn int; v_tw numeric; v_tl numeric; v_th numeric; v_round boolean; v_n int;
  v_fit int; v_item uuid; v_bf numeric; v_id uuid; v_status text; v_top jsonb; v_lbl text;
begin
  if not lumber_ok() then raise exception 'The lumber page is for the Lumber login and the office.' using errcode = 'insufficient_privilege'; end if;
  if p_list_id is null then raise exception 'The page sent no id for the entry. Reload the page.'; end if;
  if exists (select 1 from lumber_pulls where list_id = p_list_id) then return jsonb_build_object('ok', true, 'already', true, 'list_id', p_list_id); end if;
  v_puller := lumber_puller((p ->> 'puller_id')::uuid);
  select * into x from lumber_extra_tops where id = (p ->> 'top_id')::uuid and voided_at is null for update;
  if x.id is null then raise exception 'That extra top isn''t on the record.'; end if;
  v_lbl := lumber_extra_label(x.number);
  v_status := lumber_extra_status(x.id);
  if v_status <> 'rack' then
    raise exception '% isn''t on the extra-tops rack any more: %.', v_lbl,
      case v_status when 'used' then 'it has been used' when 'tossed' then 'it was thrown out' else 'it wasn''t there when looked for' end;
  end if;
  v_sn := nullif(p ->> 'sheet_number', '')::int;
  v_sheet := lumber_extra_sheet(nullif(p ->> 'job_id', '')::uuid, v_sn);
  v_tw := nullif(p ->> 'width_in', '')::numeric; v_tl := nullif(p ->> 'length_in', '')::numeric; v_th := nullif(p ->> 'thickness_in', '')::numeric;
  v_round := coalesce((p ->> 'round')::boolean, false); v_n := nullif(p ->> 'n', '')::int;
  -- the sheet has a top of this wood and size (from the job zip, or the sheet's own sizes)
  select t into v_top from jsonb_array_elements(lumber_tops_for(v_sheet)) t
   where t ->> 'sp' = inv_norm(x.species) and not coalesce((t ->> 'leave_out')::boolean, false)
     and abs((t ->> 'width')::numeric - v_tw) <= 0.07 and abs((t ->> 'length')::numeric - v_tl) <= 0.07 and abs((t ->> 'thickness')::numeric - v_th) <= 0.01
   limit 1;
  if v_top is null then raise exception 'That sheet has no % top of that size for % to make.', x.species, v_lbl; end if;
  if x.thickness_in < v_th - 0.01 then raise exception '% is %" thick, thinner than that top.', v_lbl, x.thickness_in; end if;
  v_fit := lumber_extra_fit(x.width_in, x.length_in, v_tw, v_tl, v_round, lumber_rule('extra_trim'));
  if v_n is null or v_n < 1 or v_n > v_fit or v_n > coalesce((v_top ->> 'qty')::int, 0) then
    raise exception '% makes % of that top, and the sheet has %, so not %.', v_lbl, v_fit, coalesce(v_top ->> 'qty', '0'), coalesce(v_n::text, 'none');
  end if;
  -- the lumber it stands in for, for the export: the wood's stock for that thickness (5/4 before 6/4 for 1"; 7/4 before 8/4 for 1.5")
  select i.id into v_item from inv_items i
   where i.list_key = 'lumber' and inv_norm(i.species) = inv_norm(x.species)
   order by i.retired,
            case i.stock when (case when v_th <= 1 then '5/4' when v_th < 1.5 then '6/4' else '7/4' end) then 0
                         when (case when v_th <= 1 then '6/4' when v_th < 1.5 then '6/4' else '8/4' end) then 1 else 2 end,
            i.sort_order
   limit 1;
  if v_item is null then raise exception 'The wood % isn''t on the lumber list.', x.species; end if;
  v_bf := round(lumber_extra_lumber_in(v_th) * v_n * v_tw * v_tl / 144, 2);
  insert into lumber_pulls (client_id, list_id, line_no, kind, source, item_id, width_in, board_feet, cut, extra_top_id, reclaimed_bf, allowance,
                            by_id, by_name, puller_id, puller_name)
  values (coalesce(nullif(p ->> 'client_id', '')::uuid, gen_random_uuid()), p_list_id, 1, 'pull', 'extra', v_item, v_tw * v_n, 0,
          jsonb_build_array(jsonb_build_object('w', v_tw, 'l', v_tl, 'th', v_th, 'n', v_n, 'round', v_round)), x.id, v_bf,
          nullif(p ->> 'allowance', '')::numeric, auth.uid(), my_name(), v_puller.id, v_puller.name)
  returning id into v_id;
  insert into lumber_pull_sheets (pull_id, job_id, sheet_number, sheet_id) values (v_id, (p ->> 'job_id')::uuid, v_sn, v_sheet);
  return jsonb_build_object('ok', true, 'list_id', p_list_id, 'id', v_id, 'label', v_lbl, 'n', v_n, 'reclaimed_bf', v_bf);
exception when unique_violation then
  if exists (select 1 from lumber_pulls where list_id = p_list_id) then return jsonb_build_object('ok', true, 'already', true, 'list_id', p_list_id); end if;
  raise;
end $$;

-- Won't work (for one table) and Not there (off the rack): the lumber page, signed by who's pulling. Thrown out: a manager,
-- on the Extra tops tab. p = {puller_id, top_id, kind, job_id, sheet_number (won't work), note}. Sent twice, kept once.
create or replace function lumber_extra_mark(p_client_id uuid, p jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare x lumber_extra_tops; v_kind text := p ->> 'kind'; v_puller lumber_pullers; v_sheet uuid; v_sn int; v_id uuid; v_lbl text;
begin
  if not lumber_ok() then raise exception 'The lumber page is for the Lumber login and the office.' using errcode = 'insufficient_privilege'; end if;
  if v_kind is null or v_kind not in ('wont_work', 'not_there', 'tossed') then raise exception 'Say whether it won''t work, isn''t there, or was thrown out.'; end if;
  if v_kind = 'tossed' and not is_manager() then raise exception 'Only a manager clears a top from the extra-tops rack.' using errcode = 'insufficient_privilege'; end if;
  if p_client_id is null then raise exception 'The page sent no id for the entry. Reload the page.'; end if;
  if exists (select 1 from lumber_extra_events where client_id = p_client_id) then return jsonb_build_object('ok', true, 'already', true); end if;
  if v_kind <> 'tossed' or nullif(p ->> 'puller_id', '') is not null then v_puller := lumber_puller(nullif(p ->> 'puller_id', '')::uuid); end if;
  select * into x from lumber_extra_tops where id = nullif(p ->> 'top_id', '')::uuid and voided_at is null for update;
  if x.id is null then raise exception 'That extra top isn''t on the record.'; end if;
  v_lbl := lumber_extra_label(x.number);
  if v_kind in ('not_there', 'tossed') and lumber_extra_status(x.id) <> 'rack' then raise exception '% isn''t on the extra-tops rack.', v_lbl; end if;
  if v_kind = 'wont_work' then
    v_sn := nullif(p ->> 'sheet_number', '')::int;
    v_sheet := lumber_extra_sheet(nullif(p ->> 'job_id', '')::uuid, v_sn);
  end if;
  insert into lumber_extra_events (client_id, top_id, kind, job_id, sheet_number, sheet_id, note, by_id, by_name, puller_id, puller_name)
  values (p_client_id, x.id, v_kind, case when v_kind = 'wont_work' then (p ->> 'job_id')::uuid end, v_sn, v_sheet,
          left(nullif(trim(coalesce(p ->> 'note', '')), ''), 300), auth.uid(), my_name(), v_puller.id, v_puller.name)
  returning id into v_id;
  return jsonb_build_object('ok', true, 'id', v_id, 'label', v_lbl, 'kind', v_kind);
exception when unique_violation then
  if exists (select 1 from lumber_extra_events where client_id = p_client_id) then return jsonb_build_object('ok', true, 'already', true); end if;
  raise;
end $$;

-- Entered by mistake: an event (Won't work or Not there: the lumber page; Thrown out: a manager), or a top logged by mistake
-- (a manager; a top that was used has its use marked first, on the pull). Kept in the record, marked; a number is never reused.
create or replace function lumber_extra_mistake(p_what text, p_id uuid, p_reason text default null) returns jsonb
language plpgsql security definer set search_path = public as $$
declare e lumber_extra_events; x lumber_extra_tops; n int;
begin
  if not lumber_ok() then raise exception 'The lumber page is for the Lumber login and the office.' using errcode = 'insufficient_privilege'; end if;
  if p_what = 'event' then
    select * into e from lumber_extra_events where id = p_id;
    if e.id is null then raise exception 'That entry isn''t recorded.'; end if;
    if e.kind = 'tossed' and not is_manager() then raise exception 'Only a manager puts back a top that was thrown out.' using errcode = 'insufficient_privilege'; end if;
    update lumber_extra_events set voided_at = now(), voided_by_name = my_name(), void_kind = 'mistake', void_reason = left(nullif(trim(coalesce(p_reason, '')), ''), 300)
     where id = p_id and voided_at is null;
    get diagnostics n = row_count;
  elsif p_what = 'top' then
    if not is_manager() then raise exception 'Only a manager takes a top off the record.' using errcode = 'insufficient_privilege'; end if;
    select * into x from lumber_extra_tops where id = p_id;
    if x.id is null then raise exception 'That extra top isn''t on the record.'; end if;
    if exists (select 1 from lumber_pulls where extra_top_id = p_id and voided_at is null) then
      raise exception '% was used on a table. Mark that use Entered by mistake first.', lumber_extra_label(x.number);
    end if;
    update lumber_extra_tops set voided_at = now(), voided_by_name = my_name(), void_reason = left(nullif(trim(coalesce(p_reason, '')), ''), 300)
     where id = p_id and voided_at is null;
    get diagnostics n = row_count;
  else raise exception 'Say whether it''s an entry or a top.';
  end if;
  return jsonb_build_object('ok', true, 'entries', n);
end $$;

-- The managers' count for a year (this year, shop time, when none is given). Failed and extra tops are one count (Luke,
-- 12 Dec). reclaimed_pct leads: the board feet of the tables extra tops went into, over the board feet of every top logged
-- that year, both at lumber thickness. A top cut down to a smaller table reclaims only the smaller table; one still on the
-- rack isn't reclaimed yet. record: every top logged that year, newest first. Labour isn't counted.
create or replace function lumber_extra_tally(p_year int default null) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare y int := coalesce(p_year, extract(year from now() at time zone 'America/Indiana/Indianapolis')::int); r jsonb;
begin
  if not is_manager() then raise exception 'Only a manager reads the extra-tops count.' using errcode = 'insufficient_privilege'; end if;
  select jsonb_build_object(
    'year', y,
    'logged', count(*), 'logged_bf', coalesce(round(sum(board_feet), 2), 0),
    'reused', count(*) filter (where status = 'used'), 'reclaimed_bf', coalesce(round(sum(reclaimed_bf) filter (where status = 'used'), 2), 0),
    'lost', count(*) filter (where status in ('tossed', 'not_there')), 'lost_bf', coalesce(round(sum(board_feet) filter (where status in ('tossed', 'not_there')), 2), 0),
    'tossed', count(*) filter (where status = 'tossed'), 'not_there', count(*) filter (where status = 'not_there'),
    'rack', count(*) filter (where status = 'rack'), 'rack_bf', coalesce(round(sum(board_feet) filter (where status = 'rack'), 2), 0),
    'reclaimed_pct', case when coalesce(sum(board_feet), 0) > 0
                          then round(100 * coalesce(sum(reclaimed_bf) filter (where status = 'used'), 0) / sum(board_feet)) end,
    'record', coalesce(jsonb_agg(jsonb_build_object('id', id, 'label', label, 'number', number, 'species', species, 'thickness_in', thickness_in,
                'width_in', width_in, 'length_in', length_in, 'why_words', why_words, 'note', note, 'from_project', from_project,
                'from_item_code', from_item_code, 'logged_at', logged_at, 'by_name', by_name, 'board_feet', board_feet, 'status', status,
                'use_id', use_id, 'used_at', used_at, 'used_by', used_by, 'used_project', used_project, 'used_item_code', used_item_code,
                'used_cut', used_cut, 'reclaimed_bf', reclaimed_bf, 'gone_id', gone_id, 'gone_kind', gone_kind, 'gone_at', gone_at, 'gone_by', gone_by,
                'gone_note', gone_note) order by number desc), '[]'),
    'years', (select coalesce(jsonb_agg(yy order by yy desc), '[]') from (select distinct logged_year as yy from v_lumber_extra_tops) z))
    into r
    from v_lumber_extra_tops where logged_year = y;
  return r;
end $$;


-- ---------------------------------------------------------------------
-- 10. Month-end from the pulls (inventory switch)
-- ---------------------------------------------------------------------
-- As inventory.sql made it, plus: with the inventory switch on, a sheet uploaded after the switch went on
-- counts as started in the month of its first pull (or once Milling has counted any of it, which is then
-- flagged); with no pull it rolls over by itself. Sheets uploaded before keep the Not pulled tick.
-- rolled_by says which: 'pulls' or 'tick'. first_pull_at (part D, 13 Dec): when its lumber was first pulled,
-- for Inventory's month-end list.
create or replace view v_inv_pool with (security_invoker = true) as
with m as (
  select inv_current_month() as month_end,
         (select first_month_end from inv_settings where id = 1) as first_end,
         lumber_on_since('inventory') as pulls_since
), cur as (
  select j.id as job_id, j.project_id, j.name as job_name, j.is_active,
         s.id as sheet_id, s.sheet_number, s.item_code, s.species, s.shape, s.width, s.length, s.thickness, s.qty,
         (select min(w2.created_at) from work_orders w2 join sheets s2 on s2.work_order_id = w2.id
           where w2.job_id = j.id and s2.sheet_number = s.sheet_number) as first_at,
         sp.qty_done as mill_done, sp.qty_required as mill_required, sp.started_at as mill_started
    from jobs j
    join work_orders w     on w.job_id = j.id and w.is_current
    join sheets s          on s.work_order_id = w.id
    join sheet_progress sp on sp.sheet_id = s.id and sp.department = 'milling'
   where not j.is_test
), ruled as (
  select c.*, (m.pulls_since is not null and c.first_at >= m.pulls_since) as by_pulls,
         exists (select 1 from lumber_pull_sheets ps join lumber_pulls p on p.id = ps.pull_id
                  where ps.job_id = c.job_id and ps.sheet_number = c.sheet_number and p.kind = 'pull' and p.voided_at is null
                    and p.pulled_at < lumber_day_end(m.month_end)) as pulled,
         (select min(p.pulled_at) from lumber_pull_sheets ps join lumber_pulls p on p.id = ps.pull_id
           where ps.job_id = c.job_id and ps.sheet_number = c.sheet_number and p.kind = 'pull' and p.voided_at is null) as first_pull_at
    from cur c cross join m
)
select m.month_end, c.job_id, c.project_id, c.job_name, c.is_active, c.sheet_id, c.sheet_number, c.item_code,
       c.species, c.shape, c.width, c.length, c.thickness, c.qty,
       c.mill_done, c.mill_required, (c.mill_done >= c.mill_required) as mill_finished,
       inv_month_end(c.first_at) as upload_month,
       (inv_month_end(c.first_at) < m.month_end) as carried_over,
       case when c.by_pulls then not (c.pulled or c.mill_done > 0) else coalesce(r.rolled, false) end as rolled,
       t.width_in, t.length_in, t.thickness_in, t.stock, t.inventory_species, t.leave_out, t.board_feet, t.problem,
       case when t.inventory_species is not null and t.stock is not null then t.inventory_species || ' ' || t.stock end as lumber_name,
       case when c.by_pulls then 'pulls' else 'tick' end as rolled_by,
       c.first_pull_at
  from ruled c
  cross join m
  left join inv_rollovers r on r.month_end = m.month_end and r.job_id = c.job_id and r.sheet_number = c.sheet_number
  cross join lateral inv_top(c.species, c.width, c.length, c.thickness, c.qty) t
 where office_ok()
   and not exists (select 1 from inv_close_sheets x where x.job_id = c.job_id and x.sheet_number = c.sheet_number)
   and inv_month_end(c.first_at) <= m.month_end
   and (inv_month_end(c.first_at) >= m.first_end
        or c.mill_started is null
        or c.mill_started >= (m.first_end - extract(day from m.first_end)::int + 1)::timestamp at time zone 'America/Indiana/Indianapolis');

revoke all on v_inv_pool from anon;
grant select on v_inv_pool to authenticated;

-- As inventory.sql made it, plus: with the inventory switch on, Full Custom's pulls come out of the lumber
-- used, so Milling's scrap rate is Milling's alone. full_custom_bf says how much.
create or replace view v_inv_scrap with (security_invoker = true) as
with months as (
  select month_end, kind, status from inv_months
  union select inv_current_month(), 'count', 'open' where not exists (select 1 from inv_months where month_end = inv_current_month())
), closing as (
  select month_end, inv_norm(species) as sp, stock, max(species) as species, sum(board_feet) as bf from v_inv_lumber_close group by 1, 2, 3
), rec as (
  select r.month_end, inv_norm(i.species) as sp, i.stock, max(i.species) as species, sum(r.board_feet) as bf
    from inv_receipts r join inv_items i on i.id = r.item_id
   where r.kind = 'lumber' and r.mistake_at is null group by 1, 2, 3
), tops as (
  select month_end, inv_norm(inventory_species) as sp, stock, max(inventory_species) as species, sum(board_feet) as bf, count(*) as sheets
    from inv_close_sheets where board_feet is not null group by 1, 2, 3
  union all
  select month_end, inv_norm(inventory_species), stock, max(inventory_species), sum(board_feet), count(*)
    from v_inv_pool where not rolled and problem is null and board_feet is not null
     and not exists (select 1 from inv_months x where x.month_end = v_inv_pool.month_end and x.status = 'closed')
   group by 1, 2, 3
), fc as (
  select inv_month_end(p.pulled_at) as month_end, inv_norm(i.species) as sp, i.stock, max(i.species) as species, sum(p.board_feet) as bf
    from lumber_pulls p join inv_items i on i.id = p.item_id
   where p.kind = 'full_custom' and p.voided_at is null and lumber_on('inventory')
   group by 1, 2, 3
), keys as (
  select month_end, sp, stock, species from closing
  union select month_end, sp, stock, species from rec
  union select month_end, sp, stock, species from tops
  union select month_end, sp, stock, species from fc
  union select inv_month_end_d(month_end + 1), sp, stock, species from closing     -- last month's count is this month's opening
), sums as (
  select k.month_end, mo.status as month_status, max(k.species) as species, k.stock,
         o.bf as o_bf, coalesce(rc.bf, 0) as rc_bf, coalesce(c.bf, 0) as c_bf, coalesce(t.bf, 0) as t_bf, coalesce(t.sheets, 0) as t_sheets,
         coalesce(f.bf, 0) as f_bf
    from (select distinct month_end, sp, stock, species from keys) k
    join months mo on mo.month_end = k.month_end and mo.kind = 'count'
    left join closing c  on c.month_end = k.month_end and c.sp = k.sp and c.stock = k.stock
    left join closing o  on o.month_end = (date_trunc('month', k.month_end::timestamp) - interval '1 day')::date and o.sp = k.sp and o.stock = k.stock
                        and exists (select 1 from inv_months pm where pm.month_end = o.month_end and pm.status = 'closed')
    left join rec rc     on rc.month_end = k.month_end and rc.sp = k.sp and rc.stock = k.stock
    left join tops t     on t.month_end = k.month_end and t.sp = k.sp and t.stock = k.stock
    left join fc f       on f.month_end = k.month_end and f.sp = k.sp and f.stock = k.stock
   where office_ok()
   group by k.month_end, mo.status, k.sp, k.stock, o.bf, rc.bf, c.bf, t.bf, t.sheets, f.bf
)
select s.month_end, s.month_status, s.species, s.stock, s.species || ' ' || s.stock as name,
       s.o_bf as opening_bf, s.rc_bf as received_bf, s.c_bf as closing_bf,
       case when s.o_bf is null then null else s.o_bf + s.rc_bf - s.c_bf - s.f_bf end as used_bf,
       s.t_bf as zero_bf, s.t_sheets as tops_sheets,
       case when s.o_bf is null then null else s.o_bf + s.rc_bf - s.c_bf - s.f_bf - s.t_bf end as scrap_bf,
       case when s.o_bf is null or s.t_bf = 0 or s.o_bf + s.rc_bf - s.c_bf - s.f_bf <= 0 then null
            else round((s.o_bf + s.rc_bf - s.c_bf - s.f_bf - s.t_bf) / (s.o_bf + s.rc_bf - s.c_bf - s.f_bf), 4) end as scrap_rate,
       case when s.o_bf is null then 'starting count'
            when s.t_bf > s.o_bf + s.rc_bf - s.c_bf - s.f_bf + 0.5 then 'check'
            when s.t_bf = 0 then 'no tops'
            else 'rate' end as verdict,
       s.f_bf as full_custom_bf
  from sums s;
revoke all on v_inv_scrap from anon;
grant select on v_inv_scrap to authenticated;

-- As inventory.sql made it, except: with the inventory switch on, the roll-over review is asked for only
-- while a sheet on the month's list still goes by the Not pulled tick.
create or replace function inv_close_month_now(p_skip_date boolean) returns jsonb
language plpgsql security definer set search_path = public as $$
declare v_month inv_months; missing text; n_prob int; n_sheets int; v_next date;
begin
  perform inv_office_only('close the month');
  v_month := inv_open_month_row();
  if not p_skip_date and local_today() < v_month.month_end then
    raise exception '% can''t close before its last day (%).', to_char(v_month.month_end, 'FMMonth'), to_char(v_month.month_end, 'FMMonth FMDD');
  end if;
  select string_agg(name, ', ' order by sort_order) into missing from inv_lists l
   where inv_list_due(l.key, v_month.month_end)
     and case when l.key = 'lumber' then v_month.lumber_done_at is null else (inv_sent(l.key, v_month.month_end)).id is null end;
  if missing is not null then raise exception 'Still to come: %. Every count due this month has to be in first.', missing; end if;
  if v_month.rollover_done_at is null and (not lumber_on('inventory') or exists (select 1 from v_inv_pool where rolled_by = 'tick')) then
    raise exception 'Review the month-end roll-over first.';
  end if;
  select count(*) into n_prob from v_inv_pool where problem is not null and not rolled;
  if n_prob > 0 then raise exception '% sheet% still need% a stock size or species match (Setup).', n_prob,
    case when n_prob = 1 then '' else 's' end, case when n_prob = 1 then 's' else '' end; end if;

  insert into inv_close_sheets (month_end, job_id, sheet_number, sheet_id, project_id, item_code, species, inventory_species, stock,
                                width_in, length_in, thickness_in, qty, board_feet)
  select v_month.month_end, job_id, sheet_number, sheet_id, project_id, item_code, species, inventory_species, stock,
         width_in, length_in, thickness_in, qty, board_feet
    from v_inv_pool where not rolled;
  get diagnostics n_sheets = row_count;

  insert into inv_close_values (month_end, item_id, qty, price)
  select v_month.month_end, item_id, qty, price from v_inv_values where month_end = v_month.month_end
  on conflict (month_end, item_id) do nothing;

  update inv_months set status = 'closed', closed_at = now(), closed_by = auth.uid(), closed_by_name = my_name()
   where month_end = v_month.month_end;
  v_next := inv_month_end_d(v_month.month_end + 1);
  insert into inv_months (month_end) values (v_next) on conflict (month_end) do nothing;
  return jsonb_build_object('ok', true, 'summary', format('%s is closed: %s sheets counted, numbers and prices saved. %s''s list starts with the rolled-over sheets.',
                                                          to_char(v_month.month_end, 'FMMonth YYYY'), n_sheets, to_char(v_next, 'FMMonth')));
end $$;
revoke all on function inv_close_month_now(boolean) from public, anon, authenticated;

-- As checks_clean.sql made it, with one line added: the inventory switch is off inside its undo,
-- so it keeps trying the Not pulled ticks on a database where month-end comes from the pulls.
create or replace function check_inventory()
returns table (step int, check_name text, result text, if_it_failed text)
language plpgsql set search_path = public as $$   -- not security definer: it switches role to test as each login
declare
  res jsonb := '[]';
  metal_sup uuid; other_sup uuid; tst uuid; mgr uuid;
  v_month date; v_first date; v_job uuid; v_pre uuid; v_wo uuid; v_pwo uuid; v_test uuid;
  s_rnd uuid; s_rect uuid; s_odd uuid; s_new uuid; s_start uuid; s_pre_started uuid; s_pre_new uuid;
  it_maple uuid; it_steel uuid; it_ply uuid; v_rec uuid;
  it_chk uuid; v_prev date;
  a numeric; b numeric; c numeric; d numeric;
  n int; m int; ok boolean; msg text; v jsonb; t text; r record;
begin
  select p.id into metal_sup from profiles p where p.role = 'supervisor' and p.active and not p.is_test and 'metal' = any(p.departments) limit 1;
  select p.id into other_sup from profiles p where p.role = 'supervisor' and p.active and not p.is_test
     and not ('full_custom' = any(p.departments)) and not ('metal' = any(p.departments)) and cardinality(p.departments) > 0 limit 1;
  select id into tst from profiles where is_test and role = 'supervisor' and active limit 1;
  select id into mgr from profiles where role in ('manager', 'admin') and active limit 1;
  select first_month_end into v_first from inv_settings where id = 1;

  -- ---- 1: lists and the starting count ---------------------------------------
  select count(*) into n from inv_lists;
  select count(*) into m from inv_items where list_key = 'lumber';
  select coalesce(sum(board_feet), 0) into a from v_inv_lumber_close where month_end = '2026-08-31';
  select coalesce(sum(c.qty), 0) into b from inv_counts c join inv_items i on i.id = c.item_id where c.month_end = '2026-08-31' and i.list_key = 'plywood';
  ok := n = 5 and m >= 20 and abs(a - 36440.2) < 1 and b = 207;
  res := res || check_row(1, 'Five count lists, and the 31 Aug count is loaded (36,440 bd ft of lumber, 207 sheets of plywood)', ok,
    format('Found %s lists, %s lumber items, %s bd ft and %s plywood sheets at 31 Aug. Bring this line to Claude in a chat.', n, m, round(a), b));

  -- ---- 2: sizes are read the way work orders write them -------------------------
  ok := inv_inches('36"') = 36 and inv_inches('30 1/2"') = 30.5 and inv_inches('30-1/2"') = 30.5 and inv_inches('1.25"') = 1.25
        and inv_inches('1 1/4') = 1.25 and inv_inches('3/4"') = 0.75 and inv_inches('36 in') = 36 and inv_inches('about 3 ft') is null;
  res := res || check_row(2, 'Sizes are read from the work order: 36"  30 1/2"  30-1/2"  1.25"  1 1/4  3/4"', ok,
    'One of the sizes was read wrongly.');

  if metal_sup is null or mgr is null or other_sup is null then
    res := res || check_row(3, 'A Metal supervisor, another supervisor and a manager have logins', false,
      concat_ws(' ', case when metal_sup is null then 'No real Metal supervisor.' end, case when other_sup is null then 'No other supervisor.' end,
                case when mgr is null then 'No manager.' end));
    return query select (x->>'step')::int, x->>'name', x->>'result', x->>'msg' from jsonb_array_elements(res) x;
    return;
  end if;

  begin    -- everything below is undone at the end, whatever happens
    -- lumber.sql (12 Dec): this check tries the Not pulled ticks, so the inventory switch is off for it (check_lumber() tries the pulls)
    update lumber_switches set is_on = false where key = 'inventory';
    v_month := inv_current_month();
    insert into inv_months (month_end) values (v_month) on conflict do nothing;
    select id into it_maple from inv_items where list_key = 'lumber' and species = 'Maple' and stock = '6/4';
    select id into it_steel from inv_items where list_key = 'metal' and std_length_ft = 24 and not retired order by sort_order limit 1;

    -- a job uploaded this month: a round, a rectangle, an odd thickness, one not started, one started
    insert into jobs (monday_item_id, project_id, name, is_active, phase, delivery_date)
      values (-999975, 'INVCHECK', 'Inventory check - undone automatically', true, 'In Production', v_month + 40) returning id into v_job;
    insert into work_orders (job_id, created_at) values (v_job, (v_month - 20)::timestamp at time zone 'America/Indiana/Indianapolis') returning id into v_wo;
    insert into sheets (work_order_id, sheet_number, qty, item_code, species, shape, width, length, thickness)
      values (v_wo, 1, 2, 'IC-1', 'Checkwood Maple', 'Round', '36"', null, '1.25"') returning id into s_rnd;
    insert into sheets (work_order_id, sheet_number, qty, item_code, species, shape, width, length, thickness)
      values (v_wo, 2, 3, 'IC-2', 'Checkwood Maple', 'Rectangle', '30"', '60"', '1.5"') returning id into s_rect;
    insert into sheets (work_order_id, sheet_number, qty, item_code, species, shape, width, length, thickness)
      values (v_wo, 3, 1, 'IC-3', 'Checkwood Maple', 'Rectangle', '30"', '48"', '1.9"') returning id into s_odd;
    insert into sheets (work_order_id, sheet_number, qty, item_code, species, shape, width, length, thickness)
      values (v_wo, 4, 4, 'IC-4', 'Checkwood Maple', 'Rectangle', '24"', '48"', '1.25"') returning id into s_new;
    insert into sheets (work_order_id, sheet_number, qty, item_code, species, shape, width, length, thickness)
      values (v_wo, 5, 2, 'IC-5', 'Checkwood Maple', 'Rectangle', '24"', '24"', '1.25"') returning id into s_start;
    insert into sheet_progress (sheet_id, department, qty_required, qty_done) values
      (s_rnd, 'milling', 2, 2), (s_rect, 'milling', 3, 3), (s_odd, 'milling', 1, 1), (s_new, 'milling', 4, 0), (s_start, 'milling', 2, 1);
    -- a job uploaded before the first month: one sheet Milling started back then, one it hadn't
    insert into jobs (monday_item_id, project_id, name, is_active, phase, delivery_date)
      values (-999974, 'INVCHECK-PRE', 'Inventory check', true, 'In Production', v_month + 40) returning id into v_pre;
    insert into work_orders (job_id, created_at) values (v_pre, (v_first - 70)::timestamp at time zone 'America/Indiana/Indianapolis') returning id into v_pwo;
    insert into sheets (work_order_id, sheet_number, qty, item_code, species, shape, width, length, thickness)
      values (v_pwo, 1, 1, 'IP-1', 'Checkwood Maple', 'Rectangle', '30"', '30"', '1.25"') returning id into s_pre_started;
    insert into sheets (work_order_id, sheet_number, qty, item_code, species, shape, width, length, thickness)
      values (v_pwo, 2, 1, 'IP-2', 'Checkwood Maple', 'Rectangle', '30"', '30"', '1.25"') returning id into s_pre_new;
    insert into sheet_progress (sheet_id, department, qty_required, qty_done) values (s_pre_started, 'milling', 1, 1), (s_pre_new, 'milling', 1, 0);
    update sheet_progress set started_at = (v_first - 60)::timestamp at time zone 'America/Indiana/Indianapolis' where sheet_id = s_pre_started;

    -- ---- 3: 0-scrap at full rectangle x stock thickness ---------------------------
    perform set_config('request.jwt.claims', json_build_object('sub', mgr, 'role', 'authenticated')::text, true);
    begin
      execute 'set local role authenticated';
      select count(*) filter (where problem like '%isn''t matched%') into n from v_inv_pool where job_id = v_job;
      v := set_species_match('Checkwood Maple', 'Maple', false);
      select board_feet, stock into a, t from v_inv_pool where sheet_id = s_rnd;
      select board_feet into b from v_inv_pool where sheet_id = s_rect;
      execute 'reset role';
      ok := n = 4 and a = 27 and t = '6/4' and b = 75;
      msg := format('A 36" round at 1.25" (2 tops) should be 36×36×1.5 = 27 bd ft of 6/4, and 30×60 at 1.5" (3 tops) 75 bd ft of 8/4; got %s (%s) and %s. Unmatched before the match: %s of 4.', a, t, b, n);
    exception when others then execute 'reset role'; ok := false; msg := 'Error: ' || sqlerrm;
    end;
    res := res || check_row(3, 'A top''s 0-scrap is its full rectangle × stock thickness (a round is diameter × diameter); unknown species wait for a match', coalesce(ok, false), msg);

    -- ---- 4: a thickness with no rule waits; a rule fixes it; overlaps are refused ----
    begin
      execute 'set local role authenticated';
      select problem into t from v_inv_pool where sheet_id = s_odd;
      v := add_thickness_rule(1.9, 1.9, '8/4');
      select board_feet into a from v_inv_pool where sheet_id = s_odd;
      begin v := add_thickness_rule(1.2, 1.3, '6/4'); n := 0; exception when others then n := 1; end;
      execute 'reset role';
      ok := t like 'No stock size%' and a = 20 and n = 1;
      msg := format('1.9" should first say "No stock size", then count 30×48×2 = 20 bd ft after the rule, and an overlapping rule should be refused. Got "%s", %s, refused %s.', t, a, n);
    exception when others then execute 'reset role'; ok := false; msg := 'Error: ' || sqlerrm;
    end;
    res := res || check_row(4, 'A thickness with no rule is flagged, not guessed; adding a rule counts it; overlapping rules are refused', coalesce(ok, false), msg);

    -- ---- 5: which sheets are on the month's list ----------------------------------
    begin
      execute 'set local role authenticated';
      v := make_test_job('INVCHECK');
      select id into v_test from jobs where project_id = v->>'project_id';
      select count(*) filter (where job_id = v_job), count(*) filter (where sheet_id = s_pre_started), count(*) filter (where sheet_id = s_pre_new),
             count(*) filter (where job_id = v_test)
        into n, m, a, b from v_inv_pool;
      execute 'reset role';
      ok := n = 5 and m = 0 and a = 1 and b = 0;
      msg := format('Expected the 5 sheets uploaded this month, the older sheet Milling hadn''t started, and not the older started one or the test copy; got %s, %s, %s, %s.', n, a, m, b);
    exception when others then execute 'reset role'; ok := false; msg := 'Error: ' || sqlerrm;
    end;
    res := res || check_row(5, 'The month''s list: this month''s uploads and rolled-over sheets; not test jobs, not sheets started before the first month', coalesce(ok, false), msg);

    -- ---- 6: roll-over ----------------------------------------------------------------
    begin
      execute 'set local role authenticated';
      select zero_bf into a from v_inv_scrap where month_end = v_month and species = 'Maple' and stock = '6/4';
      v := set_rollover(v_job, 4, true);
      select zero_bf into b from v_inv_scrap where month_end = v_month and species = 'Maple' and stock = '6/4';
      begin v := set_rollover(v_job, 5, true); n := 0; exception when others then n := 1; end;
      execute 'reset role';
      ok := a - b = 48 and n = 1;
      msg := format('Rolling over the unstarted 24×48 sheet (4 tops, 48 bd ft) should take 48 off 0-scrap (took %s), and a sheet with pieces counted can''t roll (refused: %s).', a - b, n);
    exception when others then execute 'reset role'; ok := false; msg := 'Error: ' || sqlerrm;
    end;
    res := res || check_row(6, 'A rolled-over sheet leaves this month''s 0-scrap; a sheet Milling has counted can''t roll over', coalesce(ok, false), msg);

    -- ---- 7: the arithmetic, on the check's own lumber with its own opening count (never a live item) ----
    begin
      v_prev := (date_trunc('month', v_month::timestamp) - interval '1 day')::date;
      insert into inv_items (list_key, name, species, stock, sort_order) values ('lumber', 'Zz Checkwood 6/4 (check)', 'Zz Checkwood', '6/4', 99999) returning id into it_chk;
      insert into inv_months (month_end, status) values (v_prev, 'closed') on conflict (month_end) do update set status = 'closed';
      insert into inv_lumber_lines (month_end, item_id, length_in, width_in, bundles) values (v_prev, it_chk, 120, 42, array[20]);   -- 20 rows × 120 × 42 × 1.5 / 144 = 1,050 bd ft to open with
      execute 'set local role authenticated';
      v := set_species_match('Checkwood Maple', 'Zz Checkwood', false);     -- the check's own tops now count against its own lumber
      v := add_inventory_receipt('lumber', least(local_today(), v_month), 'Check supplier', it_chk, 100, null, null, null);
      v_rec := (v->>'id')::uuid;
      v := set_lumber_line(it_chk, 479, array[1, 2.25], 42);             -- 3.25 rows × 479 × 42 × 1.5 / 144 = 681.1 bd ft
      select r2.* into r from v_inv_scrap r2 where r2.month_end = v_month and r2.species = 'Zz Checkwood' and r2.stock = '6/4';
      execute 'reset role';
      ok := r.opening_bf = 1050 and r.received_bf = 100 and abs(r.closing_bf - 681.078) < 0.01 and abs(r.used_bf - 468.922) < 0.01
            and r.used_bf = r.opening_bf + r.received_bf - r.closing_bf and r.zero_bf > 0 and r.scrap_bf = r.used_bf - r.zero_bf
            and r.scrap_rate is not null and abs(r.scrap_rate - r.scrap_bf / r.used_bf) < 0.0001;
      msg := format('The check''s own lumber: opening %s (1,050 expected) + received %s (100) − closing %s (681.08) should be used %s (468.92); 0-scrap %s; scrap %s; rate %s.', r.opening_bf, r.received_bf, r.closing_bf, r.used_bf, r.zero_bf, r.scrap_bf, r.scrap_rate);
    exception when others then execute 'reset role'; ok := false; msg := 'Error: ' || sqlerrm;
    end;
    res := res || check_row(7, 'Used = last count + received − this count; scrap = used − 0-scrap; rate = scrap ÷ used', coalesce(ok, false), msg);

    -- ---- 8: a slip entered by mistake stops counting and stays on record --------------
    begin
      execute 'set local role authenticated';
      select received_bf into a from v_inv_scrap where month_end = v_month and species = 'Zz Checkwood' and stock = '6/4';
      v := mark_receipt_mistake(v_rec);
      select received_bf into b from v_inv_scrap where month_end = v_month and species = 'Zz Checkwood' and stock = '6/4';
      execute 'reset role';
      ok := a - b = 100 and exists (select 1 from inv_receipts where id = v_rec and mistake_at is not null);
      msg := format('Received went %s → %s; it should drop by 100 and the slip should still be there.', a, b);
    exception when others then execute 'reset role'; ok := false; msg := 'Error: ' || sqlerrm;
    end;
    res := res || check_row(8, 'A delivery slip marked "Entered by mistake" stops counting but stays on record', coalesce(ok, false), msg);

    -- ---- 9–11: the Metal tablet (on a pretend count day, undone straight after) --------
    begin
      insert into inv_months (month_end) values ('2000-01-31');              -- the earliest open month: its count day has passed
      perform set_config('request.jwt.claims', json_build_object('sub', metal_sup, 'role', 'authenticated')::text, true);
      begin
        execute 'set local role authenticated';
        select count(*) into n from v_inv_tablet_lists where list_key = 'metal' and open_now;
        v := send_inventory_count('metal', jsonb_build_array(jsonb_build_object('item_id', it_steel, 'sticks', 5, 'loose_ft', 7)), gen_random_uuid());
        select qty into a from v_inv_tablet_items where item_id = it_steel;
        select count(*) filter (where qty = 0), count(*) into m, c from v_inv_tablet_items where list_key = 'metal';
        begin v := send_inventory_count('metal', '[]', gen_random_uuid()); b := 0; exception when others then b := 1; end;
        v := reopen_inventory_count('metal');
        v := send_inventory_count('metal', jsonb_build_array(jsonb_build_object('item_id', it_steel, 'sticks', 1, 'loose_ft', 0)), gen_random_uuid());
        select qty into d from v_inv_tablet_items where item_id = it_steel;
        execute 'reset role';
        ok := n = 1 and a = 5 * 24 + 7 and m = c - 1 and b = 1 and d = 24;
        msg := format('Metal''s list open: %s. 5 sticks + 7 ft of a 24'' item should be 127 ft (got %s); the other %s items 0 (got %s); a second send refused (%s); after "Change the count", 1 stick = 24 (got %s).', n, a, c - 1, m, b, d);
      exception when others then execute 'reset role'; ok := false; msg := 'Error: ' || sqlerrm;
      end;
      res := res || check_row(9, 'Metal sends its count: sticks become feet, blanks count as 0, one send until "Change the count"', coalesce(ok, false), msg);

      -- 10: another department, prices, direct writes, office functions
      n := 0; msg := null;
      begin
        execute 'set local role authenticated';
        begin v := send_inventory_count('plywood', '[]', null); msg := concat_ws(', ', msg, 'sent Full Custom''s plywood count'); exception when insufficient_privilege then n := n + 1; end;
        select count(*) into m from inv_prices;  if m = 0 then n := n + 1; else msg := concat_ws(', ', msg, format('read %s prices', m)); end if;
        select count(*) into m from v_inv_values; if m = 0 then n := n + 1; else msg := concat_ws(', ', msg, 'read values'); end if;
        begin insert into inv_counts (month_end, item_id, qty, counted_by_name) values ('2000-01-31', it_steel, 1, 'x'); msg := concat_ws(', ', msg, 'wrote a count directly');
        exception when insufficient_privilege then n := n + 1; end;
        begin v := set_lumber_line(it_maple, 100, array[1], 42); msg := concat_ws(', ', msg, 'entered lumber'); exception when insufficient_privilege then n := n + 1; end;
        begin v := add_inventory_receipt('plywood', local_today(), null, null, null, 5, null, null); msg := concat_ws(', ', msg, 'added a delivery'); exception when insufficient_privilege then n := n + 1; end;
        begin v := close_inventory_month(); msg := concat_ws(', ', msg, 'closed the month'); exception when insufficient_privilege then n := n + 1; end;
        begin v := set_inventory_price(it_steel, 1); msg := concat_ws(', ', msg, 'changed a price'); exception when insufficient_privilege then n := n + 1; end;
        execute 'reset role';
      exception when others then execute 'reset role'; msg := concat_ws(', ', msg, 'Error: ' || sqlerrm);
      end;
      res := res || check_row(10, 'A supervisor can''t send another department''s list, see prices, write directly, or use the office''s functions', n = 8,
        format('%s of 8 refused. The Metal supervisor %s.', n, coalesce(msg, '—')));

      -- 11: test logins
      if tst is null then
        res := res || check_row(11, 'A test login sees no inventory list and can''t send a count', false, 'No Test Supervisor login to test with.');
      else
        perform set_config('request.jwt.claims', json_build_object('sub', tst, 'role', 'authenticated')::text, true);
        begin
          execute 'set local role authenticated';
          select count(*) into n from v_inv_tablet_lists;
          begin v := send_inventory_count('metal', '[]', null); m := 0; exception when insufficient_privilege then m := 1; end;
          execute 'reset role';
          ok := n = 0 and m = 1;
          msg := format('The Test Supervisor saw %s lists (0 expected); sending refused: %s.', n, m);
        exception when others then execute 'reset role'; ok := false; msg := 'Error: ' || sqlerrm;
        end;
        res := res || check_row(11, 'A test login sees no inventory list and can''t send a count', coalesce(ok, false), msg);
      end if;
      raise exception using errcode = 'P0001', message = '__inv_pretend_day__';
    exception when others then
      if sqlerrm <> '__inv_pretend_day__' then
        res := res || check_row(9, 'The Metal tablet steps ran', false, 'They stopped early: ' || sqlerrm);
      end if;
    end;

    -- ---- 12: another supervisor sees no inventory at all --------------------------------
    perform set_config('request.jwt.claims', json_build_object('sub', other_sup, 'role', 'authenticated')::text, true);
    begin
      execute 'set local role authenticated';
      select count(*) into n from v_inv_tablet_items where list_key in ('metal', 'plywood');
      select count(*) into m from v_inv_pool;
      execute 'reset role';
      ok := n = 0 and m = 0 and not exists (select 1 from information_schema.columns where table_name = 'v_inv_tablet_items' and column_name ilike '%price%');
      msg := format('Saw %s Metal/Plywood items and %s sheets of the month''s list; the tablet view must have no price column.', n, m);
    exception when others then execute 'reset role'; ok := false; msg := 'Error: ' || sqlerrm;
    end;
    res := res || check_row(12, 'Each tablet sees only its own list, never prices, and not the office''s sheet list', coalesce(ok, false), msg);

    -- ---- 13–15: closing the month ---------------------------------------------------------
    perform set_config('request.jwt.claims', json_build_object('sub', mgr, 'role', 'authenticated')::text, true);
    begin
      v := inv_close_month_now(true);                 -- as the manager (not granted to logins; close_inventory_month() calls it)
      ok := false; msg := 'The month closed with counts still missing.';
    exception when others then execute 'reset role'; ok := sqlerrm like 'Still to come%'; msg := 'Refused, but with: ' || sqlerrm;
    end;
    res := res || check_row(13, 'A month won''t close until every count due is in', ok, msg);

    begin
      -- real sheets still needing Setup are left out here (inside the undo), so the close can run
      insert into inv_species_matches (wo_norm, wo_species, inventory_species, leave_out, set_by_name)
      select distinct inv_norm(coalesce(species, '(none)')), coalesce(species, '(none)'), null, true, 'check'
        from v_inv_pool where problem is not null and job_id not in (v_job, v_pre);
      execute 'set local role authenticated';
      v := set_lumber_done(true);
      for t in select key from inv_lists where department is not null and inv_list_due(key, v_month) loop
        if (inv_sent(t, v_month)).id is null then
          v := send_inventory_count(t, case when t = 'metal' then jsonb_build_array(jsonb_build_object('item_id', it_steel, 'sticks', 2, 'loose_ft', 0)) else '[]' end, null);
        end if;
      end loop;
      v := set_rollover_done(true);
      select coalesce(sum(value), 0) into a from v_inv_values where month_end = v_month;
      execute 'reset role';
      v := inv_close_month_now(true);
      select count(*) filter (where job_id = v_job), count(*) filter (where job_id = v_job and sheet_number = 4) into n, m from inv_close_sheets where month_end = v_month;
      ok := n = 4 and m = 0 and (select status from inv_months where month_end = v_month) = 'closed'
            and inv_current_month() = inv_month_end_d(v_month + 1)
            and exists (select 1 from v_inv_pool where job_id = v_job and sheet_number = 4);
      msg := format('Expected 4 of the check''s sheets saved with the month and the rolled-over one on next month''s list; got %s saved (rolled one saved: %s). %s', n, m, v->>'summary');
    exception when others then execute 'reset role'; ok := false; msg := 'Error: ' || sqlerrm;
    end;
    res := res || check_row(14, 'Closing saves the month''s sheets; a rolled-over sheet moves to next month''s list', coalesce(ok, false), msg);

    begin
      execute 'set local role authenticated';
      select item_id into it_ply from inv_close_values where month_end = v_month and qty > 0 order by qty desc limit 1;
      v := set_inventory_price(it_ply, 99999);
      select coalesce(sum(value), 0) into b from v_inv_values where month_end = v_month;
      begin v := add_inventory_receipt('plywood', v_month, null, null, null, 3, null, null); n := 0; exception when others then n := 1; end;
      begin v := mark_receipt_mistake(v_rec); m := 0; exception when others then m := 1; end;
      execute 'reset role';
      ok := it_ply is not null and a = b and n = 1 and m = 1;
      msg := format('After closing: a new price changed the month''s value %s → %s (must not), a slip for it was refused: %s, changing its slips refused: %s.', a, b, n, m);
    exception when others then execute 'reset role'; ok := false; msg := 'Error: ' || sqlerrm;
    end;
    res := res || check_row(15, 'A closed month is frozen: its prices, deliveries and counts don''t change', coalesce(ok, false), msg);

    -- ---- 16: no login -----------------------------------------------------------------------
    perform set_config('request.jwt.claims', '', true);
    n := 0; msg := null;
    foreach t in array array['inv_items', 'inv_prices', 'inv_counts', 'inv_lumber_lines', 'inv_receipts', 'inv_months', 'inv_close_sheets',
                             'v_inv_pool', 'v_inv_scrap', 'v_inv_values', 'v_inv_status', 'v_inv_tablet_lists', 'v_inv_tablet_items', 'v_inv_needs'] loop
      begin
        execute 'set local role anon';
        execute format('select count(*) from %I', t) into m;
        execute 'reset role';
        if m > 0 then n := n + m; msg := concat_ws(', ', msg, format('%s rows of %s', m, t)); end if;
      exception when insufficient_privilege then execute 'reset role';
      when others then execute 'reset role'; n := n + 1; msg := concat_ws(', ', msg, format('%s: %s', t, sqlerrm));
      end;
    end loop;
    res := res || check_row(16, 'Someone with no login sees none of it', n = 0, coalesce(msg, '') || ' visible without logging in. Do not go further.');

    raise exception using errcode = 'P0001', message = '__check_inventory_undo__';
  exception when others then
    if sqlerrm <> '__check_inventory_undo__' then
      res := res || check_row(99, 'The check ran to the end', false, 'It stopped early: ' || sqlerrm);
    end if;
  end;

  perform set_config('request.jwt.claims', '', true);
  return query select (x->>'step')::int, x->>'name', x->>'result', x->>'msg' from jsonb_array_elements(res) x order by (x->>'step')::int;
end;
$$;
revoke all on function check_inventory() from public, anon, authenticated;


-- ---------------------------------------------------------------------
-- 9. The office's flags, and the export
-- ---------------------------------------------------------------------
create or replace view v_lumber_flags with (security_invoker = true) as
-- 13'+ at or below its minimum: purchasing's reorder flag
select 'reorder' as kind, i.id as item_id, i.name, null::date as on_date,
       format('%s: 13''+ is down to %s bd ft, at or below its %s bd ft minimum. It is held for pieces over %s". Reorder long stock.',
              i.name, round(coalesce(sum(o.board_feet) filter (where o.is_long), 0)), round(m.board_feet), round(lumber_rule('long_piece'))) as text
  from v_lumber_minimums m join inv_items i on i.id = m.item_id
  left join v_lumber_on_hand o on o.item_id = m.item_id
 where m.board_feet > 0 and office_ok()
 group by i.id, i.name, m.board_feet
having coalesce(sum(o.board_feet) filter (where o.is_long), 0) <= m.board_feet
union all
-- a cut-list line not used: out of those boards, bad boards, or not enough for everyone (last 14 days)
select p.reason, p.item_id, i.name, (p.pulled_at at time zone 'America/Indiana/Indianapolis')::date,
       format('%s, %s: %s%s (%s).', coalesce(p.puller_name, p.by_name), to_char(p.pulled_at at time zone 'America/Indiana/Indianapolis', 'Dy FMDD Mon'),
              case p.reason when 'out' then 'out of ' when 'bad' then 'bad boards in ' when 'short' then 'not enough for every job waiting in ' else 'couldn''t use ' end,
              i.name || coalesce(' ' || p.range_key, ' rack offcuts ' || p.rack_len_in || '"'),
              coalesce(nullif(p.note, ''), (select string_agg(j.project_id || coalesce(' ' || s.item_code, ''), ', ')
                                               from lumber_pull_sheets ps join jobs j on j.id = ps.job_id left join sheets s on s.id = ps.sheet_id where ps.pull_id = p.id), ''))
  from lumber_pulls p join inv_items i on i.id = p.item_id
 where p.kind = 'skip' and p.voided_at is null and p.reason in ('out', 'bad', 'short') and p.pulled_at > now() - interval '14 days' and office_ok()
union all
-- a lumber delivery with no bundle range: on hand, but the cut list can't plan with it
select 'no_range', r.item_id, i.name, r.received_on,
       format('%s bd ft of %s delivered %s has no bundle range. Give it one on Inventory''s Deliveries in.', round(r.board_feet), i.name, to_char(r.received_on, 'FMDD Mon'))
  from v_lumber_receipts r join inv_items i on i.id = r.item_id
 where lumber_on('inventory') and r.range_key is null and r.received_on > (select max(as_of) from v_lumber_base) and office_ok()
union all
-- Milling counted a sheet with nothing pulled for it: counted as started, and flagged
select 'no_pull', null, p.project_id || coalesce(' ' || p.item_code, ''), null,
       format('%s %s (sheet %s): Milling has counted it, but no lumber pull is recorded. It counts as started this month.',
              p.project_id, coalesce(p.item_code, ''), p.sheet_number)
  from v_inv_pool p
 where p.rolled_by = 'pulls' and p.mill_done > 0
   and not exists (select 1 from lumber_pull_sheets ps join lumber_pulls x on x.id = ps.pull_id
                    where ps.job_id = p.job_id and ps.sheet_number = p.sheet_number and x.kind = 'pull' and x.voided_at is null);

-- One row per cut-list line, Full Custom pull and rack entry, for a chat to look for improvements (managers)
create or replace view v_lumber_export with (security_invoker = true) as
select p.pulled_at as at, to_char(p.pulled_at at time zone 'America/Indiana/Indianapolis', 'YYYY-MM-DD') as date,
       to_char(p.pulled_at at time zone 'America/Indiana/Indianapolis', 'HH24:MI') as time,
       p.by_name as login, p.puller_name as who,
       case when p.source = 'extra' then 'extra top used' when p.kind = 'pull' then 'pulled' when p.kind = 'skip' then 'not used' else 'Full Custom pull' end as what,
       (select string_agg(j.project_id || coalesce(' ' || s.item_code, '') || ' (sheet ' || ps.sheet_number || ')', '; ' order by j.project_id, ps.sheet_number)
          from lumber_pull_sheets ps join jobs j on j.id = ps.job_id left join sheets s on s.id = ps.sheet_id where ps.pull_id = p.id) as sheets,
       i.name as wood, p.range_key as bundle, p.board_ft, p.rack_len_in,
       case when p.source = 'extra'
            then (select string_agg((c ->> 'n') || ' × ' || (c ->> 'w') || ' × ' || (c ->> 'l') || ' × ' || (c ->> 'th') || '"'
                                    || case when (c ->> 'round')::boolean then ' round' else '' end, ' + ') from jsonb_array_elements(p.cut) c)
            else (select string_agg(case when (c ->> 'n')::int > 1 then (c ->> 'n') || ' × ' else '' end || (c ->> 'start') || '"', ' + ')
                    from jsonb_array_elements(p.cut) c) end as cut,
       p.leftover_in, case when p.end_action = 'saved' then 'saved' || coalesce(' for ' || p.end_for, '') else p.end_action end as end_of_board,
       p.suggested_width_in, p.width_in as pulled_width_in, p.boards, p.board_feet, p.reason, p.note,
       p.plan_bf, p.one_size_bf, p.allowance, p.held_released,
       case when p.voided_at is null then '' when p.void_kind = 'undo' then 'undone' else 'entered by mistake' || coalesce(': ' || p.void_reason, '') end as entered_by_mistake,
       p.list_id, p.line_no,
       (select lumber_extra_label(x.number) || ' · ' || x.species || ' ' || x.width_in || ' × ' || x.length_in || ' × ' || x.thickness_in || '" · '
               || (select w.words from lumber_extra_why() w where w.key = x.why) from lumber_extra_tops x where x.id = p.extra_top_id) as extra_top,
       p.reclaimed_bf
  from lumber_pulls p join inv_items i on i.id = p.item_id
 where office_ok()
union all
select r.at, to_char(r.at at time zone 'America/Indiana/Indianapolis', 'YYYY-MM-DD'), to_char(r.at at time zone 'America/Indiana/Indianapolis', 'HH24:MI'),
       r.by_name, r.puller_name,
       case r.kind when 'added' then 'rack: added' when 'not_there' then 'rack: not there' when 'all_gone' then 'rack: that''s all there was'
                   when 'found' then 'rack: more there than known' when 'saved' then 'rack: end saved' else 'rack: used' end,
       null, i.name, null, null, r.len_in, null, null, r.home, null, r.width_in, null,
       round(r.width_in * r.len_in * inv_stock_in(i.stock) / 144, 2), null, r.note, null, null, null, null,
       case when r.voided_at is null then '' when r.void_kind = 'undo' then 'undone' else 'entered by mistake' || coalesce(': ' || r.void_reason, '') end,
       null, null, null, null
  from lumber_rack r join inv_items i on i.id = r.item_id
 where office_ok() and r.kind not in ('used', 'saved')     -- those are on their pull's line
union all
select x.at, to_char(x.at at time zone 'America/Indiana/Indianapolis', 'YYYY-MM-DD'), to_char(x.at at time zone 'America/Indiana/Indianapolis', 'HH24:MI'),
       x.by_name, x.lead_name, '13''+ released', (select string_agg(coalesce(e ->> 'project_id', '') || coalesce(' ' || (e ->> 'item_code'), ''), '; ') from jsonb_array_elements(x.sheets) e),
       i.name, null, null, null, null, null, null, null, null, null, null, null, x.reason, null, null, null, true, '', null, null, null, null
  from lumber_releases x join inv_items i on i.id = x.item_id
 where office_ok()
union all
-- extra tops (build 3): Won't work, Not there, Thrown out (a use is a pull line above)
select e.at, to_char(e.at at time zone 'America/Indiana/Indianapolis', 'YYYY-MM-DD'), to_char(e.at at time zone 'America/Indiana/Indianapolis', 'HH24:MI'),
       e.by_name, coalesce(e.puller_name, e.by_name),
       case e.kind when 'wont_work' then 'extra top: won''t work' when 'not_there' then 'extra top: not there' else 'extra top: thrown out' end,
       (select j.project_id || coalesce(' ' || s.item_code, '') || ' (sheet ' || e.sheet_number || ')' from jobs j left join sheets s on s.id = e.sheet_id where j.id = e.job_id),
       t.species, null, null, null, null, null, null, null, null, null, null, null, e.note, null, null, null, null,
       case when e.voided_at is null then '' when e.void_kind = 'undo' then 'undone' else 'entered by mistake' || coalesce(': ' || e.void_reason, '') end,
       null, null,
       lumber_extra_label(t.number) || ' · ' || t.species || ' ' || t.width_in || ' × ' || t.length_in || ' × ' || t.thickness_in || '" · '
         || (select w.words from lumber_extra_why() w where w.key = t.why),
       null
  from lumber_extra_events e join lumber_extra_tops t on t.id = e.top_id
 where office_ok();

-- Purchasing's buying estimate (purchasing switch; part D, 13 Dec). Everything the Buy tab needs to cut a year of
-- tops from the load the shop usually gets, from Purchasing's own tables (no price is ever in a file):
--   groups: one per wood and top thickness the history makes often or Purchasing buys a lot of (6/4 for 1.18–1.25"
--     tops; 7/4 or 8/4 for 1.5" tops). Each carries the history's size mix (the share of board demand, top area,
--     by finished length; a top over 144" as equal pieces of 144" or less; cutting boards left out), its yearly
--     area, what was bought in the last 12 months and the latest random-length price paid (a bill line whose
--     words name a length range, 11-12', is a sorted bundle and isn't it), on hand by bundle range, the 13'+
--     minimum, and deliveries in the last 12 months by bundle range.
--   reorder: the reorder flags (13'+ at or below its minimum).
create or replace function lumber_buying() returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare v_today date := local_today(); v_from date := local_today() - 365; v_first date; v_span numeric; r jsonb;
begin
  if not office_ok() then raise exception 'Only a manager sees the lumber buying estimate.' using errcode = 'insufficient_privilege'; end if;
  if not lumber_on('purchasing') then return jsonb_build_object('on', false); end if;
  select min(b.bought_on) into v_first
    from purchase_buys b join purchase_items pi on pi.id = b.item_id where pi.category_key = 'lumber' and b.ignored_at is null;
  select greatest(1, (max(last_seen) - min(first_seen))::numeric) / 365.25 into v_span from lumber_history;
  with hist as (
    select h.tops, h.jobs, h.width_in, coalesce(h.length_in, h.width_in) as len, h.first_seen, h.last_seen,
           m.inventory_species as inv_sp,
           case h.thickness_group when '1.18-1.25' then '1.18–1.25"' when '1.5' then '1.5"' end as grp
      from lumber_history h cross join lateral inv_species_for(h.species) m
     where h.thickness_group in ('1.18-1.25', '1.5') and coalesce(h.shape, '') <> 'Cutting board'
       and h.species !~ '/' and m.inventory_species is not null and not coalesce(m.leave_out, false)
       and h.width_in > 0 and coalesce(h.length_in, h.width_in) > 0 and h.tops > 0
  ), pieces as (
    select inv_sp, grp, tops * width_in * len as area,
           round(len / greatest(1, ceil(len / 144)), 3) as piece
      from hist
  ), grps as (
    select inv_sp, grp, sum(tops) as tops, sum(tops * width_in * len) / 144 / v_span as sqft_year, min(first_seen) as first_seen, max(last_seen) as last_seen
      from hist group by inv_sp, grp
  ), mix as (
    select inv_sp, grp, jsonb_agg(jsonb_build_object('l', piece, 'share', round(a * 100 / tot, 3)) order by a desc, piece) as mix
      from (select inv_sp, grp, piece, sum(area) as a, sum(sum(area)) over (partition by inv_sp, grp) as tot from pieces group by 1, 2, 3) x
     group by inv_sp, grp
  ), items as (
    select g.inv_sp, g.grp, i.id, i.name, i.stock
      from grps g join inv_items i on i.list_key = 'lumber' and not i.retired and inv_norm(i.species) = inv_norm(g.inv_sp)
       and i.stock = any (case g.grp when '1.5"' then array['7/4', '8/4'] else array['6/4'] end)
  ), buys as (
    select it.inv_sp, it.grp, b.bought_on, b.qty, b.amount, b.supplier_name, b.description
      from items it join purchase_items pi on pi.inv_item_id = it.id and pi.category_key = 'lumber'
      join purchase_buys b on b.item_id = pi.id and b.ignored_at is null
  ), card as (
    select g.inv_sp, g.grp, g.tops, g.sqft_year, g.first_seen, g.last_seen, mx.mix,
           (select jsonb_agg(jsonb_build_object('id', it.id, 'name', it.name, 'stock', it.stock) order by it.stock) from items it
             where it.inv_sp = g.inv_sp and it.grp = g.grp) as items,
           (select coalesce(sum(qty), 0) from buys b where b.inv_sp = g.inv_sp and b.grp = g.grp and b.bought_on > v_from and b.qty is not null) as bought_bf,
           (select coalesce(sum(amount), 0) from buys b where b.inv_sp = g.inv_sp and b.grp = g.grp and b.bought_on > v_from) as bought_dollars,
           (select count(*) from buys b where b.inv_sp = g.inv_sp and b.grp = g.grp and b.bought_on > v_from) as bought_lines,
           (select jsonb_build_object('price', round(b.amount / b.qty, 4), 'on', b.bought_on, 'supplier', b.supplier_name, 'description', b.description)
              from buys b where b.inv_sp = g.inv_sp and b.grp = g.grp and b.qty > 0 and b.amount > 0
               and b.description !~ '\d{1,2}\s*[-–]\s*\d{1,2}\s*[''′’]'
             order by b.bought_on desc, b.amount desc limit 1) as price
      from grps g join mix mx on mx.inv_sp = g.inv_sp and mx.grp = g.grp
     where exists (select 1 from items it where it.inv_sp = g.inv_sp and it.grp = g.grp)
  )
  select jsonb_build_object(
    'on', true, 'today', v_today, 'since', v_from,
    'bought_days', least(365, greatest(1, v_today - greatest(v_from, coalesce(v_first, v_today)))),
    'history', (select jsonb_build_object('from', min(first_seen), 'to', max(last_seen), 'years', round(v_span, 2)) from lumber_history),
    'rules', (select jsonb_object_agg(key, value) from v_lumber_rules where key in ('allowance', 'trim', 'short_share', 'long_piece')),
    'groups', coalesce((select jsonb_agg(jsonb_build_object(
        'species', c.inv_sp, 'grp', c.grp, 'items', c.items, 'tops', c.tops, 'sqft_year', round(c.sqft_year), 'mix', c.mix,
        'bought_bf', round(c.bought_bf), 'bought_dollars', round(c.bought_dollars), 'bought_lines', c.bought_lines, 'price', c.price,
        'on_hand', (select jsonb_build_object('bf', round(coalesce(sum(o.board_feet), 0)), 'long_bf', round(coalesce(sum(o.board_feet) filter (where o.is_long), 0)),
                                              'as_of', max(o.as_of), 'by_range', coalesce(jsonb_object_agg(coalesce(o.range_key, 'none'), round(o.board_feet)) filter (where o.board_feet <> 0), '{}'))
                      from v_lumber_on_hand o where o.item_id in (select (x ->> 'id')::uuid from jsonb_array_elements(c.items) x)),
        'minimum', (select round(coalesce(sum(m.board_feet), 0)) from v_lumber_minimums m where m.item_id in (select (x ->> 'id')::uuid from jsonb_array_elements(c.items) x)),
        'received', (select coalesce(jsonb_object_agg(k, bf), '{}') from (
                       select coalesce(r.range_key, 'none') as k, round(sum(r.board_feet)) as bf from v_lumber_receipts r
                        where r.received_on > v_from and r.item_id in (select (x ->> 'id')::uuid from jsonb_array_elements(c.items) x) group by 1) rr))
        order by c.bought_bf desc, c.sqft_year desc)
      from card c where c.bought_bf * 365.0 / least(365, greatest(1, v_today - greatest(v_from, coalesce(v_first, v_today)))) >= 2000 or c.sqft_year >= 1000), '[]'),
    'reorder', coalesce((select jsonb_agg(jsonb_build_object('item_id', f.item_id, 'name', f.name, 'text', f.text) order by f.name)
                           from v_lumber_flags f where f.kind = 'reorder'), '[]'))
    into r;
  return r;
end $$;





-- ---------------------------------------------------------------------
-- Who reads what, and who may call what
-- ---------------------------------------------------------------------
do $$
declare t text;
begin
  foreach t in array array['lumber_switches', 'lumber_logins', 'lumber_tabs', 'lumber_pullers', 'lumber_ranges', 'lumber_rules', 'lumber_minimums',
                           'lumber_history', 'lumber_homes', 'sheet_tops', 'lumber_start', 'lumber_receipt_ranges', 'lumber_pulls',
                           'lumber_pull_sheets', 'lumber_rack', 'lumber_adjust', 'lumber_releases', 'lumber_extra_tops', 'lumber_extra_events'] loop
    execute format('alter table %I enable row level security', t);
    execute format('drop policy if exists read_%s on %I', t, t);
    if t in ('lumber_logins', 'lumber_tabs') then
      execute format('create policy read_%s on %I for select to authenticated using (is_manager())', t, t);
    else
      execute format('create policy read_%s on %I for select to authenticated using (lumber_ok())', t, t);
    end if;
    execute format('drop policy if exists profile_first on %I', t);
    execute format('create policy profile_first on %I as restrictive for select to authenticated using ((select has_profile()))', t);
    execute format('revoke insert, update, delete, truncate on %I from anon, authenticated', t);
    execute format('revoke all on %I from anon', t);
    execute format('grant select on %I to authenticated', t);
  end loop;
  foreach t in array array['v_lumber_rules', 'v_lumber_minimums', 'v_lumber_base', 'v_lumber_receipts', 'v_lumber_on_hand', 'v_lumber_rack',
                           'v_lumber_count_gaps', 'v_lumber_flags', 'v_lumber_export', 'v_lumber_extra_tops'] loop
    execute format('revoke all on %I from anon', t);
    execute format('grant select on %I to authenticated', t);
  end loop;
end $$;

do $$
declare f text;
begin
  -- the pages call these; each checks who is asking
  foreach f in array array['lumber_on(text)', 'lumber_on_since(text)', 'am_lumber()', 'lumber_tab()', 'lumber_tab_shows()', 'lumber_ok()', 'lumber_data()',
    'lumber_pull_save(uuid, jsonb)', 'lumber_undo(uuid)', 'lumber_mistake(text, uuid, text)', 'lumber_rack_save(uuid, jsonb)',
    'lumber_release_save(uuid, jsonb)', 'lumber_puller_save(uuid, text, boolean)', 'lumber_rule_save(text, numeric)',
    'lumber_minimum_save(uuid, numeric)', 'set_sheet_tops(uuid, jsonb)', 'add_lumber_receipt(date, text, uuid, numeric, text, text, uuid)',
    'lumber_receipt_range_save(uuid, text)', 'lumber_rule(text)', 'lumber_buying()',
    'lumber_extra_log(uuid, jsonb)', 'lumber_extra_use(uuid, jsonb)', 'lumber_extra_mark(uuid, jsonb)', 'lumber_extra_mistake(text, uuid, text)',
    'lumber_extra_tally(integer)',
    -- used inside the views a manager reads
    'lumber_range_key(numeric)', 'lumber_day_end(date)', 'lumber_rule_limits()',
    'lumber_extra_why()', 'lumber_extra_label(integer)', 'lumber_extra_lumber_in(numeric)', 'lumber_extra_fit(numeric, numeric, numeric, numeric, boolean, numeric)'] loop
    execute format('revoke all on function %s from public, anon', f);
    execute format('grant execute on function %s to authenticated', f);
  end loop;
  -- only lumber_data() and the writes call these, or the SQL Editor
  foreach f in array array['lumber_switch(text, boolean)', 'set_lumber_login(text, boolean)', 'set_lumber_tab(text, boolean)', 'lumber_queue()', 'lumber_sheets()', 'lumber_today()',
    'lumber_tops_for(uuid)', 'lumber_rack_width(uuid, numeric)', 'lumber_puller(uuid)', 'lumber_void(uuid[], text, text)',
    'lumber_extra_status(uuid)', 'lumber_extra_sheet(uuid, integer)'] loop
    execute format('revoke all on function %s from public, anon, authenticated', f);
  end loop;
end $$;


-- ---------------------------------------------------------------------
-- 11. The check. Everything it makes is undone at the end.
-- ---------------------------------------------------------------------
create or replace function check_lumber()
returns table (step int, check_name text, result text, if_it_failed text)
language plpgsql set search_path = public as $$   -- not security definer: it switches role to test as each login
declare
  res jsonb := '[]';
  lum uuid; mgr uuid; sup2 uuid; it uuid; it_name text; it_species text; v_rng text; v_single text;
  v_job uuid; v_wo uuid; s1 uuid; s2 uuid; s3 uuid; v_fc uuid; v_puller uuid; v_list uuid; v_list2 uuid; v_line uuid; v_rack uuid;
  a numeric; b numeric; c numeric; d numeric; n int; m int; ok boolean; msg text; v jsonb; t text; t2 text; v_month date;
  tbl text; bad text := ''; v_rec uuid; v_mid timestamptz; v_day date;
  -- extra tops (build 3)
  v_job2 uuid; v_wo2 uuid; x1 uuid; x2 uuid; x3 uuid; v_n0 int; t0 jsonb; t1 jsonb; v1 jsonb; v3 jsonb; v_xl uuid; v_xl2 uuid; e1 uuid; v_q int;
  -- the Lumber tab (14 Dec)
  tb_shows boolean; tb_lumber boolean; tb_off boolean; tb_gone boolean; tb_lum boolean; tb_mgr boolean; tb_depts jsonb; tb_rack jsonb;
begin
  -- 1: every lumber table fenced like the rest
  foreach tbl in array array['lumber_switches', 'lumber_logins', 'lumber_tabs', 'lumber_pullers', 'lumber_ranges', 'lumber_rules', 'lumber_minimums',
                             'lumber_history', 'lumber_homes', 'sheet_tops', 'lumber_start', 'lumber_receipt_ranges', 'lumber_pulls',
                             'lumber_pull_sheets', 'lumber_rack', 'lumber_adjust', 'lumber_releases', 'lumber_extra_tops', 'lumber_extra_events'] loop
    if to_regclass('public.' || tbl) is null then bad := bad || tbl || ' is missing. '; continue; end if;
    if not (select relrowsecurity from pg_class where oid = ('public.' || tbl)::regclass) then bad := bad || tbl || ' has no read rules. '; end if;
    if not exists (select 1 from pg_policies where schemaname = 'public' and tablename = tbl and policyname = 'profile_first') then bad := bad || tbl || ' lacks profile_first. '; end if;
    if has_table_privilege('authenticated', 'public.' || tbl, 'insert') or has_table_privilege('authenticated', 'public.' || tbl, 'update')
       or has_table_privilege('authenticated', 'public.' || tbl, 'delete') or has_table_privilege('anon', 'public.' || tbl, 'select') then
      bad := bad || tbl || ' can be written or read without the functions. '; end if;
  end loop;
  res := res || check_row(1, 'Every lumber table has read rules and the profile-first rule; nobody writes one but through the functions', bad = '',
    bad || 'Run lumber.sql again.');

  -- 2: the switches
  select count(*), string_agg(key || ' ' || case when is_on then 'on' else 'off' end, ', ' order by key) into n, t from lumber_switches;
  res := res || check_row(2, 'The three switches are there (inventory, drop, purchasing): on for test, off for live until turned on', n = 3,
    format('Found %s (%s). Run lumber.sql again.', n, coalesce(t, 'none')));

  -- 3: ranges, rules, history
  ok := (select count(*) from lumber_ranges) >= 30 and (select count(*) from v_lumber_rules) = (select count(*) from lumber_rule_limits())
        and (select count(*) from lumber_homes) > 0 and (select count(*) from lumber_history) > 0
        and lumber_range_key(114) = '9/10''' and lumber_range_key(96) = '8''' and lumber_range_key(138) = '11/12'''
        and lumber_range_key(186) = '15/16''' and lumber_range_key(78) = '6/7''' and lumber_range_key(90) = '7/8''';
  res := res || check_row(3, 'Bundle ranges, the rules and the table history are in; a counted 9.5'' rack reads as the 9/10'' bundle, 8'' as 8''', ok,
    'Something is missing or a length reads wrongly. Bring this line to Claude in a chat.');

  -- 4: on hand starts somewhere
  select count(*), max(source) into n, t from v_lumber_base;
  ok := n > 0 and (which_database() <> 'test' or abs(coalesce((select sum(board_feet) from lumber_start where as_of = '2026-11-30'), 0) - 53658.63) < 1);
  res := res || check_row(4, 'On hand starts from the latest lumber count (on test, the 30 Nov count: 53,659 bd ft)', ok,
    format('Found %s starting lines (%s). On live, mark a lumber count done on the Inventory page; on test, run lumber.sql again.', n, coalesce(t, 'none')));

  select p.id into lum from profiles p where p.role = 'supervisor' and p.active and not p.is_test and not coalesce(p.look_up, false) order by p.full_name limit 1;
  select id into mgr from profiles where role in ('manager', 'admin') and active order by full_name limit 1;
  select p.id into sup2 from profiles p where p.role = 'supervisor' and p.active and not p.is_test and p.id <> lum and cardinality(p.departments) > 0 order by p.full_name limit 1;
  select i.id, i.name, i.species into it, it_name, it_species from inv_items i where i.list_key = 'lumber' and i.stock = '6/4' and not i.retired order by i.sort_order limit 1;
  if lum is null or mgr is null or it is null then
    res := res || check_row(5, 'A supervisor login, a manager and a 6/4 lumber item to try it with', false,
      concat_ws(' ', case when lum is null then 'No supervisor.' end, case when mgr is null then 'No manager.' end, case when it is null then 'No 6/4 lumber item.' end));
    return query select (x->>'step')::int, x->>'name', x->>'result', x->>'msg' from jsonb_array_elements(res) x;
    return;
  end if;

  begin    -- everything below is undone at the end, whatever happens
    v_month := inv_current_month();
    insert into inv_months (month_end) values (v_month) on conflict do nothing;
    v_mid := (v_month - 1)::timestamp at time zone 'America/Indiana/Indianapolis' + interval '12 hours';   -- the day before the open month's count day
    -- a supervisor stands in for the Lumber login; a name to pull under; the switches on, from an hour ago
    update profiles set departments = '{}', look_departments = '{}' where id = lum;
    insert into lumber_logins (user_id, set_by_name) values (lum, 'check') on conflict (user_id) do update set active = true;
    update lumber_tabs set active = false where user_id in (lum, sup2);     -- 14 Dec: neither starts with a Lumber tab
    insert into lumber_pullers (name, added_by_name) values ('Zz Check Puller', 'check') returning id into v_puller;
    update lumber_switches set is_on = true, set_at = v_mid - interval '1 day' where key in ('inventory', 'drop', 'purchasing');
    v_rng := '11/12'''; v_single := '8''';
    insert into jobs (monday_item_id, project_id, name, is_active, phase, delivery_date, handed_off)
      values (-999951, 'LUMBERCHK', 'Lumber check - undone automatically', true, 'In Production', local_today() + 30, true) returning id into v_job;
    insert into work_orders (job_id, created_at) values (v_job, v_mid) returning id into v_wo;
    insert into sheets (work_order_id, sheet_number, qty, item_code, species, shape, width, length, thickness)
      values (v_wo, 1, 2, 'LC-1', it_species, 'Rectangle', '30"', '72"', '1.25"') returning id into s1;
    insert into sheets (work_order_id, sheet_number, qty, item_code, species, shape, width, length, thickness)
      values (v_wo, 2, 1, 'LC-2', it_species, 'Rectangle', '36"', '60"', '1.25"') returning id into s2;
    insert into sheets (work_order_id, sheet_number, qty, item_code, species, shape, width, length, thickness)
      values (v_wo, 3, 1, 'LC-3', it_species, 'Rectangle', '24"', '48"', '1.25"') returning id into s3;
    insert into sheet_progress (sheet_id, department, qty_required, qty_done) values (s1, 'milling', 2, 0), (s2, 'milling', 1, 0), (s3, 'milling', 1, 1);

    -- 5: what the Lumber login may do
    perform set_config('request.jwt.claims', json_build_object('sub', lum, 'role', 'authenticated')::text, true);
    begin
      execute 'set local role authenticated';
      v := lumber_data();
      n := (select count(*) from jsonb_array_elements(v -> 'queue') q where (q ->> 'job_id')::uuid = v_job);
      begin perform lumber_puller_save(null, 'Zz Not Allowed', true); m := 0; exception when insufficient_privilege then m := 1; end;
      begin perform lumber_rule_save('allowance', 0.2); m := m + 0; exception when insufficient_privilege then m := m + 1; end;
      begin insert into lumber_pulls (client_id, list_id, line_no, kind, source, item_id, range_key, board_ft, width_in, by_name)
              values (gen_random_uuid(), gen_random_uuid(), 1, 'pull', 'bundle', it, v_rng, 12, 10, 'x'); m := m + 0;
      exception when insufficient_privilege then m := m + 1; end;
      select count(*) into c from v_lumber_export;
      execute 'reset role';
      -- a floor supervisor gets nothing
      if sup2 is not null then
        perform set_config('request.jwt.claims', json_build_object('sub', sup2, 'role', 'authenticated')::text, true);
        execute 'set local role authenticated';
        begin perform lumber_data(); m := m + 0; exception when insufficient_privilege then m := m + 1; end;
        begin perform lumber_rack_save(gen_random_uuid(), jsonb_build_object('puller_id', v_puller, 'kind', 'added', 'item_id', it, 'len_in', 30, 'width_in', 1)); m := m + 0;
        exception when insufficient_privilege then m := m + 1; end;
        execute 'reset role';
      else m := m + 2;
      end if;
      ok := n = 2 and m = 5 and c = 0 and (v -> 'who' ->> 'lumber')::boolean;
      msg := format('Expected the check''s 2 waiting sheets (not the one Milling counted), 5 refusals (3 for the Lumber login, 2 for a floor supervisor) and no export; got %s sheets, %s refusals, %s export rows.', n, m, c);
    exception when others then execute 'reset role'; ok := false; msg := 'Error: ' || sqlerrm;
    end;
    res := res || check_row(5, 'The Lumber login sees the tables waiting (not one Milling has counted), records pulls only through the page, and can''t change the lists or read the export; a floor supervisor gets nothing', coalesce(ok, false), msg);

    -- 6: a pull: board feet from the width, off the bundle; the end saved on the rack; the sheet leaves the list
    select coalesce(sum(board_feet), 0) into a from v_lumber_on_hand where item_id = it and range_key = v_rng;
    v_list := gen_random_uuid();
    begin
      perform set_config('request.jwt.claims', json_build_object('sub', lum, 'role', 'authenticated')::text, true);
      execute 'set local role authenticated';
      v := lumber_pull_save(v_list, jsonb_build_object('puller_id', v_puller, 'sheets', jsonb_build_array(jsonb_build_object('job_id', v_job, 'sheet_number', 1)),
             'plan_bf', 103.5, 'one_size_bf', 110, 'allowance', 0.15,
             'lines', jsonb_build_array(jsonb_build_object('client_id', gen_random_uuid(), 'line_no', 1, 'kind', 'pull', 'source', 'bundle', 'item_id', it,
                       'range_key', v_rng, 'board_ft', 12, 'width_in', 69, 'suggested_width_in', 69, 'cut', '[{"start": 74, "n": 1}]',
                       'leftover_in', 66, 'end_action', 'saved', 'end_len_in', 66, 'end_for', 'Zz check'))));
      perform lumber_pull_save(v_list, jsonb_build_object('puller_id', v_puller, 'lines', '[{"kind":"pull"}]'));   -- sent again: kept once
      n := (select count(*) from jsonb_array_elements(lumber_data() -> 'queue') q where (q ->> 'job_id')::uuid = v_job);
      execute 'reset role';
      select coalesce(sum(board_feet), 0) into b from v_lumber_on_hand where item_id = it and range_key = v_rng;
      select coalesce(sum(width_in), 0) into c from v_lumber_rack where item_id = it and len_in = 66;
      ok := (v ->> 'board_feet')::numeric = 103.5 and round(a - b, 2) = 103.5 and c = 69 and n = 1
            and (select count(*) from lumber_pulls where list_id = v_list) = 1 and (select puller_name from lumber_pulls where list_id = v_list) = 'Zz Check Puller';
      msg := format('Expected 103.5 bd ft (69" of 12'' boards of 6/4) off %s %s, a 66" × 69" end on the rack, one line kept, 1 sheet left waiting; got %s bd ft, on hand down %s, rack %s, %s waiting.',
                    it_name, v_rng, v ->> 'board_feet', round(a - b, 2), c, n);
    exception when others then execute 'reset role'; ok := false; msg := 'Error: ' || sqlerrm;
    end;
    res := res || check_row(6, 'A pull takes its board feet off the bundle, puts the saved end on the rack, names who pulled, and takes the sheet off the list; sent twice, it is kept once', coalesce(ok, false), msg);

    -- 7: Undo puts it all back; later, Entered by mistake does the same
    begin
      execute 'set local role authenticated';
      v := lumber_undo(v_list);
      n := (select count(*) from jsonb_array_elements(lumber_data() -> 'queue') q where (q ->> 'job_id')::uuid = v_job);
      execute 'reset role';
      select coalesce(sum(board_feet), 0) into b from v_lumber_on_hand where item_id = it and range_key = v_rng;
      select coalesce(sum(width_in), 0) into c from v_lumber_rack where item_id = it and len_in = 66;
      ok := round(a - b, 2) = 0 and c = 0 and n = 2 and (select count(*) from lumber_pulls where list_id = v_list and void_kind = 'undo') = 1;
      msg := format('After Undo: on hand off by %s, rack %s, %s waiting (expected 0, 0, 2, and the line kept, marked undone).', round(a - b, 2), c, n);
      -- pulled again, then entered by mistake
      v_list2 := gen_random_uuid();
      execute 'set local role authenticated';
      perform lumber_pull_save(v_list2, jsonb_build_object('puller_id', v_puller, 'sheets', jsonb_build_array(jsonb_build_object('job_id', v_job, 'sheet_number', 1)),
             'lines', jsonb_build_array(jsonb_build_object('client_id', gen_random_uuid(), 'kind', 'pull', 'source', 'bundle', 'item_id', it,
                       'range_key', v_rng, 'board_ft', 11, 'width_in', 20))));
      select id into v_line from lumber_pulls where list_id = v_list2;
      v := lumber_mistake('line', v_line, 'check');
      execute 'reset role';
      select coalesce(sum(board_feet), 0) into b from v_lumber_on_hand where item_id = it and range_key = v_rng;
      ok := ok and round(a - b, 2) = 0 and (select void_kind from lumber_pulls where id = v_line) = 'mistake';
      if round(a - b, 2) <> 0 then msg := msg || format(' After Entered by mistake, on hand is still off by %s.', round(a - b, 2)); end if;
    exception when others then execute 'reset role'; ok := false; msg := 'Error: ' || sqlerrm;
    end;
    res := res || check_row(7, 'Undo puts the boards and the rack back and the sheet back on the list; Entered by mistake does too; both are kept, marked', coalesce(ok, false), msg);

    -- 8: the rack by hand
    begin
      execute 'set local role authenticated';
      perform lumber_rack_save(gen_random_uuid(), jsonb_build_object('puller_id', v_puller, 'kind', 'added', 'item_id', it, 'len_in', 31, 'width_in', 40));
      execute 'reset role';
      a := lumber_rack_width(it, 31);
      execute 'set local role authenticated';
      v := lumber_rack_save(gen_random_uuid(), jsonb_build_object('puller_id', v_puller, 'kind', 'not_there', 'item_id', it, 'len_in', 31));
      v_rack := (v ->> 'id')::uuid;
      execute 'reset role';
      b := lumber_rack_width(it, 31);
      execute 'set local role authenticated';
      perform lumber_mistake('rack', v_rack, 'check');
      execute 'reset role';
      c := lumber_rack_width(it, 31);
      ok := a = 40 and b = 0 and c = 40;
      msg := format('Expected 40" on the rack, 0 after Not there, 40 after Entered by mistake; got %s, %s, %s.', a, b, c);
    exception when others then execute 'reset role'; ok := false; msg := 'Error: ' || sqlerrm;
    end;
    res := res || check_row(8, 'Add an offcut puts it on the rack, Not there takes it off in one tap, Entered by mistake puts it back', coalesce(ok, false), msg);

    -- 9: Can't use these, out of those boards: a one-length rack goes to 0; a mixed bundle can't; the office hears of both
    insert into inv_receipts (kind, received_on, item_id, board_feet, entered_by_name) values ('lumber', local_today(), it, 500, 'check') returning id into v_rec;
    insert into lumber_receipt_ranges (receipt_id, range_key, set_by_name) values (v_rec, v_single, 'check');
    begin
      execute 'set local role authenticated';
      perform lumber_pull_save(gen_random_uuid(), jsonb_build_object('puller_id', v_puller, 'sheets', jsonb_build_array(jsonb_build_object('job_id', v_job, 'sheet_number', 2)),
             'lines', jsonb_build_array(
               jsonb_build_object('client_id', gen_random_uuid(), 'line_no', 1, 'kind', 'skip', 'source', 'bundle', 'item_id', it, 'range_key', v_single, 'board_ft', 8, 'reason', 'out'),
               jsonb_build_object('client_id', gen_random_uuid(), 'line_no', 2, 'kind', 'skip', 'source', 'bundle', 'item_id', it, 'range_key', v_rng, 'board_ft', 12, 'reason', 'out'))));
      execute 'reset role';
      select coalesce(sum(board_feet), 0) into a from v_lumber_on_hand where item_id = it and range_key = v_single;
      perform set_config('request.jwt.claims', json_build_object('sub', mgr, 'role', 'authenticated')::text, true);
      execute 'set local role authenticated';
      select count(*) into n from v_lumber_flags where kind = 'out' and item_id = it;
      execute 'reset role';
      ok := a = 0 and n = 2 and exists (select 1 from v_lumber_on_hand where item_id = it and range_key = v_rng);
      msg := format('Expected %s 8'' at 0 and two "out of" flags for the office; got %s bd ft and %s flags.', it_name, a, n);
    exception when others then execute 'reset role'; ok := false; msg := 'Error: ' || sqlerrm;
    end;
    res := res || check_row(9, 'Can''t use these, out of those boards: a one-length rack goes to 0, a mixed bundle stays (its split isn''t known), and the office is flagged for both', coalesce(ok, false), msg);

    -- 10: month-end from the pulls
    begin
      perform set_config('request.jwt.claims', json_build_object('sub', lum, 'role', 'authenticated')::text, true);
      execute 'set local role authenticated';
      v_list := gen_random_uuid();
      perform lumber_pull_save(v_list, jsonb_build_object('puller_id', v_puller, 'sheets', jsonb_build_array(jsonb_build_object('job_id', v_job, 'sheet_number', 1)),
             'lines', jsonb_build_array(jsonb_build_object('client_id', gen_random_uuid(), 'kind', 'pull', 'source', 'bundle', 'item_id', it,
                       'range_key', v_rng, 'board_ft', 12, 'width_in', 69))));
      execute 'reset role';
      update lumber_pulls set pulled_at = v_mid where list_id = v_list;      -- pulled in the month being counted
      perform set_config('request.jwt.claims', json_build_object('sub', mgr, 'role', 'authenticated')::text, true);
      execute 'set local role authenticated';
      select string_agg(sheet_number || ':' || case when rolled then 'rolls' else 'counts' end || ':' || rolled_by, ' ' order by sheet_number) into t
        from v_inv_pool where job_id = v_job;
      select count(*) into n from v_lumber_flags where kind = 'no_pull' and name like 'LUMBERCHK%';
      execute 'reset role';
      ok := t = '1:counts:pulls 2:rolls:pulls 3:counts:pulls' and n = 1;
      msg := format('Expected sheet 1 (pulled) to count, 2 (no pull) to roll over, 3 (Milling counted, no pull) to count and be flagged; got %s, %s flag(s).', coalesce(t, 'nothing'), n);
      -- with the switch off, the same sheets go by the Not pulled tick again
      update lumber_switches set is_on = false where key = 'inventory';
      execute 'set local role authenticated';
      select string_agg(sheet_number || ':' || rolled_by, ' ' order by sheet_number) into t2 from v_inv_pool where job_id = v_job;
      execute 'reset role';
      update lumber_switches set is_on = true where key = 'inventory';
      ok := ok and t2 = '1:tick 2:tick 3:tick';
      if t2 is distinct from '1:tick 2:tick 3:tick' then msg := msg || format(' With the switch off: %s (expected every sheet by the tick).', t2); end if;
    exception when others then execute 'reset role'; ok := false; msg := 'Error: ' || sqlerrm;
    end;
    res := res || check_row(10, 'Month-end from the pulls: a sheet pulled counts, one not pulled rolls over by itself, one Milling counted with no pull counts and is flagged; switch off, the Not pulled ticks again', coalesce(ok, false), msg);

    -- 11: Full Custom's pulls come out of the lumber Milling used
    begin
      perform set_config('request.jwt.claims', json_build_object('sub', lum, 'role', 'authenticated')::text, true);
      execute 'set local role authenticated';
      v_list := gen_random_uuid();
      v := lumber_pull_save(v_list, jsonb_build_object('puller_id', v_puller, 'sheets', jsonb_build_array(jsonb_build_object('job_id', v_job, 'sheet_number', 2)),
             'lines', jsonb_build_array(jsonb_build_object('client_id', gen_random_uuid(), 'kind', 'full_custom', 'source', 'bundle', 'item_id', it,
                       'range_key', v_rng, 'board_ft', 11, 'width_in', 24, 'boards', 4))));
      execute 'reset role';
      update lumber_pulls set pulled_at = v_mid where list_id = v_list;
      perform set_config('request.jwt.claims', json_build_object('sub', mgr, 'role', 'authenticated')::text, true);
      execute 'set local role authenticated';
      select full_custom_bf into a from v_inv_scrap where month_end = v_month and inv_norm(species) = inv_norm(it_species) and stock = '6/4';
      execute 'reset role';
      ok := a = (v ->> 'board_feet')::numeric and a = 33;
      msg := format('Expected 33 bd ft (24" of 11'' 6/4) as Full Custom''s, out of Milling''s lumber used; got %s.', a);
    exception when others then execute 'reset role'; ok := false; msg := 'Error: ' || sqlerrm;
    end;
    res := res || check_row(11, 'A Full Custom pull is recorded by sheet with no suggestion, and comes out of the lumber Milling''s scrap rate counts', coalesce(ok, false), msg);

    -- 12: the 13'+ minimum and Purchasing's reorder flag
    insert into lumber_minimums (item_id, board_feet, set_by_name) values (it, 99999, 'check');
    begin
      perform set_config('request.jwt.claims', json_build_object('sub', mgr, 'role', 'authenticated')::text, true);
      execute 'set local role authenticated';
      select count(*) into n from v_lumber_flags where kind = 'reorder' and item_id = it;
      execute 'reset role';
      perform set_config('request.jwt.claims', json_build_object('sub', lum, 'role', 'authenticated')::text, true);
      execute 'set local role authenticated';
      v := lumber_data();
      execute 'reset role';
      ok := n = 1 and exists (select 1 from jsonb_array_elements(v -> 'items') x where (x ->> 'id')::uuid = it and (x ->> 'min_bf')::numeric = 99999);
      msg := format('Expected one reorder flag for %s and its minimum on the page; got %s.', it_name, n);
    exception when others then execute 'reset role'; ok := false; msg := 'Error: ' || sqlerrm;
    end;
    res := res || check_row(12, 'At or below its 13''+ minimum, a wood is flagged to reorder, and the page knows the minimum it holds back', coalesce(ok, false), msg);

    -- 13: each top's sizes from the job zip; without them, from the sheet's sizes; nothing saved with the drop switch off
    begin
      perform set_config('request.jwt.claims', '', true);
      update lumber_switches set is_on = false where key = 'drop';
      v := set_sheet_tops(v_wo, jsonb_build_array(jsonb_build_object('sheet_number', 2, 'tops', jsonb_build_array(
             jsonb_build_object('species', it_species, 'shape', 'Rectangle', 'thickness', 1.25, 'width', 36, 'length', 58, 'qty', 1)))));
      ok := (v ->> 'off')::boolean and not exists (select 1 from sheet_tops where sheet_id = s2);
      update lumber_switches set is_on = true where key = 'drop';
      v := set_sheet_tops(v_wo, jsonb_build_array(jsonb_build_object('sheet_number', 2, 'tops', jsonb_build_array(
             jsonb_build_object('species', it_species, 'shape', 'Rectangle', 'thickness', 1.25, 'width', 36, 'length', 58, 'qty', 1)))));
      v := lumber_tops_for(s2) -> 0;
      ok := ok and v ->> 'from' = 'zip' and (v ->> 'length')::numeric = 58;
      v := lumber_tops_for(s1) -> 0;
      ok := ok and v ->> 'from' = 'sizes' and (v ->> 'width')::numeric = 30 and (v ->> 'length')::numeric = 72 and (v ->> 'sp') = inv_norm(it_species);
      msg := 'A sheet''s tops came out wrong: ' || coalesce(v::text, 'nothing');
    exception when others then ok := false; msg := 'Error: ' || sqlerrm;
    end;
    res := res || check_row(13, 'A top''s sizes from the job zip are kept (not with the drop switch off); a sheet without them uses its own sizes', coalesce(ok, false), msg);

    -- 14: the managers' lists
    begin
      perform set_config('request.jwt.claims', json_build_object('sub', mgr, 'role', 'authenticated')::text, true);
      execute 'set local role authenticated';
      v := lumber_puller_save(null, 'Zz Check Two', true);
      perform lumber_puller_save((v ->> 'id')::uuid, 'Zz Check Two', false);
      perform lumber_rule_save('allowance', 0.14);
      perform lumber_minimum_save(it, 0);
      begin perform lumber_rule_save('allowance', 2); n := 0; exception when others then n := 1; end;
      execute 'reset role';
      ok := n = 1 and lumber_rule('allowance') = 0.14 and exists (select 1 from lumber_pullers where name = 'Zz Check Two' and not active)
            and (select board_feet from v_lumber_minimums where item_id = it) = 0;
      msg := 'A manager couldn''t keep the list of names, a rule or a minimum, or a rule out of its range was taken.';
    exception when others then execute 'reset role'; ok := false; msg := 'Error: ' || sqlerrm;
    end;
    res := res || check_row(14, 'A manager keeps the list of who pulls wood (taken off, never deleted), the rules (within their limits) and the 13''+ minimums', coalesce(ok, false), msg);

    -- 15 (part D): Inventory's Deliveries in by bundle range; a delivery with no range is flagged until it gets one
    begin
      select coalesce(sum(board_feet), 0) into a from v_lumber_on_hand where item_id = it and range_key = '9/10''';
      select coalesce(sum(board_feet), 0) into b from v_lumber_on_hand where item_id = it and range_key = v_rng;
      v_day := least(local_today(), v_month);                     -- a slip is dated in the month being counted
      d := case when v_day > (select max(as_of) from v_lumber_base) then 1 else 0 end;   -- a delivery dated a count's own day is in that count
      perform set_config('request.jwt.claims', json_build_object('sub', mgr, 'role', 'authenticated')::text, true);
      execute 'set local role authenticated';
      v := add_lumber_receipt(v_day, 'Zz Check supplier', it, 500, '9/10''', null, gen_random_uuid());
      v := add_inventory_receipt('lumber', v_day, 'Zz Check supplier', it, 300, null, null, gen_random_uuid());   -- the old way: no range
      v_rec := (v ->> 'id')::uuid;
      select count(*) into n from v_lumber_flags where kind = 'no_range' and item_id = it and text like '300 bd ft%';
      v := lumber_receipt_range_save(v_rec, v_rng);
      select count(*) into m from v_lumber_flags where kind = 'no_range' and item_id = it and text like '300 bd ft%';
      begin perform add_lumber_receipt(v_day, 'Zz Check supplier', it, 10, '3/4', null, gen_random_uuid()); n := n * 10; exception when others then null; end;
      execute 'reset role';
      t := 'no';
      if sup2 is not null then
        perform set_config('request.jwt.claims', json_build_object('sub', sup2, 'role', 'authenticated')::text, true);
        execute 'set local role authenticated';
        begin perform lumber_receipt_range_save(v_rec, '9/10'''); exception when insufficient_privilege then t := 'yes'; end;
        execute 'reset role';
      else t := 'yes';
      end if;
      select coalesce(sum(board_feet), 0) - a into a from v_lumber_on_hand where item_id = it and range_key = '9/10''';
      select coalesce(sum(board_feet), 0) - b into b from v_lumber_on_hand where item_id = it and range_key = v_rng;
      ok := a = 500 * d and b = 300 * d and n = d and m = 0 and t = 'yes';
      msg := format('Expected 500 bd ft more on the 9/10'' bundle, 300 more on %s once that delivery had its range, the delivery with no range flagged until then, a range that isn''t one refused, and a supervisor refused; got %s, %s, flagged %s then %s, supervisor refused: %s.', v_rng, a, b, n, m, t);
    exception when others then execute 'reset role'; ok := false; msg := 'Error: ' || sqlerrm;
    end;
    res := res || check_row(15, 'A lumber delivery comes in by bundle range onto that bundle; one entered with no range is flagged until it is given one', coalesce(ok, false), msg);

    -- 16 (part D): Purchasing's buying estimate, from Purchasing's own tables; nothing with its switch off
    begin
      perform set_config('request.jwt.claims', json_build_object('sub', mgr, 'role', 'authenticated')::text, true);
      execute 'set local role authenticated';
      v := lumber_buying();
      execute 'reset role';
      select (x -> 'items' -> 0 ->> 'id')::uuid, x ->> 'species', x ->> 'grp' into v_fc, t, t2 from jsonb_array_elements(v -> 'groups') x limit 1;
      if v_fc is null then raise exception 'the estimate has no wood to show (no table history?)'; end if;
      insert into purchase_files (client_id, file_name, dropped_by_name) values (gen_random_uuid(), 'Zz check.csv', 'check') returning id into v_line;
      insert into purchase_items (name, category_key, unit, quarters, inv_item_id, changed_by_name)
        values ('Zz Check ' || t || ' ' || (select stock from inv_items where id = v_fc), 'lumber', 'bd ft', 6, v_fc, 'check') returning id into v_rack;
      insert into purchase_buys (file_id, supplier_name, doc_number, line_key, bought_on, description, item_id, qty, amount) values
        (v_line, 'Zz Check supplier', 'ZZ-1', '1', local_today(), 'Zz check random', v_rack, 1000, 3000),
        (v_line, 'Zz Check supplier', 'ZZ-1', '2', local_today(), 'Zz check sorted (11-12'' lengths)', v_rack, 1000, 4000);
      perform set_config('request.jwt.claims', json_build_object('sub', mgr, 'role', 'authenticated')::text, true);
      execute 'set local role authenticated';
      v := lumber_buying();
      select x into v from jsonb_array_elements(v -> 'groups') x where x ->> 'species' = t and x ->> 'grp' = t2;
      execute 'reset role';
      update lumber_switches set is_on = false where key = 'purchasing';
      execute 'set local role authenticated';
      t := (lumber_buying() ->> 'on');
      execute 'reset role';
      update lumber_switches set is_on = true where key = 'purchasing';
      n := 0;
      if sup2 is not null then
        perform set_config('request.jwt.claims', json_build_object('sub', sup2, 'role', 'authenticated')::text, true);
        execute 'set local role authenticated';
        begin perform lumber_buying(); exception when insufficient_privilege then n := 1; end;
        execute 'reset role';
      else n := 1;
      end if;
      select coalesce(sum((m2 ->> 'share')::numeric), 0) into a from jsonb_array_elements(v -> 'mix') m2;
      ok := (v -> 'price' ->> 'description') = 'Zz check random' and (v -> 'price' ->> 'price')::numeric = 3 and (v ->> 'bought_bf')::numeric >= 2000
            and abs(a - 100) < 0.5 and (v ->> 'sqft_year')::numeric > 0 and t = 'false' and n = 1;
      msg := format('Expected the latest random-length price ($3.00, not the sorted 11-12'' bundle at $4.00), the 2,000 bd ft bought, a size mix adding up to 100%%, nothing with the switch off and a supervisor refused; got %s, %s bd ft, %s%%, switch off said on = %s, refused %s.',
                    coalesce(v -> 'price' ->> 'price', 'no price'), coalesce(v ->> 'bought_bf', '?'), round(a, 1), t, n);
    exception when others then execute 'reset role'; ok := false; msg := 'Error: ' || sqlerrm;
    end;
    res := res || check_row(16, 'Purchasing''s buying estimate reads Purchasing''s own buys (the latest random-length price, not a sorted bundle''s) and the table history''s sizes; nothing with its switch off; managers only', coalesce(ok, false), msg);

    -- extra tops (build 3): a job of their own, with a 30 × 72 top at 1.25" and four 18" rounds at 1"
    insert into jobs (monday_item_id, project_id, name, is_active, phase, delivery_date, handed_off)
      values (-999952, 'LUMBERCHK2', 'Lumber check 2 - undone automatically', true, 'In Production', local_today() + 31, true) returning id into v_job2;
    insert into work_orders (job_id, created_at) values (v_job2, now()) returning id into v_wo2;
    insert into sheets (work_order_id, sheet_number, qty, item_code, species, shape, width, length, thickness)
      values (v_wo2, 1, 1, 'LC2-1', it_species, 'Rectangle', '30"', '72"', '1.25"') returning id into s1;
    insert into sheets (work_order_id, sheet_number, qty, item_code, species, shape, width, length, thickness)
      values (v_wo2, 2, 4, 'LC2-2', it_species, 'Round', '18"', '18"', '1"') returning id into s2;
    insert into sheet_progress (sheet_id, department, qty_required, qty_done) values (s1, 'milling', 1, 0), (s2, 'milling', 4, 0);

    -- 17: a manager logs a top; the next number, never given again; only a manager logs, throws out, takes one off or reads the count
    begin
      select coalesce(max(number), 0) into v_n0 from lumber_extra_tops;
      perform set_config('request.jwt.claims', json_build_object('sub', mgr, 'role', 'authenticated')::text, true);
      execute 'set local role authenticated';
      t0 := lumber_extra_tally(null);
      v1 := lumber_extra_log(gen_random_uuid(), jsonb_build_object('species', it_species, 'thickness_in', 1.25, 'width_in', 30, 'length_in', 72,
              'why', 'glue_line', 'job_id', v_job, 'sheet_number', 1));
      x1 := (v1 ->> 'id')::uuid;
      v := lumber_extra_log(gen_random_uuid(), jsonb_build_object('species', it_species, 'thickness_in', 1.5, 'width_in', 20, 'length_in', 20, 'why', 'other', 'note', 'Zz check'));
      x2 := (v ->> 'id')::uuid;
      perform lumber_extra_mistake('top', x2, 'Zz check: logged by mistake');
      v_xl := gen_random_uuid();
      v3 := lumber_extra_log(v_xl, jsonb_build_object('species', it_species, 'thickness_in', 1.75, 'width_in', 40, 'length_in', 80, 'why', 'order_changed'));
      perform lumber_extra_log(v_xl, jsonb_build_object('species', it_species, 'thickness_in', 1.75, 'width_in', 40, 'length_in', 80, 'why', 'order_changed'));   -- sent again
      x3 := (v3 ->> 'id')::uuid;
      m := 0;
      begin perform lumber_extra_log(gen_random_uuid(), jsonb_build_object('species', it_species, 'thickness_in', 1.25, 'width_in', 30, 'length_in', 60, 'why', 'other'));
      exception when others then m := m + 1; end;                                   -- Other needs a few words
      execute 'reset role';
      perform set_config('request.jwt.claims', json_build_object('sub', lum, 'role', 'authenticated')::text, true);
      execute 'set local role authenticated';
      begin perform lumber_extra_log(gen_random_uuid(), jsonb_build_object('species', it_species, 'thickness_in', 1.25, 'width_in', 30, 'length_in', 60, 'why', 'glue_line'));
      exception when insufficient_privilege then m := m + 1; end;
      begin perform lumber_extra_mark(gen_random_uuid(), jsonb_build_object('kind', 'tossed', 'top_id', x1)); exception when insufficient_privilege then m := m + 1; end;
      begin perform lumber_extra_mistake('top', x1, null); exception when insufficient_privilege then m := m + 1; end;
      begin perform lumber_extra_tally(null); exception when insufficient_privilege then m := m + 1; end;
      begin insert into lumber_extra_tops (client_id, number, species, thickness_in, width_in, length_in, why, by_name)
              values (gen_random_uuid(), 999999, 'x', 1, 1, 1, 'glue_line', 'x');
      exception when insufficient_privilege then m := m + 1; end;
      execute 'reset role';
      if sup2 is not null then
        perform set_config('request.jwt.claims', json_build_object('sub', sup2, 'role', 'authenticated')::text, true);
        execute 'set local role authenticated';
        begin perform lumber_extra_mark(gen_random_uuid(), jsonb_build_object('kind', 'not_there', 'top_id', x1, 'puller_id', v_puller));
        exception when insufficient_privilege then m := m + 1; end;
        execute 'reset role';
      else m := m + 1;
      end if;
      ok := (v1 ->> 'number')::int = v_n0 + 1 and (v ->> 'number')::int = v_n0 + 2 and (v3 ->> 'number')::int = v_n0 + 3
            and (v3 ->> 'label') = lumber_extra_label(v_n0 + 3) and lumber_extra_label(7) = 'S-007' and lumber_extra_label(1234) = 'S-1234'
            and (select count(*) from lumber_extra_tops where client_id = v_xl) = 1
            and (select count(*) from lumber_extra_tops where id = x2 and voided_at is not null) = 1 and m = 7;
      msg := format('Expected numbers %s, %s and %s (the second entered by mistake, kept and marked, and its number not given again), one entry for a log sent twice, Other refused without a few words, and 6 refusals (5 for the Lumber login, 1 for a floor supervisor); got %s, %s and %s, %s refused in all.',
                    v_n0 + 1, v_n0 + 2, v_n0 + 3, v1 ->> 'number', v ->> 'number', v3 ->> 'number', m);
    exception when others then execute 'reset role'; ok := false; msg := 'Error: ' || sqlerrm;
    end;
    res := res || check_row(17, 'A manager logs an extra top: it gets the next S- number, never given again, not even after one is entered by mistake; only a manager logs one, throws one out, takes one off the record or reads the count', coalesce(ok, false), msg);

    -- 18: the fit rule; the lumber page's list of tops on the rack; Won't work for one table only
    begin
      ok := lumber_extra_fit(30, 72, 30, 72, false, 0.5) = 1         -- the same size
        and lumber_extra_fit(30, 72, 30, 60, false, 0.5) = 1         -- the same width, longer
        and lumber_extra_fit(30.25, 72, 30, 60, false, 0.5) = 0      -- 1/4" wider: neither the same nor 1/2" bigger
        and lumber_extra_fit(40, 80, 30, 36, false, 0.5) = 2         -- a big top makes two smaller ones
        and lumber_extra_fit(30, 60, 60, 30, false, 0.5) = 0         -- grain runs the length: a rectangle is never turned
        and lumber_extra_fit(30, 60, 18, 18, true, 0.5) = 3          -- three 18" rounds from a 30 × 60
        and lumber_extra_fit(20, 20, 30, 60, false, 0.5) = 0;        -- too small
      t := case when ok then '' else 'The fit rule gave a wrong count. ' end;
      perform set_config('request.jwt.claims', json_build_object('sub', lum, 'role', 'authenticated')::text, true);
      execute 'set local role authenticated';
      v := lumber_data();
      n := (select count(*) from jsonb_array_elements(v -> 'extras') x where (x ->> 'id')::uuid in (x1, x3));
      m := (select count(*) from jsonb_array_elements(v -> 'extras') x where (x ->> 'id')::uuid = x2);
      v := lumber_extra_mark(gen_random_uuid(), jsonb_build_object('kind', 'wont_work', 'top_id', x3, 'puller_id', v_puller, 'job_id', v_job2, 'sheet_number', 1));
      e1 := (v ->> 'id')::uuid;
      v := lumber_data();
      t2 := (select x -> 'no' ->> 0 from jsonb_array_elements(v -> 'extras') x where (x ->> 'id')::uuid = x3);
      c := (select count(*) from jsonb_array_elements(v -> 'extras') x where (x ->> 'id')::uuid = x3);
      perform lumber_extra_mistake('event', e1, 'Zz check');
      d := (select jsonb_array_length(x -> 'no') from jsonb_array_elements(lumber_data() -> 'extras') x where (x ->> 'id')::uuid = x3);
      execute 'reset role';
      ok := ok and n = 2 and m = 0 and t2 = v_job2::text || '|1' and c = 1 and d = 0;
      msg := format('%sExpected both tops on the rack in the lumber page''s list (not the one entered by mistake), Won''t work naming that table only and the top still on the rack, and Entered by mistake taking it back; got %s listed, %s entered by mistake listed, won''t work for %s, %s still listed, %s tables after.',
                    t, n, m, coalesce(t2, 'none'), c, d);
    exception when others then execute 'reset role'; ok := false; msg := 'Error: ' || sqlerrm;
    end;
    res := res || check_row(18, 'The fit rule: each way the same size or at least 1/2" bigger, with no upper limit (a big top makes several), grain never turned, rounds counted across; the lumber page lists the tops on the rack, and Won''t work skips one for that table only', coalesce(ok, false), msg);

    -- 19: Use it: the top leaves the rack, the sheet leaves the list, nothing comes off on hand, the export has the line; Undo puts it back
    begin
      select coalesce(sum(board_feet), 0) into a from v_lumber_on_hand where item_id = it;
      v_xl := gen_random_uuid();
      perform set_config('request.jwt.claims', json_build_object('sub', lum, 'role', 'authenticated')::text, true);
      execute 'set local role authenticated';
      v_q := (select count(*) from jsonb_array_elements(lumber_data() -> 'queue') q where (q ->> 'job_id')::uuid = v_job2);
      m := 0;
      begin perform lumber_extra_use(gen_random_uuid(), jsonb_build_object('puller_id', v_puller, 'top_id', x1, 'job_id', v_job2, 'sheet_number', 2,
              'width_in', 18, 'length_in', 18, 'thickness_in', 1, 'round', true, 'n', 4));
      exception when others then m := m + 1; end;                                   -- a 30 × 72 makes three 18" rounds, not the sheet's four
      begin perform lumber_extra_use(gen_random_uuid(), jsonb_build_object('puller_id', v_puller, 'top_id', x1, 'job_id', v_job2, 'sheet_number', 1,
              'width_in', 30, 'length_in', 60, 'thickness_in', 1.25, 'n', 1));
      exception when others then m := m + 1; end;                                   -- the sheet has no 30 × 60
      v := lumber_extra_use(v_xl, jsonb_build_object('puller_id', v_puller, 'top_id', x1, 'job_id', v_job2, 'sheet_number', 1,
              'width_in', 30, 'length_in', 72, 'thickness_in', 1.25, 'round', false, 'n', 1, 'allowance', 0.15));
      perform lumber_extra_use(v_xl, jsonb_build_object('puller_id', v_puller));   -- sent again: kept once
      n := (select count(*) from jsonb_array_elements(lumber_data() -> 'queue') q where (q ->> 'job_id')::uuid = v_job2);
      begin perform lumber_extra_use(gen_random_uuid(), jsonb_build_object('puller_id', v_puller, 'top_id', x1, 'job_id', v_job2, 'sheet_number', 2,
              'width_in', 18, 'length_in', 18, 'thickness_in', 1, 'round', true, 'n', 1));
      exception when others then m := m + 1; end;                                   -- used already
      execute 'reset role';
      t := lumber_extra_status(x1);
      select coalesce(sum(board_feet), 0) into b from v_lumber_on_hand where item_id = it;
      perform set_config('request.jwt.claims', json_build_object('sub', mgr, 'role', 'authenticated')::text, true);
      execute 'set local role authenticated';
      select count(*) into c from v_lumber_export where what = 'extra top used' and extra_top like (v1 ->> 'label') || ' %' and reclaimed_bf = 22.5 and board_feet = 0;
      execute 'reset role';
      perform set_config('request.jwt.claims', json_build_object('sub', lum, 'role', 'authenticated')::text, true);
      execute 'set local role authenticated';
      perform lumber_undo(v_xl);
      d := (select count(*) from jsonb_array_elements(lumber_data() -> 'queue') q where (q ->> 'job_id')::uuid = v_job2);
      execute 'reset role';
      t2 := lumber_extra_status(x1);
      v_xl2 := gen_random_uuid();                                                   -- used again, for the count below
      perform set_config('request.jwt.claims', json_build_object('sub', lum, 'role', 'authenticated')::text, true);
      execute 'set local role authenticated';
      perform lumber_extra_use(v_xl2, jsonb_build_object('puller_id', v_puller, 'top_id', x1, 'job_id', v_job2, 'sheet_number', 1,
              'width_in', 30, 'length_in', 72, 'thickness_in', 1.25, 'round', false, 'n', 1));
      execute 'reset role';
      ok := (v ->> 'reclaimed_bf')::numeric = 22.5 and v_q = 2 and n = 1 and m = 3 and t = 'used' and round(a - b, 2) = 0 and c = 1
            and d = 2 and t2 = 'rack' and lumber_extra_status(x1) = 'used' and (select count(*) from lumber_pulls where list_id = v_xl) = 1;
      msg := format('Expected 22.5 bd ft reclaimed, the sheet off the list (2 waiting, then 1), 3 refusals (four rounds from a top that makes three, no such top, used already), the top used, on hand unchanged, one export line, and Undo putting the top back on the rack and the sheet back on the list; got %s bd ft, %s then %s waiting, %s refusals, %s, on hand down %s, %s export lines, %s waiting and %s after Undo.',
                    coalesce(v ->> 'reclaimed_bf', '?'), v_q, n, m, coalesce(t, 'none'), round(a - b, 2), c, d, coalesce(t2, 'none'));
    exception when others then execute 'reset role'; ok := false; msg := 'Error: ' || sqlerrm;
    end;
    res := res || check_row(19, 'Use it: the extra top leaves the rack, the sheet leaves the list as started, nothing comes off on hand, and the export has the line; one that doesn''t fit is refused; sent twice, it is kept once; Undo puts it back', coalesce(ok, false), msg);

    -- 20: Not there and Thrown out take a top off the rack; Entered by mistake puts it back (a thrown-out one, only a manager); nothing is deleted
    begin
      perform set_config('request.jwt.claims', json_build_object('sub', lum, 'role', 'authenticated')::text, true);
      execute 'set local role authenticated';
      v := lumber_extra_mark(gen_random_uuid(), jsonb_build_object('kind', 'not_there', 'top_id', x3, 'puller_id', v_puller));
      e1 := (v ->> 'id')::uuid;
      n := (select count(*) from jsonb_array_elements(lumber_data() -> 'extras') x where (x ->> 'id')::uuid = x3);
      m := 0;
      begin perform lumber_extra_use(gen_random_uuid(), jsonb_build_object('puller_id', v_puller, 'top_id', x3, 'job_id', v_job2, 'sheet_number', 2,
              'width_in', 18, 'length_in', 18, 'thickness_in', 1, 'round', true, 'n', 1));
      exception when others then m := m + 1; end;                                   -- not on the rack
      perform lumber_extra_mistake('event', e1, 'Zz check: it was there');
      execute 'reset role';
      t := lumber_extra_status(x3);
      perform set_config('request.jwt.claims', json_build_object('sub', mgr, 'role', 'authenticated')::text, true);
      execute 'set local role authenticated';
      v := lumber_extra_mark(gen_random_uuid(), jsonb_build_object('kind', 'tossed', 'top_id', x3, 'note', 'Zz check'));
      e1 := (v ->> 'id')::uuid;
      execute 'reset role';
      t2 := lumber_extra_status(x3);
      perform set_config('request.jwt.claims', json_build_object('sub', lum, 'role', 'authenticated')::text, true);
      execute 'set local role authenticated';
      begin perform lumber_extra_mistake('event', e1, null); exception when insufficient_privilege then m := m + 1; end;
      execute 'reset role';
      perform set_config('request.jwt.claims', json_build_object('sub', mgr, 'role', 'authenticated')::text, true);
      execute 'set local role authenticated';
      perform lumber_extra_mistake('event', e1, 'Zz check');
      execute 'reset role';
      c := case when lumber_extra_status(x3) = 'rack' then 1 else 0 end;
      perform set_config('request.jwt.claims', json_build_object('sub', mgr, 'role', 'authenticated')::text, true);
      execute 'set local role authenticated';
      perform lumber_extra_mark(gen_random_uuid(), jsonb_build_object('kind', 'tossed', 'top_id', x3));    -- thrown out for good, for the count below
      execute 'reset role';
      ok := n = 0 and m = 2 and t = 'rack' and t2 = 'tossed' and c = 1 and lumber_extra_status(x3) = 'tossed'
            and (select count(*) from lumber_extra_events where top_id = x3) = 4 and (select count(*) from lumber_extra_events where top_id = x3 and voided_at is not null) = 3
            and (select count(*) from lumber_extra_tops where id in (x1, x2, x3)) = 3;
      msg := format('Expected Not there taking the top off the list and stopping its use, Entered by mistake putting it back, Thrown out by a manager, the Lumber login refused putting a thrown-out top back and a manager allowed, and every entry kept (4, 3 marked); got %s listed, %s refusals, %s then %s then %s.',
                    n, m, coalesce(t, 'none'), coalesce(t2, 'none'), case when c = 1 then 'rack' else 'not back' end);
    exception when others then execute 'reset role'; ok := false; msg := 'Error: ' || sqlerrm;
    end;
    res := res || check_row(20, 'Not there (the lumber page) and Thrown out (a manager) take an extra top off the rack; Entered by mistake puts it back, a thrown-out one only by a manager; nothing is deleted', coalesce(ok, false), msg);

    -- 21: the count: the reclaimed percentage first, then logged, reused, thrown out or lost, and on the rack
    begin
      perform set_config('request.jwt.claims', json_build_object('sub', mgr, 'role', 'authenticated')::text, true);
      execute 'set local role authenticated';
      t1 := lumber_extra_tally(null);
      execute 'reset role';
      a := (t1 ->> 'logged_bf')::numeric - (t0 ->> 'logged_bf')::numeric;
      b := (t1 ->> 'reclaimed_bf')::numeric - (t0 ->> 'reclaimed_bf')::numeric;
      c := (t1 ->> 'lost_bf')::numeric - (t0 ->> 'lost_bf')::numeric;
      ok := (t1 ->> 'logged')::int - (t0 ->> 'logged')::int = 2 and (t1 ->> 'reused')::int - (t0 ->> 'reused')::int = 1
            and (t1 ->> 'lost')::int - (t0 ->> 'lost')::int = 1 and (t1 ->> 'rack')::int - (t0 ->> 'rack')::int = 0
            and abs(a - 61.39) < 0.02 and abs(b - 22.5) < 0.01 and abs(c - 38.89) < 0.01
            and (t1 ->> 'reclaimed_pct')::numeric = round(100 * (t1 ->> 'reclaimed_bf')::numeric / (t1 ->> 'logged_bf')::numeric)
            and exists (select 1 from jsonb_array_elements(t1 -> 'record') r where (r ->> 'id')::uuid = x1 and r ->> 'status' = 'used' and r ->> 'used_project' = 'LUMBERCHK2');
      msg := format('Expected 2 more logged (61.39 bd ft: 22.5 at 6/4 and 38.89 at 7/4; the one entered by mistake not counted), 1 reused (22.5 bd ft reclaimed), 1 thrown out (38.89), none more on the rack, and the percentage = reclaimed over logged; got %s logged (%s bd ft), %s reused (%s), %s lost (%s), %s on the rack, %s%%.',
                    (t1 ->> 'logged')::int - (t0 ->> 'logged')::int, a, (t1 ->> 'reused')::int - (t0 ->> 'reused')::int, b,
                    (t1 ->> 'lost')::int - (t0 ->> 'lost')::int, c, (t1 ->> 'rack')::int - (t0 ->> 'rack')::int, t1 ->> 'reclaimed_pct');
    exception when others then execute 'reset role'; ok := false; msg := 'Error: ' || sqlerrm;
    end;
    res := res || check_row(21, 'The extra-tops count: reclaimed (the board feet of the tables extra tops went into, over every top logged that year) first, then logged, reused, thrown out or lost, and on the rack', coalesce(ok, false), msg);

    -- 22: the Lumber tab (14 Dec): a floor login given it works the lumber page and keeps its departments
    begin
      if sup2 is null then raise exception 'No second supervisor with a department to try it with.'; end if;
      m := 0;
      begin perform set_lumber_tab((select email from auth.users where id = lum));     -- the Lumber login, refused for being it
      exception when others then if sqlerrm like '%is the Lumber login%' then m := m + 1; end if; end;
      begin perform set_lumber_tab((select email from auth.users where id = mgr));     -- a manager, refused for being one
      exception when others then if sqlerrm like '%is a manager%' then m := m + 1; end if; end;
      select to_jsonb(departments) into tb_depts from profiles where id = sup2;
      perform set_lumber_tab((select email from auth.users where id = sup2));
      perform set_config('request.jwt.claims', json_build_object('sub', sup2, 'role', 'authenticated')::text, true);
      execute 'set local role authenticated';
      tb_shows := lumber_tab_shows(); tb_lumber := am_lumber();
      n := jsonb_array_length(lumber_data() -> 'queue');
      tb_rack := lumber_rack_save(gen_random_uuid(), jsonb_build_object('puller_id', v_puller, 'kind', 'added', 'item_id', it, 'len_in', 31, 'width_in', 1));
      execute 'reset role';
      update lumber_switches set is_on = false where key = 'inventory';
      execute 'set local role authenticated'; tb_off := not lumber_tab_shows(); execute 'reset role';
      update lumber_switches set is_on = true where key = 'inventory';
      perform set_lumber_tab((select email from auth.users where id = sup2), false);
      execute 'set local role authenticated';
      begin perform lumber_data(); tb_gone := false; exception when insufficient_privilege then tb_gone := true; end;
      execute 'reset role';
      perform set_config('request.jwt.claims', json_build_object('sub', lum, 'role', 'authenticated')::text, true);
      execute 'set local role authenticated'; tb_lum := lumber_tab_shows(); execute 'reset role';
      perform set_config('request.jwt.claims', json_build_object('sub', mgr, 'role', 'authenticated')::text, true);
      execute 'set local role authenticated'; tb_mgr := lumber_tab_shows(); execute 'reset role';
      ok := m = 2 and tb_shows and not tb_lumber and n >= 0 and coalesce((tb_rack ->> 'ok')::boolean, false) and tb_off and tb_gone and not tb_lum and tb_mgr
            and (select to_jsonb(departments) from profiles where id = sup2) = tb_depts;
      msg := format('Expected set_lumber_tab() to refuse the Lumber login and a manager (refused %s of 2); the floor login given the tab to see it (%s), not be sent away as the Lumber login (%s), read the page and add to the rack (%s), keep its departments (%s), lose the tab with the inventory switch off (%s) and be refused once it''s taken away (%s); the Lumber login not to get the tab (%s) and a manager to (%s).',
                    m, tb_shows, tb_lumber, tb_rack ->> 'ok', (select to_jsonb(departments) from profiles where id = sup2) = tb_depts, tb_off, tb_gone, tb_lum, tb_mgr);
    exception when others then execute 'reset role'; ok := false; msg := 'Error: ' || sqlerrm;
    end;
    res := res || check_row(22, 'The Lumber tab: a floor login given it (set_lumber_tab, SQL Editor only) works the lumber page inside the tablet app and keeps its own departments; managers have it; it shows while the inventory switch is on; the Lumber login goes to its own page instead', coalesce(ok, false), msg);

    raise exception 'undo' using errcode = 'P0099';
  exception
    when sqlstate 'P0099' then null;
    when others then res := res || check_row(23, 'The check ran to its end', false, 'Error: ' || sqlerrm);
  end;
  perform set_config('request.jwt.claims', '', true);
  return query select (x->>'step')::int, x->>'name', x->>'result', x->>'msg' from jsonb_array_elements(res) x;
end $$;
revoke all on function check_lumber() from public, anon, authenticated;

select * from check_lumber();
