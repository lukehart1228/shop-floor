#!/bin/bash
# Stick had errors and Re-nest the misses, the database (21 Dec, metal_stick_errors.sql), through the login path (authenticator, as
# Supabase's API connects, with safeupdate):
#   - the Bend-Tech's login marks a stick with errors (a why needed; the numbers themselves, sent twice), re-nests the misses with
#     the sticks not cut yet (the old nest finished, its sticks crossed off, the new one -2), and a re-nest of the -2 is -3
#   - Willie (Metal's supervisor) and a login with no profile are refused; nobody writes the two tables directly; managers read them
#   - metal_board() and metal_office() unchanged; the old functions (metal_stick_cut, metal_run_done) still work beside the new ones
#   - on the old database (live's files) the file runs twice, whats_installed() is all PASS, both checks full; metal_nest.sql
#     still runs after it (nothing replaced)
#   - each line of check_metal_stick_errors() fails when what it guards is broken, one break at a time
# Needs sync_base_new (with the file) and sync_base_old. F=<the file>, SQL=<the new sql folder>.
PG="psql -h /tmp/pg -p 5433 -U postgres -q -At -v ON_ERROR_STOP=0"
P="$PG -d sync"
B=/home/claude/sf/base
F=${F:-/home/claude/sf/out/sql/metal_stick_errors.sql}; SQL=${SQL:-/home/claude/sf/out/sql}
NEST=$(ls $SQL/metal_nest.sql /home/claude/sf/test/sql/metal_nest.sql 2>/dev/null | head -1)
pass() { echo "PASS $1"; }; fail() { echo "FAIL $1"; }
LUKE=22222222-2222-2222-2222-222222222222; WILLIE=55555555-5555-5555-5555-555555555555
BT=1d1d1d1d-0000-4000-8000-000000000011; NOBODY=1d1d1d1d-0000-4000-8000-000000000012
as() { # as <uuid> <sql>: the way the API does it; prints rows and ERROR lines
  printf "set role authenticated; select set_config('request.jwt.claims', '{\"sub\":\"%s\",\"role\":\"authenticated\"}', false) \\\\g /dev/null\n%s\n" "$1" "$2" > /tmp/sedb_as.sql
  psql -h /tmp/pg -p 5433 -U authenticator -d sync -q -At -v ON_ERROR_STOP=0 -f /tmp/sedb_as.sql 2>&1 | grep -v "^CONTEXT\|^LINE\|^ *\^\|^PL/pgSQL"; }
refused() { echo "$1" | grep -q -E "ERROR: .*(permission denied|Only |insufficient|not allowed|for managers|can.t)"; }
TUBE='Zz errors db 2x2'
R1=2e2e2e2e-0000-4000-8000-000000000001; R2=2e2e2e2e-0000-4000-8000-000000000002; R3=2e2e2e2e-0000-4000-8000-000000000003

setup() {
  TEMPLATE=${1:-sync_base_new} bash $B/fresh.sh >/dev/null || { fail "fresh database"; exit 1; }
  cat > /tmp/sedb_setup.sql <<SQL
insert into auth.users (id, email) values ('$BT', 'bendtech-errors@example.com'), ('$NOBODY', 'nobody-errors@example.com') on conflict do nothing;
insert into machine_logins (user_id, machine) values ('$BT', 'bendtech') on conflict do nothing;
insert into jobs (monday_item_id, project_id, name, is_active, phase, delivery_date, handed_off)
  values (-872001, 'PROJ-08721', 'Errors db: in production', true, 'In Production', local_today() + 20, true) on conflict do nothing;
insert into machine_files (id, project_id, item_id, part, machine, rev, file_name, path, size_bytes, sha256, uploaded_by, stored_at, picked_up_at) values
  ('1f1f1f1f-0000-4000-8000-000000000001', 'PROJ-08721', 'TA-01', 'Leg', 'bendtech', 1, 'PROJ-08721_TA-01_Leg_r1.btdp', 'bendtech/e1', 1000, repeat('a1', 32), '$LUKE', now(), now()),
  ('1f1f1f1f-0000-4000-8000-000000000002', 'PROJ-08721', 'TA-01', 'Rail', 'bendtech', 1, 'PROJ-08721_TA-01_Rail_r1.btdp', 'bendtech/e2', 1000, repeat('b2', 32), '$LUKE', now(), now());
select metal_nest_switch(true);
insert into metal_tubes (material_name, stick_length_in) values ('$TUBE', 240) on conflict (material_name) do update set stick_length_in = 240;
SQL
  $P -f /tmp/sedb_setup.sql >/dev/null 2>&1
  as $BT "select metal_parts_report('[{\"file_id\":\"1f1f1f1f-0000-4000-8000-000000000001\",\"sha256\":\"$(printf 'a1%.0s' {1..32})\",\"name\":\"Leg\",\"material\":\"$TUBE\",\"length\":29,\"qty\":20,\"plain\":false,\"labelled\":true},
    {\"file_id\":\"1f1f1f1f-0000-4000-8000-000000000002\",\"sha256\":\"$(printf 'b2%.0s' {1..32})\",\"name\":\"Rail\",\"material\":\"$TUBE\",\"length\":52,\"qty\":4,\"plain\":false,\"labelled\":true}]'::jsonb)" >/dev/null
}
setup
L1=$($P -c "select id from metal_parts where part = 'Leg' and project_id = 'PROJ-08721'"); RL=$($P -c "select id from metal_parts where part = 'Rail' and project_id = 'PROJ-08721'")
legs() { printf '"%s",' $(for i in $(seq 1 $1); do echo $L1; done) | sed 's/,$//'; }
PLAN="{\"material\":\"$TUBE\",\"name\":\"Errors db\",\"marks\":true,\"sticks\":[{\"kind\":\"full\",\"entered\":240,\"parts\":[$(legs 7)]},{\"kind\":\"full\",\"entered\":240,\"parts\":[$(legs 7)]},{\"kind\":\"full\",\"entered\":240,\"parts\":[\"$RL\",\"$RL\",\"$RL\",\"$RL\"]}]}"
o=$(as $BT "select metal_run_save('$R1', '$PLAN'::jsonb) is not null")
[ "$o" = t ] && pass "A nest of three full sticks is kept through the API, to start from" || { fail "the nest: $o"; exit 1; }

# ---- 1. Stick had errors through the API
o1=$(as $BT "select metal_stick_errors('$R1', 1, null, '[{\"part_id\":\"$L1\",\"missed\":2}]')")
o2=$(as $BT "select metal_stick_errors('$R1', 1, 'bad_cut', '[{\"part_id\":\"$L1\",\"missed\":2}]') ->> 'missed'; select metal_stick_errors('$R1', 1, 'bad_cut', '[{\"part_id\":\"$L1\",\"missed\":2}]') ->> 'missed'")
c=$($P -c "select cut_dragon || ' ' || in_nest || ' ' || owed from v_metal_parts where id = '$L1'"); w=$($P -c "select why from metal_stick_whys where run_id = '$R1' and stick_no = 1")
echo "$o1" | grep -q "Say why" && [ "$o2" = "$(printf '2\n2')" ] && [ "$c" = "5 7 8" ] && [ "$w" = bad_cut ] && ! echo "$o2" | grep -q ERROR \
  && pass "Stick had errors through the API (safeupdate on): with no why refused in words; 2 of 7 legs bad, sent twice, is 5 cut, 7 held, 8 owed; the why kept" \
  || fail "errors: no-why '$o1', sent '$o2', counts $c, why $w"
o=$(as $BT "select metal_stick_errors('$R1', 1, 'bad_cut', '[{\"part_id\":\"$L1\",\"missed\":-1}]')"); o3=$(as $BT "select metal_stick_errors('$R1', 1, 'sloppy', '[{\"part_id\":\"$L1\",\"missed\":1}]')")
o4=$(as $BT "select metal_stick_errors('$R1', 1, 'bad_cut', '[{\"part_id\":\"$RL\",\"missed\":1}]')")
echo "$o" | grep -q "Between 0" && echo "$o3" | grep -q "Say why" && echo "$o4" | grep -q "isn't on the stick" && [ "$($P -c "select cut_dragon from v_metal_parts where id = '$L1'")" = 5 ] \
  && pass "Refused, changing nothing: a number below 0, a why that isn't one of the four, a part that isn't on the stick" || fail "refusals: '$o' '$o3' '$o4'"

# ---- 2. who
w1=$(as $WILLIE "select metal_stick_errors('$R1', 2, 'bad_cut', '[]')"); w2=$(as $NOBODY "select metal_board_errors()"); w3=$(as $WILLIE "select metal_office_errors()")
w4=$(as $BT "insert into metal_stick_whys (run_id, stick_no, why, set_by_name) values ('$R1', 2, 'bad_cut', 'x')"); w5=$(as $LUKE "update metal_renests set renest_no = 9 where run_id = '$R1'")
rd=$(as $BT "select count(*) from metal_stick_whys"); rm=$(as $LUKE "select count(*) from metal_stick_whys")
refused "$w1" && refused "$w2" && refused "$w3" && refused "$w4" && refused "$w5" && [ "$rd" = 0 ] && [ "$rm" = 1 ] \
  && pass "Willie (Metal) can't mark a stick or open the office's view; a login with no profile can't open the board; nobody writes the tables directly; the Bend-Tech's login reads no row, a manager reads them" \
  || fail "who: '$w1' | '$w2' | '$w3' | '$w4' | '$w5' | machine reads $rd, manager $rm"

# ---- 3. the old functions beside the new
o=$(as $BT "select metal_stick_cut('$R1', 1) is not null")
w=$($P -c "select coalesce(why, 'none') from metal_stick_whys where run_id = '$R1' and stick_no = 1"); c=$($P -c "select cut_dragon from v_metal_parts where id = '$L1'")
b=$(as $BT "select (metal_board() ? 'errors') || ' ' || (metal_board_errors() ->> 'errors')")
[ "$o" = t ] && [ "$c" = 7 ] && [ "$b" = "false true" ] && pass "The page on the floor's metal_stick_cut() still works (stick 1 counts 7); metal_board() is as it was, metal_board_errors() adds the whys (the old why is ignored where nothing is short: $w)" \
  || fail "old beside new: cut $o, legs $c, board $b"
as $BT "select metal_stick_errors('$R1', 1, 'bad_cut', '[{\"part_id\":\"$L1\",\"missed\":2}]')" >/dev/null

# ---- 4. re-nest through the API
legs2() { printf '"%s",' $(for i in $(seq 1 $1); do echo $L1; done; for i in $(seq 1 $2); do echo $RL; done) | sed 's/,$//'; }
RN="{\"material\":\"$TUBE\",\"name\":\"Errors db-2\",\"marks\":true,\"sticks\":[{\"kind\":\"full\",\"entered\":240,\"parts\":[$(legs 7)]},{\"kind\":\"full\",\"entered\":240,\"parts\":[$(legs2 2 2)]},{\"kind\":\"full\",\"entered\":240,\"parts\":[\"$RL\",\"$RL\"]}]}"
BIG="{\"material\":\"$TUBE\",\"name\":\"Errors db-2\",\"marks\":true,\"sticks\":[{\"kind\":\"full\",\"entered\":240,\"parts\":[$(legs 7)]},{\"kind\":\"full\",\"entered\":240,\"parts\":[$(legs 3)]}]}"
x=$(as $BT "select metal_run_renest('$R1', '$R2', '$BIG'::jsonb)")
st=$($P -c "select status from metal_runs where id = '$R1'")
echo "$x" | grep -q "more than the old nest missed" && [ "$st" = open ] && pass "A re-nest of 10 legs where 9 were missed or not cut is refused in words, and the old nest stays open" || fail "too many: $x, old $st"
o=$(as $BT "select metal_run_renest('$R1', '$R2', '$RN'::jsonb) #>> '{run,renest,no}'; select metal_run_renest('$R1', '$R2', '$RN'::jsonb) ->> 'already'")
s1=$($P -c "select status from metal_runs where id = '$R1'"); rel=$($P -c "select string_agg(stick_no::text, ',' order by stick_no) from metal_run_sticks where run_id = '$R1' and released_at is not null")
cr=$($P -c "select renest_no || ' ' || crossed::text from metal_renests where run_id = '$R2'"); c=$($P -c "select cut_dragon || ' ' || in_nest || ' ' || owed from v_metal_parts where id = '$L1'")
[ "$o" = "$(printf '2\ntrue')" ] && [ "$s1" = done ] && [ "$rel" = "2,3" ] && [ "$cr" = "2 {2,3}" ] && [ "$c" = "5 9 6" ] \
  && pass "Re-nest the misses through the API, sent twice, kept once: the old nest finished with sticks 2 and 3 crossed off, the -2 holding the 2 bad legs and what they held (legs 5 cut, 9 held, 6 owed)" \
  || fail "re-nest: '$o', old $s1, released $rel, renest $cr, legs $c"
n=$(as $BT "select metal_run_renest('$R2', '$R3', '$RN'::jsonb)")
as $BT "select metal_stick_errors('$R2', 3, 'didnt_cut', '[{\"part_id\":\"$RL\",\"missed\":1}]')" >/dev/null
RN3="{\"material\":\"$TUBE\",\"name\":\"Errors db-3\",\"marks\":true,\"sticks\":[{\"kind\":\"full\",\"entered\":240,\"parts\":[$(legs 7)]},{\"kind\":\"full\",\"entered\":240,\"parts\":[$(legs2 2 3)]}]}"
o=$(as $BT "select metal_run_renest('$R2', '$R3', '$RN3'::jsonb) #>> '{run,renest,no}'")
off=$(as $LUKE "select (select string_agg(x #>> '{replaced_by,name}', ',' order by x ->> 'name') from jsonb_array_elements(metal_office_errors() -> 'runs') x where x ? 'replaced_by' and x -> 'replaced_by' <> 'null')")
echo "$n" | grep -q "nothing to re-nest" && [ "$o" = 3 ] && [ "$off" = "Errors db-2,Errors db-3" ] \
  && pass "A nest with nothing wrong isn't re-nested; after a rail didn't cut on the -2, its re-nest is -3; the office sees which nest replaced which" || fail "-3: '$n' '$o' office '$off'"

# ---- 5. the old database: the file twice, whats_installed, both checks, and metal_nest.sql after it
TEMPLATE=sync_base_old bash $B/fresh.sh >/dev/null
r1=$($PG -d sync -1 -f $F 2>&1 | grep -c "|PASS|"); r2=$($PG -d sync -1 -f $F 2>&1 | grep -c "|PASS|")
wi=$($P -c "select count(*) filter (where result <> 'PASS') from whats_installed()" 2>&1)
cn=$($P -c "select count(*) filter (where result = 'PASS') || '/' || count(*) from check_metal_nest()"); ce=$($P -c "select count(*) filter (where result = 'PASS') || '/' || count(*) from check_metal_stick_errors()")
again=$($PG -d sync -1 -f $NEST 2>&1 | grep -c "|PASS|"); ce2=$($P -c "select count(*) filter (where result = 'PASS') from check_metal_stick_errors()")
evr=$($P -c "select count(*) filter (where result <> 'PASS' and check_name !~* 'device|monday|office|catch') from check_everything()" 2>/dev/null)
[ "$r1" = 6 ] && [ "$r2" = 6 ] && [ "$wi" = 0 ] && [ "$cn" = 11/11 ] && [ "$ce" = 6/6 ] && [ "$again" = 11 ] && [ "$ce2" = 6 ] \
  && pass "On the old database the file runs twice (6 PASS each), whats_installed() is all PASS, check_metal_nest 11/11 and check_metal_stick_errors 6/6; metal_nest.sql still runs after it (11 PASS), nothing replaced" \
  || fail "old database: runs $r1/$r2, not installed $wi, nest $cn, errors $ce, metal_nest.sql again $again, errors after $ce2"
[ "$evr" = 0 ] && pass "check_everything() has no failing line there but those that need the real Monday or a device" || fail "check_everything: $evr failing ($($P -c "select check_name || ': ' || coalesce(if_it_failed, '') from check_everything() where result <> 'PASS'" 2>&1 | head -5 | tr '\n' ' '))"

# ---- 6. each line of check_metal_stick_errors() fails when what it guards is broken
body() { python3 - "$F" "$1" <<'PY'
import sys, re
s = open(sys.argv[1]).read(); name = sys.argv[2]
i = s.index("create or replace function " + name + "("); j = s.index("end $$;", i) + len("end $$;")
if s.find("$$;", i) < j and name.startswith("metal_errors_runs"): j = s.index("$$;", s.index("as $$", i) + 5) + 3
print(s[i:j])
PY
}
brk() { # brk <line> <what> <sql to break it>
  TEMPLATE=sync_base_new bash $B/fresh.sh >/dev/null
  echo "$3" > /tmp/sedb_break.sql; $P -f /tmp/sedb_break.sql >/dev/null 2>&1
  local res; res=$($P -c "select result from check_metal_stick_errors() where step = $1")
  [ "$res" = FAIL ] && pass "Broken: $2, and line $1 fails" || fail "Broken: $2, but line $1 says '$res'"
}
brk 1 "metal_renests without its profile-first rule" "drop policy profile_first on metal_renests;"
brk 2 "metal_stick_errors() keeping misses with no why" "$(body metal_stick_errors | sed "s/if tot > 0 and (p_why is null or/if false and (p_why is null or/")"
brk 3 "the why not emptied when nothing came off wrong" "$(body metal_stick_errors | sed "s/do update set why = excluded.why,/do update set why = coalesce(excluded.why, metal_stick_whys.why),/")"
brk 4 "metal_run_renest() without its part-by-part limit" "$(body metal_run_renest | sed "s/if v_msg is not null then/if false then/")"
brk 5 "the crossed-off sticks not recorded" "$(body metal_run_renest | sed "s/values (p_id, p_old, v_no, v_crossed, metal_by())/values (p_id, p_old, v_no, '{}', metal_by())/")"
brk 6 "every re-nest numbered -2" "$(body metal_run_renest | sed "s/v_no := coalesce((select renest_no from metal_renests where run_id = p_old), 1) + 1;/v_no := 2;/")"
