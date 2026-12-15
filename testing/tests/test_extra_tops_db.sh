#!/bin/bash
# Extra tops (13 Dec, lumber pulls build 3: lumber.sql's section 8b), through the login path (authenticator, as Supabase's API
# connects, with safeupdate):
#   - a manager logs a top through the API and gets the next number; sent twice, it is kept once; Other needs a few words
#   - the Lumber login reads the tops on the rack (lumber_data()), uses one, marks Won't work and Not there, and takes back its
#     own entries (Entered by mistake through the API: safeupdate, every update says which rows); it can't log a top, throw one
#     out, take one off the record, read the count, or write or delete a row of either table
#   - a floor supervisor, a look-up login and a login with no profile read no extra top and can't mark one
#   - a manager reads the export's extra-top line (and the Lumber login doesn't)
#   - each of check_lumber()'s extra-top lines (17 to 21) fails when what it guards is broken, one break at a time (12 breaks)
# Needs sync_base_new (with the file). F=<the file>, SQL=<the new sql folder>.
PG="psql -h /tmp/pg -p 5433 -U postgres -q -At -v ON_ERROR_STOP=0"
P="$PG -d sync"
B=/home/claude/sf/base
pass() { echo "PASS $1"; }; fail() { echo "FAIL $1"; }
LUM=1b1b1b1b-0000-4000-8000-000000000001; NOBODY=1b1b1b1b-0000-4000-8000-000000000002; SALLY=1b1b1b1b-0000-4000-8000-000000000003
MIKE=11111111-1111-1111-1111-111111111111; LUKE=22222222-2222-2222-2222-222222222222
as() { # as <uuid> <sql>: the way the API does it; prints rows and ERROR lines
  printf "set role authenticated; select set_config('request.jwt.claims', '{\"sub\":\"%s\",\"role\":\"authenticated\"}', false) \\\\g /dev/null\n%s\n" "$1" "$2" > /tmp/xdb_as.sql
  psql -h /tmp/pg -p 5433 -U authenticator -d sync -q -At -v ON_ERROR_STOP=0 -f /tmp/xdb_as.sql 2>&1 | grep -v "^CONTEXT\|^LINE\|^ *\^\|^PL/pgSQL"; }
refused() { echo "$1" | grep -q -E "ERROR: .*(permission denied|lumber page is for|Only a manager|insufficient|not allowed)"; }

TEMPLATE=sync_base_new bash $B/fresh.sh >/dev/null || { fail "fresh database"; exit 1; }
cat > /tmp/xdb_setup.sql <<SQL
insert into auth.users (id, email) values ('$LUM', 'lumber@example.com'), ('$NOBODY', 'nobody@example.com'), ('$SALLY', 'sally@example.com') on conflict do nothing;
insert into profiles (id, full_name, role, departments) values ('$SALLY', 'Sally (sales)', 'supervisor', '{}') on conflict do nothing;
select set_look_up('sally@example.com');
select set_lumber_login('lumber@example.com');
update lumber_switches set is_on = true;
insert into lumber_pullers (name, added_by_name) values ('Sam', 'test');
insert into jobs (monday_item_id, project_id, name, is_active, phase, delivery_date, handed_off)
  values (-860001, 'PROJ-08601', 'Extra tops db', true, 'In Production', local_today() + 30, true);
insert into work_orders (job_id) select id from jobs where project_id = 'PROJ-08601';
insert into sheets (work_order_id, sheet_number, qty, item_code, species, shape, width, length, thickness)
  select w.id, 1, 2, 'TT-3060-MP', 'Maple', 'Rectangle', '30"', '60"', '1.25"' from work_orders w join jobs j on j.id = w.job_id where j.project_id = 'PROJ-08601';
insert into sheet_progress (sheet_id, department, qty_required, qty_done)
  select s.id, 'milling', 2, 0 from sheets s join work_orders w on w.id = s.work_order_id join jobs j on j.id = w.job_id where j.project_id = 'PROJ-08601';
SQL
$P -f /tmp/xdb_setup.sql >/dev/null 2>&1
JOB=$($P -c "select id from jobs where project_id = 'PROJ-08601'"); PULLER=$($P -c "select id from lumber_pullers where name = 'Sam'")
CID=5e5e5e5e-0000-4000-8000-0000000000a1

# ---- 1. a manager logs a top through the API
o=$(as $LUKE "select lumber_extra_log('$CID', '{\"species\":\"Maple\",\"thickness_in\":1.25,\"width_in\":30,\"length_in\":61,\"why\":\"sanded_through\",\"job_id\":\"$JOB\",\"sheet_number\":1}'::jsonb) ->> 'label'")
o2=$(as $LUKE "select lumber_extra_log('$CID', '{\"species\":\"Maple\",\"thickness_in\":1.25,\"width_in\":30,\"length_in\":61,\"why\":\"sanded_through\"}'::jsonb) ->> 'label'")
o3=$(as $LUKE "select lumber_extra_log('5e5e5e5e-0000-4000-8000-0000000000a2', '{\"species\":\"Maple\",\"thickness_in\":1.25,\"width_in\":30,\"length_in\":61,\"why\":\"other\"}'::jsonb)")
o4=$(as $LUKE "select lumber_extra_log('5e5e5e5e-0000-4000-8000-0000000000a3', '{\"species\":\"Not a wood\",\"thickness_in\":1.25,\"width_in\":30,\"length_in\":61,\"why\":\"glue_line\"}'::jsonb)")
n=$($P -c "select count(*) from lumber_extra_tops")
[ "$o" = "S-001" ] && [ "$o2" = "S-001" ] && [ "$n" = "1" ] && echo "$o3" | grep -q "a few words" && echo "$o4" | grep -q "Pick the wood" \
  && pass "A manager logs a top through the API: S-001; sent twice, kept once; Other needs a few words; a wood not on the lumber list is refused" \
  || fail "manager log: $o / $o2 / $n rows / $o3 / $o4"
TOP=$($P -c "select id from lumber_extra_tops where number = 1")

# ---- 2. the Lumber login: reads the rack, can't log, throw out, take off, read the count, or write the tables
d=$(as $LUM "select jsonb_array_length(lumber_data() -> 'extras') || ' ' || jsonb_array_length(lumber_data() -> 'extra_whys')")
r1=$(as $LUM "select lumber_extra_log(gen_random_uuid(), '{\"species\":\"Maple\",\"thickness_in\":1.25,\"width_in\":30,\"length_in\":60,\"why\":\"glue_line\"}'::jsonb)")
r2=$(as $LUM "select lumber_extra_mark(gen_random_uuid(), '{\"kind\":\"tossed\",\"top_id\":\"$TOP\"}'::jsonb)")
r3=$(as $LUM "select lumber_extra_mistake('top', '$TOP', null)")
r4=$(as $LUM "select lumber_extra_tally(null)")
r5=$(as $LUM "insert into lumber_extra_tops (client_id, number, species, thickness_in, width_in, length_in, why, by_name) values (gen_random_uuid(), 50, 'Maple', 1, 1, 1, 'glue_line', 'x')")
r6=$(as $LUM "update lumber_extra_tops set voided_at = now() where id = '$TOP'")
r7=$(as $LUM "delete from lumber_extra_tops where id = '$TOP'")
r8=$(as $LUM "insert into lumber_extra_events (client_id, top_id, kind, by_name) values (gen_random_uuid(), '$TOP', 'not_there', 'x')")
r9=$(as $LUM "select count(*) from v_lumber_export")
k=0; for r in "$r1" "$r2" "$r3" "$r4" "$r5" "$r6" "$r7" "$r8"; do refused "$r" && k=$((k+1)); done
[ "$d" = "1 9" ] && [ $k = 8 ] && [ "$r9" = "0" ] && pass "The Lumber login reads the top on the rack and the list of whys, and is refused logging, throwing out, taking off, the count, and writing or deleting either table (8 of 8); no export" \
  || fail "Lumber login: data '$d', refused $k of 8, export '$r9' ($r1 | $r2 | $r6 | $r7)"

# ---- 3. a floor supervisor, a look-up login and a login with no profile get nothing
k=0
for who in $MIKE $SALLY $NOBODY; do
  c=$(as $who "select count(*) from lumber_extra_tops"); v=$(as $who "select count(*) from v_lumber_extra_tops"); e=$(as $who "select count(*) from lumber_extra_events")
  m=$(as $who "select lumber_extra_mark(gen_random_uuid(), '{\"kind\":\"not_there\",\"top_id\":\"$TOP\",\"puller_id\":\"$PULLER\"}'::jsonb)")
  [ "$c" = "0" ] && [ "$v" = "0" ] && [ "$e" = "0" ] && refused "$m" && k=$((k+1))
done
[ $k = 3 ] && pass "A floor supervisor, a look-up login and a login with no profile read no extra top and can't mark one" || fail "outsiders: $k of 3"

# ---- 4. the Lumber login uses the top, then takes it back through the API (safeupdate)
LIST=5e5e5e5e-0000-4000-8000-0000000000b1
u=$(as $LUM "select lumber_extra_use('$LIST', '{\"puller_id\":\"$PULLER\",\"top_id\":\"$TOP\",\"job_id\":\"$JOB\",\"sheet_number\":1,\"width_in\":30,\"length_in\":60,\"thickness_in\":1.25,\"n\":1}'::jsonb) ->> 'reclaimed_bf'")
s1=$($P -c "select status from v_lumber_extra_tops where id = '$TOP'")
x=$(as $LUKE "select count(*) from v_lumber_export where what = 'extra top used' and extra_top like 'S-001 · Maple 30%' and reclaimed_bf = 18.75")
line=$($P -c "select id from lumber_pulls where list_id = '$LIST'")
mk=$(as $LUM "select lumber_mistake('line', '$line', 'test') ->> 'lines'")
s2=$($P -c "select status from v_lumber_extra_tops where id = '$TOP'")
[ "$u" = "18.75" ] && [ "$s1" = "used" ] && [ "$x" = "1" ] && [ "$mk" = "1" ] && [ "$s2" = "rack" ] \
  && pass "The Lumber login uses S-001 on the sheet (18.75 bd ft reclaimed), the export has the line for a manager, and Entered by mistake through the API puts it back on the rack" \
  || fail "use: reclaimed '$u', status '$s1', export '$x', mistake '$mk', after '$s2'"

# ---- 5. Won't work and Not there through the API, and taking them back
w=$(as $LUM "select lumber_extra_mark('5e5e5e5e-0000-4000-8000-0000000000c1', '{\"kind\":\"wont_work\",\"top_id\":\"$TOP\",\"puller_id\":\"$PULLER\",\"job_id\":\"$JOB\",\"sheet_number\":1}'::jsonb) ->> 'id'")
nt=$(as $LUM "select lumber_extra_mark('5e5e5e5e-0000-4000-8000-0000000000c2', '{\"kind\":\"not_there\",\"top_id\":\"$TOP\",\"puller_id\":\"$PULLER\"}'::jsonb) ->> 'id'")
again=$(as $LUM "select lumber_extra_mark('5e5e5e5e-0000-4000-8000-0000000000c2', '{\"kind\":\"not_there\",\"top_id\":\"$TOP\",\"puller_id\":\"$PULLER\"}'::jsonb) ->> 'already'")
s3=$($P -c "select status from v_lumber_extra_tops where id = '$TOP'")
b1=$(as $LUM "select lumber_extra_mistake('event', '$nt', 'it was there') ->> 'entries'"); b2=$(as $LUM "select lumber_extra_mistake('event', '$w', null) ->> 'entries'")
s4=$($P -c "select status from v_lumber_extra_tops where id = '$TOP'"); ev=$($P -c "select count(*) || '/' || count(*) filter (where voided_at is not null) from lumber_extra_events")
[ -n "$w" ] && [ "$again" = "true" ] && [ "$s3" = "not_there" ] && [ "$b1" = "1" ] && [ "$b2" = "1" ] && [ "$s4" = "rack" ] && [ "$ev" = "2/2" ] \
  && pass "Won't work and Not there through the API (sent twice, kept once); Entered by mistake takes each back; both kept, marked" \
  || fail "marks: wont '$w', again '$again', '$s3', back $b1 $b2, '$s4', events $ev"

# ---- 6. each extra-top line of check_lumber() fails when what it guards is broken
brk() { # brk <line> <what> <sql>
  TEMPLATE=sync_base_new bash $B/fresh.sh >/dev/null; $P -c "$3" >/tmp/xdb_brk.log 2>&1 || { fail "line $1 ($2): the break didn't apply: $(tail -1 /tmp/xdb_brk.log)"; return; }
  f=$($P -c "select string_agg(step::text, ',' order by step) from check_lumber() where result <> 'PASS'")
  echo ",$f," | grep -q ",$1," && pass "check_lumber() line $1 catches $2 (failing: $f)" || fail "check_lumber() line $1 didn't catch $2 (failing: ${f:-none})"; }
fn() { echo "do \$b\$ begin execute replace(pg_get_functiondef('$1'::regprocedure), \$r\$$2\$r\$, \$r\$$3\$r\$); end \$b\$"; }
brk 17 "a number given again after one was entered by mistake" "$(fn 'lumber_extra_log(uuid, jsonb)' 'select coalesce(max(number), 0) + 1 into v_n from lumber_extra_tops;' 'select coalesce(max(number) filter (where voided_at is null), 0) + 1 into v_n from lumber_extra_tops;')"
brk 17 "the Lumber login allowed to log a top" "$(fn 'lumber_extra_log(uuid, jsonb)' "if not is_manager() then raise exception 'Only a manager logs" "if not lumber_ok() then raise exception 'Only a manager logs")"
brk 17 "the Lumber login allowed to throw a top out" "$(fn 'lumber_extra_mark(uuid, jsonb)' "if v_kind = 'tossed' and not is_manager() then" 'if false then')"
brk 18 "the prototype's rule (as wide as the table but longer doesn't fit)" "$(fn 'lumber_extra_fit(numeric, numeric, numeric, numeric, boolean, numeric)' 'when abs(x - t) <= 0.07 then 1' 'when false then 1')"
brk 18 "a rectangle turned to fit" "$(fn 'lumber_extra_fit(numeric, numeric, numeric, numeric, boolean, numeric)' 'when coalesce(p_round, false) then' 'when true then')"
brk 18 "Won't work taking the top off the rack for every table" "$(fn 'lumber_extra_mark(uuid, jsonb)' 'values (p_client_id, x.id, v_kind,' "values (p_client_id, x.id, case when v_kind = 'wont_work' then 'not_there' else v_kind end,")"
brk 19 "a use that doesn't check the fit" "$(fn 'lumber_extra_use(uuid, jsonb)' 'if v_n is null or v_n < 1 or v_n > v_fit or' 'if v_n is null or v_n < 1 or')"
brk 19 "a use that leaves the sheet on the list" "$(fn 'lumber_queue()' "and p.kind = 'pull' and p.voided_at is null)" "and p.kind = 'pull' and p.source <> 'extra' and p.voided_at is null)")"
brk 19 "Undo that leaves the top used" "do \$b\$ begin execute 'create or replace view v_lumber_extra_tops with (security_invoker = true) as ' || replace(pg_get_viewdef('v_lumber_extra_tops'::regclass), 'p.voided_at IS NULL', 'true'); end \$b\$"
brk 20 "the Lumber login putting back a thrown-out top" "$(fn 'lumber_extra_mistake(text, uuid, text)' "if e.kind = 'tossed' and not is_manager() then" 'if false then')"
brk 20 "Entered by mistake that doesn't put a top back" "$(fn 'lumber_extra_mistake(text, uuid, text)' 'update lumber_extra_events set voided_at = now(),' 'update lumber_extra_events set note = note,')"
brk 21 "the percentage over the tops reused, not every top logged" "$(fn 'lumber_extra_tally(integer)' '/ sum(board_feet)) end' "/ nullif(sum(board_feet) filter (where status = 'used'), 0)) end")"
