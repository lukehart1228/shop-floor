// 26 Dec, the new look (index.html, office.html, sf-look.js, sf-common): what it adds and the bugs it fixes, in Chromium through the
// login path. On the tablet: the number on a sheet opens a pad (too many is refused, a smaller number is allowed, Save writes it once);
// "All N ready are done" counts what the stage before has cleared, and Undo puts it back; a list that was being refreshed when a count
// was tapped can't put the old number back; Done on a routine task records it; Metal to paint's list is kept apart from Finishing's.
// A job is its PROJ number and then its name on every list and title, the number the heavier; its row has the delivery date. The dark
// menu is down the side on tablets and computers, on a sheet too, and along the bottom on phones. A sheet's drawing is at least as wide
// as before the new look on a 1280 tablet and up, and within 5% of it on a smaller one; the count, Feedback and All saved stay in reach.
// Two messages at once (Metal: It's done, then Send to Arrow) sit one above the other, never one behind the other (27 Dec).
// In the office: a note sent from Purchasing, Lumber or Project Handoff is accepted and listed under its page; a job's pieces are its
// sheets' quantities, not every department's added up; Schedule a delivery opens from Coming up.
//   PLAYWRIGHT_BROWSERS_PATH=/opt/pw-browsers TZ=America/Indiana/Indianapolis OUT=/tmp/allpages node test_new_look.js
const fs = require("fs"), http = require("http"), path = require("path");
const OUT = process.env.OUT || "/home/claude/sf/out", REPO = "/home/claude/sf/repo";
const { chromium } = require("/home/claude/.npm-global/lib/node_modules/playwright");
const { makeClient, users, admin } = require("./pgsupa");
let pass = 0, fail = 0;
const ok = (n, c, x = "") => { c ? pass++ : fail++; console.log(`${c ? "PASS" : "FAIL"}  ${n}${x !== "" && !c ? "  — " + x : ""}`); };
const one = async (q, p) => (await admin.query(q, p)).rows[0];
const until = async (fn, ms = 8000) => { const t0 = Date.now(); while (Date.now() - t0 < ms) { try { const v = await fn(); if (v) return v; } catch (e) {} await new Promise(r => setTimeout(r, 60)); } return false; };
if (!fs.existsSync(path.join(OUT, "sf-look.js"))) { console.log("SKIP  no sf-look.js here: the look isn't in this build"); console.log("0 PASS, 0 FAIL"); process.exit(0); }

const FAKE = (user) => `window.supabase = { createClient: () => {
  const call = (m) => window.__sb(m);
  const builder = (t) => { const calls = []; const p = new Proxy({}, { get(_, k) {
      if (k === "then") return (res, rej) => call({ kind: "from", t, calls }).then(res, rej);
      if (typeof k === "symbol") return undefined;
      return (...a) => { calls.push([k, a]); return p; }; } }); return p; };
  let session = { user: ${JSON.stringify(user)} };
  return { auth: { getSession: async () => ({ data: { session } }), getUser: async () => ({ data: { user: session && session.user } }), signOut: async () => { session = null; return {}; },
                   onAuthStateChange: () => ({ data: { subscription: { unsubscribe() {} } } }) },
    from: builder, rpc: (fn, args) => { const p = call({ kind: "rpc", fn, args }); p.single = () => p; return p; },
    storage: { from: () => ({ download: async () => ({ data: null, error: { message: "not in this test" } }), createSignedUrl: async () => ({ data: null, error: { message: "not in this test" } }), createSignedUrls: async () => ({ data: [], error: null }) }) } };
} };`;

(async () => {
  const server = http.createServer((req, res) => {
    let p = decodeURIComponent(req.url.split("?")[0]).replace(/^\/shop-floor/, ""); if (p === "" || p === "/") p = "/index.html";
    const file = [path.join(OUT, p), path.join(REPO, p)].find(f => fs.existsSync(f) && fs.statSync(f).isFile());
    if (!file) { res.writeHead(404); return res.end(); }
    let body = fs.readFileSync(file); if (file.endsWith(".html")) body = Buffer.from(body.toString().replace(/ integrity="[^"]+"/g, ""));
    res.writeHead(200, { "Content-Type": ({ ".js": "application/javascript", ".html": "text/html", ".css": "text/css", ".woff2": "font/woff2" })[path.extname(file)] || "application/octet-stream" }); res.end(body);
  });
  await new Promise(r => server.listen(0, "127.0.0.1", r));
  const base = `http://127.0.0.1:${server.address().port}/shop-floor`, browser = await chromium.launch();
  async function open(who, page, size) {
    const client = makeClient(users[who]), st = { slow: null, calls: [] };
    const ctx = await browser.newContext({ viewport: size || { width: 1280, height: 800 }, serviceWorkers: "block", timezoneId: "America/Indiana/Indianapolis" });
    await ctx.addInitScript(() => { try { if (!localStorage.getItem("sfo_pin")) localStorage.setItem("sfo_pin", JSON.stringify({ none: true })); } catch (e) {} });
    await ctx.exposeBinding("__sb", async (_, m) => {
      st.calls.push(m.kind === "rpc" ? "rpc:" + m.fn : m.t);
      let r;
      if (m.kind === "rpc") r = JSON.parse(JSON.stringify(await client.rpc(m.fn, m.args || {})));
      else { let b = client.from(m.t); for (const [k, a] of m.calls) b = b[k](...a); r = JSON.parse(JSON.stringify(await b)); }
      if (st.slow && m.t === st.slow.table) { st.slow.held = true; await st.slow.go; }      // an answer that was on its way when something else happened
      return r;
    });
    await ctx.route(/cdn\.jsdelivr\.net|cdnjs|unpkg|fonts\./, r => /supabase-js/.test(r.request().url()) ? r.fulfill({ body: FAKE(users[who]), contentType: "application/javascript", headers: { "Access-Control-Allow-Origin": "*" } }) : r.abort());
    const p = await ctx.newPage(); st.errs = []; p.on("pageerror", e => st.errs.push(e.message)); p.on("dialog", d => d.accept()); if (require("./pgsupa").yesOnPage) await require("./pgsupa").yesOnPage(p);
    await p.goto(`${base}/${page}`); return { p, st, ctx, client };
  }

  // a sheet Sanding hasn't started, made nine pieces; CNC has cleared all but two
  const sh = await one(`select sp.id, sp.qty_required q, s.id sheet, s.sheet_number, j.project_id, j.id job from sheet_progress sp join sheets s on s.id = sp.sheet_id join work_orders w on w.id = s.work_order_id and w.is_current
    join jobs j on j.id = w.job_id where sp.department = 'sanding' and sp.qty_required >= 4 and j.is_active and not j.is_test and exists (select 1 from sheet_progress c where c.sheet_id = s.id and c.department = 'cnc') order by j.project_id, s.sheet_number limit 1`);
  sh.q = 9; await admin.query("update sheets set qty = 9 where id = $1", [sh.sheet]); await admin.query("update sheet_progress set qty_required = 9 where sheet_id = $1", [sh.sheet]);      // enough of them to type a number
  await admin.query("update sheet_progress set qty_done = 0, state = 'not_started' where id = $1", [sh.id]);
  await admin.query("update sheet_progress set qty_done = qty_required, state = 'complete' where sheet_id = $1 and department = 'milling'", [sh.sheet]);
  await admin.query("update sheet_progress set qty_done = qty_required - 2, state = 'in_progress' where sheet_id = $1 and department = 'cnc'", [sh.sheet]);
  const done = async () => (await one("select qty_done from sheet_progress where id = $1", [sh.id])).qty_done;
  const R = sh.q - 2;
  await admin.query("update routine_tasks set active = false where department = 'sanding'").catch(() => {});
  await admin.query(`insert into routine_tasks (name, department, schedule_type, weekday, week_interval, start_date, created_by_name) values ('Blow out the collector (new look)', 'sanding', 'weekly', least(4, greatest(1, extract(isodow from local_today())::int)), 1, local_today() - 7, 'Luke H')`);

  // the shop talks in project numbers: wherever a job is named its number comes first and is the heavier of the two (Luke, 26 Dec)
  const numbersLead = (p) => p.evaluate(() => { const see = (e) => { const r = e.getBoundingClientRect(); return r.width > 0 && r.height > 0; }, css = (e) => { const c = getComputedStyle(e); return [Number(c.fontWeight), parseFloat(c.fontSize)]; };
    const names = [...document.querySelectorAll(".jname")].filter(e => see(e) && e.textContent.trim()), bad = [];
    for (const n of names) { const host = n.closest(".nrow, tr, summary, .qrow, h1, .li, .job, .head, .card") || n.parentElement, num = [...host.querySelectorAll(".pid, .back")].find(e => see(e) && /[A-Z]-?\d{3,}|no PROJ number/.test(e.textContent)), who = n.textContent.trim().slice(0, 30);
      if (!num) { bad.push(who + ": no number with it"); continue; }
      if (!(num.compareDocumentPosition(n) & Node.DOCUMENT_POSITION_FOLLOWING)) bad.push(who + ": the name comes first");
      const a = css(num), b = css(n); if (!(a[0] > b[0]) || a[1] < b[1]) bad.push(`${who}: number ${a[1]}px/${a[0]}, name ${b[1]}px/${b[0]}`); }
    return { n: names.length, bad: [...new Set(bad)].slice(0, 5) }; });
  const lead = async (p, where) => { const r = await numbersLead(p); ok(`${where}: every job is its PROJ number, then its name (${r.n})`, r.n > 0 && !r.bad.length, JSON.stringify(r)); };

  // ---- the tablet
  {
    const { p, st, ctx } = await open("mike", "index.html");
    const text = () => p.evaluate(() => document.getElementById("app").innerText.replace(/\s+/g, " "));
    const tap = (sel) => p.click(sel, { timeout: 8000 });
    await p.waitForSelector("button.qrow"); await until(async () => /Sanding/.test(await text()));
    if (!(await p.$(`[data-dept="sanding"][aria-current="true"]`))) await tap(`[data-dept="sanding"]`);
    await until(async () => (await p.$$("button.qrow")).length); await p.waitForTimeout(400);
    const all = await p.$('[data-jobfilter="all"],[data-qmode="all"]'); if (all) await all.click();
    await p.waitForTimeout(200); await lead(p, "The tablet's job list");
    const del = await one("select to_char(delivery_date, 'Mon FMDD') d from jobs where id = $1", [sh.job]);
    ok("…and the row has the delivery date under them", (await p.locator("button.qrow", { hasText: sh.project_id }).first().innerText()).replace(/\s+/g, " ").includes(`Delivery ${del.d}`), await p.locator("button.qrow", { hasText: sh.project_id }).first().innerText());
    await p.locator("button.qrow", { hasText: sh.project_id }).first().click();
    await p.waitForSelector("button.sheet"); await lead(p, "A job's page on the tablet");
    await p.locator("button.sheet", { has: p.locator(".no", { hasText: new RegExp(`^${sh.sheet_number}$`) }) }).first().click();
    ok("A sheet with some ready offers them first: All N ready are done, then the whole sheet", !!(await until(async () => (await p.$(`[data-ready="${R}"]`)) && (await p.$(`[data-all="${sh.q}"]`)))), (await text()).slice(0, 300));
    await tap(`[data-ready="${R}"]`);
    ok("…it counts what CNC has cleared", await until(async () => await done() === R), String(await done()));
    ok("…and offers Undo", !!(await until(async () => p.$("[data-undo]"))));
    await tap("[data-undo]");
    ok("…which puts the old number back", await until(async () => await done() === 0), String(await done()));

    await tap("[data-pad]");
    ok("Tapping the number opens the pad, saying which sheet", /Sheet \d+: how many are done\?/.test(await p.innerText(".padbox")));
    for (const c of String(sh.q + 1)) await tap(`[data-padkey="${c}"]`);
    ok("Too many: it says how many are on the sheet and Save is off", /Only \d+ on this sheet/.test(await p.innerText(".padbox")) && await p.$eval('[data-padkey="save"]', b => b.disabled));
    for (const c of String(sh.q + 1)) await tap('[data-padkey="back"]');
    await tap('[data-padkey="3"]'); const calls = st.calls.filter(c => c === "rpc:set_count").length;
    await tap('[data-padkey="save"]');
    ok("3 and Save writes 3, once, as the number itself", await until(async () => await done() === 3) && st.calls.filter(c => c === "rpc:set_count").length === calls + 1);
    ok("…and the pad is gone", !(await p.$(".padbox")));
    await tap("[data-pad]"); await p.keyboard.press("2"); await p.keyboard.press("Enter");
    ok("A keyboard types into it too, and a smaller number is allowed", await until(async () => await done() === 2), String(await done()));
    await tap("[data-pad]"); await tap('[data-padkey="cancel"]'); ok("Cancel changes nothing", await done() === 2 && !(await p.$(".padbox")));

    // the list was being refreshed on slow Wi-Fi when the count was tapped: its answer is older than the tap
    let go; st.slow = { table: "v_finish_by", go: new Promise(r => { go = r; }), held: false };
    await p.evaluate(() => document.dispatchEvent(new Event("visibilitychange")));
    const held = await until(() => st.slow.held, 6000);
    if (!held) ok("A refresh was on its way", false, "none started");
    await tap('[data-step="1"]'); await until(async () => await done() === 3);
    st.slow = null; go(); await p.waitForTimeout(900);
    const shown = await p.$eval("[data-pad]", b => b.textContent.trim());
    ok("An older list landing after a tap doesn't put the old number back", shown === "3" && await done() === 3, `shows ${shown}, saved ${await done()}`);

    await p.click('.back, [data-back]'); await p.waitForTimeout(200); if (await p.$('[data-back="queue"]')) await tap('[data-back="queue"]');
    await tap('[data-tab="tasks"]'); await p.waitForTimeout(300);
    const t = await one("select id from routine_tasks where name = 'Blow out the collector (new look)'");
    ok("The routine task due today has a Done button", !!(await until(async () => p.$(`[data-taskdone="${t.id}"]`))), (await text()).slice(0, 300));
    await tap(`[data-taskdone="${t.id}"]`).catch(() => {});
    ok("…and Done records it (it did nothing before)", await until(async () => (await one("select count(*)::int n from routine_task_logs where task_id = $1", [t.id])).n === 1));

    if (await p.$('[data-dept="finishing"]')) {
      await tap('[data-tab="work"]'); await tap('[data-dept="finishing"]'); await p.waitForTimeout(900);
      const key = await p.evaluate(() => Object.keys(localStorage).find(k => /rows_finishing/.test(k)) || "");
      const before = await p.evaluate(k => (JSON.parse(localStorage.getItem(k)) || { rows: [] }).rows.map(r => r.progress_id).sort().join(), key);
      const paint = await p.$('[data-tab="paint"]');
      if (paint) { await paint.click(); await p.waitForTimeout(1200); }
      const after = await p.evaluate(k => (JSON.parse(localStorage.getItem(k)) || { rows: [] }).rows.map(r => r.progress_id).sort().join(), key);
      ok("Opening Metal to paint leaves Finishing's saved list as it was (no signal then shows the right jobs)", key && before.length > 0 && before === after, `${key} ${before.length} ${after.length}`);
    }
    ok("No page errors on the tablet", !st.errs.length, st.errs.join(" | ")); await ctx.close();
  }

  // ---- the menu down the side on every tablet and computer, a sheet's drawing with the room beside it, and what the crew needs in reach
  const NAVY = "rgb(24, 29, 46)";
  const menuAt = (p, sel) => p.evaluate((sel) => { const e = document.querySelector(sel), b = e && e.getBoundingClientRect(); return b && b.width ? { left: Math.round(b.left), top: Math.round(b.top), w: Math.round(b.width), bottom: Math.round(b.bottom), color: getComputedStyle(e).backgroundColor, W: innerWidth, H: innerHeight } : null; }, sel);
  const downTheSide = (m) => !!m && m.left === 0 && m.top === 0 && m.bottom === m.H && m.w < 220 && m.color === NAVY, alongTheBottom = (m) => !!m && m.left === 0 && m.w === m.W && m.bottom === m.H && m.top > m.H - 90 && m.color === NAVY;
  for (const [w, h, was, least] of [[1280, 800, 1070, 1070], [1920, 960, 1070, 1070], [1024, 768, 994, 945], [800, 1280, 770, 732]]) {
    const { p, ctx } = await open("mike", "index.html", { width: w, height: h });
    await p.waitForSelector("button.qrow"); const m1 = await menuAt(p, ".rail"), all = await p.$('[data-qmode="all"]'); if (all) await all.click();
    await p.locator("button.qrow", { hasText: sh.project_id }).first().click();
    await p.locator("button.sheet", { has: p.locator(".no", { hasText: new RegExp(`^${sh.sheet_number}$`) }) }).first().click();
    await p.waitForSelector(".page"); await p.waitForTimeout(400);
    await p.evaluate(() => { document.querySelector(".page").style.minHeight = "1500px"; });      // as tall as a real page: there is something to scroll
    const at = () => p.evaluate(() => { const r = (s) => { const e = document.querySelector(s), b = e && e.getBoundingClientRect(); return b && b.width && b.height ? { w: Math.round(b.width), top: Math.round(b.top), bottom: Math.round(b.bottom) } : null; };
      return { page: r(".page"), rail: r(".rail"), bar: r(".cbar"), back: r(".head .back"), plus: r('[data-step="1"]'), all: r("[data-all]"), fb: r(".rail [data-feedback]"), saved: r(".saved"), rsaved: r(".rail .sync"), report: r("[data-report]"), over: document.documentElement.scrollWidth > innerWidth, h: innerHeight }; });
    const a = await at(); await p.evaluate(() => scrollTo(0, 500)); await p.waitForTimeout(150); const b = await at();
    const m2 = await menuAt(p, ".rail");
    ok(`${w} by ${h}: the dark menu is down the left, on the list and on a sheet`, downTheSide(m1) && downTheSide(m2), JSON.stringify([m1, m2]));
    ok(`${w} by ${h}: a sheet's drawing is ${least === was ? "at least as wide as" : "within 5% of"} before the new look (${a.page.w}, was ${was}), and nothing hangs off the side`, a.page.w >= least && !a.over, JSON.stringify(a));
    ok(`${w} by ${h}: the count's bar is along the bottom, and stays there with the way back in sight while the drawing scrolls`, [a, b].every(x => x.bar && x.bar.bottom === x.h && x.plus && x.all && x.back && x.back.top >= 0) && b.page.top < a.page.top, JSON.stringify([a.bar, b.bar, b.back]));
    ok(`${w} by ${h}: Report, Feedback and All saved can be reached from the sheet`, !!a.report && !!a.fb && !!(a.saved || a.rsaved) && !(a.saved && a.rsaved), JSON.stringify(a));
    await ctx.close();
  }
  {
    const { p, ctx } = await open("mike", "index.html", { width: 390, height: 844 });
    await p.waitForSelector("button.qrow"); const m1 = await menuAt(p, ".rail .subtabs"); await p.locator("button.qrow").first().click(); await p.locator("button.sheet").first().click(); await p.waitForSelector(".page"); const m2 = await menuAt(p, ".rail .subtabs");
    ok("On a phone the same dark menu is along the bottom, on the list and on a sheet", alongTheBottom(m1) && alongTheBottom(m2), JSON.stringify([m1, m2])); await ctx.close();
    const o = await open("luke", "office.html", { width: 390, height: 844 }); await o.p.waitForSelector(".bottombar"); const m3 = await menuAt(o.p, ".bottombar"), side = await menuAt(o.p, ".leftmenu");
    const wide = []; for (const [w, h] of [[800, 1280], [1366, 768]]) { await o.p.setViewportSize({ width: w, height: h }); await o.p.waitForTimeout(200); wide.push([await menuAt(o.p, ".leftmenu"), await menuAt(o.p, ".bottombar")]); }
    ok("The office too: along the bottom on a phone, down the side on a tablet and a computer, never both", alongTheBottom(m3) && !side && wide.every(([s, b]) => downTheSide(s) && !b), JSON.stringify([m3, side, wide])); await o.ctx.close();
  }

  // two messages at once: a sheet marked done (Undo's, 8 seconds), then sent on straight away. The second was drawn behind the first.
  const twoSheets = (await admin.query(`select sp.id, s.sheet_number, sp.qty_required q, j.project_id from sheet_progress sp join sheets s on s.id = sp.sheet_id join work_orders w on w.id = s.work_order_id and w.is_current
    join jobs j on j.id = w.job_id where sp.department = 'metal' and sp.qty_done = 0 and j.is_active and not j.is_test and j.handed_off and j.monday_item_id is not null order by j.project_id, s.sheet_number limit 2`)).rows;
  for (const [i, [w, h]] of [[1280, 800], [390, 844]].entries()) {
    const x = twoSheets[i]; if (!x) { ok(`${w} wide: a Metal sheet to finish and send`, false, "none in the seed"); continue; }
    const { p, ctx } = await open("willie", "index.html", { width: w, height: h });
    await p.waitForSelector("[data-dept]"); const m = await p.$('[data-dept="metal"]'); if (m && (await m.getAttribute("aria-current")) !== "true") await m.click();
    await p.waitForSelector("button.qrow"); const all = await p.$('[data-qmode="all"]'); if (all) await all.click();
    await p.locator("button.qrow", { hasText: x.project_id }).first().click();
    await p.locator("button.sheet", { has: p.locator(".no", { hasText: new RegExp(`^${x.sheet_number}$`) }) }).first().click();
    await p.click("[data-all]"); await p.waitForSelector("[data-undo]"); await p.locator("button", { hasText: "Send to Arrow" }).first().click();
    const r = await until(() => p.evaluate(() => { const b = [...document.querySelectorAll(".toast")].map(e => e.getBoundingClientRect()); return b.length === 2 && { a: [Math.round(b[0].top), Math.round(b[0].bottom)], b: [Math.round(b[1].top), Math.round(b[1].bottom)] }; }), 3000);
    ok(`${w} wide: marked done and sent on, its two messages are both in full view`, r && (r.a[1] <= r.b[0] || r.b[1] <= r.a[0]) && Math.min(r.a[0], r.b[0]) > 0, JSON.stringify(r)); await ctx.close();
  }

  // ---- the office
  {
    await admin.query("insert into lab_users (user_id) values ($1) on conflict do nothing", [users.luke.id]);      // Project Handoff is only his
    const { p, st, ctx } = await open("luke", "office.html", { width: 1440, height: 900 });
    await p.waitForSelector(".leftmenu"); await p.waitForTimeout(600);
    for (const [key, label] of [["purchasing", "Purchasing"], ["drop", "Project Handoff"]]) {
      const b = await p.$(`.leftmenu [data-section="${key}"]`); if (!b) { ok(`${label} is in the menu`, false); continue; }
      await b.click(); await p.waitForTimeout(1500); await p.click(".leftmenu [data-sffb]");
      await p.fill(".sf-fb-box textarea", `From ${label} (new look)`); await p.click("[data-sffbsend]");
      const row = await until(async () => one("select page, screen from feedback where body = $1", [`From ${label} (new look)`]), 5000);
      ok(`A note sent from ${label} is accepted, with the page named (it was refused)`, row && row.screen.indexOf(label) === 0, row ? JSON.stringify(row) : await p.innerText(".sf-fb-box"));
      await p.waitForTimeout(200); const x = await p.$(".sf-fb-box [data-sffbx]"); if (x) await x.click();
    }
    await p.click('.leftmenu [data-tab="feedback"]'); await p.waitForTimeout(1200);
    const seg = await p.$$eval("[data-fbkpage]", bs => bs.map(b => b.textContent.trim()));
    ok("…and the Feedback list has both pages to filter by", seg.includes("Purchasing") && seg.includes("Project Handoff"), seg.join(", "));
    await p.click('[data-fbkpage="purchasing"]'); await p.waitForTimeout(200);
    const t = await p.innerText("main"); ok("…Purchasing shows only its own", /From Purchasing \(new look\)/.test(t) && !/From Project Handoff/.test(t));

    await p.click('.leftmenu [data-tab="tasks"]'); await p.waitForSelector("#soon .jname, .needs .jname, .jt .jname"); await p.waitForTimeout(500); await lead(p, "Operations");
    const pcs = await one("select sum(s.qty)::int n, count(*)::int k from sheets s join work_orders w on w.id = s.work_order_id and w.is_current where w.job_id = $1", [sh.job]);
    await p.click('.leftmenu [data-tab="jobs"]'); await p.waitForSelector("tr[data-openjob]"); await p.waitForTimeout(400); await lead(p, "The office's Jobs");
    await p.evaluate(pid => [...document.querySelectorAll("tr[data-openjob]")].find(r => r.textContent.includes(pid)).click(), sh.project_id);
    ok("A job's page says its pieces once, not once for each department", await until(async () => new RegExp(`${pcs.k} sheets · ${pcs.n} pieces`).test((await p.innerText("main")).replace(/\s+/g, " "))), (await p.innerText("main")).replace(/\s+/g, " ").slice(0, 300) + ` want ${pcs.n}`);

    await lead(p, "A job's page in the office");
    const del = await p.$('.leftmenu [data-section="deliveries"]');
    if (del) {
      await del.click(); const f = await until(async () => p.frames().find(fr => /delivery\.html/.test(fr.url())), 6000); await p.waitForTimeout(1500);
      ok("Deliveries opens on what's coming up, with Schedule a delivery one tap away", !!(await until(async () => f.$("#headDo button"))) && !(await f.$("[data-schedule]")));
      await f.click("#headDo button"); ok("…which opens the form", !!(await until(async () => f.$("[data-schedule]"))));
    }
    ok("No page errors in the office", !st.errs.length, st.errs.join(" | ")); await ctx.close();
  }
  await browser.close(); server.close();
  console.log(`${pass} PASS, ${fail} FAIL`); process.exit(0);
})().catch(e => { console.log("FAIL  the test stopped: " + e.message.split("\n")[0] + " " + ((e.stack || "").split("\n").find(l => /test_new_look/.test(l)) || "")); console.log(`${pass} PASS, ${fail + 1} FAIL`); process.exit(0); });
