// 29 Dec (Luke), pace.html and status.html 2026-12-29.1 with what_moved.sql: the What moved tab in Data, in real Chromium through the real
// database. Every job here is made up (this repo is public).
//   Part 1, the page's own sums alone: days and times in words (a computer in another time zone or year can't move them), to the nearest 5
//   minutes, who, finding a job by number.
//   Part 2, a manager: opens on the last day with counts; a day like CNC's 23 December (35 tops, 7 jobs); a total for each department; tap a
//   job for its sheets; put back, manager's adjustments, sent apart from counted, a replaced work order; the day before and after; a range
//   longer than 1,000 lines; finding a PROJ number across it; Pace and Setup as they were; a phone.
//   Part 3, who: a look-up login given it finds the link on Job status and gets this screen only; one that wasn't sees no link and no screen;
//   a supervisor neither. OLDDB=1: the database without the file, Pace as it was and the tab says what to run.
//   TEMPLATE=sync_base_new bash base/fresh.sh && OUT=/tmp/allpages TZ=America/Los_Angeles PLAYWRIGHT_BROWSERS_PATH=/opt/pw-browsers node test_what_moved_page.js
const fs = require("fs"), http = require("http"), path = require("path");
const { chromium } = require("/home/claude/.npm-global/lib/node_modules/playwright");
const { makeClient, users, admin } = require("./pgsupa");
const OUT = process.env.OUT || "/home/claude/sf/out", REPO = "/home/claude/sf/repo", OLDDB = process.env.OLDDB === "1", SHOTS = process.env.SHOTS;
let pass = 0, fail = 0; const ok = (n, c, x = "") => { c ? pass++ : fail++; console.log(`${c ? "PASS" : "FAIL"}  ${n}${x ? "  — " + x : ""}`); };
const eq = (n, a, b) => ok(n, JSON.stringify(a) === JSON.stringify(b), JSON.stringify(a) === JSON.stringify(b) ? "" : `got ${JSON.stringify(a)}, wanted ${JSON.stringify(b)}`);
const FAKE = (user) => `window.supabase = { createClient: () => {
  const call = (m) => window.__sb(m);
  const builder = (t) => { const calls = []; const p = new Proxy({}, { get(_, k) { if (k === "then") return (res, rej) => call({ kind: "from", t, calls }).then(res, rej); if (typeof k === "symbol") return undefined; return (...a) => { calls.push([k, a]); return p; }; } }); return p; };
  return { auth: { getSession: async () => ({ data: { session: { user: ${JSON.stringify(user)} } } }), signOut: async () => ({}), onAuthStateChange: () => ({ data: { subscription: { unsubscribe() {} } } }) }, from: builder, rpc: (fn, args) => call({ kind: "rpc", fn, args }),
    storage: { from: () => ({ download: async () => ({ data: null, error: { message: "not here" } }), createSignedUrl: async () => ({ data: null, error: { message: "not here" } }) }) } };
} };`;
const server = http.createServer((req, res) => { const p = req.url.split("?")[0].replace(/^\/shop-floor/, ""), file = [path.join(OUT, p), path.join(REPO, p)].find(f => fs.existsSync(f) && fs.statSync(f).isFile());
  if (!file) { res.writeHead(404); return res.end(); } let body = fs.readFileSync(file);
  if (file.endsWith(".html")) body = Buffer.from(body.toString().replace(/(supabase\.js") integrity="[^"]+"/, "$1"));
  res.writeHead(200, { "Content-Type": file.endsWith(".js") ? "application/javascript" : file.endsWith(".css") ? "text/css" : file.endsWith(".html") ? "text/html" : "application/octet-stream" }); res.end(body); });
const boss = { id: "99999999-9999-4999-8999-999999999901", email: "boss@example.com" }, sales = { id: "99999999-9999-4999-8999-999999999902", email: "sales@example.com" };
const SEED = `
update progress_events set source = 'Work order upload';
insert into auth.users (id, email) values ('${boss.id}', '${boss.email}'), ('${sales.id}', '${sales.email}');
insert into profiles (id, full_name, role, departments, look_up) values ('${boss.id}', 'A boss', 'supervisor', '{}', true), ('${sales.id}', 'A sales login', 'supervisor', '{}', true);
create temp table ex (pid text, dep text, sheet int, a int, b int, q int, src text, who uuid, at timestamp, v int default 1);
insert into ex values
 ('PROJ-08290','cnc',1,0,2,2,'Tablet','44444444-4444-4444-4444-444444444444','2026-12-23 08:01'), ('PROJ-08517','cnc',1,0,1,1,'Tablet','44444444-4444-4444-4444-444444444444','2026-12-23 08:03'),
 ('PROJ-08404','cnc',3,1,5,5,'Tablet','44444444-4444-4444-4444-444444444444','2026-12-23 08:06'), ('PROJ-08546','cnc',2,0,1,1,'Tablet','44444444-4444-4444-4444-444444444444','2026-12-23 08:07'),
 ('PROJ-08430','cnc',1,0,1,1,'Tablet','44444444-4444-4444-4444-444444444444','2026-12-23 09:20'), ('PROJ-08467','cnc',1,0,1,1,'Tablet','44444444-4444-4444-4444-444444444444','2026-12-23 09:20'),
 ('PROJ-08468','cnc',3,0,1,1,'Tablet','44444444-4444-4444-4444-444444444444','2026-12-23 09:21'), ('PROJ-08468','cnc',2,0,1,1,'Tablet','44444444-4444-4444-4444-444444444444','2026-12-23 09:21'),
 ('PROJ-08468','cnc',1,0,1,1,'Tablet','44444444-4444-4444-4444-444444444444','2026-12-23 09:21'), ('PROJ-08404','cnc',2,0,22,22,'Tablet','44444444-4444-4444-4444-444444444444','2026-12-23 15:53'),
 ('PROJ-08404','sanding',3,0,5,5,'Tablet','11111111-1111-1111-1111-111111111111','2026-12-22 10:00'), ('PROJ-08404','sanding',3,5,3,5,'Tablet','11111111-1111-1111-1111-111111111111','2026-12-22 10:31'),
 ('PROJ-08404','sanding',3,3,5,5,'Manager adjustment','22222222-2222-2222-2222-222222222222','2026-12-22 11:00'),
 ('PROJ-08601','full_custom',1,0,6,6,'Tablet','aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa','2026-12-22 13:00'),
 ('PROJ-08290','milling',1,0,2,2,'Tablet','44444444-4444-4444-4444-444444444444','2026-12-18 23:58');
insert into jobs (monday_item_id, project_id, name, is_active, phase) select -8000000 - row_number() over (), pid, 'Made-up <b>job</b> ' || right(pid, 3), false, 'Delivered' from (select distinct pid from ex) x;
insert into work_orders (job_id, version, is_current) select id, 1, project_id <> 'PROJ-08290' from jobs where project_id like 'PROJ-08%';
insert into sheets (work_order_id, sheet_number, qty, item_code) select distinct w.id, ex.sheet, ex.q, 'T-0' || ex.sheet from ex join jobs j on j.project_id = ex.pid join work_orders w on w.job_id = j.id;
insert into progress_events (sheet_id, department, qty_from, qty_to, actor, source, occurred_at) select s.id, ex.dep, ex.a, ex.b, ex.who, ex.src, ex.at at time zone 'America/Indiana/Indianapolis' from ex join jobs j on j.project_id = ex.pid join work_orders w on w.job_id = j.id join sheets s on s.work_order_id = w.id and s.sheet_number = ex.sheet order by ex.at;
insert into sheet_sends (job_id, sheet_id, sheet_number, from_dept, route, qty_sent, sent_by_name, sent_at) select j.id, s.id, 1, 'full_custom', 'finishing', 4, 'Eric B', timestamp '2026-12-22 14:02' at time zone 'America/Indiana/Indianapolis' from jobs j join work_orders w on w.job_id = j.id join sheets s on s.work_order_id = w.id where j.project_id = 'PROJ-08601';
insert into progress_events (sheet_id, department, qty_from, qty_to, actor, source, occurred_at) select (select s.id from sheets s join work_orders w on w.id = s.work_order_id join jobs j on j.id = w.job_id where j.project_id = 'PROJ-08546'), 'finishing', 0, 1, '11111111-1111-1111-1111-111111111111', 'Tablet', timestamptz '2026-11-02 07:00-05' + g * interval '10 minutes' from generate_series(1, 2300) g where false = (extract(hour from (timestamptz '2026-11-02 07:00-05' + g * interval '10 minutes') at time zone 'America/Indiana/Indianapolis') > 25);`;

(async () => {
  // ---- part 1
  const src = fs.readFileSync(path.join(OUT, "pace.html"), "utf8"), js = src.slice(src.indexOf("/* ---- core:"), src.indexOf("/* ---- end core")), C = new Function(js + "; return { movedDay, movedTime, movedSpan, movedWho, movedShop, movedMatch, movedJob, movedNote };")();
  eq("Days in words", [C.movedDay("2026-12-23"), C.movedDay("2026-12-23", "2026"), C.movedDay("2026-12-23", "2027"), C.movedDay("2026-11-01T00:05")], ["Wed Dec 23", "Wed Dec 23", "Wed Dec 23, 2026", "Sun Nov 1"]);
  eq("Times exact and rough", ["08:01", "08:03", "15:53", "12:00", "00:02", "23:58", "11:58"].map(t => C.movedTime("2026-12-23T" + t) + "/" + C.movedTime("2026-12-23T" + t, true)), ["8:01 am/8:00 am", "8:03 am/8:05 am", "3:53 pm/3:55 pm", "12:00 pm/12:00 pm", "12:02 am/12:00 am", "11:58 pm/11:55 pm", "11:58 am/12:00 pm"]);
  const L = (t) => ({ t });
  eq("First to last", [C.movedSpan([L("2026-12-23T15:53"), L("2026-12-23T08:06")], true), C.movedSpan([L("2026-12-23T09:21"), L("2026-12-23T09:19")], true), C.movedSpan([L("2026-12-22T08:06"), L("2026-12-23T15:53")], false), C.movedSpan([L("2026-12-22T08:06"), L("2026-12-22T15:53")], false)],
    ["8:05 am – 3:55 pm", "9:20 am", "Tue Dec 22, 8:05 am – Wed Dec 23, 3:55 pm", "Tue Dec 22, 8:05 am – 3:55 pm"]);
  const J = { jobs: { a: { project_id: "PROJ-00404", name: "Oak" }, b: { project_id: "PROJ-04040", name: "Elm 404" }, c: { project_id: "PROJ-00421-2", name: "Ash" }, d: { project_id: "PROJ-00421", name: "Ash" }, e: { project_id: null, name: "No number yet" } } };
  eq("Finding a job by number or name", ["404", "00404", "proj-404", "PROJ 00404", "421", "421-2", "404 ", "40", "elm", "yet", "", "9999"].map(q => C.movedMatch(J, q).join("")), ["a", "a", "a", "a", "dc", "c", "a", "ab", "b", "e", "", ""]);

  // ---- the pages
  await new Promise(r => server.listen(0, "127.0.0.1", r)); const base = `http://127.0.0.1:${server.address().port}/shop-floor/`;
  if (!OLDDB) await admin.query(SEED);
  const browser = await chromium.launch(), log = [];
  async function open(page, user, vp = { width: 1366, height: 900 }) {
    const ctx = await browser.newContext({ viewport: vp, serviceWorkers: "block" }), errs = [], client = makeClient(user);
    await ctx.exposeBinding("__sb", async (_, m) => { log.push(m.fn || m.t); if (m.kind === "rpc") return JSON.parse(JSON.stringify(await client.rpc(m.fn, m.args || {}))); let b = client.from(m.t); for (const [k, a] of m.calls) b = b[k](...a); return JSON.parse(JSON.stringify(await b)); });
    await ctx.route("**/*", r => { const u = r.request().url(); if (/supabase(\.min)?\.js/.test(u) && !u.includes("127.0.0.1")) return r.fulfill({ contentType: "application/javascript", body: FAKE({ id: user.id, email: user.email }) }); return u.includes("127.0.0.1") ? r.continue() : r.abort(); });
    const p = await ctx.newPage(); p.on("pageerror", e => errs.push(e.message)); await p.goto(base + page); return { p, errs, ctx };
  }
  const shot = async (p, n) => { if (SHOTS) await p.screenshot({ path: `${SHOTS}/${n}.png`, fullPage: true }); };
  const rows = (p) => p.evaluate(() => [...document.querySelectorAll("table.moved tbody tr")].map(r => [...r.cells].map(c => c.innerText.replace(/\s+/g, " ").trim()).join(" | ").replace(/ +/g, " ").trim()));
  const text = (p) => p.evaluate(() => document.querySelector("main").innerText), ready = (p) => p.waitForFunction(() => document.querySelector("#magain") && !/Getting the counts/.test(document.querySelector("main").innerText), null, { timeout: 20000 });
  const setDay = async (p, id, v) => { await p.fill("#" + id, v); await p.waitForTimeout(50); await ready(p); };

  if (OLDDB && (await admin.query("select to_regprocedure('public.check_what_moved()') is not null t")).rows[0].t) { console.log("SKIP the new page on the database before the file: it's live now (shown 29 Dec)"); await browser.close(); server.close(); process.exit(0); }
  if (OLDDB) {
    const { p, errs } = await open("pace.html", users.luke); await p.waitForSelector("table.pace", { timeout: 30000 }); ok("Old database: Pace as it was", true);
    await p.click('[data-tab="moved"]'); await p.waitForSelector(".banner"); ok("Old database: the tab says what to run", /what_moved\.sql/.test(await text(p)));
    await p.click('[data-tab="pace"]'); await p.waitForSelector("table.pace"); ok("Old database: and back to Pace", true); eq("Old database: no page errors", errs, []);
    const s = await open("status.html", users.mike); await s.p.waitForSelector(".find input", { timeout: 20000 }); await s.p.waitForTimeout(500); ok("Old database: Job status works, with no link", await s.p.isHidden("#moved")); eq("Old database: no errors there", s.errs, []);
  } else {
    const { p, errs } = await open("pace.html", users.luke); await p.waitForSelector("table.pace", { timeout: 30000 });
    eq("Two tabs and Setup", await p.evaluate(() => [...document.querySelectorAll("#tabs button")].map(b => b.textContent)), ["Pace", "What moved", "Setup"]);
    await p.click('[data-tab="moved"]'); await p.waitForSelector("table.moved"); await ready(p);
    eq("Opens on the last day with counts", [await p.inputValue("#mday"), /Wed Dec 23/.test(await text(p))], ["2026-12-23", true]);
    let r = await rows(p);
    eq("CNC's day: 35 on 7 jobs, a line a job, rough times, who", r, ["CNC 7 jobs | 35 | |", "PROJ-08290 Made-up <b>job</b> 290 | 2 | 8:00 am | Donnie E", "PROJ-08404 Made-up <b>job</b> 404 | 26 | 8:05 am – 3:55 pm | Donnie E", "PROJ-08430 Made-up <b>job</b> 430 | 1 | 9:20 am | Donnie E",
      "PROJ-08467 Made-up <b>job</b> 467 | 1 | 9:20 am | Donnie E", "PROJ-08468 Made-up <b>job</b> 468 | 3 | 9:20 am | Donnie E", "PROJ-08517 Made-up <b>job</b> 517 | 1 | 8:05 am | Donnie E", "PROJ-08546 Made-up <b>job</b> 546 | 1 | 8:05 am | Donnie E"]);
    let t = await text(p);
    ok("Both plain sentences are on the screen", t.includes("The time is when the count was entered, not when the work was done.") && t.includes("The name is the login that counted, not everyone who worked on it."));
    ok("The departments with nothing are named", /Nothing counted: Milling, Sanding, Finishing/.test(t)); await shot(p, "day");
    await p.click('tr[data-row*="cnc|counted"]:nth-of-type(3) .jb'); r = await rows(p);
    eq("Tap a job: its sheets, items, pieces and exact times", r.slice(2, 5), ["PROJ-08404 Made-up <b>job</b> 404 | 26 | 8:05 am – 3:55 pm | Donnie E", "Sheet 2 · T-02 | 22 (0 to 22 of 22) | 3:53 pm | Donnie E", "Sheet 3 · T-03 | 4 (1 to 5 of 5) | 8:06 am | Donnie E"]); await shot(p, "day_open");
    await p.click('tr[data-row*="cnc|counted"].open .jb'); eq("Tap again: closed", (await rows(p)).length, 8);
    await p.click('tr[data-row]:nth-of-type(2) .jb'); ok("A sheet from a work order that's been replaced says so", (await rows(p))[2].includes("work order v1, replaced since"));

    await p.click("#mprev"); await p.waitForFunction(() => document.querySelector("#mday").value === "2026-12-22"); await ready(p); r = await rows(p);
    eq("The day before: put back comes off, a manager's adjustment has its own part, sent is apart from counted", r, ["Sanding 1 job | 3 | |", "PROJ-08404 Made-up <b>job</b> 404 after some were taken back down | 3 | 10:00 am – 10:30 am | Mike B", "Sanding, manager adjustments 1 job | 2 | |", "PROJ-08404 Made-up <b>job</b> 404 | 2 | 11:00 am | Luke H",
      "Full Custom 1 job | 6 | |", "PROJ-08601 Made-up <b>job</b> 601 | 6 | 1:00 pm | Eric B", "Full Custom, sent on 1 job | 4 | |", "PROJ-08601 Made-up <b>job</b> 601 | 4 | 2:00 pm | Eric B"]);
    for (const n of [0, 1, 3]) await p.click(`.jb >> nth=${n}`); r = await rows(p);
    ok("In the detail: the pieces put back, the adjustment and where it was sent", r.some(x => x === "Sheet 3 · T-03 taken back down | −2 (5 to 3 of 5) | 10:31 am | Mike B") && r.some(x => /manager adjustment \| 2 \(3 to 5 of 5\)/.test(x)) && r.some(x => x === "Sheet 1 · T-01 sent straight to Finishing | 4 (0 to 4 of 6) | 2:02 pm | Eric B"), r.join(" // ")); await shot(p, "adjust");
    await p.click("#mprev"); await p.waitForFunction(() => document.querySelector("#mday").value === "2026-12-18"); await ready(p); ok("Days with nothing are stepped over; 11:58 at night is still that day", (await rows(p))[1].includes("11:55 pm"));
    await setDay(p, "mday", "2026-12-20"); ok("A day with nothing says so", /Nothing counted/.test(await text(p)) && !(await p.$("table.moved")) && !(await p.isDisabled("#mprev")));

    await p.click('[data-range="1"]'); await setDay(p, "mfrom", "2026-11-01"); await setDay(p, "mto", "2026-12-23"); r = await rows(p);
    const want = (await admin.query("select sum(qty_to - qty_from)::int n, count(*)::int c from progress_events where department = 'finishing' and source = 'Tablet'")).rows[0];
    ok(`A long range is all there (${want.c} counts in one department)`, want.c > 2000 && r.some(x => x.startsWith(`Finishing 1 job | ${want.n.toLocaleString("en-US")} |`)), r.filter(x => x.startsWith("Fin")).join());
    ok("Over a range each time says its day", r.some(x => x.includes("Tue Dec 22, 10:00 am – 10:30 am")), r.join(" // ").slice(0, 300));
    await p.fill("#mfrom", "2026-12-21"); await p.fill("#mto", "2026-12-22"); eq("Both ends changed quickly: both are kept", [await p.inputValue("#mfrom"), await p.inputValue("#mto")], ["2026-12-21", "2026-12-22"]); await p.waitForTimeout(100); await ready(p);
    ok("and it shows those days", !(await rows(p)).some(x => x.startsWith("CNC")) && (await rows(p)).some(x => x.startsWith("Sanding"))); await setDay(p, "mfrom", "2026-11-01"); await setDay(p, "mto", "2026-12-23");
    await p.click("#mq"); await p.keyboard.type("404"); r = await rows(p);
    eq("Find a number: every department and day in the range, a line each", r, ["PROJ-08404 Made-up <b>job</b> 404 | | |", "Tue Dec 22 · Sanding after some were taken back down | 3 | 10:00 am – 10:30 am | Mike B", "Tue Dec 22 · Sanding, manager adjustment | 2 | 11:00 am | Luke H", "Wed Dec 23 · CNC | 26 | 8:05 am – 3:55 pm | Donnie E"].map(x => x)); 
    ok("Typing keeps the box", await p.evaluate(() => document.activeElement.id === "mq" && document.activeElement.value === "404")); await shot(p, "find");
    await p.fill("#mq", "601"); r = await rows(p); eq("Full Custom's counted and sent are two lines", r.slice(1), ["Tue Dec 22 · Full Custom | 6 | 1:00 pm | Eric B", "Tue Dec 22 · Full Custom, sent on | 4 | 2:00 pm | Eric B"]);
    await p.click('[data-range="0"]'); await ready(p); await p.fill("#mq", "601"); ok("Not on this day: it says so, and offers the whole time", /No counts for “601”/.test(await text(p)) && await p.isVisible("#msince"));
    await p.click("#msince"); await ready(p); eq("Look since Oct 1 finds it", [(await rows(p)).length, await p.inputValue("#mfrom")], [3, "2026-10-01"]);
    await p.fill("#mq", ""); await p.click('[data-tab="pace"]'); await p.waitForSelector("table.pace"); await p.click('[data-tab="days"]'); await p.waitForSelector(".schrow"); ok("Pace and Setup are as they were", (await p.$$(".schrow")).length >= 7);
    ok("Nothing was written", !log.some(x => /^set_|save|insert/.test(x || "")), log.join()); eq("No page errors", errs, []);
    await p.click('[data-tab="moved"]'); await ready(p); await p.reload(); await p.waitForSelector("table.moved"); ok("It's the tab that opens next time", true);

    const ph = await open("pace.html#moved", users.luke, { width: 390, height: 844 }); await ph.p.waitForSelector("table.moved"); await ready(ph.p); await ph.p.click(".jb >> nth=1");
    ok("A phone: nothing runs off the side", await ph.p.evaluate(() => document.documentElement.scrollWidth <= innerWidth && [...document.querySelectorAll("table.moved td")].every(c => c.getBoundingClientRect().right <= innerWidth))); await shot(ph.p, "phone"); eq("No errors on a phone", ph.errs, []);

    // ---- part 3
    let s = await open("status.html", boss); await s.p.waitForSelector(".find input", { timeout: 20000 }); await s.p.waitForTimeout(600); ok("A look-up login that wasn't given it: no link", await s.p.isHidden("#moved")); await s.ctx.close();
    s = await open("pace.html#moved", boss); await s.p.waitForFunction(() => /For managers/.test(document.body.innerText)); ok("and no screen at its address", !(await s.p.$("table.moved"))); await s.ctx.close();
    await admin.query("select set_sees_moved('boss@example.com')");
    s = await open("status.html", boss); await s.p.waitForSelector("#moved:visible", { timeout: 20000 }); await shot(s.p, "status"); await s.p.click("#moved"); await s.p.waitForSelector("table.moved"); await ready(s.p);
    eq("Given it: the link on Job status opens this screen, and only this", await s.p.evaluate(() => [document.querySelector("h1").textContent, document.querySelector("#tabs").hidden, document.querySelector("header a.back").textContent.trim(), document.querySelector("header a.back").getAttribute("href")]), ["What moved", true, "Job status", "status.html"]);
    eq("with the same numbers", (await rows(s.p))[0], "CNC 7 jobs | 35 | |"); await shot(s.p, "boss"); eq("and no errors", s.errs, []); await s.ctx.close();
    s = await open("status.html", sales); await s.p.waitForSelector(".find input"); await s.p.waitForTimeout(600); ok("The other look-up login still sees no link", await s.p.isHidden("#moved")); await s.ctx.close();
    s = await open("pace.html#moved", users.donnie || users.mike); await s.p.waitForFunction(() => /For managers/.test(document.body.innerText)); ok("A supervisor still gets For managers", !(await s.p.$("table.moved"))); await s.ctx.close();
  }
  await browser.close(); server.close(); console.log(`${pass} PASS, ${fail} FAIL`); process.exit(fail ? 1 : 0);
})().catch(e => { console.log("CRASH", e); process.exit(1); });
