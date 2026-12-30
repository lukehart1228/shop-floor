-- =====================================================================
-- inv_open_early.sql — open the month's inventory counts before the last
-- day of the month (30 Dec 2026)
-- HOW TO USE: paste this whole file into a NEW, empty query in the
-- Supabase SQL Editor and click Run. Run order 82. Safe to run twice.
-- Registers itself: one paste. The last result is the PASS/FAIL table.
-- Running it opens nothing by itself. To open the counts, run this line:
--     select open_inventory_early();
-- To take that back:  select open_inventory_early(false);
--
-- WHY (Luke, 30 Dec): the shop's last working day of 2026 is 30 December,
-- and the team wants to count that afternoon, not the first morning back.
-- The tablets' Inventory tab only came up on the calendar's last day.
--
-- WHAT IT DOES
--   inv_months.opens_on     the day that month's counts open, when it's
--                           earlier than its last day. Empty: the last day.
--   open_inventory_early()  opens the month being counted from today, up to
--                           10 days before its last day. That month only:
--                           the next one opens on its last day as always.
--   The tablets' lists, the send, and the office's Department counts go by
--   that day. Everything else is as before: which lists are due, who may
--   send, the roll-over, and closing, which still waits for the calendar's
--   last day so a late delivery slip can go in. Needs you says a month is
--   ready to close only from that day.
-- Replaces v_inv_status, v_inv_tablet_lists, v_inv_needs and
-- send_inventory_count() from inventory.sql (which already stops).
-- No page changes. No count, price or month is changed by this file.
-- =====================================================================

do $$ begin
  if to_regprocedure('public.sql_file_register(text,numeric,text,text,text[])') is not null then
    perform sql_file_register('inv_open_early.sql', 82, 'open_inventory_early', 'check_inv_open_early', '{inventory.sql}');
  end if;
  if to_regprocedure('public.sql_file_start(text,text[])') is not null then perform sql_file_start('inv_open_early.sql', '{inventory.sql}'); end if;
end $$;

do $$ begin
  if to_regclass('public.v_inv_tablet_lists') is null or to_regprocedure('public.check_row(integer,text,boolean,text)') is null then
    raise exception 'Run inventory.sql and the files after it first. This file builds on them.';
  end if;
end $$;

-- ---------------------------------------------------------------------
-- 1. The day a month's counts open
-- ---------------------------------------------------------------------
alter table inv_months add column if not exists opens_on date;

create or replace function inv_opens_on(p_month date) returns date
language sql stable security definer set search_path = public as $$
  select least(p_month, (select opens_on from inv_months where month_end = p_month))     -- least() skips an empty one
$$;
revoke all on function inv_opens_on(date) from public, anon;
grant execute on function inv_opens_on(date) to authenticated;

create or replace function open_inventory_early(p_on boolean default true) returns text
language plpgsql security definer set search_path = public as $$
declare v inv_months; v_lists text; v_name text;
begin
  perform inv_office_only('open the counts early');
  v := inv_open_month_row();
  v_name := to_char(v.month_end, 'FMMonth');
  if not coalesce(p_on, true) then
    update inv_months set opens_on = null where month_end = v.month_end;
    return format('%s''s counts open on %s again. Any count already sent is kept.', v_name, to_char(v.month_end, 'FMDay FMMonth FMDD'));
  end if;
  if local_today() >= v.month_end then
    return format('Nothing to open early: the month being counted is %s, and its counts are already open. To count a later month, close %s on the Inventory page first, then run this line again.',
                  to_char(v.month_end, 'FMMonth YYYY'), v_name);
  end if;
  if local_today() < v.month_end - 10 then
    raise exception 'The month being counted is %, which ends %. Counts can open at most 10 days early.', to_char(v.month_end, 'FMMonth YYYY'), to_char(v.month_end, 'FMMonth FMDD');
  end if;
  update inv_months set opens_on = least(coalesce(opens_on, local_today()), local_today()) where month_end = v.month_end;
  select string_agg(l.name || ' (' || coalesce(d.name, l.department) || ')', ', ' order by l.sort_order) into v_lists
    from inv_lists l left join departments d on d.key = l.department
   where l.department is not null and inv_list_due(l.key, v.month_end);
  return format('%s''s counts are open on the tablets now: %s. They stay open until you close %s, which can be done from %s.',
                to_char(v.month_end, 'FMMonth YYYY'), v_lists, v_name, to_char(v.month_end, 'FMDay FMMonth FMDD'));
end $$;
revoke all on function open_inventory_early(boolean) from public, anon;
grant execute on function open_inventory_early(boolean) to authenticated;      -- it asks who's asking: managers only

-- ---------------------------------------------------------------------
-- 2. inventory.sql's three views and the send, going by that day
-- ---------------------------------------------------------------------
create or replace view v_inv_status with (security_invoker = true) as
with m as (select inv_current_month() as month_end)
select m.month_end, l.key as list_key, l.name, l.department, d.name as department_name, l.every_months,
       inv_list_due(l.key, m.month_end) as due,
       case when l.key = 'lumber' then mo.lumber_done_at is not null else (inv_sent(l.key, m.month_end)).id is not null end as done,
       case when l.key = 'lumber' then mo.lumber_done_at else (inv_sent(l.key, m.month_end)).sent_at end as done_at,
       case when l.key = 'lumber' then mo.lumber_done_by else (inv_sent(l.key, m.month_end)).sent_by_name end as done_by,
       coalesce(mo.status, 'open') as month_status, mo.rollover_done_at, mo.rollover_done_by, mo.closed_at, mo.closed_by_name,
       (local_today() >= inv_opens_on(m.month_end)) as count_day_reached
  from inv_lists l
  cross join m
  left join departments d on d.key = l.department
  left join inv_months mo on mo.month_end = m.month_end
 where office_ok();
revoke all on v_inv_status from anon;
grant select on v_inv_status to authenticated;

create or replace view v_inv_tablet_lists with (security_invoker = true) as
with m as (select inv_current_month() as month_end)
select m.month_end, l.key as list_key, l.name, l.department, l.every_months,
       (local_today() >= inv_opens_on(m.month_end) and inv_list_due(l.key, m.month_end)) as open_now,
       s.sent_at, s.sent_by_name, s.items as sent_items
  from inv_lists l
  cross join m
  left join lateral (select * from inv_sent(l.key, m.month_end)) s on true
 where l.department is not null and owns_dept(l.department) and not am_test();
revoke all on v_inv_tablet_lists from anon;
grant select on v_inv_tablet_lists to authenticated;

create or replace view v_inv_needs with (security_invoker = true) as
select 'late' as kind, s.month_end, s.list_key, s.name,
       format('%s count for %s isn''t in yet%s', s.name, to_char(s.month_end, 'FMMonth'),
              case when s.department_name is not null then ' — ' || s.department_name || '''s tablet' else ' — Lumber count on the Inventory page' end) as text
  from v_inv_status s
 where s.due and not s.done and local_today() >= s.month_end + 2 and s.month_status = 'open'
union all
select 'setup', p.month_end, null, null,
       format('%s sheet%s need%s a stock size or species match before %s can close', count(*), case when count(*) = 1 then '' else 's' end,
              case when count(*) = 1 then 's' else '' end, to_char(p.month_end, 'FMMonth'))
  from v_inv_pool p where p.problem is not null and not p.rolled and local_today() >= p.month_end
 group by p.month_end
union all
select 'close', s.month_end, null, null, format('Every %s count is in — close the month on the Inventory page', to_char(s.month_end, 'FMMonth'))
  from (select month_end, bool_and(done or not due) as all_in, max(month_status) as st, bool_or(count_day_reached) as reached from v_inv_status group by month_end) s
 where s.all_in and s.st = 'open' and s.reached and local_today() >= s.month_end;
revoke all on v_inv_needs from anon;
grant select on v_inv_needs to authenticated;

create or replace function send_inventory_count(p_list text, p_counts jsonb, p_client_id uuid default null) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_list inv_lists; v_month inv_months; v_prev inv_sends; v_id bigint; e jsonb; it inv_items;
  v_qty numeric; v_st int; v_lo numeric; n int := 0;
begin
  if p_client_id is not null and exists (select 1 from inv_sends where client_id = p_client_id) then
    return jsonb_build_object('ok', true, 'already', true, 'summary', 'Already sent.');
  end if;
  if my_role() is null and not office_ok() then raise exception 'Sign in first.' using errcode = 'insufficient_privilege'; end if;
  select * into v_list from inv_lists where key = p_list;
  if v_list.key is null then raise exception '"%" is not a count list.', p_list; end if;
  if v_list.department is null then raise exception 'The % count is entered on the office Inventory page.', v_list.name; end if;
  if not (office_ok() or owns_dept(v_list.department)) then
    raise exception 'This login can''t send the % count.', v_list.name using errcode = 'insufficient_privilege';
  end if;
  if am_test() then
    raise exception 'Test logins can''t send inventory counts — there are no practice counts.' using errcode = 'insufficient_privilege';
  end if;
  v_month := inv_open_month_row();
  if not inv_list_due(p_list, v_month.month_end) then
    raise exception 'The % count isn''t due in %. It''s counted every three months.', v_list.name, to_char(v_month.month_end, 'FMMonth');
  end if;
  if local_today() < inv_opens_on(v_month.month_end) and not office_ok() then
    raise exception 'The % count opens on %.', v_list.name, to_char(v_month.month_end, 'FMDay FMMonth FMDD');
  end if;
  v_prev := inv_sent(p_list, v_month.month_end);
  if v_prev.id is not null then
    raise exception 'The % count was already sent by % at %. Press "Change the count" first.', v_list.name, v_prev.sent_by_name,
      to_char(v_prev.sent_at at time zone 'America/Indiana/Indianapolis', 'FMHH12:MI AM');
  end if;
  if p_counts is null or jsonb_typeof(p_counts) <> 'array' then raise exception 'No counts were sent.'; end if;

  for e in select * from jsonb_array_elements(p_counts) loop
    select * into it from inv_items where id = (e->>'item_id')::uuid;
    if it.id is null or it.list_key <> p_list then raise exception 'An item in the count isn''t on the % list. Reload and try again.', v_list.name; end if;
    if it.std_length_ft is not null and (e ? 'sticks' or e ? 'loose_ft') then
      v_st := nullif(e->>'sticks', '')::int; v_lo := nullif(e->>'loose_ft', '')::numeric;
      if coalesce(v_st, 0) < 0 or coalesce(v_lo, 0) < 0 then raise exception '% can''t be less than 0.', it.name; end if;
      v_qty := coalesce(v_st, 0) * it.std_length_ft + coalesce(v_lo, 0);
    else
      v_st := null; v_lo := null; v_qty := nullif(e->>'qty', '')::numeric;
      if coalesce(v_qty, 0) < 0 then raise exception '% can''t be less than 0.', it.name; end if;
    end if;
    insert into inv_counts (month_end, item_id, qty, sticks, loose_ft, counted_by, counted_by_name)
    values (v_month.month_end, it.id, coalesce(v_qty, 0), v_st, v_lo, auth.uid(), my_name())
    on conflict (month_end, item_id) do update set qty = excluded.qty, sticks = excluded.sticks, loose_ft = excluded.loose_ft,
      counted_by = excluded.counted_by, counted_by_name = excluded.counted_by_name, counted_at = now();
    n := n + 1;
  end loop;
  -- anything on the list that wasn't sent counts as 0
  insert into inv_counts (month_end, item_id, qty, counted_by, counted_by_name)
  select v_month.month_end, i.id, 0, auth.uid(), my_name() from inv_items i
   where i.list_key = p_list and not i.retired
     and not exists (select 1 from jsonb_array_elements(p_counts) x where (x->>'item_id')::uuid = i.id)
  on conflict (month_end, item_id) do update set qty = 0, sticks = null, loose_ft = null,
    counted_by = excluded.counted_by, counted_by_name = excluded.counted_by_name, counted_at = now();

  insert into inv_sends (month_end, list_key, client_id, sent_by, sent_by_name, items)
  values (v_month.month_end, p_list, p_client_id, auth.uid(), my_name(), n) returning id into v_id;
  return jsonb_build_object('ok', true, 'id', v_id, 'summary', format('%s count sent — %s item%s.', v_list.name, n, case when n = 1 then '' else 's' end));
exception when unique_violation then
  if p_client_id is not null and exists (select 1 from inv_sends where client_id = p_client_id) then
    return jsonb_build_object('ok', true, 'already', true, 'summary', 'Already sent.');
  end if;
  raise;
end $$;
revoke all on function send_inventory_count(text, jsonb, uuid) from public, anon;
grant execute on function send_inventory_count(text, jsonb, uuid) to authenticated;

-- ---------------------------------------------------------------------
-- 3. The check. It makes its own month, far off, and undoes everything.
-- ---------------------------------------------------------------------
create or replace function check_inv_open_early()
returns table (step int, name text, result text, what_to_do text)
language plpgsql set search_path = public as $$
declare
  res jsonb := '[]'; msg text; ok boolean; mgr uuid; sup uuid; n int; b boolean; v jsonb; t text;
  far constant date := '2099-01-31';
begin
  select id into mgr from profiles where role in ('manager', 'admin') and active and not is_test limit 1;
  select id into sup from profiles where role = 'supervisor' and active and not is_test and 'metal' = any (departments) limit 1;
  if mgr is null or sup is null then
    res := res || check_row(1, 'A manager and a Metal supervisor to try it with', false, 'No such login was found. Bring this line to Claude in a chat.');
    return query select (x->>'step')::int, x->>'name', x->>'result', x->>'msg' from jsonb_array_elements(res) x;
    return;
  end if;

  begin    -- everything below is undone at the end, whatever happens
    update inv_months set status = 'closed' where status = 'open';
    insert into inv_months (month_end) values (far);

    -- 1: as always, not before the last day
    perform set_config('request.jwt.claims', json_build_object('sub', sup, 'role', 'authenticated')::text, true);
    begin
      execute 'set local role authenticated';
      select open_now into b from v_inv_tablet_lists where list_key = 'metal';
      begin v := send_inventory_count('metal', '[]', null); t := 'sent'; exception when others then t := sqlerrm; end;
      execute 'reset role';
      ok := b is false and t like 'The Metal count opens on%'; msg := format('On the tablet: %s. Sending: %s', b, t);
    exception when others then execute 'reset role'; ok := false; msg := 'Error: ' || sqlerrm; end;
    res := res || check_row(1, 'A month not opened early still opens on its last day', coalesce(ok, false), msg);

    -- 2: who may open it, and how early
    begin
      execute 'set local role authenticated';
      begin t := open_inventory_early(); n := 0; exception when insufficient_privilege then n := 1; end;
      execute 'reset role';
      perform set_config('request.jwt.claims', json_build_object('sub', mgr, 'role', 'authenticated')::text, true);
      execute 'set local role authenticated';
      begin t := open_inventory_early(); exception when others then t := sqlerrm; end;
      execute 'reset role';
      ok := n = 1 and t like '%at most 10 days early%'; msg := format('A supervisor refused: %s. Years early: %s', n, t);
    exception when others then execute 'reset role'; ok := false; msg := 'Error: ' || sqlerrm; end;
    res := res || check_row(2, 'Only a manager can open the counts early, and at most 10 days early', coalesce(ok, false), msg);

    -- 3: opened early, the tablet has it and can send it
    update inv_months set opens_on = local_today() where month_end = far;
    perform set_config('request.jwt.claims', json_build_object('sub', sup, 'role', 'authenticated')::text, true);
    begin
      execute 'set local role authenticated';
      select open_now into b from v_inv_tablet_lists where list_key = 'metal';
      v := send_inventory_count('metal', '[]', null);
      select count(*) into n from v_inv_tablet_lists where list_key = 'metal' and sent_at is not null;
      execute 'reset role';
      ok := b and n = 1 and (v ->> 'ok')::boolean; msg := format('On the tablet: %s; shows as sent: %s.', b, n);
    exception when others then execute 'reset role'; ok := false; msg := 'Error: ' || sqlerrm; end;
    res := res || check_row(3, 'Opened early, a department''s list is on its tablet and can be sent', coalesce(ok, false), msg);

    -- 4: the office sees it open; closing still waits for the calendar
    perform set_config('request.jwt.claims', json_build_object('sub', mgr, 'role', 'authenticated')::text, true);
    begin
      execute 'set local role authenticated';
      select bool_and(count_day_reached) into b from v_inv_status;
      begin v := close_inventory_month(); t := 'closed'; exception when others then t := sqlerrm; end;
      select count(*) into n from v_inv_needs where month_end = far;
      execute 'reset role';
      ok := b and t like '%can''t close before its last day%' and n = 0; msg := format('Open in the office: %s. Closing: %s. Needs you lines: %s.', b, t, n);
    exception when others then execute 'reset role'; ok := false; msg := 'Error: ' || sqlerrm; end;
    res := res || check_row(4, 'The office shows the lists open; closing the month still waits for its last day', coalesce(ok, false), msg);

    -- 5: that month only
    update inv_months set status = 'closed' where month_end = far;
    ok := inv_opens_on(inv_current_month()) = '2099-02-28'::date;
    res := res || check_row(5, 'The next month opens on its own last day', coalesce(ok, false), format('It opens on %s.', inv_opens_on(inv_current_month())));

    raise exception 'undo' using errcode = 'P0099';
  exception
    when sqlstate 'P0099' then null;
    when others then res := res || check_row(9, 'The check ran to its end', false, 'Error: ' || sqlerrm);
  end;
  perform set_config('request.jwt.claims', '', true);
  return query select (x->>'step')::int, x->>'name', x->>'result', x->>'msg' from jsonb_array_elements(res) x;
end $$;
revoke all on function check_inv_open_early() from public, anon, authenticated;

select * from check_inv_open_early();
