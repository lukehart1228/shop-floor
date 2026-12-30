#!/bin/bash
# The pipeline, its database (29 Dec, pipeline.sql):
#   - on the old database (live's files) the file runs twice, one transaction each, and nothing that was there changed
#   - run_pipeline_sync() against a stand-in Quotes board (quotes_standin.py): three pages, tidying, changes, a quote that leaves and comes
#     back; a board that's empty, hidden, refusing, down or stopping partway changes nothing and says why; no price is ever asked for,
#     nothing is ever written
#   - through the login path: a manager reads and saves; a supervisor, a login with no profile and no login don't
#   - each line of check_pipeline() fails when what it guards is broken, one break at a time
# Needs sync_base_new and sync_base_old. F=<the file>.
PG="psql -h /tmp/pg -p 5433 -U postgres -q -At -v ON_ERROR_STOP=0"; P="$PG -d sync"; B=/home/claude/sf/base; W=http://127.0.0.1:8767
F=${F:-/home/claude/sf/out/sql/pipeline.sql}
pass() { echo "PASS $1"; }; fail() { echo "FAIL $1"; }; is() { [ "$2" == "$3" ] && pass "$1" || fail "$1: got '$2', wanted '$3'"; }
full() { $P -c "select count(*) filter (where result = 'PASS') || '/' || count(*) from check_pipeline()" 2>&1 | tail -1; }
as() { psql -h /tmp/pg -p 5433 -U authenticator -d sync -q -At -c "set role $1" -c "select set_config('request.jwt.claims', '$2', false)" -c "$3" 2>&1 | tail -n +2; }
LUKE='{"sub":"22222222-2222-2222-2222-222222222222","role":"authenticated"}'; MIKE='{"sub":"11111111-1111-1111-1111-111111111111","role":"authenticated"}'; NOBODY='{"sub":"12121212-1212-1212-1212-121212121212","role":"authenticated"}'
shape() { $P -c "select 'f ' || p.oid::regprocedure || md5(pg_get_functiondef(p.oid)) || coalesce(p.proacl::text, '') from pg_proc p where pronamespace = 'public'::regnamespace and prokind = 'f' and proname not like '%pipeline%'
  union all select 'c ' || c.relname || c.relkind::text || c.relrowsecurity::text || coalesce(c.relacl::text, '') || coalesce(md5(case when c.relkind = 'v' then pg_get_viewdef(c.oid) end), '') from pg_class c where relnamespace = 'public'::regnamespace and relkind in ('r', 'v') and relname not like '%pipeline%'
  union all select 'p ' || tablename || policyname || coalesce(qual, '') from pg_policies where tablename not like '%pipeline%' order by 1"; }

TEMPLATE=sync_base_old bash $B/fresh.sh >/dev/null || { fail "fresh database"; exit 1; }
if [ "$($P -c "select to_regclass('public.pipeline_quotes') is not null")" == t ]; then echo "SKIP the file on the old database: it's live already"; else
shape > /tmp/pi_before
once() { psql -h /tmp/pg -p 5433 -U postgres -d sync -q -1 -v ON_ERROR_STOP=1 -f $F; }
once >/tmp/pi1.out 2>&1 && once >/tmp/pi2.out 2>&1 && pass "The file runs twice on live's database, one transaction each" || fail "The file on live's database: $(grep -m1 ERROR /tmp/pi1.out /tmp/pi2.out)"
shape > /tmp/pi_after; cmp -s /tmp/pi_before /tmp/pi_after && pass "Every other function, table, view, rule and grant is as it was ($(wc -l < /tmp/pi_after) looked at)" || fail "Something else changed: $(diff /tmp/pi_before /tmp/pi_after | head -3)"
is "check_pipeline() is full there" "$(full)" "8/8"
is "whats_installed() is all PASS there" "$($P -c "select string_agg(file, ', ') from whats_installed() where result <> 'PASS'")" ""
is "One timer of its own, twice an hour" "$($P -c "select string_agg(schedule || ' ' || command, '; ') from cron.job where jobname = 'shop-floor-pipeline'")" "25,55 * * * * select public.run_pipeline_sync()"
$P -c "select cron.unschedule('shop-floor-pipeline')" >/dev/null
fi

# ---- Monday's board
PORT=8767 python3 $B/quotes_standin.py >/dev/null 2>&1 & SP=$!; trap "kill $SP 2>/dev/null" EXIT; sleep 1.5
g() { curl -s -G -m 5 "$W/$1" "${@:2}" >/dev/null; }; run() { $P -c "select run_pipeline_sync('$W/')"; }; quotes() { $P -c "select count(*) || ' ' || count(*) filter (where on_board) from pipeline_quotes"; }
TEMPLATE=sync_base_new bash $B/fresh.sh >/dev/null || { fail "fresh database"; exit 1; }
run | grep -q "No Monday token" && pass "With no Monday token it says so and changes nothing" || fail "no token"
$P -c "select vault.create_secret('a-token', 'monday_token')" >/dev/null
is "Three pages read" "$(run)" "250 quotes read. 3 jobs are sold or likely."
is "The number comes from its column or the name, tidied; a comma in the hours is fine; one with no number and one on Orders aren't shown" \
   "$($P -c "select string_agg(project_id || ' ' || job_name || ' ' || coalesce(monday_hours::text, '-'), '; ' order by project_id) from v_pipeline")" "PROJ-08001 Sold table 1202.5; PROJ-08002 Number in its name -; PROJ-08003 Lower case -"
g set -d id=7001 -d col=numeric_mm1t3jk -d val=9; g drop -d id=7002; run >/dev/null
is "A changed quote changes, and one that left the board is kept but not shown" "$(quotes) $($P -c "select string_agg(project_id || ' ' || coalesce(monday_hours::text, '-'), '; ' order by project_id) from v_pipeline")" "250 249 PROJ-08001 9; PROJ-08003 -"
g back -d id=7002; run >/dev/null; is "It comes back when it does" "$(quotes)" "250 250"
before=$($P -c "select md5(string_agg(q::text, '|' order by monday_item_id)) from (select monday_item_id, project_id, name, phase, on_board, seen_at from pipeline_quotes) q")
for m in "empty|an empty Quotes board" "hidden|share the Quotes board with that account" "error|Monday reported a problem" "down|answered with an error" "401|refused access" "stops|answered with an error" "nocol|didn't come back from the Quotes board: Probability"; do
  g mode -d m=${m%%|*}; o=$(run); now=$($P -c "select md5(string_agg(q::text, '|' order by monday_item_id)) from (select monday_item_id, project_id, name, phase, on_board, seen_at from pipeline_quotes) q")
  echo "$o" | grep -q "${m##*|}" && [ "$now" == "$before" ] && $P -c "select problem from pipeline_board" | grep -q "${m##*|}" && pass "A board that's ${m%%|*}: nothing changes, and it says why" || fail "${m%%|*}: $o"
done
g mode -d m=ok; run >/dev/null; is "The next good reading clears the problem" "$($P -c "select problem is null and good_at > now() - interval '1 minute' from pipeline_board")" "t"
is "Only the six columns were ever asked for (no price among them), and nothing was written" "$(curl -s $W/asked)" "color_mkvmm895 color_mkwp4yzk color_mm1tjjjh date_mm1td5yq numeric_mm1t3jk text_mkvk7n4s writes:0"

# ---- how it turned out (29 Dec): Monday's log of changes, once; then watched
past() { $P -c "select coalesce(string_agg(concat_ws(' ', grade, came_in, fell_through, undecided), ', ' order by grade), 'none') from v_pipeline_history"; }; hist() { $P -c "select run_pipeline_history('$W/'$1)"; }
is "Nothing is counted before the log is read" "$(past)" "none"
for m in "nolog|log of changes to the account" "logstops|answered with an error" "down|answered with an error"; do g mode -d m=${m%%|*}; o=$(hist); echo "$o" | grep -q "${m##*|}" && [ "$(past)" == none ] && $P -c "select past_at is null and past_problem like '%${m##*|}%' from pipeline_board" | grep -q t && pass "A log that's ${m%%|*}: nothing changes, and it says why" || fail "log ${m%%|*}: $o"; done
is "and the check says so" "$($P -c "select result from check_pipeline() where step = 8")" "FAIL"; g mode -d m=ok
is "The log is read, its second page too" "$(hist)" "4 marks read from Monday's log."
is "Marked while undecided counts; marked after it was sold or lost doesn't; High and Mid at different times is in both; a quote not on the board isn't there" "$(past)" "high 2 0 0, mid 1 1 0"
is "On the day it was first given" "$($P -c "select marked_at::date from pipeline_marks where monday_item_id = 7100")" "$(TZ=America/Indiana/Indianapolis date -d @$((1775000000 + 86400)) +%F)"
g mode -d m=down; is "Once read, Monday isn't asked again" "$(hist)" "The past is read already."; g mode -d m=ok
is "Read again on purpose: the same" "$(hist ', true') $(past)" "4 marks read from Monday's log. high 2 0 0, mid 1 1 0"
q5() { g set -d id=7105 -d col=$1 --data-urlencode "val=$2"; }; q5 color_mkwp4yzk Quoting; q5 color_mkvmm895 "In process"; q5 color_mm1tjjjh High; run >/dev/null; is "From now on: a quote given High is watched" "$(past)" "high 2 0 1, mid 1 1 0"
q5 color_mkwp4yzk Approvals; q5 color_mm1tjjjh Mid; run >/dev/null; is "It sells, and a grade given after that isn't kept" "$(past)" "high 3 0 0, mid 1 1 0"
q5 color_mkwp4yzk "Closed; Lost"; run >/dev/null; is "It falls through after all" "$(past)" "high 2 1 0, mid 1 1 0"

# ---- who
ROW='[{"project_id":"PROJ-08001","state":"hours","wood":1,"casework":2,"metal":3,"finish":4,"assembly":5,"delivery":6}]'
is "A manager saves and reads it" "$(as authenticated "$LUKE" "select pipeline_save('$ROW') ->> 'saved'") $(as authenticated "$LUKE" "select total_hours || ' ' || (select read_by_name from pipeline_hours) from v_pipeline where project_id = 'PROJ-08001'")" "1 21.00 Luke H"
is "A supervisor and a login with no profile see nothing" "$(as authenticated "$MIKE" "select (select count(*) from v_pipeline) + (select count(*) from pipeline_quotes) + (select count(*) from pipeline_hours) + (select count(*) from pipeline_board) + (select count(*) from pipeline_marks) + (select count(*) from v_pipeline_history)") $(as authenticated "$NOBODY" "select (select count(*) from v_pipeline) + (select count(*) from pipeline_quotes) + (select count(*) from pipeline_board)")" "0 0"
n=0; for o in "$(as authenticated "$MIKE" "select pipeline_save('$ROW')")" "$(as authenticated "$NOBODY" "select pipeline_save('$ROW')")" "$(as anon '{}' "select pipeline_save('$ROW')")" "$(as anon '{}' "select * from v_pipeline")" "$(as authenticated "$LUKE" "select run_pipeline_sync('$W/')")" "$(as authenticated "$LUKE" "select run_pipeline_history('$W/')")" "$(as authenticated "$LUKE" "insert into pipeline_marks values (7100, 'low', now())")" \
  "$(as authenticated "$LUKE" "insert into pipeline_hours (project_id, state, read_by, read_by_name) values ('PROJ-08001', 'hours', gen_random_uuid(), 'x')")" "$(as authenticated "$LUKE" "update pipeline_quotes set name = 'x' where true")" "$(as authenticated "$LUKE" "delete from pipeline_hours where true")"; do
  echo "$o" | grep -q -E "ERROR: .*(permission denied|Only a manager)" && n=$((n+1)) || echo "  (let through: $o)"; done
is "Refused: saving by a supervisor, a login with no profile and no login; reading with no login; a manager's own login running the reading or writing a table itself" "$n" "10"

# ---- each line shown to fail
brk() { TEMPLATE=sync_base_new bash $B/fresh.sh >/dev/null; $P -c "$3" >/tmp/pi_brk.out 2>&1; grep -q ERROR /tmp/pi_brk.out && { fail "the break itself: $2 $(grep -m1 ERROR /tmp/pi_brk.out)"; return; }
  local f; f=$($P -c "select string_agg(step::text, ',' order by step) from check_pipeline() where result = 'FAIL'"); echo ",$f," | grep -q ",$1," && pass "Line $1 fails when $2 (failed: $f)" || fail "Line $1 should fail when $2 (failed: ${f:-none})"; }
sub() { echo "do \$x\$ declare d text; begin d := pg_get_functiondef('$1'::regprocedure); if position(\$a\$$2\$a\$ in d) = 0 then raise exception 'not there'; end if; execute replace(d, \$a\$$2\$a\$, \$b\$$3\$b\$); end \$x\$;"; }
vsub() { echo "do \$x\$ declare d text; begin d := pg_get_viewdef('v_pipeline'::regclass); if position(\$a\$$1\$a\$ in d) = 0 then raise exception 'not there: %', d; end if; execute 'create or replace view v_pipeline with (security_invoker = true) as ' || replace(d, \$a\$$1\$a\$, \$b\$$2\$b\$); end \$x\$;"; }
brk 1 "a table has no rule" "alter table pipeline_quotes disable row level security"
brk 1 "a login may write" "grant update on pipeline_hours to authenticated"
brk 1 "the view runs as its owner" "alter view v_pipeline reset (security_invoker)"
brk 2 "a login may reach Monday" "grant execute on function run_pipeline_sync(text) to authenticated"
brk 2 "saving needs no login" "grant execute on function pipeline_save(jsonb) to anon"
T="select vault.create_secret('x', 'monday_token'); select cron.schedule('shop-floor-pipeline', '25,55 * * * *', 'select 1'); select cron.schedule('shop-floor-pipeline-past', '40 * * * *', 'select 1');"
brk 3 "its timer is missing" "select vault.create_secret('x', 'monday_token'); update pipeline_board set good_at = now() where id;"
brk 3 "it has never been read" "$T"
brk 3 "it was last read four hours ago" "$T update pipeline_board set good_at = now() - interval '4 hours' where id;"
TEMPLATE=sync_base_new bash $B/fresh.sh >/dev/null; $P -c "$T update pipeline_board set good_at = now() where id;" >/dev/null; is "Line 3 passes with a token, a timer and a fresh reading" "$(full)" "8/8"
brk 4 "a lost deal is shown" "$(vsub "'lost / closed'" "'x'")"
brk 4 "a job on Orders is shown" "$(vsub "j.monday_item_id IS NOT NULL" "false")"
brk 4 "the window is 5 months" "$(vsub "'4 mons'" "'5 mons'")"
brk 4 "sold needs a date" "$(vsub "(grouped.grp IS NOT NULL)" "(grouped.grp IS NOT NULL AND grouped.need_by IS NOT NULL)")"
brk 5 "the same hours are kept twice" "$(sub 'pipeline_save(jsonb)' "and last.one_option = opt" "and false")"
brk 5 "text is taken as hours" "$(sub 'pipeline_save(jsonb)' "if st = 'hours' and jsonb_typeof(r -> k) is distinct from 'number' then" "if false then")"
brk 5 "any number is taken" "$(sub 'pipeline_save(jsonb)' "if not exists (select 1 from pipeline_quotes q where q.project_id = pid) then" "if false then")"
hsub() { echo "do \$x\$ declare d text; begin d := pg_get_viewdef('v_pipeline_history'::regclass); if position(\$a\$$1\$a\$ in d) = 0 then raise exception 'not there: %', d; end if; execute 'create or replace view v_pipeline_history with (security_invoker = true) as ' || replace(d, \$a\$$1\$a\$, \$b\$$2\$b\$); end \$x\$;"; }
brk 7 "a lost quote counts as won" "$(sub 'pipeline_outcome(text,text)' "then 'lost'" "then 'in'")"
brk 7 "one that left the board undecided is counted" "$(hsub "q.on_board OR" "true OR")"
brk 8 "Monday's log couldn't be read" "$T update pipeline_board set good_at = now(), past_problem = 'no' where id;"
brk 6 "every login reads it" "drop policy pipeline_quotes_read on pipeline_quotes; create policy pipeline_quotes_read on pipeline_quotes for select to authenticated using (true)"
brk 6 "any login may save" "$(sub 'pipeline_save(jsonb)' "if not coalesce(is_manager(), false) or not has_profile() then" "if false then")"
