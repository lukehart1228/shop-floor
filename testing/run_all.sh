#!/bin/bash
# run_all.sh — every test in the kit, each in its right mode, one score table at the end (21 Oct 2026).
#
#   bash /home/claude/sf/repo/testing/run_all.sh all          after setup.sh; changed files in /home/claude/sf/out
#   bash run_all.sh build | sql | pages1 | pages2 | browser1 | browser2 | browser3 | browser4 | table
#        the same in sections: in Claude's sandbox one command may run 5 minutes, and "all" takes about 15,
#        so run build, sql, pages1, pages2, browser1, browser2, browser3, browser4 one per command, then table prints the whole score sheet
#   OUT=/some/folder bash run_all.sh …                        another folder of changed files (laid out like the repo)
#   ONLY="test_same test_feedback" bash run_all.sh pages1     a few tests by name (no .js/.sh)
#
# What it does: builds sync_base_old (the live repo's sql/) and sync_base_new (the test repo's sql/ plus OUT's), lays every page
# out in /tmp/allpages (the test repo's pages, OUT's on top), then runs each test on a fresh seeded copy of the NEW database with the
# environment its README entry names. Each test's full output is in /tmp/run_all/<test>.log. A test's own OLDDB= / MODE=
# proofs for its build are not run here: those belong to the build chat that made the file (see testing/README.md §2).
# 17 Nov (the test environment): the OLD side is the live repo (shop-floor), unchanged. The NEW side is the test repo
# (shop-floor-test, the next release, which setup.sh downloads to /home/claude/sf/test) with OUT's files on top. Until the
# test repo exists, the new side is the live repo, and the run says so. The kit's own files always come from the live repo
# (then OUT): a test repo imported earlier may carry an older kit.
# Exit code: 0 when every test is all PASS.
set -u
G=${1:-all}
SF=/home/claude/sf; REPO=$SF/repo; OUT=${OUT:-$SF/out}; T=$SF/t; B=$SF/base; LOG=/tmp/run_all; mkdir -p $LOG
NEXT=$SF/test; [ -f $NEXT/index.html ] || NEXT=$REPO                 # the next release: the test repo, if setup.sh got it
PSQL="psql -h /tmp/pg -p 5433 -U postgres -q"
PW="PLAYWRIGHT_BROWSERS_PATH=/opt/pw-browsers PW_EXPERIMENTAL_SERVICE_WORKER_NETWORK_EVENTS=1"
export TZ=America/Indiana/Indianapolis
ROWS=$LOG/rows.txt; [ "$G" == all ] || [ "$G" == build ] && : > $ROWS; touch $ROWS
row() { grep -v "^$1 " $ROWS > $ROWS.tmp 2>/dev/null; mv $ROWS.tmp $ROWS; printf '%-32s %-10s %s\n' "$1" "$2" "$3" | tee -a $ROWS; }   # one row per test; a rerun replaces it
in_group() { [ "$G" == all ] || [ "$G" == "$1" ]; }
pg_isready -q -h /tmp/pg -p 5433 || su postgres -c "/usr/lib/postgresql/16/bin/pg_ctl -D /tmp/pg/data -o '-k /tmp/pg -p 5433' -l /tmp/pg/log start" >/dev/null; sleep 1

# 1. the pages: live, with OUT's on top; the kit files the same way (tests and helpers from OUT win)
if [ "$G" != table ]; then
rm -rf /tmp/allpages && mkdir -p /tmp/allpages
[ "$NEXT" == "$REPO" ] && echo "!! no test repo at $SF/test: the new side is the live repo (run setup.sh once shop-floor-test exists)"
cp $NEXT/*.html $NEXT/*.js $NEXT/*.css $NEXT/*.png $NEXT/*.woff2 $NEXT/manifest.webmanifest /tmp/allpages/ 2>/dev/null
[ -d $OUT ] && cp $OUT/*.html $OUT/*.js $OUT/*.css $OUT/*.png $OUT/*.woff2 $OUT/manifest.webmanifest /tmp/allpages/ 2>/dev/null
# 11 Nov: pages taken off GitHub. Listed in OUT/testing/RETIRED_PAGES (one name a line) while the release is being built, so the
# run sees the repo as it will be; once they're gone from the repo the list does nothing.
for f in $(cat $OUT/testing/RETIRED_PAGES $REPO/testing/RETIRED_PAGES 2>/dev/null); do rm -f /tmp/allpages/$f; done
cp $REPO/testing/tests/*.json $T/ 2>/dev/null      # 26 Dec: a test's data file (lumber_bench.json), for a sandbox set up by an older setup.sh
for f in $OUT/testing/tests/*.js $OUT/testing/tests/*.sh $OUT/testing/tests/*.py $OUT/testing/tests/*.json; do [ -f "$f" ] && cp "$f" $T/ && cp "$f" $B/ 2>/dev/null; done
for f in $OUT/testing/helpers/*; do [ -f "$f" ] && cp "$f" $B/; done
[ -f $OUT/testing/helpers/pgsupa.js ] && cp $OUT/testing/helpers/pgsupa.js $T/
chmod +x $B/*.sh 2>/dev/null
fi

# 2. the databases
NEWSQL=/tmp/run_all_sql
if in_group build; then
  rm -rf $NEWSQL && cp -r $NEXT/sql $NEWSQL && [ -d $OUT/sql ] && cp $OUT/sql/* $NEWSQL/ 2>/dev/null
  echo "== building sync_base_old (live sql/)"; LIVE=$REPO/sql bash $B/load.sh 2>&1 | grep -E "FAILED|LOADED [0-9]" || { echo "BUILD FAILED (old)"; exit 1; }
  $PSQL -d postgres -c "drop database if exists sync_base_old with (force)" -c "create database sync_base_old template sync_base" >/dev/null 2>&1
  echo "== building sync_base_new ($NEXT/sql + $OUT/sql)"; LIVE=$NEWSQL bash $B/load.sh 2>&1 | grep -E "FAILED|LOADED [0-9]" || { echo "BUILD FAILED (new)"; exit 1; }
  $PSQL -d postgres -c "drop database if exists sync_base_new with (force)" -c "create database sync_base_new template sync_base" >/dev/null 2>&1
  [ "$G" == build ] && { echo "built; now: sql, pages1, pages2, browser1, browser2, browser3, browser4, then table"; exit 0; }
fi
fresh() { TEMPLATE=sync_base_new bash $B/fresh.sh "$@" >/dev/null 2>&1 || echo "  (fresh.sh failed)"; }
scenario() { local f=$OUT/testing/tests/$1; [ -f "$f" ] || f=$REPO/testing/tests/$1; $PSQL -d sync -f "$f" >/dev/null 2>&1 || echo "  (scenario $1 failed to load)"; }

want() { [ -z "${ONLY:-}" ] || echo " $ONLY " | grep -q " $1 "; }
# 12 Nov (R-36): a line that skips itself (SKIP …: it shows an old database failing, and its release is live) is counted on the row, so it stays in sight
score_of() { local p f s; p=$(grep -c "^PASS" "$1"); f=$(grep -c "^FAIL" "$1"); s=$(grep -c "^SKIP" "$1"); echo "$p PASS, $f FAIL$([ "$s" -gt 0 ] && echo ", $s SKIP")"; [ "$f" == 0 ] && [ "$p" -gt 0 ]; }
# run <name> <needs: none|seed|scenario> <env…> -- the command runs in $T
run() {
  local name=$1 needs=$2; shift 2; want $name || return
  local env=(); while [ "$1" != "--" ]; do env+=("$1"); shift; done; shift
  [ -f $T/$name.js ] || [ -f $B/$name.sh ] || { row $name skipped "not in the kit"; return; }
  echo "== $name"
  case $needs in seed) fresh ;; scenario) fresh; scenario scenario_handoff_recent.sql ;; esac
  (cd $T && env "${env[@]}" timeout 1200 "$@") > $LOG/$name.log 2>&1; local rc=$?
  local s good; s=$(score_of $LOG/$name.log); good=$?
  # 26 Dec: a test that stops partway prints no FAIL for what it never reached, so the lines it got through used to score "all PASS"
  # (five did on the new look's pages, and test_lumber_planner since 15 Dec). A crash's own words, or a bad ending with no FAIL to
  # explain it, is a FAIL on the row.
  if grep -qE '^CRASH|^ +at .*/(t|base)/test_[a-z_0-9]+\.js:[0-9]+|^(node:|[A-Za-z]*Error:)' $LOG/$name.log; then good=1; s="$s, and it stopped partway"
  elif [ $rc -ne 0 ] && [ $good == 0 ]; then good=1; s="$s, but it ended with code $rc"; fi
  [ $good == 0 ] && row $name "all PASS" "$s" || row $name "FAIL" "$s — see $LOG/$name.log"
}
P=/tmp/allpages; PAGE=$P/index.html

# 3. the SQL side
if in_group sql; then
if want checks; then
  fresh; echo "== every check in the database (new)"; DB=sync bash $B/checks.sh > $LOG/checks.log 2>&1
  bad=$(grep -v -E ' ([0-9]+)/\1$' $LOG/checks.log | grep -v "^check_monday_sync\|^check_office\|^check_catch_up")
  [ -z "$bad" ] && row checks "all PASS" "$(wc -l < $LOG/checks.log) checks full" || { row checks FAIL "$(echo $bad | tr '\n' ' ')"; }
fi
run test_guards            seed  LIVE=$NEWSQL -- bash $B/test_guards.sh
run test_devices           seed  -- bash $B/test_devices.sh
run test_direct_counts_off none  F=$NEWSQL/direct_counts_off.sql -- bash $B/test_direct_counts_off.sh
[ -f $B/monday_standin.py ] && run test_connector_safety none -- bash $B/test_connector_safety.sh || { want test_connector_safety && row test_connector_safety skipped "needs helpers/monday_standin.py"; }
# 12 Nov: the checks release (R-26's two days, retiring a placeholder, R-14 accepted, the device line) on a database made to look like live
run test_checks_clean      none  SQL=$NEWSQL -- bash $B/test_checks_clean.sh
run test_profile_first     none  F=$NEWSQL/profile_first.sql SQL=$NEWSQL -- bash $B/test_profile_first.sh   # 18 Nov (R-30): a login with no profile reads nothing; everyone with one reads what they did
run test_testing_page      seed  OUT=$P -- node test_testing_page.js   # 19 Nov: What's new and notes (testing.html, test_notes.sql, the TEST bar link)
run test_lumber_db         none  F=$NEWSQL/lumber.sql SQL=$NEWSQL -- bash $B/test_lumber_db.sh   # 12 Dec: lumber pulls build 1, the database through the login path
run test_extra_tops_db     none  F=$NEWSQL/lumber.sql SQL=$NEWSQL -- bash $B/test_extra_tops_db.sh   # 13 Dec: build 3, extra tops through the login path; check_lumber() lines 17 to 21 broken 12 ways
run test_qc_floor_db       none  F=$NEWSQL/qc_floor.sql SQL=$NEWSQL -- bash $B/test_qc_floor_db.sh   # 13 Dec: the QC floor screen's database through the login path; the old database; check_qc_floor()'s 13 lines broken 22 ways
run test_metal_nest_db     none  F=$NEWSQL/metal_nest.sql SQL=$NEWSQL -- bash $B/test_metal_nest_db.sh   # 14 Dec: Dragon nests, the database through the login path; the old database; check_metal_nest()'s 11 lines broken 20 ways
run test_metal_cut_db      none  F=$NEWSQL/metal_cut.sql SQL=$NEWSQL -- bash $B/test_metal_cut_db.sh   # 14 Dec: Metal-Cut, the database through the login path: go-live, counting, the Dragon's side; the Bend-Tech's login as Metal-Cut's; the old database; check_metal_cut()'s 13 lines each broken
run test_stick_errors_db   none  F=$NEWSQL/metal_stick_errors.sql SQL=$NEWSQL -- bash $B/test_stick_errors_db.sh   # 21 Dec: Stick had errors and Re-nest the misses, the database through the login path; the old database (the file twice, metal_nest.sql after it); check_metal_stick_errors()'s 6 lines each broken
run test_quoted_hours_db   none  F=$NEWSQL/quoted_hours.sql SQL=$NEWSQL -- bash $B/test_quoted_hours_db.sh   # 21 Dec: quoted hours, on live's database twice with nothing else changed, 73 after it, check_quoted_hours()'s 7 lines each broken
run test_pipeline_db       none  F=$NEWSQL/pipeline.sql -- bash $B/test_pipeline_db.sh   # 29 Dec: the pipeline on Operations, its database: live's database twice with nothing else changed, a stand-in Quotes board, the login path, check_pipeline()'s lines each broken
run test_what_moved_db     none  F=$NEWSQL/what_moved.sql -- bash $B/test_what_moved_db.sh   # 29 Dec: What moved in Data, its database: live's database twice, totals against a plain count, who may read it, 20,000 lines, check_what_moved()'s lines broken
run test_monday_status_db  none  F=$NEWSQL/monday_status.sql -- bash $B/test_monday_status_db.sh   # 21 Dec: the floor's statuses sent to Monday once approved, against a stand-in Orders board: exactly the approved writes, the re-read, Monday down or refusing, the test database never calling it; check_monday_status()'s 10 lines each broken; the old database
fi

# 4. pages, no browser engine (two sections)
if in_group pages1; then
run test_csv_cell          none  OUT=$P -- node test_csv_cell.js
run test_arrow_dept        none  PAGE=$PAGE -- node test_arrow_dept.js   # 4 Nov: Arrow as its own department
run test_one_look          none  OUT=$P -- node test_one_look.js   # 26 Dec: every page draws from sf-look.css: no colours, sizes or corners of its own, no part drawn twice, no dead rules (took over from test_style_same)
run test_job_status_same   none  OUT=$P -- node test_job_status_same.js   # 11 Nov: office.html's copy of status.html's sentence logic is word for word
run test_arrow_po_same     none  OUT=$P -- node test_arrow_po_same.js   # 11 Nov: purchasing.html's copy of the Arrow PO PDF and supply-list helpers equal office.html's
run test_builder_catch     none  OUT=$P -- node test_builder_catch.js   # 2 Nov: real supabase-js requests have no .catch
run test_lumber_planner    none  OUT=$P -- node test_lumber_planner.js   # 12 Dec: sf-lumber.js, the cut-list planner (nine cases, the benchmark against the best possible cut)
run test_extra_fit         seed  OUT=$P -- node test_extra_fit.js   # 13 Dec: build 3, the extra-top fit rule: sf-lumber.js and lumber_extra_fit() give the same count
run test_nest_port         none  OUT=$P -- node test_nest_port.js   # 14 Dec: sf-nest.js against the processor's reference and the files Dragon saved (byte for byte), and the planner
want test_lab_reference && row test_lab_reference skipped "retired 11 Nov: lab.html left GitHub"
run test_app_name          none  OUT=$P -- node test_app_name.js   # 4 Nov: the app is called Production
run test_site_block        none  OUT=$P LIVEREPO=$REPO -- node test_site_block.js   # 17 Nov: the site block, every saved name through sfName(), live's names unchanged
# 4 Nov: test_same sets the top bar and tab strip aside and skips Arrow: Arrow left Metal's, Assembly's and Delivery's tabs for its own department
if ! cmp -s $P/index.html $REPO/index.html; then run test_same seed NEWPAGE=$P/index.html HEADER=ignore NAV=ignore SKIP_TABS=arrow -- node test_same.js; else want test_same && row test_same skipped "the tablet page is live's"; fi
run test_nothing_lost      seed  OUT=$P LIVE=$REPO -- node test_nothing_lost.js   # 26 Dec: every control, database call, tab and screen of the pages before is on the new ones
run test_same_office       seed  OUT=$P PHOTOSPACE=ignore ARROWPOS=ignore NAMES=ignore EXPORT=ignore BUYING=ignore OFFICE11=ignore JOBS11=ignore METALCUT=ignore HOLIDAYS=ignore PIPELINE=ignore MOVED=ignore WAITS=ignore LATE=ignore -- node test_same_office.js   # 31 Oct: the Photos tab changed on purpose; 1 Nov: the Arrow POs panel; 14 Dec: Metal-Cut in the office's department lists; 4 Nov: the office names, and Inventory's Export counts; 11 Nov: Arrow onto Operations, Setup's order, Data's Setup button
run test_feedback          seed  OUT=$P -- node test_feedback.js
run test_feedback_close    seed  OUT=$P -- node test_feedback_close.js
run test_trip_types        seed  OUT=$P -- node test_trip_types.js
run test_pdf_ticket        seed  PAGE=$PAGE -- node test_pdf_ticket.js
run test_wo_beside_ticket  seed  PAGE=$PAGE -- node test_wo_beside_ticket.js
run test_extras_checklist  seed  PAGE=$PAGE -- node test_extras_checklist.js
run test_delivery_calendar seed  PAGE=$PAGE -- node test_delivery_calendar.js
run test_incomplete_deliveries seed PAGE=$PAGE OUT=$P -- node test_incomplete_deliveries.js
run test_delivery_photos_open seed PAGE=$PAGE OUT=$P -- node test_delivery_photos_open.js
run test_job_status_db  seed -- bash $B/test_job_status_db.sh
run test_job_status     seed OUT=$P -- node test_job_status.js
fi
if in_group pages2; then
run test_handoff_recent    scenario MODE=new PAGE=$PAGE -- node test_handoff_recent.js
run test_recent_delivery   scenario PAGE=$PAGE -- node test_recent_delivery.js
run test_look_only         seed  PAGE=$PAGE -- node test_look_only.js
run test_partial_sends     seed  PAGE=$PAGE LIVEPAGE=$REPO/index.html -- bash -c "node test_partial_sends.js; TEMPLATE=sync_base_old bash $B/fresh.sh >/dev/null 2>&1; OLDDB=1 node test_partial_sends.js"   # 17 Nov: Full Custom sends its finished pieces; then the new page on the old database
run test_send_safety       seed  NEWPAGE=$PAGE -- node test_send_safety.js
run test_tv_photos         seed  OUT=$P -- node test_tv_photos.js
run test_onedrive_save     seed  OUT=$P SF_MAX_ROWS=2 -- node test_onedrive_save.js
fi

# 5. pages in Chromium, two sections
if in_group browser1; then
run test_office_sections   seed  OUT=$P $PW -- node test_office_sections.js
run test_ops_order         seed  OUT=$P $PW -- node test_ops_order.js   # 28 Dec: Operations leads with handoffs and metal by days left, then Arrow, then supplies; Purchasing's number in the menu
run test_late_red          seed  OUT=$P $PW -- node test_late_red.js   # 30 Dec: Operations' next 90 days, a department past its done-by date in brick red
run test_menu_waits        seed  OUT=$P $PW -- node test_menu_waits.js   # 30 Dec: the orange numbers of the office's menu, page by page
run test_floor_waits       seed  OUT=$P $PW -- node test_floor_waits.js   # 30 Dec: the floor's: Issues answered, a department not open, Metal-Cut's Files, the Homag's page and browser tab
run test_pipeline_page     seed  OUT=$P $PW -- bash -c "node test_pipeline_page.js; TEMPLATE=sync_base_old bash $B/fresh.sh >/dev/null 2>&1; OLDDB=1 node test_pipeline_page.js"   # 29 Dec: the pipeline at the bottom of Operations: the PCS reader, the two tables, Read again; the page on the database before the file
run test_what_moved_page   seed  OUT=$P $PW -- bash -c "TZ=America/Los_Angeles node test_what_moved_page.js; TEMPLATE=sync_base_old bash $B/fresh.sh >/dev/null 2>&1; OLDDB=1 node test_what_moved_page.js"   # 29 Dec: the What moved tab in Data, and the link to it on Job status for a login given it
run test_qc_void           seed  OUT=$P $PW -- node test_qc_void.js   # 28 Dec: Entered by mistake for a QC check, on an item in the office
run test_office_link       seed  PAGE=$PAGE $PW -- node test_office_link.js
run test_auto_update       seed  PAGE=$PAGE ROOT=$P $PW -- node test_auto_update.js
run test_sw_assets         none  SW=$P/sw.js $PW -- node test_sw_assets.js
run test_site_split_chromium seed OUT=$P LIVEREPO=$REPO $PW -- node test_site_split_chromium.js   # 17 Nov: live and test in one browser share nothing
run test_drawing_pictures  seed  PAGE=$PAGE $PW -- node test_drawing_pictures.js
run test_inv_export       seed  OUT=$P $PW -- node test_inv_export.js   # 4 Nov: Export counts on the Inventory page
run test_inv_taper        seed  OUT=$P $PW -- node test_inv_taper.js    # 9 Dec: a tapered top counts as its wide end; a size Setup can't fix says the work order
run test_lumber_page      seed  OUT=$P $PW -- node test_lumber_page.js   # 12 Dec: the lumber page (lumber.html), as the Lumber login, a manager and a supervisor
run test_extra_tops_page  seed  OUT=$P $PW -- node test_extra_tops_page.js   # 13 Dec: build 3, extra tops: the managers' tab (log, count, record) and Use first on the lumber page
run test_lumber_login     seed  OUT=$P $PW -- node test_lumber_login.js  # 12 Dec: index.html sends the Lumber login to lumber.html, and doesn't loop with no signal
run test_lumber_tab       seed  OUT=$P $PW -- bash -c "node test_lumber_tab.js; TEMPLATE=sync_base_old bash $B/fresh.sh >/dev/null 2>&1; OLDDB=1 node test_lumber_tab.js; TEMPLATE=sync_base_new bash $B/fresh.sh >/dev/null 2>&1; LIVEPAGE=$REPO/index.html node test_lumber_tab.js"   # 14 Dec: the Lumber tab: set_lumber_tab(), Lumber first on the tablet app with the lumber page inside it; then the new page on the old database, and the page from before on the new one
run test_lumber_office    seed  OUT=$P $PW -- bash -c "node test_lumber_office.js; TEMPLATE=sync_base_old bash $B/fresh.sh >/dev/null 2>&1; OLDDB=1 node test_lumber_office.js; TEMPLATE=sync_base_new bash $B/fresh.sh >/dev/null 2>&1; OLDPAGES=1 OUT=$REPO node test_lumber_office.js"   # 13 Dec: part D, the office side (Inventory, the drop page's tops, Purchasing's estimate, ☰ Lumber and Operations' flags), switches on and off; then the new pages on the old database, and today's pages on the new one
fi
if in_group browser2; then
run test_pdf_chromium      seed  $PW -- node test_pdf_chromium.js
run test_onedrive_save_chromium seed OUT=$P $PW -- node test_onedrive_save_chromium.js
run test_folder_silence_chromium seed OUT=$P LIVEREPO=$REPO $PW -- node test_folder_silence_chromium.js   # 1 Dec (hotfix): the office's save and Purchasing when Chrome stops answering about folders
run test_tv_coming         seed  OUT=$P $PW -- node test_tv_coming.js
run test_machine_files     seed  OUT=$P $PW -- node test_machine_files.js
run test_machine_folder    seed  PAGE=$P/machine.html LIVEPAGE=$REPO/machine.html DIR=$P $PW -- node test_machine_folder.js   # 24 Nov (hotfix): the Machine files folder box always fills in
want test_step_chromium && row test_step_chromium skipped "retired 11 Nov: step.html left GitHub (the 3D viewer is test_design_viewer_chromium)"
run test_zip_drop          seed  OUT=$P $PW -- node test_zip_drop.js
run test_quoted_hours_page seed  OUT=$P $PW -- bash -c "node test_quoted_hours_page.js; TEMPLATE=sync_base_old bash $B/fresh.sh >/dev/null 2>&1; OLDDB=1 node test_quoted_hours_page.js"   # 21 Dec: Project Handoff saves the quoted hours; then the new page on the old database
run test_zip_filing_chromium seed OUT=$P $PW -- node test_zip_filing_chromium.js
run test_zip_edited_chromium seed OUT=$P $PW -- node test_zip_edited_chromium.js   # 22 Dec: a zip's file edited in OneDrive after it was filed is one quiet line, not a problem or "need you"
run test_arrow_po          seed  PAGE=$PAGE $PW -- node test_arrow_po.js
run test_arrow_po_remake   seed  OUT=$P $PW -- node test_arrow_po_remake.js   # 4 Nov: Make it again; the office PDF as Luke's template
run test_purchasing        seed  OUT=$P $PW -- node test_purchasing.js   # 7 Nov: Purchasing; 10 Nov: the simpler page (Buy, Savings, Prices; a file that asks nothing)
run test_purchasing_bought_before seed OUT=$P $PW -- node test_purchasing_bought_before.js   # 22 Dec: Log a purchase says what's missing inside the form; Bought before matches a request's words to the shop's items
run test_jobs_tab         seed  OUT=$P $PW -- node test_jobs_tab.js   # 11 Nov: Jobs: the list, one job page, an item, OneDrive's look-up gone
run test_new_look          seed  OUT=$P $PW -- node test_new_look.js   # 26 Dec: the number pad, All N ready, Undo, a count that jumped back, routine Done, notes from every page
run test_office_tabs       seed  OUT=$P $PW -- node test_office_tabs.js   # 11 Nov: the office's tabs, Arrow on Operations, Arrow POs and supply lists in Purchasing, Data's Setup
want test_lab && row test_lab skipped "retired: the Prototype lab left the office menu 4 Nov (lab.html stays on GitHub, unlinked)"
fi
# 1 Nov: the 3D design viewer, on its own: real STEP files through the real engine take a few minutes
if in_group browser3; then
run test_design_viewer_chromium seed OUT=$P $PW -- node test_design_viewer_chromium.js
run test_viewer_snapping     none  OUT=$P LIVEFILE=$REPO/sf-3d-viewer.js PLAYWRIGHT_BROWSERS_PATH=/opt/pw-browsers -- node test_viewer_snapping.js   # 28 Dec: what a finger a little off takes in the 3D viewer, now and before; middles, hole centres, Not that one
run test_qc_floor_page    seed  OUT=$P $PW -- bash -c "node test_qc_floor_page.js; TEMPLATE=sync_base_old bash $B/fresh.sh >/dev/null 2>&1; OLDDB=1 node test_qc_floor_page.js"   # 13 Dec: the QC floor screen (tablet, signature, no signal), the office's QC record and its filing, Job status, the TV; then the new pages on the old database
run test_qc_drop          seed  OUT=$P $PW -- node test_qc_drop.js   # 13 Dec: the drop page saves each sheet's QC sections from the upload file
run test_metal_nest_page  seed  OUT=$P $PW -- bash -c "node test_metal_nest_page.js; TEMPLATE=sync_base_old bash $B/fresh.sh >/dev/null 2>&1; OLDDB=1 node test_metal_nest_page.js"   # 14 Dec: the Nest tab on the Bend-Tech's page with real part files and a real folder, the office's Metal page; then the new page on the old database
run test_metal_cut_page   seed  OUT=$P $PW -- bash -c "node test_metal_cut_page.js; TEMPLATE=sync_base_new bash $B/fresh.sh >/dev/null 2>&1; LIVEPAGE=$NEXT/index.html node test_metal_cut_page.js; TEMPLATE=sync_base_new bash $B/fresh.sh >/dev/null 2>&1; LIVEPAGE=$REPO/index.html node test_metal_cut_page.js; TEMPLATE=sync_base_old bash $B/fresh.sh >/dev/null 2>&1; OLDDB=1 node test_metal_cut_page.js"   # 14 Dec: Metal-Cut on the tablet app: its tabs, the Dragon's counts, Files and Nest inside the app, Metal waiting on it, the manager's menu, switched off; then test's and live's pages on the new database, and the new page on the old one
run test_stick_errors_page seed  OUT=$P $PW -- bash -c "node test_stick_errors_page.js; TEMPLATE=sync_base_old bash $B/fresh.sh >/dev/null 2>&1; OLDDB=1 node test_stick_errors_page.js"   # 21 Dec: Stick had errors, Re-nest the misses (-2, -3), the old nest crossed off, the office's whys and export; then the new page on the old database
fi
# 26 Dec: a section of its own (with browser3 it took over nine minutes, near the most one command may run): statuses for Monday, the holidays and the animations
if in_group browser4; then
run test_monday_status_page seed OUT=$P $PW -- bash -c "node test_monday_status_page.js; TEMPLATE=sync_base_old bash $B/fresh.sh >/dev/null 2>&1; OLDDB=1 node test_monday_status_page.js; TEMPLATE=sync_base_new bash $B/fresh.sh >/dev/null 2>&1; OLDPAGES=1 node test_monday_status_page.js"   # 21 Dec: Statuses for Monday on Operations; the new page on the old database; the page now live on the new one
run test_office_holidays  seed  OUT=$P SQL=$NEWSQL $PW -- node test_office_holidays.js   # 25 Dec: Setup › Holidays in the office: a switch each and one for all, See it; without holidays.sql and without the shared art
run test_tv_more_pictures seed  OUT=$P SQL=$NEWSQL $PW -- node test_tv_more_pictures.js   # 25 Dec: pickups and dock to docks on the floor TV: the phone's small copy, never at the photo's cost, and the TV's words
run test_tv_motion        none  OUT=$P $PW -- node test_tv_motion.js   # 23 Dec: the floor TV's animations
run test_tv_week          seed  OUT=$P $PW -- node test_tv_week.js   # 28 Dec: Finished this week on the floor TV (tv_week.sql), and the bar before it
run test_tv_holidays      none  OUT=$P $PW -- node test_tv_holidays.js   # 25 Dec: the floor TV on a holiday, the truck and the finished table
run test_holidays_page    seed  OUT=$P SQL=$NEWSQL $PW -- node test_holidays_page.js   # 25 Dec: the holidays on the tablets
run test_animations       seed  OUT=$P $PW -- node test_animations.js   # 23 Dec: the animations and celebrations on the tablets
fi

if in_group table; then
echo; echo "===================== run_all: $(date '+%d %b %H:%M') — new side: $NEXT with $OUT on top (pages $P, sql $NEWSQL) ====================="
printf '%-32s %-10s %s\n' TEST RESULT SCORE; cat $ROWS
echo "Not run here: shots_tablet.js and shots_office.js (screenshots, not tests); each test's OLDDB=/MODE= proofs for its own build; the three Monday checks (need the real Monday)."
if grep -qE '^\S+\s+FAIL' $ROWS; then echo "SOMETHING FAILED — read the log named on its row"; exit 1; else echo "ALL PASS ($(grep -c 'all PASS' $ROWS) tests full, $(grep -c ' skipped ' $ROWS) skipped)"; fi
fi
