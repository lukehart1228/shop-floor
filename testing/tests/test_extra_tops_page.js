// 13 Dec: extra tops on the lumber page (lumber.html 2026-12-13.2, lumber pulls build 3), in real Chromium through the real test
// database, as a manager (Luke), the Lumber login (made by set_lumber_login()) and a floor supervisor. What each sees and what lands:
//   the managers' Extra tops tab (only for managers): Log a top (why from one list, the sheet it came from, wood, usable width and
//   length, the thickness it cleans up to) → the next S- number and "Write S-001 on the underside. Then put it on the extra-tops rack.";
//   Other needs a few words; On the rack, with the first waiting table each top fits; Thrown out; the count (reclaimed first, then
//   logged, reused, thrown out or lost, on the rack); the record with Entered by mistake.
//   The lumber page: the list flags a sheet an extra top may fit; Use first above the cut list (Use it, Won't work, Not there);
//   Use it asks who's pulling, takes the top off the lumber to pull, records a pull line of its own, and Undo puts it back;
//   Won't work skips that top for that table only; Not there takes it off the rack; Today lists them with Entered by mistake;
//   no signal: Use it waits on the tablet and sends when it's back. A floor supervisor gets nothing; the Lumber login has no tab.
//   PLAYWRIGHT_BROWSERS_PATH=/opt/pw-browsers TZ=America/Indiana/Indianapolis OUT=/tmp/allpages node test_extra_tops_page.js
const fs = require("fs"), http = require("http"), path = require("path");
const OUT = process.env.OUT || "/home/claude/sf/out", REPO = "/home/claude/sf/repo";
let pass = 0, fail = 0;
const ok = (n, c, x = "") => { c ? pass++ : fail++; console.log(`${c ? "PASS" : "FAIL"}  ${n}${x ? "  — " + x : ""}`); };

(async () => {
  const { chromium } = require("/home/claude/.npm-global/lib/node_modules/playwright");
  const pg = require("./pgsupa"), { makeClient, users, admin } = pg;
  const html = fs.readFileSync(path.join(OUT, "lumber.html"), "utf8");
  const ver = (html.match(/const PAGE_VERSION = "([^"]+)"/) || [])[1];
  ok("lumber.html carries a version at or after 2026-12-13.2 (build 3)", /^\d{4}-\d\d-\d\d\.\d+$/.test(ver || "") && ver >= "2026-12-13.2", ver);
  const LUM = { id: "1b1b1b1b-0000-4000-8000-000000000011", email: "lumber@example.com" };

  const FAKE = (user) => `window.supabase = { createClient: () => {
    const call = (m) => window.__sb(m);
    const builder = (t) => { const calls = []; const p = new Proxy({}, { get(_, k) {
        if (k === "then") return (res, rej) => call({ kind: "from", t, calls }).then(res, rej);
        if (typeof k === "symbol") return undefined;
        return (...a) => { calls.push([k, a]); return p; }; } }); return p; };
    let session = { user: ${JSON.stringify(user)} };
    return { auth: { getSession: async () => ({ data: { session } }), signOut: async () => { session = null; return {}; }, onAuthStateChange: () => ({ data: { subscription: { unsubscribe() {} } } }),
                     signInWithPassword: async () => ({ data: null, error: { message: "not here" } }) },
      from: builder, rpc: (fn, args) => ({ then: (res, rej) => call({ kind: "rpc", fn, args }).then(res, rej) }),
      storage: { from: () => ({ download: async () => ({ data: null, error: { message: "not in this test" } }) }) } };
  } };`;
  const server = http.createServer((req, res) => {
    let p = req.url.split("?")[0].replace(/^\/shop-floor/, ""); if (p === "/" || p === "") p = "/lumber.html";
    const file = [path.join(OUT, p), path.join(REPO, p)].find(f => fs.existsSync(f) && fs.statSync(f).isFile());
    if (!file) { res.writeHead(404); return res.end(); }
    let body = fs.readFileSync(file);
    if (file.endsWith(".html")) body = Buffer.from(body.toString().replace(/(supabase\.js") integrity="[^"]+"/, "$1"));
    res.writeHead(200, { "Content-Type": file.endsWith(".js") ? "application/javascript" : file.endsWith(".html") ? "text/html" : "text/css" });
    res.end(body);
  });
  async function session(browser, user, opts = {}) {
    const client = makeClient(user);
    const ctx = await browser.newContext({ viewport: opts.viewport || { width: 1280, height: 800 }, serviceWorkers: "block", hasTouch: !!opts.touch });
    await ctx.exposeBinding("__sb", async (_, m) => {
      if (m.kind === "rpc") return JSON.parse(JSON.stringify(await client.rpc(m.fn, m.args || {})));
      let b = client.from(m.t); for (const [k, a] of m.calls) b = b[k](...a);
      return JSON.parse(JSON.stringify(await b));
    });
    await ctx.route(/fonts\.(googleapis|gstatic)/, r => r.abort());
    await ctx.route(/cdn\.jsdelivr\.net|cdnjs/, r => r.abort());
    await ctx.route(/supabase-js@/, r => r.fulfill({ body: FAKE(user), contentType: "application/javascript", headers: { "Access-Control-Allow-Origin": "*" } }));
    const p = await ctx.newPage(); const errs = [];
    p.on("pageerror", e => errs.push(e.message));
    p.on("console", m => { if (m.type() === "error" && !/Failed to load resource/.test(m.text())) errs.push(m.text()); });
    p.on("dialog", d => d.accept()); if (require("./pgsupa").yesOnPage) await require("./pgsupa").yesOnPage(p);
    return { ctx, p, errs, client };
  }
  const q = async (s, a) => (await admin.query(s, a)).rows;
  const one = async (s, a) => (await q(s, a))[0] || {};
  const rpcAs = async (who, fn, args) => { const r = await makeClient(who).rpc(fn, args); if (r.error) throw new Error(`${fn}: ${r.error.message}`); return r.data; };
  const text = (p) => p.textContent("#app").then(t => t.replace(/\s+/g, " "));
  const settle = (p, ms = 500) => p.waitForTimeout(ms);
  const until = async (fn, ms = 10000) => { const t0 = Date.now(); let v; while (Date.now() - t0 < ms) { v = await fn(); if (v) return v; await new Promise(r => setTimeout(r, 200)); } return v; };
  const shot = async (p, name) => { if (process.env.SHOTS) await p.screenshot({ path: `${process.env.SHOTS}/${name}.png`, fullPage: true }); };
  const noSideways = (p) => p.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth + 1);
  const confirm = async (p) => { await p.waitForSelector('[data-act="mdl-yes"]', { timeout: 5000 }); await p.click('[data-act="mdl-yes"]'); };

  try {
    await new Promise(r => server.listen(0, "127.0.0.1", r));
    const base = `http://127.0.0.1:${server.address().port}/shop-floor`;
    const browser = await chromium.launch();

    // ---- the floor: the Lumber login, a name, three sheets ----
    await q("insert into auth.users (id, email) values ($1, $2) on conflict do nothing", [LUM.id, LUM.email]);
    await q("select set_lumber_login($1)", [LUM.email]);
    await rpcAs(users.luke, "lumber_puller_save", { p_id: null, p_name: "Sam", p_active: true });
    await q("update lumber_switches set is_on = true");
    const mkJob = async (proj, days) => (await one(`insert into jobs (monday_item_id, project_id, name, is_active, phase, delivery_date, handed_off)
      values ($1, $2, $3, true, 'In Production', local_today() + $4::int, true) returning id`, [-870000 - Number(proj.slice(-2)), proj, "Extra tops " + proj, days])).id;
    const mkSheet = async (job, n, code, sp, shape, w, l, t, qty) => {
      const [{ id: wo }] = await q("select id from work_orders where job_id = $1 and is_current", [job]).then(r => r.length ? r : q("insert into work_orders (job_id) values ($1) returning id", [job]));
      const { id } = await one(`insert into sheets (work_order_id, sheet_number, qty, item_code, species, shape, width, length, thickness, png_path, pdf_uploaded_at)
        values ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, now()) returning id`, [wo, n, qty, code, sp, shape, w, l, t, `${code}/page-${n}.png`]);
      await q("insert into sheet_progress (sheet_id, department, qty_required, qty_done) values ($1, 'milling', $2, 0)", [id, qty]);
      return id;
    };
    const J1 = await mkJob("PROJ-08711", 40), J2 = await mkJob("PROJ-08712", 45);
    await mkSheet(J1, 1, "TT-3072-MP", "Maple", "Rectangle", '30"', '72"', '1.25"', 2);
    await mkSheet(J1, 2, "RT-18-MP", "Maple", "Round", '18"', '18"', '1"', 4);
    await mkSheet(J2, 1, "TT-3060-AS", "Ash", "Rectangle", '30"', '60"', '1.25"', 1);
    const MAPLE = (await one("select id from inv_items where list_key = 'lumber' and name = 'Maple 6/4'")).id;
    const onHandAll = async () => Number((await one("select coalesce(sum(board_feet), 0) as b from v_lumber_on_hand where item_id = $1", [MAPLE])).b);

    // ---- a manager logs two tops on the Extra tops tab ----
    let s = await session(browser, users.luke), p = s.p;
    await p.goto(`${base}/lumber.html`); await p.waitForSelector("#sheetList", { timeout: 15000 }); await settle(p);
    ok("A manager sees the Extra tops tab", await p.isVisible("#tabExtras"));
    await p.click('[data-tab="extras"]'); await p.waitForSelector("#exForm", { timeout: 8000 }); await settle(p);
    let t = await text(p);
    ok("The tab: On the rack (none yet), Log a top, the count", /On the rack/.test(t) && /No extra tops on the rack/.test(t) && /Log a top/.test(t) && /so far/.test(t) && /Logged by Luke/.test(t), t.slice(0, 300));
    await p.click('[data-act="ex-log"]'); await settle(p, 300);
    ok("Give it a number with nothing filled asks why first, and saves nothing", /Pick why it's on the rack/.test(await text(p)) && (await one("select count(*)::int as n from lumber_extra_tops")).n === 0);
    await p.selectOption('[data-exf="why"]', "glue_line"); await settle(p, 200);
    const sheetOpt = await p.$$eval('[data-exf="sheet"] option', os => os.map(o => ({ v: o.value, t: o.textContent })));
    const from = sheetOpt.find(o => /PROJ-08711 · TT-3072-MP/.test(o.t));
    ok("From lists the sheets in production by job and item code (and Not on this list)", !!from && sheetOpt[0].t === "Not on this list", sheetOpt.slice(0, 4).map(o => o.t).join(" | "));
    await p.selectOption('[data-exf="sheet"]', from.v); await settle(p, 300);
    ok("Picking the sheet fills in its wood and thickness as a start", (await p.$eval('[data-exf="sp"]', e => e.value)) === "Maple" && (await p.$eval('[data-exf="th"]', e => e.value)) === "1.25");
    await p.fill('[data-exf="w"]', "30"); await p.fill('[data-exf="l"]', "73");
    await p.click('[data-act="ex-log"]');
    await p.waitForSelector("#exLabel", { timeout: 8000 }); await settle(p);
    t = await text(p);
    const x1 = await one("select * from lumber_extra_tops order by number limit 1");
    ok("It gets the first number, S-001, and the screen says to write it on the underside and put it on the rack", /Write S-001 on the underside\./.test(t) && /Then put it on the extra-tops rack\./.test(t) && x1.number === 1, t.slice(0, 200));
    ok("…saved as typed: Maple, 30 × 73, cleans up to 1.25\", Glue line, from PROJ-08711 sheet 1, logged by Luke", x1.species === "Maple" && Number(x1.width_in) === 30 && Number(x1.length_in) === 73 && Number(x1.thickness_in) === 1.25
       && x1.why === "glue_line" && x1.from_sheet_number === 1 && x1.by_name === "Luke H", JSON.stringify({ sp: x1.species, w: x1.width_in, l: x1.length_in, by: x1.by_name }));
    await shot(p, "extras_label");
    await p.click('[data-act="ex-ok"]'); await settle(p, 300);
    ok("Done clears the label card; the wood and thickness stay for the next one", !(await p.$("#exLabel")) && (await p.$eval('[data-exf="sp"]', e => e.value)) === "Maple");
    await p.selectOption('[data-exf="why"]', "other"); await settle(p, 200);
    await p.fill('[data-exf="w"]', "40"); await p.fill('[data-exf="l"]', "80"); await p.fill('[data-exf="th"]', "1.75");
    await p.click('[data-act="ex-log"]'); await settle(p, 400);
    ok("Other needs a few words", /Say in a few words why/.test(await text(p)) && (await one("select count(*)::int as n from lumber_extra_tops")).n === 1);
    await p.fill('[data-exf="note"]', "Left from a cancelled order");
    await p.click('[data-act="ex-log"]'); await p.waitForSelector("#exLabel", { timeout: 8000 }); await settle(p);
    ok("The next one gets S-002", /Write S-002 on the underside/.test(await text(p)) && (await one("select max(number)::int as n from lumber_extra_tops")).n === 2);
    await p.click('[data-act="ex-ok"]'); await settle(p, 300);
    t = await p.textContent("#exRack").then(x => x.replace(/\s+/g, " "));
    ok("On the rack lists both, each with the first waiting table it fits", /S-001/.test(t) && /S-002/.test(t) && /Fits PROJ-08711 · TT-3072-MP/.test(t), t.slice(0, 400));
    t = await p.textContent("#exTally").then(x => x.replace(/\s+/g, " "));
    ok("The count: reclaimed first (0%), 2 logged, 0 reused, 0 thrown out or lost, 2 on the rack", /0%\s*reclaimed/.test(t) && /2\s*tops logged/.test(t) && /0\s*reused/.test(t) && /0\s*thrown out or lost/.test(t) && /2\s*on the rack/.test(t), t.slice(0, 300));
    ok("No page errors for the manager", s.errs.length === 0, s.errs.slice(0, 3).join(" | "));
    await s.ctx.close();

    // ---- the lumber tablet ----
    s = await session(browser, LUM); p = s.p;
    await p.goto(`${base}/lumber.html`); await p.waitForSelector("#sheetList", { timeout: 15000 }); await settle(p);
    ok("The Lumber login has no Extra tops tab", !(await p.isVisible("#tabExtras")));
    const rowTxt = async (code) => p.$eval(`#sheetList button.sh:has-text("${code}")`, e => e.textContent.replace(/\s+/g, " "));
    ok("The list flags a sheet an extra top may fit (the least waste: S-001 for the 30 × 72)", /Extra top may fit: S-001/.test(await rowTxt("TT-3072-MP")), await rowTxt("TT-3072-MP"));
    ok("…and not a sheet none fits (ash)", !/Extra top may fit/.test(await rowTxt("TT-3060-AS")));
    await p.click('#sheetList button.sh:has-text("TT-3072-MP")'); await settle(p);
    t = await text(p);
    ok("Use first shows above the cut list: S-001, its size and why, and how many it makes", /Use first: an extra top fits TT-3072-MP/.test(t) && /S-001/.test(t) && /Maple · 30 × 73 × 1\.25"/.test(t) && /Glue line/.test(t)
       && /Makes 1 of this sheet's 2 tops \(30 × 72\)/.test(t) && t.indexOf("Use first") < t.indexOf("of width"), t.slice(0, 600));
    ok("…with Use it, Won't work and Not there", !!(await p.$('[data-act="ex-use"]')) && !!(await p.$('[data-act="ex-no"]')) && !!(await p.$('[data-act="ex-gone"]')));
    ok("…and the 40 × 80 too (a big top fits as well; least waste first)", /S-002/.test(t) && t.indexOf("S-001") < t.indexOf("S-002"));
    const needBefore = await p.$eval(".pieces", e => e.textContent);
    await p.click('[data-act="ex-use"][data-x="' + x1.id + '"]'); await settle(p, 300);
    ok("Use it with nobody picked asks who's pulling, and saves nothing", /Pick who's pulling wood at the top first/.test(await text(p)) && (await one("select count(*)::int as n from lumber_pulls")).n === 0);
    await p.selectOption("#puller", { label: "Sam" }); await settle(p, 300);
    const before = await onHandAll();
    await p.click('[data-act="ex-use"][data-x="' + x1.id + '"]');
    const use = await until(async () => (await q("select * from lumber_pulls where source = 'extra' and voided_at is null"))[0]);
    ok("Use it: one pull line of its own, the extra top, 22.5 bd ft reclaimed, signed Sam, nothing off on hand", use && use.extra_top_id === x1.id && Number(use.reclaimed_bf) === 22.5 && use.puller_name === "Sam"
       && Number(use.board_feet) === 0 && Math.abs(before - await onHandAll()) < 0.01, use ? `${use.reclaimed_bf} ${use.puller_name}` : "none");
    await settle(p, 400);
    t = await text(p);
    const needAfter = await p.$eval(".pieces", e => e.textContent);
    ok("…the card is gone and the cut list pulls lumber only for the other top", !/Use first: an extra top fits TT-3072-MP[^]*S-001/.test(t) && needAfter !== needBefore, `${needBefore} → ${needAfter}`);
    ok("…and a toast offers Undo", /Used S-001/.test(await p.textContent("#toast")) && /Undo \d/.test(await p.textContent("#toast")));
    await shot(p, "used");
    await p.click('#toast [data-act="undo"]');
    ok("Undo: the use is kept, marked undone, and S-001 is offered again", await until(async () => (await one("select void_kind from lumber_pulls where id = $1", [use.id])).void_kind === "undo")
       && await until(async () => /S-001/.test(await text(p))));
    await settle(p, 600);
    await p.click('[data-act="ex-use"][data-x="' + x1.id + '"]');
    ok("Used again: recorded", await until(async () => (await q("select id from lumber_pulls where source = 'extra' and voided_at is null")).length === 1));
    await settle(p, 600);
    const x2 = await one("select * from lumber_extra_tops where number = 2");
    t = await text(p);
    ok("S-002 is still offered for the other 30 × 72", /S-002/.test(t) && !!(await p.$(`[data-act="ex-no"][data-x="${x2.id}"]`)));
    await p.click(`[data-act="ex-no"][data-x="${x2.id}"]`);
    ok("Won't work: recorded for this table, signed Sam", await until(async () => (await q("select * from lumber_extra_events where kind = 'wont_work' and top_id = $1 and puller_name = 'Sam' and sheet_number = 1", [x2.id])).length === 1));
    await settle(p, 500);
    ok("…and S-002 is no longer offered for it", !/S-002/.test(await text(p)));
    await p.click('[data-act="back"]'); await settle(p);
    ok("The round sheet is still flagged (Won't work was for the other table only)", /Extra top may fit: S-002/.test(await rowTxt("RT-18-MP")), await rowTxt("RT-18-MP"));
    await p.click('#sheetList button.sh:has-text("RT-18-MP")'); await settle(p);
    t = await text(p);
    ok("Rounds: S-002 (40 × 80) makes all 4 of the 18\" rounds", /Makes 4 of this sheet's 4 tops \(18" round\)/.test(t), t.slice(0, 500));

    // no signal: Not there waits on the tablet, then sends
    pg.setOffline(true);
    await p.click(`[data-act="ex-gone"][data-x="${x2.id}"]`); await settle(p, 500);
    ok("No signal: Not there is saved on the tablet and the card goes (nothing in the database yet)", /waiting to send|No signal/.test(await p.textContent("#conn")) && !/S-002/.test(await text(p))
       && (await q("select id from lumber_extra_events where kind = 'not_there'")).length === 0);
    pg.setOffline(false);
    await p.evaluate(() => window.dispatchEvent(new Event("online")));
    ok("Signal back: it sends once by itself; S-002 is off the rack", await until(async () => (await q("select id from lumber_extra_events where kind = 'not_there' and voided_at is null")).length === 1)
       && (await one("select status from v_lumber_extra_tops where id = $1", [x2.id])).status === "not_there");

    // Today, and Entered by mistake
    await p.click('[data-tab="today"]'); await settle(p);
    t = await text(p);
    ok("Today lists the extra top used (bd ft reclaimed), Won't work and Not there", /Extra top S-001/.test(t) && /22\.5 bd ft reclaimed/.test(t) && /Won't work for this table/.test(t) && /Not on the extra-tops rack/.test(t), t.slice(0, 500));
    const rows = await p.$$eval("#todayTable tr", trs => trs.map(tr => tr.textContent.replace(/\s+/g, " ")));
    const i = rows.findIndex(r => /Not on the extra-tops rack/.test(r) && /Entered by mistake/.test(r));
    await p.click(`#todayTable tr:nth-child(${i + 1}) [data-act="mistake"]`); await confirm(p);
    ok("Entered by mistake on Not there: kept, marked, and S-002 is back on the rack", await until(async () => (await one("select status from v_lumber_extra_tops where id = $1", [x2.id])).status === "rack")
       && (await q("select id from lumber_extra_events where kind = 'not_there' and void_kind = 'mistake'")).length === 1);
    ok("No page errors on the lumber tablet", s.errs.length === 0, s.errs.slice(0, 3).join(" | "));
    ok("The Lumber login can't log a top, throw one out or read the count, through the login path", await (async () => {
      const c = makeClient(LUM);
      const a = await c.rpc("lumber_extra_log", { p_client_id: "5e5e5e5e-0000-4000-8000-000000000001", p: { species: "Maple", thickness_in: 1.25, width_in: 30, length_in: 60, why: "glue_line" } });
      const b = await c.rpc("lumber_extra_mark", { p_client_id: "5e5e5e5e-0000-4000-8000-000000000002", p: { kind: "tossed", top_id: x2.id } });
      const d = await c.rpc("lumber_extra_tally", { p_year: null });
      return [a, b, d].every(r => r.error && /manager/i.test(r.error.message));
    })());
    await s.ctx.close();

    // ---- phone width ----
    s = await session(browser, LUM, { viewport: { width: 390, height: 800 }, touch: true }); p = s.p;
    await p.goto(`${base}/lumber.html`); await p.waitForSelector("#sheetList", { timeout: 15000 }); await settle(p);
    await p.click('#sheetList button.sh:has-text("RT-18-MP")'); await settle(p);
    await shot(p, "phone_usefirst");
    ok("At phone width, Use first has no sideways scroll", /Use first/.test(await text(p)) && await noSideways(p));
    await s.ctx.close();

    // ---- back to the manager: the count, Thrown out, the record ----
    s = await session(browser, users.luke); p = s.p;
    await p.goto(`${base}/lumber.html`); await p.waitForSelector("#sheetList", { timeout: 15000 }); await settle(p);
    await p.click('[data-tab="extras"]'); await p.waitForSelector("#exTally .tally", { timeout: 8000 }); await settle(p);
    t = await p.textContent("#exTally").then(x => x.replace(/\s+/g, " "));
    // logged: S-001 1.5 × 30 × 73 / 144 = 22.81, S-002 1.75 × 40 × 80 / 144 = 38.89 → 61.70; reclaimed 22.5 → 36%
    ok("The count: 36% reclaimed (23 of 62 bd ft), 1 reused, 1 on the rack", /36%\s*reclaimed/.test(t) && /23 of 62 bd ft/.test(t) && /1\s*reused/.test(t) && /1\s*on the rack/.test(t), t.slice(0, 300));
    ok("The record says where each went: S-001 used on PROJ-08711 TT-3072-MP", /Used on PROJ-08711 TT-3072-MP/.test(t) && /22\.5 bd ft reclaimed/.test(t));
    await p.click(`[data-act="ex-toss"][data-x="${x2.id}"]`); await confirm(p);
    ok("Thrown out: S-002 is off the rack, kept in the record", await until(async () => (await one("select status from v_lumber_extra_tops where id = $1", [x2.id])).status === "tossed"));
    await settle(p, 600);
    t = await p.textContent("#exTally").then(x => x.replace(/\s+/g, " "));
    ok("…the count says 1 thrown out or lost, 0 on the rack", /1\s*thrown out or lost/.test(t) && /0\s*on the rack/.test(t), t.slice(0, 300));
    const recRows = await p.$$eval("#exRecord tr", trs => trs.map(tr => tr.textContent.replace(/\s+/g, " ")));
    const j = recRows.findIndex(r => /S-002/.test(r));
    await p.click(`#exRecord tr:nth-child(${j + 1}) [data-act="ex-rec"]`); await confirm(p);
    ok("Entered by mistake on the record puts a thrown-out top back on the rack", await until(async () => (await one("select status from v_lumber_extra_tops where id = $1", [x2.id])).status === "rack"));
    ok("Nothing was deleted: 2 tops, 3 events (2 marked), 2 uses (1 undone)", (await one("select count(*)::int as n from lumber_extra_tops")).n === 2
       && (await one("select count(*)::int as n from lumber_extra_events")).n === 3 && (await one("select count(*)::int as n from lumber_extra_events where voided_at is not null")).n === 2
       && (await one("select count(*)::int as n from lumber_pulls where source = 'extra'")).n === 2);
    ok("No page errors for the manager", s.errs.length === 0, s.errs.slice(0, 3).join(" | "));
    await s.ctx.close();

    // ---- a floor supervisor gets nothing ----
    s = await session(browser, users.mike); p = s.p;
    await p.goto(`${base}/lumber.html`); await settle(p, 1500);
    t = await text(p);
    ok("A floor supervisor gets no lumber page and no Extra tops", /This login can't open the lumber page/.test(t) && !(await p.isVisible("#tabExtras")));
    await s.ctx.close();
    await browser.close();
  } catch (e) { ok("the run finished", false, e && e.stack || String(e)); }
  server.close(); await admin.end().catch(() => {});
  console.log(`\n${pass} PASS, ${fail} FAIL`); process.exit(fail ? 1 : 0);
})();
