#!/bin/bash
# Builds the whole stand-in from the live GitHub repo, in one go:
#   bash setup.sh            (from anywhere; takes a few minutes the first time)
# Afterwards:
#   /home/claude/sf/repo     the live repo: pages at the top, sql/, testing/
#   /home/claude/sf/test     the test repo (shop-floor-test): the next release, the new side of every old-and-new test
#   /home/claude/sf/base     helpers (load.sh, fresh.sh, checks.sh, seeds, stubs)
#   /home/claude/sf/t        browser tests (pgsupa.js, test_same.js …)
#   /home/claude/sf/out      put new or changed files here while building
#   database sync_base       every SQL file in the live order (template); sync = a working copy
# Needs bash (the sandbox's /bin/sh isn't): run it as  bash setup.sh
set -e
SF=/home/claude/sf
mkdir -p $SF/base $SF/t $SF/out

echo "== 1. Postgres 16, pg_cron, the http extension, safeupdate"
if [ ! -x /usr/lib/postgresql/16/bin/initdb ] || [ ! -f /usr/share/postgresql/16/extension/pg_cron.control ]; then
  rm -f /etc/apt/sources.list.d/nodesource*            # its 403 makes apt-get update fail
  apt-get update -qq                                  # separate command: a failed update installs nothing
  DEBIAN_FRONTEND=noninteractive apt-get install -y -qq postgresql-16 postgresql-16-cron libcurl4-openssl-dev postgresql-server-dev-16 poppler-utils >/tmp/apt.log
fi
if [ ! -f /usr/share/postgresql/16/extension/http.control ]; then
  cd /tmp && rm -rf pgsql-http && git clone -q --depth 1 https://github.com/pramsey/pgsql-http.git && cd pgsql-http && make -s && make -s install
fi
# safeupdate: Supabase's API refuses an UPDATE or DELETE with no WHERE, even inside a function
# ("UPDATE requires a WHERE clause"). Switched on below for authenticator only, as Supabase does,
# so every test that signs in like the API meets it (4 Nov: the PO details save stopped on it).
if [ ! -f /usr/lib/postgresql/16/lib/safeupdate.so ]; then
  cd /tmp && rm -rf pg-safeupdate-master && { curl -sfL https://codeload.github.com/eradman/pg-safeupdate/tar.gz/refs/heads/master | tar xz 2>/dev/null || { rm -rf pg-safeupdate-master; git clone -q --depth 1 https://github.com/eradman/pg-safeupdate pg-safeupdate-master; }; } \
    && cd pg-safeupdate-master && make -s PG_CONFIG=/usr/lib/postgresql/16/bin/pg_config >/dev/null 2>&1 && make -s install PG_CONFIG=/usr/lib/postgresql/16/bin/pg_config >/dev/null 2>&1
fi
if [ ! -d /tmp/pg/data ]; then
  mkdir -p /tmp/pg && chown postgres:postgres /tmp/pg
  su postgres -c "/usr/lib/postgresql/16/bin/initdb -D /tmp/pg/data -A trust" >/dev/null
  printf "shared_preload_libraries = 'pg_cron'\ncron.database_name = 'sync'\n" >> /tmp/pg/data/postgresql.conf
fi
pg_isready -q -h /tmp/pg -p 5433 || su postgres -c "/usr/lib/postgresql/16/bin/pg_ctl -D /tmp/pg/data -o '-k /tmp/pg -p 5433' -l /tmp/pg/log start" >/dev/null
sleep 1
if [ -f /usr/lib/postgresql/16/lib/safeupdate.so ]; then
  psql -h /tmp/pg -p 5433 -U postgres -d postgres -qc "do \$\$ begin create role authenticator login noinherit; exception when duplicate_object then null; end \$\$;" -c "alter role authenticator set session_preload_libraries = 'safeupdate';"
else echo "!! safeupdate didn't build: tests won't catch an update with no where, as Supabase's API does"; fi

# 9 Dec: some sandboxes refuse codeload.github.com (403) but allow github.com. get_repo tries codeload, then a shallow git
# clone laid out the same way (<repo>-<branch>/), so the rest of this file needn't know which one answered.
get_repo() {   # get_repo <owner> <repo> <branch> <folder to put <repo>-<branch> in>
  local o=$1 r=$2 b=$3 d=$4
  rm -rf "$d/$r-$b" "/tmp/$r-$b.zip"
  if curl -sfL -o "/tmp/$r-$b.zip" "https://codeload.github.com/$o/$r/zip/refs/heads/$b" && (cd "$d" && unzip -q -o "/tmp/$r-$b.zip"); then return 0; fi
  rm -rf "$d/$r-$b"
  git clone -q --depth 1 -b "$b" "https://github.com/$o/$r" "$d/$r-$b" 2>/dev/null && rm -rf "$d/$r-$b/.git"
}
echo "== 2. The live repo (codeload works when api.github.com is rate-limited)"
if [ -z "$KEEP_REPO" ]; then
  rm -rf $SF/repo
  get_repo lukehart1228 shop-floor main /tmp && mv /tmp/shop-floor-main $SF/repo || { echo "!! the live repo couldn't be downloaded (codeload and git both refused)"; exit 22; }
fi

echo "== 2b. The test repo, the next release (shop-floor-test, 17 Nov)"
if [ -z "$KEEP_REPO" ]; then
  rm -rf $SF/test
  if get_repo lukehart1228 shop-floor-test main /tmp; then
    mv /tmp/shop-floor-test-main $SF/test
  else
    echo "!! shop-floor-test couldn't be downloaded (not made yet, or not public): until it is, the new side is the live repo"
  fi
fi
[ -f $SF/test/index.html ] && echo "   new side: shop-floor-test ($(ls $SF/test/sql/*.sql | wc -l) SQL files, tablet page $(grep -o 'PAGE_VERSION = "[^"]*"' $SF/test/index.html | head -1))"
cp $SF/repo/testing/helpers/*.sql $SF/repo/testing/helpers/*.sh $SF/repo/testing/helpers/*.py $SF/base/
cp $SF/repo/testing/helpers/pgsupa.js $SF/repo/testing/tests/*.js $SF/repo/testing/tests/*.py $SF/repo/testing/tests/*.json $SF/t/      # .json since 26 Dec: test_lumber_planner's benchmark, without which it stopped on its first line
cp $SF/repo/testing/tests/*.sh $SF/base/
chmod +x $SF/base/*.sh

echo "== 3. Browser test tools"
cd $SF && [ -d node_modules/jsdom ] || npm install --silent jsdom@24 pg fake-indexeddb >/dev/null 2>&1
ln -sfn $SF/node_modules $SF/t/node_modules

echo "== 4. The database, from every SQL file in the live order (each run twice, as one transaction)"
bash $SF/base/load.sh 2>&1 | grep -v NOTICE | tail -1
# 17 Nov (R-36): the list runs on a seeded copy, as run_all's checks row does. On the bare database there is no
# Delivery login yet, so two delivery checks showed 0/1 there.
bash $SF/base/fresh.sh >/tmp/setup_seed.out 2>&1 || { echo "!! the seed didn't load, so the check list can't run:"; cat /tmp/setup_seed.out; exit 1; }
echo "== 5. Every check, on a seeded copy (database sync)"
DB=sync bash $SF/base/checks.sh
echo "(check_monday_sync, check_office and check_catch_up aren't in that list: they need the real Monday and always fail here.)"
