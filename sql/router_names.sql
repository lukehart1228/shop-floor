-- =====================================================================
-- router_names.sql — run order 79 (28 Dec 2026; floor lane)
-- Shorter names for the Homag's programs (Project Handoff, machine files
-- & 3D tab). Luke, 28 Dec: each job has its own folder on the router's
-- computer, so a program's name needn't carry the job.
--
-- What it does:
-- 1. machine_files gets short_name: what a program is called inside its
--    job's folder. It is the name the file was sent with, without the job
--    number in front: 00440-TB01-LEG.mpr is TB01-LEG.mpr. From the second
--    revision on it says which: TB01-LEG_r2.mpr. Two programs of one job
--    never share one: the second takes its item (TB01-LEG-TB-02.mpr).
-- 2. machine_file_new() fills it in for the router. file_name stays the
--    long name with the job in it, and the Bend-Tech's files are as
--    before (short_name empty).
--
-- machine.html 2026-12-28.1 makes the folders and uses the short name.
-- An older page never looks at it and goes on saving the long name, so
-- the page and the database can change in either order. Files already
-- sent keep the name they have.
--
-- Replaces machine_file_new() from dragon_parts.sql (which had it from
-- machine_files.sql), so those two stop if run again. Makes no table.
-- Ends with check_router_names().
-- =====================================================================

do $$ begin
  if to_regprocedure('public.sql_file_register(text,numeric,text,text,text[])') is not null then
    perform sql_file_register('router_names.sql', 79, 'router_short_name', 'check_router_names', '{machine_files.sql,dragon_parts.sql}');
  end if;
  if to_regprocedure('public.sql_file_start(text,text[])') is not null then perform sql_file_start('router_names.sql', '{machine_files.sql,dragon_parts.sql}'); end if;
end $$;

do $$ begin
  if to_regprocedure('public.check_dragon_parts()') is null then raise exception 'Run dragon_parts.sql first. This file builds on it.'; end if;
end $$;

-- ---------------------------------------------------------------------
-- 1. The short name
-- ---------------------------------------------------------------------
alter table machine_files add column if not exists short_name text;
comment on column machine_files.short_name is 'The router only: what the program is called inside its job''s folder (TB01-LEG.mpr, TB01-LEG_r2.mpr). Null: saved under file_name.';

/* the name it was sent with, without its ending, the job number in front or its own revision at the end */
create or replace function router_short_name(p_project text, p_original_name text, p_rev int) returns text
language sql immutable set search_path = public as $$
  with a as (select regexp_replace(regexp_replace(coalesce(p_original_name, ''), '^.*[\\/]', ''), '\.[A-Za-z0-9]+$', '') as x),
       b as (select regexp_replace(x, '^\s*((PROJ|TEST)[-_ ]*)?0*' || (substring(p_project from '[0-9]+$'))::int || '(?![0-9])[-_ ]*', '', 'i') as x from a),
       c as (select case when p_rev > 1 then regexp_replace(x, '[-_ ]*r(ev)?[-_ ]*' || p_rev || '$', '', 'i') else x end as x from b),
       d as (select btrim(regexp_replace(regexp_replace(x, '[^A-Za-z0-9._-]+', '-', 'g'), '-{2,}', '-', 'g'), '-._') as x from c)
  select left(x, 80) || case when p_rev > 1 then '_r' || p_rev else '' end from d where x <> '';
$$;
revoke all on function router_short_name(text, text, int) from public, anon;

-- ---------------------------------------------------------------------
-- 2. Sending a file (dragon_parts.sql's, with the router's short name)
-- ---------------------------------------------------------------------
create or replace function machine_file_new(p_project text, p_item text, p_part text, p_machine text, p_original_name text,
                                            p_size bigint, p_sha256 text, p_note text default null) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_m text := lower(btrim(coalesce(p_machine, ''))); v_item text := btrim(coalesce(p_item, '')); v_part text := btrim(coalesce(p_part, ''));
  v_ext text := lower(substring(coalesce(p_original_name, '') from '\.([A-Za-z0-9]+)$'));
  v_rev int; v_id uuid := gen_random_uuid(); v_name text; v_path text; v_short text; v_base text;
begin
  if not lab_allowed() then raise exception 'Only a login let into the lab can send files to the machines.' using errcode = 'insufficient_privilege'; end if;
  if coalesce(p_project, '') !~ '^(PROJ|TEST)-[0-9]{5}$' then raise exception 'The job should look like PROJ-00451 (or TEST-00451 on the test lane).'; end if;
  if length(v_item) not between 1 and 80 then raise exception 'Say which item it''s for (the work order''s Item ID).'; end if;
  if length(v_part) not between 1 and 60 then raise exception 'Say which part it is (a few words, like Leg Long, or Program).'; end if;
  if v_m not in ('homag', 'bendtech') then raise exception 'Choose the machine: the Homag router or the Bend-Tech.'; end if;
  if v_m = 'homag' and coalesce(v_ext, '') not in ('mprx', 'mpr') then raise exception 'The Homag router takes .mprx or .mpr programs; this file is .%.', coalesce(v_ext, '?'); end if;
  if v_m = 'bendtech' and coalesce(v_ext, '') not in ('btdp', 'step', 'stp', 'dxf') then raise exception 'The Bend-Tech takes Dragon part files (.btdp), .step, .stp or .dxf; this file is .%.', coalesce(v_ext, '?'); end if;
  if coalesce(p_size, 0) not between 1 and 52428800 then raise exception 'The file is empty or over 50 MB.'; end if;
  if coalesce(p_sha256, '') !~ '^[0-9a-f]{64}$' then raise exception 'The file''s fingerprint is missing. Try again.'; end if;
  perform pg_advisory_xact_lock(hashtext(p_project || v_item || v_part || v_m));
  select coalesce(max(rev), 0) + 1 into v_rev from machine_files
   where project_id = p_project and item_id = v_item and part = v_part and machine = v_m;
  v_name := machine_file_name(p_project, v_item, v_part, v_rev, v_ext);
  if v_m = 'homag' then
    -- one job's programs share a folder, so no two may share a name (Windows doesn't tell capitals apart): the name it was
    -- sent with, then with its item, and failing both the long name
    perform pg_advisory_xact_lock(hashtext('router-short-name ' || p_project));
    v_base := router_short_name(p_project, p_original_name, v_rev);
    if v_base is not null then
      -- another part's program by that name, at any revision: this one takes its item
      if exists (select 1 from machine_files where project_id = p_project and machine = 'homag' and (item_id, part) <> (v_item, v_part)
                  and regexp_replace(lower(short_name), '(_r[0-9]+)?\.[a-z0-9]+$', '') = regexp_replace(lower(v_base), '_r[0-9]+$', '')) then
        v_base := router_short_name(p_project, regexp_replace(v_base, '_r[0-9]+$', '') || '-' || v_item || '.' || v_ext, 1)
                  || case when v_rev > 1 then '_r' || v_rev else '' end;
      end if;
      v_short := v_base || '.' || v_ext;
      if exists (select 1 from machine_files where project_id = p_project and machine = 'homag' and lower(short_name) = lower(v_short)) then v_short := null; end if;
    end if;
  end if;
  v_path := v_m || '/' || v_id || '/' || v_name;
  insert into machine_files (id, project_id, item_id, part, machine, rev, file_name, short_name, path, size_bytes, sha256, note, uploaded_by)
  values (v_id, p_project, v_item, v_part, v_m, v_rev, v_name, v_short, v_path, p_size, p_sha256, nullif(btrim(coalesce(p_note, '')), ''), auth.uid());
  return jsonb_build_object('id', v_id, 'rev', v_rev, 'file_name', v_name, 'path', v_path, 'short_name', v_short);
end;
$$;
revoke all on function machine_file_new(text, text, text, text, text, bigint, text, text) from public, anon;
grant execute on function machine_file_new(text, text, text, text, text, bigint, text, text) to authenticated;

-- ---------------------------------------------------------------------
-- 3. The check. Everything it does is undone at the end.
-- ---------------------------------------------------------------------
create or replace function check_router_names()
returns table (step int, check_name text, result text, if_it_failed text)
language plpgsql set search_path = public as $$   -- not security definer: it switches role to test as a lab login
declare
  res jsonb := '[]'; ok boolean; msg text; t record; r jsonb; got text[] := '{}'; lab uuid; hom uuid := gen_random_uuid(); n int;
  sha text := repeat('ab', 32);
begin
  -- ---- 1. the name itself ------------------------------------------------------
  msg := null;
  for t in select * from (values
      ('PROJ-00440', '00440-TB01-LEG.mpr', 1, 'TB01-LEG'), ('PROJ-00440', 'PROJ-00440_TB01 LEG.mprx', 1, 'TB01-LEG'),
      ('PROJ-00440', '440-TB01-LEG.mpr', 2, 'TB01-LEG_r2'), ('PROJ-00440', '00440-TB01-LEG_r2.mpr', 2, 'TB01-LEG_r2'),
      ('PROJ-00583', '00583-24-387528-01.mpr', 1, '24-387528-01'), ('PROJ-00044', '00440-TB01.mpr', 1, '00440-TB01'),
      ('PROJ-00317', 'tb08.mprx', 1, 'tb08'), ('PROJ-00440', '00440.mpr', 1, null)) as x(job, sent, rev, want) loop
    if router_short_name(t.job, t.sent, t.rev) is distinct from t.want then
      msg := concat_ws('; ', msg, format('%s for %s, revision %s, came out as %s', t.sent, t.job, t.rev, coalesce(router_short_name(t.job, t.sent, t.rev), 'nothing')));
    end if;
  end loop;
  res := res || check_row(1, 'A router program''s short name is the name it was sent with, without the job number; a second revision says _r2', msg is null, msg || '. Run router_names.sql again.');

  select u.user_id into lab from lab_users u join profiles p on p.id = u.user_id where p.active and not p.is_test order by u.added_at limit 1;
  if lab is null then select id into lab from profiles where role in ('manager', 'admin') and active and not is_test order by full_name limit 1; end if;
  if lab is null then
    res := res || check_row(2, 'Programs sent for one job each get their own short name', false, 'Set up the logins first (a manager).');
  else
    begin
      insert into lab_users (user_id) values (lab) on conflict do nothing;
      insert into auth.users (id, email) values (hom, 'check-homag-' || hom || '@example.com');
      insert into machine_logins (user_id, machine) values (hom, 'homag');
      perform set_config('request.jwt.claims', json_build_object('sub', lab, 'role', 'authenticated')::text, true);
      execute 'set local role authenticated';
      for t in select * from (values ('TB-01', 'Leg', '00000-TB01-LEG.mpr'), ('TB-01', 'Leg', '00000-TB01-LEG.mpr'), ('TB-02', 'Leg', '00000-tb01-leg.mpr'),
                                     ('TB-02', 'Leg', '00000-tb01-leg.mpr'), ('TB-02', 'Foot', '00000-TB01-LEG.mpr'), ('TB-03', 'Top', '00000.mpr')) as x(item, part, sent) loop
        r := machine_file_new('PROJ-00000', t.item, t.part, 'homag', t.sent, 10, sha, 'Check file - undone automatically');
        got := got || coalesce(r ->> 'short_name', '(long)');
      end loop;
      r := machine_file_new('PROJ-00000', 'TB-01', 'Leg', 'bendtech', 'Leg.btdp', 10, sha, 'Check file - undone automatically');
      execute 'reset role';
      ok := got = array['TB01-LEG.mpr', 'TB01-LEG_r2.mpr', 'tb01-leg-TB-02.mpr', 'tb01-leg-TB-02_r2.mpr', '(long)', '(long)'];
      select count(*) into n from (select lower(short_name) from machine_files where project_id = 'PROJ-00000' and machine = 'homag' and short_name is not null
                                    group by lower(short_name) having count(*) > 1) d;
      res := res || check_row(2, 'Programs sent for one job each get their own short name: a second one takes its item, and failing that the long name', ok and n = 0,
        'Got ' || array_to_string(got, ', ') || '. Run router_names.sql again.');
      res := res || check_row(3, 'The long name is as before for both machines, and the Bend-Tech''s files have no short name',
        r ->> 'short_name' is null and r ->> 'file_name' = 'PROJ-00000_TB-01_Leg_r1.btdp'
        and exists (select 1 from machine_files where project_id = 'PROJ-00000' and machine = 'homag' and file_name = 'PROJ-00000_TB-01_Leg_r2.mpr'), 'Run router_names.sql again.');
      -- ---- 4. the router's login reads it ---------------------------------------
      perform set_config('request.jwt.claims', json_build_object('sub', hom, 'role', 'authenticated')::text, true);
      execute 'set local role authenticated';
      select count(short_name) into n from machine_files where project_id = 'PROJ-00000';
      execute 'reset role';
      res := res || check_row(4, 'The router''s login reads the short names of its own files', n = 4, format('It reads %s of 4.', n));
      raise exception using errcode = 'SF002', message = 'undo';
    exception
      when sqlstate 'SF002' then null;
      when others then
        begin execute 'reset role'; exception when others then null; end;
        res := res || check_row(6, 'The check ran to its end', false, 'It stopped: ' || sqlerrm);
    end;
    perform set_config('request.jwt.claims', '', true);
  end if;

  res := res || check_row(5, 'No login-less caller can send a machine file; a signed-in login can ask (the lab rule decides)',
    not has_function_privilege('anon', 'public.machine_file_new(text,text,text,text,text,bigint,text,text)', 'execute')
    and has_function_privilege('authenticated', 'public.machine_file_new(text,text,text,text,text,bigint,text,text)', 'execute')
    and not has_function_privilege('anon', 'public.router_short_name(text,text,int)', 'execute'), 'Run router_names.sql again.');
  return query select (q ->> 'step')::int, q ->> 'name', q ->> 'result', q ->> 'msg' from jsonb_array_elements(res) q;
end $$;
revoke all on function check_router_names() from public, anon, authenticated;

select * from check_router_names();
