-- =====================================================================
-- dragon_parts.sql — Dragon part files (.btdp) in a job's zip (3 Dec 2026)
--
-- HOW TO USE: paste this whole file into a NEW, empty query in the
-- Supabase SQL Editor and click Run. Run order 68. Safe to run twice.
-- Registers itself: one paste. The last result is the PASS/FAIL table:
-- every row should say PASS.
--
-- WHAT IT DOES
-- The Bend-Tech Dragon saves a part as a .btdp file ("Bend-Tech Dragon
-- Part"). Unlike a STEP, it carries what the operator otherwise sets by
-- hand: which lines are cut and which are marked, the quantity, and
-- where each feature sits around the tube. The Outputs project will put
-- one in the job's zip for each part, beside the STEP it keeps sending as
-- a backup. This is format 4 of 11_SHOP_FLOOR_ZIP.md.
-- 1. A zip may say format 4. In format 4, Bend-Tech/<item>/ takes .btdp
--    beside .step, .stp and .dxf. An older format with a .btdp in it is
--    refused, and says why.
-- 2. A part may have one Dragon part file and one STEP, STP or DXF in the
--    same zip (Leg.btdp and Leg.step), at the same revision. Two of the
--    same kind for one part, or the two at different revisions, refuse
--    the zip. Which of them goes to the Dragon is the drop page's: the
--    .btdp is sent, its STEP is filed beside it as the backup and is not
--    sent (Luke, 3 Dec).
-- 3. machine_file_new() lets the Bend-Tech take a .btdp (the drop page's
--    Machine files card sends one by hand too). A .btdp sent for a part
--    whose STEP went before is that part's next revision, and replaces it,
--    as any newer file for the same part always has.
-- The files themselves pass through byte for byte: the database never
-- sees their bytes, only their size and fingerprint, as before.
--
-- Nothing a supervisor, the office, Delivery, sales or the TV sees or
-- does changes. A zip in format 1 to 3 is read exactly as before.
--
-- Replaces zip_path_place() and zip_drop_new() from short_names.sql,
-- check_zip_drop() from two_day_rule.sql and machine_file_new() from
-- machine_files.sql, so those files now stop if run again. Needs
-- which_database.sql (64); in the run order it comes after Walkthrough
-- 65's profile_first.sql (65) and test_notes.sql (66), though it doesn't
-- use them. Makes no table. Ends with check_dragon_parts().
-- =====================================================================

do $$ begin
  if to_regprocedure('public.sql_file_register(text,numeric,text,text,text[])') is not null then
    perform sql_file_register('dragon_parts.sql', 68, 'zip_bendtech_kind', 'check_dragon_parts', '{machine_files.sql,short_names.sql,two_day_rule.sql}');
  end if;
  if to_regprocedure('public.sql_file_start(text,text[])') is not null then perform sql_file_start('dragon_parts.sql', '{machine_files.sql,short_names.sql,two_day_rule.sql}'); end if;
end $$;

do $$ begin
  if to_regprocedure('public.check_two_day_rule()') is null then raise exception 'Run two_day_rule.sql first. This file builds on it.'; end if;
  if to_regprocedure('public.check_machine_files()') is null then raise exception 'Run machine_files.sql first. This file builds on it.'; end if;
  if to_regprocedure('public.which_database()') is null then raise exception 'Run which_database.sql first. This file comes after it.'; end if;
end $$;

-- ---------------------------------------------------------------------
-- 1. Format 4: Dragon part files in Bend-Tech/<item>/
-- ---------------------------------------------------------------------

alter table zip_drops drop constraint if exists zip_drops_format;      -- a zip_drops row may now say format 4
alter table zip_drops add constraint zip_drops_format check (format in (1, 2, 3, 4));

-- which kind a Bend-Tech file is: 'dragon' for a Dragon part file, 'cad' for a STEP, STP or DXF; null outside Bend-Tech
create or replace function zip_bendtech_kind(p_path text) returns text
language sql immutable set search_path = public as $$
  select case
    when split_part(coalesce(p_path, ''), '/', 1) <> 'Bend-Tech' then null
    when lower(coalesce(p_path, '')) like '%.btdp' then 'dragon'
    else 'cad'
  end
$$;
revoke all on function zip_bendtech_kind(text) from public, anon;

create or replace function zip_path_place(p_path text, p_format int) returns jsonb
language plpgsql immutable set search_path = public as $$
declare
  segs text[] := string_to_array(coalesce(p_path, ''), '/');
  top text := segs[1]; n int := coalesce(array_length(segs, 1), 0);
  nm text := segs[n]; ext text := lower(substring(coalesce(segs[n], '') from '\.([A-Za-z0-9]+)$'));
  fmt int := coalesce(p_format, 1);
  folders text := case when coalesce(p_format, 1) >= 2 then 'Floor, Files, Router, Bend-Tech, Design, Database' else 'Floor, Files, Router, Bend-Tech, Database' end;
  s text; rest text; rel text; place text := 'job'; lim int;
begin
  if n < 2 then raise exception '%: every file goes in one of the zip''s folders (%).', p_path, folders; end if;
  foreach s in array segs loop
    if s = '' or s ~ '[\x01-\x1f\\:*?"<>|]' or s ~ '[. ]$' or s in ('.', '..') or length(s) > 200 then
      raise exception '%: that name isn''t one Windows accepts.', p_path;
    end if;
  end loop;
  if top in ('Floor', 'Router', 'Design') or (top = 'Bend-Tech' and fmt < 3) then
    if n <> 2 then raise exception '%: % holds files only, no folders.', p_path, top; end if;
  end if;
  if top = 'Floor' then
    if ext not in ('json', 'pdf') then raise exception '%: Floor holds only the upload file and the work order PDF.', p_path; end if;
    rel := nm;
  elsif top = 'Router' then
    if ext not in ('mprx', 'mpr') then raise exception '%: Router takes .mprx or .mpr only.', p_path; end if;
    rel := 'Router/' || nm;
  elsif top = 'Bend-Tech' then
    if fmt >= 3 and n <> 3 then raise exception '%: Bend-Tech holds one folder per item, named for the item, with its files in it (Bend-Tech/TB-01/Post.step).', p_path; end if;
    if ext = 'btdp' and fmt < 4 then raise exception '%: Dragon part files (.btdp) are new in format 4, and this zip says format %.', p_path, fmt; end if;
    if ext not in ('btdp', 'step', 'stp', 'dxf') then
      raise exception '%: Bend-Tech takes %', p_path, case when fmt >= 4 then '.btdp, .step, .stp or .dxf only.' else '.step, .stp or .dxf only.' end;
    end if;
    rel := array_to_string(segs, '/');
  elsif top = 'Design' then
    if fmt < 2 then raise exception '%: Design is new in format 2, and this zip says format 1.', p_path; end if;
    if ext not in ('step', 'stp') then raise exception '%: Design takes .step or .stp only.', p_path; end if;
    rel := 'Design/' || nm;
  elsif top = 'Files' then
    if fmt >= 3 then
      if n not in (3, 4) or segs[2] not in ('Metal', 'KI', 'Arrow', 'Other') then
        raise exception '%: Files holds only the folders Metal, KI, Arrow and Other (each with its files, or one folder per item), and nothing loose.', p_path;
      end if;
      rel := array_to_string(segs[2:n], '/');
    else
      if n < 3 or segs[2] not in ('Metal drawings', 'KI', 'Arrow', 'Other') then
        raise exception '%: Files holds only the folders Metal drawings, KI, Arrow and Other, and nothing loose.', p_path;
      end if;
      rel := case when segs[2] = 'Metal drawings' then 'Metal/' || array_to_string(segs[3:n], '/') else array_to_string(segs[2:n], '/') end;
    end if;
  elsif top = 'Database' then
    rest := array_to_string(segs[2:n], '/');
    if n < 4 or not (rest like 'Metal/Cut sheets/%' or rest like 'Metal/STEP files/%' or rest like 'CNC/KI/%' or rest like 'CNC/Other/%') then
      raise exception '%: library files go in Database/Metal/Cut sheets, Metal/STEP files, CNC/KI or CNC/Other.', p_path;
    end if;
    place := 'library'; rel := rest;
  else
    raise exception '%: % isn''t one of the zip''s folders (%).', p_path, top, folders;
  end if;
  lim := case when place = 'job' then 45 else 60 end;
  if fmt >= 3 and length(rel) > lim then
    raise exception '%: too long once filed (% is % characters; % at most). The folders already say the job and the item, so the name needn''t.',
      p_path, rel, length(rel), lim;
  end if;
  return jsonb_build_object('place', place, 'rel', rel);
end $$;
revoke all on function zip_path_place(text, int) from public, anon;

create or replace function zip_drop_new(p_zip_name text, p_contents jsonb, p_files jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_fmt int; v_job text; v_drop uuid := gen_random_uuid(); v_made timestamptz;
  e jsonb; f jsonb; pl jsonb; v_id uuid; v_same uuid; v_path text; v_sp text;
  seen text[] := '{}'; v_items text[] := '{}'; out jsonb := '[]'; n_stored int := 0;
  v_size bigint; v_sha text; v_mach text; v_folder text;
  v_kind text; v_part text; v_revs jsonb := '{}';   -- 3 Dec: a part's Dragon part file and its STEP
begin
  if not lab_allowed() then raise exception 'Only a login let into the lab can drop zips.' using errcode = 'insufficient_privilege'; end if;
  if jsonb_typeof(p_contents) is distinct from 'object' then raise exception 'contents.json is missing or isn''t a JSON object.'; end if;
  if p_contents ->> 'kind' is distinct from 'shop-floor-zip' then raise exception 'contents.json''s kind isn''t "shop-floor-zip", so this isn''t a shop floor zip.'; end if;
  v_fmt := case when jsonb_typeof(p_contents -> 'format') = 'number' then (p_contents ->> 'format')::numeric::int end;
  if v_fmt is null or v_fmt not in (1, 2, 3, 4) or (p_contents ->> 'format')::numeric <> v_fmt then
    raise exception 'contents.json says format %; this office reads formats 1 to 4. If it''s newer, the office needs updating.', coalesce(p_contents ->> 'format', 'nothing');
  end if;
  v_job := case when jsonb_typeof(p_contents -> 'job') = 'string' then p_contents ->> 'job' end;
  if jsonb_typeof(p_contents -> 'job') not in ('string', 'null') or (v_job is not null and v_job !~ '^(PROJ|TEST)-[0-9]{5}$') then
    raise exception 'contents.json''s job should look like PROJ-00512 (or null for a library-only zip).';
  end if;
  begin v_made := (p_contents ->> 'made_at')::timestamptz;
  exception when others then raise exception 'contents.json''s made_at isn''t a date and time (ISO 8601 with the offset).'; end;
  if v_made is null or (p_contents ->> 'made_at') !~ '(Z|[+-][0-9]{2}:?[0-9]{2})$' then
    raise exception 'contents.json''s made_at needs a date, time and offset, like 2026-11-03T14:05:00-05:00.';
  end if;
  if jsonb_typeof(p_contents -> 'files') is distinct from 'array' or jsonb_array_length(p_contents -> 'files') = 0 then
    raise exception 'contents.json lists no files.';
  end if;
  if jsonb_array_length(p_contents -> 'files') > 500 then raise exception 'A zip holds 500 files at most.'; end if;
  if jsonb_typeof(p_files) is distinct from 'array' then raise exception 'The page sent no file list.'; end if;
  if length(coalesce(p_zip_name, '')) not between 1 and 200 then raise exception 'The zip has no name.'; end if;

  -- every listed file once, every file in the zip listed, sizes as listed
  for e in select * from jsonb_array_elements(p_contents -> 'files') loop
    v_path := e ->> 'path';
    if v_path is null or v_path = 'contents.json' then raise exception 'contents.json lists a file with no path.'; end if;
    if v_path = any(seen) then raise exception '% is listed twice in contents.json.', v_path; end if;
    seen := seen || v_path;
    select x into f from jsonb_array_elements(p_files) x where x ->> 'path' = v_path;
    if f is null then raise exception '% is listed in contents.json but isn''t in the zip.', v_path; end if;
    if jsonb_typeof(e -> 'bytes') is distinct from 'number' or (e ->> 'bytes')::numeric <> (f ->> 'bytes')::numeric then
      raise exception '% is % bytes in the zip, but contents.json says %.', v_path, f ->> 'bytes', coalesce(e ->> 'bytes', 'nothing');
    end if;
    if (f ->> 'bytes')::bigint not between 1 and 52428800 then raise exception '% is empty or over 50 MB.', v_path; end if;
    if coalesce(f ->> 'sha256', '') !~ '^[0-9a-f]{64}$' then raise exception '%: the page couldn''t fingerprint it. Try again.', v_path; end if;
    if length(coalesce(e ->> 'what', '')) not between 1 and 40 then raise exception '%: "what" is missing or over 40 letters.', v_path; end if;
    pl := zip_path_place(v_path, v_fmt);
    v_folder := split_part(v_path, '/', 1);
    if v_job is null and v_folder <> 'Database' then raise exception '%: a zip with no job (job: null) holds only Database files.', v_path; end if;
    v_mach := e ->> 'machine';
    if v_folder in ('Router', 'Bend-Tech') then
      if v_mach is distinct from (case v_folder when 'Router' then 'homag' else 'bendtech' end) then
        raise exception '%: machine should be "%", matching its folder.', v_path, case v_folder when 'Router' then 'homag' else 'bendtech' end;
      end if;
      if length(coalesce(e ->> 'item', '')) not between 1 and 80 then raise exception '%: say which item it''s for (the sheet''s item_code).', v_path; end if;
      if length(coalesce(e ->> 'part', '')) not between 1 and 60 then raise exception '%: say which part it is (a few words, like Top or V-Arm).', v_path; end if;
      if jsonb_typeof(e -> 'revision') is distinct from 'number' or (e ->> 'revision')::numeric < 1 or (e ->> 'revision')::numeric <> floor((e ->> 'revision')::numeric) then
        raise exception '%: revision should be 1 the first time, one more each time after.', v_path;
      end if;
      -- 3 Dec (format 4): a Bend-Tech part may have one Dragon part file (.btdp) and one STEP, STP or DXF, both at the same revision
      v_kind := coalesce(zip_bendtech_kind(v_path), 'program');
      v_part := v_mach || '|' || (e ->> 'item') || '|' || (e ->> 'part');
      if (v_part || '|' || v_kind) = any(v_items) then
        if v_kind = 'program' then
          raise exception '%: two files for the same machine, item and part (%, %).', v_path, e ->> 'item', e ->> 'part';
        end if;
        raise exception '%: two % for item % and part %. A part has at most one Dragon part file (.btdp) and one STEP, STP or DXF.',
          v_path, case v_kind when 'dragon' then 'Dragon part files' else 'STEP, STP or DXF files' end, e ->> 'item', e ->> 'part';
      end if;
      if v_revs ? v_part and (v_revs ->> v_part)::numeric <> (e ->> 'revision')::numeric then
        raise exception '%: revision % here, but the other file for item % and part % says revision %. A part''s .btdp and its STEP carry the same revision.',
          v_path, e ->> 'revision', e ->> 'item', e ->> 'part', v_revs ->> v_part;
      end if;
      v_revs := v_revs || jsonb_build_object(v_part, e -> 'revision');
      v_items := v_items || (v_part || '|' || v_kind);
    elsif v_mach is not null then
      raise exception '%: only Router and Bend-Tech files name a machine.', v_path;
    end if;
    if v_folder = 'Design' then
      if length(coalesce(e ->> 'item', '')) not between 1 and 80 then raise exception '%: say which item it''s the 3D model of (the sheet''s item_code).', v_path; end if;
      if ('design|' || (e ->> 'item')) = any(v_items) then raise exception '%: there''s already a 3D model for item % in this zip (one per item).', v_path, e ->> 'item'; end if;
      v_items := v_items || ('design|' || (e ->> 'item'));
    end if;
    -- format 3: an item's own folder is named for its item (Bend-Tech/TB-01/Post.step)
    if zip_item_folder(v_path, v_fmt) is not null and e ? 'item'
       and zip_item_folder(v_path, v_fmt) is distinct from btrim(coalesce(e ->> 'item', '')) then
      raise exception '%: its folder (%) should be its item (%).', v_path, zip_item_folder(v_path, v_fmt), e ->> 'item';
    end if;
    if e ? 'replaces' and v_folder <> 'Database' then raise exception '%: only Database files say replaces.', v_path; end if;
    if e ? 'replaces' and jsonb_typeof(e -> 'replaces') <> 'boolean' then raise exception '%: replaces is true or false.', v_path; end if;
  end loop;
  for f in select * from jsonb_array_elements(p_files) loop
    if (f ->> 'path') <> 'contents.json' and not (f ->> 'path') = any(seen) then
      raise exception '% is in the zip but not listed in contents.json.', f ->> 'path';
    end if;
  end loop;

  insert into zip_drops (id, project_id, zip_name, format, made_at, contents, dropped_by)
  values (v_drop, v_job, p_zip_name, v_fmt, v_made, p_contents, auth.uid());

  for e in select * from jsonb_array_elements(p_contents -> 'files') loop
    v_path := e ->> 'path';
    select x into f from jsonb_array_elements(p_files) x where x ->> 'path' = v_path;
    v_size := (f ->> 'bytes')::bigint; v_sha := f ->> 'sha256';
    pl := zip_path_place(v_path, v_fmt);
    v_id := gen_random_uuid();
    -- the same file, at the same place, already parked and stored once: not stored again
    select p.id into v_same from parked_files p
     where p.place = pl ->> 'place' and p.rel_path = pl ->> 'rel' and p.sha256 = v_sha and p.size_bytes = v_size
       and p.same_as is null and p.stored_at is not null
       and (case when pl ->> 'place' = 'job' then p.project_id = v_job else p.project_id is null end)
     order by p.stored_at desc limit 1;
    v_sp := case when v_same is null then (case when pl ->> 'place' = 'job' then v_job else 'Database' end) || '/' || v_drop || '/' || v_id || '/' || split_part(v_path, '/', array_length(string_to_array(v_path, '/'), 1)) end;
    insert into parked_files (id, drop_id, project_id, zip_path, place, rel_path, what, item, machine, part, revision, replaces,
                              size_bytes, sha256, same_as, storage_path)
    values (v_id, v_drop, case when pl ->> 'place' = 'job' then v_job end, v_path, pl ->> 'place', pl ->> 'rel', e ->> 'what',
            nullif(btrim(coalesce(e ->> 'item', '')), ''), e ->> 'machine', nullif(btrim(coalesce(e ->> 'part', '')), ''),
            (e ->> 'revision')::numeric::int, coalesce((e ->> 'replaces')::boolean, false), v_size, v_sha, v_same, v_sp);
    if v_same is null then n_stored := n_stored + 1; end if;
    out := out || jsonb_build_object('path', v_path, 'id', v_id, 'storage_path', v_sp, 'unchanged', v_same is not null,
                                     'place', pl ->> 'place', 'rel', pl ->> 'rel');
  end loop;
  return jsonb_build_object('id', v_drop, 'job', v_job, 'format', v_fmt, 'files', out, 'to_store', n_stored);
end $$;
revoke all on function zip_drop_new(text, jsonb, jsonb) from public, anon;
grant execute on function zip_drop_new(text, jsonb, jsonb) to authenticated;

-- check_zip_drop() as in two_day_rule.sql, with format 5 as the format it doesn't read (format 4 is read now)
create or replace function check_zip_drop()
returns table (step int, check_name text, result text, if_it_failed text)
language plpgsql set search_path = public as $$   -- not security definer: it switches role to test as each login
declare
  res jsonb := '[]';
  lab uuid; mgr uuid; sup uuid;
  as_lab text; as_mgr text; as_sup text;
  had_lab boolean := false;
  v jsonb; v2 jsonb; drp uuid; f1 uuid; f2 uuid; f3 uuid; p1 text; p2 text;
  sha1 text := repeat('a', 64); sha2 text := repeat('b', 64); sha3 text := repeat('c', 64);
  cont jsonb; files jsonb;
  n int; ok boolean; msg text; t record;
begin
  select l.user_id into lab from lab_users l join profiles p on p.id = l.user_id where p.active and not p.is_test limit 1;
  select id into mgr from profiles where role in ('manager', 'admin') and active and not is_test
     and (lab is null or id <> lab) and id not in (select user_id from lab_users) limit 1;
  select id into sup from profiles where role = 'supervisor' and active and not is_test limit 1;
  if lab is null then           -- nobody let into the lab yet: borrow a manager for the check, undone at the end
    select id into lab from profiles where role in ('manager', 'admin') and active and not is_test and id is distinct from mgr limit 1;
  else had_lab := true;
  end if;
  if lab is null or mgr is null or sup is null then
    res := res || check_row(1, 'A lab login, another manager and a supervisor exist to test with', false, 'Set up the logins first (two managers and a supervisor).');
    return query select (r->>'step')::int, r->>'name', r->>'result', r->>'msg' from jsonb_array_elements(res) r;
    return;
  end if;
  as_lab := json_build_object('sub', lab, 'role', 'authenticated')::text;
  as_mgr := json_build_object('sub', mgr, 'role', 'authenticated')::text;
  as_sup := json_build_object('sub', sup, 'role', 'authenticated')::text;

  -- ---- 1. tables locked, bucket private ------------------------------------
  ok := (select count(*) from pg_class where oid in ('public.zip_drops'::regclass, 'public.parked_files'::regclass) and relrowsecurity) = 2
        and exists (select 1 from storage.buckets where id = 'parked-files' and not public);
  for t in select x.tb from unnest(array['public.zip_drops', 'public.parked_files']) x(tb) loop
    ok := ok and not has_table_privilege('authenticated', t.tb, 'insert') and not has_table_privilege('authenticated', t.tb, 'update')
             and not has_table_privilege('authenticated', t.tb, 'delete') and not has_table_privilege('anon', t.tb, 'select');
  end loop;
  res := res || check_row(1, 'The two tables have row-level security, no login writes them directly, and the parked-files bucket is private', ok,
    'A table is missing its row-level security or can be written directly, or the bucket is public. Run zip_drop.sql again.');

  -- ---- 2. functions need a login ------------------------------------------
  ok := true; msg := null;
  for t in select x.f from unnest(array['zip_drop_new(text,jsonb,jsonb)', 'parked_file_stored(uuid)', 'zip_drop_finished(uuid,jsonb)',
         'parked_replace_ok(uuid)', 'parked_to_file()', 'record_parked_filed(jsonb)', 'hold_parked(jsonb)', 'parked_removable(text)',
         'parked_ready_to_remove()', 'mark_parked_removed(jsonb)']) x(f) loop
    if to_regprocedure('public.' || t.f) is null or has_function_privilege('anon', 'public.' || t.f, 'execute')
       or not has_function_privilege('authenticated', 'public.' || t.f, 'execute') then ok := false; msg := concat_ws(' ', msg, t.f); end if;
  end loop;
  ok := ok and not has_function_privilege('anon', 'public.zip_path_place(text,integer)', 'execute')
           and (select count(*) from pg_policies where schemaname = 'storage' and tablename = 'objects'
                  and policyname in ('parked files: lab adds', 'parked files: read', 'parked files: remove when filed')) = 3;
  res := res || check_row(2, 'Its functions need a login, and storage has its three rules', ok,
    coalesce('Missing, or open to no login: ' || msg, 'A storage rule is missing. Run zip_drop.sql again.'));

  begin
    if not had_lab then insert into lab_users (user_id) values (lab); end if;
    cont := jsonb_build_object('kind', 'shop-floor-zip', 'format', 1, 'job', 'PROJ-99971', 'made_at', '2026-11-03T14:05:00-05:00',
      'files', jsonb_build_array(
        jsonb_build_object('path', 'Floor/PROJ-99971_Production_Sheets.pdf', 'what', 'work order', 'bytes', 1000),
        jsonb_build_object('path', 'Router/99971-TA02.mpr', 'what', 'CNC program', 'bytes', 2000, 'machine', 'homag', 'item', 'TA-02', 'part', 'Top', 'revision', 1),
        jsonb_build_object('path', 'Database/Metal/Cut sheets/ZZ check.pdf', 'what', 'cut sheet', 'bytes', 3000, 'replaces', false)));
    files := jsonb_build_array(jsonb_build_object('path', 'Floor/PROJ-99971_Production_Sheets.pdf', 'bytes', 1000, 'sha256', sha1),
                               jsonb_build_object('path', 'Router/99971-TA02.mpr', 'bytes', 2000, 'sha256', sha2),
                               jsonb_build_object('path', 'Database/Metal/Cut sheets/ZZ check.pdf', 'bytes', 3000, 'sha256', sha3));

    -- ---- 3. only a lab login drops a zip ------------------------------------
    perform set_config('request.jwt.claims', as_mgr, true);
    begin
      execute 'set local role authenticated';
      v := zip_drop_new('PROJ-99971.zip', cont, files);
      execute 'reset role'; ok := false; msg := 'A manager not let into the lab dropped a zip.';
    exception when insufficient_privilege then execute 'reset role'; ok := true;
    when others then execute 'reset role'; ok := false; msg := 'Error: ' || sqlerrm;
    end;
    res := res || check_row(3, 'Only a login let into the lab drops a zip (another manager is refused)', ok, msg);

    -- ---- 4. a zip that doesn't match its contents.json is refused whole -----
    perform set_config('request.jwt.claims', as_lab, true);
    ok := true; msg := null;
    for t in select * from (values
        ('a file not listed', cont, files || jsonb_build_array(jsonb_build_object('path', 'Files/Other/x.pdf', 'bytes', 5, 'sha256', sha1))),
        ('a listed file missing', cont, files - 0),
        ('a wrong size', cont, jsonb_set(files, '{1,bytes}', '2001')),
        ('format 5', jsonb_set(cont, '{format}', '5'), files),
        ('a loose file in Files', jsonb_set(cont, '{files,0,path}', '"Files/x.pdf"'), jsonb_set(files, '{0,path}', '"Files/x.pdf"')),
        ('Design in a format 1 zip', jsonb_set(jsonb_set(cont, '{files,0,path}', '"Design/x.step"'), '{files,0,item}', '"TA-02"'), jsonb_set(files, '{0,path}', '"Design/x.step"')),
        ('a Router file for the Bend-Tech', jsonb_set(cont, '{files,1,machine}', '"bendtech"'), files),
        ('a name Windows refuses', jsonb_set(cont, '{files,0,path}', '"Floor/a:b.pdf"'), jsonb_set(files, '{0,path}', '"Floor/a:b.pdf"')),
        ('no job with job files', jsonb_set(cont, '{job}', 'null'), files)) as x(why, c, fl) loop
      begin
        execute 'set local role authenticated';
        v := zip_drop_new('PROJ-99971.zip', t.c, t.fl);
        execute 'reset role'; ok := false; msg := concat_ws('; ', msg, 'accepted: ' || t.why);
      exception when insufficient_privilege then execute 'reset role'; ok := false; msg := concat_ws('; ', msg, 'refused as a permission: ' || t.why);
      when others then execute 'reset role';
      end;
    end loop;
    select count(*) into n from zip_drops where project_id = 'PROJ-99971';
    ok := ok and n = 0;
    res := res || check_row(4, 'A zip that doesn''t match contents.json, or breaks a folder rule, is refused whole and nothing is kept', ok,
      coalesce(msg, n || ' drops were kept from refused zips.'));

    -- ---- 5. a good zip: every file parked, each in the right place ----------
    begin
      execute 'set local role authenticated';
      v := zip_drop_new('PROJ-99971.zip', cont, files);
      drp := (v ->> 'id')::uuid;
      f1 := (v #>> '{files,0,id}')::uuid; f2 := (v #>> '{files,1,id}')::uuid; f3 := (v #>> '{files,2,id}')::uuid;
      p1 := v #>> '{files,0,storage_path}'; p2 := v #>> '{files,2,storage_path}';
      insert into storage.objects (bucket_id, name, metadata) values ('parked-files', p1, '{"size": 1000}'), ('parked-files', p2, '{"size": 3000}'),
                                                                     ('parked-files', v #>> '{files,1,storage_path}', '{"size": 2000}');
      v2 := parked_file_stored(f1); v2 := parked_file_stored(f2); v2 := parked_file_stored(f3);
      execute 'reset role';
      ok := (select count(*) from parked_files where drop_id = drp and stored_at is not null) = 3
        and exists (select 1 from parked_files where id = f1 and place = 'job' and rel_path = 'PROJ-99971_Production_Sheets.pdf')
        and exists (select 1 from parked_files where id = f2 and place = 'job' and rel_path = 'Router/99971-TA02.mpr' and machine = 'homag' and item = 'TA-02')
        and exists (select 1 from parked_files where id = f3 and place = 'library' and project_id is null and rel_path = 'Metal/Cut sheets/ZZ check.pdf');
      msg := 'The files weren''t parked where 11_SHOP_FLOOR_ZIP.md says: ' || left(v::text, 300);
    exception when others then execute 'reset role'; ok := false; msg := 'Error: ' || sqlerrm;
    end;
    res := res || check_row(5, 'A good zip: every file parked, the job''s under Files and the library''s under Database', ok, msg);

    -- ---- 6. the same zip again: unchanged files aren't stored again ----------
    begin
      execute 'set local role authenticated';
      v2 := zip_drop_new('PROJ-99971.zip', cont, jsonb_set(files, '{1,sha256}', to_jsonb(repeat('d', 64))));
      insert into storage.objects (bucket_id, name, metadata) values ('parked-files', v2 #>> '{files,1,storage_path}', '{"size": 2000}');
      execute 'reset role';
      ok := (v2 #>> '{files,0,unchanged}')::boolean and not (v2 #>> '{files,1,unchanged}')::boolean and (v2 #>> '{files,2,unchanged}')::boolean
            and (v2 ->> 'to_store')::int = 1 and v2 #>> '{files,0,storage_path}' is null;
      msg := 'A revised zip stored unchanged files again, or skipped a changed one: ' || left(v2::text, 300);
    exception when others then execute 'reset role'; ok := false; msg := 'Error: ' || sqlerrm;
    end;
    res := res || check_row(6, 'A revised zip: unchanged files are recognised and skipped; a changed one is parked', ok, msg);

    -- ---- 7. a supervisor sees none of it; another manager reads it (the save) ---
    perform set_config('request.jwt.claims', as_sup, true);
    begin
      execute 'set local role authenticated';
      select count(*) into n from parked_files; select n + count(*) into n from zip_drops;
      select n + count(*) into n from storage.objects where bucket_id = 'parked-files';
      begin insert into storage.objects (bucket_id, name, metadata) values ('parked-files', 'PROJ-99971/x/y/z.pdf', '{"size": 5}'); n := n + 1;
      exception when insufficient_privilege then null; end;
      execute 'reset role';
      ok := n = 0; msg := 'A supervisor can see or add ' || n || ' parked rows or files.';
      perform set_config('request.jwt.claims', as_mgr, true);
      execute 'set local role authenticated';
      v := parked_to_file();
      execute 'reset role';
      ok := ok and v @> jsonb_build_array(jsonb_build_object('id', f1)) and v @> jsonb_build_array(jsonb_build_object('id', f3));
      if not ok and msg is null then msg := 'The office''s save can''t see the parked files.'; end if;
    exception when others then execute 'reset role'; ok := false; msg := 'Error: ' || sqlerrm;
    end;
    res := res || check_row(7, 'A supervisor sees none of it and can''t add a file; a manager''s save lists what''s waiting', ok, msg);

    -- ---- 8. filed in one place, or at the wrong size: it stays on Supabase ----
    perform set_config('request.jwt.claims', as_sup, true);
    begin
      execute 'set local role authenticated';
      v := record_parked_filed(jsonb_build_array(jsonb_build_object('id', f1, 'place', 'onedrive', 'name', 'x.pdf', 'bytes', 1000)));
      execute 'reset role'; ok := false; msg := 'A supervisor reported a filed file.';
    exception when insufficient_privilege then execute 'reset role'; ok := true;
    when others then execute 'reset role'; ok := false; msg := 'Error: ' || sqlerrm;
    end;
    perform set_config('request.jwt.claims', as_mgr, true);
    begin
      execute 'set local role authenticated';
      v := record_parked_filed(jsonb_build_array(
             jsonb_build_object('id', f1, 'place', 'onedrive', 'name', 'PROJ-99971_Production_Sheets.pdf', 'bytes', 1000),
             jsonb_build_object('id', f1, 'place', 'backup', 'name', 'PROJ-99971_Production_Sheets 2026-11-03.pdf', 'bytes', 1000),   -- another name: refused
             jsonb_build_object('id', f3, 'place', 'onedrive', 'name', 'ZZ check.pdf', 'bytes', 3000),
             jsonb_build_object('id', f3, 'place', 'backup', 'name', 'ZZ check.pdf', 'bytes', 2999)));                                   -- the wrong size
      ok := ok and not parked_removable(p1) and not parked_removable(p2);
      execute 'reset role';
      if ok is false and msg is null then msg := 'A file filed in one place only, under two names, or at the wrong size could come off Supabase.'; end if;
    exception when others then execute 'reset role'; ok := false; msg := 'Error: ' || sqlerrm;
    end;
    res := res || check_row(8, 'Only a manager reports filing; a file in one place, under two names or at another size stays on Supabase', ok, msg);

    -- ---- 9. filed in both: it may go; a look more than a day old doesn't count --
    begin
      execute 'set local role authenticated';
      v := record_parked_filed(jsonb_build_array(
             jsonb_build_object('id', f1, 'place', 'backup', 'name', 'PROJ-99971_Production_Sheets.pdf', 'bytes', 1000),
             jsonb_build_object('id', f3, 'place', 'backup', 'name', 'ZZ check.pdf', 'bytes', 3000)));
      ok := not parked_removable(p1) and not parked_removable(p2);          -- filed in both places only today: they wait a day (R-26)
      execute 'reset role';
      update parked_files set onedrive_first_at = now() - interval '25 hours', backup_first_at = now() - interval '25 hours' where id in (f1, f3);
      execute 'set local role authenticated';
      ok := ok and parked_removable(p1) and parked_removable(p2);
      v := parked_ready_to_remove();
      ok := ok and v @> jsonb_build_array(jsonb_build_object('path', p1)) and v @> jsonb_build_array(jsonb_build_object('path', p2));
      execute 'reset role';
      update parked_files set backup_at = now() - interval '25 hours' where id = f3;
      ok := ok and not parked_removable(p2);
      update parked_files set backup_at = now() where id = f3;
      msg := 'A file could go the day it was first filed, can''t go a day later, or an old look counted.';
    exception when others then execute 'reset role'; ok := false; msg := 'Error: ' || sqlerrm;
    end;
    res := res || check_row(9, 'Filed in both places at its size on two different days: it may come off Supabase, and not on the first day', ok, msg);

    -- ---- 10. removing: a supervisor can't; a manager can; the record stays ----
    begin
      perform set_config('storage.allow_delete_query', 'true', true);
      perform set_config('request.jwt.claims', as_sup, true);
      execute 'set local role authenticated';
      begin delete from storage.objects where bucket_id = 'parked-files' and name = p1; get diagnostics n = row_count;
      exception when insufficient_privilege then n := 0; end;
      execute 'reset role';
      ok := n = 0;
      perform set_config('request.jwt.claims', as_mgr, true);
      execute 'set local role authenticated';
      begin
        v := mark_parked_removed(jsonb_build_array(f1));
        ok := ok and (v ->> 'removed')::int = 0;                         -- still in storage: not marked
        delete from storage.objects where bucket_id = 'parked-files' and name in (p1, v2 #>> '{files,1,storage_path}');
        get diagnostics n = row_count;
        ok := ok and n = 1;                                               -- only the one filed in both places
        v := mark_parked_removed(jsonb_build_array(f1, f2));
        ok := ok and (v ->> 'removed')::int = 1;
      exception when others then
        if sqlerrm not ilike '%direct deletion%' then raise; end if;      -- this Supabase stops deletes from SQL; the rule was checked above
      end;
      execute 'reset role';
      ok := ok and exists (select 1 from parked_files where id = f1) and exists (select 1 from parked_files where id = f2 and removed_at is null);
      msg := 'A supervisor could remove a parked file, the wrong one could go, or one still there was marked gone.';
    exception when others then execute 'reset role'; ok := false; msg := 'Error: ' || sqlerrm;
    end;
    res := res || check_row(10, 'A manager removes a filed file through storage; a supervisor can''t; the record stays', ok, msg);

    -- ---- 11. a library file that differs waits until Luke says replace it -----
    perform set_config('request.jwt.claims', as_mgr, true);
    begin
      execute 'set local role authenticated';
      v := hold_parked(jsonb_build_array(jsonb_build_object('id', f2, 'why', 'check')));
      begin v := parked_replace_ok(f3); ok := false; msg := 'A manager not let into the lab okayed a library replacement.';
      exception when insufficient_privilege then ok := true; end;
      execute 'reset role';
      perform set_config('request.jwt.claims', as_lab, true);
      execute 'set local role authenticated';
      v := parked_replace_ok(f3);
      execute 'reset role';
      ok := ok and exists (select 1 from parked_files where id = f2 and held = 'check')
               and exists (select 1 from parked_files where id = f3 and replace_ok_at is not null and held is null);
      if not ok and msg is null then msg := 'Holding a file or okaying a replacement didn''t work.'; end if;
    exception when others then execute 'reset role'; ok := false; msg := 'Error: ' || sqlerrm;
    end;
    res := res || check_row(11, 'The save can hold a file with a reason; only a lab login says a library file may replace the one there', ok, msg);

    -- ---- 12. no login sees any of it -----------------------------------------
    perform set_config('request.jwt.claims', '', true);
    begin
      execute 'set local role anon';
      select count(*) into n from parked_files;
      execute 'reset role';
      ok := n = 0; msg := n || ' parked rows are visible without logging in.';
    exception when insufficient_privilege then execute 'reset role'; ok := true;
    when others then execute 'reset role'; ok := false; msg := 'Error: ' || sqlerrm;
    end;
    res := res || check_row(12, 'Someone with no login sees none of it', ok, msg);

    raise exception 'undo' using errcode = 'P0099';
  exception when sqlstate 'P0099' then null;
  end;
  perform set_config('request.jwt.claims', '', true);

  return query select (r->>'step')::int, r->>'name', r->>'result', r->>'msg' from jsonb_array_elements(res) r;
end $$;
revoke all on function check_zip_drop() from public, anon, authenticated;

-- ---------------------------------------------------------------------
-- 3. The Bend-Tech takes Dragon part files (machine_files.sql's, otherwise the same)
-- ---------------------------------------------------------------------
create or replace function machine_file_new(p_project text, p_item text, p_part text, p_machine text, p_original_name text,
                                            p_size bigint, p_sha256 text, p_note text default null) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_m text := lower(btrim(coalesce(p_machine, ''))); v_item text := btrim(coalesce(p_item, '')); v_part text := btrim(coalesce(p_part, ''));
  v_ext text := lower(substring(coalesce(p_original_name, '') from '\.([A-Za-z0-9]+)$'));
  v_rev int; v_id uuid := gen_random_uuid(); v_name text; v_path text;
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
  v_path := v_m || '/' || v_id || '/' || v_name;
  insert into machine_files (id, project_id, item_id, part, machine, rev, file_name, path, size_bytes, sha256, note, uploaded_by)
  values (v_id, p_project, v_item, v_part, v_m, v_rev, v_name, v_path, p_size, p_sha256, nullif(btrim(coalesce(p_note, '')), ''), auth.uid());
  return jsonb_build_object('id', v_id, 'rev', v_rev, 'file_name', v_name, 'path', v_path);
end;
$$;
revoke all on function machine_file_new(text, text, text, text, text, bigint, text, text) from public, anon;
grant execute on function machine_file_new(text, text, text, text, text, bigint, text, text) to authenticated;

-- ---------------------------------------------------------------------
-- 4. The check. Everything it does is undone at the end.
-- ---------------------------------------------------------------------
create or replace function check_dragon_parts()
returns table (step int, check_name text, result text, if_it_failed text)
language plpgsql set search_path = public as $$   -- not security definer: it switches role to test as a lab login
declare
  res jsonb := '[]'; ok boolean; msg text; v jsonb; n int; t record;
  lab uuid; had_lab boolean := false; as_lab text;
  cont jsonb; files jsonb; r1 jsonb; r2 jsonb; p1 text; p2 text;
  sha text := repeat('ab', 32);
begin
  -- ---- 1. format 4's folders ----------------------------------------------
  begin
  ok := zip_path_place('Bend-Tech/TB-01/Cross Member.btdp', 4) = '{"place":"job","rel":"Bend-Tech/TB-01/Cross Member.btdp"}'::jsonb
    and zip_path_place('Bend-Tech/TB-01/Leg.step', 4) ->> 'rel' = 'Bend-Tech/TB-01/Leg.step'
    and zip_path_place('Bend-Tech/TB-01/Leg.STEP', 3) ->> 'rel' = 'Bend-Tech/TB-01/Leg.STEP'
    and zip_path_place('Files/Metal/TB-01/Assembly.step', 4) ->> 'rel' = 'Metal/TB-01/Assembly.step'
    and zip_bendtech_kind('Bend-Tech/TB-01/Leg.BTDP') = 'dragon' and zip_bendtech_kind('Bend-Tech/TB-01/Leg.step') = 'cad'
    and zip_bendtech_kind('Router/x.mpr') is null;
  msg := null;
  exception when others then ok := false; msg := 'Refused: ' || sqlerrm;
  end;
  res := res || check_row(1, 'Format 4: a Dragon part file (.btdp) goes in Bend-Tech/<item>/ beside its STEP, filed where it sits', ok,
    coalesce(msg, 'A format 4 path isn''t placed where 11_SHOP_FLOOR_ZIP.md v4 says.') || ' Run dragon_parts.sql again.');

  -- ---- 2. where a .btdp may not go ------------------------------------------
  ok := true; msg := null;
  for t in select * from (values
      ('Bend-Tech/TB-01/Leg.btdp', 3, 'are new in format 4'),
      ('Bend-Tech/Leg.btdp', 4, 'one folder per item'),
      ('Router/Leg.btdp', 4, 'Router takes .mprx or .mpr only'),
      ('Design/TB-01.btdp', 4, 'Design takes .step or .stp only'),
      ('Bend-Tech/TB-01/Leg.pdf', 4, 'takes .btdp, .step, .stp or .dxf only')) as x(pth, fmt, says) loop
    begin
      v := zip_path_place(t.pth, t.fmt);
      ok := false; msg := concat_ws(', ', msg, 'taken: ' || t.pth || ' in format ' || t.fmt);
    exception when others then
      if sqlerrm not like '%' || t.says || '%' then ok := false; msg := concat_ws(', ', msg, t.pth || ' refused, but saying: ' || sqlerrm); end if;
    end;
  end loop;
  res := res || check_row(2, 'A .btdp in an older format, outside an item folder, in Router or Design is refused and says why', ok, msg);

  -- ---- 3. the drop: Leg.btdp and Leg.step together; two of a kind or two revisions refused ----
  select l.user_id into lab from lab_users l join profiles p on p.id = l.user_id where p.active and not p.is_test limit 1;
  if lab is null then select id into lab from profiles where role in ('manager', 'admin') and active and not is_test limit 1; else had_lab := true; end if;
  if lab is null then
    res := res || check_row(3, 'The drop takes a part''s .btdp and its STEP together', false, 'Set up the logins first (a manager).');
    res := res || check_row(4, 'The Bend-Tech takes a .btdp, as the part''s next revision', false, 'Set up the logins first (a manager).');
  else
    as_lab := json_build_object('sub', lab, 'role', 'authenticated')::text;
    begin
      if not had_lab then insert into lab_users (user_id) values (lab); end if;
      cont := jsonb_build_object('kind', 'shop-floor-zip', 'format', 4, 'job', 'PROJ-99973', 'made_at', '2026-12-03T14:05:00-05:00',
        'files', jsonb_build_array(
          jsonb_build_object('path', 'Bend-Tech/TB-01/Leg.btdp', 'what', 'Dragon part file', 'bytes', 1000, 'machine', 'bendtech', 'item', 'TB-01', 'part', 'Leg', 'revision', 1),
          jsonb_build_object('path', 'Bend-Tech/TB-01/Leg.step', 'what', 'STEP file', 'bytes', 2000, 'machine', 'bendtech', 'item', 'TB-01', 'part', 'Leg', 'revision', 1),
          jsonb_build_object('path', 'Bend-Tech/TB-01/Rail.step', 'what', 'STEP file', 'bytes', 3000, 'machine', 'bendtech', 'item', 'TB-01', 'part', 'Rail', 'revision', 1)));
      files := jsonb_build_array(
        jsonb_build_object('path', 'Bend-Tech/TB-01/Leg.btdp', 'bytes', 1000, 'sha256', repeat('d', 64)),
        jsonb_build_object('path', 'Bend-Tech/TB-01/Leg.step', 'bytes', 2000, 'sha256', repeat('e', 64)),
        jsonb_build_object('path', 'Bend-Tech/TB-01/Rail.step', 'bytes', 3000, 'sha256', repeat('f', 64)));
      perform set_config('request.jwt.claims', as_lab, true);
      msg := null;
      for t in select * from (values
          ('two Dragon part files for one part', jsonb_set(cont, '{files,2}', (cont #> '{files,0}') || '{"path": "Bend-Tech/TB-01/Rail.btdp"}'),
             jsonb_set(jsonb_set(files, '{2,path}', '"Bend-Tech/TB-01/Rail.btdp"'), '{2,bytes}', '1000'), 'two Dragon part files for item TB-01 and part Leg'),
          ('two STEP files for one part', jsonb_set(cont, '{files,2,part}', '"Leg"'), files, 'two STEP, STP or DXF files for item TB-01 and part Leg'),
          ('the .btdp and its STEP at different revisions', jsonb_set(cont, '{files,1,revision}', '2'), files, 'carry the same revision'),
          ('a .btdp in a format 3 zip', jsonb_set(cont, '{format}', '3'), files, 'are new in format 4'),
          ('format 5', jsonb_set(cont, '{format}', '5'), files, 'reads formats 1 to 4')) as x(why, c, fl, says) loop
        begin
          execute 'set local role authenticated';
          v := zip_drop_new('PROJ-99973.zip', t.c, t.fl);
          execute 'reset role'; msg := concat_ws('; ', msg, 'accepted: ' || t.why);
        exception when others then
          execute 'reset role';
          if sqlerrm not like '%' || t.says || '%' then msg := concat_ws('; ', msg, t.why || ' refused, but saying: ' || sqlerrm); end if;
        end;
      end loop;
      execute 'set local role authenticated';
      v := zip_drop_new('PROJ-99973.zip', cont, files);
      execute 'reset role';
      select count(*) into n from parked_files where project_id = 'PROJ-99973'
        and rel_path in ('Bend-Tech/TB-01/Leg.btdp', 'Bend-Tech/TB-01/Leg.step', 'Bend-Tech/TB-01/Rail.step');
      ok := msg is null and n = 3 and (select count(*) from zip_drops where project_id = 'PROJ-99973') = 1
        and (select format from zip_drops where project_id = 'PROJ-99973' limit 1) = 4;
      msg := coalesce(msg, format('Expected the one good zip kept, as format 4, with its 3 files parked; found %s files.', n));
      raise exception using errcode = 'SF002', message = 'undo';
    exception
      when sqlstate 'SF002' then null;
      when others then execute 'reset role'; ok := false; msg := 'Error: ' || sqlerrm;
    end;
    res := res || check_row(3, 'The drop takes a part''s .btdp and its STEP at the same revision, and refuses two of a kind, two revisions or a .btdp before format 4', ok, msg);

    -- ---- 4. the Bend-Tech takes a .btdp; after the part's STEP it is the next revision and replaces it ----
    begin
      if not had_lab then insert into lab_users (user_id) values (lab) on conflict do nothing; end if;
      perform set_config('request.jwt.claims', as_lab, true);
      execute 'set local role authenticated';
      r1 := machine_file_new('PROJ-00000', 'CHECK-01', 'Leg', 'bendtech', 'Leg.step', 1000, sha, 'Check file - undone automatically');
      execute 'reset role';
      p1 := r1 ->> 'path';
      insert into storage.objects (bucket_id, name, metadata) values ('machine-files', p1, '{"size": 1000}');
      execute 'set local role authenticated';
      perform machine_file_stored((r1 ->> 'id')::uuid);
      r2 := machine_file_new('PROJ-00000', 'CHECK-01', 'Leg', 'bendtech', 'Leg.btdp', 1000, sha, 'Check file - undone automatically');
      execute 'reset role';
      p2 := r2 ->> 'path';
      insert into storage.objects (bucket_id, name, metadata) values ('machine-files', p2, '{"size": 1000}');
      execute 'set local role authenticated';
      v := machine_file_stored((r2 ->> 'id')::uuid);
      execute 'reset role';
      ok := r2 ->> 'file_name' = 'PROJ-00000_CHECK-01_Leg_r2.btdp' and (r2 ->> 'rev')::int = 2
        and (select replaced_by from machine_files where id = (r1 ->> 'id')::uuid) = (r2 ->> 'id')::uuid
        and v -> 'clear' ? p1;
      msg := format('Got %s as revision %s; the STEP replaced: %s.', r2 ->> 'file_name', r2 ->> 'rev',
                    (select replaced_by is not null from machine_files where id = (r1 ->> 'id')::uuid));
      begin
        execute 'set local role authenticated';
        perform machine_file_new('PROJ-00000', 'CHECK-01', 'Program', 'homag', 'Leg.btdp', 10, sha);
        execute 'reset role'; ok := false; msg := msg || ' A .btdp was queued for the router.';
      exception when others then execute 'reset role';
      end;
      if ok then msg := null; end if;
      raise exception using errcode = 'SF002', message = 'undo';
    exception
      when sqlstate 'SF002' then null;
      when others then execute 'reset role'; ok := false; msg := 'Error: ' || sqlerrm;
    end;
    res := res || check_row(4, 'The Bend-Tech takes a .btdp (named PROJ_item_part_r2.btdp); after the part''s STEP it is the next revision and replaces it; the router refuses one', ok, msg);
    perform set_config('request.jwt.claims', '', true);
  end if;

  -- ---- 5. who may run what ---------------------------------------------------
  ok := not has_function_privilege('anon', 'public.zip_drop_new(text,jsonb,jsonb)', 'execute')
    and not has_function_privilege('anon', 'public.machine_file_new(text,text,text,text,text,bigint,text,text)', 'execute')
    and not has_function_privilege('anon', 'public.zip_bendtech_kind(text)', 'execute')
    and has_function_privilege('authenticated', 'public.zip_drop_new(text,jsonb,jsonb)', 'execute')
    and has_function_privilege('authenticated', 'public.machine_file_new(text,text,text,text,text,bigint,text,text)', 'execute');
  res := res || check_row(5, 'No login-less caller can run the drop or send a machine file; a signed-in login can ask (the lab rule decides)', ok,
    'A function''s permissions are wrong. Run dragon_parts.sql again.');

  return query select (r->>'step')::int, r->>'name', r->>'result', r->>'msg' from jsonb_array_elements(res) r;
end;
$$;
revoke all on function check_dragon_parts() from public, anon, authenticated;

select * from check_dragon_parts();
