-- =====================================================================
-- qc_floor.sql — The QC floor screen's database (13 Dec 2026)
-- HOW TO USE: paste this whole file into a NEW, empty query in the
-- Supabase SQL Editor and click Run. Run order 70. Safe to run twice.
-- Registers itself: one paste, no need to run install_log.sql after it.
-- The last result is the PASS/FAIL table: every row should say PASS.
--
-- WHAT IT DOES (design: the QC checklist tab)
-- qc_checklist.sql (run order 56) holds the QC database: sections, every
-- check of a piece, Failed QC send-backs, passing sets Assembly / QC's
-- count. This file adds what the floor screen and the office need:
--   The switch   QC on the Assembly / QC tablet is on for the test
--                database and off for live until it is turned on in the
--                SQL Editor:  select qc_switch(true);  While it is off,
--                Assembly / QC counts by hand as before and nothing new
--                shows anywhere. Turning it on notes each sheet's count
--                made by hand so far (qc_baseline): QC covers the pieces
--                still to go, and the count carries on from there.
--   Signatures   each QC person draws theirs once on the tablet. It is
--                kept in the database (qc_signatures), never as a file,
--                so the two-day rule that takes filed files off Supabase
--                can never remove it. Only the person and the office read
--                it. Drawing it again keeps the old one for older lines.
--   Photos       each finished piece's photo is a photo of the sheet
--                (kind qc), so the OneDrive save files it in Production ›
--                Photos as "QC 1.jpg" beside the defect photos, the
--                office's Photos list shows it, and it leaves Supabase
--                under the two-day rule like any photo.
--   QC n of m    qc_progress() for the office's job and item pages and
--                Job status (job_status_json gains 'qc'), and for the
--                floor TV's Coming up (tv_snapshot gains 'qc'). Only while
--                the switch is on. The office also sees how many pieces
--                are sent back; a sales look-up login doesn't.
--   The record   qc_record_data() for the office's QC record PDF;
--                qc_records_to_file() and qc_record_filed() for the save,
--                which files it in Production › Job Data once a job's last
--                piece passes, and again as r2 after a change.
-- Replaces qc_set_count() and qc_job() from qc_checklist.sql,
-- job_status_json() from job_items.sql, tv_snapshot() from
-- which_database.sql and the view v_filing from short_names.sql, so those
-- files now stop if pasted again. Ends with check_qc_floor().
-- =====================================================================

do $$ begin
  if to_regprocedure('public.sql_file_register(text,numeric,text,text,text[])') is not null then
    perform sql_file_register('qc_floor.sql', 70, 'qc_switch', 'check_qc_floor', '{qc_checklist.sql,job_items.sql,which_database.sql,short_names.sql}');
  end if;
  if to_regprocedure('public.sql_file_start(text,text[])') is not null then perform sql_file_start('qc_floor.sql', '{qc_checklist.sql,job_items.sql,which_database.sql,short_names.sql}'); end if;
end $$;


-- ---------------------------------------------------------------------
-- 1. The switch, and the counts made by hand before it
-- ---------------------------------------------------------------------

-- Each sheet's Assembly / QC count made by hand before QC took it over, per drawing.
create table if not exists qc_baseline (
  job_id       uuid not null references jobs(id),
  sheet_number int  not null,
  spec_key     text not null,                 -- the sheet's drawing (spec_hash, '' if none)
  counted      int  not null check (counted >= 0),
  noted_at     timestamptz not null default now(),
  primary key (job_id, sheet_number, spec_key)
);
alter table qc_baseline enable row level security;
drop policy if exists read_qc_baseline on qc_baseline;
create policy read_qc_baseline on qc_baseline for select to authenticated using (office_ok());   -- no page reads it; the functions do
drop policy if exists profile_first on qc_baseline;
create policy profile_first on qc_baseline as restrictive for select to authenticated using ((select has_profile()));
revoke insert, update, delete, truncate on qc_baseline from anon, authenticated;
revoke all on qc_baseline from anon;
grant select on qc_baseline to authenticated;

-- Notes every current sheet's hand count not yet covered by QC passes. Raised, never lowered.
create or replace function qc_baseline_take() returns int
language plpgsql security definer set search_path = public as $$
declare n int;
begin
  insert into qc_baseline (job_id, sheet_number, spec_key, counted)
  select x.job_id, x.sheet_number, x.spec_key, x.counted
    from (select w.job_id, s.sheet_number, coalesce(s.spec_hash, '') as spec_key,
                 sp.qty_done - (select count(*) from qc_checks c
                                 where c.job_id = w.job_id and c.sheet_number = s.sheet_number
                                   and coalesce(c.spec_hash, '') = coalesce(s.spec_hash, '')
                                   and c.result = 'pass' and c.voided_at is null)::int as counted
            from sheet_progress sp
            join sheets s      on s.id = sp.sheet_id
            join work_orders w on w.id = s.work_order_id and w.is_current
            join jobs j        on j.id = w.job_id and j.is_active
           where sp.department = 'assembly_qc' and sp.qty_done > 0) x
   where x.counted > 0
  on conflict (job_id, sheet_number, spec_key) do update set counted = greatest(qc_baseline.counted, excluded.counted), noted_at = now()
   where excluded.counted > qc_baseline.counted;
  get diagnostics n = row_count;
  return n;
end $$;
revoke all on function qc_baseline_take() from public, anon, authenticated;

create table if not exists qc_switch (
  id          boolean primary key default true check (id),
  is_on       boolean not null,
  set_by_name text not null,
  set_at      timestamptz not null default now()
);
alter table qc_switch enable row level security;
drop policy if exists read_qc_switch on qc_switch;
create policy read_qc_switch on qc_switch for select to authenticated using (office_ok());       -- pages ask qc_tablet()
drop policy if exists profile_first on qc_switch;
create policy profile_first on qc_switch as restrictive for select to authenticated using ((select has_profile()));
revoke insert, update, delete, truncate on qc_switch from anon, authenticated;
revoke all on qc_switch from anon;
grant select on qc_switch to authenticated;

-- on for test, off for live; a second run never changes what Luke has set
do $$ begin
  if not exists (select 1 from qc_switch) then
    insert into qc_switch (is_on, set_by_name) values (which_database() = 'test', 'Starting value (on for test, off for live)');
    if which_database() = 'test' then perform qc_baseline_take(); end if;
  end if;
end $$;

create or replace function qc_on() returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce((select is_on from qc_switch), false);
$$;
revoke all on function qc_on() from public, anon;
grant execute on function qc_on() to authenticated;

-- SQL Editor only:  select qc_switch(true);
create or replace function qc_switch(p_on boolean) returns text
language plpgsql security definer set search_path = public as $$
declare n int := 0;
begin
  if not (auth.uid() is null and session_user in ('postgres', 'supabase_admin')) then
    raise exception 'QC is switched on and off in the SQL Editor only.' using errcode = 'insufficient_privilege';
  end if;
  if coalesce(p_on, false) then n := qc_baseline_take(); end if;
  insert into qc_switch (is_on, set_by_name) values (coalesce(p_on, false), my_name())
  on conflict (id) do update set is_on = excluded.is_on, set_by_name = excluded.set_by_name, set_at = now();
  return case when p_on
    then 'QC is on. Assembly / QC checks each piece on its tablet instead of counting by hand; the office, Job status and the floor TV show QC n of m.'
         || case when n > 0 then format(' %s sheet%s already counted by hand keep that count; QC covers the pieces still to go.', n, case when n = 1 then '' else 's' end) else '' end
    else 'QC is off. Assembly / QC counts by hand again; nothing about QC shows on the floor or in the office. Every QC check made so far is kept.' end;
end $$;
revoke all on function qc_switch(boolean) from public, anon, authenticated;


-- ---------------------------------------------------------------------
-- 2. Assembly / QC's count after QC (replaces qc_checklist.sql's): the
--    count made by hand before QC switched on, plus the pieces passed
-- ---------------------------------------------------------------------
create or replace function qc_set_count(p_job uuid, p_sheet int, p_passed int, p_less boolean default false) returns int
language plpgsql security definer set search_path = public as $$
declare v_row uuid; v_done int; v_req int; v_to int; v_spec text; v_base int;
begin
  select sp.id, sp.qty_done, sp.qty_required, s.spec_hash into v_row, v_done, v_req, v_spec
    from sheet_progress sp join sheets s on s.id = sp.sheet_id join work_orders w on w.id = s.work_order_id
   where w.job_id = p_job and w.is_current and s.sheet_number = p_sheet and sp.department = 'assembly_qc';
  if v_row is null then return null; end if;
  v_base := coalesce((select counted from qc_baseline where job_id = p_job and sheet_number = p_sheet and spec_key = coalesce(v_spec, '')), 0);
  v_to := case when p_less then greatest(v_base + p_passed, v_done - 1) else greatest(v_done, v_base + p_passed) end;
  v_to := least(v_to, v_req);
  if v_to <> v_done then perform set_count(v_row, v_to); end if;
  return v_to;
end $$;
revoke all on function qc_set_count(uuid, int, int, boolean) from public, anon, authenticated;


-- ---------------------------------------------------------------------
-- 3. The tablet's view of a job's QC (replaces qc_checklist.sql's):
--    as before, plus 'on' and each sheet's count made before QC
-- ---------------------------------------------------------------------
create or replace function qc_job(p_job uuid) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare v_job jobs;
begin
  if my_role() is null then raise exception 'Sign in first.' using errcode = 'insufficient_privilege'; end if;
  select * into v_job from jobs where id = p_job;
  if v_job.id is null or not sees_lane(v_job.is_test) then raise exception 'That job isn''t in the system.'; end if;
  return jsonb_build_object('ok', true, 'job', v_job.project_id, 'on', qc_on(), 'sheets', coalesce((
    select jsonb_agg(jsonb_build_object(
             'sheet', s.sheet_number, 'item', s.item_code, 'qty', s.qty,
             'sections', q.sections,
             'before', coalesce((select b.counted from qc_baseline b where b.job_id = p_job and b.sheet_number = s.sheet_number
                                    and b.spec_key = coalesce(s.spec_hash, '')), 0),
             'passed', (select count(*) from qc_checks c
                         where c.job_id = p_job and c.sheet_number = s.sheet_number and coalesce(c.spec_hash, '') = coalesce(s.spec_hash, '')
                           and c.result = 'pass' and c.voided_at is null),
             'pieces', coalesce((
               select jsonb_agg(jsonb_build_object('piece', l.piece, 'state', l.result, 'by', l.checked_by_name, 'at', l.checked_at,
                                                   'sections', l.sections) order by l.piece)
                 from (select distinct on (c.piece) c.* from qc_checks c
                        where c.job_id = p_job and c.sheet_number = s.sheet_number and coalesce(c.spec_hash, '') = coalesce(s.spec_hash, '')
                          and c.voided_at is null
                        order by c.piece, c.checked_at desc) l), '[]'::jsonb))
           order by s.sheet_number)
      from sheets s join work_orders w on w.id = s.work_order_id
      left join sheet_qc_sections q on q.sheet_id = s.id
     where w.job_id = p_job and w.is_current), '[]'::jsonb));
end $$;
revoke all on function qc_job(uuid) from public, anon;
grant execute on function qc_job(uuid) to authenticated;


-- ---------------------------------------------------------------------
-- 4. Signatures: drawn once on the tablet, kept in the database
-- ---------------------------------------------------------------------
create table if not exists qc_signatures (
  id            uuid primary key default gen_random_uuid(),
  client_id     uuid not null unique,               -- the tablet's own id: a resend can't save it twice
  user_id       uuid not null references profiles(id),
  png           text not null,                      -- data:image/png;base64,… as the finger pad drew it
  saved_by_name text,
  saved_at      timestamptz not null default now(),
  replaced_at   timestamptz,                        -- drawn again: kept for the lines it signed before
  constraint qc_signatures_png check (png like 'data:image/png;base64,%' and length(png) between 100 and 200000)
);
create index if not exists qc_signatures_user_idx on qc_signatures (user_id, saved_at);
alter table qc_signatures enable row level security;
drop policy if exists read_qc_signatures on qc_signatures;
create policy read_qc_signatures on qc_signatures for select to authenticated using (user_id = auth.uid() or office_ok());
drop policy if exists profile_first on qc_signatures;
create policy profile_first on qc_signatures as restrictive for select to authenticated using ((select has_profile()));
revoke insert, update, delete, truncate on qc_signatures from anon, authenticated;
revoke all on qc_signatures from anon;
grant select on qc_signatures to authenticated;

-- The signature a login had at a moment: the latest drawn by then, or their first if none was yet.
create or replace function qc_sig_for(p_user uuid, p_at timestamptz) returns uuid
language sql stable security definer set search_path = public as $$
  select coalesce(
    (select id from qc_signatures where user_id = p_user and saved_at <= p_at order by saved_at desc limit 1),
    (select id from qc_signatures where user_id = p_user order by saved_at limit 1));
$$;
revoke all on function qc_sig_for(uuid, timestamptz) from public, anon, authenticated;

create or replace function qc_signature_save(p_client_id uuid, p_png text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare v_id uuid;
begin
  if p_client_id is null then raise exception 'This signature has no id. Draw it again.'; end if;
  select id into v_id from qc_signatures where client_id = p_client_id;
  if v_id is not null then return jsonb_build_object('ok', true, 'id', v_id, 'already', true, 'summary', 'Already saved.'); end if;
  if my_role() is null then raise exception 'Sign in first.' using errcode = 'insufficient_privilege'; end if;
  if not owns_dept('assembly_qc') then
    raise exception 'Only Assembly / QC logins and managers keep a QC signature.' using errcode = 'insufficient_privilege';
  end if;
  if p_png is null or p_png not like 'data:image/png;base64,%' or substr(p_png, 23) !~ '^[A-Za-z0-9+/]+={0,2}$' then
    raise exception 'That signature didn''t come through as a picture. Draw it again.';
  end if;
  if length(p_png) > 200000 then raise exception 'That signature is too big to keep. Clear it and draw it again, a little smaller.'; end if;
  if length(p_png) < 100 then raise exception 'That signature is empty. Draw it again.'; end if;
  update qc_signatures set replaced_at = now() where user_id = auth.uid() and replaced_at is null;
  insert into qc_signatures (client_id, user_id, png, saved_by_name) values (p_client_id, auth.uid(), p_png, my_name())
  returning id into v_id;
  return jsonb_build_object('ok', true, 'id', v_id, 'summary', 'Signature saved. It goes on every piece you pass.');
end $$;
revoke all on function qc_signature_save(uuid, text) from public, anon;
grant execute on function qc_signature_save(uuid, text) to authenticated;

-- What the tablet needs before it shows QC: the switch, and whether this login has a signature.
create or replace function qc_tablet() returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object('ok', true, 'on', qc_on(),
           'signed_at', (select max(saved_at) from qc_signatures where user_id = auth.uid() and replaced_at is null));
$$;
revoke all on function qc_tablet() from public, anon;
grant execute on function qc_tablet() to authenticated;


-- ---------------------------------------------------------------------
-- 5. Each finished piece's photo is a photo of its sheet (kind qc)
-- ---------------------------------------------------------------------
alter table photos drop constraint if exists photos_kind_check;
alter table photos add constraint photos_kind_check check (kind in ('defect', 'problem', 'loadout', 'qc'));

create or replace function qc_check_photo() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if tg_op = 'INSERT' then
    if new.result = 'pass' and new.finished_photo_path is not null then
      insert into photos (client_id, job_id, sheet_number, department, kind, note, storage_path, bytes, is_test, taken_by, taken_by_name, taken_at)
      select regexp_replace(split_part(new.finished_photo_path, '/', 2), '\.jpg$', '')::uuid, new.job_id, new.sheet_number, 'assembly_qc', 'qc',
             format('QC, piece %s', new.piece), new.finished_photo_path,
             (select coalesce((o.metadata ->> 'size')::bigint, 0) from storage.objects o where o.bucket_id = 'photos' and o.name = new.finished_photo_path),
             new.is_test, new.checked_by, new.checked_by_name, new.checked_at
      on conflict do nothing;
    end if;
  elsif new.voided_at is not null and old.voided_at is null and new.finished_photo_path is not null then
    update photos set voided_at = new.voided_at, voided_by_name = new.voided_by_name, void_reason = new.void_reason
     where storage_path = new.finished_photo_path and kind = 'qc' and voided_at is null;
  end if;
  return null;
end $$;
revoke all on function qc_check_photo() from public, anon, authenticated;
drop trigger if exists qc_check_photo on qc_checks;
create trigger qc_check_photo after insert or update of voided_at on qc_checks for each row execute function qc_check_photo();

-- passes made before this file (none expected) get their photo row too
insert into photos (client_id, job_id, sheet_number, department, kind, note, storage_path, bytes, is_test, taken_by, taken_by_name, taken_at, voided_at, voided_by_name, void_reason)
select regexp_replace(split_part(c.finished_photo_path, '/', 2), '\.jpg$', '')::uuid, c.job_id, c.sheet_number, 'assembly_qc', 'qc',
       format('QC, piece %s', c.piece), c.finished_photo_path, 0, c.is_test, c.checked_by, c.checked_by_name, c.checked_at,
       c.voided_at, c.voided_by_name, c.void_reason
  from qc_checks c
 where c.result = 'pass' and c.finished_photo_path ~ '/[0-9a-f-]{36}\.jpg$'
   and not exists (select 1 from photos p where p.storage_path = c.finished_photo_path)
on conflict do nothing;

-- The save's names (from short_names.sql), with one line added: a qc photo is named QC, like Defect.
create or replace view v_filing with (security_invoker = true) as
 WITH sh AS (
         SELECT w.job_id,
            s.sheet_number,
            s.qty,
            COALESCE(NULLIF(TRIM(BOTH '-'::text FROM regexp_replace(TRIM(BOTH FROM COALESCE(s.item_code, ''::text)), '[\\/:*?"<>|]+'::text, '-'::text, 'g'::text)), ''::text), 'Sheet-'::text || lpad(s.sheet_number::text, 2, '0'::text)) AS item
           FROM work_orders w
             JOIN sheets s ON s.work_order_id = w.id
          WHERE w.is_current
        ), sh2 AS (
         SELECT sh.job_id,
            sh.sheet_number,
            sh.qty,
            sh.item,
            COALESCE(sum(sh.qty) OVER (PARTITION BY sh.job_id, sh.item ORDER BY sh.sheet_number ROWS BETWEEN UNBOUNDED PRECEDING AND 1 PRECEDING), 0::bigint)::integer AS unit_offset
           FROM sh
        ), ph AS (
         SELECT p.id,
            p.job_id,
            j.project_id,
            j.name AS job_name,
            p.is_test,
            p.storage_path,
            p.sheet_number,
            p.kind,
            p.stage,
            p.truck,
            p.pallet,
            p.note,
            p.taken_at AS at,
            p.taken_by_name AS by_name,
            p.voided_at IS NOT NULL AS mistake,
            p.department,
            p.loadout_id,
            p.lat,
            p.lng,
            p.gps_accuracy,
            p.shot_at,
            p.archive_batch,
            p.file_removed_at,
            p.bytes,
                CASE
                    WHEN p.sheet_number IS NOT NULL THEN COALESCE(s.item, 'Sheet-'::text || lpad(p.sheet_number::text, 2, '0'::text))
                    WHEN p.truck IS NOT NULL THEN 'Truck'::text
                    WHEN p.pallet IS NOT NULL THEN 'Pallets'::text
                    WHEN p.stage = 'bol'::text THEN 'BOL'::text
                    WHEN p.kind = 'loadout'::text THEN 'Other'::text
                    ELSE 'Job'::text
                END AS folder,
                CASE
                    WHEN p.kind = 'loadout'::text AND p.sheet_number IS NOT NULL THEN COALESCE(s.unit_offset, 0) + COALESCE(p.piece, 1)
                    ELSE NULL::integer
                END AS table_no,
                CASE p.kind
                    WHEN 'defect'::text THEN 'Defect'::text
                    WHEN 'qc'::text THEN 'QC'::text
                    WHEN 'problem'::text THEN 'Problem'::text
                    ELSE
                    CASE
                        WHEN p.truck IS NOT NULL THEN 'Truck'::text
                        WHEN p.pallet IS NOT NULL THEN 'Pallet'::text
                        WHEN p.stage = 'bol'::text THEN 'BOL'::text
                        WHEN p.stage = 'site'::text THEN 'Delivery Picture'::text
                        WHEN l.kind = 'shipping'::text THEN 'Before Wrap'::text
                        WHEN l.kind = 'customer_pickup'::text THEN 'Pickup Picture'::text
                        ELSE 'Load-out Picture'::text
                    END
                END AS what,
                CASE
                    WHEN p.stage = 'site'::text THEN 'Delivery'::text
                    WHEN l.kind = 'shipping'::text THEN 'Before wrap'::text
                    WHEN l.kind = 'customer_pickup'::text THEN 'Pickup'::text
                    ELSE 'Load-out'::text
                END AS short_what
           FROM photos p
             JOIN jobs j ON j.id = p.job_id
             LEFT JOIN sh2 s ON s.job_id = p.job_id AND s.sheet_number = p.sheet_number
             LEFT JOIN loadouts l ON l.id = p.loadout_id
        ), ph2 AS (
         SELECT ph.id,
            ph.job_id,
            ph.project_id,
            ph.job_name,
            ph.is_test,
            ph.storage_path,
            ph.sheet_number,
            ph.kind,
            ph.stage,
            ph.truck,
            ph.pallet,
            ph.note,
            ph.at,
            ph.by_name,
            ph.mistake,
            ph.department,
            ph.loadout_id,
            ph.lat,
            ph.lng,
            ph.gps_accuracy,
            ph.shot_at,
            ph.archive_batch,
            ph.file_removed_at,
            ph.bytes,
            ph.folder,
            ph.table_no,
            ph.what,
                CASE
                    WHEN ph.stage = 'bol'::text THEN NULL::text
                    WHEN ph.truck IS NOT NULL THEN 'Truck-'::text || ph.truck
                    WHEN ph.pallet IS NOT NULL THEN 'Pallet-'::text || ph.pallet
                    WHEN ph.table_no IS NOT NULL THEN (((ph.folder || '-'::text) || ph.table_no) || ' '::text) || ph.what
                    WHEN ph.kind = 'loadout'::text THEN "left"(COALESCE(NULLIF(TRIM(BOTH FROM regexp_replace(COALESCE(ph.note, ''::text), '[\\/:*?"<>|]+'::text, '-'::text, 'g'::text)), ''::text), 'Item'::text), 60)
                    ELSE NULL::text
                END AS fixed,
                CASE
                    WHEN ph.stage = 'bol'::text THEN NULL::text
                    WHEN ph.truck IS NOT NULL THEN 'Truck-'::text || ph.truck
                    WHEN ph.pallet IS NOT NULL THEN 'Pallet-'::text || ph.pallet
                    WHEN ph.table_no IS NOT NULL THEN (ph.table_no || ' '::text) || ph.short_what
                    WHEN ph.kind = 'loadout'::text THEN "left"(COALESCE(NULLIF(TRIM(BOTH FROM regexp_replace(COALESCE(ph.note, ''::text), '[\\/:*?"<>|]+'::text, '-'::text, 'g'::text)), ''::text), 'Item'::text), 30)
                    ELSE NULL::text
                END AS fixed_new,
            row_number() OVER (PARTITION BY ph.job_id, ph.folder, ph.what, (ph.kind <> 'loadout'::text) ORDER BY ph.at, ph.id) AS counted
           FROM ph
        ), ph3 AS (
         SELECT ph2.id,
            ph2.job_id,
            ph2.project_id,
            ph2.job_name,
            ph2.is_test,
            ph2.storage_path,
            ph2.sheet_number,
            ph2.kind,
            ph2.stage,
            ph2.truck,
            ph2.pallet,
            ph2.note,
            ph2.at,
            ph2.by_name,
            ph2.mistake,
            ph2.department,
            ph2.loadout_id,
            ph2.lat,
            ph2.lng,
            ph2.gps_accuracy,
            ph2.shot_at,
            ph2.archive_batch,
            ph2.file_removed_at,
            ph2.bytes,
            ph2.folder,
            ph2.table_no,
            ph2.what,
            ph2.fixed,
            ph2.fixed_new,
            ph2.counted,
                CASE
                    WHEN ph2.stage = 'bol'::text THEN 'BOL-'::text || ph2.counted
                    ELSE COALESCE(ph2.fixed, (((ph2.folder || ' '::text) || ph2.what) || ' '::text) || ph2.counted)
                END AS base,
                CASE
                    WHEN ph2.stage = 'bol'::text THEN 'BOL-'::text || ph2.counted
                    ELSE COALESCE(ph2.fixed_new, (ph2.what || ' '::text) || ph2.counted)
                END AS base_new
           FROM ph2
        ), ph4 AS (
         SELECT ph3.id,
            ph3.job_id,
            ph3.project_id,
            ph3.job_name,
            ph3.is_test,
            ph3.storage_path,
            ph3.sheet_number,
            ph3.kind,
            ph3.stage,
            ph3.truck,
            ph3.pallet,
            ph3.note,
            ph3.at,
            ph3.by_name,
            ph3.mistake,
            ph3.department,
            ph3.loadout_id,
            ph3.lat,
            ph3.lng,
            ph3.gps_accuracy,
            ph3.shot_at,
            ph3.archive_batch,
            ph3.file_removed_at,
            ph3.bytes,
            ph3.folder,
            ph3.table_no,
            ph3.what,
            ph3.fixed,
            ph3.counted,
            ph3.base,
            ph3.base_new,
            row_number() OVER (PARTITION BY ph3.job_id, ph3.folder, ph3.base ORDER BY ph3.at, ph3.id) AS dup,
            row_number() OVER (PARTITION BY ph3.job_id, ph3.folder, ph3.base_new ORDER BY ph3.at, ph3.id) AS dup_new
           FROM ph3
        ), trips0 AS (
         SELECT l.id AS loadout_id,
            l.job_id,
                CASE
                    WHEN l.kind = 'dock'::text THEN 'Dock to dock '::text
                    WHEN l.kind = ANY (ARRAY['delivery'::text, 'dock'::text]) THEN 'Delivery '::text
                    ELSE 'Pickup '::text
                END AS label,
                CASE
                    WHEN l.kind = ANY (ARRAY['delivery'::text, 'dock'::text]) THEN COALESCE(l.scheduled_for, l.started_at)
                    ELSE COALESCE(l.completed_at, l.ready_at, l.started_at)
                END AS day_at
           FROM loadouts l
        ), trips AS (
         SELECT t.loadout_id,
            t.job_id,
            t.label || to_char((t.day_at AT TIME ZONE 'America/Indiana/Indianapolis'::text), 'YYYY-MM-DD'::text) AS day,
            row_number() OVER (PARTITION BY t.job_id, t.label, ((t.day_at AT TIME ZONE 'America/Indiana/Indianapolis'::text)::date) ORDER BY t.day_at, t.loadout_id) AS n
           FROM trips0 t
        ), docs AS (
         SELECT d.id,
            d.job_id,
            j.project_id,
            j.name AS job_name,
            d.is_test,
            d.storage_path,
            d.kind,
            d.added_at AS at,
            d.added_by_name AS by_name,
            d.loadout_id,
            d.archive_batch,
            d.file_removed_at,
            d.bytes,
            d.file_name,
            t.day ||
                CASE
                    WHEN t.n > 1 THEN (' ('::text || t.n) || ')'::text
                    ELSE ''::text
                END AS folder,
            lower(COALESCE("substring"(d.storage_path, '\.([a-z]+)$'::text), 'pdf'::text)) AS ext,
                CASE d.kind
                    WHEN 'ticket'::text THEN 'Delivery ticket'::text ||
                    CASE
                        WHEN d.retired_at IS NOT NULL THEN ' (replaced)'::text
                        ELSE ''::text
                    END
                    WHEN 'signature'::text THEN 'Signature'::text
                    ELSE "left"(COALESCE(NULLIF(TRIM(BOTH FROM regexp_replace(regexp_replace(d.file_name, '\.[A-Za-z0-9]{1,5}$'::text, ''::text), '[\\/:*?"<>|]+'::text, '-'::text, 'g'::text)), ''::text), 'Site file'::text), 80) ||
                    CASE
                        WHEN d.retired_at IS NOT NULL THEN ' (taken off)'::text
                        ELSE ''::text
                    END
                END AS base,
                CASE d.kind
                    WHEN 'ticket'::text THEN 'Ticket'::text ||
                    CASE
                        WHEN d.retired_at IS NOT NULL THEN ' (replaced)'::text
                        ELSE ''::text
                    END
                    WHEN 'signature'::text THEN 'Signature'::text
                    ELSE "left"(COALESCE(NULLIF(TRIM(BOTH FROM regexp_replace(regexp_replace(d.file_name, '\.[A-Za-z0-9]{1,5}$'::text, ''::text), '[\\/:*?"<>|]+'::text, '-'::text, 'g'::text)), ''::text), 'Site file'::text), 40) ||
                    CASE
                        WHEN d.retired_at IS NOT NULL THEN ' (taken off)'::text
                        ELSE ''::text
                    END
                END AS base_new
           FROM delivery_docs d
             JOIN jobs j ON j.id = d.job_id
             JOIN trips t ON t.loadout_id = d.loadout_id
        ), docs2 AS (
         SELECT docs.id,
            docs.job_id,
            docs.project_id,
            docs.job_name,
            docs.is_test,
            docs.storage_path,
            docs.kind,
            docs.at,
            docs.by_name,
            docs.loadout_id,
            docs.archive_batch,
            docs.file_removed_at,
            docs.bytes,
            docs.file_name,
            docs.folder,
            docs.ext,
            docs.base,
            docs.base_new,
            row_number() OVER (PARTITION BY docs.job_id, docs.folder, docs.base, docs.ext ORDER BY docs.at, docs.id) AS dup,
            row_number() OVER (PARTITION BY docs.job_id, docs.folder, docs.base_new, docs.ext ORDER BY docs.at, docs.id) AS dup_new
           FROM docs
        )
 SELECT 'photo'::text AS source,
    p.id,
    p.job_id,
    p.project_id,
    p.job_name,
    p.is_test,
    'photos'::text AS bucket,
    p.storage_path,
    p.folder,
    ((p.base_new ||
        CASE
            WHEN p.dup_new > 1 THEN (' ('::text || p.dup_new) || ')'::text
            ELSE ''::text
        END) ||
        CASE
            WHEN p.mistake THEN ' (entered by mistake)'::text
            ELSE ''::text
        END) || '.jpg'::text AS file_name,
    p.sheet_number,
    p.table_no,
    p.kind,
    p.what,
    p.note,
    p.at,
    p.by_name,
    p.mistake,
    p.department,
    p.lat,
    p.lng,
    p.gps_accuracy,
    p.shot_at,
    p.loadout_id,
    p.archive_batch,
    p.file_removed_at IS NULL AS in_cloud,
    p.bytes,
    ((p.base ||
        CASE
            WHEN p.dup > 1 THEN (' ('::text || p.dup) || ')'::text
            ELSE ''::text
        END) ||
        CASE
            WHEN p.mistake THEN ' (entered by mistake)'::text
            ELSE ''::text
        END) || '.jpg'::text AS old_file_name
   FROM ph4 p
UNION ALL
 SELECT 'doc'::text AS source,
    d.id,
    d.job_id,
    d.project_id,
    d.job_name,
    d.is_test,
    'deliveries'::text AS bucket,
    d.storage_path,
    d.folder,
    ((d.base_new ||
        CASE
            WHEN d.dup_new > 1 THEN (' ('::text || d.dup_new) || ')'::text
            ELSE ''::text
        END) || '.'::text) || d.ext AS file_name,
    NULL::integer AS sheet_number,
    NULL::integer AS table_no,
    d.kind,
        CASE d.kind
            WHEN 'ticket'::text THEN 'Delivery ticket'::text
            WHEN 'signature'::text THEN 'Customer signature'::text
            ELSE 'Site file'::text
        END AS what,
        CASE
            WHEN d.kind = 'site_file'::text THEN d.file_name
            ELSE NULL::text
        END AS note,
    d.at,
    d.by_name,
    false AS mistake,
    'delivery'::text AS department,
    NULL::double precision AS lat,
    NULL::double precision AS lng,
    NULL::double precision AS gps_accuracy,
    NULL::timestamp with time zone AS shot_at,
    d.loadout_id,
    d.archive_batch,
    d.file_removed_at IS NULL AS in_cloud,
    d.bytes,
    ((d.base ||
        CASE
            WHEN d.dup > 1 THEN (' ('::text || d.dup) || ')'::text
            ELSE ''::text
        END) || '.'::text) || d.ext AS old_file_name
   FROM docs2 d
UNION ALL
 SELECT 'signed'::text AS source,
    l.id,
    l.job_id,
    j.project_id,
    j.name AS job_name,
    l.is_test,
    NULL::text AS bucket,
    NULL::text AS storage_path,
    t.day ||
        CASE
            WHEN t.n > 1 THEN (' ('::text || t.n) || ')'::text
            ELSE ''::text
        END AS folder,
    'Signed ticket.pdf'::text AS file_name,
    NULL::integer AS sheet_number,
    NULL::integer AS table_no,
    'signed_ticket'::text AS kind,
        CASE
            WHEN l.signed_name IS NOT NULL THEN 'Signed by '::text || l.signed_name
            ELSE 'Not signed: '::text || COALESCE(l.no_sign_reason, ''::text)
        END AS what,
    l.customer_note AS note,
    l.completed_at AS at,
    l.completed_by_name AS by_name,
    false AS mistake,
    'delivery'::text AS department,
    l.complete_lat AS lat,
    l.complete_lng AS lng,
    l.complete_accuracy AS gps_accuracy,
    l.signed_at AS shot_at,
    l.id AS loadout_id,
    ( SELECT min(d.archive_batch) AS min
           FROM delivery_docs d
          WHERE d.loadout_id = l.id AND d.archive_batch IS NOT NULL) AS archive_batch,
    NOT (EXISTS ( SELECT 1
           FROM delivery_docs d
          WHERE d.loadout_id = l.id AND d.file_removed_at IS NOT NULL)) AS in_cloud,
    NULL::bigint AS bytes,
    'Signed ticket.pdf'::text AS old_file_name
   FROM loadouts l
     JOIN jobs j ON j.id = l.job_id
     JOIN trips t ON t.loadout_id = l.id
  WHERE l.completed_at IS NOT NULL AND l.voided_at IS NULL AND l.kind <> 'shipping'::text;


-- ---------------------------------------------------------------------
-- 6. QC n of m: for Job status, the office's job and item pages, the TV
-- ---------------------------------------------------------------------
-- null while the switch is off, or when no sheet on the job goes through Assembly / QC.
-- passed counts the pieces counted by hand before QC switched on; back is the pieces
-- whose last check sent them back, and is 0 when p_back is false: a sales look-up login
-- sees how far QC has got, never that something was wrong (like issues on Job status).
drop function if exists qc_progress(uuid);      -- an earlier draft of this file had it with one argument; the two can't stand together
create or replace function qc_progress(p_job uuid, p_back boolean default true) returns jsonb
language sql stable security definer set search_path = public as $$
  with s as (
    select s.sheet_number, s.qty, coalesce(s.spec_hash, '') as spec_key
      from sheets s join work_orders w on w.id = s.work_order_id and w.is_current and w.job_id = p_job
     where exists (select 1 from sheet_progress sp where sp.sheet_id = s.id and sp.department = 'assembly_qc')
  ), q as (
    select s.sheet_number, s.qty,
           least(s.qty, coalesce((select b.counted from qc_baseline b where b.job_id = p_job and b.sheet_number = s.sheet_number and b.spec_key = s.spec_key), 0)
                        + (select count(*) from qc_checks c where c.job_id = p_job and c.sheet_number = s.sheet_number
                             and coalesce(c.spec_hash, '') = s.spec_key and c.result = 'pass' and c.voided_at is null))::int as passed,
           (select count(*) from (select distinct on (c.piece) c.result from qc_checks c
                                   where c.job_id = p_job and c.sheet_number = s.sheet_number and coalesce(c.spec_hash, '') = s.spec_key
                                     and c.voided_at is null order by c.piece, c.checked_at desc) l
             where l.result = 'fail')::int as back
      from s
  )
  select case when not qc_on() or count(*) = 0 then null
    else jsonb_build_object('passed', sum(passed)::int, 'of', sum(qty)::int, 'back', case when p_back then sum(back)::int else 0 end,
           'sheets', jsonb_agg(jsonb_build_object('n', sheet_number, 'passed', passed, 'of', qty,
                                                  'back', case when p_back then back else 0 end) order by sheet_number)) end
    from q;
$$;
revoke all on function qc_progress(uuid, boolean) from public, anon, authenticated;

-- One job, as status.html and the office draw it (from job_items.sql), with 'qc' added at the end.
CREATE OR REPLACE FUNCTION public.job_status_json(p_job uuid, p_look boolean)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO 'public'
AS $function$
  with j as (select * from jobs where id = p_job),
  sp as (
    select p.department, p.qty_required, p.qty_done, p.completed_at
      from sheets s
      join work_orders w on w.id = s.work_order_id and w.is_current and w.job_id = p_job
      join sheet_progress p on p.sheet_id = s.id
  ),
  d as (
    select sp.department as key, min(dp.name) as name, min(dp.sort_order) as sort_order,
           sum(sp.qty_required)::int as total, sum(sp.qty_done)::int as done, max(sp.completed_at) as last_done
      from sp join departments dp on dp.key = sp.department
     group by sp.department
  ),
  allp as (
    select s.sheet_number || ':' || g as piece
      from sheets s join work_orders w on w.id = s.work_order_id and w.is_current and w.job_id = p_job
     cross join generate_series(1, greatest(coalesce(s.qty, 0), 0)) g
  ),
  carried as (    -- every piece a finished trip took: its own list if it went part-way, a rest's owed list, or all of it
    select x as piece, t.completed_at as done_at, trip_kind_name(t.kind) as kind
      from v_deliveries t
     cross join lateral unnest(case when t.part is not null then array(select jsonb_array_elements_text(t.part -> 'went_pieces'))
                                    when t.owed is not null then t.owed
                                    else array(select piece from allp) end) x
     where t.job_id = p_job and t.completed_at is not null
  ),
  rd as (
    select r.department, sum(r.ready)::int as ready, bool_or(r.held_for_handoff) as held,
           (select coalesce(jsonb_agg(distinct coalesce(x.name, w)), '[]'::jsonb)
              from v_ready_to_work r2 cross join unnest(r2.waiting_on) w left join departments x on x.key = w
             where r2.job_id = p_job and r2.department = r.department) as waiting
      from v_ready_to_work r where r.job_id = p_job group by r.department
  )
  select jsonb_build_object(
    'job_id', j.id, 'proj', j.project_id, 'name', j.name, 'phase', j.phase,
    'delivery', j.delivery_date, 'handed_off', j.handed_off, 'active', j.is_active, 'test', j.is_test,
    'departments', coalesce((
      select jsonb_agg(jsonb_build_object(
               'key', d.key, 'name', d.name, 'total', d.total, 'done', d.done,
               'done_on', case when d.done >= d.total then (d.last_done at time zone 'America/Indiana/Indianapolis')::date end,
               'ready', coalesce(rd.ready, 0), 'waiting', coalesce(rd.waiting, '[]'::jsonb), 'held', coalesce(rd.held, false),
               'finish_by', case when not p_look then (select j.delivery_date - n.days from v_finish_by_days n where n.department = d.key) end)
             order by d.sort_order, d.key)
        from d left join rd on rd.department = d.key), '[]'::jsonb),
    'arrow', coalesce((
      select jsonb_agg(jsonb_build_object('sheets', o.sheet_numbers, 'waiting', o.waiting,
               'since', coalesce((o.gone_at at time zone 'America/Indiana/Indianapolis')::date, o.sent_on), 'days_out', o.days_out)
             order by o.sent_on)
        from v_outside_jobs o where o.job_id = p_job and not coalesce(o.voided, false) and o.returned_on is null), '[]'::jsonb),
    'trips', coalesce((
      select jsonb_agg(jsonb_build_object(
               'kind', trip_kind_name(t.kind),
               'day', (t.scheduled_for at time zone 'America/Indiana/Indianapolis')::date,
               'time', case when t.kind = 'delivery' then lower(to_char(t.scheduled_for at time zone 'America/Indiana/Indianapolis', 'FMHH12:MI am')) end,
               'ready', t.ready_at is not null and t.completed_at is null,
               'done_on', (t.completed_at at time zone 'America/Indiana/Indianapolis')::date,
               'went', case when t.completed_at is null then null
                            when t.part is not null then (t.part->>'went')::int
                            when t.rest is not null then (t.rest->>'count')::int
                            else t.pieces_total end,
               'of', t.pieces_total)
             order by coalesce(t.completed_at, t.scheduled_for, t.ready_at))
        from v_deliveries t where t.job_id = p_job), '[]'::jsonb),
    'sheets', coalesce((
      select jsonb_agg(jsonb_build_object('n', s.sheet_number, 'code', s.item_code, 'qty', s.qty, 'page', s.png_path,
               'p', coalesce((select jsonb_object_agg(p.department, jsonb_build_object('done', p.qty_done, 'of', p.qty_required))
                                from sheet_progress p where p.sheet_id = s.id), '{}'::jsonb),
               'arrow', (select jsonb_build_object('po', case when a.po_number is not null then 'AR-' || a.po_number end,
                                  'waiting', o.waiting, 'back', o.returned_on,
                                  'since', coalesce((o.gone_at at time zone 'America/Indiana/Indianapolis')::date, o.sent_on))
                           from outside_jobs o left join arrow_pos a on a.id = o.po_id
                          where o.job_id = p_job and o.voided_at is null and s.sheet_number = any(o.sheet_numbers)
                          order by (o.returned_on is null) desc, o.sent_on desc limit 1),
               'went', (select count(distinct c.piece)::int from carried c where split_part(c.piece, ':', 1) = s.sheet_number::text),
               'went_on', (select (max(c.done_at) at time zone 'America/Indiana/Indianapolis')::date from carried c
                            where split_part(c.piece, ':', 1) = s.sheet_number::text),
               'went_kind', (select c.kind from carried c where split_part(c.piece, ':', 1) = s.sheet_number::text order by c.done_at desc limit 1),
               'issue', case when not p_look then
                          (select jsonb_build_object('open', count(*) over (), 'dept', coalesce(x.name, pr.department),
                                    'text', left(pr.body, 160), 'stopped', pr.work_stopped,
                                    'at', (pr.raised_at at time zone 'America/Indiana/Indianapolis')::date)
                             from problems pr left join departments x on x.key = pr.department
                            where pr.job_id = p_job and pr.sheet_number = s.sheet_number and pr.status = 'open'
                            order by pr.raised_at desc limit 1) end)
             order by s.sheet_number)
        from sheets s join work_orders w on w.id = s.work_order_id and w.is_current and w.job_id = p_job), '[]'::jsonb)
  ) || jsonb_build_object('qc', qc_progress(p_job, not p_look))       -- qc_floor.sql (13 Dec): QC n of m while QC is on; a look-up login gets no sent-back count
  from j;
$function$;
revoke all on function job_status_json(uuid, boolean) from public, anon, authenticated;

-- The floor TV's snapshot (from which_database.sql), with 'qc' added for Coming up while QC is on.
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
               'measure', case when d.key in ('metal', 'full_custom', 'metal_paint') then 'pieces' else 'sqft' end,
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
-- 7. The QC record: what the office's PDF holds, and its filing
-- ---------------------------------------------------------------------
create table if not exists qc_record_files (
  job_id         uuid not null references jobs(id),
  rev            int  not null check (rev >= 1),
  fingerprint    text not null,                 -- the checks it holds; a change makes the next revision
  file_name      text not null,                 -- QC record.pdf, QC record r2.pdf, …
  made_at        timestamptz not null default now(),
  onedrive_bytes bigint, onedrive_at timestamptz,
  backup_bytes   bigint, backup_at   timestamptz,
  primary key (job_id, rev)
);
alter table qc_record_files enable row level security;
drop policy if exists read_qc_record_files on qc_record_files;
create policy read_qc_record_files on qc_record_files for select to authenticated using (office_ok());
drop policy if exists profile_first on qc_record_files;
create policy profile_first on qc_record_files as restrictive for select to authenticated using ((select has_profile()));
revoke insert, update, delete, truncate on qc_record_files from anon, authenticated;
revoke all on qc_record_files from anon;
grant select on qc_record_files to authenticated;

-- The checks a job's record holds: on each current sheet's drawing, not entered by mistake.
create or replace function qc_record_checks(p_job uuid) returns setof qc_checks
language sql stable security definer set search_path = public as $$
  select c.* from qc_checks c
    join sheets s on s.sheet_number = c.sheet_number and coalesce(s.spec_hash, '') = coalesce(c.spec_hash, '')
    join work_orders w on w.id = s.work_order_id and w.is_current and w.job_id = c.job_id
   where c.job_id = p_job and c.voided_at is null;
$$;
revoke all on function qc_record_checks(uuid) from public, anon, authenticated;

create or replace function qc_record_fingerprint(p_job uuid) returns text
language sql stable security definer set search_path = public as $$
  select md5(coalesce((select string_agg(id::text, ',' order by id) from qc_record_checks(p_job)), '')
             || '|' || coalesce((select string_agg(sheet_number || ':' || spec_key || ':' || counted, ',' order by sheet_number, spec_key)
                                   from qc_baseline where job_id = p_job), ''));
$$;
revoke all on function qc_record_fingerprint(uuid) from public, anon, authenticated;

-- Everything the office's QC record PDF shows for one job. No work order text: item codes,
-- pieces, times, names, signatures, and what the QC person wrote on a send-back.
create or replace function qc_record_data(p_job uuid) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare v_job jobs; v_prog jsonb; v_lines jsonb; v_sigs jsonb;
begin
  if not office_ok() then raise exception 'Only the office can open a QC record.' using errcode = 'insufficient_privilege'; end if;
  select * into v_job from jobs where id = p_job;
  if v_job.id is null then raise exception 'That job isn''t in the system.'; end if;
  select coalesce(jsonb_agg(x.line order by x.sheet, x.piece, x.at, x.ord), '[]'::jsonb) into v_lines from (
    select c.sheet_number as sheet, c.piece, c.checked_at as at, case when c.result = 'fail' then 0 else 1 end as ord,
           jsonb_build_object('sheet', c.sheet_number, 'item', s.item_code, 'piece', c.piece, 'of', s.qty,
                              'kind', case when c.result = 'pass' then 'pass' else 'back' end,
                              'at', c.checked_at, 'by', c.checked_by_name, 'recheck', c.recheck_of is not null,
                              'sig', case when c.result = 'pass' then qc_sig_for(c.checked_by, c.checked_at) end,
                              'sections', case when c.result = 'fail' then (select coalesce(jsonb_agg(e order by (e ->> 'n')::int), '[]'::jsonb)
                                                                             from jsonb_array_elements(c.sections) e where not (e ->> 'ok')::boolean) end,
                              'photos', case when c.result = 'fail' then (select count(*) from photos p where p.defect_id = c.defect_id and p.voided_at is null) end) as line
      from qc_record_checks(p_job) c
      join sheets s on s.sheet_number = c.sheet_number and coalesce(s.spec_hash, '') = coalesce(c.spec_hash, '')
      join work_orders w on w.id = s.work_order_id and w.is_current and w.job_id = c.job_id
    union all
    select b.sheet_number, 0, b.noted_at, 0,
           jsonb_build_object('sheet', b.sheet_number, 'item', s.item_code, 'piece', b.counted, 'of', s.qty, 'kind', 'before', 'at', b.noted_at)
      from qc_baseline b
      join sheets s on s.sheet_number = b.sheet_number and coalesce(s.spec_hash, '') = b.spec_key
      join work_orders w on w.id = s.work_order_id and w.is_current and w.job_id = b.job_id
     where b.job_id = p_job and b.counted > 0) x;
  select coalesce(jsonb_object_agg(g.id, g.png), '{}'::jsonb) into v_sigs
    from qc_signatures g where g.id in (select (l ->> 'sig')::uuid from jsonb_array_elements(v_lines) l where l ->> 'sig' is not null);
  -- the progress whether or not the switch is on (the office can look at a record any time)
  select jsonb_build_object('passed', coalesce(sum(least(s.qty, coalesce(b.counted, 0)
                               + (select count(*) from qc_record_checks(p_job) c where c.sheet_number = s.sheet_number and c.result = 'pass'))), 0)::int,
                            'of', coalesce(sum(s.qty), 0)::int)
    into v_prog
    from sheets s join work_orders w on w.id = s.work_order_id and w.is_current and w.job_id = p_job
    left join qc_baseline b on b.job_id = p_job and b.sheet_number = s.sheet_number and b.spec_key = coalesce(s.spec_hash, '')
   where exists (select 1 from sheet_progress sp where sp.sheet_id = s.id and sp.department = 'assembly_qc');
  return jsonb_build_object('ok', true, 'job_id', v_job.id, 'project_id', v_job.project_id, 'name', v_job.name, 'is_test', v_job.is_test,
    'address', (select address from arrow_po_settings limit 1),
    'passed', (v_prog ->> 'passed')::int, 'of', (v_prog ->> 'of')::int,
    'complete', (v_prog ->> 'of')::int > 0 and (v_prog ->> 'passed')::int >= (v_prog ->> 'of')::int,
    'completed_at', (select max(c.checked_at) from qc_record_checks(p_job) c where c.result = 'pass'),
    'lines', v_lines, 'signatures', v_sigs, 'fingerprint', qc_record_fingerprint(p_job),
    'files', coalesce((select jsonb_agg(jsonb_build_object('rev', f.rev, 'name', f.file_name, 'made_at', f.made_at,
                                                           'onedrive', f.onedrive_bytes is not null, 'backup', f.backup_bytes is not null) order by f.rev)
                         from qc_record_files f where f.job_id = p_job), '[]'::jsonb));
end $$;
revoke all on function qc_record_data(uuid) from public, anon;
grant execute on function qc_record_data(uuid) to authenticated;

-- The records the office's save should file now. A job whose last piece has passed gets
-- QC record.pdf; once a revision is filed somewhere, a change makes the next one
-- (QC record r2.pdf) and the first is kept. Real jobs only, with a check in 120 days.
create or replace function qc_records_to_file() returns jsonb
language plpgsql security definer set search_path = public as $$
declare j record; v_fp text; v_last qc_record_files; v_data jsonb;
begin
  if not office_ok() then raise exception 'Only the office files QC records.' using errcode = 'insufficient_privilege'; end if;
  for j in select distinct c.job_id from qc_checks c join jobs jb on jb.id = c.job_id
            where not jb.is_test and c.checked_at > now() - interval '120 days' loop
    v_data := qc_record_data(j.job_id);
    if not (v_data ->> 'complete')::boolean then continue; end if;
    v_fp := v_data ->> 'fingerprint';
    select * into v_last from qc_record_files where job_id = j.job_id order by rev desc limit 1;
    if v_last.job_id is null then
      insert into qc_record_files (job_id, rev, fingerprint, file_name) values (j.job_id, 1, v_fp, 'QC record.pdf');
    elsif v_last.fingerprint <> v_fp then
      if v_last.onedrive_bytes is null and v_last.backup_bytes is null then
        update qc_record_files set fingerprint = v_fp, made_at = now() where job_id = j.job_id and rev = v_last.rev;
      else
        insert into qc_record_files (job_id, rev, fingerprint, file_name)
        values (j.job_id, v_last.rev + 1, v_fp, format('QC record r%s.pdf', v_last.rev + 1));
      end if;
    end if;
  end loop;
  return coalesce((
    select jsonb_agg(jsonb_build_object('job_id', f.job_id, 'project_id', jb.project_id, 'name', jb.name, 'rev', f.rev,
                                        'file_name', f.file_name, 'fingerprint', f.fingerprint,
                                        'onedrive_bytes', f.onedrive_bytes, 'backup_bytes', f.backup_bytes) order by jb.project_id, f.rev)
      from qc_record_files f join jobs jb on jb.id = f.job_id
     where (f.onedrive_bytes is null or f.backup_bytes is null)
       and f.rev = (select max(g.rev) from qc_record_files g where g.job_id = f.job_id)
       and f.fingerprint = qc_record_fingerprint(f.job_id)), '[]'::jsonb);
end $$;
revoke all on function qc_records_to_file() from public, anon;
grant execute on function qc_records_to_file() to authenticated;

-- After the save wrote a record: [{job_id, rev, place: onedrive|backup, bytes}]
create or replace function qc_record_filed(p jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare x jsonb; n int := 0;
begin
  if not office_ok() then raise exception 'Only the office files QC records.' using errcode = 'insufficient_privilege'; end if;
  if jsonb_typeof(p) is distinct from 'array' then raise exception 'Send a list of filed records.'; end if;
  for x in select * from jsonb_array_elements(p) loop
    if x ->> 'place' not in ('onedrive', 'backup') or coalesce((x ->> 'bytes')::bigint, 0) <= 0 then continue; end if;
    update qc_record_files set
        onedrive_bytes = case when x ->> 'place' = 'onedrive' then (x ->> 'bytes')::bigint else onedrive_bytes end,
        onedrive_at    = case when x ->> 'place' = 'onedrive' then now() else onedrive_at end,
        backup_bytes   = case when x ->> 'place' = 'backup' then (x ->> 'bytes')::bigint else backup_bytes end,
        backup_at      = case when x ->> 'place' = 'backup' then now() else backup_at end
     where job_id = (x ->> 'job_id')::uuid and rev = (x ->> 'rev')::int;
    if found then n := n + 1; end if;
  end loop;
  return jsonb_build_object('ok', true, 'recorded', n);
end $$;
revoke all on function qc_record_filed(jsonb) from public, anon;
grant execute on function qc_record_filed(jsonb) to authenticated;


-- ---------------------------------------------------------------------
-- 8. The check
-- ---------------------------------------------------------------------
create or replace function check_qc_floor()
returns table(step int, check_name text, result text, if_it_failed text)
language plpgsql set search_path = public as $$
declare
  res jsonb := '[]'::jsonb;
  mgr uuid := '00000000-0000-4000-8000-00000000c701';
  qc  uuid := '00000000-0000-4000-8000-00000000c702';
  fin uuid := '00000000-0000-4000-8000-00000000c703';
  sal uuid := '00000000-0000-4000-8000-00000000c704';
  v_job uuid; v_wo uuid; v_wo2 uuid; s1 uuid; s2 uuid; v_pid text := 'PROJ-99970'; v_tvkey text := 'check-qc-floor-tv-key';
  p1 uuid := '00000000-0000-4000-8000-0000000c7001'; p2 uuid := '00000000-0000-4000-8000-0000000c7002';
  p3 uuid := '00000000-0000-4000-8000-0000000c7003'; p4 uuid := '00000000-0000-4000-8000-0000000c7004';
  p5 uuid := '00000000-0000-4000-8000-0000000c7005';
  png text := 'data:image/png;base64,' || repeat('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg', 2);
  r jsonb; r2 jsonb; ok boolean; msg text; n int; n2 int; v_sig1 uuid; v_sig2 uuid; v_was boolean; v_type uuid;
  v_back_office int; v_back_sales int;
  whole jsonb := '[{"n":0,"ok":true}]';
begin
  -- ---- 1: the four tables: rules on, the profile rule, nobody writes them directly ----------------------
  select count(*) into n from information_schema.role_table_grants
   where table_schema = 'public' and table_name in ('qc_switch', 'qc_baseline', 'qc_signatures', 'qc_record_files')
     and grantee in ('anon', 'authenticated') and privilege_type in ('INSERT', 'UPDATE', 'DELETE', 'TRUNCATE');
  select count(*) into n2 from pg_class c where c.relname in ('qc_switch', 'qc_baseline', 'qc_signatures', 'qc_record_files')
     and c.relnamespace = 'public'::regnamespace and c.relrowsecurity
     and exists (select 1 from pg_policies p where p.schemaname = 'public' and p.tablename = c.relname and p.policyname = 'profile_first');
  res := res || check_row(1, 'QC''s four new tables have their security rules on, the has-a-profile rule, and no login writes them except through the functions',
                          n = 0 and n2 = 4, format('%s write grants found; %s of 4 tables with their rules. Run qc_floor.sql again.', n, n2));

  -- ---- 2: who runs what ---------------------------------------------------------------------------------
  select count(*) into n from information_schema.routine_privileges
   where routine_schema = 'public' and grantee in ('anon', 'PUBLIC')
     and routine_name in ('qc_on', 'qc_switch', 'qc_tablet', 'qc_signature_save', 'qc_record_data', 'qc_records_to_file', 'qc_record_filed',
                          'qc_progress', 'qc_sig_for', 'qc_baseline_take', 'qc_check_photo', 'qc_record_checks', 'qc_record_fingerprint');
  select n + count(*) into n from information_schema.routine_privileges
   where routine_schema = 'public' and grantee = 'authenticated'
     and routine_name in ('qc_switch', 'qc_progress', 'qc_sig_for', 'qc_baseline_take', 'qc_check_photo', 'qc_record_checks', 'qc_record_fingerprint');
  res := res || check_row(2, 'QC''s new functions need a login; the switch is the SQL Editor''s alone and the helpers run only inside the others', n = 0,
                          format('%s grants too many. Run qc_floor.sql again.', n));

  v_was := qc_on();
  begin    -- everything below is undone at the end
    update qc_switch set is_on = true where id;
    insert into auth.users (id, email) values (mgr, 'check-qcf-mgr@example.com'), (qc, 'check-qcf-sup@example.com'),
      (fin, 'check-qcf-fin@example.com'), (sal, 'check-qcf-sales@example.com');
    insert into profiles (id, full_name, role, departments) values (mgr, 'QC floor check (manager)', 'manager', '{}'),
      (qc, 'QC floor check', 'supervisor', '{assembly_qc}'), (fin, 'QC floor check (Finishing)', 'supervisor', '{finishing}');
    insert into profiles (id, full_name, role, departments, look_up) values (sal, 'QC floor check (sales)', 'supervisor', '{}', true);
    select id into v_type from defect_types where department = 'assembly_qc' and label = 'Failed QC' and active;
    if v_type is null then insert into defect_types (department, label, active) values ('assembly_qc', 'Failed QC', true); end if;
    insert into jobs (monday_item_id, project_id, name, is_active, phase, delivery_date, handed_off)
      values (-999970, v_pid, 'QC floor check - undone automatically', true, 'In Production', local_today() + 3, true) returning id into v_job;
    insert into work_orders (job_id, version, is_current) values (v_job, 1, true) returning id into v_wo;
    insert into sheets (work_order_id, sheet_number, item_code, qty, spec_hash) values (v_wo, 1, 'CT-01', 2, 'hash-a') returning id into s1;
    insert into sheets (work_order_id, sheet_number, item_code, qty, spec_hash) values (v_wo, 2, 'CT-02', 3, 'hash-b') returning id into s2;
    insert into sheet_progress (sheet_id, department, qty_required, qty_done) values (s1, 'assembly_qc', 2, 0), (s2, 'assembly_qc', 3, 2);
    insert into storage.objects (bucket_id, name, metadata) values
      ('photos', v_pid || '/' || p1 || '.jpg', '{"size": 1001}'), ('photos', v_pid || '/' || p2 || '.jpg', '{"size": 1002}'),
      ('photos', v_pid || '/' || p3 || '.jpg', '{"size": 1003}'), ('photos', v_pid || '/' || p4 || '.jpg', '{"size": 1004}'),
      ('photos', v_pid || '/' || p5 || '.jpg', '{"size": 1005}');

    -- ---- 3: the switch: the SQL Editor's alone (its own guard, even with the grant line 2 checks given
    --         back for a moment); turning it on notes a count made by hand --------------------------------
    execute 'grant execute on function qc_switch(boolean) to authenticated';
    perform set_config('request.jwt.claims', json_build_object('sub', mgr, 'role', 'authenticated')::text, true);
    begin execute 'set local role authenticated';
      begin perform qc_switch(true); msg := 'a manager''s login switched QC'; exception when insufficient_privilege then msg := null; end;
      execute 'reset role';
    exception when others then execute 'reset role'; msg := 'Error: ' || sqlerrm; end;
    execute 'revoke execute on function qc_switch(boolean) from authenticated';
    perform set_config('request.jwt.claims', '', true);
    perform qc_switch(true);
    ok := msg is null and qc_on()
          and (select counted from qc_baseline where job_id = v_job and sheet_number = 2 and spec_key = 'hash-b') = 2
          and not exists (select 1 from qc_baseline where job_id = v_job and sheet_number = 1);
    res := res || check_row(3, 'QC is switched on and off in the SQL Editor only; switching on notes sheet 2''s 2 of 3 counted by hand', ok,
                            coalesce(msg, format('on: %s; noted: %s', qc_on(), (select string_agg(sheet_number || '=' || counted, ', ') from qc_baseline where job_id = v_job))));

    -- ---- 4: signatures: drawn once by an Assembly / QC login, private, drawn again keeps the old -------
    perform set_config('request.jwt.claims', json_build_object('sub', qc, 'role', 'authenticated')::text, true);
    begin execute 'set local role authenticated';
      msg := '';
      r := qc_signature_save('00000000-0000-4000-8000-0000000c7101', png);
      r2 := qc_signature_save('00000000-0000-4000-8000-0000000c7101', png);
      begin perform qc_signature_save(gen_random_uuid(), 'data:image/png;base64,not a picture!!'); msg := msg || 'a broken picture was kept; ';
      exception when others then null; end;
      select count(*) into n from qc_signatures where user_id = qc;
      execute 'reset role';
      update qc_signatures set saved_at = saved_at - interval '2 hours' where user_id = qc;   -- one transaction shares one clock: drawn before the pass below
      perform set_config('request.jwt.claims', json_build_object('sub', fin, 'role', 'authenticated')::text, true);
      execute 'set local role authenticated';
      begin perform qc_signature_save(gen_random_uuid(), png); msg := msg || 'Finishing kept a QC signature; ';
      exception when insufficient_privilege then null; end;
      if exists (select 1 from qc_signatures where user_id = qc) then msg := msg || 'Finishing reads Assembly / QC''s signature; '; end if;
      execute 'reset role';
      perform set_config('request.jwt.claims', json_build_object('sub', sal, 'role', 'authenticated')::text, true);
      execute 'set local role authenticated';
      if exists (select 1 from qc_signatures where user_id = qc) then msg := msg || 'a sales login reads it; '; end if;
      execute 'reset role';
      perform set_config('request.jwt.claims', json_build_object('sub', mgr, 'role', 'authenticated')::text, true);
      execute 'set local role authenticated';
      if not exists (select 1 from qc_signatures where user_id = qc) then msg := msg || 'the office can''t read it; '; end if;
      execute 'reset role';
      ok := msg = '' and n = 1 and (r ->> 'ok')::boolean and (r2 ->> 'already')::boolean;
      msg := nullif(msg, '');
    exception when others then execute 'reset role'; ok := false; msg := 'Error: ' || sqlerrm; end;
    res := res || check_row(4, 'An Assembly / QC login keeps its signature once (a resend saves nothing new; a broken picture is refused); Finishing can''t keep one, and only the person and the office read it', ok, msg);

    -- ---- 5: a pass: the count, the finished photo as a QC photo of the sheet, filed as QC 1.jpg ---------
    perform set_config('request.jwt.claims', json_build_object('sub', qc, 'role', 'authenticated')::text, true);
    begin execute 'set local role authenticated';
      r := qc_record('00000000-0000-4000-8000-0000000c7201', v_job, 1, 1, whole, p1, null);
      execute 'reset role';
      update qc_checks set checked_at = checked_at - interval '1 hour' where client_id = '00000000-0000-4000-8000-0000000c7201';
      ok := r ->> 'result' = 'pass'
            and exists (select 1 from photos where client_id = p1 and kind = 'qc' and sheet_number = 1 and department = 'assembly_qc' and bytes = 1001 and voided_at is null)
            and exists (select 1 from v_filing where source = 'photo' and storage_path = v_pid || '/' || p1 || '.jpg' and folder = 'CT-01' and file_name = 'QC 1.jpg')
            and (select qty_done from sheet_progress where sheet_id = s1) = 1;
      msg := format('%s; filed as %s', r, (select folder || '/' || file_name from v_filing where storage_path = v_pid || '/' || p1 || '.jpg'));
    exception when others then execute 'reset role'; ok := false; msg := 'Error: ' || sqlerrm; end;
    res := res || check_row(5, 'Passing a piece sets the count and makes its finished photo a QC photo of the sheet, filed in Photos as CT-01/QC 1.jpg', ok, msg);

    -- ---- 6: signatures are never files; a line keeps the signature it was passed with --------------------
    v_sig1 := (select id from qc_signatures where user_id = qc);
    perform set_config('request.jwt.claims', json_build_object('sub', qc, 'role', 'authenticated')::text, true);
    begin execute 'set local role authenticated';
      perform qc_signature_save('00000000-0000-4000-8000-0000000c7102', png || 'AA');
      execute 'reset role';
      v_sig2 := (select id from qc_signatures where user_id = qc and replaced_at is null);
      ok := v_sig2 is distinct from v_sig1
            and (select replaced_at from qc_signatures where id = v_sig1) is not null
            and qc_sig_for(qc, (select checked_at from qc_checks where client_id = '00000000-0000-4000-8000-0000000c7201')) = v_sig1
            and qc_sig_for(qc, now() + interval '1 minute') = v_sig2
            and not exists (select 1 from information_schema.columns where table_schema = 'public' and table_name = 'qc_signatures'
                              and column_name like '%path%')
            and not exists (select 1 from off_due_files() f where f.path like '%' || v_sig1 || '%');
      msg := format('first %s, second %s', v_sig1, v_sig2);
    exception when others then execute 'reset role'; ok := false; msg := 'Error: ' || sqlerrm; end;
    res := res || check_row(6, 'Signatures live in the database, not in storage, so the two-day rule can''t take one; drawn again, the earlier line keeps the earlier signature', ok, msg);

    -- ---- 7: counted by hand before QC: QC covers the piece still to go, and the sheet completes ---------
    perform set_config('request.jwt.claims', json_build_object('sub', qc, 'role', 'authenticated')::text, true);
    begin execute 'set local role authenticated';
      r := qc_job(v_job);
      r2 := qc_record('00000000-0000-4000-8000-0000000c7202', v_job, 2, 3, whole, p2, null);
      execute 'reset role';
      ok := (r ->> 'on')::boolean and (r #>> '{sheets,1,before}')::int = 2 and (r #>> '{sheets,0,before}')::int = 0
            and (select qty_done from sheet_progress where sheet_id = s2) = 3;
      msg := format('view %s; pass %s; count %s', left(r::text, 200), r2, (select qty_done from sheet_progress where sheet_id = s2));
    exception when others then execute 'reset role'; ok := false; msg := 'Error: ' || sqlerrm; end;
    res := res || check_row(7, 'Sheet 2, 2 of 3 counted by hand before QC: the tablet sees 2 counted before, and passing piece 3 completes it (3 of 3)', ok, msg);

    -- ---- 8: QC n of m on Job status and the office (job_lookup), only while QC is on ---------------------
    begin
      perform set_config('request.jwt.claims', json_build_object('sub', sal, 'role', 'authenticated')::text, true);
      execute 'set local role authenticated';
      r := job_lookup(v_pid);
      execute 'reset role';
      update qc_switch set is_on = false where id;
      perform set_config('request.jwt.claims', json_build_object('sub', mgr, 'role', 'authenticated')::text, true);
      execute 'set local role authenticated';
      r2 := job_lookup(v_pid);
      execute 'reset role';
      update qc_switch set is_on = true where id;
      ok := (r #>> '{jobs,0,qc,passed}')::int = 4 and (r #>> '{jobs,0,qc,of}')::int = 5
            and (r #>> '{jobs,0,qc,sheets,0,passed}')::int = 1 and (r #>> '{jobs,0,qc,sheets,1,passed}')::int = 3
            and coalesce(r2 #> '{jobs,0,qc}', 'null'::jsonb) = 'null'::jsonb;
      msg := format('on: %s; off: %s', r #> '{jobs,0,qc}', r2 #> '{jobs,0,qc}');
    exception when others then execute 'reset role'; ok := false; msg := 'Error: ' || sqlerrm; end;
    res := res || check_row(8, 'Job status and the office''s job page show QC 4 of 5 (sheet 1: 1 of 2, sheet 2: 3 of 3) while QC is on, and nothing while it''s off', ok, msg);

    -- ---- 9: the floor TV's Coming up: QC n of m while on, nothing while off -----------------------------
    begin
      insert into app_settings (key, value, updated_by_name, updated_at) values ('secret_tv_key_hash', to_jsonb(encode(sha256(convert_to(v_tvkey, 'UTF8')), 'hex')), 'check', now())
      on conflict (key) do update set value = excluded.value;
      update jobs set delivery_date = local_today() where id = v_job;                 -- first on Coming up: nobody else today
      update jobs set delivery_date = local_today() + 1 where is_active and id <> v_job and delivery_date = local_today();
      execute 'set local role anon';
      r := tv_snapshot(v_tvkey);
      execute 'reset role';
      update qc_switch set is_on = false where id;
      execute 'set local role anon';
      r2 := tv_snapshot(v_tvkey);
      execute 'reset role';
      update qc_switch set is_on = true where id;
      ok := (r #>> array['qc', v_pid, 'passed'])::int = 4 and (r #>> array['qc', v_pid, 'of'])::int = 5 and r2 -> 'qc' is null
            and exists (select 1 from jsonb_array_elements(r -> 'coming') c where c ->> 'project_id' = v_pid);
      msg := format('on: %s; off: %s', r -> 'qc', r2 -> 'qc');
    exception when others then execute 'reset role'; ok := false; msg := 'Error: ' || sqlerrm; end;
    res := res || check_row(9, 'The floor TV''s Coming up gets QC 4 of 5 for the job while QC is on, and nothing while it''s off', ok, msg);

    -- ---- 10: the QC record: the office only; a send-back's line; the re-check; signatures; complete -------
    begin
      perform set_config('request.jwt.claims', json_build_object('sub', qc, 'role', 'authenticated')::text, true);
      execute 'set local role authenticated';
      perform qc_record('00000000-0000-4000-8000-0000000c7203', v_job, 1, 2, '[{"n":0,"ok":false,"note":"edge chipped"}]', null, jsonb_build_array(p3));
      msg := '';
      begin perform qc_record_data(v_job); msg := msg || 'a supervisor opened the record; '; exception when insufficient_privilege then null; end;
      begin perform qc_records_to_file(); msg := msg || 'a supervisor filed records; '; exception when insufficient_privilege then null; end;
      execute 'reset role';
      perform set_config('request.jwt.claims', json_build_object('sub', sal, 'role', 'authenticated')::text, true);   -- for line 13: piece 2 is sent back now
      execute 'set local role authenticated';
      r := job_lookup(v_pid);
      v_back_sales := (r #>> '{jobs,0,qc,back}')::int + (r #>> '{jobs,0,qc,sheets,0,back}')::int;
      execute 'reset role';
      perform set_config('request.jwt.claims', json_build_object('sub', mgr, 'role', 'authenticated')::text, true);
      execute 'set local role authenticated';
      r := job_lookup(v_pid);
      v_back_office := (r #>> '{jobs,0,qc,back}')::int;
      r := qc_record_data(v_job);
      execute 'reset role';
      perform set_config('request.jwt.claims', json_build_object('sub', qc, 'role', 'authenticated')::text, true);
      execute 'set local role authenticated';
      perform qc_record('00000000-0000-4000-8000-0000000c7204', v_job, 1, 2, whole, p4, null);
      execute 'reset role';
      perform set_config('request.jwt.claims', json_build_object('sub', mgr, 'role', 'authenticated')::text, true);
      execute 'set local role authenticated';
      r2 := qc_record_data(v_job);
      execute 'reset role';
      ok := msg = '' and not (r ->> 'complete')::boolean and (r2 ->> 'complete')::boolean
            and (r2 ->> 'passed')::int = 5 and (r2 ->> 'of')::int = 5
            and jsonb_array_length(r2 -> 'lines') = 5                                       -- 1.1, 1.2 back, 1.2 re-check, 2 before, 2.3
            and r2 #>> '{lines,1,kind}' = 'back' and r2 #>> '{lines,1,sections,0,note}' = 'edge chipped' and (r2 #>> '{lines,1,photos}')::int = 1
            and (r2 #>> '{lines,2,recheck}')::boolean and r2 #>> '{lines,3,kind}' = 'before' and (r2 #>> '{lines,3,piece}')::int = 2
            and r2 #>> array['signatures', r2 #>> '{lines,0,sig}'] = png
            and r2 #>> array['signatures', r2 #>> '{lines,2,sig}'] = png || 'AA';
      msg := coalesce(nullif(msg, ''), left(r2::text, 400));
    exception when others then execute 'reset role'; ok := false; msg := 'Error: ' || sqlerrm; end;
    res := res || check_row(10, 'Only the office opens the QC record; it has every piece''s line with its signature, the send-back with its words and photo count, the re-check, the 2 counted before QC, and says complete once the last piece passes', ok, msg);

    -- ---- 11: filing: QC record.pdf once; filed in both places it isn't asked for again; a change makes r2 -
    begin
      perform set_config('request.jwt.claims', json_build_object('sub', mgr, 'role', 'authenticated')::text, true);
      execute 'set local role authenticated';
      r := qc_records_to_file();
      r2 := qc_records_to_file();
      perform qc_record_filed(jsonb_build_array(jsonb_build_object('job_id', v_job, 'rev', 1, 'place', 'onedrive', 'bytes', 5000),
                                                jsonb_build_object('job_id', v_job, 'rev', 1, 'place', 'backup', 'bytes', 5000)));
      select count(*) into n from jsonb_array_elements(qc_records_to_file()) x where (x ->> 'job_id')::uuid = v_job;
      perform qc_void((select id from qc_checks where client_id = '00000000-0000-4000-8000-0000000c7201'), 'check: wrong piece');
      execute 'reset role';
      perform set_config('request.jwt.claims', json_build_object('sub', qc, 'role', 'authenticated')::text, true);
      execute 'set local role authenticated';
      perform qc_record('00000000-0000-4000-8000-0000000c7205', v_job, 1, 1, whole, p5, null);
      execute 'reset role';
      perform set_config('request.jwt.claims', json_build_object('sub', mgr, 'role', 'authenticated')::text, true);
      execute 'set local role authenticated';
      r2 := (select jsonb_agg(x) from jsonb_array_elements(qc_records_to_file()) x where (x ->> 'job_id')::uuid = v_job);
      execute 'reset role';
      ok := (select count(*) from jsonb_array_elements(r) x where (x ->> 'job_id')::uuid = v_job and x ->> 'file_name' = 'QC record.pdf' and (x ->> 'rev')::int = 1) = 1
            and n = 0
            and jsonb_array_length(r2) = 1 and r2 #>> '{0,file_name}' = 'QC record r2.pdf'
            and (select count(*) from qc_record_files where job_id = v_job) = 2
            and (select voided_at from photos where client_id = p1) is not null;
      msg := format('first %s; after filing %s; after the change %s', r, n, r2);
    exception when others then execute 'reset role'; ok := false; msg := 'Error: ' || sqlerrm; end;
    res := res || check_row(11, 'The save is given QC record.pdf once the job''s last piece passes; filed in both places it isn''t given again; a pass marked a mistake and passed again makes QC record r2.pdf, the first kept, and the mistaken pass''s photo marked too', ok, msg);

    -- ---- 12: a change order: the changed sheet starts QC again, everywhere --------------------------------
    begin
      update work_orders set is_current = false where id = v_wo;
      insert into work_orders (job_id, version, is_current) values (v_job, 2, true) returning id into v_wo2;
      insert into sheets (work_order_id, sheet_number, item_code, qty, spec_hash) values (v_wo2, 1, 'CT-01', 2, 'hash-a2') returning id into s1;
      insert into sheets (work_order_id, sheet_number, item_code, qty, spec_hash) values (v_wo2, 2, 'CT-02', 3, 'hash-b') returning id into s2;
      insert into sheet_progress (sheet_id, department, qty_required, qty_done) values (s1, 'assembly_qc', 2, 0), (s2, 'assembly_qc', 3, 3);
      perform set_config('request.jwt.claims', json_build_object('sub', mgr, 'role', 'authenticated')::text, true);
      execute 'set local role authenticated';
      r := job_lookup(v_pid);
      r2 := qc_record_data(v_job);
      execute 'reset role';
      ok := (r #>> '{jobs,0,qc,sheets,0,passed}')::int = 0 and (r #>> '{jobs,0,qc,sheets,1,passed}')::int = 3
            and not (r2 ->> 'complete')::boolean and (select count(*) from qc_checks where job_id = v_job) = 5;
      msg := format('%s; complete %s', r #> '{jobs,0,qc}', r2 ->> 'complete');
    exception when others then execute 'reset role'; ok := false; msg := 'Error: ' || sqlerrm; end;
    res := res || check_row(12, 'After a change order that changes sheet 1''s drawing, sheet 1 shows QC 0 of 2 again and the record isn''t complete; sheet 2 keeps its QC; every check is kept', ok, msg);

    -- ---- 13: a piece sent back: the office sees it on the job, a sales look-up login doesn't -------------
    res := res || check_row(13, 'While a piece is sent back, the office''s job page says 1 sent back and a sales look-up login''s Job status doesn''t',
                            coalesce(v_back_office = 1 and v_back_sales = 0, false), format('office %s, sales %s', v_back_office, v_back_sales));

    raise exception using errcode = 'P0001', message = '__check_qc_floor_undo__';
  exception when others then
    begin execute 'reset role'; exception when others then null; end;
    if sqlerrm <> '__check_qc_floor_undo__' then
      res := res || check_row(99, 'The check ran to the end', false, 'It stopped early: ' || sqlerrm);
    end if;
  end;
  perform set_config('request.jwt.claims', '', true);
  return query select (x->>'step')::int, x->>'name', x->>'result', x->>'msg' from jsonb_array_elements(res) x;
end;
$$;
revoke all on function check_qc_floor() from public, anon, authenticated;

select * from check_qc_floor();
