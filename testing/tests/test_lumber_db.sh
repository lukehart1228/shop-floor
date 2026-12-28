#!/bin/bash
# lumber.sql (12 Dec, lumber pulls build 1), through the login path (authenticator, as Supabase's API connects, with safeupdate):
#   - the Lumber login: made by set_lumber_login() (which refuses a manager, a floor supervisor and a look-up login); it reads
#     what the page needs, records pulls only through the functions, and can't touch the managers' lists, the export or counts
#   - a floor supervisor, a look-up login and a login with no profile get nothing; a manager keeps the lists and reads the export
#   - a cut list sent twice is kept once; Undo and Entered by mistake run through the API (safeupdate: every update says which rows)
#   - the switches: on for a database marked test, off for live, and a second run never changes one Luke has set
#   - the file twice on the old database (after dragon_parts.sql) leaves whats_installed() all PASS
#   - each of check_lumber()'s lines fails when what it guards is broken, one break at a time
#   - (12 Dec, the page) the lists carry each sheet's page picture; That's all there was with a rack pull, and its Undo;
#     the lumber tablet counts as a floor device in devices() and check_everything()
#   - (13 Dec, part D, the office side) the Lumber login can't give a delivery its range or read the buying estimate; only a
#     manager reads lumber_buying(); check_lumber() lines 15 (deliveries by bundle range) and 16 (the buying estimate) broken three ways each
#   - (14 Dec, the Lumber tab) check_lumber() line 22 broken four ways: the page closed to a login given the tab, the tab shown with the
#     inventory switch off, set_lumber_tab() giving a manager the tab, a tab taken away that still works (test_lumber_tab.js has the rest)
# Needs sync_base_new (with the file) and sync_base_old. F=<the file>, SQL=<the new sql folder>.
PG="psql -h /tmp/pg -p 5433 -U postgres -q -At -v ON_ERROR_STOP=0"
P="$PG -d sync"
F=${F:-/home/claude/sf/out/sql/lumber.sql}; SQL=${SQL:-/home/claude/sf/out/sql}
B=/home/claude/sf/base
pass() { echo "PASS $1"; }; fail() { echo "FAIL $1"; }
LUM=1b1b1b1b-0000-4000-8000-000000000001; NOBODY=1b1b1b1b-0000-4000-8000-000000000002; SALLY=1b1b1b1b-0000-4000-8000-000000000003
MIKE=11111111-1111-1111-1111-111111111111; LUKE=22222222-2222-2222-2222-222222222222; DONNIE=44444444-4444-4444-4444-444444444444
as() { # as <uuid> <sql>: the way the API does it; prints rows and ERROR lines
  printf "set role authenticated; select set_config('request.jwt.claims', '{\"sub\":\"%s\",\"role\":\"authenticated\"}', false) \\\\g /dev/null\n%s\n" "$1" "$2" > /tmp/ldb_as.sql
  psql -h /tmp/pg -p 5433 -U authenticator -d sync -q -At -v ON_ERROR_STOP=0 -f /tmp/ldb_as.sql 2>&1 | grep -v "^CONTEXT\|^LINE\|^ *\^\|^PL/pgSQL"; }
refused() { echo "$1" | grep -q -E "ERROR: .*(permission denied|lumber page is for|Only a manager|insufficient|not allowed)"; }

TEMPLATE=sync_base_new bash $B/fresh.sh >/dev/null || { fail "fresh database"; exit 1; }
cat > /tmp/ldb_setup.sql <<SQL
insert into auth.users (id, email) values ('$LUM', 'lumber@example.com'), ('$NOBODY', 'nobody@example.com'), ('$SALLY', 'sally@example.com') on conflict do nothing;
insert into profiles (id, full_name, role, departments) values ('$SALLY', 'Sally (sales)', 'supervisor', '{}') on conflict do nothing;
select set_look_up('sally@example.com');
-- a job in production whose sheets go through Milling, so the list has something on it
update jobs set is_active = true, handed_off = true, delivery_date = local_today() + 25 where project_id = 'PROJ-00502';
update sheet_progress set qty_done = 0 where department = 'milling' and sheet_id in (select s.id from sheets s join work_orders w on w.id = s.work_order_id join jobs j on j.id = w.job_id where j.project_id = 'PROJ-00502' and w.is_current);
SQL
$P -f /tmp/ldb_setup.sql >/dev/null 2>&1

# ---- 1. making the Lumber login
o=$($P -c "select set_lumber_login('luke@example.com')" 2>&1); o2=$($P -c "select set_lumber_login('donnie@example.com')" 2>&1); o3=$($P -c "select set_lumber_login('sally@example.com')" 2>&1)
o4=$($P -c "select set_lumber_login('lumber@example.com')" 2>&1)
prof=$($P -c "select full_name||'|'||role||'|'||cardinality(departments) from profiles where id = '$LUM'")
if echo "$o" | grep -q "is a manager" && echo "$o2" | grep -q "works in or looks at a department" && echo "$o3" | grep -q "look-up login" \
   && echo "$o4" | grep -q "now opens the lumber page" && [ "$prof" = "Lumber tablet|supervisor|0" ]; then
  pass "set_lumber_login() makes the Lumber login a profile with no floor department, and refuses a manager, a floor supervisor and a look-up login"
else fail "set_lumber_login(): $o | $o2 | $o3 | $o4 | $prof"; fi
o=$(as $LUKE "select set_lumber_login('lumber@example.com');"); o2=$(as $LUKE "select lumber_switch('inventory', false);")
refused "$o" && refused "$o2" && pass "set_lumber_login() and lumber_switch() run only in the SQL Editor (a manager's login is refused)" || fail "SQL Editor only: $o | $o2"

# ---- 2. what the Lumber login does
o=$(as $LUKE "select (lumber_puller_save(null, 'Sam', true))->>'ok'; select (lumber_puller_save(null, 'Donnie', true))->>'ok';")
[ "$(echo "$o" | grep -c '^true$')" = 2 ] && pass "A manager adds the names of who pulls wood" || fail "manager adds names: $o"
SAM=$($P -c "select id from lumber_pullers where name = 'Sam'")
o=$(as $LUM "select jsonb_array_length(lumber_data()->'queue') > 0, lumber_data()->'who'->>'lumber', jsonb_array_length(lumber_data()->'pullers');")
[ "$o" = "t|true|2" ] && pass "The Lumber login gets the page's data: the tables waiting, who is pulling, and that it is the Lumber login" || fail "lumber_data as Lumber: $o"
q=$(as $LUM "select (q->>'job_id')||' '||(q->>'sheet_number')||' '||(q->'tops'->0->>'from') from jsonb_array_elements(lumber_data()->'queue') q limit 1;")
JOB=${q%% *}; rest=${q#* }; SH=${rest%% *}
[ -n "$JOB" ] && [ "${q##* }" = "sizes" ] && pass "A sheet with no tops from the zip is planned from its own sizes ($q)" || fail "queue tops: $q"
IT=$($P -c "select id from inv_items where list_key = 'lumber' and species = 'Maple' and stock = '6/4'")
LIST=$(cat /proc/sys/kernel/random/uuid); C1=$(cat /proc/sys/kernel/random/uuid)
PULL="select lumber_pull_save('$LIST', jsonb_build_object('puller_id', '$SAM', 'plan_bf', 103.5, 'one_size_bf', 120, 'allowance', 0.15,
  'sheets', jsonb_build_array(jsonb_build_object('job_id', '$JOB', 'sheet_number', $SH)),
  'lines', jsonb_build_array(jsonb_build_object('client_id', '$C1', 'line_no', 1, 'kind', 'pull', 'source', 'bundle', 'item_id', '$IT', 'range_key', '11/12''',
     'board_ft', 12, 'width_in', 69, 'suggested_width_in', 69, 'cut', '[{\"start\":74,\"n\":1}]', 'leftover_in', 66, 'end_action', 'saved', 'end_len_in', 66, 'end_for', 'PROJ-00099 TT')))) ->> 'board_feet';"
o=$(as $LUM "$PULL"); o2=$(as $LUM "$PULL")
n=$($P -c "select count(*)||' '||min(puller_name)||' '||min(by_name) from lumber_pulls where list_id = '$LIST'"); r=$($P -c "select sum(width_in) from lumber_rack where pull_id in (select id from lumber_pulls where list_id = '$LIST')")
[ "$o" = "103.50" ] && [ "$n" = "1 Sam Lumber tablet" ] && [ "$r" = "69" ] && pass "A cut list pulled through the API: 103.5 bd ft, signed by who pulled (Sam) and the login; the 66\" end on the rack; sent twice, kept once" || fail "pull: $o | $o2 | $n | $r"
inq=$(as $LUM "select count(*) from jsonb_array_elements(lumber_data()->'queue') q where q->>'job_id' = '$JOB' and (q->>'sheet_number')::int = $SH;")
[ "$inq" = "0" ] && pass "…and the sheet leaves the list of tables waiting" || fail "sheet still waiting: $inq"
o=$(as $LUM "select (lumber_undo('$LIST'))->>'lines';")
v=$($P -c "select void_kind from lumber_pulls where list_id = '$LIST'"); r=$($P -c "select count(*) from lumber_rack where voided_at is null and pull_id in (select id from lumber_pulls where list_id = '$LIST')")
[ "$o" = "1" ] && [ "$v" = "undo" ] && [ "$r" = "0" ] && pass "Undo through the API (safeupdate on): the line and its offcut are kept, marked undone" || fail "undo: $o | $v | $r"
LIST2=$(cat /proc/sys/kernel/random/uuid); o=$(as $LUM "${PULL//$LIST/$LIST2}" | head -1)
C1b=$($P -c "select count(*) from lumber_pulls where client_id = '$C1'")
[ "$C1b" = "1" ] && echo "$o" | grep -q "ERROR" && pass "A line's id is used once: the same line sent under a new list is refused, not recorded twice" || fail "client id reuse: $o | $C1b"
C2=$(cat /proc/sys/kernel/random/uuid); o=$(as $LUM "${PULL//$C1/$C2}" | sed "s/$LIST/$LIST2/" | head -1)
o=$(as $LUM "$(echo "${PULL//$C1/$C2}" | sed "s/$LIST/$LIST2/")")
ID=$($P -c "select id from lumber_pulls where list_id = '$LIST2'")
o2=$(as $LUM "select (lumber_mistake('line', '$ID', 'wrong table'))->>'lines';")
[ "$o2" = "1" ] && [ "$($P -c "select void_kind||' '||void_reason from lumber_pulls where id = '$ID'")" = "mistake wrong table" ] && pass "Entered by mistake through the API: kept, marked, with the reason" || fail "mistake: $o | $o2"
o=$(as $LUM "select (lumber_rack_save(gen_random_uuid(), jsonb_build_object('puller_id', '$SAM', 'kind', 'added', 'item_id', '$IT', 'len_in', 30, 'width_in', 24)))->>'width_in';
             select (lumber_rack_save(gen_random_uuid(), jsonb_build_object('puller_id', '$SAM', 'kind', 'all_gone', 'item_id', '$IT', 'len_in', 30)))->>'width_in';")
[ "$(echo $o)" = "24.00 0.00" ] && pass "The rack by hand through the API: Add an offcut, then That's all there was empties it" || fail "rack: $o"
o=$(as $LUM "select (lumber_release_save(gen_random_uuid(), jsonb_build_object('item_id', '$IT', 'lead_name', 'Donnie', 'reason', 'Conference top', 'sheets', '[]')))->>'ok';")
[ "$o" = "true" ] && pass "A lead's release of held 13'+ is logged with a name and a reason" || fail "release: $o"
# 12 Dec (the lumber page): what the page reads and writes beyond part A
o=$(as $LUM "select bool_and((q ? 'png_path') and (q ? 'pages_ready')) from jsonb_array_elements(lumber_data()->'queue') q; select bool_and((q ? 'png_path') and (q ? 'pages_ready')) from jsonb_array_elements(lumber_data()->'sheets') q;")
[ "$(echo $o)" = "t t" ] && pass "The list of tables and every sheet carry the page picture's path, so the page shows each sheet's drawing as the tablets do" || fail "png_path: $o"
LIST3=$(cat /proc/sys/kernel/random/uuid)
o=$(as $LUM "select (lumber_rack_save(gen_random_uuid(), jsonb_build_object('puller_id', '$SAM', 'kind', 'added', 'item_id', '$IT', 'len_in', 40, 'width_in', 50)))->>'width_in';
             select (lumber_pull_save('$LIST3', jsonb_build_object('puller_id', '$SAM', 'sheets', jsonb_build_array(jsonb_build_object('job_id', '$JOB', 'sheet_number', $SH)),
               'lines', jsonb_build_array(jsonb_build_object('client_id', gen_random_uuid(), 'kind', 'pull', 'source', 'rack', 'item_id', '$IT', 'rack_len_in', 40, 'width_in', 20, 'all_gone', true)))))->>'ok';")
w1=$($P -c "select coalesce(sum(width_in), 0) from lumber_rack where item_id = '$IT' and len_in = 40 and voided_at is null")
k=$($P -c "select string_agg(kind, ',' order by kind) from lumber_rack where pull_id in (select id from lumber_pulls where list_id = '$LIST3')")
o2=$(as $LUM "select (lumber_undo('$LIST3'))->>'lines';")
w2=$($P -c "select coalesce(sum(width_in), 0) from lumber_rack where item_id = '$IT' and len_in = 40 and voided_at is null")
[ "$(echo $o)" = "50.00 true" ] && [ "$w1" = "0" ] && [ "$k" = "all_gone,used" ] && [ "$o2" = "1" ] && [ "$w2" = "50" ] \
  && pass "A rack line pulled with That's all there was: 20\" used and the other 30\" off the rack with the pull; its Undo puts all 50\" back" || fail "all gone: $o | $w1 | $k | $o2 | $w2"
$P -c "insert into device_versions (device_id, page, version, user_id) values ('lumbertab-0001', 'lumber', '2026-12-12.1', '$LUM'), ('lumbertab-0002', 'lumber', '2099-01-01.1', '$LUM')" >/dev/null
n=$($P -c "select note from devices() where page = 'lumber' and version = '2026-12-12.1'"); c=$($P -c "select detail from check_everything() where check_name = 'Every device on the newest page'")
$P -c "delete from device_versions where device_id like 'lumbertab-%'" >/dev/null
echo "$n" | grep -q "^Older page" && echo "$c" | grep -q "Lumber tablet (2026-12-12.1" && pass "The lumber tablet counts as a floor device: on an older page, devices() and check_everything() say so" || fail "lumber device: $n | $c"
bad=""
for s in "select lumber_puller_save(null, 'X', true);" "select lumber_rule_save('allowance', 0.2);" "select lumber_minimum_save('$IT', 10);" \
         "select set_sheet_tops((select id from work_orders limit 1), '[]');" "select add_lumber_receipt(local_today(), 'x', '$IT', 10, '8''');" \
         "select lumber_receipt_range_save((select id from inv_receipts limit 1), '8''');" "select lumber_buying();" \
         "select lumber_queue();" "select lumber_void(array['$ID']::uuid[], 'undo', 'x');" "insert into lumber_pulls (client_id, list_id, line_no, kind, source, item_id, range_key, board_ft, width_in, by_name) values (gen_random_uuid(), gen_random_uuid(), 1, 'pull', 'bundle', '$IT', '8''', 8, 1, 'x');" \
         "update lumber_pulls set width_in = 1 where id = '$ID';" "delete from lumber_rack where true;" "select set_count((select id from sheets limit 1), 'milling', 1);"; do
  o=$(as $LUM "$s"); echo "$o" | grep -q "ERROR" || bad="$bad [$s → $o]"
done
e=$(as $LUM "select count(*) from v_lumber_export; select count(*) from v_lumber_flags; select count(*) from v_inv_pool; select count(*) from lumber_logins;")
[ -z "$bad" ] && [ "$(echo $e)" = "0 0 0 0" ] && pass "The Lumber login can't change the lists, rules, minimums, tops, deliveries or counts, write a lumber table, or read the export, the flags, Inventory's list or the logins" || fail "Lumber login reached:$bad | reads $e"

# ---- 3. everyone else
for who in "$MIKE:a floor supervisor" "$SALLY:a look-up login" "$NOBODY:a login with no profile"; do
  id=${who%%:*}; name=${who#*:}
  o=$(as $id "select lumber_data();"); o2=$(as $id "$(echo "${PULL//$C1/$(cat /proc/sys/kernel/random/uuid)}" | sed "s/$LIST/$(cat /proc/sys/kernel/random/uuid)/")")
  rd=$(as $id "select (select count(*) from lumber_pulls) + (select count(*) from lumber_rack) + (select count(*) from lumber_pullers) + (select count(*) from lumber_switches) + (select count(*) from sheet_tops) + (select count(*) from lumber_history);")
  refused "$o" && refused "$o2" && [ "$rd" = "0" ] && pass "$name ($id) gets no lumber data, records no pull and reads no lumber table" || fail "$name: $o | $o2 | $rd"
done
# 13 Dec (part D): the buying estimate reads Purchasing's buys, so only a manager may call it
bad=""; for who in "$MIKE" "$SALLY" "$NOBODY"; do o=$(as $who "select lumber_buying();"); refused "$o" || bad="$bad [$who → $o]"; done
o=$(as $LUKE "select lumber_buying() ? 'on';")
[ -z "$bad" ] && [ "$(echo $o)" = "t" ] && pass "Purchasing's buying estimate (lumber_buying()) answers a manager and refuses a supervisor, a look-up login and a login with no profile" || fail "lumber_buying:$bad | manager: $o"
o=$(as $LUKE "select count(*) > 0 from v_lumber_export; select count(*) from v_lumber_flags where kind = 'reorder'; select jsonb_array_length(lumber_data()->'queue') > 0;")
[ "$(echo $o)" = "t 0 t" ] && pass "A manager reads the export and the flags, and can open the lumber page" || fail "manager reads: $o"

# 26 Dec: 4, 4b and 5 start from a database without lumber.sql. It's live since 15 Dec, so sync_base_old has it: they skip themselves.
if $PG -d sync_base_old -c "select to_regprocedure('public.lumber_on(text)') is not null" | grep -q t; then
  echo "SKIP The switches on a database marked test and on live's, the allowance moving from 15% to 13%, and the file on the old database: lumber.sql is live, so the old database has it (last shown 14 Dec)"
else
# ---- 4. the switches, on each kind of database, and Luke's setting kept
$PG -d postgres -c "drop database if exists ldb_t with (force)" -c "create database ldb_t template sync_base_old" >/dev/null 2>&1
$PG -d ldb_t -c "select this_is_the_test_database()" >/dev/null 2>&1
for f in install_log.sql dragon_parts.sql lumber.sql; do $PG -d ldb_t -1 -f $SQL/$f >/dev/null 2>&1; done
t=$($PG -d ldb_t -c "select string_agg(key||'='||is_on, ' ' order by key) from lumber_switches")
$PG -d ldb_t -c "select lumber_switch('drop', false)" >/dev/null; $PG -d ldb_t -1 -f $F >/dev/null 2>&1
t2=$($PG -d ldb_t -c "select is_on from lumber_switches where key = 'drop'"); s=$($PG -d ldb_t -c "select round(sum(board_feet)) from lumber_start")
l=$($PG -d sync -c "select string_agg(key||'='||is_on, ' ' order by key) from lumber_switches")
[ "$t" = "drop=true inventory=true purchasing=true" ] && [ "$t2" = "f" ] && [ "$s" = "53659" ] && [ "$l" = "drop=false inventory=false purchasing=false" ] \
  && pass "Switches start on for a database marked test and off for live; a second run keeps a switch Luke turned off; test starts from the 30 Nov count (53,659 bd ft)" \
  || fail "switches: test $t, after Luke + rerun $t2, start $s, live $l"

# ---- 4b. (14 Dec) the allowance starts at 13%: a database still on the old starting 15% moves to 13% when the file runs again; one where a
#      manager set the allowance keeps it; a fresh database starts at 13%
fresh13=$($PG -d ldb_t -c "select lumber_rule('allowance')")
$PG -d ldb_t -c "insert into lumber_rules (key, value, set_by_name) values ('allowance', 0.15, 'Starting value')" >/dev/null; $PG -d ldb_t -1 -f $F >/dev/null 2>&1
moved=$($PG -d ldb_t -c "select lumber_rule('allowance')"); $PG -d ldb_t -1 -f $F >/dev/null 2>&1; rows=$($PG -d ldb_t -c "select count(*) from lumber_rules where key = 'allowance' and value = 0.13")
$PG -d ldb_t -c "insert into lumber_rules (key, value, set_by_name) values ('allowance', 0.15, 'Luke H')" >/dev/null; $PG -d ldb_t -1 -f $F >/dev/null 2>&1
kept=$($PG -d ldb_t -c "select lumber_rule('allowance')")
[ "$fresh13" = "0.13" ] && [ "$moved" = "0.13" ] && [ "$kept" = "0.15" ] && [ "$rows" = "2" ] \
  && pass "The allowance starts at 13%; a database on the old starting 15% moves to 13% (once, however often the file runs); 15% set by a manager stays" \
  || fail "allowance: fresh $fresh13, moved $moved ($rows rows of 0.13), a manager's 15% after a run $kept"

# ---- 5. on the old database: the file twice after dragon_parts.sql, and everything installed
$PG -d postgres -c "drop database if exists ldb_o with (force)" -c "create database ldb_o template sync_base_old" >/dev/null 2>&1
# 13 Dec: the catalog lists qc_floor.sql (run order 70) after lumber.sql, so it runs too when it's in the folder
okf=1; for f in install_log.sql dragon_parts.sql lumber.sql lumber.sql $([ -f $SQL/qc_floor.sql ] && echo qc_floor.sql) $([ -f $SQL/metal_nest.sql ] && echo metal_nest.sql) $([ -f $SQL/metal_cut.sql ] && echo metal_cut.sql); do $PG -d ldb_o -1 -v ON_ERROR_STOP=1 -f $SQL/$f >/tmp/ldb_o.log 2>&1 || { okf=0; tail -3 /tmp/ldb_o.log; }; done
w=$($PG -d ldb_o -c "select count(*) filter (where result <> 'PASS') from whats_installed()"); c=$($PG -d ldb_o -c "select count(*) filter (where result <> 'PASS') from check_lumber()")
g=$($PG -d ldb_o -1 -f ${LIVESQL:-/home/claude/sf/repo/sql}/checks_clean.sql 2>&1 | grep -c "Stop — nothing was changed")
[ $okf = 1 ] && [ "$w" = "0" ] && [ "$c" = "0" ] && [ "$g" -ge 1 ] && pass "On the old database: install_log, dragon_parts and lumber.sql (twice) run; whats_installed() all PASS, check_lumber() full; checks_clean.sql now stops" || fail "old database: ran $okf, not installed $w, check $c, guard $g"
$PG -d postgres -c "drop database if exists ldb_t with (force)" -c "drop database if exists ldb_o with (force)" >/dev/null 2>&1
fi

# ---- 6. each line of check_lumber() fails when what it guards is broken
brk() { # brk <line> <what> <sql>
  TEMPLATE=sync_base_new bash $B/fresh.sh >/dev/null; $P -c "$3" >/dev/null 2>&1
  f=$($P -c "select string_agg(step::text, ',' order by step) from check_lumber() where result <> 'PASS'")
  echo ",$f," | grep -q ",$1," && pass "check_lumber() line $1 catches $2 (failing: $f)" || fail "check_lumber() line $1 didn't catch $2 (failing: ${f:-none})"; }
brk 1 "a lumber table without the profile-first rule" "drop policy profile_first on lumber_pulls"
brk 1 "a write grant on a lumber table" "grant insert on lumber_rack to authenticated"
brk 3 "a counted length read as the wrong bundle" "create or replace function lumber_range_key(p_length_in numeric) returns text language sql immutable as \$\$ select round(p_length_in/12)::int || '''' \$\$"
brk 5 "the lumber page open to every supervisor" "create or replace function lumber_ok() returns boolean language sql stable security definer set search_path = public as \$\$ select has_profile() \$\$"
brk 6 "a pull's board feet worked out at the wrong thickness" "create or replace function inv_stock_in(p text) returns numeric language sql immutable as \$\$ select 1::numeric \$\$"
brk 7 "Undo that leaves the offcut on the rack" "create or replace function lumber_void(p_ids uuid[], p_kind text, p_reason text) returns int language plpgsql security definer set search_path = public as \$\$ declare n int; begin update lumber_pulls set voided_at = now(), void_kind = p_kind where id = any(p_ids) and voided_at is null; get diagnostics n = row_count; return n; end \$\$"
brk 10 "month-end that still goes by the Not pulled tick" "update lumber_switches set is_on = false where key = 'inventory'; create or replace function lumber_on_since(p_key text) returns timestamptz language sql stable security definer set search_path = public as \$\$ select null::timestamptz \$\$"
brk 11 "Full Custom's pulls left in Milling's scrap rate" "create or replace function lumber_on(p_key text) returns boolean language sql stable security definer set search_path = public as \$\$ select p_key <> 'inventory' \$\$"
brk 12 "a minimum that never flags" "create or replace function lumber_rule(p_key text) returns numeric language sql stable security definer set search_path = public as \$\$ select null::numeric \$\$; create or replace view v_lumber_minimums with (security_invoker = true) as select item_id, 0::numeric as board_feet, set_by_name, set_at from lumber_minimums"
brk 13 "tops saved with the drop switch off" "create or replace function lumber_on(p_key text) returns boolean language sql stable security definer set search_path = public as \$\$ select true \$\$"
brk 14 "a rule saved out of its range" "create or replace function lumber_rule_limits() returns table (key text, starting numeric, low numeric, high numeric, words text) language sql immutable as \$\$ select k, 0.5::numeric, 0::numeric, 9::numeric, 'x' from unnest(array['allowance','trim','short_share','keep_weeks','keep_queue','keep','rack_price','min_line','small_max','prem_11','prem_12','prem_13','prem_14','prem_15','prem_16','long_piece','extra_trim']) k \$\$"
# 13 Dec (part D): Inventory's deliveries by bundle range, and Purchasing's buying estimate
brk 15 "a range given to a delivery that isn't kept" "create or replace function lumber_receipt_range_save(p_receipt uuid, p_range text) returns jsonb language plpgsql security definer set search_path = public as \$\$ begin return jsonb_build_object('ok', true); end \$\$"
brk 15 "a delivery that goes in without its bundle range" "create or replace function add_lumber_receipt(p_date date, p_supplier text, p_item uuid, p_board_feet numeric, p_range text, p_note text default null, p_client_id uuid default null) returns jsonb language plpgsql security definer set search_path = public as \$\$ begin return add_inventory_receipt('lumber', p_date, p_supplier, p_item, p_board_feet, null, p_note, p_client_id); end \$\$"
brk 15 "a delivery with no range that is never flagged" "create or replace view v_lumber_receipts with (security_invoker = true) as select r.id as receipt_id, r.received_on, r.supplier, r.item_id, r.board_feet, r.note, r.entered_by_name, r.entered_at, coalesce((select x.range_key from lumber_receipt_ranges x where x.receipt_id = r.id order by x.set_at desc, x.id desc limit 1), '9/10''') as range_key from inv_receipts r where r.kind = 'lumber' and r.mistake_at is null"
brk 16 "a sorted bundle's price taken as the usual price" "do \$b\$ begin execute replace(pg_get_functiondef('lumber_buying()'::regprocedure), 'b.description !~', 'b.description is not null or b.description !~'); end \$b\$"
brk 16 "the estimate shown with its switch off" "do \$b\$ begin execute replace(pg_get_functiondef('lumber_buying()'::regprocedure), 'if not lumber_on(''purchasing'') then', 'if false then'); end \$b\$"
brk 16 "the estimate open to a supervisor" "do \$b\$ begin execute replace(pg_get_functiondef('lumber_buying()'::regprocedure), 'if not office_ok() then', 'if false then'); end \$b\$"
# 14 Dec: the Lumber tab (set_lumber_tab(), lumber_tab_shows()), check_lumber() line 22
brk 22 "the lumber page closed to a login given the tab" "create or replace function lumber_ok() returns boolean language sql stable security definer set search_path = public as \$\$ select am_lumber() or is_manager() \$\$"
brk 22 "the tab shown with the inventory switch off" "create or replace function lumber_tab_shows() returns boolean language sql stable security definer set search_path = public as \$\$ select not am_lumber() and (lumber_tab() or is_manager()) \$\$"
brk 22 "set_lumber_tab() giving a manager the tab" "do \$b\$ begin execute replace(pg_get_functiondef('set_lumber_tab(text,boolean)'::regprocedure), 'if v.role in (''manager'', ''admin'') then raise', 'if false then raise'); end \$b\$"
brk 22 "a tab taken away that still works" "do \$b\$ begin execute replace(pg_get_functiondef('set_lumber_tab(text,boolean)'::regprocedure), 'update lumber_tabs set active = false', 'update lumber_tabs set active = true'); end \$b\$"
