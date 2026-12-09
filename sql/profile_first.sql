-- =====================================================================
-- profile_first.sql — a login with no profile reads nothing but what is named for it (18 Nov 2026)
--
-- Review finding R-30. The read rules treated a signed-in login that has
-- no profile as a real-lane supervisor: am_test() answers false for it, so
-- sees_lane(false) said yes, and several tables' read rules were simply
-- "true". The Homag and Bend-Tech logins have no profile on purpose, so
-- from either machine's PC a browser console could read every job, sheet,
-- count and work order page, and the floor's logs and photos. Nothing
-- could be changed. And the whole fence against the outside rested on one
-- Supabase switch (Allow new users to sign up) staying off.
--
-- 1. has_profile(): does this login have a profile (a person, or a look-up
--    or lab login)? A machine login doesn't.
-- 2. sees_lane() says no to a login with no profile. Everyone with a
--    profile reads exactly what they did before.
-- 3. Every table in public gets one extra read rule, profile_first, which
--    is restrictive: it is ANDed with the table's own rules, so no rule
--    written before or after it can let a login with no profile read a
--    row. Two tables are left out on purpose, the ones named for the
--    machines: machine_files (a machine reads its own files' rows) and
--    machine_logins (a machine reads its own row).
-- 4. Storage gets the same: a login with no profile reads only the
--    machine-files bucket, and there only what its own rule allows.
-- 5. check_profile_first(): the PASS/FAIL check (it undoes itself). It
--    fails if a table is added later without the rule.
--
-- THE RULE FOR EVERY LATER FILE: a new table gets
--    create policy profile_first on <table> as restrictive for select
--      to authenticated using ((select has_profile()));
-- unless it is one a machine login must read, which is then added to
-- profile_first_exempt() in the same file, with the reason.
--
-- Nothing a supervisor, the office, Delivery, sales or the TV sees or does
-- changes, and no page changes. machine.html reads machine_files, its own
-- machine_logins row and its own files, as before.
--
-- Replaces sees_lane() from job_status.sql (and problems.sql before it), so
-- those files now stop if run again. Changes no other file's rules:
-- profile_first sits beside them.
-- Run order 65. Safe to run twice. Registers itself: one paste. Ends with
-- check_profile_first(): every row should say PASS.
-- =====================================================================

do $$ begin
  if to_regprocedure('public.sql_file_register(text,numeric,text,text,text[])') is not null then
    perform sql_file_register('profile_first.sql', 65, 'has_profile', 'check_profile_first', '{problems.sql,job_status.sql}');
  end if;
  if to_regprocedure('public.sql_file_start(text,text[])') is not null then perform sql_file_start('profile_first.sql', '{problems.sql,job_status.sql}'); end if;
end $$;

do $$ begin
  if to_regprocedure('public.am_look_up()') is null then raise exception 'Run job_status.sql first. This file builds on it.'; end if;
  if to_regclass('public.machine_logins') is null then raise exception 'Run machine_files.sql first. This file builds on it.'; end if;
  if to_regprocedure('public.check_checks_clean()') is null then raise exception 'Run checks_clean.sql first. This file comes after it.'; end if;
  if to_regprocedure('public.which_database()') is null then raise exception 'Run which_database.sql first. This file comes after it.'; end if;
end $$;

-- ---------------------------------------------------------------------
-- 1. has_profile()
-- ---------------------------------------------------------------------
create or replace function has_profile() returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from profiles where id = auth.uid());
$$;
revoke all on function has_profile() from public, anon;
grant execute on function has_profile() to authenticated;

-- The tables a login with no profile may read, each by its own rule. Add a table here only for a machine login.
create or replace function profile_first_exempt() returns text[]
language sql immutable set search_path = public as $$
  select array['machine_files',     -- machine.html: a machine reads its own files' rows (machine = my_machine())
               'machine_logins'];   -- a machine reads its own row (user_id = auth.uid())
$$;
revoke all on function profile_first_exempt() from public, anon, authenticated;

-- ---------------------------------------------------------------------
-- 2. The lane rule: no profile, no lane
-- ---------------------------------------------------------------------
-- As job_status.sql left it, plus has_profile(). A manager always has a profile.
create or replace function sees_lane(p_is_test boolean) returns boolean
language sql stable security definer set search_path = public as $$
  select (has_profile() and coalesce(p_is_test, false) = am_test() and not am_look_up()) or is_manager();
$$;
revoke all on function sees_lane(boolean) from public, anon;
grant execute on function sees_lane(boolean) to authenticated;

-- ---------------------------------------------------------------------
-- 3. Every table: the restrictive rule
-- ---------------------------------------------------------------------
-- "(select has_profile())" is worked out once per query, not once per row.
do $$
declare t record;
begin
  for t in select c.oid::regclass as rel
             from pg_class c
            where c.relnamespace = 'public'::regnamespace and c.relkind in ('r', 'p')
              and c.relname <> all (profile_first_exempt())
            order by c.relname loop
    execute format('drop policy if exists profile_first on %s', t.rel);
    execute format('create policy profile_first on %s as restrictive for select to authenticated using ((select has_profile()))', t.rel);
  end loop;
  -- an exempt table never carries it (if one was fenced by an earlier run and exempted since)
  for t in select c.oid::regclass as rel from pg_class c
            where c.relnamespace = 'public'::regnamespace and c.relkind in ('r', 'p') and c.relname = any (profile_first_exempt()) loop
    execute format('drop policy if exists profile_first on %s', t.rel);
  end loop;
end $$;

-- ---------------------------------------------------------------------
-- 4. Storage: no profile, only the machine-files bucket
-- ---------------------------------------------------------------------
drop policy if exists "shop floor: no profile, machine files only" on storage.objects;
create policy "shop floor: no profile, machine files only" on storage.objects
  as restrictive for select to authenticated
  using (bucket_id = 'machine-files' or (select public.has_profile()));

-- ---------------------------------------------------------------------
-- 5. What a login reads, table by table (SQL Editor only; the check uses it)
-- ---------------------------------------------------------------------
-- select * from reads_as('<a login''s id>');  →  every table, view and storage bucket that login reads a row of, with how many.
create or replace function reads_as(p_login uuid)
returns table (what text, rows_read bigint)
language plpgsql set search_path = public as $$   -- not security definer: it switches role to read as that login
declare r record; c bigint;
begin
  perform set_config('request.jwt.claims', json_build_object('sub', p_login, 'role', 'authenticated')::text, true);
  for r in select c2.oid::regclass::text as rel
             from pg_class c2
            where c2.relnamespace = 'public'::regnamespace and c2.relkind in ('r', 'p', 'v', 'm')
            order by 1 loop
    c := 0;
    begin
      execute 'set local role authenticated';
      execute format('select count(*) from %s', r.rel) into c;
      execute 'reset role';
    exception when others then execute 'reset role'; c := 0;      -- not allowed to read it at all
    end;
    if c > 0 then what := r.rel; rows_read := c; return next; end if;
  end loop;
  for r in select b.id from storage.buckets b order by 1 loop
    c := 0;
    begin
      execute 'set local role authenticated';
      select count(*) into c from storage.objects o where o.bucket_id = r.id;
      execute 'reset role';
    exception when others then execute 'reset role'; c := 0;
    end;
    if c > 0 then what := 'files: ' || r.id; rows_read := c; return next; end if;
  end loop;
  perform set_config('request.jwt.claims', '', true);
end $$;
revoke all on function reads_as(uuid) from public, anon, authenticated;

-- ---------------------------------------------------------------------
-- 6. The check
-- ---------------------------------------------------------------------
create or replace function check_profile_first()
returns table (step int, check_name text, result text, if_it_failed text)
language plpgsql set search_path = public as $$   -- not security definer: it switches role to test as each login
declare
  res    jsonb := '[]';
  ok     boolean;  msg text;  n int;  m int;  k int;
  nobody uuid := gen_random_uuid();          -- a signed-in login with no profile and no machine
  mach   uuid := gen_random_uuid();          -- a stand-in machine login
  mgr    uuid;  sup uuid;  look uuid;
  tag    text := 'profile-first-check/' || gen_random_uuid();
begin
  select id into mgr from profiles where role in ('manager', 'admin') and active and not is_test order by full_name limit 1;
  select id into sup from profiles where role = 'supervisor' and active and not is_test and not look_up
                                      and cardinality(departments) > 0 order by full_name limit 1;
  select id into look from profiles where look_up and active order by full_name limit 1;

  -- ---- 1. every table carries the rule ---------------------------------------------------------
  select count(*), string_agg(c.relname, ', ' order by c.relname) into n, msg
    from pg_class c
   where c.relnamespace = 'public'::regnamespace and c.relkind in ('r', 'p') and c.relname <> all (profile_first_exempt())
     and (not c.relrowsecurity
          or not exists (select 1 from pg_policy p where p.polrelid = c.oid and p.polname = 'profile_first' and not p.polpermissive
                            and p.polcmd = 'r' and pg_get_expr(p.polqual, p.polrelid) like '%has_profile()%'));
  res := res || check_row(1, 'Every table has row-level security on and the profile_first rule (all but the two named for the machines)', n = 0,
    format('%s without it: %s. A new table needs: create policy profile_first on <table> as restrictive for select to authenticated using ((select has_profile())); Bring this line to Claude in a chat.', n, msg));

  -- ---- 2. storage carries it; no read rule is written for "no login" ----------------------------
  select count(*) into n from pg_policy p
   where p.polrelid = 'storage.objects'::regclass and p.polname = 'shop floor: no profile, machine files only' and not p.polpermissive and p.polcmd = 'r';
  select count(*), string_agg(distinct p.schemaname || '.' || p.tablename, ', ') into m, msg from pg_policies p
   where ((p.schemaname = 'public') or (p.schemaname = 'storage' and p.tablename = 'objects'))
     and (p.roles && array['anon', 'public']::name[]);
  res := res || check_row(2, 'Storage has the same rule, and no rule anywhere lets someone with no login read', n = 1 and m = 0,
    format('Storage rule present: %s. Rules open to no login: %s (%s). Bring this line to Claude in a chat.', n = 1, m, coalesce(msg, 'none')));

  begin    -- everything below is undone at the end
    -- stand-in files, so the storage rules have something to hide (and to show)
    insert into storage.objects (bucket_id, name, metadata) values
      ('photos', tag || '.jpg', '{"size": 10}'), ('work-orders', tag || '.png', '{"size": 10}');
    insert into auth.users (id, email) values (mach, 'check-machine-' || mach || '@example.com');
    insert into machine_logins (user_id, machine) values (mach, 'homag');

    -- ---- 3. a login with no profile reads nothing at all ----------------------------------------
    begin
      select count(*), string_agg(r.what || ' (' || r.rows_read || ')', ', ') into n, msg from reads_as(nobody) r;
      ok := n = 0;
      perform set_config('request.jwt.claims', json_build_object('sub', nobody, 'role', 'authenticated')::text, true);
      execute 'set local role authenticated';
      if sees_lane(false) or sees_lane(true) or has_profile() then ok := false; msg := concat_ws('; ', msg, 'sees_lane() or has_profile() said yes'); end if;
      execute 'reset role';
    exception when others then execute 'reset role'; ok := false; msg := 'Error: ' || sqlerrm;
    end;
    res := res || check_row(3, 'A signed-in login with no profile reads no row of any table or view and no file in any bucket', ok,
      'It reads: ' || coalesce(msg, '?') || '. Do not switch on sign-ups. Bring this line to Claude in a chat.');

    -- ---- 4. a machine login reads its own, and nothing else ---------------------------------------
    begin
      select count(*), string_agg(r.what || ' (' || r.rows_read || ')', ', ') into n, msg
        from reads_as(mach) r where r.what not in ('machine_files', 'machine_logins', 'files: machine-files');
      select coalesce(sum(r.rows_read), 0) into k from reads_as(mach) r where r.what = 'machine_logins';
      perform set_config('request.jwt.claims', json_build_object('sub', mach, 'role', 'authenticated')::text, true);
      execute 'set local role authenticated';
      ok := n = 0 and k = 1 and my_machine() = 'homag' and which_database() in ('live', 'test');
      msg := format('Reads besides its own: %s. Its own machine_logins rows: %s (want 1). my_machine(): %s.', coalesce(msg, 'nothing'), k, my_machine());
      execute 'reset role';
    exception when others then execute 'reset role'; ok := false; msg := 'Error: ' || sqlerrm;
    end;
    res := res || check_row(4, 'A machine login still knows which machine it is and reads its own row, and nothing of the floor', ok, msg);

    -- ---- 5. people read as before -------------------------------------------------------------------
    begin
      ok := true; msg := null;
      if mgr is null or sup is null then ok := false; msg := 'No manager or supervisor login to try it with. Set up the logins first.';
      else
        select count(*) into n from sheets;  select count(*) into m from jobs where not is_test;
        perform set_config('request.jwt.claims', json_build_object('sub', sup, 'role', 'authenticated')::text, true);
        execute 'set local role authenticated';
        if (select count(*) from sheets) <> n or (select count(*) from jobs where not is_test) <> m or not sees_lane(false) or not has_profile()
           or (select count(*) from profiles) <> 1 then
          ok := false; msg := 'A supervisor no longer reads every sheet and real job, or its own profile.'; end if;
        if (select count(*) from storage.objects where name like tag || '%') <> 2 then
          ok := false; msg := concat_ws(' ', msg, 'A supervisor no longer reads a photo and a work order page.'); end if;
        execute 'reset role';
        perform set_config('request.jwt.claims', json_build_object('sub', mgr, 'role', 'authenticated')::text, true);
        execute 'set local role authenticated';
        if (select count(*) from sheets) <> n or not sees_lane(false) or not sees_lane(true)
           or (select count(*) from storage.objects where name like tag || '%') <> 2 then
          ok := false; msg := concat_ws(' ', msg, 'A manager no longer reads every sheet, both lanes, a photo and a work order page.'); end if;
        execute 'reset role';
        if look is not null then
          perform set_config('request.jwt.claims', json_build_object('sub', look, 'role', 'authenticated')::text, true);
          execute 'set local role authenticated';
          if sees_lane(false) or not has_profile() then ok := false; msg := concat_ws(' ', msg, 'A look-up login''s lane rule changed.'); end if;
          execute 'reset role';
        end if;
      end if;
    exception when others then execute 'reset role'; ok := false; msg := 'Error: ' || sqlerrm;
    end;
    res := res || check_row(5, 'A supervisor and a manager read what they did before' || case when look is not null then '; a look-up login is fenced as before' else '' end, ok, msg);

    -- ---- 6. no login at all: nothing, as ever -------------------------------------------------------
    begin
      perform set_config('request.jwt.claims', '', true);
      execute 'set local role anon';
      n := 0;
      begin select count(*) into n from sheets; exception when insufficient_privilege then n := 0; end;
      begin select n + count(*) into n from jobs; exception when insufficient_privilege then null; end;
      begin select n + count(*) into n from storage.objects where name like tag || '%'; exception when insufficient_privilege then null; end;
      begin perform has_profile(); n := n + 1000; exception when insufficient_privilege then null; end;
      execute 'reset role';
      ok := n = 0; msg := format('With no login: %s (want 0; 1000 or more means has_profile() answers no login).', n);
    exception when others then execute 'reset role'; ok := false; msg := 'Error: ' || sqlerrm;
    end;
    res := res || check_row(6, 'With no login at all: no sheet, no job, no file, and has_profile() isn''t answered', ok, msg);

    raise exception 'undo' using errcode = 'P0099';
  exception
    when sqlstate 'P0099' then null;
    when others then res := res || check_row(9, 'The check ran to its end', false, 'Error: ' || sqlerrm);
  end;
  perform set_config('request.jwt.claims', '', true);

  return query select (r->>'step')::int, r->>'name', r->>'result', r->>'msg' from jsonb_array_elements(res) r;
end $$;
revoke all on function check_profile_first() from public, anon, authenticated;

select * from check_profile_first();
