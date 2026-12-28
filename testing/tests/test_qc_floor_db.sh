#!/bin/bash
# The QC floor screen's database (13 Dec, qc_floor.sql), through the login path (authenticator, as Supabase's API connects,
# with safeupdate):
#   - the switch: on for a database marked test, off for live; qc_switch() refused through the API, even for a manager
#   - KP (Assembly / QC) keeps a signature (sent twice, kept once), reads his own; Luke (the office) reads it; Mike (Finishing),
#     a look-up login and a login with no profile read none and Mike can't keep one; nobody writes the four new tables
#   - KP passes a piece through the API: the count, the finished photo as a QC photo; a manager marks it entered by mistake
#     (safeupdate: every update says which rows) and its photo is marked too; KP sends one back and re-checks it
#   - Job status (a look-up login) and the TV (anon) show QC n of m while on; Luke opens the record, KP and Sally can't;
#     the save's records: given once, recorded filed, r2 after a change
#   - on the old database (live's files, then this build's) the file runs twice, whats_installed() is all PASS, and the four files
#     it replaces stop
#   - while a piece is sent back, the office sees 1 sent back and a sales look-up login none; the switch and the hand-count
#     table are read by the office only
#   - each line of check_qc_floor() fails when what it guards is broken, one break at a time
# Needs sync_base_new (with the file) and sync_base_old. F=<the file>, SQL=<the new sql folder>.
PG="psql -h /tmp/pg -p 5433 -U postgres -q -At -v ON_ERROR_STOP=0"
P="$PG -d sync"
B=/home/claude/sf/base
F=${F:-/home/claude/sf/out/sql/qc_floor.sql}; SQL=${SQL:-/home/claude/sf/out/sql}
pass() { echo "PASS $1"; }; fail() { echo "FAIL $1"; }
KP=66666666-6666-6666-6666-666666666666; MIKE=11111111-1111-1111-1111-111111111111; LUKE=22222222-2222-2222-2222-222222222222
SALLY=1c1c1c1c-0000-4000-8000-000000000003; NOBODY=1c1c1c1c-0000-4000-8000-000000000002
as() { # as <uuid> <sql>: the way the API does it; prints rows and ERROR lines
  printf "set role authenticated; select set_config('request.jwt.claims', '{\"sub\":\"%s\",\"role\":\"authenticated\"}', false) \\\\g /dev/null\n%s\n" "$1" "$2" > /tmp/qdb_as.sql
  psql -h /tmp/pg -p 5433 -U authenticator -d sync -q -At -v ON_ERROR_STOP=0 -f /tmp/qdb_as.sql 2>&1 | grep -v "^CONTEXT\|^LINE\|^ *\^\|^PL/pgSQL"; }
anon() { printf "set role anon;\n%s\n" "$1" > /tmp/qdb_anon.sql; psql -h /tmp/pg -p 5433 -U authenticator -d sync -q -At -v ON_ERROR_STOP=0 -f /tmp/qdb_anon.sql 2>&1 | grep -v "^CONTEXT\|^LINE\|^ *\^\|^PL/pgSQL"; }
refused() { echo "$1" | grep -q -E "ERROR: .*(permission denied|Only |insufficient|not allowed|SQL Editor only)"; }

TEMPLATE=sync_base_new bash $B/fresh.sh >/dev/null || { fail "fresh database"; exit 1; }
cat > /tmp/qdb_setup.sql <<SQL
insert into auth.users (id, email) values ('$SALLY', 'sally-qc@example.com'), ('$NOBODY', 'nobody-qc@example.com') on conflict do nothing;
insert into profiles (id, full_name, role, departments) values ('$SALLY', 'Sally (sales)', 'supervisor', '{}') on conflict do nothing;
select set_look_up('sally-qc@example.com');
insert into defect_types (department, label, active) select 'assembly_qc', 'Failed QC', true
 where not exists (select 1 from defect_types where department = 'assembly_qc' and label = 'Failed QC' and active);
insert into jobs (monday_item_id, project_id, name, is_active, phase, delivery_date, handed_off)
  values (-870001, 'PROJ-08701', 'QC floor db', true, 'In Production', local_today(), true);
insert into work_orders (job_id, version, is_current) select id, 1, true from jobs where project_id = 'PROJ-08701';
insert into sheets (work_order_id, sheet_number, qty, item_code, spec_hash)
  select w.id, 1, 2, 'CT-01', 'h1' from work_orders w join jobs j on j.id = w.job_id where j.project_id = 'PROJ-08701';
insert into sheet_progress (sheet_id, department, qty_required, qty_done)
  select s.id, 'assembly_qc', 2, 0 from sheets s join work_orders w on w.id = s.work_order_id join jobs j on j.id = w.job_id where j.project_id = 'PROJ-08701';
insert into storage.objects (bucket_id, name, metadata) values
  ('photos', 'PROJ-08701/7a7a7a7a-0000-4000-8000-000000000001.jpg', '{"size": 2001}'),
  ('photos', 'PROJ-08701/7a7a7a7a-0000-4000-8000-000000000002.jpg', '{"size": 2002}'),
  ('photos', 'PROJ-08701/7a7a7a7a-0000-4000-8000-000000000003.jpg', '{"size": 2003}'),
  ('photos', 'PROJ-08701/7a7a7a7a-0000-4000-8000-000000000004.jpg', '{"size": 2004}'),
  ('photos', 'PROJ-08701/7a7a7a7a-0000-4000-8000-000000000005.jpg', '{"size": 2005}');
SQL
$P -f /tmp/qdb_setup.sql >/dev/null 2>&1
JOB=$($P -c "select id from jobs where project_id = 'PROJ-08701'")
PH=7a7a7a7a-0000-4000-8000-00000000000
PNG="data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg=="

# ---- 1. the switch
site=$($P -c "select which_database()"); on=$($P -c "select qc_on()")
o=$(as $LUKE "select qc_switch(true)")
[ "$on" = "$([ "$site" = "test" ] && echo t || echo f)" ] && refused "$o" \
  && pass "The switch starts $([ "$on" = t ] && echo on || echo off) on a $site database; qc_switch() is refused through the API, even for a manager" \
  || fail "switch: site $site, on $on, manager: $o"
$P -c "select qc_switch(true)" >/dev/null

# ---- 2. signatures: kept once, private
s1=$(as $KP "select qc_signature_save('7b7b7b7b-0000-4000-8000-000000000001', '$PNG') ->> 'ok'")
s2=$(as $KP "select qc_signature_save('7b7b7b7b-0000-4000-8000-000000000001', '$PNG') ->> 'already'")
kp=$(as $KP "select count(*) from qc_signatures"); lk=$(as $LUKE "select count(*) from qc_signatures where user_id = '$KP'")
mk=$(as $MIKE "select count(*) from qc_signatures"); sl=$(as $SALLY "select count(*) from qc_signatures"); nb=$(as $NOBODY "select count(*) from qc_signatures")
m1=$(as $MIKE "select qc_signature_save(gen_random_uuid(), '$PNG')")
t=$(as $KP "select qc_tablet() ->> 'on', (qc_tablet() ->> 'signed_at') is not null")
[ "$s1" = "true" ] && [ "$s2" = "true" ] && [ "$kp" = "1" ] && [ "$lk" = "1" ] && [ "$mk" = "0" ] && [ "$sl" = "0" ] && [ "$nb" = "0" ] && refused "$m1" && [ "$t" = "true|t" ] \
  && pass "KP keeps his signature (sent twice, kept once) and reads it; the office reads it; Mike, a look-up login and a login with no profile read none; Mike can't keep one; qc_tablet() says on and signed" \
  || fail "signatures: $s1 $s2 kp $kp luke $lk mike $mk sally $sl nobody $nb / $m1 / $t"

# ---- 3. nobody writes the four tables
w=0
for q in "insert into qc_signatures (client_id, user_id, png) values (gen_random_uuid(), '$KP', '$PNG')" "update qc_signatures set replaced_at = now() where true" \
         "delete from qc_signatures where true" "insert into qc_baseline (job_id, sheet_number, spec_key, counted) values ('$JOB', 1, 'h1', 2)" \
         "update qc_switch set is_on = false where id" "insert into qc_record_files (job_id, rev, fingerprint, file_name) values ('$JOB', 9, 'x', 'x')"; do
  o=$(as $LUKE "$q"); refused "$o" && w=$((w+1)); done
[ "$w" = "6" ] && pass "Nobody writes the four new tables directly, not even a manager (6 of 6 refused)" || fail "table writes refused: $w of 6"
# the switch and the hand-count table are the office's to read: the pages ask qc_tablet(), and a sales look-up login reads neither
$P -c "insert into qc_baseline (job_id, sheet_number, spec_key, counted) values ('$JOB', 9, 'zz', 1)" >/dev/null
rs="$(as $SALLY "select count(*) from qc_switch")/$(as $SALLY "select count(*) from qc_baseline")/$(as $KP "select count(*) from qc_baseline")/$(as $LUKE "select count(*) from qc_switch")/$(as $LUKE "select count(*) from qc_baseline")"
$P -c "delete from qc_baseline where job_id = '$JOB' and sheet_number = 9" >/dev/null
[ "$rs" = "0/0/0/1/1" ] && pass "The switch and the counts made before QC are read by the office only (a sales look-up login and a supervisor read no row); every login still gets qc_tablet()" || fail "reads of qc_switch and qc_baseline (sally/sally/kp/luke/luke): $rs"

# ---- 4. a pass, entered by mistake, a send-back and its re-check, through the API
p1=$(as $KP "select qc_record('7c7c7c7c-0000-4000-8000-000000000001', '$JOB', 1, 1, '[{\"n\":0,\"ok\":true}]', '${PH}1', null) ->> 'passed'")
c1=$($P -c "select qty_done from sheet_progress sp join sheets s on s.id = sp.sheet_id where s.item_code = 'CT-01' and s.spec_hash = 'h1'")
ph=$($P -c "select kind || ' ' || bytes from photos where client_id = '${PH}1'")
v=$(as $LUKE "select qc_void((select id from qc_checks where client_id = '7c7c7c7c-0000-4000-8000-000000000001'), 'wrong piece') ->> 'ok'")
pv=$($P -c "select voided_at is not null from photos where client_id = '${PH}1'"); c2=$($P -c "select qty_done from sheet_progress sp join sheets s on s.id = sp.sheet_id where s.spec_hash = 'h1'")
b=$(as $KP "select qc_record('7c7c7c7c-0000-4000-8000-000000000002', '$JOB', 1, 1, '[{\"n\":0,\"ok\":false,\"note\":\"edge chipped\"}]', null, '[\"${PH}2\"]') ->> 'result'")
sb=$(as $SALLY "select job_lookup('PROJ-08701') #>> '{jobs,0,qc,back}'"); lb=$(as $LUKE "select job_lookup('PROJ-08701') #>> '{jobs,0,qc,back}'"); sp=$(as $SALLY "select job_lookup('PROJ-08701') #>> '{jobs,0,qc,of}'")
[ "$sb" = "0" ] && [ "$lb" = "1" ] && [ "$sp" = "2" ] && pass "While piece 1 is sent back, the office's job page says 1 sent back; a sales look-up login's Job status has QC 0 of 2 and no sent-back count" \
  || fail "sent back as seen: sales '$sb' (of '$sp'), office '$lb'"
r=$(as $KP "select qc_record('7c7c7c7c-0000-4000-8000-000000000003', '$JOB', 1, 1, '[{\"n\":0,\"ok\":true}]', '${PH}3', null) ->> 'passed'")
r2=$(as $KP "select qc_record('7c7c7c7c-0000-4000-8000-000000000004', '$JOB', 1, 2, '[{\"n\":0,\"ok\":true}]', '${PH}4', null) ->> 'passed'")
c3=$($P -c "select qty_done from sheet_progress sp join sheets s on s.id = sp.sheet_id where s.spec_hash = 'h1'")
[ "$p1" = "1" ] && [ "$c1" = "1" ] && [ "$ph" = "qc 2001" ] && [ "$v" = "true" ] && [ "$pv" = "t" ] && [ "$c2" = "0" ] && [ "$b" = "fail" ] && [ "$r" = "1" ] && [ "$r2" = "2" ] && [ "$c3" = "2" ] \
  && pass "Through the API: a pass sets the count and files its photo as a QC photo; entered by mistake takes it back and marks the photo; a send-back, its re-check, and the last piece: 2 of 2" \
  || fail "pass/void/back: $p1 count $c1 photo '$ph' void $v marked $pv count $c2 back $b recheck $r last $r2 count $c3"

# ---- 5. QC n of m: Job status (a look-up login) and the TV (anon); the record and its filing
js=$(as $SALLY "select (job_lookup('PROJ-08701') #>> '{jobs,0,qc,passed}') || ' of ' || (job_lookup('PROJ-08701') #>> '{jobs,0,qc,of}')")
key=$(as $LUKE "select new_tv_link() ->> 'key'")
tv=$(anon "select tv_snapshot('$key') #>> '{qc,PROJ-08701,passed}'")
rd=$(as $LUKE "select (qc_record_data('$JOB') ->> 'complete') || ' ' || jsonb_array_length(qc_record_data('$JOB') -> 'lines')")
kr=$(as $KP "select qc_record_data('$JOB')"); sr=$(as $SALLY "select qc_record_data('$JOB')")
f1=$(as $LUKE "select x ->> 'file_name' from jsonb_array_elements(qc_records_to_file()) x where x ->> 'project_id' = 'PROJ-08701'")
fd=$(as $LUKE "select qc_record_filed('[{\"job_id\":\"$JOB\",\"rev\":1,\"place\":\"onedrive\",\"bytes\":9000},{\"job_id\":\"$JOB\",\"rev\":1,\"place\":\"backup\",\"bytes\":9000}]') ->> 'recorded'")
f2=$(as $LUKE "select count(*) from jsonb_array_elements(qc_records_to_file()) x where x ->> 'project_id' = 'PROJ-08701'")
as $LUKE "select qc_void((select id from qc_checks where client_id = '7c7c7c7c-0000-4000-8000-000000000004'), 'test')" >/dev/null
as $KP "select qc_record('7c7c7c7c-0000-4000-8000-000000000005', '$JOB', 1, 2, '[{\"n\":0,\"ok\":true}]', '${PH}5', null)" >/dev/null
f3=$(as $LUKE "select x ->> 'file_name' from jsonb_array_elements(qc_records_to_file()) x where x ->> 'project_id' = 'PROJ-08701'")
[ "$js" = "2 of 2" ] && [ "$tv" = "2" ] && [ "$rd" = "true 3" ] && refused "$kr" && refused "$sr" && [ "$f1" = "QC record.pdf" ] && [ "$fd" = "2" ] && [ "$f2" = "0" ] && [ "$f3" = "QC record r2.pdf" ] \
  && pass "Job status (a look-up login) says QC 2 of 2 and so does the TV (anon); Luke opens the record (complete, 3 lines: the mistaken pass left out), KP and Sally can't; the save is given QC record.pdf, records it filed, then QC record r2.pdf after a change" \
  || fail "progress/record: js '$js' tv '$tv' record '$rd' kp '$kr' sally '$sr' files '$f1' $fd '$f2' '$f3'"
$P -c "select qc_switch(false)" >/dev/null
js=$(as $SALLY "select coalesce(job_lookup('PROJ-08701') #> '{jobs,0,qc}', 'null'::jsonb)"); tv=$(anon "select coalesce(tv_snapshot('$key') -> 'qc', 'null'::jsonb)")
[ "$js" = "null" ] && [ "$tv" = "null" ] && pass "With QC switched off, Job status and the TV show nothing about QC" || fail "switched off: job status $js, tv $tv"

# ---- 6. the old database: live's files, then this build's, each twice; the four replaced files stop
TEMPLATE=sync_base_old bash $B/fresh.sh >/dev/null
if $P -c "select to_regprocedure('public.check_qc_floor()') is not null" | grep -q t; then
  echo "SKIP On the old database the file runs twice after this build's other files: qc_floor.sql is live since 15 Dec, so the old database has it (last shown 14 Dec)"
else
ok=1; for f in install_log.sql dragon_parts.sql lumber.sql qc_floor.sql metal_nest.sql metal_cut.sql; do   # 14 Dec: with the files listed after it, so whats_installed() has nothing missing (metal_cut.sql: 14 Dec, later)
  [ -f "$SQL/$f" ] || continue
  $PG -d sync -1 -v ON_ERROR_STOP=1 -f "$SQL/$f" >/tmp/qdb_old.log 2>&1 || { ok=0; echo "  $f: $(grep ERROR /tmp/qdb_old.log | head -1)"; }
  $PG -d sync -1 -v ON_ERROR_STOP=1 -f "$SQL/$f" >/tmp/qdb_old.log 2>&1 || { ok=0; echo "  $f again: $(grep ERROR /tmp/qdb_old.log | head -1)"; }
done
bad=$($P -c "select count(*) from whats_installed() where result <> 'PASS'"); chk=$($P -c "select count(*) filter (where result = 'PASS') || '/' || count(*) from check_qc_floor()")
[ "$ok" = "1" ] && [ "$bad" = "0" ] && [ "$chk" = "13/13" ] && pass "On the old database the file runs twice after this build's other files; whats_installed() all PASS; check_qc_floor() 13/13" \
  || fail "old database: loaded $ok, $bad not PASS, check $chk"
fi
stops=0; for f in qc_checklist.sql job_items.sql which_database.sql short_names.sql; do
  src=/home/claude/sf/test/sql/$f; [ -f "$SQL/$f" ] && src="$SQL/$f"
  $PG -d sync -1 -v ON_ERROR_STOP=1 -f "$src" >/tmp/qdb_stop.log 2>&1; grep -q "nothing was changed" /tmp/qdb_stop.log && stops=$((stops+1)); done
[ "$stops" = "4" ] && pass "qc_checklist.sql, job_items.sql, which_database.sql and short_names.sql now stop, nothing changed" || fail "files that stop: $stops of 4"

# ---- 7. each line of check_qc_floor() fails when what it guards is broken
brk() { # brk <line> <what> <sql>
  TEMPLATE=sync_base_new bash $B/fresh.sh >/dev/null; $P -v ON_ERROR_STOP=1 -c "$3" >/tmp/qdb_brk.log 2>&1 || { fail "line $1 ($2): the break didn't apply: $(tail -1 /tmp/qdb_brk.log)"; return; }
  f=$($P -c "select string_agg(step::text, ',' order by step) from check_qc_floor() where result <> 'PASS'")
  echo ",$f," | grep -q ",$1," && pass "check_qc_floor() line $1 catches $2 (failing: $f)" || fail "check_qc_floor() line $1 didn't catch $2 (failing: ${f:-none})"; }
fn() { echo "do \$b\$ begin execute replace(pg_get_functiondef('$1'::regprocedure), \$r\$$2\$r\$, \$r\$$3\$r\$); end \$b\$"; }
brk 1 "a login allowed to write signatures" "grant insert on qc_signatures to authenticated"
brk 1 "a table without the has-a-profile rule" "drop policy profile_first on qc_record_files"
brk 2 "a helper any login can run" "grant execute on function qc_progress(uuid, boolean) to authenticated"
brk 2 "the switch open to logins" "grant execute on function qc_switch(boolean) to authenticated"
brk 3 "the switch allowed through the API" "$(fn 'qc_switch(boolean)' "if not (auth.uid() is null and session_user in ('postgres', 'supabase_admin')) then" 'if false then')"
brk 3 "switching on without noting the hand counts" "$(fn 'qc_switch(boolean)' 'if coalesce(p_on, false) then n := qc_baseline_take(); end if;' '')"
brk 4 "every login reading every signature" "drop policy read_qc_signatures on qc_signatures; create policy read_qc_signatures on qc_signatures for select to authenticated using (true)"
brk 4 "Finishing keeping a QC signature" "$(fn 'qc_signature_save(uuid, text)' "if not owns_dept('assembly_qc') then" 'if false then')"
brk 5 "a pass that doesn't make its photo a QC photo" "drop trigger qc_check_photo on qc_checks"
brk 5 "QC photos named like load-out pictures" "do \$b\$ begin execute 'create or replace view v_filing with (security_invoker = true) as ' || replace(pg_get_viewdef('v_filing'::regclass), \$r\$WHEN 'qc'::text THEN 'QC'::text\$r\$, ''); end \$b\$"
brk 6 "a line taking the newest signature, not the one it was signed with" "$(fn 'qc_sig_for(uuid, timestamp with time zone)' 'where user_id = p_user and saved_at <= p_at order by' 'where user_id = p_user order by')"
brk 7 "the count ignoring the pieces counted by hand" "$(fn 'qc_set_count(uuid, integer, integer, boolean)' "v_base := coalesce(" "v_base := 0 * coalesce(")"
brk 8 "Job status without QC" "$(fn 'job_status_json(uuid, boolean)' "jsonb_build_object('qc', qc_progress(p_job, not p_look))" "'{}'::jsonb")"
brk 8 "QC n of m shown while QC is off" "$(fn 'qc_progress(uuid, boolean)' 'case when not qc_on() or count(*) = 0' 'case when count(*) = 0')"
brk 9 "the TV's QC while QC is off" "$(fn 'tv_snapshot(text)' '  if qc_on() then' '  if true then')"
brk 9 "the TV without QC" "$(fn 'tv_snapshot(text)' '  if qc_on() then' '  if false then')"
brk 10 "the record open to any login" "$(fn 'qc_record_data(uuid)' "if not office_ok() then raise exception 'Only the office can open a QC record.'" "if false then raise exception 'Only the office can open a QC record.'")"
brk 10 "the record leaving out the pieces counted by hand" "$(fn 'qc_record_data(uuid)' 'where b.job_id = p_job and b.counted > 0) x;' 'where false) x;')"
brk 11 "a change filed over the first record instead of r2" "$(fn 'qc_records_to_file()' 'if v_last.onedrive_bytes is null and v_last.backup_bytes is null then' 'if true then')"
brk 11 "a mistaken pass whose photo isn't marked" "$(fn 'qc_check_photo()' 'elsif new.voided_at is not null and old.voided_at is null' 'elsif false')"
brk 12 "a changed drawing keeping its QC" "$(fn 'qc_progress(uuid, boolean)' "and coalesce(c.spec_hash, '') = s.spec_key and c.result = 'pass'" "and c.result = 'pass'")"
brk 13 "a sales look-up login shown the pieces sent back" "$(fn 'job_status_json(uuid, boolean)' 'qc_progress(p_job, not p_look)' 'qc_progress(p_job, true)')"
