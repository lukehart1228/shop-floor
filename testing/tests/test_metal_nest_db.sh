#!/bin/bash
# Dragon nests, the database (14 Dec, metal_nest.sql), through the login path (authenticator, as Supabase's API connects,
# with safeupdate):
#   - the switch: on for a database marked test, off for live; metal_nest_switch() refused through the API, even for a manager
#   - the Bend-Tech's login reports what it read from two part files, is handed the board, and reads no table itself;
#     Luke (the office) sets the tube's stick length and the numbers; Willie (Metal's supervisor) and a login with no
#     profile are refused; nobody writes the eight tables
#   - a nest through the API: kept once, its parts held; a stick marked cut, corrected with the numbers themselves, undone;
#     Done with this nest gives back what wasn't cut (safeupdate: every update says which rows)
#   - on the old database (live's files, then this build's) the file runs twice, whats_installed() is all PASS, the check full
#   - each line of check_metal_nest() fails when what it guards is broken, one break at a time
# Needs sync_base_new (with the file) and sync_base_old. F=<the file>, SQL=<the new sql folder>.
PG="psql -h /tmp/pg -p 5433 -U postgres -q -At -v ON_ERROR_STOP=0"
P="$PG -d sync"
B=/home/claude/sf/base
F=${F:-/home/claude/sf/out/sql/metal_nest.sql}; SQL=${SQL:-/home/claude/sf/out/sql}
pass() { echo "PASS $1"; }; fail() { echo "FAIL $1"; }
LUKE=22222222-2222-2222-2222-222222222222; WILLIE=55555555-5555-5555-5555-555555555555
BT=1d1d1d1d-0000-4000-8000-000000000001; NOBODY=1d1d1d1d-0000-4000-8000-000000000002
as() { # as <uuid> <sql>: the way the API does it; prints rows and ERROR lines
  printf "set role authenticated; select set_config('request.jwt.claims', '{\"sub\":\"%s\",\"role\":\"authenticated\"}', false) \\\\g /dev/null\n%s\n" "$1" "$2" > /tmp/mdb_as.sql
  psql -h /tmp/pg -p 5433 -U authenticator -d sync -q -At -v ON_ERROR_STOP=0 -f /tmp/mdb_as.sql 2>&1 | grep -v "^CONTEXT\|^LINE\|^ *\^\|^PL/pgSQL"; }
refused() { echo "$1" | grep -q -E "ERROR: .*(permission denied|Only |insufficient|not allowed|SQL Editor only|for managers)"; }
TUBE='2.000" x 2.000" - 0.080" Square'

setup() {
  TEMPLATE=${1:-sync_base_new} bash $B/fresh.sh >/dev/null || { fail "fresh database"; exit 1; }
  cat > /tmp/mdb_setup.sql <<SQL
insert into auth.users (id, email) values ('$BT', 'bendtech-nest@example.com'), ('$NOBODY', 'nobody-nest@example.com') on conflict do nothing;
insert into machine_logins (user_id, machine) values ('$BT', 'bendtech') on conflict do nothing;
insert into jobs (monday_item_id, project_id, name, is_active, phase, delivery_date, handed_off)
  values (-871001, 'PROJ-08711', 'Nest db: in production', true, 'In Production', local_today() + 20, true),
         (-871002, 'PROJ-08712', 'Nest db: left production', false, 'Delivered', local_today() - 5, true) on conflict do nothing;
insert into machine_files (id, project_id, item_id, part, machine, rev, file_name, path, size_bytes, sha256, uploaded_by, stored_at, picked_up_at) values
  ('1e1e1e1e-0000-4000-8000-000000000001', 'PROJ-08711', 'TA-01', 'Post Leg', 'bendtech', 1, 'PROJ-08711_TA-01_Post-Leg_r1.btdp', 'bendtech/n1', 1000, repeat('a1', 32), '$LUKE', now(), now()),
  ('1e1e1e1e-0000-4000-8000-000000000002', 'PROJ-08711', 'TA-01', 'Rail', 'bendtech', 1, 'PROJ-08711_TA-01_Rail_r1.btdp', 'bendtech/n2', 1000, repeat('b2', 32), '$LUKE', now(), now()),
  ('1e1e1e1e-0000-4000-8000-000000000003', 'PROJ-08712', 'TA-01', 'Old Leg', 'bendtech', 1, 'PROJ-08712_TA-01_Old-Leg_r1.btdp', 'bendtech/n3', 1000, repeat('c3', 32), '$LUKE', now(), now()),
  ('1e1e1e1e-0000-4000-8000-000000000004', 'PROJ-08711', 'TA-01', 'Drawing', 'bendtech', 1, 'PROJ-08711_TA-01_Drawing_r1.step', 'bendtech/n4', 1000, repeat('d4', 32), '$LUKE', now(), now());
SQL
  $P -f /tmp/mdb_setup.sql >/dev/null 2>&1
}
setup
F1=1e1e1e1e-0000-4000-8000-000000000001; F2=1e1e1e1e-0000-4000-8000-000000000002

# ---- 1. the switch
site=$($P -c "select which_database()"); on=$($P -c "select metal_nest_on()")
o=$(as $LUKE "select metal_nest_switch(true)")
[ "$on" = "$([ "$site" = "test" ] && echo t || echo f)" ] && refused "$o" \
  && pass "The switch starts $([ "$on" = t ] && echo on || echo off) on a $site database; metal_nest_switch() is refused through the API, even for a manager" \
  || fail "switch: site $site, on $on, a manager through the API: $o"
off=$(as $BT "select metal_board()"); offw=$(as $BT "select metal_job_out_set('PROJ-08711', true)")
[ "$on" = f ] && [ "$off" = '{"on": false}' ] && echo "$offw" | grep -q "switched on" && pass "While it's off the Bend-Tech's page is told only that, and can write nothing" \
  || { [ "$on" = t ] && pass "While it's off… (this database starts on: shown by check_metal_nest() line 11)" || fail "off: board $off, write $offw"; }
$P -c "select metal_nest_switch(true)" >/dev/null

# ---- 2. who gets in
b=$(as $BT "select jsonb_array_length(metal_board() -> 'files') || ' ' || (metal_board() ->> 'who')")
w=$(as $WILLIE "select metal_board()"); nb=$(as $NOBODY "select metal_board()"); wo=$(as $WILLIE "select metal_office()")
t=$(as $BT "select (select count(*) from metal_settings) + (select count(*) from metal_switch) + (select count(*) from metal_tubes) + (select count(*) from machine_logins where user_id <> '$BT')")
wr=$(as $LUKE "insert into metal_tubes (material_name) values ('x')"); wr2=$(as $BT "update metal_settings set trim_in = 0 where id")
[ "$b" = "2 machine" ] && refused "$w" && refused "$nb" && refused "$wo" && [ "$t" = "0" ] && refused "$wr" && refused "$wr2" \
  && pass "The Bend-Tech's login is handed the two part files of the job in production (not the STEP, not the job that left) and reads no table; Metal's supervisor and a login with no profile are refused; nobody writes a table directly" \
  || fail "who: board '$b' willie '$w' nobody '$nb' office-as-willie '$wo' tables read by the machine $t, writes '$wr' '$wr2'"

# ---- 3. the readings, the tube, the numbers
r=$(as $BT "select metal_parts_report('[{\"file_id\":\"$F1\",\"sha256\":\"$(printf 'a1%.0s' {1..32})\",\"name\":\"Post Leg\",\"material\":$(printf '%s' "$TUBE" | python3 -c 'import json,sys; print(json.dumps(sys.stdin.read()))'),\"length\":29,\"qty\":80,\"plain\":true,\"labelled\":true,\"version\":\"1.17.21.0\"},{\"file_id\":\"$F2\",\"sha256\":\"$(printf 'b2%.0s' {1..32})\",\"name\":\"Rail\",\"material\":$(printf '%s' "$TUBE" | python3 -c 'import json,sys; print(json.dumps(sys.stdin.read()))'),\"length\":52,\"qty\":8,\"plain\":false,\"labelled\":false,\"version\":\"1.17.21.0\"}]'::jsonb) ->> 'read'")
r2=$(as $BT "select metal_parts_report('[{\"file_id\":\"1e1e1e1e-0000-4000-8000-000000000004\",\"sha256\":\"$(printf 'd4%.0s' {1..32})\",\"material\":\"x\",\"length\":5,\"qty\":1}]'::jsonb)")
P1=$($P -c "select id from metal_parts where file_id = '$F1'"); P2=$($P -c "select id from metal_parts where file_id = '$F2'")
ts=$(as $BT "select metal_tube_save(\$\$$TUBE\$\$, 240)"); tl=$(as $LUKE "select metal_tube_save(\$\$$TUBE\$\$, 240) ->> 'stick'")
ns=$(as $LUKE "select metal_settings_save('{\"kerf\": 0.1875}') ->> 'kerf'"); nb2=$(as $BT "select metal_settings_save('{\"kerf\": 0}')"); nlow=$(as $LUKE "select metal_settings_save('{\"dead\": 10}')")
job=$(as $BT "select x ->> 'job' || '|' || (x ->> 'in_production') || '|' || (x ->> 'owed') from jsonb_array_elements(metal_board() -> 'parts') x where x ->> 'id' = '$P1'")
[ "$r" = "2" ] && echo "$r2" | grep -q "isn't a Dragon part file" && [ -n "$P1" ] && refused "$ts" && [ "$tl" = "240" ] && [ "$ns" = "0.1875" ] && refused "$nb2" && echo "$nlow" | grep -q "10.035" \
  && [ "$job" = "Nest db: in production|true|80" ] \
  && pass "Two readings become two parts with their job's name and 80 owed; a STEP's reading is refused; only the office sets the stick length (240) and the numbers (kerf 3/16\"); a dead zone under 10.035\" is refused" \
  || fail "readings: read '$r' step '$r2' tube-as-machine '$ts' tube '$tl' kerf '$ns' kerf-as-machine '$nb2' low '$nlow' job '$job'"
$P -c "update metal_settings set saw_kerf_in = 0.125 where id" >/dev/null
# 16 Dec: the largest nest file goes up to 100 MB (it was 40), through the API and on the table itself
m100=$(as $LUKE "select metal_settings_save('{\"maxMb\": 100}') ->> 'maxMb'"); m101=$(as $LUKE "select metal_settings_save('{\"maxMb\": 101}')")
mbt=$(as $BT "select metal_settings_save('{\"maxMb\": 50}')"); mtb=$($P -c "update metal_settings set max_nest_mb = 101 where id" 2>&1)
mnow=$($P -c "select max_nest_mb from metal_settings")
[ "$m100" = "100" ] && echo "$m101" | grep -q "between 1 and 100 MB" && refused "$mbt" && echo "$mtb" | grep -q "metal_settings_max_nest_mb_check" && [ "$mnow" = "100" ] \
  && pass "The largest nest file: a manager sets 100 MB; 101 is refused in words and by the table itself; the Bend-Tech's login can't change it" \
  || fail "largest nest file: 100 '$m100' 101 '$m101' as machine '$mbt' table '$mtb' now '$mnow'"
$P -c "update metal_settings set max_nest_mb = 8 where id" >/dev/null

# ---- 4. a nest through the API
R1=1f1f1f1f-0000-4000-8000-000000000001
legs=$(python3 -c "import json; print(json.dumps(['$P1']*7))")
plan="{\"material\":$(printf '%s' "$TUBE" | python3 -c 'import json,sys; print(json.dumps(sys.stdin.read()))'),\"name\":\"Db nest\",\"marks\":true,\"entered\":{\"cutoffs\":[96],\"full_count\":1},\"sticks\":[{\"kind\":\"full\",\"entered\":240,\"parts\":$legs,\"saw\":[{\"id\":\"$P1\",\"n\":1}]},{\"kind\":\"cutoff\",\"entered\":96,\"parts\":[\"$P2\"]}]}"
s1=$(as $BT "select metal_run_save('$R1', \$j\$$plan\$j\$::jsonb) ->> 'ok'"); s2=$(as $BT "select metal_run_save('$R1', \$j\$$plan\$j\$::jsonb) ->> 'already'")
sw=$(as $WILLIE "select metal_run_save('1f1f1f1f-0000-4000-8000-000000000009', \$j\$$plan\$j\$::jsonb)")
fl=$(as $BT "select metal_run_filed('$R1', '[{\"name\":\"Db nest.btnp\",\"bytes\":10,\"sha256\":\"x\"}]'::jsonb) ->> 'ok'")
held=$($P -c "select in_nest || ' ' || owed || ' ' || cut_dragon from v_metal_parts where id = '$P1'")
c1=$(as $BT "select metal_stick_cut('$R1', 1) ->> 'ok'"); a1=$($P -c "select cut_dragon || ' ' || cut_hand || ' ' || owed from v_metal_parts where id = '$P1'")
c2=$(as $BT "select metal_stick_cut('$R1', 1, '[{\"part_id\":\"$P1\",\"cut\":5,\"sawn\":0}]'::jsonb) ->> 'ok'"); c2=$(as $BT "select metal_stick_cut('$R1', 1, '[{\"part_id\":\"$P1\",\"cut\":5,\"sawn\":0}]'::jsonb) ->> 'ok'")
a2=$($P -c "select cut_dragon || ' ' || cut_hand || ' ' || owed from v_metal_parts where id = '$P1'")
u=$(as $BT "select metal_stick_uncut('$R1', 1) ->> 'ok'"); a3=$($P -c "select cut_dragon || ' ' || in_nest || ' ' || owed from v_metal_parts where id = '$P1'")
c3=$(as $BT "select metal_stick_cut('$R1', 1) ->> 'ok'"); h=$(as $BT "select metal_hand_set('$P2', 2) ->> 'cut_hand'"); h=$(as $BT "select metal_hand_set('$P2', 2) ->> 'cut_hand'")
d=$(as $BT "select metal_run_done('$R1') ->> 'released'"); d2=$(as $BT "select metal_run_done('$R1') ->> 'already'")
a4=$($P -c "select (select cut_dragon || ' ' || cut_hand || ' ' || owed from v_metal_parts where id = '$P1') || ' / ' || (select cut_hand || ' ' || in_nest || ' ' || owed from v_metal_parts where id = '$P2')")
of=$(as $LUKE "select jsonb_array_length(metal_office() -> 'runs') || ' ' || (metal_office() #>> '{runs,0,sticks,1,released_at}' is not null)")
[ "$s1" = "true" ] && [ "$s2" = "true" ] && refused "$sw" && [ "$fl" = "true" ] && [ "$held" = "8 72 0" ] && [ "$c1" = "true" ] && [ "$a1" = "7 1 72" ] && [ "$a2" = "5 0 75" ] \
  && [ "$a3" = "0 8 72" ] && [ "$c3" = "true" ] && [ "$h" = "2" ] && [ "$d" = "1" ] && [ "$d2" = "true" ] && [ "$a4" = "7 1 72 / 2 0 6" ] && [ "$of" = "1 true" ] \
  && pass "A nest sent twice is kept once and holds 8 legs; Metal's supervisor can't send one; a stick marked cut is 7 and 1 by saw, corrected to 5 twice is 5, undone is 0 with the 8 held again; Done gives the rail back; the office sees the nest and its released stick" \
  || fail "nest: save '$s1' again '$s2' willie '$sw' filed '$fl' held '$held' cut '$c1' '$a1' corrected '$a2' undone '$a3' hand '$h' done '$d' '$d2' after '$a4' office '$of'"

# ---- 5. the old database: live's files, then this build's, each twice
TEMPLATE=sync_base_old bash $B/fresh.sh >/dev/null
if $P -c "select to_regprocedure('public.check_metal_nest()') is not null" | grep -q t; then
  echo "SKIP On the old database the file runs twice after this build's other files: metal_nest.sql is live, so the old database has it (last shown 14 Dec: twice, whats_installed() all PASS, 11/11)"
else
  ok=1; for f in install_log.sql inv_taper.sql dragon_parts.sql lumber.sql qc_floor.sql metal_nest.sql metal_cut.sql; do   # 14 Dec: metal_cut.sql after it, so whats_installed() has nothing missing
    src="$SQL/$f"; [ -f "$src" ] || continue
    $P -c "select 1 from whats_installed() where file = '$f' and result = 'PASS'" | grep -q 1 && [ "$f" != "metal_nest.sql" ] && [ "$f" != "install_log.sql" ] && continue
    $PG -d sync -1 -v ON_ERROR_STOP=1 -f "$src" >/tmp/mdb_old.log 2>&1 || { ok=0; echo "  $f: $(grep ERROR /tmp/mdb_old.log | head -1)"; }
    $PG -d sync -1 -v ON_ERROR_STOP=1 -f "$src" >/tmp/mdb_old.log 2>&1 || { ok=0; echo "  $f again: $(grep ERROR /tmp/mdb_old.log | head -1)"; }
  done
  bad=$($P -c "select count(*) from whats_installed() where result <> 'PASS'"); chk=$($P -c "select count(*) filter (where result = 'PASS') || '/' || count(*) from check_metal_nest()")
  left=$($P -c "select (select count(*) from metal_parts) + (select count(*) from metal_runs) + (select count(*) from metal_tubes)")
  [ "$ok" = "1" ] && [ "$bad" = "0" ] && [ "$chk" = "11/11" ] && [ "$left" = "0" ] && pass "On the old database the file runs twice after this build's other files; whats_installed() all PASS; check_metal_nest() 11/11 and leaves nothing behind" \
    || fail "old database: loaded $ok, $bad not PASS, check $chk, rows left $left"
fi

# ---- 6. each line of check_metal_nest() fails when what it guards is broken
brk() { # brk <line> <what> <sql>
  TEMPLATE=sync_base_new bash $B/fresh.sh >/dev/null; $P -v ON_ERROR_STOP=1 -c "$3" >/tmp/mdb_brk.log 2>&1 || { fail "line $1 ($2): the break didn't apply: $(tail -1 /tmp/mdb_brk.log)"; return; }
  f=$($P -c "select string_agg(step::text, ',' order by step) from check_metal_nest() where result <> 'PASS'")
  echo ",$f," | grep -q ",$1," && pass "check_metal_nest() line $1 catches $2 (failing: $f)" || fail "check_metal_nest() line $1 didn't catch $2 (failing: ${f:-none})"; }
fn() { echo "do \$b\$ declare d text := pg_get_functiondef('$1'::regprocedure); begin if position(\$r\$$2\$r\$ in d) = 0 then raise exception 'the text to break is not in $1'; end if; execute replace(d, \$r\$$2\$r\$, \$r\$$3\$r\$); end \$b\$"; }
full=$($P -c "select count(*) filter (where result = 'PASS') || '/' || count(*) from check_metal_nest()")
[ "$full" = "11/11" ] && pass "check_metal_nest() is 11/11 on the new database before anything is broken" || fail "check_metal_nest() before the breaks: $full"
brk 1 "a login allowed to write parts" "grant insert on metal_parts to authenticated"
brk 1 "a table without the has-a-profile rule" "drop policy profile_first on metal_runs"
brk 2 "the switch gone" "delete from metal_switch"
brk 3 "the nesting open to a floor login" "$(fn 'metal_board()' "if v_who is null then raise exception 'Only the Bend-Tech''s login or a manager can open the nesting.'" "if false then raise exception 'Only the Bend-Tech''s login or a manager can open the nesting.'")"
brk 3 "the board handing over replaced files" "$(fn 'metal_board()' "and f.stored_at is not null and f.replaced_by is null" "and f.stored_at is null")"
brk 4 "a file changed on the Dragon's computer not said" "$(fn 'metal_parts_report(jsonb)' "v_sha, v_sha <> f.sha256, v_name" "v_sha, false, v_name")"
brk 5 "a full stick with no stick length" "$(fn 'metal_run_save(uuid, jsonb)' "(tb.stick_length_in is null or v_entered <> tb.stick_length_in)" "false")"
brk 5 "any login setting a stick length" "$(fn 'metal_tube_save(text, numeric)' "if not is_manager() then raise exception 'Only a manager can set a tube''s stick length.'" "if false then raise exception 'Only a manager can set a tube''s stick length.'")"
brk 6 "the stick rule not checked by the database" "$(fn 'metal_run_save(uuid, jsonb)' "if v_used + st.dead_zone_in > v_given + 0.000000001 then" "if false then")"
brk 6 "more than is owed kept" "$(fn 'metal_run_save(uuid, jsonb)' "if v_msg is not null then raise exception" "if false then raise exception")"
brk 6 "any part sawn by hand" "$(fn 'metal_run_save(uuid, jsonb)' "mp.id is null or not mp.plain or" "mp.id is null or")"
brk 7 "an entered length given to Dragon untrimmed" "$(fn 'metal_run_save(uuid, jsonb)' "floor(v_entered - st.trim_in + 0.000000001)" "floor(v_entered)")"
brk 7 "two nests open in one tube" "drop index metal_runs_one_open; $(fn 'metal_run_save(uuid, jsonb)' "if exists (select 1 from metal_runs where material_name = v_mat and status = 'open') then" "if false then")"
brk 8 "a correction ignored" "$(fn 'metal_stick_cut(uuid, integer, jsonb)' "c := coalesce((x ->> 'cut')::int, sp.planned);" "c := sp.planned;")"
brk 8 "a stick marked by mistake not put back" "$(fn 'metal_stick_uncut(uuid, integer)' "update metal_run_sticks set cut_at = null, cut_by_name = null where" "update metal_run_sticks set cut_by_name = null where")"
brk 9 "Done with this nest not giving back the uncut stick" "$(fn 'metal_run_done(uuid)' "update metal_run_sticks set released_at = now() where run_id = p_id and cut_at is null and released_at is null;" "")"
brk 9 "by-hand numbers added up instead of set" "$(fn 'metal_hand_set(uuid, integer)' "update metal_parts set hand_n = p_n where" "update metal_parts set hand_n = hand_n + p_n where")"
brk 10 "a changed part's old count trusted without asking" "$(fn 'metal_parts_report(jsonb)' "(old.cut_dragon + old.cut_hand + old.in_nest) > 0" "false")"
brk 10 "Start the count again keeping the old count" "$(fn 'metal_count_answer(uuid, boolean)' "count_from = clock_timestamp(), hand_n = 0" "hand_n = hand_n")"
brk 11 "writes allowed with the switch off" "$(fn 'metal_gate()' "if not metal_nest_on() then raise exception" "if false then raise exception")"
