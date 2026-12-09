#!/bin/bash
# profile_first.sql (18 Nov, review finding R-30): a signed-in login with no profile (a machine login, or anyone if
# sign-ups were ever on) reads nothing but what is named for it. Through the login path (authenticator), over real rows:
#   - on the new database a login with no profile reads no row of any table or view and no file; a machine reads its own
#   - every login WITH a profile reads exactly what it read on the old database (table by table, view by view, bucket by bucket)
#   - each line of check_profile_first() is shown to fail when its rule is broken, one break at a time
#   - the file runs twice on the old database and leaves whats_installed() all PASS
# Needs sync_base_new (with the file) and sync_base_old (without). F=<the file>.
PG="psql -h /tmp/pg -p 5433 -U postgres -q -At -v ON_ERROR_STOP=0"
P="$PG -d sync"
F=${F:-/home/claude/sf/out/sql/profile_first.sql}
pass() { echo "PASS $1"; }; fail() { echo "FAIL $1"; }
score() { $P -c "select count(*) filter (where result='PASS')||'/'||count(*) from $1()"; }
fails() { $P -c "select string_agg(step::text, ',' order by step) from $1() where result<>'PASS'"; }
NOBODY=0b0d0b0d-0000-4000-8000-000000000001; MACH=0b0d0b0d-0000-4000-8000-0000000000aa; LOOK=0b0d0b0d-0000-4000-8000-0000000000bb
MIKE=11111111-1111-1111-1111-111111111111; LUKE=22222222-2222-2222-2222-222222222222
as() { # as <uuid> <sql file>: the way the API does it
  printf "set role authenticated; select set_config('request.jwt.claims', '{\"sub\":\"%s\",\"role\":\"authenticated\"}', false) \\\\g /dev/null\n" "$1" > /tmp/pf_as.sql
  cat "$2" >> /tmp/pf_as.sql
  psql -h /tmp/pg -p 5433 -U authenticator -d sync -q -At -v ON_ERROR_STOP=0 -f /tmp/pf_as.sql 2>&1 | grep -v "^CONTEXT"; }

# real-shaped rows in the floor's logs, a machine login, a look-up login, and files in the buckets
cat > /tmp/pf_rows.sql <<'SQL'
do $$
declare j uuid; w uuid; s uuid; l uuid; ph uuid := gen_random_uuid(); dt uuid; dn text;
begin
  select id into j from jobs where project_id = 'PROJ-00099';
  select id into w from work_orders where job_id = j and is_current;
  select id into s from sheets where work_order_id = w order by sheet_number limit 1;
  select id, label into dt, dn from defect_types limit 1;
  insert into defects (job_id, department, defect_type_id, defect_type) values (j, 'sanding', dt, dn);
  insert into problems (job_id, department, body) values (j, 'sanding', 'A real issue');
  insert into flags (job_id, level, note) values (j, (select level from (values ('watch'), ('critical'), ('stopped')) v(level)
     where exists (select 1 from pg_constraint c where c.conrelid = 'flags'::regclass and pg_get_constraintdef(c.oid) like '%' || v.level || '%') limit 1), 'A flag');
  insert into supply_requests (department, item, qty) values ('sanding', 'Sandpaper', 2);
  insert into loadouts (job_id, kind, scheduled_for, is_test) values (j, 'delivery', now() + interval '1 day', false) returning id into l;
  insert into storage.objects (bucket_id, name, metadata) values
    ('photos', 'PROJ-00099/' || ph || '.jpg', '{"size": 1}'), ('work-orders', 'PROJ-00099/pf-page-1.png', '{"size": 1}'),
    ('deliveries', 'PROJ-00099/pf-ticket.pdf', '{"size": 1}');
  insert into photos (client_id, job_id, sheet_number, department, kind, loadout_id, storage_path, is_test, taken_by_name)
    values (ph, j, 1, 'delivery', 'loadout', l, 'PROJ-00099/' || ph || '.jpg', false, 'test');
  insert into auth.users (id, email) values ('0b0d0b0d-0000-4000-8000-0000000000aa', 'pf-homag@example.com'),
                                            ('0b0d0b0d-0000-4000-8000-0000000000bb', 'pf-sally@example.com') on conflict do nothing;
  insert into machine_logins (user_id, machine) values ('0b0d0b0d-0000-4000-8000-0000000000aa', 'homag') on conflict do nothing;
  insert into profiles (id, full_name, role, departments) values ('0b0d0b0d-0000-4000-8000-0000000000bb', 'Sally (sales)', 'supervisor', '{}') on conflict do nothing;
  perform set_look_up('pf-sally@example.com');
end $$;
SQL
# what a login reads: every table, view and bucket with at least one row, as "name=count" (the same query on both databases)
cat > /tmp/pf_reads.sql <<'SQL'
do $$
declare r record; c bigint; out text := '';
begin
  for r in select c2.oid::regclass::text as rel from pg_class c2 where c2.relnamespace = 'public'::regnamespace and c2.relkind in ('r','p','v','m') order by 1 loop
    begin execute format('select count(*) from %s', r.rel) into c; exception when others then c := 0; end;
    if c > 0 then out := out || r.rel || '=' || c || ' '; end if;
  end loop;
  for r in select bucket_id, count(*) c from storage.objects group by 1 order by 1 loop out := out || 'files:' || r.bucket_id || '=' || r.c || ' '; end loop;
  raise notice 'READS %', out;
end $$;
SQL
reads() { as $1 /tmp/pf_reads.sql | sed -n 's/.*READS //p'; }

TEMPLATE=sync_base_new bash /home/claude/sf/base/fresh.sh >/dev/null || exit 1
r=$(score check_profile_first); [ "$r" == "6/6" ] && pass "check_profile_first $r on the new database" || fail "check_profile_first $r (steps $(fails check_profile_first))"
$P -v ON_ERROR_STOP=1 -f /tmp/pf_rows.sql >/dev/null 2>/tmp/pf.err || fail "the test rows didn't load: $(head -2 /tmp/pf.err)"
r=$(score check_profile_first); [ "$r" == "6/6" ] && pass "and 6/6 with real rows in the logs and files in the buckets" || fail "with rows: $r (steps $(fails check_profile_first))"

echo "--- through the login path, new database"
r=$(reads $NOBODY); [ -z "$r" ] && pass "a login with no profile reads no row of any table or view and no file" || fail "no profile reads: $r"
r=$(reads $MACH); [ "$r" == "machine_logins=1 " ] && pass "a machine login reads its own machine_logins row and nothing else ($r)" || fail "the machine reads: $r"
echo "select my_machine() || ' ' || which_database() || ' ' || has_profile();" > /tmp/q.sql
r=$(as $MACH /tmp/q.sql | tail -1); [ "$r" == "homag live false" ] && pass "the machine still learns which machine it is and which database ($r)" || fail "machine: $r"
echo "select sees_lane(false) || ' ' || sees_lane(true) || ' ' || has_profile();" > /tmp/q.sql
r=$(as $NOBODY /tmp/q.sql | tail -1); [ "$r" == "false false false" ] && pass "sees_lane() says no to a login with no profile" || fail "nobody's lane: $r"
r=$(as $MIKE /tmp/q.sql | tail -1); [ "$r" == "true false true" ] && pass "Mike's lane is the real one, as before" || fail "Mike's lane: $r"
r=$(as $LOOK /tmp/q.sql | tail -1); [ "$r" == "false false true" ] && pass "Sally (look-up) has a profile and no lane, as before" || fail "Sally's lane: $r"
NEWMIKE=$(reads $MIKE); echo "$NEWMIKE" | grep -q "defects=1 .*sheets=25 .*files:photos=1 files:work-orders=1" && pass "Mike reads the logs, the sheets, the photo and the page" || fail "Mike reads: $NEWMIKE"
declare -A NEW; for u in $($P -c "select id from profiles order by id"); do NEW[$u]=$(reads $u); done

echo "--- the same rows on the old database"
TEMPLATE=sync_base_old bash /home/claude/sf/base/fresh.sh >/dev/null || exit 1
if [ "$($P -c "select to_regprocedure('public.has_profile()') is not null")" == "t" ]; then
  echo "SKIP the old database's leak: profile_first.sql is live, so the old database has the fix (shown 18 Nov: 20 tables and views, 2 buckets)"
  echo "SKIP the file on a database without it: it is live"
else
  $P -f /tmp/pf_rows.sql >/dev/null 2>&1
  r=$(reads $NOBODY); echo "$r" | grep -q "defects=1 .*jobs=.*sheets=25 .*files:photos=1 files:work-orders=1" && pass "R-30 as found: with no profile it read the logs, jobs, sheets, the photo and the page ($(echo $r | wc -w) tables, views and buckets)" || fail "expected the old leak, got: $r"
  r=$(reads $MACH); echo "$r" | grep -q "sheet_progress=147" && pass "and so did a machine login" || fail "old machine: $r"
  bad=""; n=0
  for u in $($P -c "select id from profiles order by id"); do n=$((n+1)); [ "$(reads $u)" == "${NEW[$u]}" ] || bad="$bad $($P -c "select full_name from profiles where id='$u'")"; done
  [ -z "$bad" ] && [ $n -ge 11 ] && pass "all $n logins with a profile read exactly the same on both databases: every table, view and bucket, row for row" || fail "these read differently after the file:$bad"
  echo "--- the file on the old database"
  # the release pastes which_database.sql (64) before this file (65)
  [ "$($P -c "select to_regprocedure('public.which_database()') is not null")" == "t" ] || $P -v ON_ERROR_STOP=1 -1 -f ${SQL:-/tmp/run_all_sql}/which_database.sql >/dev/null 2>&1 || fail "which_database.sql didn't load first"
  $P -v ON_ERROR_STOP=1 -1 -f $F >/dev/null 2>/tmp/pf.err && pass "runs on the database without it" || fail "first run: $(head -2 /tmp/pf.err)"
  $P -v ON_ERROR_STOP=1 -1 -f $F >/dev/null 2>/tmp/pf.err && pass "runs again (twice)" || fail "second run: $(head -2 /tmp/pf.err)"
  r=$(score check_profile_first); [ "$r" == "6/6" ] && pass "its check is 6/6 there, with the rows in place" || fail "$r (steps $(fails check_profile_first))"
  r=$(reads $NOBODY); [ -z "$r" ] && pass "and the leak is closed" || fail "still reads: $r"
  r=$($P -c "select count(*) from whats_installed() where result<>'PASS'"); [ "$r" == 0 ] && pass "whats_installed() all PASS" || fail "$r not PASS"
  r=$($P -c "select result from check_everything() where check_name='check_profile_first'"); [ "$r" == "PASS" ] && pass "check_everything() runs it" || fail "check_everything: $r"
fi

echo "--- breaks, each caught by the right line"
TEMPLATE=sync_base_new bash /home/claude/sf/base/fresh.sh >/dev/null || exit 1
$P -f /tmp/pf_rows.sql >/dev/null 2>&1
try() { r=$(fails check_profile_first); [ "$r" == "$2" ] && pass "$1: line $2 fails" || fail "$1: expected line $2, got '$r'"; }
$P -c "drop policy profile_first on sheets" >/dev/null;                      try "the rule taken off sheets" "1,3,4"
$P -c "create policy profile_first on sheets as restrictive for select to authenticated using ((select has_profile()))" >/dev/null
$P -c "create table pf_new_table (id int); alter table pf_new_table enable row level security; grant select on pf_new_table to authenticated; create policy r on pf_new_table for select to authenticated using (true)" >/dev/null
try "a new table added without the rule (empty, so only the structure line can see it)" "1"
$P -c "drop table pf_new_table" >/dev/null
$P -c "create or replace function sees_lane(p_is_test boolean) returns boolean language sql stable security definer set search_path = public as 'select (coalesce(p_is_test, false) = am_test() and not am_look_up()) or is_manager()'" >/dev/null
try "the old sees_lane() put back" "3"
$P -c "create or replace function sees_lane(p_is_test boolean) returns boolean language sql stable security definer set search_path = public as 'select (has_profile() and coalesce(p_is_test, false) = am_test() and not am_look_up()) or is_manager()'" >/dev/null
$P -c 'drop policy "shop floor: no profile, machine files only" on storage.objects' >/dev/null;   try "the storage rule taken off" "2,3,4"
$P -c 'create policy "shop floor: no profile, machine files only" on storage.objects as restrictive for select to authenticated using (bucket_id = '"'"'machine-files'"'"' or (select public.has_profile()))' >/dev/null
$P -c "create policy profile_first on machine_logins as restrictive for select to authenticated using ((select has_profile()))" >/dev/null
try "a machine fenced out of its own row" "4"
$P -c "drop policy profile_first on machine_logins" >/dev/null
$P -c "grant execute on function has_profile() to anon" >/dev/null;       try "has_profile() answering no login" "6"
$P -c "revoke execute on function has_profile() from anon" >/dev/null
$P -c "create policy open_to_all on departments for select to anon using (true)" >/dev/null;   try "a read rule written for no login" "2"
$P -c "drop policy open_to_all on departments" >/dev/null
$P -c "create or replace function has_profile() returns boolean language sql stable security definer set search_path = public as 'select auth.uid() is not null'" >/dev/null
try "has_profile() saying yes to any signed-in login" "3,4"
$P -c "create or replace function has_profile() returns boolean language sql stable security definer set search_path = public as 'select exists (select 1 from profiles where id = auth.uid())'" >/dev/null
r=$(score check_profile_first); [ "$r" == "6/6" ] && pass "everything put back: 6/6" || fail "after putting back: $r (steps $(fails check_profile_first))"
