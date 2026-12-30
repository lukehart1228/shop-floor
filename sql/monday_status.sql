-- =====================================================================
-- monday_status.sql — the floor's department statuses, sent to Monday once approved (21 Dec 2026)
-- HOW TO USE: paste this whole file into a NEW, empty query in the
-- Supabase SQL Editor and click Run. Run order 75. Safe to run twice.
-- Registers itself: one paste, no need to run install_log.sql after it.
-- The last result is the PASS/FAIL table: every row should say PASS.
--
-- WHAT IT DOES (design: the Monday statuses tab)
-- Works out what each job In Production should say in four of Monday's
-- columns (Wood, Metal, Full Custom and Assembly/QC Status) from the
-- counts on the tablets, and lists every one that differs for the office
-- to approve on Operations. An approved change goes to Monday within
-- five minutes. This is the only thing in the app that writes to Monday.
--
-- The rules that keep it safe:
--   * A fixed list of what may ever be written (monday_status_allowed()).
--     Assembly/QC's Done and Fixing QC Issues are not on it: Done sets off
--     Monday's own automation, which moves Phase to Delivery (the job leaves
--     the floor), marks the rest Done and messages Julia; Fixing QC Issues
--     makes a task. Nor is Metal's Ready for cut: that is Luke's word that
--     the cut sheets are ready, and it hands the job to Metal-Cut. The table
--     itself refuses a row for anything not on the list.
--   * Just before writing it reads Monday again. If someone changed the
--     status since, nothing is written and it is asked again.
--   * Only a job still In Production, only on the Orders board.
--   * The test database never sends: an approved change is marked as what
--     it would have sent.
--   * No login reaches Monday. A page only marks a change approved; the
--     timer, running as the database's owner, sends it (R-14).
--   * Nothing is deleted: every change asked, sent, left alone or
--     overtaken is kept, with who decided.
-- The switch, from the SQL Editor (on for test, off for live to start):
--     select monday_status_switch('approve');  -- each change waits for a manager
--     select monday_status_switch('auto');     -- the plain steps forward go by themselves
--     select monday_status_switch('off');
-- In 'auto' these still wait for a manager: a step back, a status someone
-- changed in Monday by hand, and No Metal.
--   * Each of the four statuses keeps to its own column (29 Dec, R-37): one
--     pointed at Assembly/QC's, Handed Off's, Phase's or another status's
--     column is never asked about and never sent, Operations says so, and
--     select set_monday_column() refuses to point one there.
-- Replaces nothing. Reads the counts, sends and Arrow items; changes none.
-- Needs which_database.sql, metal_cut.sql. Ends with check_monday_status().
-- =====================================================================

do $$ begin
  if to_regprocedure('public.sql_file_register(text,numeric,text,text,text[])') is not null then
    perform sql_file_register('monday_status.sql', 75, 'monday_status_run', 'check_monday_status', '{}');
  end if;
  if to_regprocedure('public.sql_file_start(text,text[])') is not null then perform sql_file_start('monday_status.sql', '{}'); end if;
end $$;

do $$ begin
  if to_regprocedure('public.monday_request(text,text)') is null or to_regprocedure('public.which_database()') is null
     or to_regprocedure('public.metal_cut_on()') is null or to_regprocedure('public.has_profile()') is null then
    raise exception 'Run the earlier files first (up to metal_cut.sql). This file builds on them.';
  end if;
end $$;


-- ---------------------------------------------------------------------
-- 1. What may be written, and in what order the labels come
-- ---------------------------------------------------------------------
create or replace function monday_status_allowed(p_key text, p_label text) returns boolean
language sql immutable set search_path = public as $$
  select coalesce(case p_key
    when 'wood'        then p_label in ('Milling', 'CNC', 'Sanding', 'Finishing', 'Done')
    when 'metal'       then p_label in ('No Metal', 'Welding', 'At Paint', 'At Powdercoat', 'Done')
    when 'full_custom' then p_label in ('Ready to be started', 'Working on it', 'Finishing', 'Done')
    when 'assembly_qc' then p_label in ('Ready to be started', 'Working on it')        -- never Done, never Fixing QC Issues
  end, false);
$$;

-- how far along a label is; null for one the app doesn't know. At Paint and At Powdercoat are side by side.
create or replace function monday_status_rank(p_key text, p_label text) returns int
language sql immutable set search_path = public as $$
  select case p_key || ':' || lower(coalesce(nullif(btrim(p_label), ''), 'not ready'))
    when 'wood:not ready' then 0 when 'wood:milling' then 1 when 'wood:cnc' then 2 when 'wood:sanding' then 3 when 'wood:finishing' then 4 when 'wood:done' then 5
    when 'metal:not ready' then 0 when 'metal:work order received' then 1 when 'metal:ready for cut' then 2 when 'metal:welding' then 3
    when 'metal:at paint' then 4 when 'metal:at powdercoat' then 4 when 'metal:done' then 5
    when 'full_custom:not ready' then 0 when 'full_custom:ready to be started' then 1 when 'full_custom:working on it' then 2
    when 'full_custom:finishing' then 3 when 'full_custom:done' then 4
    when 'assembly_qc:not ready' then 0 when 'assembly_qc:ready to be started' then 1 when 'assembly_qc:working on it' then 2
  end;
$$;

-- Whose column an id is, if it isn't p_key's to use; null when it's fine (29 Dec, R-37). The Orders board's six are known by their ids
-- (read off the board 29 Dec), so two statuses swapped, or Assembly/QC not set at all, is caught too, not only two on the same column.
-- A column deleted and made again in Monday has a new id: setup_monday_columns() finds it by its title as before.
create or replace function monday_status_column_owner(p_key text, p_column_id text) returns text
language sql stable security definer set search_path = public as $$
  select coalesce(
    (select b.what from (values ('phase', 'Phase', 'color_mkwqppkb'), ('handed_off', 'Handed Off', 'color_mkvy4cw1'), ('wood', 'Wood Status', 'color_mkxk9za2'),
                                ('metal', 'Metal Status', 'color_mkvyy10r'), ('full_custom', 'Full Custom Status', 'color_mkvyr1dj'),
                                ('assembly_qc', 'Assembly/QC Status', 'color_mkvyd9kh')) b(key, what, id)
      where b.id = btrim(p_column_id) and b.key <> p_key),
    (select mc.what from monday_columns mc where mc.key <> p_key and mc.column_id = btrim(p_column_id) order by mc.sort_order limit 1));
$$;

-- What's wrong with where a status is pointed, in words; null when nothing is.
create or replace function monday_status_column_problem(p_key text) returns text
language sql stable security definer set search_path = public as $$
  select format('%s is pointed at the %s column in Monday', mc.what, monday_status_column_owner(mc.key, mc.column_id))
    from monday_columns mc where mc.key = p_key and monday_status_column_owner(mc.key, mc.column_id) is not null;
$$;

-- select set_monday_column() (office.sql) refuses such a slip as it's typed. setup_monday_columns() goes by the titles and isn't held up.
create or replace function monday_status_column_guard() returns trigger
language plpgsql security definer set search_path = public as $$
declare v_owner text;
begin
  if new.found_by = 'by hand' and new.column_id is distinct from old.column_id then
    v_owner := monday_status_column_owner(new.key, new.column_id);
    if v_owner is not null then
      raise exception 'Nothing was changed. % is the % column in Monday, so % can''t use it.', new.column_id, v_owner, new.what
        using hint = 'Check the column id. If the other status is the one set wrong, put that one right first.';
    end if;
  end if;
  return new;
end;
$$;
drop trigger if exists monday_status_own_column on monday_columns;
create trigger monday_status_own_column before update on monday_columns for each row execute function monday_status_column_guard();
revoke all on function monday_status_column_owner(text, text), monday_status_column_problem(text), monday_status_column_guard() from public, anon, authenticated;


-- ---------------------------------------------------------------------
-- 2. What's kept
-- ---------------------------------------------------------------------
create table if not exists monday_status_state (
  id          boolean primary key default true check (id),
  mode        text not null check (mode in ('off', 'approve', 'auto')),
  set_by_name text not null,
  set_at      timestamptz not null default now(),
  last_run_at timestamptz,
  last_run    text
);
insert into monday_status_state (id, mode, set_by_name)
values (true, case when which_database() = 'test' then 'approve' else 'off' end, 'Starting value')
on conflict (id) do nothing;

create table if not exists monday_status_changes (
  id              uuid primary key default gen_random_uuid(),
  job_id          uuid not null references jobs(id),
  project_id      text not null,
  column_key      text not null references monday_columns(key),
  from_label      text,                                    -- what Monday said when it was worked out; null = empty
  to_label        text not null,
  kind            text not null check (kind in ('forward', 'look', 'no_metal')),   -- look: always a person's call
  note            text,                                    -- why a person should look
  why             text not null,                           -- the counts behind it
  state           text not null default 'waiting' check (state in
                    ('waiting', 'approved', 'failed',      -- open: asked · on its way · couldn't be sent
                     'sent', 'tried',                      -- in Monday · (test) what it would have sent
                     'left', 'changed', 'cleared')),       -- left as Monday has it · changed in Monday meanwhile · no longer needed
  proposed_at     timestamptz not null default now(),
  decided_by      uuid references profiles(id),
  decided_by_name text,
  decided_at      timestamptz,
  tries           int not null default 0,
  last_error      text,
  found_label     text,                                    -- what Monday said just before writing
  finished_at     timestamptz,
  constraint monday_status_only_allowed check (monday_status_allowed(column_key, to_label))
);
create unique index if not exists monday_status_one_open on monday_status_changes (job_id, column_key) where state in ('waiting', 'approved', 'failed');
create index if not exists monday_status_recent on monday_status_changes (finished_at desc);

alter table monday_status_state   enable row level security;
alter table monday_status_changes enable row level security;
drop policy if exists read_monday_status_state on monday_status_state;
create policy read_monday_status_state on monday_status_state for select to authenticated using (is_manager());
drop policy if exists read_monday_status_changes on monday_status_changes;
create policy read_monday_status_changes on monday_status_changes for select to authenticated using (is_manager());
drop policy if exists profile_first on monday_status_state;
create policy profile_first on monday_status_state as restrictive for select to authenticated using ((select has_profile()));
drop policy if exists profile_first on monday_status_changes;
create policy profile_first on monday_status_changes as restrictive for select to authenticated using ((select has_profile()));
revoke all on monday_status_state, monday_status_changes from anon;
revoke insert, update, delete, truncate on monday_status_state, monday_status_changes from authenticated;
grant select on monday_status_state, monday_status_changes to authenticated;


-- ---------------------------------------------------------------------
-- 3. What each job should say, from the floor's counts
--
-- Real jobs In Production with a work order. Nothing is said for a column
-- the floor hasn't started, except Full Custom and Assembly/QC's Ready to
-- be started and a handed-off job with no metal on it (started = false).
-- Wood is the earliest stage with a piece left. A sheet Full Custom builds
-- belongs to Full Custom Status all the way through its finishing, never
-- to Wood Status.
-- ---------------------------------------------------------------------
create or replace function monday_status_sheets(p_n bigint) returns text
language sql immutable set search_path = public as $$ select p_n || case when p_n = 1 then ' sheet' else ' sheets' end; $$;

create or replace function monday_status_now()
returns table (job_id uuid, column_key text, label text, started boolean, why text)
language sql stable security definer set search_path = public as $$
  with j as (
    select jobs.id, coalesce(jobs.handed_off, false) as handed_off, w.id as wo
      from jobs join work_orders w on w.job_id = jobs.id and w.is_current
     where jobs.is_active and not jobs.is_test and jobs.monday_item_id is not null and jobs.phase = 'In Production'
  ),
  p as (
    select j.id as job_id, s.id as sheet_id, s.sheet_number, sp.department as dept, sp.qty_required as req, sp.qty_done as done,
           exists (select 1 from sheet_progress f where f.sheet_id = s.id and f.department = 'full_custom') as fc
      from j join sheets s on s.work_order_id = j.wo join sheet_progress sp on sp.sheet_id = s.id
  ),
  d as (   -- wood by department, Full Custom's sheets left out
    select p.job_id, p.dept, dp.name, dp.sort_order, sum(p.req)::int as req, sum(p.done)::int as done
      from p join departments dp on dp.key = p.dept
     where p.dept in ('milling', 'cnc', 'sanding', 'finishing') and not p.fc
     group by 1, 2, 3, 4
  ),
  wood as (
    select d.job_id, 'wood'::text as k,
           case (array_agg(d.dept order by d.sort_order) filter (where d.done < d.req))[1]
             when 'milling' then 'Milling' when 'cnc' then 'CNC' when 'sanding' then 'Sanding' when 'finishing' then 'Finishing' else 'Done' end as label,
           sum(d.done) > 0 as started,
           string_agg(format('%s %s of %s', d.name, d.done, d.req), ', ' order by d.sort_order) as why
      from d group by d.job_id
  ),
  c as (   -- Full Custom, and what's left to finish on its sheets
    select p.job_id, sum(p.req) filter (where p.dept = 'full_custom')::int as req, sum(p.done) filter (where p.dept = 'full_custom')::int as done,
           coalesce(sum(p.req - p.done) filter (where p.dept in ('sanding', 'finishing')), 0)::int as rest
      from p where p.fc group by p.job_id
  ),
  custom as (
    select c.job_id, 'full_custom'::text as k,
           case when c.done = 0 then 'Ready to be started' when c.done < c.req then 'Working on it' when c.rest > 0 then 'Finishing' else 'Done' end as label,
           c.done > 0 as started,
           format('Full Custom %s of %s', c.done, c.req) || case when c.done >= c.req and c.rest > 0 then ', its finishing not done' else '' end as why
      from c join j on j.id = c.job_id where c.done > 0 or j.handed_off
  ),
  ms as (   -- each metal sheet: still in the shop, at Arrow, at paint, or back
    select p.job_id, p.sheet_id, p.req, p.done, cut.done as cut,
           case when p.done < p.req then 'weld'
                when o.gone_powder then 'arrow'
                when o.gone_paint then 'paint'
                when o.waiting then 'weld'
                when r.route = 'paint' then case when coalesce(pt.done, 0) >= coalesce(pt.req, p.req) then 'back' else 'paint' end
                when r.route = 'before' or o.returned then 'back'
                else 'weld' end as at                                    -- welded, not sent anywhere yet
      from p
      left join p cut on cut.sheet_id = p.sheet_id and cut.dept = 'metal_cut'
      left join p pt  on pt.sheet_id  = p.sheet_id and pt.dept  = 'metal_paint'
      left join lateral (select x.route from current_send(p.sheet_id, 'metal') x) r on true
      left join lateral (
        select coalesce(bool_or(x.returned_on is null and not x.waiting and x.service = 'powdercoat'), false) as gone_powder,
               coalesce(bool_or(x.returned_on is null and not x.waiting and x.service = 'paint'), false)      as gone_paint,
               coalesce(bool_or(x.returned_on is null and x.waiting), false)                                  as waiting,
               coalesce(bool_or(x.returned_on is not null), false)                                            as returned
          from outside_jobs x where x.job_id = p.job_id and x.voided_at is null and p.sheet_number = any (x.sheet_numbers)) o on true
     where p.dept = 'metal'
  ),
  metal as (
    select ms.job_id, 'metal'::text as k,
           case when bool_or(ms.at = 'weld') then 'Welding' when bool_or(ms.at = 'arrow') then 'At Powdercoat'
                when bool_or(ms.at = 'paint') then 'At Paint' else 'Done' end as label,
           true as started,
           format('Metal %s of %s', sum(ms.done), sum(ms.req))
             || coalesce(', ' || nullif(concat_ws(', ',
                  case when count(*) filter (where ms.at = 'arrow') > 0 then format('%s at Arrow', monday_status_sheets(count(*) filter (where ms.at = 'arrow'))) end,
                  case when count(*) filter (where ms.at = 'paint') > 0 then format('%s at paint', monday_status_sheets(count(*) filter (where ms.at = 'paint'))) end,
                  case when count(*) filter (where ms.at = 'weld' and ms.done >= ms.req) > 0
                       then format('%s welded, not gone out yet', monday_status_sheets(count(*) filter (where ms.at = 'weld' and ms.done >= ms.req))) end), ''), '') as why
      from ms group by ms.job_id
    having sum(ms.done) > 0 or coalesce(sum(ms.cut), 0) > 0
  ),
  nometal as (
    select j.id as job_id, 'metal'::text as k, 'No Metal'::text as label, false as started, 'No sheet on the work order goes through Metal'::text as why
      from j where j.handed_off and exists (select 1 from p where p.job_id = j.id)
       and not exists (select 1 from p where p.job_id = j.id and p.dept in ('metal', 'metal_cut', 'metal_paint'))
  ),
  a as (
    select p.job_id, sum(p.req)::int as req, sum(p.done)::int as done,
           bool_or(exists (select 1 from qc_checks q where q.sheet_id = p.sheet_id and q.voided_at is null)) as checked
      from p where p.dept = 'assembly_qc' group by p.job_id
  ),
  rdy as (
    select v.job_id, sum(v.ready)::int as ready from v_ready_to_work v where v.department = 'assembly_qc' group by v.job_id
  ),
  asm as (
    select a.job_id, 'assembly_qc'::text as k,
           case when a.done > 0 or a.checked then 'Working on it' else 'Ready to be started' end as label,
           a.done > 0 or a.checked as started,
           format('Assembly / QC %s of %s', a.done, a.req) || case when coalesce(rdy.ready, 0) > 0 then format(', %s ready', rdy.ready) else '' end as why
      from a left join rdy on rdy.job_id = a.job_id where a.done > 0 or a.checked or coalesce(rdy.ready, 0) > 0
  )
  select * from wood where started
  union all select * from custom
  union all select * from metal
  union all select * from nometal
  union all select * from asm;
$$;

-- What differs from Monday, and whether it's a plain step forward or something a person should look at.
-- Monday's side is what the 15-minute sync last read (jobs.monday_stages); a column it hasn't read is left out.
create or replace function monday_status_wanted()
returns table (job_id uuid, project_id text, column_key text, from_label text, to_label text, kind text, note text, why text)
language sql stable security definer set search_path = public as $$
  with x as (
    select n.job_id, j.project_id, n.column_key, nullif(btrim(j.monday_stages ->> n.column_key), '') as said, n.label, n.started, n.why, mc.what,
           (select c.to_label from monday_status_changes c
             where c.job_id = n.job_id and c.column_key = n.column_key and c.state = 'sent'
             order by c.finished_at desc limit 1) as we_sent,
           exists (select 1 from monday_status_changes c                       -- changed there by hand while one waited, and still so
                    where c.job_id = n.job_id and c.column_key = n.column_key and c.state = 'changed'
                      and lower(coalesce(c.found_label, '')) = lower(coalesce(nullif(btrim(j.monday_stages ->> n.column_key), ''), ''))
                      and not exists (select 1 from monday_status_changes s where s.job_id = c.job_id and s.column_key = c.column_key
                                         and s.state = 'sent' and s.finished_at > c.finished_at)) as by_hand
      from monday_status_now() n
      join jobs j on j.id = n.job_id
      join monday_columns mc on mc.key = n.column_key and mc.column_id is not null
     where j.monday_stages ? n.column_key
       and mc.key in (select k.key from monday_columns k where monday_status_column_problem(k.key) is null)   -- one on the wrong column: monday_status_list() says so
       and monday_status_allowed(n.column_key, n.label)
       and (mc.labels = '[]'::jsonb or mc.labels ? n.label)              -- a label the board no longer has: monday_status_list() says so
  ),
  y as (
    select x.*, monday_status_rank(x.column_key, x.said) as r_said, monday_status_rank(x.column_key, x.label) as r_new
      from x
     where lower(coalesce(x.said, '')) <> lower(x.label)
       and not (x.column_key = 'assembly_qc' and lower(coalesce(x.said, '')) in ('done', 'fixing qc issues'))   -- a person's from here on
  )
  select y.job_id, y.project_id, y.column_key, y.said, y.label,
         case when y.label = 'No Metal' then 'no_metal'
              when y.r_said is null or y.r_new < y.r_said or y.by_hand or (y.we_sent is not null and lower(y.we_sent) <> lower(coalesce(y.said, ''))) then 'look'
              else 'forward' end,
         case when y.label = 'No Metal' then 'This also clears its Needs metal cut sheets reminder.'
              when y.we_sent is not null and lower(y.we_sent) <> lower(coalesce(y.said, '')) then format('Someone changed this in Monday after the app set it to %s.', y.we_sent)
              when y.r_said is null then format('The floor has counted on it, but Monday says %s.', y.said)
              when y.r_new < y.r_said then 'Monday is further along than the floor''s counts.'
              when y.by_hand then format('Someone changed this to %s in Monday while a change waited here.', coalesce(y.said, 'empty')) end,
         y.why
    from y
   where case when y.started then true else coalesce(y.r_said, 9) = 0 end;   -- nothing counted yet: only ever from Not ready
$$;


-- ---------------------------------------------------------------------
-- 4. The list: what's asked, kept in step with the floor and Monday
-- ---------------------------------------------------------------------
create or replace function monday_status_refresh() returns text
language plpgsql security definer set search_path = public as $$
declare v_mode text; v_want jsonb; n_new int; n_gone int; n_auto int := 0;
begin
  select mode into v_mode from monday_status_state where id;
  if coalesce(v_mode, 'off') = 'off' then return 'Off.'; end if;
  if not exists (select 1 from monday_sync_log where ok and run_at > now() - interval '60 minutes') then
    return 'Waiting: Monday hasn''t been read in the last hour, so nothing new is asked.';
  end if;
  select coalesce(jsonb_agg(to_jsonb(w)), '[]'::jsonb) into v_want from monday_status_wanted() w;

  -- open ones the floor or Monday has moved past
  update monday_status_changes c set state = 'cleared', finished_at = now()
   where c.state in ('waiting', 'approved', 'failed')
     and not exists (select 1 from jsonb_to_recordset(v_want) w(job_id uuid, column_key text, from_label text, to_label text)
                      where w.job_id = c.job_id and w.column_key = c.column_key and w.to_label = c.to_label and w.from_label is not distinct from c.from_label);
  get diagnostics n_gone = row_count;

  -- still right: keep the counts behind it current
  update monday_status_changes c set why = w.why, kind = w.kind, note = w.note
    from jsonb_to_recordset(v_want) w(job_id uuid, column_key text, to_label text, kind text, note text, why text)
   where c.state in ('waiting', 'failed') and w.job_id = c.job_id and w.column_key = c.column_key and w.to_label = c.to_label
     and (c.why, c.kind, coalesce(c.note, '')) is distinct from (w.why, w.kind, coalesce(w.note, ''));

  -- new ones; the same change left alone (or, on test, tried) isn't asked again unless something was sent since
  insert into monday_status_changes (job_id, project_id, column_key, from_label, to_label, kind, note, why)
  select w.job_id, w.project_id, w.column_key, w.from_label, w.to_label, w.kind, w.note, w.why
    from jsonb_to_recordset(v_want) w(job_id uuid, project_id text, column_key text, from_label text, to_label text, kind text, note text, why text)
   where not exists (select 1 from monday_status_changes c where c.job_id = w.job_id and c.column_key = w.column_key and c.state in ('waiting', 'approved', 'failed'))
     and not exists (select 1 from monday_status_changes c
                      where c.job_id = w.job_id and c.column_key = w.column_key and c.state in ('left', 'tried')
                        and c.to_label = w.to_label and c.from_label is not distinct from w.from_label
                        and not exists (select 1 from monday_status_changes s where s.job_id = c.job_id and s.column_key = c.column_key
                                           and s.state = 'sent' and s.finished_at > c.finished_at))
  on conflict do nothing;
  get diagnostics n_new = row_count;

  if v_mode = 'auto' then       -- a plain step forward that has stood for a few minutes, so a count tapped by mistake and put back never goes
    update monday_status_changes set state = 'approved', decided_by_name = 'By itself', decided_at = now(), tries = 0, last_error = null
     where state = 'waiting' and kind = 'forward' and proposed_at <= now() - interval '4 minutes';
    get diagnostics n_auto = row_count;
  end if;
  return format('%s new, %s no longer needed%s.', n_new, n_gone, case when v_mode = 'auto' then format(', %s approved by itself', n_auto) else '' end);
end;
$$;


-- ---------------------------------------------------------------------
-- 5. Sending the approved ones
-- ---------------------------------------------------------------------
create or replace function monday_status_send(p_endpoint text default 'https://api.monday.com/v2') returns text
language plpgsql security definer set search_path = public, extensions as $$
declare
  c_board constant bigint := 8693042231;
  c_phase constant text   := 'color_mkwqppkb';           -- Phase: read, never written
  v_from  timestamptz := clock_timestamp();
  v_ids   text; v_cols text; v_body jsonb; v_item jsonb; v_now text; v_err text;
  r       record;
  n_sent int := 0; n_changed int := 0; n_bad int := 0; n int;
begin
  if coalesce((select mode from monday_status_state where id), 'off') = 'off' then return 'Off.'; end if;
  if not pg_try_advisory_xact_lock(75, 1) then return 'Already sending.'; end if;
  if not exists (select 1 from monday_status_changes where state = 'approved') then return 'Nothing to send.'; end if;

  if which_database() <> 'live' then                     -- the test database never writes to Monday, whoever asks and whatever the address
    update monday_status_changes set state = 'tried', finished_at = now() where state = 'approved';
    get diagnostics n = row_count;
    return format('Test: %s would have been sent. Nothing was.', n);
  end if;

  -- a status pointed at another's column goes nowhere, before Monday is even read (29 Dec, R-37)
  update monday_status_changes c set state = 'failed', tries = tries + 1, last_error = monday_status_column_problem(c.column_key) || ', so nothing was sent.'
   where c.state = 'approved' and monday_status_column_problem(c.column_key) is not null;
  get diagnostics n_bad = row_count;
  if not exists (select 1 from monday_status_changes where state = 'approved') then return format('0 sent, %s not sent: pointed at the wrong column.', n_bad); end if;

  select string_agg(distinct j.monday_item_id::text, ',') into v_ids
    from (select c.job_id from monday_status_changes c where c.state = 'approved' order by c.decided_at limit 50) x join jobs j on j.id = x.job_id;
  select string_agg(to_json(column_id)::text, ',') into v_cols
    from (select c_phase as column_id union select column_id from monday_columns where key in ('wood', 'metal', 'full_custom', 'assembly_qc') and column_id is not null) q;

  begin
    v_body := monday_request(p_endpoint, format('query { items(ids: [%s], limit: 100) { id state board { id } column_values(ids: [%s]) { id text } } }', v_ids, v_cols));
    if v_body ? 'errors' or v_body ? 'error_message' then
      raise exception 'Monday reported a problem: %', left(coalesce(v_body ->> 'error_message', (v_body -> 'errors')::text), 200);
    end if;
  exception when others then
    v_err := left(sqlerrm, 300);
    update monday_status_changes set tries = tries + 1, last_error = v_err, state = case when tries + 1 >= 5 then 'failed' else state end where state = 'approved';
    return 'Couldn''t read Monday, so nothing was sent. ' || v_err;
  end;

  for r in select c.*, j.monday_item_id, j.is_active, mc.column_id, mc.labels
             from monday_status_changes c join jobs j on j.id = c.job_id join monday_columns mc on mc.key = c.column_key
            where c.state = 'approved' and j.monday_item_id::text = any (string_to_array(v_ids, ',')) order by c.decided_at loop
    exit when clock_timestamp() > v_from + interval '100 seconds';      -- the rest go in five minutes
    v_item := null; v_err := null; v_now := null;
    select i into v_item from jsonb_array_elements(coalesce(v_body #> '{data,items}', '[]'::jsonb)) i where i ->> 'id' = r.monday_item_id::text limit 1;

    if v_item is null or coalesce(v_item ->> 'state', 'active') <> 'active' or v_item #>> '{board,id}' is distinct from c_board::text then
      update monday_status_changes set state = 'failed', tries = tries + 1, last_error = 'Monday doesn''t show this job on the Orders board any more.' where id = r.id;
      n_bad := n_bad + 1; continue;
    end if;
    if (select cv ->> 'text' from jsonb_array_elements(v_item -> 'column_values') cv where cv ->> 'id' = c_phase limit 1) is distinct from 'In Production' then
      update monday_status_changes set state = 'cleared', note = 'The job had left In Production in Monday.', finished_at = now() where id = r.id;
      continue;
    end if;
    select nullif(btrim(cv ->> 'text'), '') into v_now from jsonb_array_elements(v_item -> 'column_values') cv where cv ->> 'id' = r.column_id limit 1;

    if lower(coalesce(v_now, '')) = lower(r.to_label) then             -- already there (a person got there first, or an earlier try did)
      update monday_status_changes set state = 'sent', found_label = v_now, last_error = null, finished_at = now() where id = r.id;
      update jobs set monday_stages = jsonb_set(monday_stages, array[r.column_key], to_jsonb(v_now)) where id = r.job_id;
      n_sent := n_sent + 1; continue;
    end if;
    if lower(coalesce(v_now, '')) <> lower(coalesce(r.from_label, '')) then
      update monday_status_changes set state = 'changed', found_label = v_now, finished_at = now() where id = r.id;
      update jobs set monday_stages = jsonb_set(monday_stages, array[r.column_key], coalesce(to_jsonb(v_now), 'null'::jsonb)) where id = r.job_id;
      n_changed := n_changed + 1; continue;
    end if;

    begin
      if r.column_key not in ('wood', 'metal', 'full_custom', 'assembly_qc') or not monday_status_allowed(r.column_key, r.to_label) or r.column_id is null or r.column_id = c_phase
         or monday_status_column_owner(r.column_key, r.column_id) is not null then
        raise exception 'This isn''t something the app may write.';
      end if;
      declare v_reply jsonb; v_got text; begin
        v_reply := monday_request(p_endpoint, format(
          'mutation { change_simple_column_value(board_id: %s, item_id: %s, column_id: %s, value: %s, create_labels_if_missing: false) { id column_values(ids: [%s]) { id text } } }',
          c_board, r.monday_item_id, to_json(r.column_id), to_json(r.to_label), to_json(r.column_id)));
        if v_reply ? 'errors' or v_reply ? 'error_message' then
          raise exception '%', left(coalesce(v_reply ->> 'error_message', v_reply #>> '{errors,0,message}', (v_reply -> 'errors')::text), 200);
        end if;
        select cv ->> 'text' into v_got from jsonb_array_elements(coalesce(v_reply #> '{data,change_simple_column_value,column_values}', '[]'::jsonb)) cv where cv ->> 'id' = r.column_id limit 1;
        if lower(coalesce(v_got, '')) <> lower(r.to_label) then
          raise exception 'Monday answered, but the status reads "%".', coalesce(v_got, 'nothing');
        end if;
      end;
    exception when others then v_err := left(sqlerrm, 300);
    end;

    if v_err is null then
      update monday_status_changes set state = 'sent', found_label = v_now, last_error = null, tries = tries + 1, finished_at = now() where id = r.id;
      update jobs set monday_stages = jsonb_set(monday_stages, array[r.column_key], to_jsonb(r.to_label)) where id = r.job_id;
      n_sent := n_sent + 1;
    else
      if v_err ~* 'unauthori|permission|not allowed' then
        v_err := left('Monday''s login for the app isn''t allowed to change this. ' || v_err, 300);
      end if;
      update monday_status_changes set tries = tries + 1, last_error = v_err,
             state = case when tries + 1 >= 5 or v_err ~* 'isn''t allowed to change|isn''t something the app may' then 'failed' else 'approved' end where id = r.id;
      n_bad := n_bad + 1;
    end if;
  end loop;
  return format('%s in Monday, %s changed there meanwhile, %s not sent.', n_sent, n_changed, n_bad);
end;
$$;

-- the timer's one call: send what's approved, then look at the counts again
create or replace function monday_status_run(p_endpoint text default 'https://api.monday.com/v2') returns text
language plpgsql security definer set search_path = public as $$
declare v_mode text; a text; b text;
begin
  select mode into v_mode from monday_status_state where id;
  if coalesce(v_mode, 'off') = 'off' then return 'Monday statuses are switched off.'; end if;
  begin
    a := monday_status_send(p_endpoint);
    b := monday_status_refresh();
    if v_mode = 'auto' then a := monday_status_send(p_endpoint); end if;
  exception when others then b := 'Error: ' || sqlerrm;
  end;
  update monday_status_state set last_run_at = now(), last_run = left(concat_ws(' ', 'Sending: ' || a, 'The list: ' || b), 500) where id;
  return concat_ws(' ', 'Sending: ' || a, 'The list: ' || b);
end;
$$;


-- ---------------------------------------------------------------------
-- 6. The office: the list, and a manager's answer
-- ---------------------------------------------------------------------
create or replace function monday_status_list() returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare v_mode text;
begin
  if not is_manager() then
    raise exception 'Only a manager can see the Monday statuses.' using errcode = 'insufficient_privilege';
  end if;
  select mode into v_mode from monday_status_state where id;
  return jsonb_build_object(
    'mode', v_mode, 'site', which_database(),
    'last_run_at', (select last_run_at from monday_status_state where id),
    'stale', not exists (select 1 from monday_sync_log where ok and run_at > now() - interval '60 minutes'),
    'missing', coalesce((select jsonb_agg(monday_status_column_problem(mc.key) order by mc.sort_order) from monday_columns mc
                          where mc.key <> 'handed_off' and monday_status_column_problem(mc.key) is not null), '[]'::jsonb)
            || coalesce((select jsonb_agg(format('%s has no "%s" label in Monday any more', mc.what, l.label) order by mc.sort_order)
                           from (select distinct column_key, label from monday_status_now()) l join monday_columns mc on mc.key = l.column_key
                          where mc.column_id is not null and mc.labels <> '[]'::jsonb and not mc.labels ? l.label), '[]'::jsonb),
    'open', coalesce((
      select jsonb_agg(jsonb_build_object('id', c.id, 'job_id', c.job_id, 'project_id', c.project_id, 'job_name', j.name, 'delivery_date', j.delivery_date,
               'what', mc.what, 'from', c.from_label, 'to', c.to_label, 'kind', c.kind, 'note', c.note, 'why', c.why, 'state', c.state,
               'proposed_at', c.proposed_at, 'decided_by', c.decided_by_name, 'error', c.last_error)
             order by j.delivery_date nulls last, c.project_id, mc.sort_order)
        from monday_status_changes c join jobs j on j.id = c.job_id join monday_columns mc on mc.key = c.column_key
       where c.state in ('waiting', 'approved', 'failed')), '[]'::jsonb),
    'recent', coalesce((
      select jsonb_agg(to_jsonb(q) - 'ord' order by q.ord desc) from (
        select c.project_id, c.job_id, mc.what, c.from_label as "from", c.to_label as "to", c.state, c.decided_by_name as decided_by, c.found_label as found, c.finished_at, c.finished_at as ord
          from monday_status_changes c join monday_columns mc on mc.key = c.column_key
         where c.state in ('sent', 'tried', 'left', 'changed') and c.finished_at > now() - interval '30 days'
         order by c.finished_at desc limit 100) q), '[]'::jsonb));
end;
$$;

-- p_send true: send these to Monday (or try again); false: leave Monday as it is. By id, so what's approved is exactly what was shown.
create or replace function monday_status_decide(p_ids uuid[], p_send boolean) returns jsonb
language plpgsql security definer set search_path = public as $$
declare n int; v_name text; v_asked int := cardinality(coalesce(p_ids, '{}'));
begin
  if not is_manager() then
    raise exception 'Only a manager can send statuses to Monday.' using errcode = 'insufficient_privilege';
  end if;
  if v_asked = 0 or p_send is null then raise exception 'Nothing was ticked.'; end if;
  if coalesce((select mode from monday_status_state where id), 'off') = 'off' then raise exception 'Monday statuses are switched off.'; end if;
  select full_name into v_name from profiles where id = auth.uid();
  if p_send then
    update monday_status_changes set state = 'approved', decided_by = auth.uid(), decided_by_name = v_name, decided_at = now(), tries = 0, last_error = null
     where id = any (p_ids) and state in ('waiting', 'failed');
  else
    update monday_status_changes set state = 'left', decided_by = auth.uid(), decided_by_name = v_name, decided_at = now(), finished_at = now()
     where id = any (p_ids) and state in ('waiting', 'failed', 'approved');
  end if;
  get diagnostics n = row_count;
  return jsonb_build_object('ok', true, 'changed', n, 'summary',
    case when n = 0 then 'Nothing changed: the list had moved on. It''s up to date now.'
         when p_send and which_database() <> 'live' then format('%s approved. This is the test app, so nothing goes to Monday; within five minutes it moves to the list of what would have been sent.', n)
         when p_send then format('%s approved. %s to Monday within five minutes.', n, case when n = 1 then 'It goes' else 'They go' end)
         else format('%s left as Monday has %s. Asked again only if something changes.', n, case when n = 1 then 'it' else 'them' end) end
      || case when n > 0 and n < v_asked then format(' %s had already moved on.', v_asked - n) else '' end);
end;
$$;


-- ---------------------------------------------------------------------
-- 7. The SQL Editor's: the switch, and whose Monday login the app uses
-- ---------------------------------------------------------------------
create or replace function monday_status_switch(p_mode text) returns text
language plpgsql set search_path = public as $$
declare n int;
begin
  if p_mode is null or p_mode not in ('off', 'approve', 'auto') then
    raise exception 'Say ''off'', ''approve'' or ''auto''.';
  end if;
  update monday_status_state set mode = p_mode, set_by_name = 'SQL Editor', set_at = now() where id;
  if p_mode = 'off' then
    update monday_status_changes set state = 'cleared', note = 'Switched off.', finished_at = now() where state in ('waiting', 'approved', 'failed');
    get diagnostics n = row_count;
    return format('Off. Nothing is asked or sent. %s open change(s) put away.', n);
  end if;
  return case p_mode when 'approve' then 'On: each change waits on Operations for a manager.'
                     else 'On, by itself: plain steps forward go without asking. A step back, a status changed by hand in Monday and No Metal still wait on Operations.' end
      || case when which_database() <> 'live' then ' This is the test database: nothing is ever sent.' else '' end
      || ' The list fills within five minutes.';
end;
$$;

create or replace function monday_status_login(p_endpoint text default 'https://api.monday.com/v2') returns text
language plpgsql security definer set search_path = public as $$
declare v jsonb;
begin
  v := monday_request(p_endpoint, 'query { me { id name } }');
  return 'The app reads and writes Monday as ' || coalesce(v #>> '{data,me,name}', 'someone Monday didn''t name: ' || left(v::text, 200)) || '. Changes show under that name in Monday.';
end;
$$;

revoke all on function monday_status_allowed(text, text), monday_status_rank(text, text), monday_status_sheets(bigint), monday_status_now(), monday_status_wanted(),
  monday_status_refresh(), monday_status_send(text), monday_status_run(text), monday_status_switch(text), monday_status_login(text) from public, anon, authenticated;
revoke all on function monday_status_list(), monday_status_decide(uuid[], boolean) from public, anon;
grant execute on function monday_status_list(), monday_status_decide(uuid[], boolean) to authenticated;

-- its own timer, every five minutes, a few minutes after the sync's; the sync's timer isn't touched
select cron.schedule('shop-floor-monday-status', '3-59/5 * * * *', 'select public.monday_status_run()');


-- ---------------------------------------------------------------------
-- 8. check_monday_status(): the PASS / FAIL check. Never calls Monday.
-- Makes throwaway jobs and logins, tries things, then undoes everything.
-- ---------------------------------------------------------------------
create or replace function check_monday_status()
returns table(step int, check_name text, result text, if_it_failed text)
language plpgsql set search_path = public as $$
declare
  res   jsonb := '[]'::jsonb;
  mgr   uuid := '00000000-0000-4000-8000-00000000d741';
  sup   uuid := '00000000-0000-4000-8000-00000000d742';
  nobody uuid := '00000000-0000-4000-8000-00000000d743';
  jid   uuid[] := '{}'; v_job uuid; v_wo uuid; v_sh uuid;
  ok boolean; msg text; n int; m int; txt text; t2 text; r jsonb; ids uuid[]; one uuid;
  real_cols text; own text;                                  -- line 10
  dead  constant text := 'http://127.0.0.1:9/';             -- nothing listens there: a try to reach Monday would say so
begin
  -- ---- 1: the fixed list ---------------------------------------------------------------------------
  select string_agg(k || ':' || l, ', ' order by k, l) into txt
    from (values ('wood', array['Not ready', 'Milling', 'CNC', 'Sanding', 'Finishing', 'Done']),
                 ('metal', array['Not ready', 'Work Order Received', 'Ready for cut', 'Welding', 'At Paint', 'At Powdercoat', 'No Metal', 'Done']),
                 ('full_custom', array['Not ready', 'Ready to be started', 'Working on it', 'Finishing', 'Done']),
                 ('assembly_qc', array['Not ready', 'Ready to be started', 'Working on it', 'Fixing QC Issues', 'Done']),
                 ('handed_off', array['Yes', 'No']), ('phase', array['Delivery', 'In Production', '100% Complete'])) v(k, ls), unnest(ls) l
   where not monday_status_allowed(k, l);
  ok := txt = (select string_agg(x, ', ' order by split_part(x, ':', 1), split_part(x, ':', 2)) from unnest(array['assembly_qc:Done', 'assembly_qc:Fixing QC Issues', 'assembly_qc:Not ready',
          'full_custom:Not ready', 'handed_off:No', 'handed_off:Yes', 'metal:Not ready', 'metal:Ready for cut', 'metal:Work Order Received',
          'phase:100% Complete', 'phase:Delivery', 'phase:In Production', 'wood:Not ready']) x);
  msg := case when ok then null else 'Refused now: ' || txt end;
  begin
    insert into monday_status_changes (job_id, project_id, column_key, to_label, kind, why) values (gen_random_uuid(), 'x', 'assembly_qc', 'Done', 'forward', 'x');
    ok := false; msg := 'The table took a row for Assembly/QC Done.';
  exception when check_violation then null; when others then ok := false; msg := 'The table refused Assembly/QC Done for another reason: ' || sqlerrm; end;
  res := res || check_row(1, 'Only the listed statuses can ever be written: never Assembly/QC Done or Fixing QC Issues, Metal''s Ready for cut, Phase or Handed Off; the table refuses them too', ok, msg);

  -- ---- 2: who can reach what ------------------------------------------------------------------------
  select count(*), string_agg(distinct routine_name, ', ') into n, txt from information_schema.routine_privileges
   where routine_schema = 'public' and grantee in ('anon', 'authenticated', 'PUBLIC') and routine_name like 'monday_status_%'
     and not (routine_name in ('monday_status_list', 'monday_status_decide') and grantee = 'authenticated');
  select count(*) into m from information_schema.table_privileges
   where table_schema = 'public' and table_name in ('monday_status_state', 'monday_status_changes') and grantee in ('anon', 'authenticated') and privilege_type <> 'SELECT';
  res := res || check_row(2, 'No login can switch it, run it or reach Monday through it: a page has only the list and a manager''s answer, and writes to neither table', n = 0 and m = 0,
                          format('%s function grants (%s), %s table grants. Run monday_status.sql again.', n, coalesce(txt, 'none'), m));

  -- for line 10: where the four are pointed now, before anything is tried
  select string_agg(monday_status_column_problem(key), '; ' order by sort_order) into real_cols from monday_columns where key <> 'handed_off';
  own := 'It wasn''t reached.';

  begin    -- everything below is undone at the end
    insert into auth.users (id, email) values (mgr, 'check-ms-m@example.com'), (sup, 'check-ms-s@example.com'), (nobody, 'check-ms-n@example.com');
    insert into profiles (id, full_name, role, departments) values (mgr, 'Status check manager', 'manager', '{}'), (sup, 'Status check supervisor', 'supervisor', '{sanding}');
    update monday_columns set column_id = 'check_' || key, labels = '[]' where key in ('wood', 'metal', 'full_custom', 'assembly_qc');
    insert into monday_sync_log (ok, summary) values (true, 'check_monday_status');
    update monday_status_state set mode = 'approve' where id;
    -- seven jobs: what Monday says, and each sheet's counts (department, done, of)
    for r in select x from jsonb_array_elements('[
      {"p": 1, "m": {"wood": "Milling",   "metal": "Not ready", "assembly_qc": "Not ready"}, "s": [{"milling": [2,2], "cnc": [1,2], "sanding": [0,2], "finishing": [0,2], "metal": [0,2], "assembly_qc": [0,2]}]},
      {"p": 2, "m": {"wood": "Finishing", "metal": "Not ready", "assembly_qc": "Ready to be started"}, "s": [{"milling": [2,2], "cnc": [2,2], "sanding": [2,2], "finishing": [2,2], "assembly_qc": [2,2]}]},
      {"p": 3, "m": {"wood": "Finishing", "metal": "No Metal"}, "s": [{"milling": [2,2], "cnc": [0,2], "sanding": [0,2], "finishing": [0,2]}]},
      {"p": 4, "m": {"wood": "Not ready", "metal": "No Metal", "full_custom": "Working on it"}, "s": [{"full_custom": [1,1], "sanding": [1,1], "finishing": [0,1]}]},
      {"p": 5, "m": {"metal": "Ready for cut"}, "s": [{"metal": [2,2]}, {"metal": [1,1]}]},
      {"p": 6, "m": {"wood": "Done", "metal": "No Metal", "assembly_qc": "Fixing QC Issues"}, "s": [{"finishing": [1,1], "assembly_qc": [1,1]}]},
      {"p": 7, "m": {"wood": "Not ready", "metal": "Not ready", "full_custom": "Not ready"}, "s": [{"milling": [0,1], "full_custom": [0,1], "metal": [0,1]}]}]'::jsonb) x loop
      insert into jobs (monday_item_id, project_id, name, is_active, phase, handed_off, monday_stages)
        values (-997400 - (r ->> 'p')::int, 'PROJ-9974' || (r ->> 'p'), 'Monday status check - undone automatically', true, 'In Production', true, r -> 'm') returning id into v_job;
      jid := jid || v_job;
      insert into work_orders (job_id) values (v_job) returning id into v_wo;
      for n in 0 .. jsonb_array_length(r -> 's') - 1 loop
        insert into sheets (work_order_id, sheet_number, item_code, qty) values (v_wo, n + 1, 'TA-0' || (n + 1), 1) returning id into v_sh;
        insert into sheet_progress (sheet_id, department, qty_done, qty_required)
          select v_sh, e.key, (e.value ->> 0)::int, (e.value ->> 1)::int from jsonb_each(r -> 's' -> n) e;
      end loop;
    end loop;

    -- ---- 3: what each should say ---------------------------------------------------------------------
    select string_agg(format('%s %s=%s', right(j.project_id, 1), s.column_key, s.label), ', ' order by j.project_id, s.column_key) into txt
      from monday_status_now() s join jobs j on j.id = s.job_id where s.job_id = any (jid);
    ok := txt = '1 wood=CNC, 2 assembly_qc=Working on it, 2 metal=No Metal, 2 wood=Done, 3 metal=No Metal, 3 wood=CNC, 4 full_custom=Finishing, 4 metal=No Metal, 5 metal=Welding, 6 assembly_qc=Working on it, 6 metal=No Metal, 6 wood=Done, 7 full_custom=Ready to be started';
    res := res || check_row(3, 'The counts read right: wood by its earliest unfinished stage, a Full Custom sheet''s finishing under Full Custom, every Assembly / QC piece counted still only Working on it', ok, 'Worked out: ' || coalesce(txt, 'nothing'));

    -- ---- 4: metal through Arrow and paint --------------------------------------------------------------
    insert into outside_jobs (job_id, sheet_numbers, service, department, sent_on, waiting) values (jid[5], '{2}', 'paint', 'metal', local_today(), false);
    insert into outside_jobs (job_id, sheet_numbers, service, department, sent_on, waiting) values (jid[5], '{1}', 'powdercoat', 'metal', local_today(), true) returning id into one;
    txt := (select label from monday_status_now() where job_id = jid[5]);                                          -- one still waiting to go: in the shop
    update outside_jobs set waiting = false where id = one;
    txt := txt || ' > ' || (select label from monday_status_now() where job_id = jid[5]);                            -- one powdercoat, one paint
    update outside_jobs set returned_on = local_today() where id = one;
    txt := txt || ' > ' || (select label from monday_status_now() where job_id = jid[5]);
    update outside_jobs set returned_on = local_today() where job_id = jid[5];
    txt := txt || ' > ' || (select label from monday_status_now() where job_id = jid[5]);
    res := res || check_row(4, 'Metal: Welding until every sheet has gone out, At Powdercoat, At Paint, and Done once all of it is back', txt = 'Welding > At Powdercoat > At Paint > Done', 'It went ' || coalesce(txt, 'nowhere'));

    -- ---- 5: the list ------------------------------------------------------------------------------------
    perform monday_status_refresh(); perform monday_status_refresh();
    select string_agg(format('%s %s>%s %s', right(project_id, 1), coalesce(from_label, '-'), to_label, kind), ', ' order by project_id, column_key) into txt
      from monday_status_changes where job_id = any (jid) and state = 'waiting';
    ok := txt = '1 Milling>CNC forward, 2 Ready to be started>Working on it forward, 2 Not ready>No Metal no_metal, 2 Finishing>Done forward, 3 Finishing>CNC look, 4 Working on it>Finishing forward, 5 Ready for cut>Done forward, 7 Not ready>Ready to be started forward';
    res := res || check_row(5, 'The list asks each difference once: a step back is marked to look at, and a job at Fixing QC Issues or not started isn''t asked about', ok, 'Asked: ' || coalesce(txt, 'nothing'));

    -- ---- 6: only a manager answers -------------------------------------------------------------------------
    select id into one from monday_status_changes where job_id = jid[1] and state = 'waiting';
    n := 0; ok := true; msg := null;
    foreach v_job in array array[sup, nobody] loop
      perform set_config('request.jwt.claims', json_build_object('sub', v_job, 'role', 'authenticated')::text, true);
      begin execute 'set local role authenticated'; perform monday_status_list(); execute 'reset role'; ok := false; msg := 'A login that isn''t a manager opened the list.';
      exception when insufficient_privilege then execute 'reset role'; n := n + 1; end;
      begin execute 'set local role authenticated'; perform monday_status_decide(array[one], true); execute 'reset role'; ok := false; msg := 'A login that isn''t a manager approved one.';
      exception when insufficient_privilege then execute 'reset role'; n := n + 1; end;
      execute 'set local role authenticated'; select count(*) into m from monday_status_changes; execute 'reset role';
      if m > 0 then ok := false; msg := 'A login that isn''t a manager read the changes.'; end if;
    end loop;
    perform set_config('request.jwt.claims', json_build_object('sub', mgr, 'role', 'authenticated')::text, true);
    begin
      execute 'set local role authenticated';
      r := monday_status_list(); perform monday_status_decide(array[one], true);
      perform monday_status_decide((select array_agg((e ->> 'id')::uuid) from jsonb_array_elements(r -> 'open') e where e ->> 'job_id' = jid[3]::text), false);
      execute 'reset role';
    exception when others then execute 'reset role'; ok := false; msg := 'As a manager: ' || sqlerrm; end;
    ok := ok and n = 4 and (select state || decided_by_name from monday_status_changes where id = one) = 'approvedStatus check manager';
    res := res || check_row(6, 'Only a manager sees the list and answers it, with the name kept; a supervisor and a login with no profile are refused', ok, coalesce(msg, format('%s of 4 refused.', n)));

    -- ---- 7: the test database never sends --------------------------------------------------------------------
    insert into database_site (one, site) values (true, 'test') on conflict do nothing;
    txt := monday_status_send(dead);
    ok := (select state from monday_status_changes where id = one) = 'tried' and (select monday_stages ->> 'wood' from jobs where id = jid[1]) = 'Milling' and txt like 'Test:%';
    res := res || check_row(7, 'On the test database an approved change is kept as what it would have sent, and Monday is never called', ok, txt);

    -- ---- 8: left alone stays left; overtaken goes; by itself only the plain ones ---------------------------------
    update jobs set monday_stages = monday_stages || '{"wood": "Done"}' where id = jid[2];                             -- someone set it in Monday
    perform monday_status_refresh();
    ok := not exists (select 1 from monday_status_changes where job_id in (jid[1], jid[3]) and state = 'waiting')
          and (select state from monday_status_changes where job_id = jid[2] and column_key = 'wood') = 'cleared';
    msg := case when ok then null else 'One left alone or already tried was asked again, or one Monday caught up with is still open.' end;
    update sheet_progress sp set qty_done = 2 from sheets s join work_orders w on w.id = s.work_order_id
      where s.id = sp.sheet_id and w.job_id = jid[3] and sp.department = 'cnc';                                              -- the floor moves on: asked anew
    perform monday_status_refresh();
    if not exists (select 1 from monday_status_changes where job_id = jid[3] and state = 'waiting' and to_label = 'Sanding') then ok := false; msg := concat_ws(' ', msg, 'The floor moved on and it wasn''t asked again.'); end if;
    update monday_status_state set mode = 'auto' where id;
    perform monday_status_refresh();
    select count(*) into n from monday_status_changes where job_id = any (jid) and state = 'approved';                        -- none has stood four minutes yet
    update monday_status_changes set proposed_at = now() - interval '6 minutes' where job_id = any (jid) and state = 'waiting';
    perform monday_status_refresh();
    select string_agg(right(project_id, 1) || ' ' || to_label, ', ' order by project_id, column_key) filter (where state = 'approved'),
           string_agg(right(project_id, 1) || ' ' || to_label, ', ' order by project_id, column_key) filter (where state = 'waiting') into txt, t2
      from monday_status_changes where job_id = any (jid);
    if n <> 0 or txt is distinct from '2 Working on it, 4 Finishing, 5 Done, 7 Ready to be started' or t2 is distinct from '2 No Metal, 3 Sanding' then
      ok := false; msg := concat_ws(' ', msg, format('By itself: %s at once, then %s; still waiting: %s.', n, coalesce(txt, 'none'), coalesce(t2, 'none'))); end if;
    res := res || check_row(8, 'Left alone isn''t asked again until something changes; one Monday caught up with goes; by itself, only plain steps forward that have stood a few minutes', ok, msg);

    -- ---- for line 10: each to its own column ----------------------------------------------------------------------
    own := null; update monday_status_state set mode = 'approve' where id;
    foreach txt in array array['color_mkvyd9kh', 'color_mkvy4cw1', 'color_mkwqppkb', 'check_metal'] loop
      begin perform set_monday_column('wood', txt); own := concat_ws(' ', own, format('set_monday_column() pointed Wood Status at %s.', txt));
      exception when raise_exception then null; end;
    end loop;
    begin perform set_monday_column('wood', 'check_wood_2'); perform set_monday_column('assembly_qc', 'color_mkvyd9kh');
    exception when others then own := concat_ws(' ', own, 'set_monday_column() refused a column that was free: ' || sqlerrm); end;
    if exists (select 1 from monday_columns where key <> 'handed_off' and monday_status_column_problem(key) is not null) then own := concat_ws(' ', own, 'A status on its own column was called wrong.'); end if;
    if not exists (select 1 from monday_status_wanted() w where w.job_id = jid[3] and w.column_key = 'wood') then own := concat_ws(' ', own, 'Wood wasn''t asked on its own column.'); end if;
    update monday_columns set column_id = null, found_by = null where key = 'assembly_qc';                                       -- the slip got in some other way, Assembly/QC's own not set
    update monday_columns set column_id = 'color_mkvyd9kh', found_by = 'setup' where key = 'wood';
    if exists (select 1 from monday_status_wanted() w where w.column_key = 'wood') then own := concat_ws(' ', own, 'Wood Status on Assembly/QC''s column was still asked.'); end if;
    if monday_status_column_owner('assembly_qc', 'color_mkxk9za2') is distinct from 'Wood Status' then own := concat_ws(' ', own, 'Two statuses swapped would pass.'); end if;
    if not coalesce((monday_status_list() ->> 'missing') like '%Wood Status is pointed at the Assembly/QC Status column%', false) then own := concat_ws(' ', own, 'Operations wouldn''t say so.'); end if;

    raise exception using errcode = 'P0001', message = '__check_monday_status_undo__';
  exception when others then
    begin execute 'reset role'; exception when others then null; end;
    if sqlerrm <> '__check_monday_status_undo__' then
      res := res || check_row(99, 'The check ran to the end', false, 'It stopped early: ' || sqlerrm);
    end if;
  end;
  perform set_config('request.jwt.claims', '', true);

  -- ---- 9: the timer (the kit's sandbox has no timers and no Monday token) -------------------------------------
  select count(*) into n from cron.job where jobname = 'shop-floor-monday-status' and schedule = '3-59/5 * * * *' and active;
  ok := n = 1 or (not exists (select 1 from cron.job) and not exists (select 1 from vault.decrypted_secrets where name = 'monday_token'));
  res := res || check_row(9, 'Its timer is there, every five minutes', ok, 'Run monday_status.sql again: it sets the timer.');

  -- ---- 10: each to its own column (tried above, inside the undo) ------------------------------------------------
  res := res || check_row(10, 'Each status keeps to its own Monday column: one pointed at Assembly/QC''s, Handed Off''s, Phase''s or another''s is refused, never asked and never sent', own is null and real_cols is null,
                          concat_ws(' ', real_cols || ' now. Tell Claude in a chat; that status isn''t sent meanwhile.', own));
  return query select (x->>'step')::int, x->>'name', x->>'result', x->>'msg' from jsonb_array_elements(res) x;
end;
$$;
revoke all on function check_monday_status() from public, anon, authenticated;

select * from check_monday_status();
