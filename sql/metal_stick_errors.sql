-- =====================================================================
-- metal_stick_errors.sql — Stick had errors, and re-nesting the misses (21 Dec 2026)
-- HOW TO USE: paste this whole file into a NEW, empty query in the
-- Supabase SQL Editor and click Run. Run order 73. Safe to run twice.
-- Registers itself: one paste, no need to run install_log.sql after it.
-- The last result is the PASS/FAIL table: every row should say PASS.
--
-- WHAT IT DOES (design: the Metal nesting tab, "Stick had errors")
-- When a stick comes off the Dragon wrong, Jesse says how many of each
-- part on it came off bad or didn't cut, and why (one tap per stick:
-- bad cut, didn't cut, bad material, machine stopped). The rest count
-- as cut. Then Re-nest the misses re-plans them together with every
-- stick of that nest not cut yet, into a new nest file named after the
-- old one with -2 (then -3). The old nest is finished: the sticks it
-- hadn't cut are crossed off it and are on the new nest instead.
--   metal_stick_whys    why a stick had errors, kept with the stick, so
--                       ☰ Metal's Export for Claude shows an error rate
--   metal_renests       which nest replaced which, its number (-2, -3)
--                       and the old sticks it crossed off
--   metal_stick_errors()   the numbers that came off wrong, and why
--   metal_run_renest()     finishes the old nest and keeps the new one in
--                          one step; the new one may hold only what the
--                          old one missed or hadn't cut yet
--   metal_board_errors()   metal_board() with the whys and re-nests added,
--   metal_office_errors()  metal_office() likewise, for the office
-- Who: the Bend-Tech's login (the Metal-Cut login) and managers, through
-- the functions only, while nesting is switched on.
-- A miss is not a Metal-Cut defect (Luke, 21 Dec): nothing is logged on
-- the job's sheet. Nothing is deleted. Replaces nothing: metal_nest.sql
-- stays safe to run again. Needs metal_nest.sql. Ends with
-- check_metal_stick_errors().
-- =====================================================================

do $$ begin
  if to_regprocedure('public.sql_file_register(text,numeric,text,text,text[])') is not null then
    perform sql_file_register('metal_stick_errors.sql', 73, 'metal_run_renest', 'check_metal_stick_errors', '{}');
  end if;
  if to_regprocedure('public.sql_file_start(text,text[])') is not null then perform sql_file_start('metal_stick_errors.sql', '{}'); end if;
end $$;

do $$ begin
  if to_regprocedure('public.metal_run_save(uuid,jsonb)') is null or to_regprocedure('public.metal_board()') is null
     or to_regprocedure('public.has_profile()') is null then
    raise exception 'Run the earlier files first (up to metal_nest.sql). This file builds on them.';
  end if;
end $$;


-- ---------------------------------------------------------------------
-- 1. What's kept
-- ---------------------------------------------------------------------
create table if not exists metal_stick_whys (
  run_id      uuid not null,
  stick_no    int  not null,
  why         text check (why is null or why in ('bad_cut', 'didnt_cut', 'bad_material', 'machine_stopped')),   -- empty once nothing on it came off wrong
  set_at      timestamptz not null default now(),
  set_by_name text not null,
  primary key (run_id, stick_no),
  foreign key (run_id, stick_no) references metal_run_sticks (run_id, stick_no)
);

create table if not exists metal_renests (
  run_id       uuid primary key references metal_runs(id),          -- the new nest
  old_run_id   uuid not null unique references metal_runs(id),      -- the nest it replaced: one re-nest each
  renest_no    int  not null check (renest_no between 2 and 999),   -- -2, -3, …
  crossed      int[] not null default '{}',                         -- the old nest's sticks not cut, now on this one
  made_at      timestamptz not null default now(),
  made_by_name text not null
);

create or replace function metal_why_words(p_why text) returns text
language sql immutable as $$
  select case p_why when 'bad_cut' then 'bad cut' when 'didnt_cut' then 'didn''t cut' when 'bad_material' then 'bad material'
                    when 'machine_stopped' then 'machine stopped' end;
$$;


-- ---------------------------------------------------------------------
-- 2. The nests as the pages see them, with whys and re-nests added
-- ---------------------------------------------------------------------
-- runs as metal_run_json() or metal_board()'s "lately" give them; each gets its re-nest facts, and each stick its why
create or replace function metal_errors_runs(p_runs jsonb) returns jsonb
language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(
    e.r
    || case when jsonb_typeof(e.r -> 'sticks') = 'array' then jsonb_build_object('sticks', coalesce((
           select jsonb_agg(s.x || jsonb_build_object('why', w.why, 'why_words', metal_why_words(w.why)) order by s.i)
             from jsonb_array_elements(e.r -> 'sticks') with ordinality s(x, i)
             left join metal_stick_whys w on w.run_id = (e.r ->> 'id')::uuid and w.stick_no = (s.x ->> 'no')::int), '[]'::jsonb))
            else '{}'::jsonb end
    || jsonb_build_object(
         'renest', (select jsonb_build_object('no', n.renest_no, 'old_id', n.old_run_id, 'old_name', o.name, 'old_files', o.files, 'crossed', to_jsonb(n.crossed),
                      'old_sticks', coalesce((select jsonb_agg(jsonb_build_object('no', s.stick_no, 'kind', s.kind, 'entered', s.entered_in, 'given', s.given_in, 'file_no', s.file_no) order by s.stick_no)
                                       from metal_run_sticks s where s.run_id = o.id and s.stick_no = any (n.crossed)), '[]'::jsonb))
                      from metal_renests n join metal_runs o on o.id = n.old_run_id where n.run_id = (e.r ->> 'id')::uuid),
         'replaced_by', (select jsonb_build_object('id', n.run_id, 'name', nr.name, 'no', n.renest_no)
                           from metal_renests n join metal_runs nr on nr.id = n.run_id where n.old_run_id = (e.r ->> 'id')::uuid))
    order by e.i), '[]'::jsonb)
  from jsonb_array_elements(coalesce(p_runs, '[]'::jsonb)) with ordinality e(r, i);
$$;

-- the Nest tab's board: metal_board() and the whys and re-nests. The Bend-Tech's login and managers (metal_board() checks).
create or replace function metal_board_errors() returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare b jsonb := metal_board();
begin
  if not coalesce((b ->> 'on')::boolean, false) then return b; end if;
  return b || jsonb_build_object('errors', true, 'runs', metal_errors_runs(b -> 'runs'), 'lately', metal_errors_runs(b -> 'lately'));
end $$;

-- the office's Metal page: metal_office() and the same. Managers (metal_office() checks).
create or replace function metal_office_errors() returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare v jsonb := metal_office();
begin
  return v || jsonb_build_object('errors', true, 'runs', metal_errors_runs(v -> 'runs'));
end $$;


-- ---------------------------------------------------------------------
-- 3. Stick had errors
-- ---------------------------------------------------------------------
-- p: [{ part_id, missed, saw_missed }]: how many came off bad or didn't cut, the numbers themselves (sent twice, the same numbers).
-- A part not in the list came off as planned. Misses need a why; with none the stick is simply cut.
create or replace function metal_stick_errors(p_run uuid, p_stick int, p_why text, p jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare x jsonb; sp metal_stick_parts; m int; w int; tot int := 0; lst jsonb := '[]'::jsonb;
begin
  perform metal_gate();
  if not exists (select 1 from metal_runs where id = p_run and status = 'open') then raise exception 'That nest is finished. What was marked cut stays as it is.'; end if;
  if not exists (select 1 from metal_run_sticks where run_id = p_run and stick_no = p_stick) then raise exception 'That stick isn''t in the nest.'; end if;
  if p is not null and jsonb_typeof(p) <> 'array' then raise exception 'What came off wrong, as a list.'; end if;
  for x in select * from jsonb_array_elements(coalesce(p, '[]'::jsonb)) loop
    select * into sp from metal_stick_parts where run_id = p_run and stick_no = p_stick and part_id = (x ->> 'part_id')::uuid;
    if sp.part_id is null then raise exception 'A part in that list isn''t on the stick.'; end if;
    m := coalesce((x ->> 'missed')::int, 0); w := coalesce((x ->> 'saw_missed')::int, 0);
    if m < 0 or m > sp.planned then raise exception 'Between 0 and the % planned on the stick.', sp.planned; end if;
    if w < 0 or w > sp.saw_planned then raise exception 'Between 0 and the % planned from the tail.', sp.saw_planned; end if;
    tot := tot + m + w;
    lst := lst || jsonb_build_array(jsonb_build_object('part_id', sp.part_id, 'cut', sp.planned - m, 'sawn', sp.saw_planned - w));
  end loop;
  if tot > 0 and (p_why is null or p_why not in ('bad_cut', 'didnt_cut', 'bad_material', 'machine_stopped')) then
    raise exception 'Say why: bad cut, didn''t cut, bad material or machine stopped.';
  end if;
  perform metal_stick_cut(p_run, p_stick, lst);
  insert into metal_stick_whys (run_id, stick_no, why, set_by_name)
  values (p_run, p_stick, case when tot > 0 then p_why end, metal_by())
  on conflict (run_id, stick_no) do update set why = excluded.why, set_at = now(), set_by_name = excluded.set_by_name;
  return jsonb_build_object('ok', true, 'missed', tot, 'run', metal_errors_runs(jsonb_build_array(metal_run_json(p_run))) -> 0);
end $$;


-- ---------------------------------------------------------------------
-- 4. Re-nest the misses
-- ---------------------------------------------------------------------
-- p is a nest as metal_run_save() takes it. In one step: the old nest is finished (its sticks not cut go back to still
-- to cut, and are crossed off it), the new one is kept and checked as any nest is, and the new one may hold only what
-- the old one missed or hadn't cut yet, part by part. If anything is refused, nothing changes.
create or replace function metal_run_renest(p_old uuid, p_id uuid, p jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare o metal_runs; v_missed int; v_crossed int[]; v_allow jsonb; v_msg text; v_no int;
begin
  perform metal_gate();
  if p_id is null then raise exception 'The nest has no id.'; end if;
  if exists (select 1 from metal_renests where run_id = p_id) then
    return jsonb_build_object('ok', true, 'already', true, 'run', metal_errors_runs(jsonb_build_array(metal_run_json(p_id))) -> 0);
  end if;
  select * into o from metal_runs where id = p_old for update;
  if o.id is null then raise exception 'That nest isn''t on record.'; end if;
  if o.status <> 'open' then raise exception 'That nest is already finished, so what it missed is back on the list to cut. Plan a nest as usual.'; end if;
  if (p ->> 'material') is distinct from o.material_name then raise exception 'A re-nest stays in the same tube (%).', o.material_name; end if;

  -- what came off wrong on sticks marked cut
  select coalesce(sum((sp.planned - coalesce(sp.cut, sp.planned)) + (sp.saw_planned - coalesce(sp.sawn, sp.saw_planned))), 0)
    into v_missed
    from metal_stick_parts sp join metal_run_sticks s on s.run_id = sp.run_id and s.stick_no = sp.stick_no
   where sp.run_id = p_old and s.cut_at is not null;
  if v_missed = 0 then raise exception 'Nothing on that nest came off wrong, so there is nothing to re-nest. Mark a stick Stick had errors first.'; end if;

  -- what the new nest may hold, part by part: the misses, and everything on the sticks not cut yet
  select jsonb_object_agg(q.part_id, q.n) into v_allow from (
    select sp.part_id, sum(case when s.cut_at is not null
                                then (sp.planned - coalesce(sp.cut, sp.planned)) + (sp.saw_planned - coalesce(sp.sawn, sp.saw_planned))
                                else sp.planned + sp.saw_planned end)::int as n
      from metal_stick_parts sp join metal_run_sticks s on s.run_id = sp.run_id and s.stick_no = sp.stick_no
     where sp.run_id = p_old and s.released_at is null
     group by sp.part_id) q;
  select coalesce(array_agg(stick_no order by stick_no), '{}') into v_crossed
    from metal_run_sticks where run_id = p_old and cut_at is null and released_at is null;
  v_no := coalesce((select renest_no from metal_renests where run_id = p_old), 1) + 1;

  perform metal_run_done(p_old);
  perform metal_run_save(p_id, p);

  select string_agg(format('%s (%s %s): %s, where at most %s', mp.part, mp.project_id, mp.item_id, q.n, coalesce((v_allow ->> q.part_id::text)::int, 0)), '; '
                    order by mp.project_id, mp.item_id, mp.part)
    into v_msg
    from (select sp.part_id, sum(sp.planned + sp.saw_planned)::int as n from metal_stick_parts sp where sp.run_id = p_id group by sp.part_id) q
    join metal_parts mp on mp.id = q.part_id
   where q.n > coalesce((v_allow ->> q.part_id::text)::int, 0);
  if v_msg is not null then
    raise exception 'The re-nest holds more than the old nest missed or hadn''t cut: %. Check again and plan it afresh.', v_msg;
  end if;

  insert into metal_renests (run_id, old_run_id, renest_no, crossed, made_by_name) values (p_id, p_old, v_no, v_crossed, metal_by());
  return jsonb_build_object('ok', true, 'run', metal_errors_runs(jsonb_build_array(metal_run_json(p_id))) -> 0);
end $$;


-- ---------------------------------------------------------------------
-- Who reads what, and who may call what
-- ---------------------------------------------------------------------
do $$
declare t text; f text;
begin
  foreach t in array array['metal_stick_whys', 'metal_renests'] loop
    execute format('alter table %I enable row level security', t);
    execute format('drop policy if exists read_%s on %I', t, t);
    execute format('create policy read_%s on %I for select to authenticated using (is_manager())', t, t);
    execute format('drop policy if exists profile_first on %I', t);
    execute format('create policy profile_first on %I as restrictive for select to authenticated using ((select has_profile()))', t);
    execute format('revoke insert, update, delete, truncate on %I from anon, authenticated', t);
    execute format('revoke all on %I from anon', t);
    execute format('grant select on %I to authenticated', t);
  end loop;
  foreach f in array array['metal_board_errors()', 'metal_office_errors()', 'metal_stick_errors(uuid, integer, text, jsonb)', 'metal_run_renest(uuid, uuid, jsonb)'] loop
    execute format('revoke all on function %s from public, anon', f);
    execute format('grant execute on function %s to authenticated', f);
  end loop;
  foreach f in array array['metal_errors_runs(jsonb)', 'metal_why_words(text)'] loop
    execute format('revoke all on function %s from public, anon, authenticated', f);
  end loop;
end $$;


-- ---------------------------------------------------------------------
-- 5. The check. Everything it makes is undone at the end.
-- ---------------------------------------------------------------------
create or replace function check_metal_stick_errors()
returns table (step int, check_name text, result text, if_it_failed text)
language plpgsql set search_path = public as $$   -- not security definer: it switches role to test as each login
declare
  res jsonb := '[]'; tbl text; bad text := ''; ok boolean; msg text; v jsonb; f text;
  mgr uuid; sup uuid; bt uuid := gen_random_uuid(); as_bt text; as_mgr text; as_sup text;
  f1 uuid; f2 uuid; p1 uuid; p2 uuid; r1 uuid := gen_random_uuid(); r2 uuid := gen_random_uuid(); r3 uuid := gen_random_uuid(); r4 uuid := gen_random_uuid();
  tube text := 'Zz check tube errors 1x1'; plan jsonb; renest jsonb;
begin
  -- 1: the two tables fenced like the rest
  foreach tbl in array array['metal_stick_whys', 'metal_renests'] loop
    if to_regclass('public.' || tbl) is null then bad := bad || tbl || ' is missing. '; continue; end if;
    if not (select relrowsecurity from pg_class where oid = ('public.' || tbl)::regclass) then bad := bad || tbl || ' has no read rules. '; end if;
    if not exists (select 1 from pg_policies where schemaname = 'public' and tablename = tbl and policyname = 'profile_first') then bad := bad || tbl || ' lacks profile_first. '; end if;
    if has_table_privilege('authenticated', 'public.' || tbl, 'insert') or has_table_privilege('authenticated', 'public.' || tbl, 'update')
       or has_table_privilege('authenticated', 'public.' || tbl, 'delete') or has_table_privilege('anon', 'public.' || tbl, 'select') then
      bad := bad || tbl || ' can be written or read without the functions. '; end if;
  end loop;
  foreach f in array array['metal_board_errors()', 'metal_office_errors()', 'metal_stick_errors(uuid,integer,text,jsonb)', 'metal_run_renest(uuid,uuid,jsonb)'] loop
    if to_regprocedure('public.' || f) is null then bad := bad || f || ' is missing. ';
    elsif has_function_privilege('anon', 'public.' || f, 'execute') or not has_function_privilege('authenticated', 'public.' || f, 'execute') then
      bad := bad || f || ' isn''t open to signed-in logins only. '; end if;
  end loop;
  if to_regprocedure('public.metal_errors_runs(jsonb)') is null or has_function_privilege('authenticated', 'public.metal_errors_runs(jsonb)', 'execute') then
    bad := bad || 'metal_errors_runs() is missing or can be called by a login. '; end if;
  res := res || check_row(1, 'The whys and re-nests are kept in two tables with read rules and the profile-first rule; nobody writes them but through the functions, and only signed-in logins call those', bad = '',
    bad || 'Run metal_stick_errors.sql again.');

  select id into mgr from profiles where role in ('manager', 'admin') and active order by full_name limit 1;
  select p.id into sup from profiles p where p.role = 'supervisor' and p.active and not coalesce(p.look_up, false) order by p.full_name limit 1;
  if mgr is null or sup is null then
    res := res || check_row(2, 'A manager and a supervisor login to try it with', false,
      concat_ws(' ', case when mgr is null then 'No manager.' end, case when sup is null then 'No supervisor.' end));
    return query select (x->>'step')::int, x->>'name', x->>'result', x->>'msg' from jsonb_array_elements(res) x;
    return;
  end if;
  as_bt := json_build_object('sub', bt, 'role', 'authenticated')::text;
  as_mgr := json_build_object('sub', mgr, 'role', 'authenticated')::text;
  as_sup := json_build_object('sub', sup, 'role', 'authenticated')::text;

  begin    -- everything below is undone at the end, whatever happens
    insert into auth.users (id, email) values (bt, 'check-errors-' || bt || '@example.com');
    insert into machine_logins (user_id, machine) values (bt, 'bendtech');
    update metal_switch set is_on = true where id;
    update metal_settings set dead_zone_in = 10.5, trim_in = 1, keep_in = 28, saw_kerf_in = 0.125 where id;
    insert into machine_files (project_id, item_id, part, machine, rev, file_name, path, size_bytes, sha256, uploaded_by, stored_at, picked_up_at)
    values ('PROJ-99972', 'TA-01', 'Leg', 'bendtech', 1, 'PROJ-99972_TA-01_Leg_r1.btdp', 'check/' || gen_random_uuid(), 1000, repeat('a1', 32), mgr, now(), now()) returning id into f1;
    insert into machine_files (project_id, item_id, part, machine, rev, file_name, path, size_bytes, sha256, uploaded_by, stored_at, picked_up_at)
    values ('PROJ-99972', 'TA-01', 'Rail', 'bendtech', 1, 'PROJ-99972_TA-01_Rail_r1.btdp', 'check/' || gen_random_uuid(), 1000, repeat('b2', 32), mgr, now(), now()) returning id into f2;
    insert into metal_tubes (material_name, stick_length_in) values (tube, 240) on conflict (material_name) do update set stick_length_in = 240;
    perform set_config('request.jwt.claims', as_bt, true); execute 'set local role authenticated';
    v := metal_parts_report(jsonb_build_array(
      jsonb_build_object('file_id', f1, 'sha256', repeat('a1', 32), 'name', 'Leg', 'material', tube, 'length', 29, 'qty', 20, 'plain', false, 'labelled', true, 'version', '1.17.21.0'),
      jsonb_build_object('file_id', f2, 'sha256', repeat('b2', 32), 'name', 'Rail', 'material', tube, 'length', 52, 'qty', 4, 'plain', false, 'labelled', true, 'version', '1.17.21.0')));
    execute 'reset role';
    select id into p1 from metal_parts where file_id = f1; select id into p2 from metal_parts where file_id = f2;
    -- three full sticks: 7 legs, 7 legs, 4 rails
    plan := jsonb_build_object('material', tube, 'name', 'Check errors', 'marks', true, 'entered', '{}'::jsonb, 'sticks', jsonb_build_array(
      jsonb_build_object('kind', 'full', 'entered', 240, 'parts', (select jsonb_agg(p1) from generate_series(1, 7))),
      jsonb_build_object('kind', 'full', 'entered', 240, 'parts', (select jsonb_agg(p1) from generate_series(1, 7))),
      jsonb_build_object('kind', 'full', 'entered', 240, 'parts', (select jsonb_agg(p2) from generate_series(1, 4)))));

    -- 2: Stick had errors: misses need a why; the rest count as cut; the why is kept with the stick; sent twice, the same
    begin
      perform set_config('request.jwt.claims', as_bt, true); execute 'set local role authenticated';
      v := metal_run_save(r1, plan);
      begin v := metal_stick_errors(r1, 1, null, jsonb_build_array(jsonb_build_object('part_id', p1, 'missed', 2))); ok := false; msg := 'Misses were kept with no why.';
      exception when others then ok := sqlerrm like '%Say why%'; msg := sqlerrm; end;
      begin v := metal_stick_errors(r1, 1, 'bad_cut', jsonb_build_array(jsonb_build_object('part_id', p1, 'missed', 8))); ok := false; msg := 'More missed than were planned on the stick.';
      exception when others then if sqlerrm not like '%Between 0 and the 7%' then ok := false; msg := sqlerrm; end if; end;
      v := metal_stick_errors(r1, 1, 'bad_cut', jsonb_build_array(jsonb_build_object('part_id', p1, 'missed', 2)));
      v := metal_stick_errors(r1, 1, 'bad_cut', jsonb_build_array(jsonb_build_object('part_id', p1, 'missed', 2)));
      v := metal_board_errors();
      execute 'reset role';
      ok := ok and (select cut_dragon = 5 and in_nest = 7 and owed = 8 from v_metal_parts where id = p1)
        and (select why = 'bad_cut' from metal_stick_whys where run_id = r1 and stick_no = 1)
        and (v ->> 'errors')::boolean
        and exists (select 1 from jsonb_array_elements(v -> 'runs') r, jsonb_array_elements(r -> 'sticks') s
                     where (r ->> 'id')::uuid = r1 and (s ->> 'no')::int = 1 and s ->> 'why' = 'bad_cut' and s ->> 'why_words' = 'bad cut');
      msg := coalesce(case when ok then null else msg end, (select format('leg: cut %s, in nest %s, owed %s', cut_dragon, in_nest, owed) from v_metal_parts where id = p1));
    exception when others then execute 'reset role'; ok := false; msg := 'Error: ' || sqlerrm; end;
    res := res || check_row(2, 'Stick had errors: 2 of 7 legs came off bad (bad cut), sent twice, is 5 cut and 2 to cut again; misses with no why, or more than were on the stick, are refused; the why is kept with the stick and shown on the board', ok, msg);

    -- 3: changed back to nothing wrong, the why goes empty and the stick counts in full
    begin
      perform set_config('request.jwt.claims', as_bt, true); execute 'set local role authenticated';
      v := metal_stick_errors(r1, 1, null, '[]'::jsonb);
      execute 'reset role';
      ok := (select cut_dragon = 7 and in_nest = 7 and owed = 6 from v_metal_parts where id = p1) and (select why is null from metal_stick_whys where run_id = r1 and stick_no = 1);
      perform set_config('request.jwt.claims', as_bt, true); execute 'set local role authenticated';
      v := metal_stick_errors(r1, 1, 'machine_stopped', jsonb_build_array(jsonb_build_object('part_id', p1, 'missed', 2)));
      execute 'reset role';
      ok := ok and (select why = 'machine_stopped' from metal_stick_whys where run_id = r1 and stick_no = 1);
      msg := (select format('leg: cut %s, owed %s', cut_dragon, owed) from v_metal_parts where id = p1);
    exception when others then execute 'reset role'; ok := false; msg := 'Error: ' || sqlerrm; end;
    res := res || check_row(3, 'Changed to nothing came off wrong, the stick counts in full and its why is emptied (kept, not deleted); changed back, the new why is kept', ok, msg);

    -- 4: a re-nest holding more than the old nest missed or hadn't cut is refused, and nothing changes
    begin
      perform set_config('request.jwt.claims', as_bt, true); execute 'set local role authenticated';
      begin v := metal_run_renest(r1, r2, jsonb_build_object('material', tube, 'name', 'Check errors-2', 'marks', true, 'sticks', jsonb_build_array(
          jsonb_build_object('kind', 'full', 'entered', 240, 'parts', (select jsonb_agg(p1) from generate_series(1, 7))),
          jsonb_build_object('kind', 'full', 'entered', 240, 'parts', (select jsonb_agg(p1) from generate_series(1, 3)))))); ok := false; msg := 'A re-nest of 10 legs was kept where 9 were missed or not cut.';
      exception when others then ok := sqlerrm like '%more than the old nest missed%'; msg := sqlerrm; end;
      begin v := metal_run_renest(r1, r2, jsonb_set(plan, '{material}', '"Some other tube"')); ok := false; msg := 'A re-nest in another tube was kept.';
      exception when others then if sqlerrm not like '%same tube%' then ok := false; msg := sqlerrm; end if; end;
      execute 'reset role';
      ok := ok and (select status = 'open' from metal_runs where id = r1) and not exists (select 1 from metal_runs where id = r2)
        and not exists (select 1 from metal_run_sticks where run_id = r1 and released_at is not null) and not exists (select 1 from metal_renests where old_run_id = r1);
    exception when others then execute 'reset role'; ok := false; msg := 'Error: ' || sqlerrm; end;
    res := res || check_row(4, 'A re-nest holding more than the old nest missed or hadn''t cut, or in another tube, is refused, and the old nest stays open as it was', ok, msg);

    -- 5: the re-nest: the old nest finished, its sticks not cut crossed off, the new one -2 holding the misses and those sticks
    renest := jsonb_build_object('material', tube, 'name', 'Check errors-2', 'marks', true, 'sticks', jsonb_build_array(
      jsonb_build_object('kind', 'full', 'entered', 240, 'parts', (select jsonb_agg(p1) from generate_series(1, 7))),
      jsonb_build_object('kind', 'full', 'entered', 240, 'parts', (select jsonb_agg(x) from (select p1 as x from generate_series(1, 2) union all select p2 from generate_series(1, 2)) q)),
      jsonb_build_object('kind', 'full', 'entered', 240, 'parts', jsonb_build_array(p2, p2))));
    begin
      perform set_config('request.jwt.claims', as_bt, true); execute 'set local role authenticated';
      v := metal_run_renest(r1, r2, renest); v := metal_run_renest(r1, r2, renest);
      ok := (v ->> 'already')::boolean and (v #>> '{run,renest,no}')::int = 2 and v #> '{run,renest,crossed}' = '[2, 3]'::jsonb;
      v := metal_board_errors();
      execute 'reset role';
      ok := ok and (select status = 'done' from metal_runs where id = r1) and (select status = 'open' from metal_runs where id = r2)
        and (select count(*) = 2 from metal_run_sticks where run_id = r1 and released_at is not null and cut_at is null)
        and (select cut_dragon = 5 and in_nest = 9 and owed = 6 from v_metal_parts where id = p1)
        and (select in_nest = 4 and owed = 0 from v_metal_parts where id = p2)
        and exists (select 1 from jsonb_array_elements(v -> 'lately') x where (x ->> 'id')::uuid = r1 and x #>> '{replaced_by,name}' = 'Check errors-2');
      msg := coalesce(case when ok then null else msg end, (select format('leg: cut %s, in nest %s, owed %s', cut_dragon, in_nest, owed) from v_metal_parts where id = p1));
    exception when others then execute 'reset role'; ok := false; msg := 'Error: ' || sqlerrm; end;
    res := res || check_row(5, 'Re-nest the misses, sent twice, is kept once: the old nest is finished with its 2 sticks not cut crossed off, the new one (-2) holds the 2 bad legs and what those sticks held, and the old one says what replaced it', ok, msg);

    -- 6: a re-nest of a re-nest is -3; with nothing wrong there is nothing to re-nest; a floor login is refused
    begin
      perform set_config('request.jwt.claims', as_bt, true); execute 'set local role authenticated';
      begin v := metal_run_renest(r2, r3, renest); ok := false; msg := 'A nest with nothing wrong was re-nested.';
      exception when others then ok := sqlerrm like '%nothing to re-nest%'; msg := sqlerrm; end;
      v := metal_stick_errors(r2, 2, 'bad_material', jsonb_build_array(jsonb_build_object('part_id', p2, 'missed', 1)));
      v := metal_run_renest(r2, r3, jsonb_build_object('material', tube, 'name', 'Check errors-3', 'marks', true, 'sticks', jsonb_build_array(
          jsonb_build_object('kind', 'full', 'entered', 240, 'parts', (select jsonb_agg(p1) from generate_series(1, 7))),
          jsonb_build_object('kind', 'cutoff', 'entered', 96, 'parts', jsonb_build_array(p2)))));
      execute 'reset role';
      ok := ok and (select renest_no = 3 and crossed = '{1,3}' from metal_renests where run_id = r3);
      perform set_config('request.jwt.claims', as_sup, true); execute 'set local role authenticated';
      begin v := metal_stick_errors(r3, 1, 'bad_cut', '[]'::jsonb); ok := false; msg := 'A supervisor marked a stick.';
      exception when others then null; end;
      begin v := metal_run_renest(r3, r4, renest); ok := false; msg := 'A supervisor re-nested.';
      exception when others then null; end;
      begin v := metal_board_errors(); ok := false; msg := 'A supervisor opened the board.';
      exception when insufficient_privilege then null; end;
      execute 'reset role';
      perform set_config('request.jwt.claims', as_mgr, true); execute 'set local role authenticated';
      v := metal_office_errors();
      execute 'reset role';
      ok := ok and (v ->> 'errors')::boolean and not exists (select 1 from metal_runs where id = r4)
        and exists (select 1 from jsonb_array_elements(v -> 'runs') r, jsonb_array_elements(r -> 'sticks') s
                     where (r ->> 'id')::uuid = r2 and (s ->> 'no')::int = 2 and s ->> 'why' = 'bad_material');
    exception when others then execute 'reset role'; ok := false; msg := 'Error: ' || sqlerrm; end;
    res := res || check_row(6, 'A re-nest of the -2 is -3; a nest with nothing wrong isn''t re-nested; a floor login can''t mark, re-nest or open the board; the office sees every stick''s why', ok, msg);

    raise exception using errcode = 'P0001', message = '__check_metal_stick_errors_undo__';
  exception when others then
    begin execute 'reset role'; exception when others then null; end;
    if sqlerrm <> '__check_metal_stick_errors_undo__' then
      res := res || check_row(99, 'The check ran to the end', false, 'It stopped early: ' || sqlerrm);
    end if;
  end;
  perform set_config('request.jwt.claims', '', true);
  return query select (x->>'step')::int, x->>'name', x->>'result', x->>'msg' from jsonb_array_elements(res) x;
end;
$$;
revoke all on function check_metal_stick_errors() from public, anon, authenticated;

select * from check_metal_stick_errors();
