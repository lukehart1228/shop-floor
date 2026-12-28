#!/bin/bash
# Quoted hours, the database (21 Dec, quoted_hours.sql):
#   - on the old database (live's files) the file runs twice, one transaction each; whats_installed() is all PASS; check_quoted_hours()
#     is full; nothing that was there changed (every function, view, policy and grant but its own reads the same before and after)
#   - Stick had errors (run order 73) still runs after it, as it will on live, and both stay installed
#   - each line of check_quoted_hours() fails when what it guards is broken, one break at a time
# Needs sync_base_new and sync_base_old. F=<the file>, SQL=<the new sql folder>.
PG="psql -h /tmp/pg -p 5433 -U postgres -q -At -v ON_ERROR_STOP=0"; P="$PG -d sync"; B=/home/claude/sf/base
F=${F:-/home/claude/sf/out/sql/quoted_hours.sql}; SQL=${SQL:-/home/claude/sf/out/sql}
pass() { echo "PASS $1"; }; fail() { echo "FAIL $1"; }
full() { $P -c "select count(*) filter (where result = 'PASS') || '/' || count(*) from check_quoted_hours()" 2>&1 | tail -1; }
shape() { $P -c "select 'f ' || p.oid::regprocedure || md5(pg_get_functiondef(p.oid)) || coalesce(p.proacl::text, '') from pg_proc p where pronamespace = 'public'::regnamespace and prokind = 'f' and proname not like '%quoted_hours%'
  union all select 'c ' || c.relname || c.relkind::text || c.relrowsecurity::text || coalesce(c.relacl::text, '') || coalesce(md5(case when c.relkind = 'v' then pg_get_viewdef(c.oid) end), '') from pg_class c where relnamespace = 'public'::regnamespace and relkind in ('r', 'v') and relname not like '%quoted_hours%'
  union all select 'p ' || tablename || policyname || coalesce(qual, '') from pg_policies where tablename not like '%quoted_hours%' order by 1"; }

TEMPLATE=sync_base_old bash $B/fresh.sh >/dev/null || { fail "fresh database"; exit 1; }
if [ "$($P -c "select to_regclass('public.quoted_hours') is not null")" == t ]; then echo "SKIP the file on the old database: it's live already"; else
shape > /tmp/qh_before
psql -h /tmp/pg -p 5433 -U postgres -d sync -q -1 -v ON_ERROR_STOP=1 -f $F >/tmp/qh1.out 2>&1 && psql -h /tmp/pg -p 5433 -U postgres -d sync -q -1 -v ON_ERROR_STOP=1 -f $F >/tmp/qh2.out 2>&1 && pass "The file runs twice on live's database, one transaction each" || fail "The file on live's database: $(grep -m1 ERROR /tmp/qh1.out /tmp/qh2.out)"
shape > /tmp/qh_after; cmp -s /tmp/qh_before /tmp/qh_after && pass "Every other function, table, view, rule and grant is as it was ($(wc -l < /tmp/qh_after) looked at)" || fail "Something else changed: $(diff /tmp/qh_before /tmp/qh_after | head -3)"
[ "$(full)" == "7/7" ] && pass "check_quoted_hours() 7/7 there" || fail "check_quoted_hours() there: $(full)"
bad=$($P -c "select string_agg(file || ' ' || detail, '; ') from whats_installed() where result <> 'PASS'"); [ -z "$bad" ] && pass "whats_installed() all PASS there, quoted_hours.sql listed: $($P -c "select count(*) from whats_installed() where file = 'quoted_hours.sql'")" || fail "whats_installed(): $bad"
if [ -f $SQL/metal_stick_errors.sql ] && [ "$($P -c "select to_regprocedure('public.metal_run_renest(uuid,uuid,jsonb)') is null and not exists (select 1 from pg_proc where proname = 'metal_run_renest')")" == t ]; then
  psql -h /tmp/pg -p 5433 -U postgres -d sync -q -1 -v ON_ERROR_STOP=1 -f $SQL/metal_stick_errors.sql >/tmp/qh3.out 2>&1 && [ -z "$($P -c "select file from whats_installed() where result <> 'PASS'")" ] && [ "$(full)" == "7/7" ] \
    && pass "metal_stick_errors.sql (73) still runs after it, and both read as installed" || fail "metal_stick_errors.sql after it: $(grep -m1 ERROR /tmp/qh3.out)"
else echo "SKIP metal_stick_errors.sql after it: it's live already"; fi
fi

# each line shown to fail
brk() { # brk <line> <what> <sql that breaks it>
  TEMPLATE=sync_base_new bash $B/fresh.sh >/dev/null; $P -c "$3" >/tmp/qh_brk.out 2>&1; grep -q ERROR /tmp/qh_brk.out && { fail "the break itself: $2 $(grep -m1 ERROR /tmp/qh_brk.out)"; return; }
  local f; f=$($P -c "select string_agg(step::text, ',' order by step) from check_quoted_hours() where result = 'FAIL'"); echo ",$f," | grep -q ",$1," && pass "Line $1 fails when $2 (failed: $f)" || fail "Line $1 should fail when $2 (failed: ${f:-none})"; }
sub() { # a function with one piece of its text swapped
  echo "do \$x\$ declare d text; begin d := pg_get_functiondef('$1'::regprocedure); if position(\$a\$$2\$a\$ in d) = 0 then raise exception 'not there'; end if; execute replace(d, \$a\$$2\$a\$, \$b\$$3\$b\$); end \$x\$;"; }
brk 1 "the lines table has no rule" "alter table quoted_hours_lines disable row level security"
brk 1 "a login may write" "grant insert on quoted_hours to authenticated"
brk 1 "a view runs as its owner" "alter view v_quoted_hours reset (security_invoker)"
brk 2 "saving needs no login" "grant execute on function quoted_hours_save(uuid, jsonb) to anon"
brk 3 "text is taken as a number" "$(sub 'quoted_hours_num(jsonb,text)' "if jsonb_typeof(p) <> 'number' then" "if false then")"
brk 3 "another job's hours are taken" "$(sub 'quoted_hours_read(jsonb,text)' "if p_file ->> 'project_id' is distinct from p_project then" "if false then")"
brk 3 "a zip without the file may save" "$(sub 'quoted_hours_save(uuid,jsonb)' "f.zip_path = 'Files/Other/Quoted hours.json'" "true")"
brk 4 "a console counts its sheets" "create or replace function quoted_hours_qty(p_work_order numeric, p_ordered numeric, p_quoted numeric, p_codes text[], p_shop_hours numeric) returns numeric language sql immutable as 'select greatest(p_work_order, cardinality(p_codes))'"
brk 5 "the same hours are kept twice" "$(sub 'quoted_hours_save(uuid,jsonb)' "if v_new.id is not null then" "if false then")"
brk 5 "the oldest zip's hours count as the newest" "do \$x\$ declare d text; begin d := pg_get_viewdef('v_quoted_hours'::regclass); if position('last_made_at DESC, h.saved_at DESC' in regexp_replace(d, 'quoted_hours\.|h_1\.', 'h.', 'g')) = 0 then raise exception 'not there: %', d; end if; execute 'create or replace view v_quoted_hours with (security_invoker = true) as ' || regexp_replace(d, '(\w+\.)last_made_at DESC, ', '\1last_made_at, '); end \$x\$;"
brk 6 "an unclear quantity is guessed" "create or replace function quoted_hours_qty(p_work_order numeric, p_ordered numeric, p_quoted numeric, p_codes text[], p_shop_hours numeric) returns numeric language sql immutable as 'select coalesce(p_work_order, p_ordered, p_quoted)'"
brk 7 "every login reads the hours" "drop policy quoted_hours_read on quoted_hours; create policy quoted_hours_read on quoted_hours for select to authenticated using (true)"
brk 7 "any manager may save" "$(sub 'quoted_hours_save(uuid,jsonb)' "if not lab_allowed() then" "if not is_manager() then")"
