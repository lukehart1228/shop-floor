// 28 Dec (Luke), tv.html 2026-12-28.1 and tv_week.sql: Finished this week on the floor TV, in place of All work on the floor. Counts go in
// as a tablet's (set_count, as the Assembly / QC supervisor), the page runs in real Chromium and asks the real database as anon.
// The total and each day are the database's; Today is today; days ahead are empty; Turquoise only on a day with something finished; a new
// Monday says how last week went; seven days, big numbers and two bands fit at three sizes; it rolls when a count comes in; a TV whose
// database hasn't the file yet shows the bar as before, and changes over by itself; the page now live takes the new database without a word.
//   TEMPLATE=sync_base_new bash base/fresh.sh && OUT=/tmp/allpages TZ=America/Indiana/Indianapolis PLAYWRIGHT_BROWSERS_PATH=/opt/pw-browsers node test_tv_week.js
const fs = require("fs"), path = require("path");
const { chromium } = require("/home/claude/.npm-global/lib/node_modules/playwright");
const { makeClient, users, admin } = require("./pgsupa");
const OUT = process.env.OUT || "/home/claude/sf/out", LIVE = "/home/claude/sf/repo/tv.html", SHOTS = process.env.SHOTS;
let pass = 0, fail = 0; const ok = (n, c, x = "") => { c ? pass++ : fail++; console.log(`${c ? "PASS" : "FAIL"}  ${n}${x ? "  — " + x : ""}`); };
const sleep = (ms) => new Promise(r => setTimeout(r, ms));
(async () => {
  const q = async (s, a = []) => (await admin.query(s, a)).rows;
  const today = (await q("select local_today()::text d"))[0].d, monday = (await q("select pace_week(now())::text d"))[0].d;
  const key = (await makeClient(users.luke).rpc("new_tv_link")).data.key, anon = makeClient(null);
  const snapNow = async () => { let v = (await anon.rpc("tv_snapshot", { p_key: key })).data; if (Array.isArray(v)) v = v[0].tv_snapshot || v[0]; return v; };
  ok("tv_week() itself is closed to the TV and to logins", !!(await anon.rpc("tv_week")).error && !!(await makeClient(users.luke).rpc("tv_week")).error);

  const browser = await chromium.launch();
  async function open(first, { vp = { width: 1920, height: 1080 }, file = path.join(OUT, "tv.html") } = {}) {
    const p = await browser.newPage({ viewport: vp }), errs = []; let now = first; p.on("pageerror", e => errs.push(e.message));
    await p.addInitScript(() => { window.__an = []; const o = Element.prototype.animate; Element.prototype.animate = function (f, x) { window.__an.push(this.tagName + " " + JSON.stringify(f)); return o.call(this, f, x); }; });
    await p.route("**/*", r => { const u = r.request().url(); if (/tv_snapshot$/.test(u)) return r.fulfill({ status: 200, contentType: "application/json", body: JSON.stringify(now) }); return u.startsWith("file:") ? r.continue() : r.abort(); });
    await p.clock.install({ time: new Date(`${today}T15:00:05`) }); await p.clock.resume();
    const dir = fs.mkdtempSync("/tmp/tv_week-") + "/shop-floor"; fs.mkdirSync(dir); fs.copyFileSync(file, dir + "/tv.html");
    if (fs.existsSync(path.join(OUT, "open-sans.woff2"))) fs.copyFileSync(path.join(OUT, "open-sans.woff2"), dir + "/open-sans.woff2");
    await p.goto("file://" + dir + "/tv.html#k=" + key); await p.waitForSelector(".main", { timeout: 15000 }); await sleep(700);
    const next = async (s) => { now = s; await p.evaluate(() => { window.__an = []; }); await p.clock.runFor(30500); await sleep(150); };
    return { p, errs, next, an: () => p.evaluate(() => window.__an) };
  }
  const state = (p) => p.evaluate(() => { const f = document.querySelector(".floor"), W = f.getBoundingClientRect(), out = (e) => e.scrollWidth > e.clientWidth + 1;
    return { head: f.querySelector("h2").textContent, total: (f.querySelector(".pct") || {}).textContent || "", words: (f.querySelector(".fs") || {}).textContent || "", bar: !!f.querySelector(".bar"),
      days: [...f.querySelectorAll(".wk div")].map(d => ({ n: d.querySelector("span").textContent, v: d.querySelector("b").textContent, bg: getComputedStyle(d).backgroundColor, clip: out(d) || d.getBoundingClientRect().right > W.right })),
      fits: [...f.querySelectorAll("h2, .pct, .fs")].every(e => !out(e) && e.getBoundingClientRect().right <= W.right + 1) && W.bottom <= innerHeight,
      pic: document.querySelector(".home").getBoundingClientRect().height, text: document.getElementById("app").textContent }; });
  const TEAL = "rgb(0, 180, 178)", names = (ds) => ds.map(x => x.day === today ? "Today" : ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"][new Date(x.day + "T12:00:00Z").getUTCDay()]);

  // ---- a supervisor counts on a tablet, the TV shows it ----
  let sv = await snapNow(); const start = sv.week.total;
  const tv = await open(sv);
  const row = (await q(`select sp.id, sp.qty_required from sheet_progress sp join sheets s on s.id = sp.sheet_id join work_orders w on w.id = s.work_order_id and w.is_current join jobs j on j.id = w.job_id
                        where j.project_id = 'PROJ-00418' and sp.department = 'assembly_qc' and s.sheet_number = 7`))[0];
  const sup = (await q("select p.id, u.email from profiles p join auth.users u on u.id = p.id where p.role in ('manager', 'admin') and not p.is_test limit 1"))[0];
  const r = await makeClient({ id: sup.id, email: sup.email }).rpc("set_count", { p_progress: row.id, p_qty: 3 });
  if (r.error) console.log("  (set_count: " + r.error.message + ")");
  sv = await snapNow();
  ok("Three pieces counted at Assembly / QC: three more finished this week", sv.week.total === start + 3, `${start} → ${sv.week.total}`);
  await tv.next(sv); let s = await state(tv.p);
  ok("The TV says so within half a minute, by itself, the number rolling up", s.head === "Finished this week" && s.total === `${sv.week.total}pieces` && (await tv.an()).some(x => /^B .*translateY\(45%\)/.test(x)), s.total);
  ok("A tile a day, named, Today as Today, each with the database's number; days ahead empty", JSON.stringify(s.days.map(d => d.n)) === JSON.stringify(names(sv.week.days)) && s.days.every((d, i) => d.v === (sv.week.days[i].day > today ? "" : String(sv.week.days[i].n))), JSON.stringify(s.days.map(d => d.n + " " + d.v)));
  ok("Turquoise on the days with something finished, and only those", s.days.every((d, i) => (d.bg === TEAL) === sv.week.days[i].n > 0));
  ok("In words: Built, checked and ready to go out; nothing of the old bar left", s.words === "Built, checked and ready to go out" && !s.bar && !/All work on the floor|ready to work on now|waiting on an earlier step/.test(s.text));
  await tv.next(sv); ok("The same numbers again: nothing moves", !(await tv.an()).some(x => /^B /.test(x)));
  await makeClient({ id: sup.id, email: sup.email }).rpc("set_count", { p_progress: row.id, p_qty: 2 }); sv = await snapNow(); await tv.next(sv); s = await state(tv.p);
  ok("One put back: one fewer", s.total === `${start + 2}pieces`, s.total); ok("No page errors", !tv.errs.length, tv.errs.join(" | ")); await tv.p.close();

  // ---- other weeks ----
  const D = (i) => { const d = new Date(monday + "T12:00:00Z"); d.setUTCDate(d.getUTCDate() + i); return d.toISOString().slice(0, 10); };
  const wk = (ns, total, last, day) => ({ ...sv, today: D(day), week: { total, last, days: ns.map((n, i) => ({ day: D(i), n })) } });
  let t = await open(wk([0, 0, 0, 0], 0, 97, 0)); s = await state(t.p);
  ok("Monday morning: 0 pieces, and how last week went", s.total === "0pieces" && s.words === "A new week. Last week we finished 97 pieces" && s.days[0].n === "Today" && s.days.every(d => d.bg !== TEAL), s.words);
  if (SHOTS) await t.p.screenshot({ path: `${SHOTS}/tv-week-monday.png` });
  await t.next(wk([1, 0, 0, 0], 1, 97, 0)); s = await state(t.p); ok("The first piece: 1 piece, and last week steps aside", s.total === "1piece" && s.words === "Built, checked and ready to go out"); await t.p.close();
  t = await open(wk([0, 0, 0, 0], 0, 0, 0)); s = await state(t.p); ok("Nothing last week either: it doesn't mention it", !/Last week/.test(s.words)); await t.p.close();
  t = await open(wk([22, 31, 19, 12], 84, 97, 3)); s = await state(t.p); ok("Thursday: Mon 22, Tue 31, Wed 19, Today 12", s.days.map(d => d.n + " " + d.v).join(", ") === "Mon 22, Tue 31, Wed 19, Today 12");
  if (SHOTS) await t.p.screenshot({ path: `${SHOTS}/tv-week.png` }); await t.p.close();
  const bands = { critical: [{ project_id: "PROJ-00600", job_name: "Riverside Office", note: "Hold the top until the new stain sample is approved" }], stopped: [{ project_id: "PROJ-00601", job_name: "Maple Clinic", sheet_number: 1, department: "CNC", body: "Waiting on the router bit" }] };
  for (const vp of [{ width: 1920, height: 1080 }, { width: 3840, height: 2160 }, { width: 1366, height: 768 }]) for (const b of [null, bands]) {
    t = await open({ ...wk([122, 131, 119, 112, 104, 108, 101], 797, 97, 6), ...(b || {}) }, { vp }); s = await state(t.p);
    ok(`${vp.width}×${vp.height}${b ? ", two bands up" : ""}: seven days in the hundreds, nothing cut off, the picture still has the room`, s.fits && s.days.length === 7 && !s.days.some(d => d.clip) && s.pic > vp.height * (b ? .2 : .4), JSON.stringify([s.fits, s.days.filter(d => d.clip).length, Math.round(s.pic)]));
    if (SHOTS && vp.width === 1920 && b) await t.p.screenshot({ path: `${SHOTS}/tv-week-7-bands.png` }); await t.p.close(); }

  // ---- the TV and the database never change at the same moment ----
  const { week, ...before } = sv; t = await open(before); s = await state(t.p);
  const pct = before.donut.total ? Math.floor(before.donut.finished / before.donut.total * 100) : 0;
  ok("Before tv_week.sql: the bar, as today", s.head === "All work on the floor" && s.bar && !s.days.length && (!before.donut.total || s.total === `${pct}%done`), s.total);
  await t.next(sv); s = await state(t.p); ok("The file goes in while the TV is on: it changes over by itself, nothing jumping, no error", s.head === "Finished this week" && !t.errs.length && !(await t.an()).some(x => /^B /.test(x)), t.errs.join(" | ")); await t.p.close();
  if (!/Finished this week/.test(fs.readFileSync(LIVE, "utf8"))) { t = await open(sv, { file: LIVE }); s = await state(t.p); ok("The page now live on the new database: its bar as before, no error", s.head === "All work on the floor" && !t.errs.length, t.errs.join(" | ")); await t.p.close(); }
  else console.log("SKIP  the page before it on the new database: Finished this week is live now (shown 28 Dec 2026)");
  await browser.close(); await admin.end().catch(() => {}); console.log(`\n${pass} PASS, ${fail} FAIL`); process.exit(fail ? 1 : 0);
})().catch(e => { console.log("FAIL  stopped: " + e.message.split("\n").slice(0, 3).join(" ")); process.exit(1); });
