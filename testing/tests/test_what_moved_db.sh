#!/bin/bash
# What moved, its database (29 Dec, what_moved.sql):
#   - on the old database (live's files) the file runs twice, one transaction each, and nothing that was there changed
#   - a made-up day like CNC's 23 December (35 tops, 7 jobs, one login), through the login path: the totals to the piece
#   - every day's totals against a plain count of the history worked out another way, and the same answer for a week as for its days
#   - who: a manager and a login given it; never a supervisor, a look-up login that wasn't given it, a login with no profile or no login;
#     nobody gives it to themselves; a login given it reads nothing else new
#   - 20,000 counts come whole, inside Supabase's 8 seconds
#   - each line of check_what_moved() fails when what it guards is broken, one break at a time
# Needs sync_base_new and sync_base_old. F=<the file>.
PG="psql -h /tmp/pg -p 5433 -U postgres -q -At -v ON_ERROR_STOP=0"; P="$PG -d sync"; B=/home/claude/sf/base
F=${F:-/home/claude/sf/out/sql/what_moved.sql}
pass() { echo "PASS $1"; }; fail() { echo "FAIL $1"; }; is() { [ "$2" == "$3" ] && pass "$1" || fail "$1: got '$2', wanted '$3'"; }
as() { psql -h /tmp/pg -p 5433 -U authenticator -d sync -q -At -c "set role $1" -c "select set_config('request.jwt.claims', '$2', false)" -c "$3" 2>&1 | tail -n +2; }
who() { echo "{\"sub\":\"$1\",\"role\":\"authenticated\"}"; }
LUKE=$(who 22222222-2222-2222-2222-222222222222); DONNIE=$(who 44444444-4444-4444-4444-444444444444); NOBODY=$(who 12121212-1212-1212-1212-121212121212); BOSS=$(who 99999999-9999-4999-8999-999999999901); SALES=$(who 99999999-9999-4999-8999-999999999902)
shape() { $P -c "select 'f ' || p.oid::regprocedure || md5(pg_get_functiondef(p.oid)) || coalesce(p.proacl::text, '') from pg_proc p where pronamespace = 'public'::regnamespace and prokind = 'f' and proname not like '%moved%'
  union all select 'c ' || c.relname || c.relkind::text || c.relrowsecurity::text || coalesce(c.relacl::text, '') || coalesce(md5(case when c.relkind = 'v' then pg_get_viewdef(c.oid) end), '') from pg_class c where relnamespace = 'public'::regnamespace and relkind in ('r', 'v') and relname not like '%moved%'
  union all select 'k ' || table_name || column_name || data_type from information_schema.columns where table_schema = 'public' and table_name not like '%moved%'
  union all select 'p ' || tablename || policyname || coalesce(qual, '') from pg_policies where tablename not like '%moved%' order by 1"; }
full() { $P -c "select count(*) filter (where result = 'PASS') || '/' || count(*) from check_what_moved()" 2>&1 | tail -1; }

TEMPLATE=sync_base_old bash $B/fresh.sh >/dev/null || { fail "fresh database"; exit 1; }
if [ "$($P -c "select to_regclass('public.moved_viewers') is not null")" == t ]; then echo "SKIP the file on the old database: it's live already"; else
shape > /tmp/wm_before; h0=$($P -c "select count(*) || md5(string_agg(e::text, '|' order by id)) from progress_events e")
once() { psql -h /tmp/pg -p 5433 -U postgres -d sync -q -1 -v ON_ERROR_STOP=1 -f $F; }
once >/tmp/wm1.out 2>&1 && once >/tmp/wm2.out 2>&1 && pass "The file runs twice on live's database, one transaction each" || fail "The file on live's database: $(grep -m1 ERROR /tmp/wm1.out /tmp/wm2.out)"
shape > /tmp/wm_after; cmp -s /tmp/wm_before /tmp/wm_after && pass "Every other function, table, column, view, rule and grant is as it was ($(wc -l < /tmp/wm_after) looked at)" || fail "Something else changed: $(diff /tmp/wm_before /tmp/wm_after | head -3)"
is "check_what_moved() is full there" "$(full)" "7/7"
is "whats_installed() is all PASS there" "$($P -c "select string_agg(file, ', ') from whats_installed() where result <> 'PASS'")" ""
is "The count history is untouched" "$($P -c "select count(*) || md5(string_agg(e::text, '|' order by id)) from progress_events e")" "$h0"
fi

TEMPLATE=sync_base_new bash $B/fresh.sh >/dev/null || { fail "fresh database"; exit 1; }
$P >/tmp/wm_seed.out 2>&1 <<'SQL'
update progress_events set source = 'Work order upload';
insert into auth.users (id, email) values ('99999999-9999-4999-8999-999999999901', 'boss@example.com'), ('99999999-9999-4999-8999-999999999902', 'sales@example.com');
insert into profiles (id, full_name, role, departments, look_up) values ('99999999-9999-4999-8999-999999999901', 'A boss', 'supervisor', '{}', true), ('99999999-9999-4999-8999-999999999902', 'A sales login', 'supervisor', '{}', true);
create temp table ex (pid text, n int, sheet int, t time);
insert into ex values ('PROJ-08290', 2, 1, '08:01'), ('PROJ-08517', 1, 1, '08:03'), ('PROJ-08404', 4, 3, '08:06'), ('PROJ-08546', 1, 2, '08:07'), ('PROJ-08430', 1, 1, '09:20'), ('PROJ-08467', 1, 1, '09:20'),
  ('PROJ-08468', 1, 3, '09:21'), ('PROJ-08468', 1, 2, '09:21'), ('PROJ-08468', 1, 1, '09:21'), ('PROJ-08404', 22, 2, '15:53');
insert into jobs (monday_item_id, project_id, name, is_active, phase) select -8000000 - row_number() over (), pid, 'Made-up ' || pid, false, 'Delivered' from (select distinct pid from ex) x;
insert into work_orders (job_id, version, is_current) select id, 1, true from jobs where project_id like 'PROJ-08%';
insert into sheets (work_order_id, sheet_number, qty, item_code) select w.id, ex.sheet, ex.n, 'T-0' || ex.sheet from ex join jobs j on j.project_id = ex.pid join work_orders w on w.job_id = j.id;
insert into progress_events (sheet_id, department, qty_from, qty_to, actor, source, occurred_at)
  select s.id, 'cnc', 0, ex.n, '44444444-4444-4444-4444-444444444444', 'Tablet', (date '2026-12-23' + ex.t) at time zone 'America/Indiana/Indianapolis' from ex join jobs j on j.project_id = ex.pid join work_orders w on w.job_id = j.id join sheets s on s.work_order_id = w.id and s.sheet_number = ex.sheet;
SQL
grep -q ERROR /tmp/wm_seed.out && fail "the made-up day: $(grep -m1 ERROR /tmp/wm_seed.out)"
DAY="with v as (select what_moved('2026-12-23') j), l as (select x, j -> 'jobs' -> (j -> 'sheets' -> (x ->> 's') ->> 'job') ->> 'project_id' pid from v, jsonb_array_elements(j -> 'lines') x)"
is "The CNC day, as a manager: 35 tops on 7 jobs, one login, 8:01 to 3:53" "$(as authenticated "$LUKE" "$DAY select sum((x->>'p')::int) || ' ' || count(distinct pid) || ' ' || count(distinct x->>'w') || ' ' || min(x->>'t') || ' ' || max(x->>'t') || ' ' || string_agg(distinct x->>'d', ',') from l")" "35 7 1 2026-12-23T08:01 2026-12-23T15:53 cnc"
is "Job by job" "$(as authenticated "$LUKE" "$DAY select string_agg(pid || '=' || n, ' ' order by n desc, pid) from (select pid, sum((x->>'p')::int) n from l group by 1) z")" "PROJ-08404=26 PROJ-08468=3 PROJ-08290=2 PROJ-08430=1 PROJ-08467=1 PROJ-08517=1 PROJ-08546=1"
is "With no day it opens on the last one with counts" "$(as authenticated "$LUKE" "select what_moved() ->> 'from'")" "2026-12-23"

# a month of made-up counting, up and down, near midnight too, against a plain count worked out another way
$P -c "select setseed(0.4)" -c "insert into progress_events (sheet_id, department, qty_from, qty_to, actor, source, occurred_at) select s.id, (array['milling','cnc','sanding','finishing','metal','full_custom','assembly_qc'])[1 + (random() * 6)::int], a, b, '44444444-4444-4444-4444-444444444444', (array['Tablet','Tablet','Tablet','Manager adjustment','Catch-up from Monday','Work order upload', null])[1 + (random() * 6)::int], timestamptz '2026-10-28 00:00-04' + random() * interval '30 days'
  from (select id, (random() * 5)::int a, (random() * 8)::int b from sheets, generate_series(1, 60)) s" >/dev/null
$P -c "insert into progress_events (sheet_id, department, qty_from, qty_to, source, occurred_at) select id, 'cnc', 0, 1, 'Tablet', '2026-09-30 23:59-04' from sheets limit 1" >/dev/null
bad=$($P -c "with mine as (select left(x ->> 't', 10) d, x ->> 'd' dep, x ->> 'k' k, sum((x ->> 'p')::int) n, count(*) c from jsonb_array_elements(what_moved('2026-10-01', '2026-12-31') -> 'lines') x group by 1, 2, 3),
  plain as (select to_char(timezone('America/Indiana/Indianapolis', e.occurred_at), 'YYYY-MM-DD') d, department dep, case source when 'Manager adjustment' then 'adjusted' else 'counted' end k, sum(qty_to - qty_from) n, count(*) c from progress_events e
    where sheet_id in (select s.id from sheets s, work_orders w, jobs j where s.work_order_id = w.id and w.job_id = j.id and j.is_test = false) and coalesce(source, 'Tablet') not in ('Catch-up from Monday', 'Work order upload') and qty_from is not null and qty_to <> qty_from and occurred_at >= '2026-10-01 00:00-04' group by 1, 2, 3)
  select count(*) filter (where mine.n is distinct from plain.n or mine.c is distinct from plain.c) || ' of ' || (count(*) > 200) from mine full join plain using (d, dep, k)")
is "Every day, department and kind adds up to a plain count of the history, across the clock change too" "$bad" "0 of true"
is "A week is its days, nothing twice and nothing dropped" "$($P -c "select jsonb_array_length(what_moved('2026-10-29', '2026-11-04') -> 'lines') = sum(jsonb_array_length(what_moved(d::date, d::date) -> 'lines')) from generate_series('2026-10-29'::date, '2026-11-04', '1 day') d")" "t"
is "Days given the wrong way round are turned round, and nothing is given from before 1 October" "$($P -c "select (what_moved('2026-11-04', '2026-10-29') -> 'lines' = what_moved('2026-10-29', '2026-11-04') -> 'lines') || ' ' || (what_moved('2026-01-01', '2026-10-01') ->> 'from') || ' ' || (select count(*) from jsonb_array_elements(what_moved('2026-01-01', '2026-12-31') -> 'lines') x where x ->> 't' < '2026-10-01')")" "true 2026-10-01 0"

# who
R="select jsonb_array_length(what_moved('2026-12-23') -> 'lines')"
n=0; for w in "$DONNIE" "$BOSS" "$SALES" "$NOBODY"; do as authenticated "$w" "$R" | grep -q "ERROR: .*Only a manager" && [ "$(as authenticated "$w" "select sees_moved()")" == f ] && n=$((n+1)); done
is "Refused: CNC's own supervisor, two look-up logins, a login with no profile" "$n" "4"
is "No login at all is refused" "$(as anon '{}' "$R" | grep -c "permission denied")" "1"
is "Given to one of them, by address" "$($P -c "select set_sees_moved(' Boss@Example.com ')")" "A boss can now open What moved. Nothing else about the login changed."
reads() { as authenticated "$1" "select (select count(*) from progress_events) || ' ' || (select count(*) from sheet_sends) || ' ' || (select count(*) from problems) || ' ' || (select count(*) from defects) || ' ' || is_manager()"; }
is "That login reads it, the other still doesn't" "$(as authenticated "$BOSS" "$R") $(as authenticated "$SALES" "$R" | grep -c "Only a manager")" "10 1"
is "And reads no more of anything else than the one that wasn't given it" "$(reads "$BOSS")" "$(reads "$SALES")"
n=0; for q in "select set_sees_moved('sales@example.com')" "insert into moved_viewers (profile_id) values ('99999999-9999-4999-8999-999999999902')" "select * from moved_viewers" "select * from moved_lines('2026-12-23', '2026-12-23')" "update moved_viewers set is_on = false where true"; do
  for w in "$SALES" "$BOSS" "$LUKE"; do o=$(as authenticated "$w" "$q"); echo "$o" | grep -q "permission denied" && n=$((n+1)) || echo "  (let through: $q $o)"; done; done
is "No login, a manager's included, gives it out, reads the list or reaches the lines behind it" "$n" "15"
is "Taken back: refused again" "$($P -c "select set_sees_moved('boss@example.com', false)") $(as authenticated "$BOSS" "$R" | grep -c "Only a manager")" "A boss can no longer open What moved. 1"
is "A manager's address changes nothing, a wrong one says so" "$($P -c "select set_sees_moved(email) from auth.users where id = '22222222-2222-2222-2222-222222222222'" | grep -c "sees What moved already") $($P -c "select set_sees_moved('nobody@example.com')" 2>&1 | grep -c "No login with a profile")" "1 1"

# a lot of it
$P -c "insert into progress_events (sheet_id, department, qty_from, qty_to, actor, source, occurred_at) select (select id from sheets limit 1), 'cnc', 0, 1, '44444444-4444-4444-4444-444444444444', 'Tablet', timestamptz '2026-12-01 08:00-05' + g * interval '1 minute' from generate_series(1, 20000) g" >/dev/null
s=$(date +%s%N); n=$(as authenticated "$LUKE" "set statement_timeout = '8s'; select jsonb_array_length(what_moved('2026-10-01', '2026-12-31') -> 'lines') > 20000"); ms=$(( ($(date +%s%N) - s) / 1000000 ))
is "Over 20,000 lines come whole inside 8 seconds (took ${ms} ms)" "$(echo "$n" | tail -1)" "t"

# ---- each line shown to fail
brk() { TEMPLATE=sync_base_new bash $B/fresh.sh >/dev/null; $P -c "$3" >/tmp/wm_brk.out 2>&1; grep -q ERROR /tmp/wm_brk.out && { fail "the break itself: $2 $(grep -m1 ERROR /tmp/wm_brk.out)"; return; }
  local f; f=$($P -c "select string_agg(step::text, ',' order by step) from check_what_moved() where result = 'FAIL'"); echo ",$f," | grep -q ",$1," && pass "Line $1 fails when $2 (failed: $f)" || fail "Line $1 should fail when $2 (failed: ${f:-none})"; }
sub() { echo "do \$x\$ declare d text; begin d := pg_get_functiondef('$1'::regprocedure); if position(\$a\$$2\$a\$ in d) = 0 then raise exception 'not there'; end if; execute replace(d, \$a\$$2\$a\$, \$b\$$3\$b\$); end \$x\$;"; }
ML='moved_lines(date,date)'; WM='what_moved(date,date)'
brk 1 "a login may give itself the screen" "grant execute on function set_sees_moved(text, boolean) to authenticated"
brk 1 "a login may read the lines behind it" "grant execute on function moved_lines(date, date) to authenticated"
brk 1 "a login may write the list of who" "grant insert on moved_viewers to authenticated"
brk 3 "the day is London's, not Indianapolis's" "$(sub "$ML" "'America/Indiana/Indianapolis'" "'Europe/London'")"
brk 2 "uploads and catch-up are let in" "$(sub "$ML" "e.source in ('Tablet', 'Manager adjustment')" "e.source is not null")"
brk 2 "test jobs are let in" "$(sub "$ML" "and not j.is_test" "")"
brk 2 "only the current work order counts" "$(sub "$ML" "join work_orders w on w.id = s.work_order_id" "join work_orders w on w.id = s.work_order_id and w.is_current")"
brk 2 "a manager's adjustment is mixed in" "$(sub "$ML" "then 'adjusted' else" "then 'counted' else")"
brk 3 "a send counts its running total" "$(sub "$ML" "t.total - coalesce(b.total, 0)" "t.total")"
brk 3 "an undone send stays in" "$(sub "$ML" "-sd.added, sd.total" "0, sd.total")"
brk 4 "the list stops at 1,000" "$(sub "$WM" "select * from moved_lines(a, b)" "select * from moved_lines(a, b) limit 1000")"
brk 5 "any login may read it" "$(sub "sees_moved()" "office_ok()" "true")"
brk 6 "taking it back does nothing" "$(sub "sees_moved()" "and is_on" "")"
brk 6 "giving it makes them a manager" "$(sub "set_sees_moved(text,boolean)" "insert into moved_viewers" "update profiles set role = 'manager', look_up = false where id = v.id; insert into moved_viewers")"
TEMPLATE=sync_base_new bash $B/fresh.sh >/dev/null; is "Unbroken again: full" "$(full)" "7/7"
