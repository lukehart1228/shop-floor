#!/bin/bash
# Metal-Cut, the database (14 Dec, metal_cut.sql), through the login path (authenticator, as Supabase's API connects, with
# safeupdate):
#   - the switch: off for live (on for a database marked test); metal_cut_switch() and set_metal_cut_login() refused
#     through the API, even for a manager
#   - go-live in the SQL Editor: the seed's jobs in production skip Metal-Cut (Monday's Metal Status unread, or Welding),
#     but one at Ready for cut goes through it (15 Dec); a job not yet in production gets a Metal-Cut count beside each
#     Metal count; a job uploaded through the API (Luke) after it does too
#   - the Metal-Cut login made by set_metal_cut_login(): counts Metal-Cut (Willie can't), and Willie's Metal gets what it
#     counted; it gets the Bend-Tech's machine files, picks one up, opens the nesting; metal_cut_status() and
#     metal_cut_dragon() for it, Luke, Willie and a login with no profile
#   - 15 Dec: the Bend-Tech's own machine login made the Metal-Cut login (the Dragon's computer keeps its sign-in): a
#     profile in Metal-Cut, still the Bend-Tech's through the API, its machine_logins row kept
#   - on the old database (live's files, then this build's) the file runs twice, whats_installed() all PASS, the check
#     full, and the files it replaces stop
#   - each line of check_metal_cut() fails when what it guards is broken, one break at a time
# Needs sync_base_new (with the file) and sync_base_old. F=<the file>, SQL=<the new sql folder>.
PG="psql -h /tmp/pg -p 5433 -U postgres -q -At -v ON_ERROR_STOP=0"
P="$PG -d sync"
B=/home/claude/sf/base
F=${F:-/home/claude/sf/out/sql/metal_cut.sql}; SQL=${SQL:-/home/claude/sf/out/sql}
pass() { echo "PASS $1"; }; fail() { echo "FAIL $1"; }
LUKE=22222222-2222-2222-2222-222222222222; WILLIE=55555555-5555-5555-5555-555555555555
MC=1f1f1f1f-0000-4000-8000-000000000001; NOBODY=1f1f1f1f-0000-4000-8000-000000000002; BT=1f1f1f1f-0000-4000-8000-000000000003
as() { # as <uuid> <sql>: the way the API does it; prints rows and ERROR lines
  printf "set role authenticated; select set_config('request.jwt.claims', '{\"sub\":\"%s\",\"role\":\"authenticated\"}', false) \\\\g /dev/null\n%s\n" "$1" "$2" > /tmp/mcdb_as.sql
  psql -h /tmp/pg -p 5433 -U authenticator -d sync -q -At -v ON_ERROR_STOP=0 -f /tmp/mcdb_as.sql 2>&1 | grep -v "^CONTEXT\|^LINE\|^ *\^\|^PL/pgSQL"; }
refused() { echo "$1" | grep -q -E "ERROR: .*(permission denied|Only |insufficient|not allowed|isn't allowed)"; }
SHEET='{"sheet_number": 1, "qty": 4, "item_code": "MC-01", "species": "Ash", "shape": "Rectangle", "width": "30\"", "length": "60\"", "departments": ["metal", "assembly_qc"]}'

TEMPLATE=sync_base_new bash $B/fresh.sh >/dev/null || { fail "fresh database"; exit 1; }
cat > /tmp/mcdb_setup.sql <<SQL
insert into auth.users (id, email) values ('$MC', 'metalcut-db@example.com'), ('$NOBODY', 'nobody-mc@example.com') on conflict do nothing;
insert into jobs (monday_item_id, project_id, name, is_active, phase, delivery_date, handed_off, monday_stages)
  values (-872001, 'PROJ-08721', 'Metal-Cut db: not yet in production', false, 'Pre-Production', local_today() + 40, false, '{"metal": "Ready for cut"}');
select upload_work_order(jsonb_build_object('project_id', 'PROJ-08721', 'project_name', 'Metal-Cut db', 'sheets', jsonb_build_array('$SHEET'::jsonb))) ->> 'ok';
SQL
$P -f /tmp/mcdb_setup.sql >/dev/null 2>&1

# ---- 1. the switch
site=$($P -c "select which_database()"); on=$($P -c "select metal_cut_on()")
o=$(as $LUKE "select metal_cut_switch(true)"); o2=$(as $LUKE "select set_metal_cut_login('metalcut-db@example.com')")
[ "$site" = live ] && [ "$on" = f ] && refused "$o" && refused "$o2" \
  && pass "The switch starts off on a live database; metal_cut_switch() and set_metal_cut_login() are refused through the API, even for a manager" \
  || fail "switch: site $site, on $on; through the API: '$o' '$o2'"

# ---- 2. go-live (15 Dec: a job in production not cut yet goes through Metal-Cut; past cutting, it stays in Metal)
$P -c "update jobs set monday_stages = coalesce(monday_stages, '{}'::jsonb) || '{\"metal\": \"Ready for cut\"}' where project_id = 'PROJ-00501'; update jobs set monday_stages = coalesce(monday_stages, '{}'::jsonb) || '{\"metal\": \"Welding\"}' where project_id = 'PROJ-00502'" >/dev/null
active=$($P -c "select count(*) - 1 from jobs j where j.is_active and exists (select 1 from work_orders w where w.job_id = j.id and w.is_current)")
msg=$($P -c "select metal_cut_switch(true)")
sk=$($P -c "select count(*) from metal_cut_skip k join jobs j on j.id = k.job_id where j.is_active")
mcin=$($P -c "select count(*) from sheet_progress c join sheets s on s.id = c.sheet_id join work_orders w on w.id = s.work_order_id and w.is_current join jobs j on j.id = w.job_id where c.department = 'metal_cut' and j.project_id not in ('PROJ-08721', 'PROJ-00501')")
rfc=$($P -c "select count(*) || '/' || (select count(*) from sheet_progress m join sheets s on s.id = m.sheet_id join work_orders w on w.id = s.work_order_id and w.is_current join jobs j on j.id = w.job_id where m.department = 'metal' and j.project_id = 'PROJ-00501') from sheet_progress c join sheets s on s.id = c.sheet_id join work_orders w on w.id = s.work_order_id and w.is_current join jobs j on j.id = w.job_id where c.department = 'metal_cut' and j.project_id = 'PROJ-00501'")
mcb=$($P -c "select c.qty_required || '/' || c.qty_done from sheet_progress c join sheets s on s.id = c.sheet_id join work_orders w on w.id = s.work_order_id and w.is_current join jobs j on j.id = w.job_id where c.department = 'metal_cut' and j.project_id = 'PROJ-08721'")
pre=$($P -c "select predecessor from departments where key = 'metal'"); again=$($P -c "select metal_cut_switch(true)")
[ "$active" -gt 0 ] && [ "$sk" = "$active" ] && [ "$mcin" = 0 ] && [ "$rfc" = "2/2" ] && [ "$mcb" = "4/0" ] && [ "$pre" = metal_cut ] && echo "$again" | grep -q "already on" \
  && pass "Go-live: the seed's $active jobs in production past cutting (Welding, or Monday unread) skip Metal-Cut; the one at Ready for cut gets a Metal-Cut count on each of its 2 metal sheets; the job not yet in production gets Metal-Cut 0 of 4; Metal waits on Metal-Cut; switching on again changes nothing" \
  || fail "go-live: in production past cutting $active, skipped $sk, rows on others $mcin, Ready for cut job '$rfc', waiting job '$mcb', Metal waits on '$pre', again '$again' ($msg)"
u=$(as $LUKE "select upload_work_order(jsonb_build_object('project_id', 'PROJ-08722', 'project_name', 'Metal-Cut db new', 'sheets', jsonb_build_array('$SHEET'::jsonb))) ->> 'ok'")
nu=$($P -c "select count(*) from sheet_progress c join sheets s on s.id = c.sheet_id join work_orders w on w.id = s.work_order_id and w.is_current join jobs j on j.id = w.job_id where c.department = 'metal_cut' and j.project_id = 'PROJ-08722'")
[ "$u" = true ] && [ "$nu" = 1 ] && pass "A job Luke uploads through the API after go-live gets a Metal-Cut count beside its Metal count" || fail "upload: '$u', Metal-Cut rows $nu"
$P -c "update jobs set is_active = true, phase = 'In Production', handed_off = false, monday_stages = '{\"metal\": \"Ready for cut\"}', monday_item_id = coalesce(monday_item_id, -872002) where project_id in ('PROJ-08721', 'PROJ-08722')" >/dev/null

# ---- 3. the Metal-Cut login counts; Metal gets it
l=$($P -c "select set_metal_cut_login('metalcut-db@example.com')")
PC=$($P -c "select c.id from sheet_progress c join sheets s on s.id = c.sheet_id join work_orders w on w.id = s.work_order_id and w.is_current join jobs j on j.id = w.job_id where c.department = 'metal_cut' and j.project_id = 'PROJ-08722'")
SID=$($P -c "select sheet_id from sheet_progress where id = '$PC'")
fl=$(as $MC "select count(*) from v_floor_sheets where department = 'metal_cut' and sheet_id = '$SID'")
w=$(as $WILLIE "select set_count('$PC', 1)"); c=$(as $MC "select (set_count('$PC', 3)) is not null")
r=$(as $WILLIE "select ready || ' ' || coalesce(array_to_string(waiting_on, ','), '') from v_ready_to_work where department = 'metal' and sheet_id = '$SID'")
held=$(as $MC "select count(*) from v_ready_to_work where department = 'metal_cut' and held_for_handoff")
$P -c "update jobs set monday_stages = '{\"metal\": \"Work Order Received\"}' where project_id = 'PROJ-08721'" >/dev/null
held2=$(as $MC "select string_agg(j.project_id, ',') from v_ready_to_work v join jobs j on j.id = v.job_id where v.department = 'metal_cut' and v.held_for_handoff")
echo "$l" | grep -q "is the Metal-Cut login" && [ "$fl" = 1 ] && refused "$w" && [ "$c" = t ] && [ "$r" = "3 " ] && [ "$held" = 0 ] && [ "$held2" = PROJ-08721 ] \
  && pass "The Metal-Cut login sees its sheet and counts it (3 of 4); Willie can't count Metal-Cut; Willie's Metal has 3 ready though Monday says not handed off; a job at Work Order Received is held from Metal-Cut until Ready for cut" \
  || fail "counting: login '$l', floor rows $fl, Willie '$w', count '$c', Metal ready '$r', held $held then '$held2'"

# ---- 4. the Dragon's side
FID=1f1f1f1f-1111-4000-8000-000000000001
$P -c "insert into machine_files (id, project_id, item_id, part, machine, rev, file_name, path, size_bytes, sha256, uploaded_by, stored_at) values ('$FID', 'PROJ-08722', 'MC-01', 'Leg', 'bendtech', 1, 'PROJ-08722_MC-01_Leg_r1.btdp', 'bendtech/mc1', 1000, repeat('e5', 32), '$LUKE', now())" >/dev/null
$P -c "select metal_nest_switch(true)" >/dev/null
$P -c "insert into metal_tubes (material_name) values ('MC db tube') on conflict do nothing; insert into metal_parts (project_id, item_id, part, file_id, file_name, rev, sha256, part_name, material_name, length_in, qty_needed, plain, labelled, read_by_name) values ('PROJ-08722', 'MC-01', 'Leg', '$FID', 'PROJ-08722_MC-01_Leg_r1.btdp', 1, repeat('e5', 32), 'Leg', 'MC db tube', 29, 16, true, false, 'test')" >/dev/null
m=$(as $MC "select my_machine() || ' ' || (select count(*) from machine_files where id = '$FID')")
pk=$(as $MC "select (machine_file_picked_up('$FID', repeat('e5', 32))) is not null")
got=$($P -c "select picked_up_at is not null from machine_files where id = '$FID'")
bd=$(as $MC "select metal_board() ->> 'who'")
st=$(as $MC "select metal_cut_status()::text"); stl=$(as $LUKE "select metal_cut_status()::text"); stw=$(as $WILLIE "select metal_cut_status()::text")
dg=$(as $MC "select x ->> 'needed' from jsonb_array_elements(metal_cut_dragon() -> 'sheets') x where x ->> 'sheet_id' = '$SID'")
dgl=$(as $LUKE "select jsonb_array_length(metal_cut_dragon() -> 'sheets') > 0"); dgw=$(as $WILLIE "select metal_cut_dragon()"); dgn=$(as $NOBODY "select metal_cut_dragon()")
mw=$(as $WILLIE "select coalesce(my_machine(), 'none') || ' ' || (select count(*) from machine_files where id = '$FID')")
[ "$m" = "bendtech 1" ] && [ "$pk" = t ] && [ "$got" = t ] && [ "$bd" = machine ] && [ "$mw" = "none 0" ] \
  && pass "The Metal-Cut login is the Bend-Tech's: it reads the Dragon's file, picks it up (safeupdate) and opens the nesting as the machine; Willie gets no machine and no file" \
  || fail "machine: '$m', picked up '$pk' $got, board '$bd', Willie '$mw'"
echo "$st" | grep -q '"on": true' && echo "$st" | grep -q '"files": true' && echo "$st" | grep -q '"dragon": true' && echo "$stl" | grep -q '"files": false' && echo "$stl" | grep -q '"dragon": true' \
  && echo "$stw" | grep -q '"dragon": false' && [ "$dg" = 16 ] && [ "$dgl" = t ] && refused "$dgw" && refused "$dgn" \
  && pass "metal_cut_status(): the Metal-Cut login gets Files and the Dragon's counts, Luke the counts only, Willie neither; metal_cut_dragon() gives the sheet its 16 parts, refuses Willie and a login with no profile" \
  || fail "status: mc $st, luke $stl, willie $stw; dragon '$dg' luke '$dgl' willie '$dgw' nobody '$dgn'"

# ---- 4b. the Bend-Tech's own login as the Metal-Cut login
$P -c "insert into auth.users (id, email) values ('$BT', 'bendtech-db@example.com') on conflict do nothing; select machine_allow('bendtech-db@example.com', 'bendtech')" >/dev/null
b0=$(as $BT "select coalesce(my_machine(), 'none')")
bl=$($P -c "select set_metal_cut_login('bendtech-db@example.com')")
b1=$(as $BT "select my_machine() || ' ' || (metal_cut_status() ->> 'files') || ' ' || (select count(*) from machine_files where id = '$FID')")
bp=$($P -c "select role || ' ' || array_to_string(departments, ',') || ' ' || (select count(*) from machine_logins where user_id = '$BT') from profiles where id = '$BT'")
[ "$b0" = bendtech ] && echo "$bl" | grep -q "was the Bend-Tech's machine login" && [ "$b1" = "bendtech true 1" ] && [ "$bp" = "supervisor metal_cut 1" ] \
  && pass "The Bend-Tech's own login made the Metal-Cut login: a supervisor in Metal-Cut, still the Bend-Tech's through the API (Files on, the Dragon's file readable), its machine_logins row kept" \
  || fail "Bend-Tech login: before '$b0', '$bl', after '$b1', profile '$bp'"

# ---- 5. off again
$P -c "update jobs set handed_off = true where project_id = 'PROJ-08722'" >/dev/null     # off, Metal is held for the handoff again, as before
o=$($P -c "select metal_cut_switch(false)"); pre=$($P -c "select coalesce(predecessor, 'none') from departments where key = 'metal'")
kept=$($P -c "select qty_done from sheet_progress where id = '$PC'")
r=$(as $WILLIE "select ready from v_ready_to_work where department = 'metal' and sheet_id = '$SID'")
[ "$pre" = none ] && [ "$kept" = 3 ] && [ "$r" = 4 ] && pass "Off again: Metal waits on nothing (handed off: 4 ready), and Metal-Cut's 3 is kept" || fail "off: Metal waits on '$pre', kept '$kept', Metal ready '$r' ($o)"
$P -c "select metal_cut_switch(true)" >/dev/null
f=$($P -c "select count(*) from check_metal_cut() where result = 'PASS'")
n=$($P -c "select count(*) from check_metal_cut()")
[ "$f" = "$n" ] && pass "check_metal_cut() $f/$n on this database after all that" || fail "check_metal_cut() $f/$n"

# ---- 6. the old database: live's files, then this build's, each twice as one transaction
TEMPLATE=sync_base_old bash $B/fresh.sh >/dev/null
INST=$($P -c "select string_agg(file, ' ') from sql_file_runs")
ok=1; out=""
for x in $(awk -F'`' '/^\| [0-9]+ \|/{print $2}' $SQL/README.md); do
  echo " $INST " | grep -q " $x " && continue
  f=$SQL/$x; [ -f "$f" ] || f=/home/claude/sf/test/sql/$x
  for i in 1 2; do r=$($P -1 -f "$f" 2>&1 | grep -E "ERROR|FAIL" | head -2); [ -n "$r" ] && { ok=0; out="$out $x($i): $r"; }; done
done
wi=$($P -c "select count(*) filter (where result <> 'PASS') from whats_installed()")
cf=$($P -c "select count(*) filter (where result = 'PASS') || '/' || count(*) from check_metal_cut()")
stops=""; for x in delivery_extras.sql partial_sends.sql pace.sql qc_floor.sql catch_up.sql machine_files.sql finish_by.sql; do
  r=$($P -1 -f /home/claude/sf/test/sql/$x 2>&1 | grep -c "Stop — nothing was changed"); [ "$r" -ge 1 ] || stops="$stops $x"; done
[ $ok = 1 ] && [ "$wi" = 0 ] && [ "$cf" = 13/13 ] && [ -z "$stops" ] \
  && pass "On the old database: the build's files after live's, each twice as one transaction; whats_installed() all PASS; check_metal_cut() 13/13; the seven files it replaces now stop" \
  || fail "old database: errors '$out', whats_installed not PASS $wi, check $cf, not stopping:$stops"

# ---- 7. each line of check_metal_cut() fails when what it guards is broken
TEMPLATE=sync_base_new bash $B/fresh.sh >/dev/null
brk() { # brk <step> <what> <sql>: the break inside a transaction, the check's line read, then undone
  printf "begin;\n%s\nselect result from check_metal_cut() where step = %s;\nrollback;\n" "$3" "$1" > /tmp/mcdb_brk.sql
  r=$($P -f /tmp/mcdb_brk.sql 2>&1 | grep -E "^(PASS|FAIL)$|ERROR" | tail -1)
  [ "$r" = FAIL ] && pass "Line $1 catches: $2" || fail "line $1 didn't catch: $2 (got '$r')"; }
fn() { # fn <name pattern> <sed expression>: the function from the file with one change, as SQL
  python3 - "$F" "$1" "$2" <<'PY'
import re,sys
src=open(sys.argv[1]).read(); name=sys.argv[2]; a,b=sys.argv[3].split('|||')
m=re.search(r'(create or replace (function|view) '+name+r'\b.*?\n(\$\$;|\) g;|end \$function\$;))', src, re.S|re.I)
body=m.group(1); assert a in body, a; print(body.replace(a,b,1))
PY
}
brk 1 "a table without the profile-first rule" "drop policy profile_first on metal_cut_skip;"
brk 2 "Metal waiting on Metal-Cut while it is off" "update departments set predecessor = 'metal_cut' where key = 'metal';"
brk 3 "the switch run through the API" "grant execute on function metal_cut_switch(boolean) to authenticated;"
brk 4 "go-live that skips no job" "$(fn metal_cut_go "     where exists (select 1 from work_orders w where w.job_id = j.id and w.is_current)|||     where false and exists (select 1 from work_orders w where w.job_id = j.id and w.is_current)")"
brk 4 "go-live that sends every job in production through Metal-Cut" "create or replace function metal_cut_not_cut_yet(p_label text) returns boolean language sql immutable as \$\$ select true \$\$;"
brk 4 "go-live that skips jobs not cut yet" "create or replace function metal_cut_not_cut_yet(p_label text) returns boolean language sql immutable as \$\$ select false \$\$;"
brk 5 "uploads that ignore the skip list" "$(fn upload_work_order "if metal_cut_applies(v_job) and|||if metal_cut_on() and")"
brk 6 "Metal-Cut not waiting for Ready for cut" "create or replace function metal_cut_waits_on_monday(p_label text) returns boolean language sql immutable as \$\$ select false \$\$;"
brk 7 "a change order that forgets Metal-Cut's count" "$(fn upload_work_order "where sheet_id = v_prev_sheet and department = 'metal_cut';|||where sheet_id = v_prev_sheet and department = 'nope';")"
brk 8 "the catch-up reading Welding as nothing" "$(fn suggest_stage_departments "then array['metal_cut']|||then '{}'::text[]")"
brk 9 "the Metal-Cut login no longer the Bend-Tech's" "$(sed -n '/^create or replace function my_machine()/,/^\$\$;/p' /home/claude/sf/test/sql/machine_files.sql)"
brk 10 "the Dragon's counts open to any login" "$(fn metal_cut_dragon "if metal_who() is null then|||if false then")"
brk 11 "a manager made the Metal-Cut login" "$(fn set_metal_cut_login "if v.role in ('manager', 'admin') then raise|||if false then raise")"
brk 11 "the Homag's login made the Metal-Cut login" "$(fn set_metal_cut_login "where user_id = v_user and machine <> 'bendtech') and v.id is null then|||where user_id = v_user and machine <> 'homag') and v.id is null then")"
brk 11 "the Bend-Tech's login refused" "$(fn set_metal_cut_login "where user_id = v_user and machine <> 'bendtech') and v.id is null then|||where user_id = v_user) and v.id is null then")"
brk 12 "Metal-Cut counted in square feet" "$(sed -n '/^create or replace view v_pace_units as/,/^) sz;/p' /home/claude/sf/test/sql/pace.sql)"
brk 13 "switching off that leaves Metal waiting" "$(fn metal_cut_go "update departments set predecessor = null where key = 'metal' and predecessor = 'metal_cut';|||null;")"
