-- =====================================================================
-- test_notes.sql — notes and ticks for the What's new page on test (19 Nov 2026)
--
-- The test app's What's new and notes page (testing.html, reached by
-- tapping the TEST bar). Testers tick the things they tried and leave
-- notes; Luke and David mark a note dealt with. The list of changes itself
-- is a file in the repo (sf-whats-new.js), not in the database.
--
-- 1. test_notes: one row a note. Nothing is ever deleted; "dealt with"
--    can be set and taken back, and both are kept.
-- 2. test_ticks: who tried which line of a change, set absolutely
--    (ticked or not), one row per person per line.
-- 3. Four functions the page calls, and nothing else: no login reads or
--    writes the tables directly.
--      test_notes_load()           everything the page shows
--      test_note_add(id, about, text)
--      test_tick_set(change, line, ticked)
--      test_note_mark(id, dealt_with)   Luke and David (managers) only
--    Adding a note or a tick works only on the test database. On live
--    the same file runs (the two run the same files) and the tables stay
--    empty; the page there says it is for the test app.
-- 4. check_test_notes(): the PASS/FAIL check, undoing itself.
--
-- A new page and new tables: nothing a supervisor, the office, Delivery,
-- sales or the TV sees or does changes. Needs profile_first.sql (65)
-- first: both tables carry its profile_first rule.
--
-- Run order 66. Replaces nothing. Safe to run twice. Registers itself:
-- one paste. Ends with check_test_notes(): every row should say PASS.
-- =====================================================================

do $$ begin
  if to_regprocedure('public.sql_file_register(text,numeric,text,text,text[])') is not null then
    perform sql_file_register('test_notes.sql', 66, 'test_notes_load', 'check_test_notes', '{}');
  end if;
  if to_regprocedure('public.sql_file_start(text,text[])') is not null then perform sql_file_start('test_notes.sql', '{}'); end if;
end $$;

do $$ begin
  if to_regprocedure('public.has_profile()') is null then raise exception 'Run profile_first.sql first. This file comes after it.'; end if;
  if to_regprocedure('public.which_database()') is null then raise exception 'Run which_database.sql first. This file comes after it.'; end if;
end $$;

-- ---------------------------------------------------------------------
-- 1, 2. The tables
-- ---------------------------------------------------------------------
create table if not exists test_notes (
  id            uuid primary key default gen_random_uuid(),
  client_id     uuid not null unique,                  -- the page's id for this note: sent twice, kept once
  about         text not null default '' check (length(about) <= 60),   -- a change's key from sf-whats-new.js; '' = something else
  body          text not null check (length(body) between 1 and 2000),
  by_user       uuid not null,
  by_name       text not null,
  created_at    timestamptz not null default now(),
  done_at       timestamptz,                           -- dealt with (null = open)
  done_by_name  text,
  done_changed_at timestamptz                          -- last time dealt with was set or taken back
);
create table if not exists test_ticks (
  change_key    text not null check (length(change_key) between 1 and 60),
  line_key      text not null check (length(line_key) between 1 and 60),
  user_id       uuid not null,
  by_name       text not null,
  ticked        boolean not null,
  at            timestamptz not null default now(),
  primary key (change_key, line_key, user_id)
);
alter table test_notes enable row level security;
alter table test_ticks enable row level security;
revoke all on test_notes, test_ticks from public, anon, authenticated;
drop policy if exists profile_first on test_notes;
create policy profile_first on test_notes as restrictive for select to authenticated using ((select has_profile()));
drop policy if exists profile_first on test_ticks;
create policy profile_first on test_ticks as restrictive for select to authenticated using ((select has_profile()));

-- ---------------------------------------------------------------------
-- 3. What the page calls
-- ---------------------------------------------------------------------
create or replace function test_notes_load() returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  if not has_profile() then raise exception 'Sign in with your own login to see the notes.'; end if;
  return jsonb_build_object(
    'site', which_database(),
    'me', jsonb_build_object('name', my_name(), 'manager', is_manager()),
    'notes', coalesce((select jsonb_agg(jsonb_build_object('id', n.id, 'about', n.about, 'body', n.body, 'by', n.by_name,
                          'at', n.created_at, 'done_at', n.done_at, 'done_by', n.done_by_name) order by n.created_at)
                       from test_notes n), '[]'),
    'ticks', coalesce((select jsonb_agg(jsonb_build_object('change', t.change_key, 'line', t.line_key, 'by', t.by_name,
                          'mine', t.user_id = auth.uid()) order by t.at)
                       from test_ticks t where t.ticked), '[]'));
end $$;

create or replace function test_notes_writable() returns void
language plpgsql stable security definer set search_path = public as $$
begin
  if which_database() <> 'test' then raise exception 'Notes are kept on the test app only. Nothing was saved.'; end if;
  if not has_profile() then raise exception 'Sign in with your own login to leave a note.'; end if;
end $$;

create or replace function test_note_add(p_client_id uuid, p_about text, p_body text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare v_body text := btrim(coalesce(p_body, '')); v_about text := btrim(coalesce(p_about, ''));
begin
  perform test_notes_writable();
  if p_client_id is null then raise exception 'The page sent a note without its id. Reload and try again.'; end if;
  if v_body = '' then raise exception 'Type a few words first.'; end if;
  if length(v_body) > 2000 then raise exception 'That note is longer than 2,000 letters. Split it in two.'; end if;
  if length(v_about) > 60 then raise exception 'The page sent a change name that is too long. Reload and try again.'; end if;
  insert into test_notes (client_id, about, body, by_user, by_name)
  values (p_client_id, v_about, v_body, auth.uid(), my_name())
  on conflict (client_id) do nothing;
  return jsonb_build_object('ok', true);
end $$;

create or replace function test_tick_set(p_change text, p_line text, p_ticked boolean) returns jsonb
language plpgsql security definer set search_path = public as $$
begin
  perform test_notes_writable();
  if coalesce(btrim(p_change), '') = '' or coalesce(btrim(p_line), '') = '' or p_ticked is null then
    raise exception 'The page sent a tick without its change or line. Reload and try again.'; end if;
  insert into test_ticks (change_key, line_key, user_id, by_name, ticked, at)
  values (btrim(p_change), btrim(p_line), auth.uid(), my_name(), p_ticked, now())
  on conflict (change_key, line_key, user_id) do update set ticked = excluded.ticked, by_name = excluded.by_name, at = now();
  return jsonb_build_object('ok', true);
end $$;

create or replace function test_note_mark(p_id uuid, p_done boolean) returns jsonb
language plpgsql security definer set search_path = public as $$
begin
  perform test_notes_writable();
  if not is_manager() then raise exception 'Only Luke and David mark a note dealt with.'; end if;
  update test_notes
     set done_at = case when p_done then coalesce(done_at, now()) end,
         done_by_name = case when p_done then coalesce(done_by_name, my_name()) end,
         done_changed_at = now()
   where id = p_id;
  if not found then raise exception 'That note isn''t there any more. Reload the page.'; end if;
  return jsonb_build_object('ok', true);
end $$;

revoke all on function test_notes_load(), test_notes_writable(), test_note_add(uuid, text, text),
                       test_tick_set(text, text, boolean), test_note_mark(uuid, boolean) from public, anon;
revoke all on function test_notes_writable() from authenticated;
grant execute on function test_notes_load(), test_note_add(uuid, text, text), test_tick_set(text, text, boolean),
                          test_note_mark(uuid, boolean) to authenticated;

-- ---------------------------------------------------------------------
-- 4. The check
-- ---------------------------------------------------------------------
create or replace function check_test_notes()
returns table (step int, check_name text, result text, if_it_failed text)
language plpgsql set search_path = public as $$   -- not security definer: it switches role to test as each login
declare
  res jsonb := '[]'; ok boolean; msg text; n int; d jsonb;
  site text := which_database();
  sup uuid; mgr uuid; nobody uuid := gen_random_uuid(); cid uuid := gen_random_uuid(); nid uuid;
begin
  select id into sup from profiles where role = 'supervisor' and active and not look_up order by full_name limit 1;
  select id into mgr from profiles where role in ('manager', 'admin') and active order by full_name limit 1;

  -- 1. the tables are reached only through the functions
  select count(*) into n from information_schema.role_table_grants
   where table_schema = 'public' and table_name in ('test_notes', 'test_ticks') and grantee in ('anon', 'authenticated', 'PUBLIC');
  ok := n = 0 and (select bool_and(c.relrowsecurity) from pg_class c where c.oid in ('test_notes'::regclass, 'test_ticks'::regclass))
        and (select count(*) from pg_policy p where p.polrelid in ('test_notes'::regclass, 'test_ticks'::regclass) and p.polname = 'profile_first') = 2;
  res := res || check_row(1, 'The notes and ticks are reached only through the page''s functions, and carry the profile_first rule', ok,
    format('Grants to a login: %s; row security or the profile_first rule missing. Bring this line to Claude in a chat.', n));

  -- 2. no login at all calls nothing
  select count(*) into n from unnest(array['test_notes_load()', 'test_note_add(uuid,text,text)', 'test_tick_set(text,text,boolean)',
                                           'test_note_mark(uuid,boolean)', 'test_notes_writable()']) f
   where has_function_privilege('anon', ('public.' || f)::regprocedure, 'execute');
  res := res || check_row(2, 'With no login, none of the notes functions answer', n = 0, format('%s answer with no login.', n));

  begin   -- everything below is undone at the end
    if sup is null or mgr is null then raise exception 'No supervisor or manager login to try it with.'; end if;

    -- 3. what each login gets on load
    begin
      ok := true; msg := null;
      perform set_config('request.jwt.claims', json_build_object('sub', sup, 'role', 'authenticated')::text, true);
      execute 'set local role authenticated';
      d := test_notes_load();
      if d ->> 'site' <> site or (d -> 'me' ->> 'manager')::boolean then ok := false; msg := 'A supervisor''s load is wrong: ' || d::text; end if;
      execute 'reset role';
      perform set_config('request.jwt.claims', json_build_object('sub', nobody, 'role', 'authenticated')::text, true);
      execute 'set local role authenticated';
      begin perform test_notes_load(); ok := false; msg := concat_ws(' ', msg, 'A login with no profile loaded the notes.');
      exception when raise_exception then null; end;
      execute 'reset role';
    exception when others then execute 'reset role'; ok := false; msg := 'Error: ' || sqlerrm;
    end;
    res := res || check_row(3, 'A supervisor loads the page (this database says ' || site || '); a login with no profile doesn''t', ok, msg);

    if site = 'test' then
      -- 4. on test: a supervisor adds a note and a tick, twice over, kept once
      begin
        ok := true; msg := null;
        perform set_config('request.jwt.claims', json_build_object('sub', sup, 'role', 'authenticated')::text, true);
        execute 'set local role authenticated';
        perform test_note_add(cid, 'check', 'A note from the check');
        perform test_note_add(cid, 'check', 'A note from the check');
        perform test_tick_set('check', 'a', true);
        perform test_tick_set('check', 'a', false);
        perform test_tick_set('check', 'a', true);
        execute 'reset role';
        select id into nid from test_notes where client_id = cid;
        execute 'set local role authenticated';
        begin perform test_note_mark(nid, true); ok := false; msg := 'A supervisor marked a note dealt with.';
        exception when raise_exception then null; end;
        execute 'reset role';
        if (select count(*) from test_notes where client_id = cid) <> 1 then ok := false; msg := concat_ws(' ', msg, 'The note sent twice was not kept once.'); end if;
        if (select count(*) from test_ticks where change_key = 'check' and line_key = 'a' and user_id = sup and ticked) <> 1 then
          ok := false; msg := concat_ws(' ', msg, 'The tick wasn''t one row, ticked.'); end if;
      exception when others then execute 'reset role'; ok := false; msg := 'Error: ' || sqlerrm;
      end;
      res := res || check_row(4, 'On test a supervisor adds a note and a tick (sent twice, kept once) and can''t mark a note dealt with', ok, msg);

      -- 5. on test: a manager marks it dealt with and takes it back; nothing is deleted
      begin
        ok := true; msg := null; select id into nid from test_notes where client_id = cid;
        perform set_config('request.jwt.claims', json_build_object('sub', mgr, 'role', 'authenticated')::text, true);
        execute 'set local role authenticated';
        perform test_note_mark(nid, true);
        d := test_notes_load();
        execute 'reset role';
        if (select done_at is null from test_notes where id = nid) then ok := false; msg := 'Marking it dealt with didn''t stick.'; end if;
        if not exists (select 1 from jsonb_array_elements(d -> 'notes') x where (x ->> 'id')::uuid = nid and x ->> 'done_by' is not null) then
          ok := false; msg := concat_ws(' ', msg, 'The load doesn''t show it dealt with.'); end if;
        execute 'set local role authenticated';
        perform test_note_mark(nid, false);
        execute 'reset role';
        if (select done_at is not null or done_changed_at is null from test_notes where id = nid) then ok := false; msg := concat_ws(' ', msg, 'Taking it back didn''t.'); end if;
        if has_table_privilege('authenticated', 'test_notes', 'delete') then ok := false; msg := concat_ws(' ', msg, 'A login could delete notes.'); end if;
      exception when others then execute 'reset role'; ok := false; msg := 'Error: ' || sqlerrm;
      end;
      res := res || check_row(5, 'On test a manager marks a note dealt with and takes it back; nothing can be deleted', ok, msg);
    else
      -- 4. on live: nothing is written
      begin
        ok := true; msg := null;
        perform set_config('request.jwt.claims', json_build_object('sub', sup, 'role', 'authenticated')::text, true);
        execute 'set local role authenticated';
        begin perform test_note_add(cid, '', 'x'); ok := false; msg := 'A note was saved on live.'; exception when raise_exception then null; end;
        begin perform test_tick_set('check', 'a', true); ok := false; msg := concat_ws(' ', msg, 'A tick was saved on live.'); exception when raise_exception then null; end;
        execute 'reset role';
        perform set_config('request.jwt.claims', json_build_object('sub', mgr, 'role', 'authenticated')::text, true);
        execute 'set local role authenticated';
        begin perform test_note_mark(gen_random_uuid(), true); ok := false; msg := concat_ws(' ', msg, 'Marking went through on live.'); exception when raise_exception then null; end;
        execute 'reset role';
        if exists (select 1 from test_notes) or exists (select 1 from test_ticks) then ok := false; msg := concat_ws(' ', msg, 'The live tables have rows.'); end if;
      exception when others then execute 'reset role'; ok := false; msg := 'Error: ' || sqlerrm;
      end;
      res := res || check_row(4, 'On live nothing can be noted, ticked or marked, and the tables are empty', ok, msg);
    end if;

    raise exception 'undo' using errcode = 'P0099';
  exception
    when sqlstate 'P0099' then null;
    when others then res := res || check_row(9, 'The check ran to its end', false, 'Error: ' || sqlerrm);
  end;
  perform set_config('request.jwt.claims', '', true);
  return query select (r->>'step')::int, r->>'name', r->>'result', r->>'msg' from jsonb_array_elements(res) r;
end $$;
revoke all on function check_test_notes() from public, anon, authenticated;

select * from check_test_notes();
