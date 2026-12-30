#!/bin/bash
# The floor's statuses, sent to Monday once approved (21 Dec 2026, monday_status.sql), against a stand-in Orders board that remembers
# (helpers/monday_board_standin.py) and through the login path (authenticator, as Supabase's API connects, with safeupdate):
#   - what's asked, a manager's approval, and exactly the writes the board got: the right job, column and label, nothing else
#   - the re-read just before writing: changed by hand meanwhile, already there, left In Production, taken off the board: no write
#   - Monday down, slow to answer yes, or refusing the login: kept and retried, then shown as not sent, in words, and Try again
#   - the real run_monday_sync() after a write reads the same back, so nothing is asked twice
#   - by itself ('auto'), off, a wrong column id pointed at Phase, a supervisor, no login
#   - a status pointed at Assembly/QC's column (R-37, 29 Dec): set_monday_column() refuses it; got in another way, swapped, or with
#     Assembly/QC's own not set, approved before or after, by itself: Done never lands there, and Operations says so
#   - a database marked test never calls Monday at all, whatever the address
#   - on the old database the file runs twice, whats_installed() all PASS; each line of check_monday_status() shown to fail
# Needs sync_base_old and sync_base_new (with the file). F=<the file>.
PG="psql -h /tmp/pg -p 5433 -U postgres -q -At -v ON_ERROR_STOP=0"
P="$PG -d sync"; B=/home/claude/sf/base; F=${F:-/home/claude/sf/out/sql/monday_status.sql}
W=http://127.0.0.1:8766; BOARD_PID=
pass() { echo "PASS $1"; }; fail() { echo "FAIL $1"; }
is() { [ "$2" = "$3" ] && pass "$1" || fail "$1 — got: $2 | wanted: $3"; }                 # is <line> <got> <wanted>
LUKE=22222222-2222-2222-2222-222222222222; MIKE=11111111-1111-1111-1111-111111111111
as() { printf "set role authenticated; select set_config('request.jwt.claims', '{\"sub\":\"%s\",\"role\":\"authenticated\"}', false) \\\\g /dev/null\n%s\n" "$1" "$2" > /tmp/ms_as.sql
  psql -h /tmp/pg -p 5433 -U authenticator -d sync -q -At -f /tmp/ms_as.sql 2>&1 | grep -v "^CONTEXT\|^LINE\|^ *\^\|^PL/pgSQL"; }
curl -s -m 2 $W/calls >/dev/null || { PORT=8766 python3 $B/monday_board_standin.py >/dev/null 2>&1 & BOARD_PID=$!; sleep 1.5; }
g() { curl -s -G -m 5 "$W/$1" "${@:2}"; }
WOOD=color_mkxk9za2; METAL=color_mkvyy10r; FC=color_mkvyr1dj; QC=color_mkvyd9kh; PHASE=color_mkwqppkb
J418=13060952631; J099=11462549625; J501=14000000001; J502=14000000002
run() { $P -c "select monday_status_run('$W/')"; }
sync() { $P -c "select run_monday_sync('$W/') ->> 'ok'"; }
open() { $P -c "select coalesce(string_agg(format('%s %s: %s>%s%s', right(project_id, 3), column_key, coalesce(from_label, '-'), to_label, case when state <> 'waiting' then ' ' || state else '' end || case when kind <> 'forward' then ' ' || kind else '' end), '; ' order by project_id, column_key), 'none') from monday_status_changes where state in ('waiting', 'approved', 'failed')"; }
id() { $P -c "select id from monday_status_changes where project_id = '$1' and column_key = '$2' and state in ('waiting', 'approved', 'failed')"; }
ok1() { as $LUKE "select monday_status_decide(array['$(id $1 $2)']::uuid[], true) ->> 'summary'"; }
last() { $P -c "select state || coalesce(' ' || found_label, '') from monday_status_changes where project_id = '$1' and column_key = '$2' order by proposed_at desc, finished_at desc nulls first limit 1"; }
count() { as "$(who $3)" "select set_count((select sp.id from sheet_progress sp join sheets s on s.id = sp.sheet_id join work_orders w on w.id = s.work_order_id and w.is_current join jobs j on j.id = w.job_id where j.project_id = '$1' and s.sheet_number = $2 and sp.department = '$3'), $4)" | grep ERROR; }
who() { case $1 in sanding|finishing) echo $MIKE;; milling|cnc) echo 44444444-4444-4444-4444-444444444444;; metal) echo 55555555-5555-5555-5555-555555555555;; *) echo 66666666-6666-6666-6666-666666666666;; esac; }

board() {   # the four seeded jobs on the stand-in, as Monday would say them, and the app pointed at it
  g mode -d m=ok >/dev/null; g reset >/dev/null
  g put -d id=$J418 --data-urlencode "name=PROJ-00418 Enids Table" >/dev/null; g put -d id=$J099 --data-urlencode "name=PROJ-00099 Oaks Academy" >/dev/null
  g put -d id=$J501 --data-urlencode "name=PROJ-00501 Due soon" >/dev/null; g put -d id=$J502 --data-urlencode "name=PROJ-00502 No date" >/dev/null
  g set -d id=$J418 -d col=$WOOD -d val=CNC >/dev/null; g set -d id=$J418 -d col=$METAL --data-urlencode "val=Ready for cut" >/dev/null
  g set -d id=$J099 -d col=$WOOD -d val=CNC >/dev/null; g set -d id=$J099 -d col=$METAL --data-urlencode "val=No Metal" >/dev/null
  g set -d id=$J501 -d col=$WOOD -d val=Finishing >/dev/null; g set -d id=$J502 -d col=$WOOD -d val=Milling >/dev/null
  $P -c "select vault.create_secret('a-token', 'monday_token') where not exists (select 1 from vault.decrypted_secrets where name = 'monday_token')" >/dev/null 2>&1
  $P -c "select setup_monday_columns('$W/')" >/dev/null 2>/tmp/ms_setup.err; }
TEMPLATE=sync_base_new bash $B/fresh.sh >/dev/null || { fail "fresh database"; exit 1; }
board
[ "$($P -c "select mode from monday_status_state")" = off ] && [ "$(sync)" = true ] && run | grep -q "switched off" && [ "$(open)" = none ] \
  && pass "On a live database it starts switched off: the timer's call does nothing" || fail "starts off: $($P -c "select mode from monday_status_state") $(open) $(cat /tmp/ms_setup.err)"
$P -c "select monday_status_switch('approve')" | grep -q "On: each change waits" || fail "switching on"
run >/dev/null; run >/dev/null
is "What differs is asked, once: 418 moved on, 501 is further along in Monday than the counts, 502 moved on; 99 agrees; Ready for cut is left alone before Metal counts" \
   "$(open)" "418 wood: CNC>Sanding; 501 wood: Finishing>Sanding look; 502 wood: Milling>Sanding"
is "Asking wrote nothing to Monday" "$(g writes)" ""

# ---- who
o1=$(as $MIKE "select monday_status_list()"); o2=$(as $MIKE "select monday_status_decide(array['$(id PROJ-00418 wood)']::uuid[], true)")
o3=$(as $LUKE "select monday_status_run('$W/')"); o4=$(as $LUKE "select monday_status_send('$W/')"); o5=$(as $LUKE "select monday_status_switch('auto')")
o6=$(as $LUKE "insert into monday_status_changes (job_id, project_id, column_key, to_label, kind, why) select id, project_id, 'wood', 'Done', 'forward', 'x' from jobs where project_id = 'PROJ-00099'")
o7=$(as $LUKE "update monday_status_changes set state = 'approved' where state = 'waiting'"); o8=$(psql -h /tmp/pg -p 5433 -U authenticator -d sync -q -At -c "set role anon" -c "select monday_status_list()" 2>&1)
n=0; for o in "$o1" "$o2" "$o3" "$o4" "$o5" "$o6" "$o7" "$o8"; do echo "$o" | grep -q -E "ERROR: .*(permission denied|Only a manager)" && n=$((n+1)); done
[ $n = 8 ] && [ "$(g writes)" = "" ] && pass "Refused: a supervisor's list and approval; and to a manager's own login, running it, sending, the switch and writing either table; no login" || fail "who: $n of 8 refused"

# ---- approve and send
s=$(ok1 PROJ-00418 wood)
echo "$s" | grep -q "1 approved. It goes to Monday within five minutes" && pass "A manager approves one through the API (safeupdate on), and is told when it goes" || fail "approve: $s"
run >/dev/null
is "The board got exactly that one write: the right job, column and label" "$(g writes)" "$J418 $WOOD Sanding"
is "…Monday says Sanding, and it's kept as sent with who approved it" "$(g get -d id=$J418 -d col=$WOOD) / $($P -c "select state || ' by ' || decided_by_name from monday_status_changes where project_id = 'PROJ-00418'")" "Sanding / sent by Luke H"
sync >/dev/null; run >/dev/null; run >/dev/null
is "The sync reads the same back, and it isn't asked again" "$(open) / $(g writes | wc -l)" "501 wood: Finishing>Sanding look; 502 wood: Milling>Sanding / 0"      # (writes has one line with no newline at its end)

# ---- the re-read
g reset >/dev/null; ok1 PROJ-00502 wood >/dev/null; g set -d id=$J502 -d col=$WOOD -d val=Finishing >/dev/null; run >/dev/null
is "Changed by hand in Monday after the approval: nothing is written, what it found is kept, and it's asked again as one to look at" \
   "$(g writes)/$($P -c "select state || ' ' || found_label from monday_status_changes where project_id = 'PROJ-00502' and state = 'changed'")/$(open)" "/changed Finishing/501 wood: Finishing>Sanding look; 502 wood: Finishing>Sanding look"
ok1 PROJ-00502 wood >/dev/null; g set -d id=$J502 -d col=$WOOD -d val=Sanding >/dev/null; run >/dev/null
is "Already what it should be when it gets there: marked sent, nothing written" "$(g writes)/$(last PROJ-00502 wood)" "/sent Sanding"
ok1 PROJ-00501 wood >/dev/null; g set -d id=$J501 -d col=$PHASE -d val=Delivery >/dev/null; run >/dev/null
is "Left In Production in Monday meanwhile: nothing written, put away" "$(g writes)/$($P -c "select state || ': ' || note from monday_status_changes where project_id = 'PROJ-00501' order by finished_at desc nulls last limit 1")" "/cleared: The job had left In Production in Monday."
g set -d id=$J501 -d col=$PHASE --data-urlencode "val=In Production" >/dev/null; run >/dev/null; ok1 PROJ-00501 wood >/dev/null; g set -d id=$J501 -d col=state -d val=archived >/dev/null; run >/dev/null
is "Archived on the board: nothing written, and it says so" "$(g writes)/$($P -c "select state || ': ' || last_error from monday_status_changes where id = '$(id PROJ-00501 wood)'")" "/failed: Monday doesn't show this job on the Orders board any more."
g set -d id=$J501 -d col=state -d val=active >/dev/null

# ---- Monday down, refusing, or not doing it
ok1 PROJ-00501 wood >/dev/null; g mode -d m=down >/dev/null; run >/dev/null
a=$($P -c "select state || ' ' || tries from monday_status_changes where id = '$(id PROJ-00501 wood)'"); run >/dev/null; run >/dev/null; run >/dev/null; run >/dev/null
b=$($P -c "select state || ' ' || tries || ' ' || (last_error like '%error (500)%') from monday_status_changes where id = '$(id PROJ-00501 wood)'")
is "Monday down: kept and tried again every run; after five it's shown as not sent, with why" "$a / $b" "approved 1 / failed 5 true"
g mode -d m=ok >/dev/null; run >/dev/null; c=$(g writes); ok1 PROJ-00501 wood >/dev/null; run >/dev/null
is "…it doesn't go by itself after that; Try again sends it" "$c/$(g writes)" "/$J501 $WOOD Sanding"
count PROJ-00418 1 metal 1; g reset >/dev/null; run >/dev/null; ok1 PROJ-00418 metal >/dev/null; g mode -d m=perm >/dev/null; run >/dev/null
is "Monday refuses the app's login: shown at once, in words" "$($P -c "select from_label || '>' || to_label || ' ' || state || ' ' || (last_error like 'Monday''s login for the app isn''t allowed%') from monday_status_changes where id = '$(id PROJ-00418 metal)'")" "Ready for cut>Welding failed true"
g mode -d m=deaf >/dev/null; ok1 PROJ-00418 metal >/dev/null; run >/dev/null
is "Monday says yes but the status didn't change: not taken as sent" "$($P -c "select state || ' ' || (last_error like '%reads \"Ready for cut\"%') from monday_status_changes where id = '$(id PROJ-00418 metal)'")" "approved true"
g mode -d m=ok >/dev/null; g reset >/dev/null; run >/dev/null
is "…and it goes at the next run" "$(g writes)" "$J418 $METAL Welding"
g mode -d m=401 >/dev/null; count PROJ-00418 4 sanding 3; $P -c "select 1" >/dev/null; run >/dev/null; g mode -d m=ok >/dev/null

# ---- never the wrong thing
for s in 4 5 6 7 8 9; do q=$($P -c "select sp.qty_required from sheet_progress sp join sheets s on s.id = sp.sheet_id join work_orders w on w.id = s.work_order_id join jobs j on j.id = w.job_id where j.project_id = 'PROJ-00418' and s.sheet_number = $s and sp.department = 'sanding'"); count PROJ-00418 $s sanding $q; done
# (29 Dec, R-37) set_monday_column() refuses the slip; point() is the same slip got in some other way, after the approval
slip=0; for c in $PHASE $QC $METAL $FC color_mkvy4cw1; do $P -c "select set_monday_column('wood', '$c')" 2>&1 | grep -q "Nothing was changed. $c is the .* column in Monday, so Wood Status can't use it" && slip=$((slip+1)); done
is "set_monday_column() refuses to point Wood Status at Phase's, Assembly/QC's, Metal's, Full Custom's or Handed Off's column, in words, and leaves it where it was" "$slip/$($P -c "select column_id from monday_columns where key = 'wood'")" "5/$WOOD"
point() { $P -c "update monday_columns set column_id = $2, found_by = 'setup' where key = '$1'" >/dev/null; }
says() { as $LUKE "select monday_status_list() ->> 'missing'"; }
g reset >/dev/null; run >/dev/null; ok1 PROJ-00418 wood >/dev/null; point wood "'$PHASE'"; run >/dev/null
is "Wood Status pointed at Phase's column by mistake: refused, nothing written" "$(g writes)/$(g get -d id=$J418 -d col=$PHASE)" "/In Production"
point wood "'$WOOD'"; $P -c "select set_monday_column('wood', '$WOOD')" >/dev/null 2>&1; sync >/dev/null; run >/dev/null; ok1 PROJ-00418 wood >/dev/null; run >/dev/null
is "…pointed back, Finishing goes" "$(g writes)" "$J418 $WOOD Finishing"
# every Assembly / QC piece counted: Working on it, never Done
$P -c "update sheet_progress sp set qty_done = qty_required from sheets s join work_orders w on w.id = s.work_order_id join jobs j on j.id = w.job_id where s.id = sp.sheet_id and j.project_id = 'PROJ-00099'" >/dev/null
# R-37: every wood piece counted, so Wood's label is Done, the one Assembly/QC's column must never get. Three ways to be wrong; Assembly/QC reads Not ready, as Wood would
qcwas=$(g get -d id=$J099 -d col=$QC); g reset >/dev/null
wrong() { # wrong <what> <approve before the slip or after: before|after>; the slip itself is slip_in
  run >/dev/null; [ $2 = before ] && { ok1 PROJ-00099 wood >/dev/null; slip_in; } || { slip_in; sync >/dev/null; }
  run >/dev/null; said=$(says); as $LUKE "select monday_status_decide((select array_agg((e ->> 'id')::uuid) from jsonb_array_elements(monday_status_list() -> 'open') e where e ->> 'what' in ('Wood Status', 'Assembly/QC Status')), true)" >/dev/null 2>&1
  $P -c "select monday_status_send('$W/')" >/dev/null; run >/dev/null
  is "$1: nothing written to it, Done never lands there, and Operations says so" "$(g writes)/$(g get -d id=$J099 -d col=$QC)/$(echo "$said" | grep -c "Wood Status is pointed at the Assembly/QC Status column in Monday")" "/$qcwas/1"
  point wood "'$WOOD'"; point assembly_qc "'$QC'"; g set -d id=$J099 -d col=$QC --data-urlencode "val=$qcwas" >/dev/null; sync >/dev/null; g reset >/dev/null; }
slip_in() { point wood "'$QC'"; }
wrong "Wood Status on Assembly/QC's column, approved just before the slip" before
wrong "Wood Status on Assembly/QC's column, the list worked out after the slip" after
slip_in() { point assembly_qc null; point wood "'$QC'"; }
wrong "…with Assembly/QC's own column not set" after
slip_in() { point wood "'$QC'"; point assembly_qc "'$WOOD'"; }
wrong "…with the two swapped" after
slip_in() { point wood "'$QC'"; $P -c "select monday_status_switch('auto')" >/dev/null; run >/dev/null; $P -c "update monday_status_changes set proposed_at = now() - interval '9 minutes' where state = 'waiting'" >/dev/null; }
wrong "…and by itself" after; $P -c "select monday_status_switch('approve')" >/dev/null; run >/dev/null
is "Every status back on its own column: Operations has nothing to say" "$(says)" "[]"
$P -c "select * from setup_monday_columns('$W/')" 2>/dev/null | grep -c "PASS" > /tmp/ms_setup_n
is "setup_monday_columns() still finds all five by their titles, the slip guard not in its way" "$(cat /tmp/ms_setup_n)" 5
g reset >/dev/null; run >/dev/null; as $LUKE "select monday_status_decide((select array_agg((e ->> 'id')::uuid) from jsonb_array_elements(monday_status_list() -> 'open') e where e ->> 'project_id' = 'PROJ-00099'), true)" >/dev/null; run >/dev/null
is "A job with every piece through QC: Wood goes to Done, Assembly/QC only to Working on it" "$(g writes | sort)" "$(printf "$J099 $QC Working on it\n$J099 $WOOD Done" | sort)"
g set -d id=$J099 -d col=$QC -d val=Done >/dev/null; sync >/dev/null; run >/dev/null
is "…and once a person sets Done in Monday, it's left alone" "$(open | grep -c '099 assembly_qc')" 0

# ---- left alone, by itself, off
run >/dev/null; count PROJ-00502 1 sanding 1; g set -d id=$J502 -d col=$WOOD -d val=Milling >/dev/null; sync >/dev/null; run >/dev/null
as $LUKE "select monday_status_decide(array['$(id PROJ-00502 wood)']::uuid[], false) ->> 'summary'" > /tmp/ms_left; run >/dev/null; run >/dev/null
is "Leave Monday as it is: kept as left, not asked again" "$(grep -c 'left as Monday has it' /tmp/ms_left)/$(open | grep -c '502 wood')" "1/0"
g set -d id=$J502 -d col=$WOOD -d val=Sanding >/dev/null; sync >/dev/null      # back to what the app set last
$P -c "select monday_status_switch('auto')" >/dev/null; g reset >/dev/null; for s in 1 2; do count PROJ-00502 $s sanding 2; done; run >/dev/null
a=$(g writes); $P -c "update monday_status_changes set proposed_at = now() - interval '6 minutes' where state = 'waiting'" >/dev/null
g set -d id=$J501 -d col=$WOOD -d val=Done >/dev/null; sync >/dev/null; run >/dev/null
is "By itself: a step forward waits one run, then goes with no one asked; one changed by hand in Monday still waits for a person" \
   "$a/$(g writes)/$(open | grep -o '501 wood: Done>Sanding look')/$($P -c "select decided_by_name from monday_status_changes where project_id = 'PROJ-00502' and state = 'sent' order by finished_at desc limit 1")" "/$J502 $WOOD Finishing/501 wood: Done>Sanding look/By itself"
$P -c "update monday_sync_log set run_at = run_at - interval '3 hours' where id > 0" >/dev/null; count PROJ-00501 1 sanding 1; $P -c "update monday_status_changes set state = 'cleared' where state = 'waiting'" >/dev/null
is "The sync broken for over an hour: nothing new is asked on old news" "$(run | grep -c "hasn't been read in the last hour")/$(open)" "1/none"
$P -c "select monday_status_switch('off')" >/dev/null; g reset >/dev/null; run >/dev/null; is "Switched off: nothing runs, Monday isn't called" "$(g calls)" 0
is "Whose Monday login the app uses, in words" "$($P -c "select monday_status_login('$W/')" | grep -c 'as Stand-in Person')" 1

# ---- the test database
TEMPLATE=sync_base_new bash $B/fresh.sh >/dev/null; $P -c "delete from progress_events where id > 0" -c "select this_is_the_test_database()" >/dev/null 2>&1
[ "$($P -c "select which_database()")" = test ] || $P -c "insert into database_site (one, site) values (true, 'test') on conflict do nothing" >/dev/null
$P -1 -f $F >/dev/null 2>&1; board; $P -c "select monday_status_switch('approve')" >/dev/null; sync >/dev/null; run >/dev/null; g reset >/dev/null
s=$(ok1 PROJ-00418 wood); run >/dev/null; $P -c "select monday_status_send('$W/')" >/dev/null; $P -c "select monday_status_switch('auto')" >/dev/null
$P -c "update monday_status_changes set proposed_at = now() - interval '9 minutes' where state = 'waiting'" >/dev/null; run >/dev/null; run >/dev/null
is "Marked test: approved by hand or by itself, nothing calls Monday at all; each is kept as what it would have sent" \
   "$(g calls)/$(g writes)/$(echo "$s" | grep -c 'nothing goes to Monday')/$($P -c "select string_agg(right(project_id, 3) || ' ' || state, ', ' order by project_id) from monday_status_changes where state = 'tried'")" "0//1/418 tried, 502 tried"
is "…and the same change isn't asked again" "$(open)" "501 wood: Finishing>Sanding look"

# ---- the old database, and the check's own lines
TEMPLATE=sync_base_old bash $B/fresh.sh >/dev/null
if [ "$($P -c "select to_regprocedure('monday_status_run(text)') is null")" = t ]; then
  for i in 1 2; do $PG -1 -v ON_ERROR_STOP=1 -d sync -f $F > /tmp/ms_old$i 2>&1 || fail "paste $i on the old database: $(grep ERROR /tmp/ms_old$i | head -1)"; done
  is "On the old database the file runs twice, its check full, every file still installed" "$(grep -c '|PASS|' /tmp/ms_old2)/$(grep -c '|FAIL|' /tmp/ms_old2)/$($P -c "select count(*) from whats_installed() w where w::text like '%FAIL%'")" "10/0/0"
else echo "SKIP On the old database the file runs twice: it's live now (shown 21 Dec 2026)"; fi
TEMPLATE=sync_base_new bash $B/fresh.sh >/dev/null
brk() { # brk <line> <what> <sql>: in one undone transaction, break it and read which lines fail
  got=$(printf "begin;\n%s\nselect coalesce(string_agg(step::text, ',' order by step), 'none') from check_monday_status() where result = 'FAIL';\nrollback;\n" "$3" | $P 2>/tmp/ms_brk.err | tail -1)
  echo ",$got," | grep -q ",$1," && pass "check line $1 fails when $2" || fail "check line $1 when $2: failing lines were $got $(head -1 /tmp/ms_brk.err)"; }
def() { $P -c "select pg_get_functiondef('$1'::regproc)"; }
brk 1 "Assembly/QC Done is let through" "$(def monday_status_allowed | sed "s/'Working on it')        -- never.*/'Working on it', 'Done')/; s/^\$function\$\$/\$function\$;/")"
brk 1 "the table's own rule is gone" "alter table monday_status_changes drop constraint monday_status_only_allowed;"
brk 2 "a login may run the sender" "grant execute on function monday_status_send(text) to authenticated;"
brk 2 "a login may write the changes" "grant update on monday_status_changes to authenticated;"
brk 3 "Full Custom's sheets count as wood" "$(def monday_status_now | sed "s/ and not p.fc$//; s/^\$function\$\$/\$function\$;/")"
brk 3 "counted Assembly / QC reads Done" "$(def monday_status_now | sed "s/then 'Working on it' else 'Ready to be started' end as label/then 'Done' else 'Ready to be started' end as label/; s/^\$function\$\$/\$function\$;/")"
brk 4 "waiting to go counts as gone" "$(def monday_status_now | sed "s/x.returned_on is null and not x.waiting/x.returned_on is null/g; s/^\$function\$\$/\$function\$;/")"
brk 5 "a step back isn't marked" "$(def monday_status_wanted | sed "s/ or y.r_new < y.r_said or/ or/; s/^\$function\$\$/\$function\$;/")"
brk 6 "anyone may approve" "$(def monday_status_decide | sed "s/if not is_manager()/if false/; s/^\$function\$\$/\$function\$;/")"
brk 6 "the changes can be read by all" "drop policy read_monday_status_changes on monday_status_changes; create policy read_monday_status_changes on monday_status_changes for select to authenticated using (true);"
brk 7 "the test database isn't held back" "$(def monday_status_send | sed "s/if which_database() <> 'live' then/if false then/; s/^\$function\$\$/\$function\$;/")"
brk 8 "one left alone is asked again" "$(def monday_status_refresh | sed "s/c.state in ('left', 'tried')/false/; s/^\$function\$\$/\$function\$;/")"
brk 8 "by itself takes the ones to look at" "$(def monday_status_refresh | sed "s/ and kind = 'forward'//; s/^\$function\$\$/\$function\$;/")"
brk 9 "its timer is missing on a database with a Monday token" "select vault.create_secret('x', 'monday_token'); select cron.unschedule(jobname) from cron.job where jobname = 'shop-floor-monday-status';"
brk 10 "a status may use another's column" "create or replace function monday_status_column_owner(p_key text, p_column_id text) returns text language sql stable as 'select null::text';"
brk 10 "only two on the same column are caught" "$(def monday_status_column_owner | sed "s/where b.id = btrim/where false and b.id = btrim/; s/^\$function\$\$/\$function\$;/")"
brk 10 "set_monday_column() lets the slip in" "drop trigger monday_status_own_column on monday_columns;"
brk 10 "it's asked all the same" "$(def monday_status_wanted | sed "s/ and mc.key in (select k.key from monday_columns k where .* is null)//; s/^\$function\$\$/\$function\$;/")"
brk 10 "one is pointed wrong right now" "update monday_columns set column_id = '$QC', found_by = 'setup' where key = 'wood';"
[ -n "$BOARD_PID" ] && kill $BOARD_PID 2>/dev/null; true
