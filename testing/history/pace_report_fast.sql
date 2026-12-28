-- NOT TO PASTE AS IT IS. A faster pace_report() (the office's Data page), found 25 Dec 2026 while building the new look, kept here
-- for the build that turns it into a proper SQL file: the guard line (testing/README.md section 5), a run order, its own check.
-- It was written over the copy in metal_cut.sql as live had it on 22 Dec (commit df47163). First compare it with the newest file that
-- defines pace_report(): python3 base/overlaps.py lists them.
-- Checked in one transaction on a made-up shop with three months of counts: the same JSON, about 1 second in place of 60 to 94.
-- pace_report(), the Data page's one question to the database: the same answer, with each list read once.
-- Before, every line of the report read the whole list again for every department (about 25 readings of v_pace_times and
-- v_ready_to_work each), so it slowed down with every week of counts. Nothing else is changed: same checks, same names, same JSON.
create or replace function public.pace_report(p_weeks int default 4)
returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare
  v_this   date := pace_week(now());
  v_from   date;
  v_since  timestamptz;
  v_first  date;
  v_used   int;
  v_fb     boolean := to_regclass('public.v_finish_by_days') is not null;
  v_fbdays jsonb := '{}';
  v_depts  jsonb;
begin
  if not office_ok() then
    raise exception 'Only a manager can see pace.' using errcode = 'insufficient_privilege';
  end if;
  if p_weeks is null or p_weeks < 1 or p_weeks > 26 then
    raise exception 'Weeks must be from 1 to 26.';
  end if;
  v_from := v_this - 7 * p_weeks;
  v_since := v_from::timestamp at time zone 'America/Indiana/Indianapolis';

  -- weeks with tablet counts to go on: not before the first week anything was counted
  select min(week_start) into v_first from v_pace_done;
  v_used := case when v_first is null then 0 else least(p_weeks, greatest((v_this - greatest(v_first, v_from)) / 7, 0)) end;

  if v_fb then
    execute 'select coalesce(jsonb_object_agg(department, days), ''{}'') from v_finish_by_days' into v_fbdays;
  end if;

  with
    done  as materialized (select department, week_start, main, extra from v_pace_done where week_start >= v_this - greatest(56, 7 * p_weeks)),
    units as materialized (select * from v_pace_units),
    ready as materialized (select r.department, r.sheet_id, r.ready, u.main_each, u.extra_each from v_ready_to_work r
                             join units u on u.sheet_id = r.sheet_id and u.department = r.department where u.is_active and u.is_current),
    times as materialized (select * from v_pace_times),
    back  as materialized (select * from v_pace_backlog),
    weekly as materialized (select department, week_start, sum(main) as main, sum(extra) as extra from done group by 1, 2)
  select coalesce(jsonb_agg(jsonb_build_object(
      'key', d.key,
      'name', d.name,
      'measure', case when d.key in ('metal_cut', 'metal', 'full_custom', 'metal_paint') then 'pieces' else 'sqft' end,
      'extra_label', case when d.key in ('sanding', 'finishing') then 'cabinets'
                          when d.key = 'assembly_qc' then 'pieces without a top' end,
      'schedule', to_jsonb(s.days),
      'schedule_set_by', s.set_by_name,
      'schedule_set_at', s.set_at,
      'schedule_changes', s.changes,
      'pace', p.pace,
      'pace_extra', p.pace_x,
      'this_week', (select round(coalesce(sum(main), 0), 1) from weekly where department = d.key and week_start = v_this),
      'this_week_extra', (select coalesce(sum(extra), 0) from weekly where department = d.key and week_start = v_this),
      'weekly', (select jsonb_agg(jsonb_build_object('week', g.wkt::date, 'main', round(coalesce(x.main, 0), 1), 'extra', coalesce(x.extra, 0)) order by g.wkt)
                   from generate_series(v_this - 56, v_this, interval '7 days') g(wkt)
                   left join weekly x on x.department = d.key and x.week_start = g.wkt::date),
      'ready', (select round(coalesce(sum(r.ready * r.main_each), 0), 1) from ready r where r.department = d.key),
      'ready_extra', (select coalesce(sum(r.ready * r.extra_each), 0) from ready r where r.department = d.key),
      'ready_sheets', (select count(*) from ready r where r.department = d.key and r.ready > 0),
      'backlog', (select round(coalesce(sum(left_main), 0), 1) from back where department = d.key),
      'backlog_extra', (select coalesce(sum(left_extra), 0) from back where department = d.key),
      'no_size_sheets', (select count(*) from units u where u.department = d.key and u.is_active and u.is_current and u.no_size and u.qty_done < u.qty_required),
      'wait_days', (select pace_wmedian(array_agg(wait_days), array_agg(weight)) from times where department = d.key and wait_days is not null and first_at >= v_since),
      'wait_sheets', (select count(*) from times where department = d.key and wait_days is not null and first_at >= v_since),
      'work_days', (select pace_wmedian(array_agg(work_days), array_agg(weight)) from times where department = d.key and work_days is not null and done_at >= v_since),
      'work_sheets', (select count(*) from times where department = d.key and work_days is not null and done_at >= v_since),
      'waiting', coalesce((select jsonb_agg(x order by x->>'ready_at') from (
                   select jsonb_build_object('job_id', t.job_id, 'project_id', t.project_id, 'sheet_number', t.sheet_number,
                            'item_code', t.item_code, 'ready_at', t.ready_at,
                            'main', round(r.ready * t.main_each, 1), 'extra', r.ready * t.extra_each,
                            'ready_days', pace_workdays(t.ready_at, now(), t.schedule)) as x
                     from times t join ready r on r.sheet_id = t.sheet_id and r.department = t.department
                    where t.department = d.key and t.is_active and t.is_current and r.ready > 0 and t.qty_done = 0 and t.ready_at is not null
                    order by t.ready_at limit 5) q), '[]'),
      'late', case when not v_fb or coalesce(p.pace, 0) <= 0 or not (v_fbdays ? d.key) then '[]'::jsonb else
                coalesce((select jsonb_agg(x order by x->>'finish_by') from (
                   select jsonb_build_object('job_id', b.job_id, 'project_id', b.project_id,
                            'finish_by', b.delivery_date - (v_fbdays->>d.key)::int,
                            'clears_on', pace_clears_on(b.ahead_main, p.pace),
                            'left_extra', b.left_extra) as x
                     from back b
                    where b.department = d.key and b.delivery_date is not null
                      and pace_clears_on(b.ahead_main, p.pace) > b.delivery_date - (v_fbdays->>d.key)::int) q), '[]') end
    ) order by d.sort_order), '[]')
    into v_depts
    from departments d
    left join v_pace_schedules s on s.department = d.key
    cross join lateral (select case when v_used > 0 then round(coalesce(sum(w.main), 0) / v_used, 1) end as pace,
                               case when v_used > 0 then round(coalesce(sum(w.extra), 0)::numeric / v_used, 1) end as pace_x
                          from weekly w where w.department = d.key and w.week_start >= v_this - 7 * v_used and w.week_start < v_this) p
   where not d.log_only;

  return jsonb_build_object(
    'today', local_today(),
    'this_week', v_this,
    'weeks', p_weeks,
    'weeks_used', v_used,
    'first_week', v_first,
    'finish_by_ready', v_fb,
    'departments', v_depts);
end;
$$;
