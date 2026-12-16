-- =====================================================================
-- metal_nest.sql — Dragon nests written by the app (14 Dec 2026)
-- HOW TO USE: paste this whole file into a NEW, empty query in the
-- Supabase SQL Editor and click Run. Run order 71. Safe to run twice.
-- Registers itself: one paste, no need to run install_log.sql after it.
-- The last result is the PASS/FAIL table: every row should say PASS.
--
-- WHAT IT DOES (design: the Metal nesting tab)
-- The Machine files page on the Bend-Tech (Dragon) computer gains a Nest
-- tab. It reads the Dragon part files (.btdp) already in that computer's
-- folder, pools every job's parts by tube, asks what tube there is (the
-- cutoffs he measured, and full sticks), plans which parts go on which
-- stick, and writes Dragon's own nest file (.btnp) into the folder. The
-- planning and the file are the page's (sf-nest.js); this file is what
-- the database keeps and checks:
--   The switch    on for the test database, off for live until
--                 select metal_nest_switch(true);  in the SQL Editor.
--                 While it is off the Nest tab doesn't show and nothing
--                 here can be written.
--   The numbers   metal_settings: the dead zone at the chuck (10.5"),
--                 what comes off every entered length (1"), the shortest
--                 piece worth keeping (28"), the saw's kerf (1/8") and
--                 the largest nest file (8 MB). Managers change them on
--                 the office's Metal page.
--   The tubes     metal_tubes: one row per Dragon Library material, by
--                 its exact name, with the length a full stick comes in.
--                 A row appears by itself the first time a part in that
--                 tube is read; the office fills in the stick length. A
--                 full stick can't be nested until it has one.
--   The parts     metal_parts: one row per job, item and part, as read
--                 from its part file on the Dragon's computer (tube,
--                 length, how many the job needs, plain or not, labelled
--                 or not). v_metal_parts adds the count: cut on the
--                 Dragon, cut by hand, in a nest not yet cut, still owed.
--   Left out      metal_job_out: a job he has left out of nesting stays
--                 out until he puts it back.
--   Nests         metal_runs, metal_run_sticks, metal_stick_parts: every
--                 nest written, stick by stick. A written nest holds its
--                 parts; nothing counts as cut until the stick is marked
--                 cut, with how many came off it (the numbers themselves,
--                 never "one more"). Done with this nest gives back what
--                 wasn't cut. One open nest per tube.
-- Who: the Bend-Tech's own login and managers, through the functions
-- only; managers also read the tables. The Bend-Tech's login reads no
-- table here: metal_board() hands it the job's number, name and delivery
-- date for the parts it holds, and nothing else of a job.
-- The database checks every nest again before it keeps it: the stick rule
-- (0.155" + parts + 0.5" between + the dead zone must fit the entered
-- length less the trim, in whole inches), one tube, a full stick only at
-- the office's length, hand-sawn parts only if plain and only from a tail
-- the Dragon can't use, and never more than is still owed.
-- Nothing is deleted. Replaces nothing. Ends with check_metal_nest().
-- =====================================================================

do $$ begin
  if to_regprocedure('public.sql_file_register(text,numeric,text,text,text[])') is not null then
    perform sql_file_register('metal_nest.sql', 71, 'metal_run_save', 'check_metal_nest', '{}');
  end if;
  if to_regprocedure('public.sql_file_start(text,text[])') is not null then perform sql_file_start('metal_nest.sql', '{}'); end if;
end $$;

do $$ begin
  if to_regprocedure('public.which_database()') is null or to_regprocedure('public.has_profile()') is null
     or to_regprocedure('public.my_machine()') is null or to_regclass('public.machine_files') is null then
    raise exception 'Run the earlier files first (up to dragon_parts.sql). This file builds on them.';
  end if;
end $$;


-- ---------------------------------------------------------------------
-- 1. The switch
-- ---------------------------------------------------------------------
create table if not exists metal_switch (
  id          boolean primary key default true check (id),
  is_on       boolean not null,
  set_by_name text not null,
  set_at      timestamptz not null default now()
);
-- on for test, off for live; a second run never changes a switch Luke has set
insert into metal_switch (id, is_on, set_by_name)
values (true, which_database() = 'test', 'Starting value (on for test, off for live)')
on conflict (id) do nothing;

create or replace function metal_nest_on() returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce((select is_on from metal_switch where id), false);
$$;

-- SQL Editor only:  select metal_nest_switch(true);
create or replace function metal_nest_switch(p_on boolean) returns text
language plpgsql security definer set search_path = public as $$
begin
  update metal_switch set is_on = coalesce(p_on, false), set_by_name = my_name(), set_at = now() where id;
  return case when p_on then 'The Nest tab now shows on the Bend-Tech''s Machine files page, and the office''s Metal page keeps its numbers.'
              else 'The Nest tab is hidden again. Nothing written so far is lost.' end;
end $$;

-- who is asking: the Bend-Tech's own login, a manager, or neither
create or replace function metal_who() returns text
language sql stable security definer set search_path = public as $$
  select case when my_machine() = 'bendtech' then 'machine' when is_manager() then 'manager' end;
$$;
create or replace function metal_gate() returns text
language plpgsql stable security definer set search_path = public as $$
declare v text := metal_who();
begin
  if v is null then raise exception 'Only the Bend-Tech''s login or a manager can do that.' using errcode = 'insufficient_privilege'; end if;
  if not metal_nest_on() then raise exception 'Nesting isn''t switched on yet.'; end if;
  return v;
end $$;
create or replace function metal_by() returns text
language sql stable security definer set search_path = public as $$
  select case when my_machine() = 'bendtech' then 'Bend-Tech (Dragon)' else my_name() end;
$$;


-- ---------------------------------------------------------------------
-- 2. The office's numbers, and the tubes
-- ---------------------------------------------------------------------
create table if not exists metal_settings (
  id            boolean primary key default true check (id),
  dead_zone_in  numeric not null default 10.5   check (dead_zone_in between 10.035 and 30),
  trim_in       numeric not null default 1      check (trim_in between 0 and 6),
  keep_in       numeric not null default 28     check (keep_in between 6 and 120),
  saw_kerf_in   numeric not null default 0.125  check (saw_kerf_in between 0 and 1),
  max_nest_mb   numeric not null default 8      check (max_nest_mb between 1 and 100),
  set_by_name   text not null default 'Starting values (Luke, 14 Dec)',
  set_at        timestamptz not null default now()
);
insert into metal_settings (id) values (true) on conflict (id) do nothing;
-- 16 Dec (Luke): the largest nest file goes up to 100 MB (it was 40). Measured with the app's own nest code: a 100 MB nest
-- takes about 12 s and 1.8 GB of Chrome's memory to build and check; 200 MB took 3.5 GB, near where Chrome stops a tab.
-- A database made before today has the 40 MB rule on the table, so it is put back with the new top; safe to run twice.
alter table metal_settings drop constraint if exists metal_settings_max_nest_mb_check;
alter table metal_settings add constraint metal_settings_max_nest_mb_check check (max_nest_mb between 1 and 100);

-- what the planner and the database both go by, as one object
create or replace function metal_rules() returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object('dead', dead_zone_in, 'trim', trim_in, 'keep', keep_in, 'kerf', saw_kerf_in, 'maxMb', max_nest_mb,
                            'first', 0.155, 'web', 0.5, 'set_by', set_by_name, 'set_at', set_at)
  from metal_settings where id;
$$;

create or replace function metal_settings_save(p jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare d numeric := (p ->> 'dead')::numeric; t numeric := (p ->> 'trim')::numeric; k numeric := (p ->> 'keep')::numeric;
        s numeric := (p ->> 'kerf')::numeric; m numeric := (p ->> 'maxMb')::numeric;
begin
  if not is_manager() then raise exception 'Only a manager can change the nesting numbers.' using errcode = 'insufficient_privilege'; end if;
  if d is not null and d not between 10.035 and 30 then raise exception 'The dead zone is between 10.035" (the machine''s own) and 30".'; end if;
  if t is not null and t not between 0 and 6 then raise exception 'What comes off an entered length is between 0" and 6".'; end if;
  if k is not null and k not between 6 and 120 then raise exception 'The shortest piece worth keeping is between 6" and 120".'; end if;
  if s is not null and s not between 0 and 1 then raise exception 'The saw''s kerf is between 0" and 1".'; end if;
  if m is not null and m not between 1 and 100 then raise exception 'The largest nest file is between 1 and 100 MB.'; end if;
  update metal_settings set dead_zone_in = coalesce(d, dead_zone_in), trim_in = coalesce(t, trim_in), keep_in = coalesce(k, keep_in),
         saw_kerf_in = coalesce(s, saw_kerf_in), max_nest_mb = coalesce(m, max_nest_mb), set_by_name = my_name(), set_at = now()
   where id;
  return metal_rules();
end $$;

create table if not exists metal_tubes (
  material_name   text primary key check (length(material_name) between 1 and 120),
  stick_length_in numeric check (stick_length_in is null or stick_length_in between 24 and 720),
  first_seen_at   timestamptz not null default now(),
  set_by_name     text,
  set_at          timestamptz
);

-- the office: a full stick of this tube comes in this length (inches); empty takes it away again
create or replace function metal_tube_save(p_material text, p_stick_length_in numeric) returns jsonb
language plpgsql security definer set search_path = public as $$
declare v text := btrim(coalesce(p_material, ''));
begin
  if not is_manager() then raise exception 'Only a manager can set a tube''s stick length.' using errcode = 'insufficient_privilege'; end if;
  if v = '' or length(v) > 120 then raise exception 'Give the tube''s name exactly as the Dragon Library has it.'; end if;
  if p_stick_length_in is not null and p_stick_length_in not between 24 and 720 then
    raise exception 'A full stick is between 24" and 720" (60 feet). Enter it in inches: 20 feet is 240.';
  end if;
  insert into metal_tubes (material_name, stick_length_in, set_by_name, set_at) values (v, p_stick_length_in, my_name(), now())
  on conflict (material_name) do update set stick_length_in = excluded.stick_length_in, set_by_name = excluded.set_by_name, set_at = excluded.set_at;
  return jsonb_build_object('ok', true, 'material', v, 'stick', p_stick_length_in);
end $$;


-- ---------------------------------------------------------------------
-- 3. The parts, as read from their part files on the Dragon's computer
-- ---------------------------------------------------------------------
create table if not exists metal_parts (
  id             uuid primary key default gen_random_uuid(),
  project_id     text not null,
  item_id        text not null,
  part           text not null,
  file_id        uuid not null references machine_files(id),     -- the part file this reading is of
  file_name      text not null,
  rev            int  not null,
  sha256         text not null check (sha256 ~ '^[0-9a-f]{64}$'), -- of the file as it sits on the Dragon's computer
  edited         boolean not null default false,                  -- it differs from the file the office sent
  part_name      text not null,
  material_name  text not null references metal_tubes(material_name),
  length_in      numeric not null check (length_in > 0 and length_in < 1000),
  qty_needed     int  not null check (qty_needed between 0 and 100000),
  plain          boolean not null,
  labelled       boolean not null,
  label_text     text,
  dragon_version text,
  hand_n         int  not null default 0 check (hand_n >= 0),     -- "have, or will cut by hand": the number itself
  count_from     timestamptz,                                     -- after Start the count again: sticks cut before this don't count
  ask            jsonb,                                           -- a new revision changed its length or tube while pieces were counted
  read_at        timestamptz not null default now(),
  read_by_name   text not null,
  constraint metal_parts_one unique (project_id, item_id, part)
);
create index if not exists metal_parts_material on metal_parts (material_name);

create table if not exists metal_job_out (
  project_id  text primary key,
  left_out    boolean not null,
  set_by_name text not null,
  set_at      timestamptz not null default now()
);

-- ---------------------------------------------------------------------
-- 4. Nests, stick by stick
-- ---------------------------------------------------------------------
create table if not exists metal_runs (
  id             uuid primary key,                -- made on the Dragon's computer, so a save sent twice is kept once
  material_name  text not null references metal_tubes(material_name),
  name           text not null check (length(name) between 1 and 120),
  marks          boolean not null,
  status         text not null default 'open' check (status in ('open', 'done')),
  rules          jsonb not null,                  -- the office's numbers as they were
  entered        jsonb not null,                  -- what he said he had: cutoffs, full sticks
  totals         jsonb not null default '{}',
  one_job_sticks int,                             -- the full sticks one job at a time would have taken
  files          jsonb not null default '[]',     -- the nest files written: name, bytes, fingerprint, sticks
  filed_at       timestamptz,
  page_version   text,
  made_at        timestamptz not null default now(),
  made_by_name   text not null,
  done_at        timestamptz,
  done_by_name   text
);
create unique index if not exists metal_runs_one_open on metal_runs (material_name) where status = 'open';

create table if not exists metal_run_sticks (
  run_id      uuid not null references metal_runs(id),
  stick_no    int  not null check (stick_no > 0),
  kind        text not null check (kind in ('cutoff', 'full')),
  entered_in  numeric not null check (entered_in between 12 and 720),
  given_in    int  not null,                      -- what Dragon is told: entered less the trim, whole inches, rounded down
  file_no     int  not null default 1,
  layout      jsonb not null,                     -- the parts in cutting order from the front of the stick
  used_in     numeric not null,
  tail_in     numeric not null,
  tail_class  text not null check (tail_class in ('stock', 'hand', 'waste')),
  cut_at      timestamptz,
  cut_by_name text,
  released_at timestamptz,                        -- the nest was finished without this stick: its parts are owed again
  primary key (run_id, stick_no)
);

create table if not exists metal_stick_parts (
  run_id      uuid not null,
  stick_no    int  not null,
  part_id     uuid not null references metal_parts(id),
  planned     int  not null check (planned >= 0),        -- on the Dragon
  saw_planned int  not null default 0 check (saw_planned >= 0),   -- by saw, from the tail
  cut         int  check (cut is null or cut between 0 and planned),
  sawn        int  check (sawn is null or sawn between 0 and saw_planned),
  primary key (run_id, stick_no, part_id),
  foreign key (run_id, stick_no) references metal_run_sticks (run_id, stick_no)
);
create index if not exists metal_stick_parts_part on metal_stick_parts (part_id);

-- every part with its count. balance can go below zero (more cut than the job needs); owed never does.
create or replace view v_metal_parts with (security_invoker = true) as
select p.id, p.project_id, p.item_id, p.part, p.file_id, p.file_name, p.rev, p.sha256, p.edited, p.part_name, p.material_name,
       p.length_in, p.qty_needed, p.plain, p.labelled, p.label_text, p.dragon_version, p.hand_n, p.count_from, p.ask, p.read_at,
       coalesce(c.cut_dragon, 0)::int as cut_dragon,
       (p.hand_n + coalesce(c.sawn, 0))::int as cut_hand,
       coalesce(c.in_nest, 0)::int as in_nest,
       (p.qty_needed - coalesce(c.cut_dragon, 0) - p.hand_n - coalesce(c.sawn, 0) - coalesce(c.in_nest, 0))::int as balance,
       greatest(p.qty_needed - coalesce(c.cut_dragon, 0) - p.hand_n - coalesce(c.sawn, 0) - coalesce(c.in_nest, 0), 0)::int as owed
from metal_parts p
left join lateral (
  select sum(sp.cut)  filter (where s.cut_at is not null and (p.count_from is null or s.cut_at > p.count_from)) as cut_dragon,
         sum(sp.sawn) filter (where s.cut_at is not null and (p.count_from is null or s.cut_at > p.count_from)) as sawn,
         sum(sp.planned + sp.saw_planned) filter (where s.cut_at is null and s.released_at is null and r.status = 'open') as in_nest
    from metal_stick_parts sp
    join metal_run_sticks s on s.run_id = sp.run_id and s.stick_no = sp.stick_no
    join metal_runs r on r.id = s.run_id
   where sp.part_id = p.id) c on true;

-- a job that has left production is off the nesting list; one Monday hasn't put In Production yet is on it, and says so
create or replace function metal_job_live(p_project text) returns boolean
language sql stable security definer set search_path = public as $$
  select not exists (select 1 from jobs j where j.project_id = p_project and (not j.is_active or j.retired_at is not null));
$$;

create or replace function metal_run_json(p_id uuid) returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object('id', r.id, 'material', r.material_name, 'name', r.name, 'marks', r.marks, 'status', r.status,
    'made_at', r.made_at, 'made_by', r.made_by_name, 'done_at', r.done_at, 'files', r.files, 'filed_at', r.filed_at,
    'entered', r.entered, 'rules', r.rules, 'totals', r.totals, 'one_job_sticks', r.one_job_sticks,
    'sticks', coalesce((select jsonb_agg(jsonb_build_object('no', s.stick_no, 'kind', s.kind, 'entered', s.entered_in, 'given', s.given_in,
        'file_no', s.file_no, 'layout', s.layout, 'used', s.used_in, 'tail', s.tail_in, 'cls', s.tail_class,
        'cut_at', s.cut_at, 'cut_by', s.cut_by_name, 'released_at', s.released_at,
        'parts', coalesce((select jsonb_agg(jsonb_build_object('part_id', sp.part_id, 'planned', sp.planned, 'saw', sp.saw_planned,
                             'cut', sp.cut, 'sawn', sp.sawn) order by sp.part_id)
                    from metal_stick_parts sp where sp.run_id = s.run_id and sp.stick_no = s.stick_no), '[]'::jsonb)) order by s.stick_no)
      from metal_run_sticks s where s.run_id = r.id), '[]'::jsonb))
  from metal_runs r where r.id = p_id;
$$;

create or replace function metal_part_json(p_id uuid) returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object('id', v.id, 'project_id', v.project_id, 'item_id', v.item_id, 'part', v.part, 'file_id', v.file_id,
    'file_name', v.file_name, 'rev', v.rev, 'sha256', v.sha256, 'edited', v.edited, 'name', v.part_name, 'material', v.material_name,
    'length', v.length_in, 'qty', v.qty_needed, 'plain', v.plain, 'labelled', v.labelled, 'label', v.label_text, 'version', v.dragon_version,
    'hand_n', v.hand_n, 'cut_dragon', v.cut_dragon, 'cut_hand', v.cut_hand, 'in_nest', v.in_nest, 'owed', v.owed, 'balance', v.balance, 'ask', v.ask,
    'job', j.name, 'due', j.delivery_date, 'in_production', j.id is not null, 'job_gone', not metal_job_live(v.project_id),
    'left_out', coalesce(o.left_out, false),
    -- a newer revision of the part has been sent and this reading is of the old one
    'stale', not exists (select 1 from machine_files f where f.id = v.file_id and f.replaced_by is null))
  from v_metal_parts v
  left join jobs j on j.project_id = v.project_id
  left join metal_job_out o on o.project_id = v.project_id
  where v.id = p_id;
$$;

-- everything the Nest tab shows, in one call. The Bend-Tech's login and managers.
create or replace function metal_board() returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare v_who text := metal_who();
begin
  if v_who is null then raise exception 'Only the Bend-Tech''s login or a manager can open the nesting.' using errcode = 'insufficient_privilege'; end if;
  if not metal_nest_on() then return jsonb_build_object('on', false); end if;
  return jsonb_build_object('on', true, 'who', v_who, 'now', now(), 'today', local_today(), 'rules', metal_rules(),
    'tubes', coalesce((select jsonb_agg(jsonb_build_object('material', material_name, 'stick', stick_length_in) order by material_name) from metal_tubes), '[]'::jsonb),
    -- the Dragon part files this computer should hold: the newest of each part, for jobs still in production (or not there yet)
    'files', coalesce((select jsonb_agg(jsonb_build_object('id', f.id, 'project_id', f.project_id, 'item_id', f.item_id, 'part', f.part,
                 'file_name', f.file_name, 'rev', f.rev, 'sha256', f.sha256, 'got', f.picked_up_at is not null) order by f.project_id, f.item_id, f.part)
        from machine_files f
       where f.machine = 'bendtech' and lower(f.file_name) like '%.btdp' and f.stored_at is not null and f.replaced_by is null
         and metal_job_live(f.project_id)), '[]'::jsonb),
    'parts', coalesce((select jsonb_agg(metal_part_json(p.id) order by p.project_id, p.item_id, p.part)
        from metal_parts p
       where metal_job_live(p.project_id)
          or exists (select 1 from metal_stick_parts sp join metal_runs r on r.id = sp.run_id where sp.part_id = p.id and r.status = 'open')), '[]'::jsonb),
    'runs', coalesce((select jsonb_agg(metal_run_json(r.id) order by r.made_at) from metal_runs r where r.status = 'open'), '[]'::jsonb),
    'lately', coalesce((select jsonb_agg(x.j order by x.made_at desc) from (
        select jsonb_build_object('id', r.id, 'material', r.material_name, 'name', r.name, 'made_at', r.made_at, 'done_at', r.done_at, 'totals', r.totals,
                 'cut', (select count(*) from metal_run_sticks s where s.run_id = r.id and s.cut_at is not null),
                 'sticks', (select count(*) from metal_run_sticks s where s.run_id = r.id)) as j, r.made_at
          from metal_runs r where r.status = 'done' order by r.made_at desc limit 6) x), '[]'::jsonb));
end $$;

-- what the Nest tab read from each part file: tube, length, how many, plain or not. Sent again whenever a file changes.
create or replace function metal_parts_report(p jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare x jsonb; f machine_files; old v_metal_parts; n int := 0; v_len numeric; v_qty int; v_mat text; v_sha text; v_name text;
begin
  perform metal_gate();
  if jsonb_typeof(p) <> 'array' then raise exception 'Nothing to record.'; end if;
  if jsonb_array_length(p) > 2000 then raise exception 'That is more part files than one report takes (2,000).'; end if;
  for x in select * from jsonb_array_elements(p) loop
    select * into f from machine_files where id = (x ->> 'file_id')::uuid;
    if f.id is null or f.machine <> 'bendtech' or lower(f.file_name) not like '%.btdp' then raise exception 'That isn''t a Dragon part file sent to the Bend-Tech.'; end if;
    if f.replaced_by is not null then continue; end if;                 -- a newer revision has been sent since: its own reading will follow
    v_len := (x ->> 'length')::numeric; v_qty := (x ->> 'qty')::int; v_mat := x ->> 'material'; v_sha := lower(x ->> 'sha256');
    v_name := left(coalesce(nullif(btrim(x ->> 'name'), ''), f.part), 200);
    if v_mat is null or btrim(v_mat) = '' or length(v_mat) > 120 then raise exception '%: the part file names no tube.', f.file_name; end if;
    if v_len is null or v_len <= 0 or v_len >= 1000 then raise exception '%: the part''s length isn''t a length.', f.file_name; end if;
    if v_qty is null or v_qty < 0 or v_qty > 100000 then raise exception '%: the part''s quantity isn''t a count.', f.file_name; end if;
    if v_sha is null or v_sha !~ '^[0-9a-f]{64}$' then raise exception '%: no fingerprint came with the reading.', f.file_name; end if;
    insert into metal_tubes (material_name) values (v_mat) on conflict (material_name) do nothing;
    select * into old from v_metal_parts where project_id = f.project_id and item_id = f.item_id and part = f.part;
    if old.id is null then
      insert into metal_parts (project_id, item_id, part, file_id, file_name, rev, sha256, edited, part_name, material_name, length_in, qty_needed,
                               plain, labelled, label_text, dragon_version, read_by_name)
      values (f.project_id, f.item_id, f.part, f.id, f.file_name, f.rev, v_sha, v_sha <> f.sha256, v_name, v_mat, v_len, v_qty,
              coalesce((x ->> 'plain')::boolean, false), coalesce((x ->> 'labelled')::boolean, false), left(x ->> 'label', 200), left(x ->> 'version', 40), metal_by());
    else
      update metal_parts set file_id = f.id, file_name = f.file_name, rev = f.rev, sha256 = v_sha, edited = v_sha <> f.sha256, part_name = v_name,
             material_name = v_mat, length_in = v_len, qty_needed = v_qty, plain = coalesce((x ->> 'plain')::boolean, false),
             labelled = coalesce((x ->> 'labelled')::boolean, false), label_text = left(x ->> 'label', 200), dragon_version = left(x ->> 'version', 40),
             read_at = now(), read_by_name = metal_by(),
             -- the part changed length or tube with pieces already counted or in a nest: ask before the count is trusted
             ask = case when (old.length_in <> v_len or old.material_name <> v_mat) and (old.cut_dragon + old.cut_hand + old.in_nest) > 0
                        then jsonb_build_object('was_length', old.length_in, 'was_material', old.material_name, 'was_rev', old.rev, 'at', now())
                        else ask end
       where id = old.id;
    end if;
    n := n + 1;
  end loop;
  return jsonb_build_object('ok', true, 'read', n);
end $$;

-- "have, or will cut by hand": the number itself, set at the Dragon
create or replace function metal_hand_set(p_part uuid, p_n int) returns jsonb
language plpgsql security definer set search_path = public as $$
declare q int;
begin
  perform metal_gate();
  select qty_needed into q from metal_parts where id = p_part;
  if q is null then raise exception 'That part isn''t on the list.'; end if;
  if p_n is null or p_n < 0 or p_n > q then raise exception 'Between 0 and the % the job needs.', q; end if;
  update metal_parts set hand_n = p_n where id = p_part;
  return metal_part_json(p_part);
end $$;

-- a job left out of nesting stays out until it's put back
create or replace function metal_job_out_set(p_project text, p_out boolean) returns jsonb
language plpgsql security definer set search_path = public as $$
begin
  perform metal_gate();
  if p_project is null or p_project !~ '^(PROJ|TEST)-[0-9]{5}$' then raise exception 'That isn''t a job number.'; end if;
  insert into metal_job_out (project_id, left_out, set_by_name) values (p_project, coalesce(p_out, false), metal_by())
  on conflict (project_id) do update set left_out = excluded.left_out, set_by_name = excluded.set_by_name, set_at = now();
  return jsonb_build_object('ok', true, 'project_id', p_project, 'left_out', coalesce(p_out, false));
end $$;

-- a part's new revision changed its length or tube: do the pieces already counted still count?
create or replace function metal_count_answer(p_part uuid, p_keep boolean) returns jsonb
language plpgsql security definer set search_path = public as $$
begin
  perform metal_gate();
  if not exists (select 1 from metal_parts where id = p_part and ask is not null) then raise exception 'Nothing is being asked about that part.'; end if;
  if exists (select 1 from v_metal_parts where id = p_part and in_nest > 0) then
    raise exception 'That part is in a nest that isn''t finished. Mark its sticks cut, or press Done with this nest, then answer.';
  end if;
  if coalesce(p_keep, false) then update metal_parts set ask = null where id = p_part;
  else update metal_parts set ask = null, count_from = clock_timestamp(), hand_n = 0 where id = p_part;
  end if;
  return metal_part_json(p_part);
end $$;


-- ---------------------------------------------------------------------
-- 5. Writing a nest, marking sticks cut, finishing it
-- ---------------------------------------------------------------------
-- The page plans; the database checks the plan against its own numbers before it keeps it.
create or replace function metal_run_save(p_id uuid, p jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  st metal_settings; tb metal_tubes; v_mat text := p ->> 'material'; s jsonb; v_no int := 0; v_entered numeric; v_given int;
  v_n int; v_sum numeric; v_bad int; v_used numeric; v_tail numeric; v_cls text; v_saw numeric; v_msg text;
begin
  perform metal_gate();
  if p_id is null then raise exception 'The nest has no id.'; end if;
  if exists (select 1 from metal_runs where id = p_id) then return jsonb_build_object('ok', true, 'already', true, 'run', metal_run_json(p_id)); end if;
  select * into st from metal_settings where id;
  select * into tb from metal_tubes where material_name = v_mat;
  if tb.material_name is null then raise exception 'The office has no row for the tube "%".', coalesce(v_mat, '(none)'); end if;
  if exists (select 1 from metal_runs where material_name = v_mat and status = 'open') then
    raise exception 'A nest in % is still open. Mark its sticks cut and press Done with this nest first.', v_mat;
  end if;
  if jsonb_typeof(p -> 'sticks') is distinct from 'array' or jsonb_array_length(p -> 'sticks') = 0 then raise exception 'The nest has no sticks.'; end if;
  if jsonb_array_length(p -> 'sticks') > 300 then raise exception 'That is more sticks than one nest takes (300).'; end if;
  perform 1 from metal_parts where material_name = v_mat order by id for update;      -- two saves at once take turns

  insert into metal_runs (id, material_name, name, marks, rules, entered, totals, one_job_sticks, page_version, made_by_name)
  values (p_id, v_mat, left(coalesce(nullif(btrim(p ->> 'name'), ''), 'Nest'), 120), coalesce((p ->> 'marks')::boolean, true), metal_rules(),
          coalesce(p -> 'entered', '{}'::jsonb), coalesce(p -> 'totals', '{}'::jsonb), (p ->> 'one_job_sticks')::int, left(p ->> 'page', 40), metal_by());

  for s in select * from jsonb_array_elements(p -> 'sticks') loop
    v_no := v_no + 1;
    v_entered := (s ->> 'entered')::numeric;
    if s ->> 'kind' is null or s ->> 'kind' not in ('cutoff', 'full') then raise exception 'Stick %: it is a cutoff or a full stick.', v_no; end if;
    if v_entered is null or v_entered not between 12 and 720 then raise exception 'Stick %: its length isn''t a length.', v_no; end if;
    if s ->> 'kind' = 'full' and (tb.stick_length_in is null or v_entered <> tb.stick_length_in) then
      raise exception 'The office hasn''t set how long a full stick of % is (or it has changed). Ask the office to set it on the Metal page, then Check again.', v_mat;
    end if;
    v_given := floor(v_entered - st.trim_in + 0.000000001);
    select count(*), coalesce(sum(mp.length_in), 0), count(*) filter (where mp.id is null or mp.material_name <> v_mat or mp.ask is not null)
      into v_n, v_sum, v_bad
      from jsonb_array_elements_text(coalesce(s -> 'parts', '[]'::jsonb)) e(id) left join metal_parts mp on mp.id = e.id::uuid;
    if v_n = 0 then raise exception 'Stick % has no parts.', v_no; end if;
    if v_bad > 0 then raise exception 'Stick %: a part isn''t in this tube, or is waiting for an answer about its count. Check again and plan it afresh.', v_no; end if;
    v_used := 0.155 + v_sum + 0.5 * (v_n - 1);
    if v_used + st.dead_zone_in > v_given + 0.000000001 then
      raise exception 'Stick %: its parts take % in, and with the last % in at the chuck that is more than the % in Dragon is given.', v_no, round(v_used, 3), st.dead_zone_in, v_given;
    end if;
    v_tail := v_given - v_used;
    v_cls := case when v_tail >= st.keep_in + 0.155 + st.dead_zone_in + st.trim_in - 0.000000001 then 'stock'
                  when v_tail >= st.keep_in - 0.000000001 then 'hand' else 'waste' end;
    select coalesce(sum((x ->> 'n')::int * mp.length_in), 0),
           count(*) filter (where mp.id is null or not mp.plain or mp.material_name <> v_mat or mp.ask is not null or coalesce((x ->> 'n')::int, 0) < 1)
      into v_saw, v_bad
      from jsonb_array_elements(coalesce(s -> 'saw', '[]'::jsonb)) x left join metal_parts mp on mp.id = (x ->> 'id')::uuid;
    if v_bad > 0 then raise exception 'Stick %: only a plain part of this tube can be sawn by hand.', v_no; end if;
    if v_saw > 0 and v_cls = 'stock' then raise exception 'Stick %: its leftover goes back on the rack, so nothing is sawn from it.', v_no; end if;
    if v_saw > v_tail + 0.000001 then raise exception 'Stick %: more is sawn from its tail than the tail holds.', v_no; end if;
    insert into metal_run_sticks (run_id, stick_no, kind, entered_in, given_in, file_no, layout, used_in, tail_in, tail_class)
    values (p_id, v_no, s ->> 'kind', v_entered, v_given, greatest(coalesce((s ->> 'file_no')::int, 1), 1), s -> 'parts', v_used, v_tail, v_cls);
    insert into metal_stick_parts (run_id, stick_no, part_id, planned, saw_planned)
    select p_id, v_no, q.id, sum(q.planned), sum(q.saw)
      from (select e.id::uuid as id, 1 as planned, 0 as saw from jsonb_array_elements_text(s -> 'parts') e(id)
            union all
            select (x ->> 'id')::uuid, 0, (x ->> 'n')::int from jsonb_array_elements(coalesce(s -> 'saw', '[]'::jsonb)) x) q
     group by q.id;
  end loop;

  -- never more than is still owed (the rows above already count as "in a nest")
  select string_agg(format('%s (%s %s): %s more than is still to cut', v.part, v.project_id, v.item_id, -v.balance), '; ' order by v.project_id, v.item_id, v.part)
    into v_msg
    from v_metal_parts v
   where v.balance < 0 and exists (select 1 from metal_stick_parts sp where sp.run_id = p_id and sp.part_id = v.id);
  if v_msg is not null then raise exception 'This nest cuts more than is owed. %. Check again and plan it afresh.', v_msg; end if;
  return jsonb_build_object('ok', true, 'run', metal_run_json(p_id));
end $$;

-- the nest file is in the folder: its name, size and fingerprint, read back from the disk
create or replace function metal_run_filed(p_id uuid, p_files jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
begin
  perform metal_gate();
  if jsonb_typeof(p_files) is distinct from 'array' or jsonb_array_length(p_files) = 0 then raise exception 'No file was named.'; end if;
  update metal_runs set files = p_files, filed_at = now() where id = p_id and status = 'open';
  if not found then raise exception 'That nest isn''t open.'; end if;
  return jsonb_build_object('ok', true, 'run', metal_run_json(p_id));
end $$;

-- a stick is cut. With nothing else said, everything planned on it came off; otherwise how many of each did
-- (the numbers themselves: sent twice, they are the same numbers).
create or replace function metal_stick_cut(p_run uuid, p_stick int, p jsonb default null) returns jsonb
language plpgsql security definer set search_path = public as $$
declare s metal_run_sticks; x jsonb; sp metal_stick_parts; c int; w int;
begin
  perform metal_gate();
  if not exists (select 1 from metal_runs where id = p_run and status = 'open') then raise exception 'That nest is finished. What was marked cut stays as it is.'; end if;
  select * into s from metal_run_sticks where run_id = p_run and stick_no = p_stick;
  if s.run_id is null then raise exception 'That stick isn''t in the nest.'; end if;
  update metal_stick_parts set cut = planned, sawn = saw_planned where run_id = p_run and stick_no = p_stick;
  if p is not null then
    if jsonb_typeof(p) <> 'array' then raise exception 'How many came off, as a list.'; end if;
    for x in select * from jsonb_array_elements(p) loop
      select * into sp from metal_stick_parts where run_id = p_run and stick_no = p_stick and part_id = (x ->> 'part_id')::uuid;
      if sp.part_id is null then raise exception 'A part in that list isn''t on the stick.'; end if;
      c := coalesce((x ->> 'cut')::int, sp.planned); w := coalesce((x ->> 'sawn')::int, sp.saw_planned);
      if c < 0 or c > sp.planned then raise exception 'Between 0 and the % planned on the stick.', sp.planned; end if;
      if w < 0 or w > sp.saw_planned then raise exception 'Between 0 and the % planned from the tail.', sp.saw_planned; end if;
      update metal_stick_parts set cut = c, sawn = w where run_id = p_run and stick_no = p_stick and part_id = sp.part_id;
    end loop;
  end if;
  update metal_run_sticks set cut_at = coalesce(cut_at, now()), cut_by_name = metal_by() where run_id = p_run and stick_no = p_stick;
  return jsonb_build_object('ok', true, 'run', metal_run_json(p_run));
end $$;

-- marked cut by mistake: the stick is back to not cut, while the nest is open
create or replace function metal_stick_uncut(p_run uuid, p_stick int) returns jsonb
language plpgsql security definer set search_path = public as $$
begin
  perform metal_gate();
  if not exists (select 1 from metal_runs where id = p_run and status = 'open') then raise exception 'That nest is finished.'; end if;
  update metal_stick_parts set cut = null, sawn = null where run_id = p_run and stick_no = p_stick;
  update metal_run_sticks set cut_at = null, cut_by_name = null where run_id = p_run and stick_no = p_stick;
  if not found then raise exception 'That stick isn''t in the nest.'; end if;
  return jsonb_build_object('ok', true, 'run', metal_run_json(p_run));
end $$;

-- Done with this nest: what wasn't marked cut is owed again
create or replace function metal_run_done(p_id uuid) returns jsonb
language plpgsql security definer set search_path = public as $$
declare n_rel int;
begin
  perform metal_gate();
  if not exists (select 1 from metal_runs where id = p_id) then raise exception 'That nest isn''t on record.'; end if;
  if exists (select 1 from metal_runs where id = p_id and status = 'done') then return jsonb_build_object('ok', true, 'already', true, 'run', metal_run_json(p_id)); end if;
  update metal_run_sticks set released_at = now() where run_id = p_id and cut_at is null and released_at is null;
  get diagnostics n_rel = row_count;
  update metal_runs set status = 'done', done_at = now(), done_by_name = metal_by() where id = p_id and status = 'open';
  return jsonb_build_object('ok', true, 'released', n_rel, 'run', metal_run_json(p_id));
end $$;

-- the office's Metal page: the numbers, the tubes, every part and its count, every nest. Managers.
create or replace function metal_office() returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  if not is_manager() then raise exception 'The Metal page is for managers.' using errcode = 'insufficient_privilege'; end if;
  return jsonb_build_object('on', metal_nest_on(), 'now', now(), 'today', local_today(), 'rules', metal_rules(), 'site', which_database(),
    'tubes', coalesce((select jsonb_agg(jsonb_build_object('material', t.material_name, 'stick', t.stick_length_in, 'set_by', t.set_by_name, 'set_at', t.set_at,
                 'parts', (select count(*) from metal_parts p where p.material_name = t.material_name and metal_job_live(p.project_id)),
                 'owed', (select coalesce(sum(v.owed), 0) from v_metal_parts v where v.material_name = t.material_name and metal_job_live(v.project_id)))
                 order by t.material_name) from metal_tubes t), '[]'::jsonb),
    'parts', coalesce((select jsonb_agg(metal_part_json(p.id) order by p.project_id, p.item_id, p.part) from metal_parts p
                        where metal_job_live(p.project_id) or p.read_at > now() - interval '120 days'), '[]'::jsonb),
    'waiting', (select count(*) from machine_files f where f.machine = 'bendtech' and lower(f.file_name) like '%.btdp' and f.stored_at is not null
                   and f.replaced_by is null and f.picked_up_at is null),
    'runs', coalesce((select jsonb_agg(x.j order by x.made_at desc) from (
        select metal_run_json(r.id) as j, r.made_at from metal_runs r order by r.made_at desc limit 300) x), '[]'::jsonb));
end $$;


-- ---------------------------------------------------------------------
-- Who reads what, and who may call what
-- ---------------------------------------------------------------------
do $$
declare t text; f text;
begin
  foreach t in array array['metal_switch', 'metal_settings', 'metal_tubes', 'metal_parts', 'metal_job_out', 'metal_runs', 'metal_run_sticks', 'metal_stick_parts'] loop
    execute format('alter table %I enable row level security', t);
    execute format('drop policy if exists read_%s on %I', t, t);
    execute format('create policy read_%s on %I for select to authenticated using (is_manager())', t, t);
    execute format('drop policy if exists profile_first on %I', t);
    execute format('create policy profile_first on %I as restrictive for select to authenticated using ((select has_profile()))', t);
    execute format('revoke insert, update, delete, truncate on %I from anon, authenticated', t);
    execute format('revoke all on %I from anon', t);
    execute format('grant select on %I to authenticated', t);
  end loop;
  revoke all on v_metal_parts from anon;
  grant select on v_metal_parts to authenticated;
  -- the pages call these; each checks who is asking
  foreach f in array array['metal_nest_on()', 'metal_board()', 'metal_parts_report(jsonb)', 'metal_hand_set(uuid, integer)', 'metal_job_out_set(text, boolean)',
    'metal_count_answer(uuid, boolean)', 'metal_run_save(uuid, jsonb)', 'metal_run_filed(uuid, jsonb)', 'metal_stick_cut(uuid, integer, jsonb)',
    'metal_stick_uncut(uuid, integer)', 'metal_run_done(uuid)', 'metal_office()', 'metal_settings_save(jsonb)', 'metal_tube_save(text, numeric)'] loop
    execute format('revoke all on function %s from public, anon', f);
    execute format('grant execute on function %s to authenticated', f);
  end loop;
  -- only the functions above call these, or the SQL Editor
  foreach f in array array['metal_nest_switch(boolean)', 'metal_who()', 'metal_gate()', 'metal_by()', 'metal_rules()', 'metal_job_live(text)',
    'metal_run_json(uuid)', 'metal_part_json(uuid)'] loop
    execute format('revoke all on function %s from public, anon, authenticated', f);
  end loop;
end $$;


-- ---------------------------------------------------------------------
-- 6. The check. Everything it makes is undone at the end.
-- ---------------------------------------------------------------------
create or replace function check_metal_nest()
returns table (step int, check_name text, result text, if_it_failed text)
language plpgsql set search_path = public as $$   -- not security definer: it switches role to test as each login
declare
  res jsonb := '[]'; tbl text; bad text := ''; ok boolean; msg text; v jsonb; n int; m int; t text;
  mgr uuid; sup uuid; bt uuid := gen_random_uuid(); as_bt text; as_mgr text; as_sup text;
  f1 uuid; f2 uuid; f3 uuid; p1 uuid; p2 uuid; r1 uuid := gen_random_uuid(); r2 uuid := gen_random_uuid(); r3 uuid := gen_random_uuid();
  tube text := 'Zz check tube 2x2'; legs jsonb; plan jsonb;
begin
  -- 1: every table fenced like the rest
  foreach tbl in array array['metal_switch', 'metal_settings', 'metal_tubes', 'metal_parts', 'metal_job_out', 'metal_runs', 'metal_run_sticks', 'metal_stick_parts'] loop
    if to_regclass('public.' || tbl) is null then bad := bad || tbl || ' is missing. '; continue; end if;
    if not (select relrowsecurity from pg_class where oid = ('public.' || tbl)::regclass) then bad := bad || tbl || ' has no read rules. '; end if;
    if not exists (select 1 from pg_policies where schemaname = 'public' and tablename = tbl and policyname = 'profile_first') then bad := bad || tbl || ' lacks profile_first. '; end if;
    if has_table_privilege('authenticated', 'public.' || tbl, 'insert') or has_table_privilege('authenticated', 'public.' || tbl, 'update')
       or has_table_privilege('authenticated', 'public.' || tbl, 'delete') or has_table_privilege('anon', 'public.' || tbl, 'select') then
      bad := bad || tbl || ' can be written or read without the functions. '; end if;
  end loop;
  res := res || check_row(1, 'Every nesting table has read rules and the profile-first rule; nobody writes one but through the functions', bad = '',
    bad || 'Run metal_nest.sql again.');

  -- 2: the switch and the numbers
  select count(*) into n from metal_switch;
  select count(*) into m from metal_settings where dead_zone_in >= 10.035 and trim_in >= 0 and keep_in >= 6 and max_nest_mb between 1 and 100
     and exists (select 1 from pg_constraint where conrelid = 'metal_settings'::regclass and conname = 'metal_settings_max_nest_mb_check'
                   and pg_get_constraintdef(oid) like '%100%');
  res := res || check_row(2, 'The switch is there (on for test, off for live until select metal_nest_switch(true);), and the office''s numbers keep the dead zone at 10.035" or more and the largest nest file at 100 MB or less',
    n = 1 and m = 1, format('Found %s switch row(s) and %s good row(s) of numbers. Run metal_nest.sql again.', n, m));

  select id into mgr from profiles where role in ('manager', 'admin') and active order by full_name limit 1;
  select p.id into sup from profiles p where p.role = 'supervisor' and p.active and not coalesce(p.look_up, false) order by p.full_name limit 1;
  if mgr is null or sup is null then
    res := res || check_row(3, 'A manager and a supervisor login to try it with', false,
      concat_ws(' ', case when mgr is null then 'No manager.' end, case when sup is null then 'No supervisor.' end));
    return query select (x->>'step')::int, x->>'name', x->>'result', x->>'msg' from jsonb_array_elements(res) x;
    return;
  end if;
  as_bt := json_build_object('sub', bt, 'role', 'authenticated')::text;
  as_mgr := json_build_object('sub', mgr, 'role', 'authenticated')::text;
  as_sup := json_build_object('sub', sup, 'role', 'authenticated')::text;

  begin    -- everything below is undone at the end, whatever happens
    insert into auth.users (id, email) values (bt, 'check-nest-' || bt || '@example.com');
    insert into machine_logins (user_id, machine) values (bt, 'bendtech');
    update metal_switch set is_on = true where id;
    update metal_settings set dead_zone_in = 10.5, trim_in = 1, keep_in = 28, saw_kerf_in = 0.125 where id;
    update metal_runs set status = 'done' where status = 'open' and material_name = tube;
    -- two Dragon part files sent to the Bend-Tech and picked up, as the drop page and Get files leave them
    insert into machine_files (project_id, item_id, part, machine, rev, file_name, path, size_bytes, sha256, uploaded_by, stored_at, picked_up_at)
    values ('PROJ-99971', 'TA-01', 'Post Leg', 'bendtech', 1, 'PROJ-99971_TA-01_Post-Leg_r1.btdp', 'check/' || gen_random_uuid(), 1000, repeat('a1', 32), mgr, now(), now()) returning id into f1;
    insert into machine_files (project_id, item_id, part, machine, rev, file_name, path, size_bytes, sha256, uploaded_by, stored_at, picked_up_at)
    values ('PROJ-99971', 'TA-01', 'Rail', 'bendtech', 1, 'PROJ-99971_TA-01_Rail_r1.btdp', 'check/' || gen_random_uuid(), 1000, repeat('b2', 32), mgr, now(), now()) returning id into f2;

    -- 3: a person's floor login is refused; the Bend-Tech's login gets the board
    begin
      perform set_config('request.jwt.claims', as_sup, true); execute 'set local role authenticated';
      begin v := metal_board(); ok := false; msg := 'A supervisor opened the nesting.';
      exception when insufficient_privilege then ok := true; msg := null; end;
      execute 'reset role';
      perform set_config('request.jwt.claims', as_bt, true); execute 'set local role authenticated';
      v := metal_board(); n := (select count(*) from metal_parts);       -- the Bend-Tech's login reads no table: this must refuse or see none
      execute 'reset role';
      ok := ok and (v ->> 'on')::boolean and v ->> 'who' = 'machine' and jsonb_array_length(v -> 'files') >= 2 and n = 0
            and exists (select 1 from jsonb_array_elements(v -> 'files') x where (x ->> 'id')::uuid = f1 and (x ->> 'got')::boolean);
      msg := coalesce(msg, format('on %s, who %s, files %s, rows read directly %s', v ->> 'on', v ->> 'who', jsonb_array_length(v -> 'files'), n));
    exception when others then execute 'reset role'; ok := false; msg := 'Error: ' || sqlerrm; end;
    res := res || check_row(3, 'The Bend-Tech''s login opens the nesting and is handed its part files; it reads no table itself; a floor login is refused', ok, msg);

    -- 4: what the Dragon's page read from the files becomes the parts, each owed in full; a new tube appears with no stick length
    begin
      perform set_config('request.jwt.claims', as_bt, true); execute 'set local role authenticated';
      v := metal_parts_report(jsonb_build_array(
        jsonb_build_object('file_id', f1, 'sha256', repeat('a1', 32), 'name', 'Post Leg', 'material', tube, 'length', 29, 'qty', 80, 'plain', true, 'labelled', true, 'label', 'LEG', 'version', '1.17.21.0'),
        jsonb_build_object('file_id', f2, 'sha256', repeat('c3', 32), 'name', 'Rail', 'material', tube, 'length', 52, 'qty', 8, 'plain', false, 'labelled', false, 'version', '1.17.21.0')));
      v := metal_board();
      execute 'reset role';
      select id into p1 from metal_parts where file_id = f1; select id into p2 from metal_parts where file_id = f2;
      ok := p1 is not null and p2 is not null
        and (select owed = 80 and cut_dragon = 0 and cut_hand = 0 and in_nest = 0 and not edited from v_metal_parts where id = p1)
        and (select owed = 8 and edited from v_metal_parts where id = p2)                   -- its fingerprint differs from the file the office sent
        and exists (select 1 from metal_tubes where material_name = tube and stick_length_in is null)
        and exists (select 1 from jsonb_array_elements(v -> 'parts') x where (x ->> 'id')::uuid = p1 and (x ->> 'owed')::int = 80 and not (x ->> 'in_production')::boolean);
      msg := format('parts %s %s', p1, p2);
    exception when others then execute 'reset role'; ok := false; msg := 'Error: ' || sqlerrm; end;
    res := res || check_row(4, 'What the Dragon''s computer reads from two part files becomes two parts, each owed in full; one changed on that computer says so; their tube appears, waiting for its stick length', ok, msg);

    legs := (select jsonb_agg(p1) from generate_series(1, 7));
    plan := jsonb_build_object('material', tube, 'name', 'Check nest', 'marks', true, 'entered', jsonb_build_object('cutoffs', '[]'::jsonb, 'full_count', 2),
      'sticks', jsonb_build_array(
        jsonb_build_object('kind', 'full', 'entered', 240, 'parts', legs, 'saw', jsonb_build_array(jsonb_build_object('id', p1, 'n', 1))),
        jsonb_build_object('kind', 'cutoff', 'entered', 96, 'parts', jsonb_build_array(p2))));

    -- 5: a full stick can't be nested until the office has set its length; only a manager sets it
    begin
      perform set_config('request.jwt.claims', as_bt, true); execute 'set local role authenticated';
      begin v := metal_run_save(r1, plan); ok := false; msg := 'A full stick was nested with no stick length.';
      exception when others then ok := sqlerrm like '%hasn''t set how long a full stick%'; msg := sqlerrm; end;
      begin v := metal_tube_save(tube, 240); ok := false; msg := 'The Bend-Tech''s login set a stick length.';
      exception when insufficient_privilege then null; end;
      execute 'reset role';
      perform set_config('request.jwt.claims', as_mgr, true); execute 'set local role authenticated';
      v := metal_tube_save(tube, 240);
      begin v := metal_settings_save('{"dead": 9}'); ok := false; msg := 'The dead zone was set below the machine''s own.';
      exception when others then ok := ok and sqlerrm like '%10.035%'; end;
      -- the largest nest file, in blocks of its own so a database still on the old top fails this line only
      begin v := metal_settings_save('{"maxMb": 101}'); ok := false; msg := 'The largest nest file was set above 100 MB.';
      exception when others then if sqlerrm not like '%100 MB%' then ok := false; msg := 'The largest nest file''s top isn''t 100 MB yet (' || sqlerrm || '). Run metal_nest.sql again.'; end if; end;
      begin v := metal_settings_save('{"maxMb": 100}'); ok := ok and (v ->> 'maxMb')::numeric = 100;
      exception when others then ok := false; msg := 'The largest nest file can''t be set to 100 MB (' || sqlerrm || '). Run metal_nest.sql again.'; end;
      execute 'reset role';
      ok := ok and (select stick_length_in = 240 from metal_tubes where material_name = tube) and not exists (select 1 from metal_runs where id = r1);
    exception when others then execute 'reset role'; ok := false; msg := 'Error: ' || sqlerrm; end;
    res := res || check_row(5, 'A full stick is refused until the office has set that tube''s stick length; only a manager sets it; the dead zone can''t go below 10.035"; the largest nest file goes up to 100 MB and no higher', ok, msg);

    -- 6: the stick rule, checked again by the database; more than is owed; a part that isn't plain sawn by hand
    begin
      perform set_config('request.jwt.claims', as_bt, true); execute 'set local role authenticated';
      ok := true; msg := null;
      begin v := metal_run_save(r2, jsonb_set(plan, '{sticks,0,parts}', (select jsonb_agg(p1) from generate_series(1, 8)))); ok := false; msg := 'Eight 29" legs were taken on a 240" stick.';
      exception when others then if sqlerrm not like '%at the chuck%' then ok := false; msg := sqlerrm; end if; end;
      begin v := metal_run_save(r2, plan #- '{sticks,1,entered}'); ok := false; msg := coalesce(msg, 'A stick with no length was taken.');
      exception when others then null; end;
      begin v := metal_run_save(r2, jsonb_set(plan, '{sticks,0,saw}', jsonb_build_array(jsonb_build_object('id', p2, 'n', 1)))); ok := false; msg := coalesce(msg, 'A part that isn''t plain was sawn by hand.');
      exception when others then if sqlerrm not like '%only a plain part%' then ok := false; msg := coalesce(msg, sqlerrm); end if; end;
      begin v := metal_run_save(r2, jsonb_set(plan, '{sticks,0,saw}', jsonb_build_array(jsonb_build_object('id', p1, 'n', 2)))); ok := false; msg := coalesce(msg, 'Two 29" legs were sawn from a 32.8" tail.');
      exception when others then if sqlerrm not like '%than the tail holds%' then ok := false; msg := coalesce(msg, sqlerrm); end if; end;
      execute 'reset role';
      update metal_parts set hand_n = 75 where id = p1;                     -- 5 still owed, and the nest has 8
      perform set_config('request.jwt.claims', as_bt, true); execute 'set local role authenticated';
      begin v := metal_run_save(r2, plan); ok := false; msg := coalesce(msg, 'A nest cutting more than is owed was kept.');
      exception when others then if sqlerrm not like '%more than is owed%' then ok := false; msg := coalesce(msg, sqlerrm); end if; end;
      execute 'reset role';
      update metal_parts set hand_n = 0 where id = p1;
      ok := ok and not exists (select 1 from metal_runs where id = r2) and not exists (select 1 from metal_run_sticks where run_id = r2);
    exception when others then execute 'reset role'; ok := false; msg := 'Error: ' || sqlerrm; end;
    res := res || check_row(6, 'The database refuses a nest that breaks the stick rule, saws a part that isn''t plain, saws more than a tail holds, or cuts more than is owed, and keeps nothing of it', ok, msg);

    -- 7: a good nest is kept; its parts are held, not cut; sent twice it is kept once; a second nest in the tube waits
    begin
      perform set_config('request.jwt.claims', as_bt, true); execute 'set local role authenticated';
      v := metal_run_save(r1, plan); v := metal_run_save(r1, plan);
      ok := (v ->> 'already')::boolean;
      begin v := metal_run_save(r3, jsonb_set(plan, '{sticks}', jsonb_build_array(plan #> '{sticks,1}'))); ok := false; msg := 'A second nest was opened in the same tube.';
      exception when others then if sqlerrm not like '%still open%' then ok := false; msg := sqlerrm; end if; end;
      v := metal_run_filed(r1, jsonb_build_array(jsonb_build_object('name', 'Check nest.btnp', 'bytes', 1234, 'sha256', repeat('f', 64))));
      execute 'reset role';
      ok := ok and (select count(*) = 1 from metal_runs where id = r1 and filed_at is not null) and (select count(*) = 2 from metal_run_sticks where run_id = r1)
        and (select given_in = 239 and tail_class = 'hand' and abs(tail_in - 32.845) < 0.0001 from metal_run_sticks where run_id = r1 and stick_no = 1)
        and (select given_in = 95 and tail_class = 'stock' from metal_run_sticks where run_id = r1 and stick_no = 2)
        and (select in_nest = 8 and owed = 72 and cut_dragon = 0 and cut_hand = 0 from v_metal_parts where id = p1)
        and (select in_nest = 1 and owed = 7 from v_metal_parts where id = p2);
      msg := coalesce(msg, (select format('leg: in nest %s, owed %s', in_nest, owed) from v_metal_parts where id = p1));
    exception when others then execute 'reset role'; ok := false; msg := 'Error: ' || sqlerrm; end;
    res := res || check_row(7, 'A good nest is kept once however often it is sent: 7 legs and 1 by saw on a 240" stick given to Dragon as 239, a rail on a 96" cutoff; its parts are held, nothing is cut yet; a second nest in that tube waits', ok, msg);

    -- 8: a stick marked cut counts; the numbers are the numbers, so a correction sent twice is still that number; a mis-tap is undone
    begin
      perform set_config('request.jwt.claims', as_bt, true); execute 'set local role authenticated';
      v := metal_stick_cut(r1, 1);
      execute 'reset role';
      ok := (select cut_dragon = 7 and cut_hand = 1 and in_nest = 0 and owed = 72 from v_metal_parts where id = p1);
      perform set_config('request.jwt.claims', as_bt, true); execute 'set local role authenticated';
      v := metal_stick_cut(r1, 1, jsonb_build_array(jsonb_build_object('part_id', p1, 'cut', 5, 'sawn', 0)));
      v := metal_stick_cut(r1, 1, jsonb_build_array(jsonb_build_object('part_id', p1, 'cut', 5, 'sawn', 0)));
      execute 'reset role';
      ok := ok and (select cut_dragon = 5 and cut_hand = 0 and owed = 75 from v_metal_parts where id = p1);
      perform set_config('request.jwt.claims', as_bt, true); execute 'set local role authenticated';
      begin v := metal_stick_cut(r1, 1, jsonb_build_array(jsonb_build_object('part_id', p1, 'cut', 8))); ok := false; msg := 'More came off a stick than was planned on it.';
      exception when others then null; end;
      v := metal_stick_uncut(r1, 1);
      execute 'reset role';
      ok := ok and (select cut_dragon = 0 and in_nest = 8 and owed = 72 from v_metal_parts where id = p1);
      perform set_config('request.jwt.claims', as_bt, true); execute 'set local role authenticated';
      v := metal_stick_cut(r1, 1);
      execute 'reset role';
      msg := coalesce(msg, (select format('leg: cut %s, by hand %s, owed %s', cut_dragon, cut_hand, owed) from v_metal_parts where id = p1));
    exception when others then execute 'reset role'; ok := false; msg := 'Error: ' || sqlerrm; end;
    res := res || check_row(8, 'A stick marked cut counts as planned (7 on the Dragon, 1 by saw); saying 5 came off, twice, is 5; more than was planned is refused; a stick marked by mistake goes back to not cut', ok, msg);

    -- 9: Done with this nest gives back the stick that wasn't cut; the tube is free for the next nest; cut stays cut
    begin
      perform set_config('request.jwt.claims', as_bt, true); execute 'set local role authenticated';
      v := metal_run_done(r1); v := metal_run_done(r1);
      begin perform metal_stick_cut(r1, 2); ok := false; msg := 'A stick was marked cut on a finished nest.';
      exception when others then ok := true; end;
      v := metal_hand_set(p2, 3); v := metal_hand_set(p2, 3);
      perform metal_job_out_set('PROJ-99971', true);
      v := metal_board();
      execute 'reset role';
      ok := ok and (select status = 'done' from metal_runs where id = r1) and (select released_at is not null and cut_at is null from metal_run_sticks where run_id = r1 and stick_no = 2)
        and (select cut_dragon = 7 and cut_hand = 1 and owed = 72 and in_nest = 0 from v_metal_parts where id = p1)
        and (select cut_hand = 3 and owed = 5 and in_nest = 0 from v_metal_parts where id = p2)
        and exists (select 1 from jsonb_array_elements(v -> 'parts') x where (x ->> 'id')::uuid = p1 and (x ->> 'left_out')::boolean)
        and jsonb_array_length(v -> 'runs') = (select count(*) from metal_runs where status = 'open');
      msg := coalesce(msg, (select format('rail: by hand %s, owed %s', cut_hand, owed) from v_metal_parts where id = p2));
    exception when others then execute 'reset role'; ok := false; msg := 'Error: ' || sqlerrm; end;
    res := res || check_row(9, 'Done with this nest: the stick that wasn''t cut gives its rail back, what was cut stays cut, the nest takes no more; "3 by hand" set twice is 3; a job left out stays left out', ok, msg);

    -- 10: a new revision that changes a part's length asks before the old count is trusted; Start again clears it
    begin
      update machine_files set replaced_at = now() where id = f1;
      insert into machine_files (project_id, item_id, part, machine, rev, file_name, path, size_bytes, sha256, uploaded_by, stored_at, picked_up_at)
      values ('PROJ-99971', 'TA-01', 'Post Leg', 'bendtech', 2, 'PROJ-99971_TA-01_Post-Leg_r2.btdp', 'check/' || gen_random_uuid(), 1000, repeat('d4', 32), mgr, now(), now()) returning id into f3;
      update machine_files set replaced_by = f3 where id = f1;
      perform set_config('request.jwt.claims', as_bt, true); execute 'set local role authenticated';
      v := metal_board();
      ok := exists (select 1 from jsonb_array_elements(v -> 'parts') x where (x ->> 'id')::uuid = p1 and (x ->> 'stale')::boolean)
            and not exists (select 1 from jsonb_array_elements(v -> 'files') x where (x ->> 'id')::uuid = f1);
      v := metal_parts_report(jsonb_build_array(
        jsonb_build_object('file_id', f3, 'sha256', repeat('d4', 32), 'name', 'Post Leg', 'material', tube, 'length', 30, 'qty', 80, 'plain', true, 'labelled', true, 'version', '1.17.21.0')));
      execute 'reset role';
      ok := ok and (select ask is not null and (ask ->> 'was_length')::numeric = 29 and length_in = 30 and rev = 2 and cut_dragon = 7 from v_metal_parts where id = p1);
      perform set_config('request.jwt.claims', as_bt, true); execute 'set local role authenticated';
      begin v := metal_run_save(r3, jsonb_build_object('material', tube, 'name', 'x', 'sticks', jsonb_build_array(jsonb_build_object('kind', 'full', 'entered', 240, 'parts', jsonb_build_array(p1)))));
        ok := false; msg := 'A part waiting for an answer was nested.';
      exception when others then if sqlerrm not like '%waiting for an answer%' then ok := false; msg := sqlerrm; end if; end;
      v := metal_count_answer(p1, false);
      execute 'reset role';
      ok := ok and (select ask is null and cut_dragon = 0 and cut_hand = 0 and owed = 80 from v_metal_parts where id = p1);
      msg := coalesce(msg, (select format('leg: ask %s, cut %s, owed %s', ask, cut_dragon, owed) from v_metal_parts where id = p1));
    exception when others then execute 'reset role'; ok := false; msg := 'Error: ' || sqlerrm; end;
    res := res || check_row(10, 'A part''s new revision at a new length (29" to 30") asks whether the 8 already made still count, and can''t be nested until answered; Start the count again makes all 80 owed', ok, msg);

    -- 11: with the switch off the board says so and nothing can be written
    begin
      update metal_switch set is_on = false where id;
      perform set_config('request.jwt.claims', as_bt, true); execute 'set local role authenticated';
      v := metal_board(); ok := not (v ->> 'on')::boolean and v -> 'parts' is null;
      begin perform metal_hand_set(p2, 1); ok := false; msg := 'A number was set with the switch off.';
      exception when others then if sqlerrm not like '%switched on%' then ok := false; msg := sqlerrm; end if; end;
      execute 'reset role';
      perform set_config('request.jwt.claims', as_mgr, true); execute 'set local role authenticated';
      v := metal_office(); n := (select count(*) from v_metal_parts where id in (p1, p2));
      execute 'reset role';
      ok := ok and not (v ->> 'on')::boolean and jsonb_array_length(v -> 'runs') >= 1 and n = 2;
    exception when others then execute 'reset role'; ok := false; msg := 'Error: ' || sqlerrm; end;
    res := res || check_row(11, 'With the switch off the Bend-Tech''s page is told nesting is off and can write nothing; the office still reads everything', ok, msg);

    raise exception using errcode = 'P0001', message = '__check_metal_nest_undo__';
  exception when others then
    begin execute 'reset role'; exception when others then null; end;
    if sqlerrm <> '__check_metal_nest_undo__' then
      res := res || check_row(99, 'The check ran to the end', false, 'It stopped early: ' || sqlerrm);
    end if;
  end;
  perform set_config('request.jwt.claims', '', true);
  return query select (x->>'step')::int, x->>'name', x->>'result', x->>'msg' from jsonb_array_elements(res) x;
end;
$$;
revoke all on function check_metal_nest() from public, anon, authenticated;

select * from check_metal_nest();
