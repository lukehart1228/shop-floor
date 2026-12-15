-- =====================================================================
-- metal_cut.sql — Metal-Cut, a floor department ahead of Metal (14 Dec 2026)
-- HOW TO USE: paste this whole file into a NEW, empty query in the
-- Supabase SQL Editor and click Run. Run order 72. Safe to run twice.
-- Registers itself: one paste, no need to run install_log.sql after it.
-- The last result is the PASS/FAIL table: every row should say PASS.
--
-- WHAT IT DOES (design: the Metal-Cut tab)
-- Metal-Cut is a new department on the Dragon's computer: Jesse cuts a
-- job's tube parts there, counts each sheet as any department does, and
-- Metal (welding) gets the pieces he has counted, the way CNC gets what
-- Milling has done. Metal keeps its name and its sends.
--   The switch    on for the test database, off for live until
--                 select metal_cut_switch(true);  in the SQL Editor.
--                 Switching it on IS go-live: a job already In
--                 Production whose metal is past cutting (Monday's Metal
--                 Status Welding, At Powdercoat, At Paint, Done, or not
--                 read) or that Metal has counted on skips Metal-Cut and
--                 stays where it is in Metal (metal_cut_skip). A job not
--                 cut yet (Not ready, Work Order Received, Ready for cut;
--                 Luke, 15 Dec) and every job not yet in production gets a
--                 Metal-Cut count beside each sheet's Metal count, and so
--                 does every job uploaded after.
--                 Off again: Metal stops waiting on Metal-Cut; nothing
--                 counted is lost.
--   Waiting       Metal waits on Metal-Cut (Metal's predecessor while
--                 on). Metal-Cut gets a job once Monday's Metal Status
--                 reads Ready for cut or any later stage (not Handed
--                 Off), unless it has already counted on it. A sheet
--                 that goes through Metal-Cut isn't held from Metal for
--                 the handoff: Metal-Cut is what it waits on.
--   Monday        Metal-Cut rolls into Monday's Metal Status column. The
--                 catch-up reads Welding, At Powdercoat and At Paint as
--                 Metal-Cut done, and Done as both done.
--   Also          Done-by 30 days before delivery to start; counted in
--                 pieces on Pace and the floor TV, with a row of its
--                 own on both; its own supply list, starting empty.
--   The login     select set_metal_cut_login('address');  gives a login
--                 of its own the Metal-Cut department. It picks up the
--                 Bend-Tech's machine files and does the Dragon's
--                 nesting, as the Bend-Tech's machine login did
--                 (my_machine() answers 'bendtech' for it); the tablet
--                 app shows Files and Nest as tabs, and the Dragon's
--                 counts beside each sheet (metal_cut_dragon()).
-- Nothing is deleted. Replaces upload_work_order() from
-- delivery_extras.sql, v_ready_to_work from partial_sends.sql,
-- v_pace_units and pace_report() from pace.sql, tv_snapshot() from
-- qc_floor.sql, suggest_stage_departments() from catch_up.sql,
-- my_machine() from machine_files.sql and check_finish_by() from
-- finish_by.sql (it counts the departments now, not 7), so those files
-- now stop.
-- Needs metal_nest.sql. Ends with check_metal_cut().
-- =====================================================================

do $$ begin
  if to_regprocedure('public.sql_file_register(text,numeric,text,text,text[])') is not null then
    perform sql_file_register('metal_cut.sql', 72, 'metal_cut_switch', 'check_metal_cut',
      '{delivery_extras.sql,partial_sends.sql,pace.sql,qc_floor.sql,catch_up.sql,machine_files.sql,finish_by.sql}');
  end if;
  if to_regprocedure('public.sql_file_start(text,text[])') is not null then
    perform sql_file_start('metal_cut.sql', '{delivery_extras.sql,partial_sends.sql,pace.sql,qc_floor.sql,catch_up.sql,machine_files.sql,finish_by.sql}');
  end if;
end $$;

do $$ begin
  if to_regclass('public.metal_parts') is null or to_regprocedure('public.metal_who()') is null
     or to_regprocedure('public.qc_progress(uuid,boolean)') is null or to_regprocedure('public.send_pieces(uuid,text,text,integer,uuid)') is null then
    raise exception 'Run the earlier files first (up to metal_nest.sql). This file builds on them.';
  end if;
end $$;


-- ---------------------------------------------------------------------
-- 1. The department, just before Metal
-- ---------------------------------------------------------------------
insert into departments (key, name, sort_order, monday_column, predecessor, is_live, log_only)
values ('metal_cut', 'Metal-Cut', 6, 'metal_status', null, false, false)
on conflict (key) do nothing;
update departments d set sort_order = v.o
  from (values ('metal_cut', 6), ('metal', 7), ('metal_paint', 7), ('assembly_qc', 8), ('delivery', 9)) v(k, o)
 where d.key = v.k and d.sort_order is distinct from v.o;

-- done-by: 30 days before delivery to start (Luke, 14 Dec); the office changes it in Setup
insert into finish_by_days (department, days, set_by_name)
select 'metal_cut', 30, 'Starting number'
 where not exists (select 1 from finish_by_days where department = 'metal_cut');


-- its defect list (Metal's two to start; the office changes it like any department's) and Pace's working days (Metal's)
insert into defect_types (department, label, sort_order)
values ('metal_cut', 'Item had to be scrapped', 1), ('metal_cut', 'Item had to be reworked', 2)
on conflict (department, label) do nothing;
insert into pace_schedules (department, days, set_by_name)
select 'metal_cut', coalesce((select days from pace_schedules where department = 'metal' order by set_at desc, id desc limit 1), '{1,2,3,4}'), 'Starting schedule'
 where not exists (select 1 from pace_schedules where department = 'metal_cut');

-- ---------------------------------------------------------------------
-- 2. The switch, and the jobs that skip Metal-Cut
-- ---------------------------------------------------------------------
create table if not exists metal_cut_state (
  id          boolean primary key default true check (id),
  is_on       boolean not null,
  on_since    timestamptz,
  set_by_name text not null,
  set_at      timestamptz not null default now()
);
insert into metal_cut_state (id, is_on, set_by_name) values (true, false, 'Starting value')
on conflict (id) do nothing;

create table if not exists metal_cut_skip (
  job_id      uuid primary key references jobs(id),
  project_id  text not null,
  why         text not null,
  skipped_at  timestamptz not null default now()
);

alter table metal_cut_state enable row level security;
alter table metal_cut_skip  enable row level security;
drop policy if exists read_metal_cut_state on metal_cut_state;
create policy read_metal_cut_state on metal_cut_state for select to authenticated using (my_role() in ('manager', 'admin'));
drop policy if exists read_metal_cut_skip on metal_cut_skip;
create policy read_metal_cut_skip on metal_cut_skip for select to authenticated using (my_role() in ('manager', 'admin'));
drop policy if exists profile_first on metal_cut_state;
create policy profile_first on metal_cut_state as restrictive for select to authenticated using ((select has_profile()));
drop policy if exists profile_first on metal_cut_skip;
create policy profile_first on metal_cut_skip as restrictive for select to authenticated using ((select has_profile()));
revoke all on metal_cut_state, metal_cut_skip from anon;
revoke insert, update, delete, truncate on metal_cut_state, metal_cut_skip from authenticated;
grant select on metal_cut_state, metal_cut_skip to authenticated;

create or replace function metal_cut_on() returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce((select is_on from metal_cut_state where id), false);
$$;

-- does a job's metal go through Metal-Cut? Only while on, and never for a job that skipped it
create or replace function metal_cut_applies(p_job uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select metal_cut_on() and not exists (select 1 from metal_cut_skip where job_id = p_job);
$$;

-- Monday's Metal Status before Ready for cut: Metal-Cut doesn't have the job yet. Unknown (null) is never held.
create or replace function metal_cut_waits_on_monday(p_label text) returns boolean
language sql immutable set search_path = public as $$
  select p_label is not null and lower(btrim(p_label)) in ('', 'not ready', 'work order received');
$$;

-- Monday's Metal Status for metal not cut yet (Luke, 15 Dec): at go-live a job in production at one of these goes through
-- Metal-Cut. Blank or unread is not counted as not cut: such a job stays where it is in Metal.
create or replace function metal_cut_not_cut_yet(p_label text) returns boolean
language sql immutable set search_path = public as $$
  select p_label is not null and lower(btrim(p_label)) in ('not ready', 'work order received', 'ready for cut');
$$;

-- go-live, or back off. Called by metal_cut_switch() (the SQL Editor) and by this file on a test database.
create or replace function metal_cut_go(p_on boolean, p_by text) returns text
language plpgsql security definer set search_path = public as $$
declare n_skip int := 0; n_rows int := 0; n_jobs int := 0;
begin
  if coalesce(p_on, false) then
    if metal_cut_on() then return 'Metal-Cut is already on. Nothing was changed.'; end if;
    -- every job with no Metal-Cut count yet skips it when Metal has already counted on it, when it has left production,
    -- or when it is In Production with its metal past cutting (Monday's Metal Status not Not ready, Work Order Received
    -- or Ready for cut). They stay where they are in Metal. A job in production not cut yet goes through Metal-Cut.
    insert into metal_cut_skip (job_id, project_id, why)
    select j.id, j.project_id,
           case when exists (select 1 from sheet_progress m join sheets s on s.id = m.sheet_id join work_orders w on w.id = s.work_order_id and w.is_current
                              where w.job_id = j.id and m.department = 'metal' and m.qty_done > 0)
                     then 'Metal had already counted on it when Metal-Cut was switched on'
                when j.is_active then format('In production when Metal-Cut was switched on, Monday''s Metal Status %s',
                                             coalesce(nullif(btrim(j.monday_stages ->> 'metal'), ''), 'not set'))
                else 'Out of production when Metal-Cut was switched on' end
      from jobs j
     where exists (select 1 from work_orders w where w.job_id = j.id and w.is_current)
       and not exists (select 1 from metal_cut_skip k where k.job_id = j.id)
       and not exists (select 1 from sheet_progress c join sheets s on s.id = c.sheet_id join work_orders w on w.id = s.work_order_id and w.is_current
                        where w.job_id = j.id and c.department = 'metal_cut')
       and ((j.is_active and not metal_cut_not_cut_yet(j.monday_stages ->> 'metal'))
            or (not j.is_active and (j.retired_at is not null or coalesce(j.phase, 'Pre-Production') <> 'Pre-Production'))
            or exists (select 1 from sheet_progress m join sheets s on s.id = m.sheet_id join work_orders w on w.id = s.work_order_id and w.is_current
                        where w.job_id = j.id and m.department = 'metal' and m.qty_done > 0));
    get diagnostics n_skip = row_count;
    -- the rest: every sheet with a Metal count gets a Metal-Cut count beside it, nothing done yet
    perform set_config('shopfloor.source', 'Metal-Cut switched on', true);
    insert into sheet_progress (sheet_id, department, qty_required, qty_done)
    select m.sheet_id, 'metal_cut', m.qty_required, 0
      from sheet_progress m
      join sheets s on s.id = m.sheet_id
      join work_orders w on w.id = s.work_order_id and w.is_current
     where m.department = 'metal'
       and not exists (select 1 from metal_cut_skip k where k.job_id = w.job_id)
    on conflict (sheet_id, department) do nothing;
    get diagnostics n_rows = row_count;
    perform set_config('shopfloor.source', '', true);
    update metal_cut_state set is_on = true, on_since = now(), set_by_name = coalesce(p_by, 'SQL Editor'), set_at = now() where id;
    update departments set predecessor = 'metal_cut' where key = 'metal' and predecessor is distinct from 'metal_cut';
    update departments set is_live = true where key = 'metal_cut' and not is_live;
    if found then insert into department_live_log (department, is_live, changed_by) values ('metal_cut', true, null); end if;
    select count(distinct w.job_id) into n_jobs
      from sheet_progress c join sheets s on s.id = c.sheet_id join work_orders w on w.id = s.work_order_id and w.is_current
      join jobs j on j.id = w.job_id
     where c.department = 'metal_cut' and j.is_active;
    return format('Metal-Cut is on. %s job(s) past cutting, counted in Metal or out of production stay where they are in Metal. %s sheet(s) not cut yet now go through Metal-Cut first, and so does every job uploaded from now on. In production with Metal-Cut now: %s job(s); Jesse sees each once Monday''s Metal Status says Ready for cut.',
                  n_skip, n_rows, n_jobs);
  else
    if not metal_cut_on() then return 'Metal-Cut is already off. Nothing was changed.'; end if;
    update metal_cut_state set is_on = false, set_by_name = coalesce(p_by, 'SQL Editor'), set_at = now() where id;
    update departments set predecessor = null where key = 'metal' and predecessor = 'metal_cut';
    update departments set is_live = false where key = 'metal_cut' and is_live;
    if found then insert into department_live_log (department, is_live, changed_by) values ('metal_cut', false, null); end if;
    return 'Metal-Cut is off: Metal no longer waits on it and new uploads don''t go through it. Every count is kept; select metal_cut_switch(true); puts it back.';
  end if;
end $$;

-- SQL Editor only:  select metal_cut_switch(true);   (go-live, before a shift)   or   select metal_cut_switch(false);
create or replace function metal_cut_switch(p_on boolean) returns text
language plpgsql security definer set search_path = public as $$
begin
  return metal_cut_go(p_on, coalesce(nullif(my_name(), ''), 'SQL Editor'));
end $$;

-- on a test database the first paste switches it on (a second run never changes a switch Luke has set)
do $$ begin
  if (select set_by_name from metal_cut_state where id) = 'Starting value' then
    if which_database() = 'test' then perform metal_cut_go(true, 'Starting value (on for test)');
    else update metal_cut_state set set_by_name = 'Starting value (off for live)' where id; end if;
  end if;
end $$;


-- ---------------------------------------------------------------------
-- 3. Uploads: a new job's metal goes through Metal-Cut first
--    (upload_work_order() as delivery_extras.sql left it, plus the
--    Metal-Cut count beside each Metal count)
-- ---------------------------------------------------------------------
create or replace function upload_work_order(payload jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_project     text := nullif(trim(payload->>'project_id'), '');
  v_job         uuid;
  v_placeholder boolean := false;
  v_prev_wo     uuid;
  v_prev_ver    int;
  v_wo          uuid;
  v_version     int;
  s             jsonb;
  d             text;
  v_num         int;
  v_qty         int;
  v_hash        text;
  v_sheet       uuid;
  v_prev_sheet  uuid;
  v_prev_hash   text;
  v_done        int;
  v_sum         int := 0;
  v_valid       text[];
  v_seen        int[] := '{}';
  v_carried     int[] := '{}';
  v_reset       int[] := '{}';
  v_clamped     int[] := '{}';
  v_removed     int[] := '{}';
  v_warnings    text[] := '{}';
  e             jsonb;                 -- delivery_extras.sql: one extra
  v_names       text[];                --   the extras' names on this sheet, to refuse a repeat
  v_listed      boolean := false;      --   did the upload file list extras at all?
  v_extras      int := 0;              --   how many extras were saved
begin
  if not can_upload_work_orders() then
    raise exception 'Only a manager login or the secret key can upload work orders.'
      using errcode = 'insufficient_privilege';
  end if;

  -- ---- check the whole payload before touching anything -----------
  if v_project is null then
    raise exception 'project_id is missing.';
  end if;
  if jsonb_typeof(payload->'sheets') is distinct from 'array'
     or jsonb_array_length(payload->'sheets') = 0 then
    raise exception 'sheets must be a list with at least one sheet.';
  end if;

  select array_agg(key) into v_valid from departments;

  for s in select * from jsonb_array_elements(payload->'sheets') loop
    if jsonb_typeof(s->'sheet_number') is distinct from 'number'
       or (s->>'sheet_number')::numeric <> floor((s->>'sheet_number')::numeric)
       or (s->>'sheet_number')::int < 1 then
      raise exception 'Every sheet needs a whole-number sheet_number of 1 or more (got %).', s->'sheet_number';
    end if;
    v_num := (s->>'sheet_number')::int;
    if v_num = any(v_seen) then
      raise exception 'Sheet % appears twice.', v_num;
    end if;
    v_seen := v_seen || v_num;

    if jsonb_typeof(s->'qty') is distinct from 'number' or (s->>'qty')::int < 1 then
      raise exception 'Sheet %: qty must be 1 or more.', v_num;
    end if;
    if jsonb_typeof(s->'departments') is distinct from 'array'
       or jsonb_array_length(s->'departments') = 0 then
      raise exception 'Sheet %: departments list is missing.', v_num;
    end if;
    -- a typo here would silently hide a sheet from a department, so refuse loudly
    for d in select jsonb_array_elements_text(s->'departments') loop
      if not (d = any(v_valid)) then
        raise exception 'Sheet %: "%" is not a department. Valid: %.',
          v_num, d, array_to_string(v_valid, ', ');
      end if;
    end loop;

    -- delivery_extras.sql: the sheet's extras (small loose items the Delivery
    -- crew ticks off as they load). Optional: a file without them uploads as before.
    if s ? 'extras' and jsonb_typeof(s->'extras') <> 'null' then
      if jsonb_typeof(s->'extras') <> 'array' then
        raise exception 'Sheet %: extras must be a list. Make the upload file again in the generator.', v_num;
      end if;
      if jsonb_array_length(s->'extras') > 50 then
        raise exception 'Sheet %: more than 50 extras. Check the upload file in the generator.', v_num;
      end if;
      v_names := '{}';
      for e in select * from jsonb_array_elements(s->'extras') loop
        if jsonb_typeof(e) is distinct from 'object' or jsonb_typeof(e->'name') is distinct from 'string'
           or trim(e->>'name') = '' then
          raise exception 'Sheet %: an extra has no name. Make the upload file again in the generator.', v_num;
        end if;
        if char_length(trim(e->>'name')) > 80 then
          raise exception 'Sheet %: the extra "%" has a name longer than 80 letters.', v_num, left(trim(e->>'name'), 40);
        end if;
        if jsonb_typeof(e->'qty') is distinct from 'number'
           or (e->>'qty')::numeric <> floor((e->>'qty')::numeric) or (e->>'qty')::numeric < 1 then
          raise exception 'Sheet %: the extra "%" needs a whole-number quantity of 1 or more.', v_num, trim(e->>'name');
        end if;
        if lower(trim(e->>'name')) = any(v_names) then
          raise exception 'Sheet %: the extra "%" is listed twice. Give it once, with the total.', v_num, trim(e->>'name');
        end if;
        v_names := v_names || lower(trim(e->>'name'));
      end loop;
    end if;
  end loop;

  -- ---- the job -------------------------------------------------------
  -- prefer the real Monday row if there's both a placeholder and a real one
  select id into v_job from jobs
   where project_id = v_project
   order by (monday_item_id is not null) desc, created_at
   limit 1;

  if v_job is null then
    insert into jobs (monday_item_id, project_id, name, is_active)
    values (null, v_project, coalesce(nullif(payload->>'project_name',''), v_project), true)
    returning id into v_job;
    v_placeholder := true;
  end if;

  -- ---- new version ----------------------------------------------------
  select id, version into v_prev_wo, v_prev_ver
    from work_orders where job_id = v_job and is_current;

  if v_prev_wo is not null then
    update work_orders set is_current = false, superseded_at = now() where id = v_prev_wo;
  end if;

  v_version := coalesce(v_prev_ver, 0) + 1;
  insert into work_orders (job_id, version, is_current, total_items, source_file)
  values (v_job, v_version, true,
          nullif(payload->>'total_items','')::int,
          nullif(payload->>'source_file',''))
  returning id into v_wo;

  -- ---- sheets and their counts -----------------------------------------
  for s in select * from jsonb_array_elements(payload->'sheets') loop
    v_num := (s->>'sheet_number')::int;
    v_qty := (s->>'qty')::int;
    v_sum := v_sum + v_qty;

    -- The physical spec only. Quantity and the department list are left out
    -- on purpose: going from 3 tables to 4 doesn't undo the 3 already sanded.
    v_hash := md5(jsonb_build_object(
      'item_code',    s->'item_code',
      'species',      s->'species',
      'shape',        s->'shape',
      'width',        s->'width',
      'length',       s->'length',
      'thickness',    s->'thickness',
      'total_height', s->'total_height',
      'top_spec',     coalesce(s->'top_spec',    '{}'::jsonb),
      'base_spec',    coalesce(s->'base_spec',   '{}'::jsonb),
      'finish_spec',  coalesce(s->'finish_spec', '{}'::jsonb),
      'cnc_program',  s->'cnc_program',
      'glue_up_notes',s->'glue_up_notes'
    )::text);

    v_prev_sheet := null; v_prev_hash := null;
    if v_prev_wo is not null then
      select id, spec_hash into v_prev_sheet, v_prev_hash
        from sheets where work_order_id = v_prev_wo and sheet_number = v_num;
    end if;

    insert into sheets (work_order_id, sheet_number, item_code, qty, species, shape,
                        width, length, thickness, total_height,
                        top_spec, base_spec, finish_spec,
                        cnc_program, glue_up_notes, floor_notes, spec_hash)
    values (v_wo, v_num, s->>'item_code', v_qty, s->>'species', s->>'shape',
            s->>'width', s->>'length', s->>'thickness', s->>'total_height',
            coalesce(s->'top_spec',    '{}'::jsonb),
            coalesce(s->'base_spec',   '{}'::jsonb),
            coalesce(s->'finish_spec', '{}'::jsonb),
            s->>'cnc_program', s->>'glue_up_notes', nullif(s->>'floor_notes',''), v_hash)
    returning id into v_sheet;

    -- delivery_extras.sql: save the sheet's extras. They are not part of the
    -- drawing fingerprint (v_hash), so a change of extras alone keeps every count.
    if s ? 'extras' then v_listed := true; end if;
    if jsonb_typeof(s->'extras') = 'array' then
      insert into sheet_extras (sheet_id, position, name, qty)
      select v_sheet, x.ord, trim(x.e->>'name'), (x.e->>'qty')::int
        from jsonb_array_elements(s->'extras') with ordinality as x(e, ord);
      v_extras := v_extras + jsonb_array_length(s->'extras');
    end if;

    for d in select jsonb_array_elements_text(s->'departments') loop
      v_done := 0;
      -- carry work forward only if the drawing it was done to still applies
      if v_prev_sheet is not null and v_prev_hash = v_hash then
        select least(qty_done, v_qty) into v_done
          from sheet_progress where sheet_id = v_prev_sheet and department = d;
        v_done := coalesce(v_done, 0);
      end if;
      insert into sheet_progress (sheet_id, department, qty_required, qty_done)
      values (v_sheet, d, v_qty, v_done);
    end loop;

    -- metal_cut.sql: a sheet with a Metal count gets a Metal-Cut count beside it while Metal-Cut is on, unless its job
    -- skipped Metal-Cut (in production at go-live). Work carries forward only if the drawing it was done to still applies.
    if metal_cut_applies(v_job) and exists (select 1 from sheet_progress where sheet_id = v_sheet and department = 'metal') then
      v_done := 0;
      if v_prev_sheet is not null and v_prev_hash = v_hash then
        select least(qty_done, v_qty) into v_done
          from sheet_progress where sheet_id = v_prev_sheet and department = 'metal_cut';
        v_done := coalesce(v_done, 0);
      end if;
      insert into sheet_progress (sheet_id, department, qty_required, qty_done)
      values (v_sheet, 'metal_cut', v_qty, v_done)
      on conflict (sheet_id, department) do nothing;
    end if;

    if v_prev_sheet is not null then
      if v_prev_hash = v_hash then
        v_carried := v_carried || v_num;
        if exists (select 1 from sheet_progress
                    where sheet_id = v_prev_sheet and qty_done > v_qty) then
          v_clamped := v_clamped || v_num;
        end if;
      else
        v_reset := v_reset || v_num;
      end if;
    end if;
  end loop;

  -- delivery_extras.sql: remember that this version listed its extras (even none),
  -- so the phone can tell "no extras" from "uploaded before extras existed"
  if v_listed then
    insert into work_order_extras (work_order_id, extras) values (v_wo, v_extras)
    on conflict (work_order_id) do nothing;
  end if;

  -- sheets on the old version that aren't on the new one
  if v_prev_wo is not null then
    select coalesce(array_agg(sheet_number order by sheet_number), '{}') into v_removed
      from sheets
     where work_order_id = v_prev_wo
       and not (sheet_number = any(v_seen));
  end if;

  -- ---- warnings, not errors --------------------------------------------
  if nullif(payload->>'total_items','') is not null
     and (payload->>'total_items')::int <> v_sum then
    v_warnings := v_warnings || format(
      'The sheets add up to %s pieces, but the work order says %s in total.',
      v_sum, payload->>'total_items');
  end if;
  if v_placeholder then
    v_warnings := v_warnings || format(
      '%s isn''t in the Monday sync yet. Saved anyway; it links up when Monday catches up.',
      v_project);
  end if;

  return jsonb_build_object(
    'ok',                 true,
    'project_id',         v_project,
    'job_id',             v_job,
    'work_order_id',      v_wo,
    'version',            v_version,
    'file_folder',        format('%s/v%s', v_project, v_version),
    'sheets',             jsonb_array_length(payload->'sheets'),
    'pieces',             v_sum,
    'carried_forward',    to_jsonb(v_carried),
    'reset_by_change',    to_jsonb(v_reset),
    'clamped_to_new_qty', to_jsonb(v_clamped),
    'removed',            to_jsonb(v_removed),
    'warnings',           to_jsonb(v_warnings),
    'extras',             v_extras,
    'extras_listed',      v_listed
  );
end;
$$;
revoke all on function upload_work_order(jsonb) from public, anon;
grant execute on function upload_work_order(jsonb) to authenticated, service_role;


-- ---------------------------------------------------------------------
-- 4. What's ready: Metal waits on Metal-Cut; Metal-Cut on Ready for cut
--    (v_ready_to_work as partial_sends.sql left it, with the hold above)
-- ---------------------------------------------------------------------
create or replace view v_ready_to_work with (security_invoker = true) as
with recursive ancestors as (
  select key as dept, predecessor as anc, 1 as depth
    from departments where predecessor is not null
  union all
  select a.dept, d.predecessor, a.depth + 1
    from ancestors a join departments d on d.key = a.anc
   where d.predecessor is not null
)
select
  sp.department,
  s.id  as sheet_id,
  j.id  as job_id,
  greatest(g.available - sp.qty_done, 0) as ready,
  g.available,
  case when sp.qty_done < sp.qty_required and g.available <= sp.qty_done then
    array_remove(array[
      case when up.department is not null and up.qty_done <= sp.qty_done then up.department end,
      case when fc.present and fc.sent <= sp.qty_done then 'full_custom' end,              -- 17 Nov
      case when mt.present and not mt.at_arrow and mt.lim <= sp.qty_done then mt.wait end
    ], null)
  else '{}'::text[] end as waiting_on,
  coalesce(mt.at_arrow, false) and sp.qty_done < sp.qty_required as at_arrow,
  coalesce(ho.held, false) as held_for_handoff
from sheet_progress sp
join sheets s      on s.id = sp.sheet_id
join work_orders w on w.id = s.work_order_id and w.is_current
join jobs j        on j.id = w.job_id and j.is_active
cross join lateral (
  -- 14 Dec (metal_cut.sql): is Metal waiting on Metal-Cut (the switch on)?
  select coalesce((select d.predecessor = 'metal_cut' from departments d where d.key = 'metal'), false) as gated
) mcg
left join lateral (
  -- nearest wood stage before this one that the sheet has
  select pre.department, pre.qty_done
    from ancestors a
    join sheet_progress pre on pre.sheet_id = sp.sheet_id and pre.department = a.anc
   where a.dept = sp.department
   order by a.depth
   limit 1
) up on true
left join lateral (
  -- the cabinet: Sanding, Finishing and Assembly / QC get what Full Custom has sent (17 Nov: pieces, not the whole sheet)
  select true as present, coalesce((select x.sent from sent_so_far(s.id, 'full_custom') x), 0) as sent
    from sheet_progress f
   where sp.department in ('sanding', 'finishing', 'assembly_qc')
     and f.sheet_id = sp.sheet_id and f.department = 'full_custom'
) fc on true
left join lateral (
  -- the metal: Assembly / QC waits for paint or Arrow; Metal paint waits for Metal's send
  select true as present, x.route, x.at_arrow,
         case when sp.department = 'metal_paint' then case when x.route = 'paint' then sp.qty_required else 0 end
              when x.at_arrow or x.route is null then 0
              when x.route = 'paint' then coalesce(x.paint_done, 0)
              else x.metal_done end as lim,
         case when sp.department = 'assembly_qc' and x.route = 'paint' then 'metal_paint' else 'metal' end as wait
    from (
      select m.qty_done as metal_done,
             (select c.route from current_send(s.id, 'metal') c) as route,
             (select p.qty_done from sheet_progress p where p.sheet_id = s.id and p.department = 'metal_paint') as paint_done,
             exists (select 1 from outside_jobs o
                      where o.job_id = j.id and o.returned_on is null and o.voided_at is null
                        and s.sheet_number = any (o.sheet_numbers)) as at_arrow
        from sheet_progress m
       where sp.department in ('assembly_qc', 'metal_paint')
         and m.sheet_id = sp.sheet_id and m.department = 'metal'
    ) x
) mt on true
left join lateral (
  -- 2 Oct: Milling, Metal and Full Custom don't see a job until Monday says it's handed off,
  -- unless the department has already counted on it (then it stays until it's done).
  -- Same jobs as the office's Handoffs list. Unknown (null) is never held; test jobs never are.
  -- 14 Dec (metal_cut.sql): Metal-Cut gets a job once Monday's Metal Status reads Ready for cut or later, not
  -- at Handed Off. A sheet that goes through Metal-Cut (Metal waits on it) isn't held from Metal for the handoff.
  select true as held
   where not j.is_test
     and ((sp.department in ('milling', 'full_custom') and j.handed_off is false)
       or (sp.department = 'metal' and j.handed_off is false
           and not (mcg.gated and exists (select 1 from sheet_progress c where c.sheet_id = sp.sheet_id and c.department = 'metal_cut')))
       or (sp.department = 'metal_cut' and metal_cut_waits_on_monday(j.monday_stages ->> 'metal')))
     and not exists (select 1 from sheet_progress p2 join sheets s2 on s2.id = p2.sheet_id
                      where s2.work_order_id = w.id and p2.department = sp.department and p2.qty_done > 0)
) ho on true
cross join lateral (
  select least(coalesce(up.qty_done, sp.qty_required),
               case when fc.present then fc.sent else sp.qty_required end,
               case when mt.present then mt.lim else sp.qty_required end,
               case when ho.held then 0 else sp.qty_required end,
               sp.qty_required) as available
) g;

revoke all on v_ready_to_work from anon;
grant select on v_ready_to_work to authenticated;


-- ---------------------------------------------------------------------
-- 5. Pace and the floor TV count Metal-Cut in pieces, like Metal
--    (v_pace_units and pace_report() as pace.sql left them, tv_snapshot()
--    as qc_floor.sql left it; only the list of departments counted in
--    pieces changes)
-- ---------------------------------------------------------------------
create or replace view v_pace_units as
select
  sp.id           as progress_id,
  sp.sheet_id,
  sp.department,
  sp.qty_required,
  sp.qty_done,
  s.sheet_number,
  s.item_code,
  s.created_at    as sheet_created_at,
  w.job_id,
  w.is_current,
  j.project_id,
  j.is_active,
  j.delivery_date,
  case when sp.department in ('metal_cut', 'metal', 'full_custom', 'metal_paint') then 'pieces' else 'sqft' end as measure,
  sz.sqft_each,
  -- the main measure for one piece: square feet, or 1 for a piece
  case
    when sp.department in ('metal_cut', 'metal', 'full_custom', 'metal_paint') then 1
    when sp.department = 'assembly_qc' and not f.has_wood then 0
    else coalesce(sz.sqft_each, 0)
  end::numeric as main_each,
  -- the second number beside it: cabinets (Sanding, Finishing) or pieces without a top (Assembly / QC)
  case
    when sp.department in ('sanding', 'finishing') and f.has_fc then 1
    when sp.department = 'assembly_qc' and not f.has_wood then 1
    else 0
  end as extra_each,
  (sp.department in ('milling', 'cnc', 'sanding', 'finishing', 'assembly_qc')
     and not (sp.department = 'assembly_qc' and not f.has_wood)
     and not (sp.department in ('sanding', 'finishing') and f.has_fc)
     and sz.sqft_each is null) as no_size
from sheet_progress sp
join sheets s      on s.id = sp.sheet_id
join work_orders w on w.id = s.work_order_id
join jobs j        on j.id = w.job_id and not j.is_test
join departments d on d.key = sp.department and not d.log_only
cross join lateral (
  select exists (select 1 from sheet_progress x where x.sheet_id = sp.sheet_id
                  and x.department in ('milling', 'cnc', 'sanding', 'finishing')) as has_wood,
         exists (select 1 from sheet_progress x where x.sheet_id = sp.sheet_id
                  and x.department = 'full_custom') as has_fc
) f
cross join lateral (
  select case when inv_inches(s.width) > 0 and coalesce(inv_inches(s.length), inv_inches(s.width)) > 0
              then round(inv_inches(s.width) * coalesce(inv_inches(s.length), inv_inches(s.width)) / 144, 3) end as sqft_each
) sz;
revoke all on v_pace_units from anon, authenticated;

create or replace function pace_report(p_weeks int default 4)
returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare
  v_this   date := pace_week(now());
  v_from   date;
  v_first  date;
  v_used   int;
  v_fb     boolean := to_regclass('public.v_finish_by_days') is not null;
  v_fbdays jsonb := '{}';
  d        record;
  v_depts  jsonb := '[]';
  v_pace   numeric; v_pace_x numeric;
  v_one    jsonb;
begin
  if not office_ok() then
    raise exception 'Only a manager can see pace.' using errcode = 'insufficient_privilege';
  end if;
  if p_weeks is null or p_weeks < 1 or p_weeks > 26 then
    raise exception 'Weeks must be from 1 to 26.';
  end if;
  v_from := v_this - 7 * p_weeks;

  -- weeks with tablet counts to go on: not before the first week anything was counted
  select min(week_start) into v_first from v_pace_done;
  v_used := case when v_first is null then 0 else least(p_weeks, greatest((v_this - greatest(v_first, v_from)) / 7, 0)) end;

  if v_fb then
    execute 'select coalesce(jsonb_object_agg(department, days), ''{}'') from v_finish_by_days' into v_fbdays;
  end if;

  for d in
    select dp.key, dp.name, dp.sort_order, s.days as schedule, s.set_by_name, s.set_at, s.changes
      from departments dp
      left join v_pace_schedules s on s.department = dp.key
     where not dp.log_only
     order by dp.sort_order
  loop
    select case when v_used > 0 then round(coalesce(sum(main), 0) / v_used, 1) end,
           case when v_used > 0 then round(coalesce(sum(extra), 0)::numeric / v_used, 1) end
      into v_pace, v_pace_x
      from v_pace_done where department = d.key and week_start >= v_this - 7 * v_used and week_start < v_this;

    select jsonb_build_object(
      'key', d.key,
      'name', d.name,
      'measure', case when d.key in ('metal_cut', 'metal', 'full_custom', 'metal_paint') then 'pieces' else 'sqft' end,
      'extra_label', case when d.key in ('sanding', 'finishing') then 'cabinets'
                          when d.key = 'assembly_qc' then 'pieces without a top' end,
      'schedule', to_jsonb(d.schedule),
      'schedule_set_by', d.set_by_name,
      'schedule_set_at', d.set_at,
      'schedule_changes', d.changes,
      'pace', v_pace,
      'pace_extra', v_pace_x,
      'this_week', (select round(coalesce(sum(main), 0), 1) from v_pace_done where department = d.key and week_start = v_this),
      'this_week_extra', (select coalesce(sum(extra), 0) from v_pace_done where department = d.key and week_start = v_this),
      'weekly', (select jsonb_agg(jsonb_build_object('week', wk, 'main', round(coalesce(x.main, 0), 1), 'extra', coalesce(x.extra, 0)) order by wk)
                   from generate_series(v_this - 56, v_this, interval '7 days') g(wkt)
                   cross join lateral (select g.wkt::date as wk) w
                   left join lateral (select sum(main) as main, sum(extra) as extra from v_pace_done
                                       where department = d.key and week_start = w.wk) x on true),
      'ready', (select round(coalesce(sum(r.ready * u.main_each), 0), 1) from v_ready_to_work r
                  join v_pace_units u on u.sheet_id = r.sheet_id and u.department = r.department
                 where r.department = d.key and u.is_active and u.is_current),
      'ready_extra', (select coalesce(sum(r.ready * u.extra_each), 0) from v_ready_to_work r
                  join v_pace_units u on u.sheet_id = r.sheet_id and u.department = r.department
                 where r.department = d.key and u.is_active and u.is_current),
      'ready_sheets', (select count(*) from v_ready_to_work r
                  join v_pace_units u on u.sheet_id = r.sheet_id and u.department = r.department
                 where r.department = d.key and u.is_active and u.is_current and r.ready > 0),
      'backlog', (select round(coalesce(sum(left_main), 0), 1) from v_pace_backlog where department = d.key),
      'backlog_extra', (select coalesce(sum(left_extra), 0) from v_pace_backlog where department = d.key),
      'no_size_sheets', (select count(*) from v_pace_units u
                          where u.department = d.key and u.is_active and u.is_current and u.no_size and u.qty_done < u.qty_required),
      'wait_days', (select pace_wmedian(array_agg(wait_days), array_agg(weight)) from v_pace_times
                     where department = d.key and wait_days is not null and first_at >= (v_from::timestamp at time zone 'America/Indiana/Indianapolis')),
      'wait_sheets', (select count(*) from v_pace_times
                     where department = d.key and wait_days is not null and first_at >= (v_from::timestamp at time zone 'America/Indiana/Indianapolis')),
      'work_days', (select pace_wmedian(array_agg(work_days), array_agg(weight)) from v_pace_times
                     where department = d.key and work_days is not null and done_at >= (v_from::timestamp at time zone 'America/Indiana/Indianapolis')),
      'work_sheets', (select count(*) from v_pace_times
                     where department = d.key and work_days is not null and done_at >= (v_from::timestamp at time zone 'America/Indiana/Indianapolis')),
      'waiting', coalesce((select jsonb_agg(x order by x->>'ready_at') from (
                   select jsonb_build_object('job_id', t.job_id, 'project_id', t.project_id, 'sheet_number', t.sheet_number,
                            'item_code', t.item_code, 'ready_at', t.ready_at,
                            'main', round(r.ready * t.main_each, 1), 'extra', r.ready * t.extra_each,
                            'ready_days', pace_workdays(t.ready_at, now(), t.schedule)) as x
                     from v_pace_times t
                     join v_ready_to_work r on r.sheet_id = t.sheet_id and r.department = t.department
                    where t.department = d.key and t.is_active and t.is_current and r.ready > 0 and t.qty_done = 0
                      and t.ready_at is not null
                    order by t.ready_at limit 5) q), '[]'),
      'late', case when not v_fb or coalesce(v_pace, 0) <= 0 or not (v_fbdays ? d.key) then '[]'::jsonb else
                coalesce((select jsonb_agg(x order by x->>'finish_by') from (
                   select jsonb_build_object('job_id', b.job_id, 'project_id', b.project_id,
                            'finish_by', b.delivery_date - (v_fbdays->>d.key)::int,
                            'clears_on', pace_clears_on(b.ahead_main, v_pace),
                            'left_extra', b.left_extra) as x
                     from v_pace_backlog b
                    where b.department = d.key and b.delivery_date is not null
                      and pace_clears_on(b.ahead_main, v_pace) > b.delivery_date - (v_fbdays->>d.key)::int) q), '[]') end
    ) into v_one;
    v_depts := v_depts || v_one;
  end loop;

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
revoke all on function pace_report(int) from public, anon;
grant execute on function pace_report(int) to authenticated;

CREATE OR REPLACE FUNCTION public.tv_snapshot(p_key text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_hash  text;
  v_today date := local_today();
  v_alert int;
  v_out   jsonb;
  tz      constant text := 'America/Indiana/Indianapolis';
  v_week  date;
  v_first date;
  v_used  int;
begin
  select value #>> '{}' into v_hash from app_settings where key = 'secret_tv_key_hash';
  if v_hash is null or nullif(p_key, '') is null or encode(sha256(convert_to(p_key, 'UTF8')), 'hex') <> v_hash then
    return jsonb_build_object('ok', false,
      'reason', 'This TV link isn''t valid any more. Make a new one on the office page (Setup → TV link) and open it on this screen.');
  end if;
  select coalesce((select (value #>> '{}')::int from app_settings where key = 'arrow_alert_days'), 14) into v_alert;

  with live as (
    select key, name, sort_order from departments where is_live and not log_only
  ),
  r as (      -- every live-department count on real, active, linked jobs
    select j.id as job_id, j.project_id, j.name as job_name, j.delivery_date, j.materials_ordered,
           sp.department, sp.qty_done, sp.qty_required, coalesce(rw.ready, 0) as ready
      from sheet_progress sp
      join live l        on l.key = sp.department
      join sheets s      on s.id = sp.sheet_id
      join work_orders w on w.id = s.work_order_id and w.is_current
      join jobs j        on j.id = w.job_id and j.is_active and not j.is_test and j.monday_item_id is not null
      left join v_ready_to_work rw on rw.sheet_id = sp.sheet_id and rw.department = sp.department
  ),
  per_job as (
    select job_id, project_id, job_name, delivery_date, materials_ordered,
           sum(qty_required - qty_done) as left_n, sum(qty_done) as done_n, sum(qty_required) as total_n
      from r group by job_id, project_id, job_name, delivery_date, materials_ordered
  ),
  on_floor as (select * from per_job where left_n > 0),
  per_dept as (
    select l.key, l.name, l.sort_order,
           coalesce(sum(r.qty_required - r.qty_done), 0) as left_n,
           coalesce(sum(r.ready), 0) as ready_n,
           count(distinct r.job_id) filter (where r.qty_done < r.qty_required) as jobs_n
      from live l left join r on r.department = l.key
     group by l.key, l.name, l.sort_order
  ),
  open_flags as (
    select f.job_id, f.level, f.note, f.department, d.name as department_name, j.project_id, j.name as job_name
      from flags f join jobs j on j.id = f.job_id
      left join departments d on d.key = f.department
     where f.cleared_at is null and not f.is_test and j.is_active
       and (f.department is null or f.department in (select key from live))
  ),
  tbl as (      -- still worked out: the attention list's materials line comes from it
    select o.*, (o.delivery_date - v_today) as days
      from on_floor o
     order by o.delivery_date nulls last, o.project_id
     limit 15
  ),
  attention as (
    select 1 as ord, p.raised_at as at,
           left(format('%s%s · %s: %s', j.project_id, coalesce(' sheet ' || p.sheet_number, ''), d.name, p.body), 160) as text,
           'stopped' as kind
      from problems p join jobs j on j.id = p.job_id join departments d on d.key = p.department
     where p.status = 'open' and p.work_stopped and not p.is_test and j.is_active
       and p.department in (select key from live)
    union all
    select 2, o.sent_at,
           format('%s at Arrow %s days — %s', j.project_id, v_today - o.sent_on,
                  coalesce(o.description, 'sheet' || case when cardinality(o.sheet_numbers) = 1 then ' ' else 's ' end
                                          || array_to_string(o.sheet_numbers, ', '))),
           'arrow'
      from outside_jobs o join jobs j on j.id = o.job_id
     where o.returned_on is null and o.voided_at is null and not o.is_test and not coalesce(o.waiting, false)
       and v_today - o.sent_on > v_alert
    union all
    select 3, null, format('%s — materials not marked ordered in Monday, due in %s days', t.project_id, t.days), 'materials'
      from tbl t where not t.materials_ordered and t.days <= 14
  )
  select jsonb_build_object(
    'ok', true,
    'site', which_database(),          -- which_database.sql (17 Nov): the floor TV's second lock
    'generated_at', now(),
    'today', v_today,
    'arrow_alert_days', v_alert,
    'live', coalesce((select jsonb_agg(jsonb_build_object('key', key, 'name', name, 'left', left_n, 'ready', ready_n, 'jobs', jobs_n)
                                       order by sort_order) from per_dept), '[]'::jsonb),
    'donut', jsonb_build_object(
       'finished', (select coalesce(sum(qty_done), 0) from r where job_id in (select job_id from on_floor)),
       'ready',    (select coalesce(sum(ready), 0) from r where job_id in (select job_id from on_floor)),
       'total',    (select coalesce(sum(qty_required), 0) from r where job_id in (select job_id from on_floor))),
    'critical', coalesce((select jsonb_agg(jsonb_build_object('project_id', project_id, 'job_name', job_name, 'note', note,
                                                              'department', department_name) order by project_id)
                            from open_flags where level = 'critical'), '[]'::jsonb),
    'attention', coalesce((select jsonb_agg(jsonb_build_object('kind', kind, 'text', text) order by ord, at nulls last)
                             from attention), '[]'::jsonb)
  ) into v_out;

  -- ---- tv_pace.sql: pace, work stopped, going out ----
  v_week := pace_week(now());
  select min(week_start) into v_first from v_pace_done;
  v_used := case when v_first is null then 0
                 else least(4, greatest((v_week - greatest(v_first, v_week - 28)) / 7, 0)) end;

  v_out := v_out || jsonb_build_object(
    'version', 4,
    'pace_weeks', v_used,
    'pace', coalesce((
      with done as (
        select department,
               sum(main) filter (where week_start = v_week) as this_week,
               sum(main) filter (where week_start >= v_week - 7 * v_used and week_start < v_week) as before
          from v_pace_done where week_start >= v_week - 28
         group by department)
      select jsonb_agg(jsonb_build_object(
               'key', d.key, 'name', d.name,
               'measure', case when d.key in ('metal_cut', 'metal', 'full_custom', 'metal_paint') then 'pieces' else 'sqft' end,
               'this_week', round(coalesce(x.this_week, 0), 1),
               'usual', case when v_used > 0 then round(coalesce(x.before, 0) / v_used, 1) end,
               'days', to_jsonb(s.days)) order by d.sort_order)
        from departments d
        left join done x on x.department = d.key
        left join v_pace_schedules s on s.department = d.key
       where d.is_live and not d.log_only), '[]'::jsonb),

    'stopped', coalesce((
      select jsonb_agg(jsonb_build_object('project_id', j.project_id, 'job_name', j.name, 'sheet_number', p.sheet_number,
                                          'department', d.name, 'body', left(p.body, 200)) order by p.raised_at)
        from problems p join jobs j on j.id = p.job_id join departments d on d.key = p.department
       where p.status = 'open' and p.work_stopped and not p.is_test and not j.is_test and j.is_active
         and d.is_live and not d.log_only), '[]'::jsonb),

    'trips', coalesce((
      select jsonb_agg(jsonb_build_object('kind', t.kind, 'project_id', t.project_id, 'job_name', t.job_name,
                                          'date', t.on_day, 'time', t.at_time, 'ready', t.grp = 2, 'done_at', t.done_at)
                       order by t.on_day, t.grp, t.sort_at)
        from (select * from (select l.kind, j.project_id, j.name as job_name,
                     case when l.completed_at is not null then 0 when l.kind in ('delivery', 'dock') then 1 else 2 end as grp,
                     case when l.completed_at is not null then (l.completed_at at time zone tz)::date
                          when l.kind in ('delivery', 'dock') then (l.scheduled_for at time zone tz)::date
                          else v_today end as on_day,
                     case when l.completed_at is null and l.kind in ('delivery', 'dock') then to_char(l.scheduled_for at time zone tz, 'FMHH12:MI') end as at_time,
                     case when l.completed_at is not null then to_char(l.completed_at at time zone tz, 'FMHH12:MI') end as done_at,
                     coalesce(l.completed_at, l.scheduled_for, l.ready_at) as sort_at
                from loadouts l join jobs j on j.id = l.job_id
               where l.voided_at is null and not l.is_test and not j.is_test
                 and (   (l.completed_at is not null and (l.completed_at at time zone tz)::date = v_today)
                      or (l.completed_at is null and l.kind in ('delivery', 'dock') and l.scheduled_for is not null
                          and (l.scheduled_for at time zone tz)::date between v_today and v_today + 6)
                      or (l.completed_at is null and l.kind not in ('delivery', 'dock') and l.pickup_steps and l.ready_at is not null))

               union all
               select 'delivery', coalesce(j.project_id, 'Task'), left(coalesce(nullif(k.for_text, '') || ': ', '') || k.what, 80),
                      1, (k.scheduled_for at time zone tz)::date, to_char(k.scheduled_for at time zone tz, 'FMHH12:MI'), null, k.scheduled_for
                 from delivery_tasks k left join jobs j on j.id = k.job_id
                where k.voided_at is null and k.done_at is null and not k.is_test and not coalesce(j.is_test, false)
                  and (k.scheduled_for at time zone tz)::date between v_today and v_today + 6) u
               order by on_day, grp, sort_at
               limit 12) t), '[]'::jsonb),

    -- tv_photos.sql: in its new home. The gate's rows in round order; no image data here.
    'home', coalesce((
      select jsonb_agg(jsonb_build_object('id', h.photo_id, 'project_id', h.project_id, 'delivered_on', h.delivered_on,
                                          'tables', h.tables) order by h.ord)
        from tv_home_pictures() h), '[]'::jsonb),

    -- tv_coming.sql: coming up. The next 10 jobs on the floor by Monday's delivery date,
    -- today or later: the PROJ number, the job's name and the date, nothing else.
    'coming', coalesce((
      select jsonb_agg(jsonb_build_object('project_id', c.project_id, 'job_name', c.name, 'delivery_date', c.delivery_date)
                       order by c.delivery_date, c.project_id)
        from (select j.project_id, j.name, j.delivery_date
                from jobs j
               where j.is_active and not j.is_test and j.monday_item_id is not null
                 and j.delivery_date is not null and j.delivery_date >= v_today
               order by j.delivery_date, j.project_id
               limit 10) c), '[]'::jsonb)
  );
  -- qc_floor.sql (13 Dec): QC n of m for each job on Coming up, only while QC is switched on
  if qc_on() then
    v_out := v_out || jsonb_build_object('qc', coalesce((
      select jsonb_object_agg(j.project_id, jsonb_build_object('passed', (x.q ->> 'passed')::int, 'of', (x.q ->> 'of')::int))
        from jsonb_array_elements(v_out -> 'coming') c
        join jobs j on j.project_id = c ->> 'project_id' and j.is_active and not j.is_test and j.monday_item_id is not null
        cross join lateral (select qc_progress(j.id) as q) x
       where x.q is not null and (x.q ->> 'of')::int > 0), '{}'::jsonb));
  end if;
  return v_out;
end $function$;
revoke all on function tv_snapshot(text) from public;
grant execute on function tv_snapshot(text) to anon, authenticated;

-- ---------------------------------------------------------------------
-- 6. Monday: Metal-Cut rolls into the Metal Status column. The catch-up
--    reads Welding, At Powdercoat and At Paint as Metal-Cut done, and
--    Done as both done (suggest_stage_departments() as catch_up.sql left
--    it, with the metal column's stages). A label's departments already
--    in the map change only where they are still the old suggestion.
-- ---------------------------------------------------------------------
create or replace function suggest_stage_departments(p_key text, p_label text) returns text[]
language sql immutable as $$
  select case
    when p_label is null then '{}'::text[]
    when p_key = 'wood' then case
      when lower(p_label) ~ '\m(done|complete|completed)\M' then array['milling','cnc','sanding','finishing']
      when lower(p_label) ~ 'finish'                         then array['milling','cnc','sanding']
      when lower(p_label) ~ 'sand'                           then array['milling','cnc']
      when lower(p_label) ~ '\mcnc\M'                        then array['milling']
      else '{}'::text[] end
    when p_key = 'metal' then case                           -- 14 Dec: Metal-Cut first, then Metal
      when lower(p_label) ~ '\m(done|complete|completed)\M' then array['metal_cut','metal']
      when lower(p_label) ~ '\m(weld|welding|powder ?coat|paint)' then array['metal_cut']
      else '{}'::text[] end
    when lower(p_label) ~ '\m(done|complete|completed)\M' then case p_key
      when 'full_custom' then array['full_custom']
      when 'assembly_qc' then array['assembly_qc']
      else '{}'::text[] end
    else '{}'::text[] end;
$$;

update monday_stage_map m
   set departments = suggest_stage_departments(m.column_key, m.label)
 where m.column_key = 'metal'
   and m.departments is distinct from suggest_stage_departments(m.column_key, m.label)
   and (m.departments = '{}'::text[]
        or (m.departments = array['metal'] and lower(m.label) ~ '\m(done|complete|completed)\M'));


-- ---------------------------------------------------------------------
-- 7. The Metal-Cut login, on the Dragon's computer
-- ---------------------------------------------------------------------
-- The Dragon's machine files and its nesting answer to my_machine() = 'bendtech'. A machine's own login (no profile)
-- still gets its machine; now a supervisor login in Metal-Cut gets the Bend-Tech too (my_machine() as machine_files.sql
-- left it, plus that). Managers keep their access through the functions, as before.
create or replace function my_machine() returns text
language sql stable security definer set search_path = public as $$
  select coalesce(
    (select m.machine from machine_logins m
      where m.user_id = auth.uid() and not exists (select 1 from profiles p where p.id = m.user_id)),
    (select 'bendtech' from profiles p
      where p.id = auth.uid() and p.active and p.role = 'supervisor' and not p.look_up and 'metal_cut' = any(p.departments)));
$$;
revoke all on function my_machine() from public, anon;
grant execute on function my_machine() to authenticated;

-- SQL Editor only:  select set_metal_cut_login('address');   (make the login first: Authentication, Add user)
-- It becomes a supervisor login with the Metal-Cut department and nothing else.  To take it away:
--   select set_metal_cut_login('address', false);
-- 15 Dec (Luke): the Bend-Tech's own machine login may become the Metal-Cut login, so the Dragon's computer keeps the
-- login it is signed in with. With a profile it is a person's login: my_machine() answers bendtech for it through
-- Metal-Cut, not through machine_logins, whose row stays as history. The Homag's login is still refused.
create or replace function set_metal_cut_login(p_email text, p_on boolean default true, p_name text default 'Metal-Cut') returns text
language plpgsql security definer set search_path = public as $$
declare v_user uuid; v profiles;
begin
  select id into v_user from auth.users where lower(email) = lower(btrim(coalesce(p_email, '')));
  if v_user is null then
    raise exception 'No login has the address %. Make it in Supabase first (Authentication, Add user, Auto Confirm ticked), then run this again.', p_email;
  end if;
  select * into v from profiles where id = v_user;
  if not coalesce(p_on, true) then
    if v.id is null or not ('metal_cut' = any(v.departments)) then return 'That login isn''t in Metal-Cut. Nothing was changed.'; end if;
    update profiles set departments = array_remove(departments, 'metal_cut'), updated_at = now() where id = v_user;
    return format('%s is no longer in Metal-Cut. It can''t get the Bend-Tech''s files any more.', v.full_name);
  end if;
  if exists (select 1 from machine_logins where user_id = v_user and machine <> 'bendtech') and v.id is null then
    raise exception 'That is the Homag''s own login. Metal-Cut needs a login of its own, or the Bend-Tech''s.';
  end if;
  if to_regclass('public.lumber_logins') is not null
     and exists (select 1 from lumber_logins where user_id = v_user and active) then
    raise exception 'That is the Lumber login. Metal-Cut needs a login of its own.';
  end if;
  if v.id is null then
    insert into profiles (id, full_name, role, departments) values (v_user, coalesce(nullif(btrim(p_name), ''), 'Metal-Cut'), 'supervisor', '{metal_cut}');
  else
    if v.role in ('manager', 'admin') then raise exception '% is a manager. Metal-Cut needs a login of its own.', v.full_name; end if;
    if v.look_up then raise exception '% is a look-up login. Metal-Cut needs a login of its own.', v.full_name; end if;
    if v.schedules_deliveries then raise exception '% schedules deliveries. Metal-Cut needs a login of its own.', v.full_name; end if;
    if cardinality(array_remove(v.departments, 'metal_cut')) > 0 or cardinality(v.look_departments) > 0 then
      raise exception '% works in or looks at another department on the tablet. Metal-Cut needs a login of its own.', v.full_name;
    end if;
    update profiles set departments = '{metal_cut}', active = true, updated_at = now() where id = v_user;
  end if;
  return format('%s is the Metal-Cut login%s: on the Dragon''s computer it opens the tablet app with Work orders, Files and Nest, and gets the Bend-Tech''s files.',
                coalesce(v.full_name, nullif(btrim(p_name), ''), 'Metal-Cut'),
                case when v.id is null and exists (select 1 from machine_logins where user_id = v_user and machine = 'bendtech')
                     then ' (it was the Bend-Tech''s machine login)' else '' end);
end $$;


-- ---------------------------------------------------------------------
-- 8. For the pages
-- ---------------------------------------------------------------------
-- the tablet app asks once it signs in: is Metal-Cut on, is nesting on, may this login see the Dragon's counts (dragon:
-- the Metal-Cut login or a manager), and does it pick up the Bend-Tech's files (files: the Files and Nest tabs)
create or replace function metal_cut_status() returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object('on', metal_cut_on(), 'nest', metal_nest_on(), 'dragon', metal_who() is not null,
                            'files', coalesce(my_machine() = 'bendtech', false));
$$;

-- the Dragon's count beside each sheet on Metal-Cut's tablet: every part read from that item's Dragon part files on
-- the Dragon's computer (metal_parts, by job and item code), how many the job needs and how many are cut, on the
-- Dragon or by hand. A job with no part files has no line; Jesse still sends it on by hand.
create or replace function metal_cut_dragon() returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  if metal_who() is null then
    raise exception 'Only the Metal-Cut login or a manager sees the Dragon''s counts.' using errcode = 'insufficient_privilege';
  end if;
  return jsonb_build_object('nest', metal_nest_on(), 'sheets', coalesce((
    select jsonb_agg(jsonb_build_object('sheet_id', x.sheet_id, 'parts', x.parts, 'needed', x.needed, 'cut', x.cut,
                                        'in_nest', x.in_nest, 'list', x.list) order by x.sheet_id)
      from (select s.id as sheet_id, count(*)::int as parts, sum(p.qty_needed)::int as needed,
                   sum(least(p.cut_dragon + p.cut_hand, p.qty_needed))::int as cut, sum(p.in_nest)::int as in_nest,
                   jsonb_agg(jsonb_build_object('part', p.part_name, 'tube', p.material_name, 'needed', p.qty_needed,
                                                'cut', least(p.cut_dragon + p.cut_hand, p.qty_needed), 'in_nest', p.in_nest)
                             order by p.part_name) as list
              from sheets s
              join work_orders w on w.id = s.work_order_id and w.is_current
              join jobs j on j.id = w.job_id and j.is_active and j.retired_at is null
              join v_metal_parts p on p.project_id = j.project_id and lower(btrim(p.item_id)) = lower(btrim(s.item_code))
             where exists (select 1 from sheet_progress sp where sp.sheet_id = s.id and sp.department in ('metal_cut', 'metal'))
             group by s.id) x), '[]'::jsonb));
end $$;

revoke all on function metal_cut_on() from public, anon;
revoke all on function metal_cut_applies(uuid) from public, anon, authenticated;
revoke all on function metal_cut_waits_on_monday(text) from public, anon;
revoke all on function metal_cut_not_cut_yet(text) from public, anon, authenticated;
revoke all on function metal_cut_go(boolean, text) from public, anon, authenticated;
revoke all on function metal_cut_switch(boolean) from public, anon, authenticated;
revoke all on function set_metal_cut_login(text, boolean, text) from public, anon, authenticated;
revoke all on function metal_cut_status() from public, anon;
revoke all on function metal_cut_dragon() from public, anon;
grant execute on function metal_cut_on() to authenticated;
grant execute on function metal_cut_waits_on_monday(text) to authenticated;
grant execute on function metal_cut_status() to authenticated;
grant execute on function metal_cut_dragon() to authenticated;
revoke all on function suggest_stage_departments(text, text) from public, anon;
grant execute on function suggest_stage_departments(text, text) to authenticated;

-- ---------------------------------------------------------------------
-- 8b. check_finish_by() as finish_by.sql left it, counting the departments
--     with a done-by number instead of expecting 7 (Metal-Cut is the 8th)
-- ---------------------------------------------------------------------
create or replace function check_finish_by()
returns table (step int, check_name text, result text, if_it_failed text)
language plpgsql set search_path = public as $$   -- not security definer: it switches role to test as each login
declare
  k       int := (select count(*) from departments where not log_only and key <> 'metal_paint');   -- 14 Dec (metal_cut.sql): every counted department, not a number
  res     jsonb := '[]';
  sup     uuid;  sup_dept text;  tst uuid;  mgr uuid;
  v_job   uuid;  v_nodate uuid;  v_test uuid;  v_wo uuid;  s1 uuid;  s2 uuid;
  v_deliv date;  v_mill int;
  n       int;   m int;
  ok      boolean;
  msg     text;
  v       jsonb;
  t       text;
begin
  select p.id, (select d from unnest(p.departments) d where d in (select key from departments where not log_only) limit 1)
    into sup, sup_dept
    from profiles p
   where p.role = 'supervisor' and p.active and not p.is_test
     and exists (select 1 from departments d where d.key = any(p.departments) and not d.log_only)
   limit 1;
  select id into tst from profiles where is_test and role = 'supervisor' and active limit 1;
  select id into mgr from profiles where role in ('manager', 'admin') and active limit 1;

  -- ---- 1: the numbers are there --------------------------------------------
  select count(*), string_agg(format('%s %s', department, days), ', ' order by sort_order)
    into n, msg from v_finish_by_days;
  ok := n = k and not exists (select 1 from v_finish_by_days where department = 'delivery');
  res := res || check_row(1, 'Every counted department has a finish-by number (Delivery keeps the delivery date)', ok,
    format('Expected %s departments; found %s: %s.', k, n, coalesce(msg, 'none')));

  if sup is null or mgr is null then
    res := res || check_row(2, 'A supervisor and a manager have logins', false,
      concat_ws(' ', case when sup is null then 'No real supervisor with a counted department.' end, case when mgr is null then 'No manager.' end));
    return query select (x->>'step')::int, x->>'name', x->>'result', x->>'msg' from jsonb_array_elements(res) x;
    return;
  end if;

  begin    -- everything below is undone at the end, whatever happens
    -- a delivery date chosen so that Milling's date falls on a Saturday
    select days into v_mill from v_finish_by_days where department = 'milling';
    v_deliv := local_today() + 30;
    v_deliv := v_deliv + ((6 - extract(dow from v_deliv - v_mill)::int + 7) % 7);
    insert into jobs (monday_item_id, project_id, name, is_active, phase, delivery_date)
      values (-999985, 'FINISHCHECK', 'Finish-by check - undone automatically', true, 'In Production', v_deliv)
      returning id into v_job;
    insert into jobs (monday_item_id, project_id, name, is_active, phase, delivery_date)
      values (-999984, 'FINISHCHECK-ND', 'Finish-by check', true, 'In Production', null)
      returning id into v_nodate;
    insert into work_orders (job_id) values (v_job) returning id into v_wo;
    insert into sheets (work_order_id, sheet_number, qty, item_code) values (v_wo, 1, 2, 'FC-1') returning id into s1;
    insert into sheets (work_order_id, sheet_number, qty, item_code) values (v_wo, 2, 3, 'FC-2') returning id into s2;
    insert into sheet_progress (sheet_id, department, qty_required, qty_done) values
      (s1, 'milling', 2, 2), (s2, 'milling', 3, 3),      -- Milling: all 5 done
      (s1, 'sanding', 2, 2), (s2, 'sanding', 3, 1);      -- Sanding: 3 of 5

    -- ---- 2–3: the dates, read as a supervisor -------------------------------
    perform set_config('request.jwt.claims', json_build_object('sub', sup, 'role', 'authenticated')::text, true);
    begin
      execute 'set local role authenticated';
      select count(*), count(*) filter (where f.finish_by = v_deliv - d.days and f.days_left = f.finish_by - local_today()),
             string_agg(format('%s %s', f.department, f.finish_by), ', ' order by d.sort_order)
        into n, m, msg
        from v_finish_by f join v_finish_by_days d on d.department = f.department where f.job_id = v_job;
      select finish_by into v_deliv from v_finish_by where job_id = v_job and department = 'milling';
      select label into t from v_finish_by where job_id = v_job and department = 'metal';
      execute 'reset role';
      ok := n = k and m = k and t = 'To paint / PC by';
      msg := format('Expected %s dates, each the delivery date minus the department''s days; got %s right of %s (%s). Metal''s label: %s.', k, m, n, coalesce(msg, 'none'), coalesce(t, 'none'));
    exception when others then execute 'reset role'; ok := false; msg := 'Error: ' || sqlerrm;
    end;
    res := res || check_row(2, 'Each department''s date is the delivery date minus its days', ok, msg);

    ok := extract(dow from v_deliv) = 6;
    res := res || check_row(3, 'Plain calendar days: a date on a weekend stays on the weekend', coalesce(ok, false),
      format('Milling''s date should have stayed on a Saturday; it is %s.', coalesce(to_char(v_deliv, 'Dy Mon DD'), 'missing')));

    -- ---- 4: no delivery date ---------------------------------------------------
    select count(*) filter (where finish_by is null), count(*) into n, m from v_finish_by where job_id = v_nodate;
    res := res || check_row(4, 'No delivery date on Monday: no finish-by date', n = k and m = k,
      format('Expected %s rows with no date; got %s of %s.', k, n, m));

    -- ---- 5: follows Monday -----------------------------------------------------
    update jobs set delivery_date = delivery_date + 5 where id = v_job;
    select count(*) filter (where f.finish_by = j.delivery_date - f.days) into n
      from v_finish_by f join jobs j on j.id = f.job_id where f.job_id = v_job;
    res := res || check_row(5, 'When Monday''s delivery date moves, every department''s date moves with it', n = k,
      format('Only %s of %s dates followed the new delivery date.', n, k));

    -- ---- 6: Done ---------------------------------------------------------------
    select (select all_done and pieces_done = 5 and pieces_required = 5 from v_finish_by where job_id = v_job and department = 'milling')
       and (select not all_done and pieces_done = 3 and pieces_required = 5 from v_finish_by where job_id = v_job and department = 'sanding')
       and (select not all_done and pieces_required = 0 from v_finish_by where job_id = v_job and department = 'metal')
      into ok;
    res := res || check_row(6, 'It says Done only when the department has every piece on the job done', coalesce(ok, false),
      'Milling (5 of 5) should be done, Sanding (3 of 5) not, and Metal (no pieces) not.');

    -- ---- 7–8: supervisors can't change the numbers ------------------------------
    perform set_config('request.jwt.claims', json_build_object('sub', sup, 'role', 'authenticated')::text, true);
    begin
      execute 'set local role authenticated';
      t := set_finish_by_days('milling', 5);
      execute 'reset role';
      ok := false; msg := 'A supervisor changed Milling''s days. Only a manager should.';
    exception when insufficient_privilege then execute 'reset role'; ok := true;
    when others then execute 'reset role'; ok := false; msg := 'Unexpected error: ' || sqlerrm;
    end;
    res := res || check_row(7, 'A supervisor can''t change the numbers', ok, msg);

    begin
      execute 'set local role authenticated';
      insert into finish_by_days (department, days, set_by_name) values ('milling', 5, 'sneaky');
      execute 'reset role';
      ok := false; msg := 'A supervisor wrote to finish_by_days directly, around the manager check.';
    exception when insufficient_privilege then execute 'reset role'; ok := true;
    when others then execute 'reset role'; ok := false; msg := 'Unexpected error: ' || sqlerrm;
    end;
    res := res || check_row(8, 'Nobody can write to the table directly', ok, msg);

    -- ---- 9–10: a manager changes one; the history stays -------------------------
    select count(*) into n from finish_by_days where department = 'sanding';
    perform set_config('request.jwt.claims', json_build_object('sub', mgr, 'role', 'authenticated')::text, true);
    begin
      execute 'set local role authenticated';
      t := set_finish_by_days('sanding', 15);
      t := set_finish_by_days('sanding', 13);
      msg := set_finish_by_days('sanding', 13);             -- the same again: nothing changes
      select days into m from v_finish_by_days where department = 'sanding';
      select finish_by = delivery_date - 13 into ok from v_finish_by where job_id = v_job and department = 'sanding';
      execute 'reset role';
      ok := ok and m = 13 and msg like '%Nothing changed%'
            and (select count(*) from finish_by_days where department = 'sanding') = n + 2
            and (select set_by_name from finish_by_days where department = 'sanding' order by set_at desc, id desc limit 1)
                = (select full_name from profiles where id = mgr);
      msg := 'Sanding should now be 13 with two new rows kept (and the name of who changed it), and the dates should follow.';
    exception when others then execute 'reset role'; ok := false; msg := 'Error: ' || sqlerrm;
    end;
    res := res || check_row(9, 'A manager changes a number: dates follow, and every change is kept with who made it', coalesce(ok, false), msg);

    n := 0;
    begin execute 'set local role authenticated'; t := set_finish_by_days('sanding', -1);   execute 'reset role'; exception when others then execute 'reset role'; n := n + 1; end;
    begin execute 'set local role authenticated'; t := set_finish_by_days('sanding', 91);   execute 'reset role'; exception when others then execute 'reset role'; n := n + 1; end;
    begin execute 'set local role authenticated'; t := set_finish_by_days('sanding', null); execute 'reset role'; exception when others then execute 'reset role'; n := n + 1; end;
    begin execute 'set local role authenticated'; t := set_finish_by_days('delivery', 2);   execute 'reset role'; exception when others then execute 'reset role'; n := n + 1; end;
    res := res || check_row(10, 'Numbers below 0, over 90 or blank are refused, and so is Delivery', n = 4,
      format('%s of the 4 bad changes were refused.', n));

    -- ---- 11: lanes ---------------------------------------------------------------
    if tst is null then
      res := res || check_row(11, 'Test jobs and real jobs stay in their own lanes', false, 'No Test Supervisor login to test with.');
    else
      v := make_test_job('FINISHCHECK');
      select id into v_test from jobs where project_id = v->>'project_id';
      perform set_config('request.jwt.claims', json_build_object('sub', tst, 'role', 'authenticated')::text, true);
      begin
        execute 'set local role authenticated';
        select count(*) filter (where job_id = v_test), count(*) filter (where job_id = v_job) into n, m from v_finish_by;
        execute 'reset role';
        perform set_config('request.jwt.claims', json_build_object('sub', sup, 'role', 'authenticated')::text, true);
        execute 'set local role authenticated';
        select count(*) into t from v_finish_by where job_id = v_test;
        execute 'reset role';
        ok := n = k and m = 0 and t = '0';
        msg := format('The Test Supervisor saw %s test rows (%s expected) and %s real ones (0); a real supervisor saw %s test rows (0).', n, k, m, t);
      exception when others then execute 'reset role'; ok := false; msg := 'Error: ' || sqlerrm;
      end;
      res := res || check_row(11, 'Test jobs and real jobs stay in their own lanes', ok, msg);
    end if;

    -- ---- 12: no login --------------------------------------------------------------
    -- each one read on its own, so a refusal on one can't hide rows showing on another
    perform set_config('request.jwt.claims', '', true);
    n := 0; msg := null;
    foreach t in array array['finish_by_days', 'v_finish_by_days', 'v_finish_by'] loop
      begin
        execute 'set local role anon';
        execute format('select count(*) from %I', t) into m;
        execute 'reset role';
        if m > 0 then n := n + m; msg := concat_ws(', ', msg, format('%s rows of %s', m, t)); end if;
      exception when insufficient_privilege then execute 'reset role';
      when others then execute 'reset role'; n := n + 1; msg := concat_ws(', ', msg, format('%s: %s', t, sqlerrm));
      end;
    end loop;
    res := res || check_row(12, 'Someone with no login sees none of it', n = 0,
      coalesce(msg, '') || ' visible without logging in. Do not go further.');

    raise exception using errcode = 'P0001', message = '__check_finish_by_undo__';
  exception when others then
    if sqlerrm <> '__check_finish_by_undo__' then
      res := res || check_row(99, 'The check ran to the end', false, 'It stopped early: ' || sqlerrm);
    end if;
  end;

  perform set_config('request.jwt.claims', '', true);
  return query select (x->>'step')::int, x->>'name', x->>'result', x->>'msg' from jsonb_array_elements(res) x;
end;
$$;
revoke all on function check_finish_by() from public, anon, authenticated;

-- ---------------------------------------------------------------------
-- 9. The check
-- ---------------------------------------------------------------------
create or replace function check_metal_cut()
returns table (step int, check_name text, result text, if_it_failed text)
language plpgsql set search_path = public as $$   -- not security definer: it switches role to test as each login
declare
  res jsonb := '[]'; tbl text; bad text := ''; ok boolean; msg text; v jsonb; n int; m int; t text; was_on boolean := metal_cut_on();
  mc uuid := gen_random_uuid(); ms uuid := gen_random_uuid(); mg uuid := gen_random_uuid(); nl uuid := gen_random_uuid(); mx uuid := gen_random_uuid();
  mb uuid := gen_random_uuid();
  as_mc text; as_ms text; ja uuid; jb uuid; jc uuid; jd uuid; je uuid; pc uuid; pm uuid; s_b uuid; f1 uuid;
  base jsonb; sheet jsonb; t_n int;
begin
  -- 1: the two tables fenced like the rest
  foreach tbl in array array['metal_cut_state', 'metal_cut_skip'] loop
    if to_regclass('public.' || tbl) is null then bad := bad || tbl || ' is missing. '; continue; end if;
    if not (select relrowsecurity from pg_class where oid = ('public.' || tbl)::regclass) then bad := bad || tbl || ' has no read rules. '; end if;
    if not exists (select 1 from pg_policies where schemaname = 'public' and tablename = tbl and policyname = 'profile_first') then bad := bad || tbl || ' lacks profile_first. '; end if;
    if has_table_privilege('authenticated', 'public.' || tbl, 'insert') or has_table_privilege('authenticated', 'public.' || tbl, 'update')
       or has_table_privilege('authenticated', 'public.' || tbl, 'delete') or has_table_privilege('anon', 'public.' || tbl, 'select') then
      bad := bad || tbl || ' can be written, or read with no login. '; end if;
  end loop;
  res := res || check_row(1, 'The switch and the list of jobs that skip Metal-Cut have read rules and the profile-first rule; nobody writes them but through the switch', bad = '',
    bad || 'Run metal_cut.sql again.');

  -- 2: the department, just before Metal, and the switch agreeing with it
  select count(*) into n from departments c, departments m
   where c.key = 'metal_cut' and m.key = 'metal' and c.sort_order < m.sort_order and c.monday_column = 'metal_status' and not c.log_only
     and exists (select 1 from finish_by_days f where f.department = 'metal_cut')
     and (case when was_on then m.predecessor = 'metal_cut' and c.is_live else m.predecessor is null end);
  res := res || check_row(2, format('Metal-Cut is a department just before Metal, in Monday''s Metal column, with a done-by number; the switch is %s and Metal %s',
      case when was_on then 'on' else 'off' end, case when was_on then 'waits on Metal-Cut' else 'waits on nothing' end),
    n = 1, case when was_on then 'Metal should wait on Metal-Cut while it is on. Run select metal_cut_switch(true); again, or metal_cut.sql.'
                else 'Metal waits on something while Metal-Cut is off. Run select metal_cut_switch(false); or metal_cut.sql again.' end);

  -- 3: who can run what
  bad := '';
  foreach t in array array['metal_cut_switch(boolean)', 'metal_cut_go(boolean,text)', 'set_metal_cut_login(text,boolean,text)', 'metal_cut_applies(uuid)'] loop
    if has_function_privilege('authenticated', t, 'execute') or has_function_privilege('anon', t, 'execute') then bad := bad || t || ' runs outside the SQL Editor. '; end if;
  end loop;
  foreach t in array array['metal_cut_status()', 'metal_cut_dragon()', 'metal_cut_on()', 'my_machine()'] loop
    if has_function_privilege('anon', t, 'execute') then bad := bad || t || ' runs with no login. '; end if;
  end loop;
  res := res || check_row(3, 'The switch and set_metal_cut_login() run only in the SQL Editor; nothing here runs with no login', bad = '', bad || 'Run metal_cut.sql again.');

  as_mc := json_build_object('sub', mc, 'role', 'authenticated')::text;
  as_ms := json_build_object('sub', ms, 'role', 'authenticated')::text;

  begin    -- everything below is undone at the end, whatever happens
    insert into auth.users (id, email) values (mc, 'check-mc-' || mc || '@example.com'), (ms, 'check-ms-' || ms || '@example.com'),
                                              (mg, 'check-mg-' || mg || '@example.com'), (nl, 'check-nl-' || nl || '@example.com'),
                                              (mx, 'check-mx-' || mx || '@example.com'), (mb, 'check-mb-' || mb || '@example.com');
    insert into profiles (id, full_name, role, departments) values (ms, 'Zz check Metal', 'supervisor', '{metal}'),
                                                                   (mg, 'Zz check manager', 'manager', '{}');
    insert into machine_logins (user_id, machine) values (mx, 'homag'), (mb, 'bendtech');
    perform metal_cut_go(false, 'check');
    perform set_config('shopfloor.source', '', true);
    sheet := jsonb_build_object('sheet_number', 1, 'qty', 4, 'item_code', 'ZZ-01', 'species', 'Ash', 'shape', 'Rectangle',
                                'width', '30"', 'length', '60"', 'departments', jsonb_build_array('metal', 'assembly_qc'));
    base := jsonb_build_object('project_name', 'Zz check Metal-Cut', 'sheets', jsonb_build_array(sheet));
    -- A: in production at go-live; B: not yet in production; both uploaded while Metal-Cut is off
    -- (B is made first, as the Monday sync makes a job not yet in production: never on the floor)
    insert into jobs (monday_item_id, project_id, name, is_active, phase, handed_off, monday_stages)
    values (null, 'PROJ-99882', 'Zz check Metal-Cut', false, 'Pre-Production', false, '{"metal": "Ready for cut"}');
    perform upload_work_order(base || jsonb_build_object('project_id', 'PROJ-99881'));
    perform upload_work_order(base || jsonb_build_object('project_id', 'PROJ-99882'));
    select id into ja from jobs where project_id = 'PROJ-99881';
    select id into jb from jobs where project_id = 'PROJ-99882';
    update jobs set is_active = true,  phase = 'In Production',  handed_off = true, monday_stages = '{"metal": "Welding"}' where id = ja;
    -- D: in production, not cut yet (Ready for cut); E: in production at Work Order Received, but Metal has counted on it
    perform upload_work_order(base || jsonb_build_object('project_id', 'PROJ-99884'));
    perform upload_work_order(base || jsonb_build_object('project_id', 'PROJ-99885'));
    select id into jd from jobs where project_id = 'PROJ-99884';
    select id into je from jobs where project_id = 'PROJ-99885';
    update jobs set is_active = true, phase = 'In Production', handed_off = true, monday_stages = '{"metal": "Ready for cut"}' where id = jd;
    update jobs set is_active = true, phase = 'In Production', handed_off = true, monday_stages = '{"metal": "Work Order Received"}' where id = je;
    update sheet_progress set qty_done = 1 where department = 'metal' and sheet_id in
      (select s.id from sheets s join work_orders w on w.id = s.work_order_id and w.is_current where w.job_id = je);

    -- 4: go-live
    begin
      msg := metal_cut_go(true, 'check');
      select count(*) into n from sheet_progress c join sheets s on s.id = c.sheet_id join work_orders w on w.id = s.work_order_id and w.is_current
       where w.job_id = ja and c.department = 'metal_cut';
      select count(*) into m from sheet_progress c join sheets s on s.id = c.sheet_id join work_orders w on w.id = s.work_order_id and w.is_current
       where w.job_id = jb and c.department = 'metal_cut' and c.qty_required = 4 and c.qty_done = 0;
      select count(*) into t_n from sheet_progress c join sheets s on s.id = c.sheet_id join work_orders w on w.id = s.work_order_id and w.is_current
       where w.job_id = jd and c.department = 'metal_cut' and c.qty_required = 4 and c.qty_done = 0;
      ok := n = 0 and m = 1 and t_n = 1 and exists (select 1 from metal_cut_skip where job_id = ja) and not exists (select 1 from metal_cut_skip where job_id = jb)
            and not exists (select 1 from metal_cut_skip where job_id = jd) and exists (select 1 from metal_cut_skip where job_id = je)
            and not exists (select 1 from sheet_progress c join sheets s on s.id = c.sheet_id join work_orders w on w.id = s.work_order_id and w.is_current
                             where w.job_id = je and c.department = 'metal_cut')
            and (select predecessor from departments where key = 'metal') = 'metal_cut' and (select is_live from departments where key = 'metal_cut');
      msg := format('at Welding: %s Metal-Cut row(s), skipped %s; at Ready for cut: %s row(s); at Work Order Received with Metal counted: skipped %s; not yet in production: %s row(s) of 4 to do. %s', n,
                    exists (select 1 from metal_cut_skip where job_id = ja), t_n, exists (select 1 from metal_cut_skip where job_id = je), m, msg);
    exception when others then ok := false; msg := 'Error: ' || sqlerrm; end;
    res := res || check_row(4, 'Switching on is go-live: a job in production past cutting (Welding), or that Metal has counted, skips Metal-Cut and stays in Metal; a job in production not cut yet (Ready for cut) and a job not yet in production get a Metal-Cut count beside each Metal count', ok, msg);

    -- 5: uploads from now on
    begin
      perform upload_work_order(base || jsonb_build_object('project_id', 'PROJ-99883'));
      select id into jc from jobs where project_id = 'PROJ-99883';
      update jobs set is_active = true, phase = 'In Production', handed_off = false, monday_stages = '{"metal": "Work Order Received"}' where id = jc;
      perform upload_work_order(base || jsonb_build_object('project_id', 'PROJ-99881'));     -- a change order on the job that skipped
      select count(*) into n from sheet_progress c join sheets s on s.id = c.sheet_id join work_orders w on w.id = s.work_order_id and w.is_current
       where w.job_id = jc and c.department = 'metal_cut' and c.qty_required = 4;
      select count(*) into m from sheet_progress c join sheets s on s.id = c.sheet_id join work_orders w on w.id = s.work_order_id and w.is_current
       where w.job_id = ja and c.department = 'metal_cut';
      ok := n = 1 and m = 0;
      msg := format('new job: %s Metal-Cut row(s); change order on the skipped job: %s', n, m);
    exception when others then ok := false; msg := 'Error: ' || sqlerrm; end;
    res := res || check_row(5, 'A job uploaded while on goes through Metal-Cut; a change order on a job that skipped it still skips it', ok, msg);

    select c.id, m2.id into pc, pm from sheet_progress c join sheets s on s.id = c.sheet_id join work_orders w on w.id = s.work_order_id and w.is_current
      join sheet_progress m2 on m2.sheet_id = c.sheet_id and m2.department = 'metal'
     where w.job_id = jc and c.department = 'metal_cut';

    -- 6: Metal-Cut waits for Ready for cut; the login made by set_metal_cut_login() counts it; Metal gets what it counted
    begin
      msg := set_metal_cut_login('check-mc-' || mc || '@example.com');
      select ready into n from v_ready_to_work where sheet_id = (select sheet_id from sheet_progress where id = pc) and department = 'metal_cut';
      update jobs set monday_stages = '{"metal": "Ready for cut"}' where id = jc;
      select ready into m from v_ready_to_work where sheet_id = (select sheet_id from sheet_progress where id = pc) and department = 'metal_cut';
      ok := n = 0 and m = 4; msg := format('Metal-Cut ready at Work Order Received %s, at Ready for cut %s.', n, m);
      perform set_config('request.jwt.claims', as_ms, true); execute 'set local role authenticated';
      begin perform set_count(pc, 1); ok := false; msg := msg || ' Metal''s supervisor counted Metal-Cut.';
      exception when insufficient_privilege then null; end;
      execute 'reset role';
      perform set_config('request.jwt.claims', as_mc, true); execute 'set local role authenticated';
      perform set_count(pc, 2);
      select ready, waiting_on::text into n, t from v_ready_to_work where sheet_id = (select sheet_id from sheet_progress where id = pm) and department = 'metal';
      execute 'reset role';
      ok := ok and n = 2 and coalesce(t, '{}') = '{}';
      msg := msg || format(' After 2 counted: Metal ready %s (handed off: no), waiting on %s.', n, t);
      select ready into n from v_ready_to_work v join sheets s on s.id = v.sheet_id join work_orders w on w.id = s.work_order_id and w.is_current
       where w.job_id = ja and v.department = 'metal';
      ok := ok and n = 4; msg := msg || format(' The skipped job''s Metal: %s ready of 4.', n);
    exception when others then begin execute 'reset role'; exception when others then null; end; ok := false; msg := 'Error: ' || sqlerrm; end;
    res := res || check_row(6, 'Metal-Cut gets a job at Ready for cut; only Metal-Cut counts it; Metal gets the pieces Metal-Cut counted, handed off or not; a skipped job''s Metal waits on nothing', ok, msg);

    -- 7: change orders
    begin
      perform upload_work_order(base || jsonb_build_object('project_id', 'PROJ-99883'));
      select c.qty_done into n from sheet_progress c join sheets s on s.id = c.sheet_id join work_orders w on w.id = s.work_order_id and w.is_current
       where w.job_id = jc and c.department = 'metal_cut';
      perform upload_work_order(base || jsonb_build_object('project_id', 'PROJ-99883',
        'sheets', jsonb_build_array(sheet || jsonb_build_object('length', '72"'))));
      select c.qty_done into m from sheet_progress c join sheets s on s.id = c.sheet_id join work_orders w on w.id = s.work_order_id and w.is_current
       where w.job_id = jc and c.department = 'metal_cut';
      ok := n = 2 and m = 0; msg := format('same drawing: %s carried; changed drawing: %s', n, m);
    exception when others then ok := false; msg := 'Error: ' || sqlerrm; end;
    res := res || check_row(7, 'A change order carries Metal-Cut''s count when the drawing is the same, and starts it again when it changed', ok, msg);

    -- 8: Monday's catch-up map
    ok := suggest_stage_departments('metal', 'Welding') = array['metal_cut'] and suggest_stage_departments('metal', 'At Powdercoat') = array['metal_cut']
      and suggest_stage_departments('metal', 'At Paint') = array['metal_cut'] and suggest_stage_departments('metal', 'Done') = array['metal_cut', 'metal']
      and suggest_stage_departments('metal', 'Ready for cut') = '{}' and suggest_stage_departments('metal', 'Work Order Received') = '{}'
      and suggest_stage_departments('full_custom', 'Done') = array['full_custom'] and suggest_stage_departments('wood', 'Done') = array['milling','cnc','sanding','finishing']
      and metal_cut_waits_on_monday('Work Order Received') and metal_cut_waits_on_monday('Not ready') and not metal_cut_waits_on_monday('Ready for cut')
      and not metal_cut_waits_on_monday('Welding') and not metal_cut_waits_on_monday(null)
      and not exists (select 1 from monday_stage_map where column_key = 'metal' and label ~* '^done$' and departments = array['metal']);
    res := res || check_row(8, 'Monday: Welding, At Powdercoat and At Paint mean Metal-Cut done, Done means both; Metal-Cut waits until Ready for cut', ok,
      'The catch-up''s suggestions for the Metal column are wrong. Run metal_cut.sql again.');

    -- 9: the Metal-Cut login is the Dragon's: its machine files, and nobody else's
    begin
      insert into machine_files (project_id, item_id, part, machine, rev, file_name, path, size_bytes, sha256, uploaded_by, stored_at)
      values ('PROJ-99883', 'ZZ-01', 'Zz Leg', 'bendtech', 1, 'PROJ-99883_ZZ-01_Zz-Leg_r1.btdp', 'check/' || gen_random_uuid(), 1000, repeat('d4', 32), mg, now())
      returning id into f1;
      perform set_config('request.jwt.claims', as_mc, true); execute 'set local role authenticated';
      t := my_machine(); select count(*) into n from machine_files where id = f1;
      execute 'reset role';
      perform set_config('request.jwt.claims', as_ms, true); execute 'set local role authenticated';
      msg := my_machine(); select count(*) into m from machine_files where id = f1;
      execute 'reset role';
      perform set_config('request.jwt.claims', json_build_object('sub', mx, 'role', 'authenticated')::text, true); execute 'set local role authenticated';
      ok := t = 'bendtech' and n = 1 and msg is null and m = 0 and my_machine() = 'homag';
      execute 'reset role';
      msg := format('Metal-Cut login: %s, sees the file %s; Metal''s supervisor: %s, sees it %s', t, n, coalesce(msg, 'no machine'), m);
    exception when others then begin execute 'reset role'; exception when others then null; end; ok := false; msg := 'Error: ' || sqlerrm; end;
    res := res || check_row(9, 'The Metal-Cut login gets the Bend-Tech''s machine files; Metal''s supervisor doesn''t; a machine''s own login still gets its machine', ok, msg);

    -- 10: the Dragon's count beside the sheet
    begin
      insert into metal_tubes (material_name) values ('Zz check tube Metal-Cut') on conflict do nothing;
      insert into metal_parts (project_id, item_id, part, file_id, file_name, rev, sha256, part_name, material_name, length_in, qty_needed, plain, labelled, read_by_name)
      values ('PROJ-99883', 'ZZ-01', 'Zz Leg', f1, 'PROJ-99883_ZZ-01_Zz-Leg_r1.btdp', 1, repeat('d4', 32), 'Zz Leg', 'Zz check tube Metal-Cut', 29, 16, true, false, 'check');
      update metal_parts set hand_n = 6 where project_id = 'PROJ-99883' and part = 'Zz Leg';
      perform set_config('request.jwt.claims', as_mc, true); execute 'set local role authenticated';
      v := metal_cut_dragon();
      execute 'reset role';
      select x into v from jsonb_array_elements(v -> 'sheets') x
       where (x ->> 'sheet_id')::uuid = (select sheet_id from sheet_progress where department = 'metal_cut' and sheet_id in
             (select s.id from sheets s join work_orders w on w.id = s.work_order_id and w.is_current where w.job_id = jc));
      ok := (v ->> 'needed')::int = 16 and (v ->> 'cut')::int = 6 and (v ->> 'parts')::int = 1;
      msg := format('the sheet''s Dragon line: %s', coalesce(v::text, 'none'));
      perform set_config('request.jwt.claims', as_ms, true); execute 'set local role authenticated';
      begin v := metal_cut_dragon(); ok := false; msg := msg || '; Metal''s supervisor read it';
      exception when insufficient_privilege then null; end;
      execute 'reset role';
    exception when others then begin execute 'reset role'; exception when others then null; end; ok := false; msg := 'Error: ' || sqlerrm; end;
    res := res || check_row(10, 'Metal-Cut''s tablet gets the Dragon''s count beside each sheet (the parts its job needs, how many are cut); a floor login doesn''t', ok, msg);

    -- 11: set_metal_cut_login() refuses a manager, the Homag's login and a login in another department; the Bend-Tech's
    --     own login can become the Metal-Cut login and still gets the Bend-Tech's files
    ok := true; msg := '';
    begin perform set_metal_cut_login('check-mg-' || mg || '@example.com'); ok := false; msg := msg || 'A manager was made the Metal-Cut login. '; exception when others then null; end;
    begin perform set_metal_cut_login('check-mx-' || mx || '@example.com'); ok := false; msg := msg || 'The Homag''s login was made the Metal-Cut login. '; exception when others then null; end;
    begin
      t := set_metal_cut_login('check-mb-' || mb || '@example.com');
      perform set_config('request.jwt.claims', json_build_object('sub', mb, 'role', 'authenticated')::text, true); execute 'set local role authenticated';
      t := coalesce(my_machine(), 'no machine') || ' / ' || t;
      execute 'reset role';
      if t not like 'bendtech / %' or not exists (select 1 from profiles where id = mb and departments = '{metal_cut}') then ok := false; msg := msg || 'The Bend-Tech''s login: ' || t || '. '; end if;
    exception when others then begin execute 'reset role'; exception when others then null; end; ok := false; msg := msg || 'The Bend-Tech''s login was refused: ' || sqlerrm || '. '; end;
    begin perform set_metal_cut_login('check-ms-' || ms || '@example.com'); ok := false; msg := msg || 'Metal''s supervisor was made the Metal-Cut login. '; exception when others then null; end;
    ok := ok and (select departments = '{metal_cut}' and role = 'supervisor' from profiles where id = mc)
            and not exists (select 1 from profiles where id = mx) and (select departments from profiles where id = ms) = '{metal}';
    res := res || check_row(11, 'set_metal_cut_login() makes a login of its own, or the Bend-Tech''s machine login, a Metal-Cut supervisor that gets the Bend-Tech''s files; it refuses a manager, the Homag''s login and another department''s login', ok,
      coalesce(nullif(msg, ''), 'The login wasn''t made as it should be.'));

    -- 12: Pace and the TV count Metal-Cut in pieces
    select count(*) into n from v_pace_units where department = 'metal_cut' and measure = 'pieces';
    ok := n >= 1 and pg_get_functiondef('pace_report(int)'::regprocedure) ~ '''metal_cut'', ''metal'''
         and pg_get_functiondef('tv_snapshot(text)'::regprocedure) ~ '''metal_cut'', ''metal''';
    res := res || check_row(12, 'Pace and the floor TV count Metal-Cut in pieces, like Metal', ok, format('%s Metal-Cut row(s) in pieces. Run metal_cut.sql again.', n));

    -- 13: off again: Metal waits on nothing; what was counted stays
    begin
      msg := metal_cut_go(false, 'check');
      select ready into n from v_ready_to_work where sheet_id = (select sheet_id from sheet_progress where department = 'metal' and sheet_id in
             (select s.id from sheets s join work_orders w on w.id = s.work_order_id and w.is_current where w.job_id = jb)) and department = 'metal';
      select count(*) into m from sheet_progress c join sheets s on s.id = c.sheet_id join work_orders w on w.id = s.work_order_id and w.is_current
       where w.job_id in (jb, jc) and c.department = 'metal_cut';
      ok := (select predecessor from departments where key = 'metal') is null and m = 2 and not metal_cut_on();
      msg := format('Metal waits on %s; Metal-Cut rows kept: %s of 2; the job not yet in production has %s ready in Metal. %s',
                    coalesce((select predecessor from departments where key = 'metal'), 'nothing'), m, coalesce(n, 0), msg);
    exception when others then ok := false; msg := 'Error: ' || sqlerrm; end;
    res := res || check_row(13, 'Switching off: Metal waits on nothing again and every Metal-Cut count is kept', ok, msg);

    raise exception using errcode = 'P0001', message = '__check_metal_cut_undo__';
  exception when others then
    begin execute 'reset role'; exception when others then null; end;
    if sqlerrm <> '__check_metal_cut_undo__' then
      res := res || check_row(99, 'The check ran to the end', false, 'It stopped early: ' || sqlerrm);
    end if;
  end;
  perform set_config('request.jwt.claims', '', true);
  perform set_config('shopfloor.source', '', true);
  return query select (x->>'step')::int, x->>'name', x->>'result', x->>'msg' from jsonb_array_elements(res) x;
end $$;
revoke all on function check_metal_cut() from public, anon, authenticated;

select * from check_metal_cut();
