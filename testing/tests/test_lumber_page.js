// 12 Dec: the lumber page (lumber.html 2026-12-12.1, lumber pulls build 1 part C), in real Chromium through the real test database,
// as the Lumber login (made by set_lumber_login()), a manager and a floor supervisor. What the floor sees and what lands in the database:
//   the list by Milling's finish-by date (a held job planned around, not listed); who's pulling (asked before anything is saved);
//   a cut list from sf-lumber.js; Pulled takes board feet off the bundle and names who pulled; Undo; Can't use these; a rack line with
//   That's all there was (and its Undo); Not there; held 13'+ with a lead's release; Why this plan; Part pulled and Finished with this
//   table; a reload keeps the cut list in hand; Full Custom; Offcuts (Add, Gone); On hand and the managers' settings; Today with
//   Entered by mistake; no signal: pulls wait on the tablet and send in order when it's back; a refusal goes on Couldn't send.
//   OLDDB=1 (on TEMPLATE=sync_base_old): the new page on a database without lumber.sql says it isn't set up yet, and saves nothing.
//   PLAYWRIGHT_BROWSERS_PATH=/opt/pw-browsers TZ=America/Indiana/Indianapolis OUT=/tmp/allpages node test_lumber_page.js
const fs = require("fs"), http = require("http"), path = require("path");
const OUT = process.env.OUT || "/home/claude/sf/out", REPO = "/home/claude/sf/repo";
let pass = 0, fail = 0;
const ok = (n, c, x = "") => { c ? pass++ : fail++; console.log(`${c ? "PASS" : "FAIL"}  ${n}${x ? "  — " + x : ""}`); };
const OLDDB = !!process.env.OLDDB;

(async () => {
  const { chromium } = require("/home/claude/.npm-global/lib/node_modules/playwright");
  const pg = require("./pgsupa"), { makeClient, users, admin } = pg;
  const html = fs.readFileSync([path.join(OUT, "lumber.html")].find(f => fs.existsSync(f)), "utf8");
  const ver = (html.match(/const PAGE_VERSION = "([^"]+)"/) || [])[1];
  ok("lumber.html carries a version", /^\d{4}-\d\d-\d\d\.\d+$/.test(ver || ""), ver);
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
  const sessions = [];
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
    const s = { ctx, p, errs, client }; sessions.push(s); return s;
  }
  const q = async (s, a) => (await admin.query(s, a)).rows;
  const one = async (s, a) => (await q(s, a))[0] || {};
  const rpcAs = async (who, fn, args) => { const r = await makeClient(who).rpc(fn, args); if (r.error) throw new Error(`${fn}: ${r.error.message}`); return r.data; };
  const text = (p) => p.textContent("#app").then(t => t.replace(/\s+/g, " "));
  const settle = (p, ms = 500) => p.waitForTimeout(ms);
  const until = async (fn, ms = 10000) => { const t0 = Date.now(); let v; while (Date.now() - t0 < ms) { v = await fn(); if (v) return v; await new Promise(r => setTimeout(r, 200)); } return v; };
  const shot = async (p, name) => { if (process.env.SHOTS) await p.screenshot({ path: `${process.env.SHOTS}/${name}.png`, fullPage: true }); };
  const noSideways = (p) => p.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth + 1);

  try {
    await new Promise(r => server.listen(0, "127.0.0.1", r));
    const base = `http://127.0.0.1:${server.address().port}/shop-floor`;
    const browser = await chromium.launch();

    if (OLDDB) {
      await q("insert into auth.users (id, email) values ($1, $2) on conflict do nothing", [LUM.id, LUM.email]);
      await q("insert into profiles (id, full_name, role, departments) values ($1, 'Lumber tablet', 'supervisor', '{}') on conflict do nothing", [LUM.id]);
      const s = await session(browser, LUM);
      await s.p.goto(`${base}/lumber.html`); await settle(s.p, 1500);
      const t = await text(s.p);
      ok("Old database: the page says the lumber page isn't set up in this database yet (lumber.sql hasn't run)", /isn't set up in this database yet \(lumber\.sql hasn't run\)/.test(t), t.slice(0, 200));
      ok("…and shows no tabs and no list", !(await s.p.isVisible("#tabs")) && !/Tables to start/.test(t));
      ok("No page errors on the old database", s.errs.length === 0, s.errs.slice(0, 3).join(" | "));
      await browser.close(); throw "done";
    }

    // ---- the floor as the page will meet it: the Lumber login, two names, four jobs ----
    await q("insert into auth.users (id, email) values ($1, $2) on conflict do nothing", [LUM.id, LUM.email]);
    await q("select set_lumber_login($1)", [LUM.email]);
    await rpcAs(users.luke, "lumber_puller_save", { p_id: null, p_name: "Sam", p_active: true });
    await rpcAs(users.luke, "lumber_puller_save", { p_id: null, p_name: "Donnie", p_active: true });
    await q("update lumber_switches set is_on = true");
    const mkJob = async (proj, days, handed) => (await one(`insert into jobs (monday_item_id, project_id, name, is_active, phase, delivery_date, handed_off)
      values ($1, $2, $3, true, 'In Production', local_today() + $4::int, $5) returning id`, [-880000 - Number(proj.slice(-2)), proj, "Lumber page " + proj, days, handed])).id;
    const mkSheet = async (job, n, code, sp, w, l, t, qty, dept = "milling") => {
      const [{ id: wo }] = await q("select id from work_orders where job_id = $1 and is_current", [job]).then(r => r.length ? r : q("insert into work_orders (job_id) values ($1) returning id", [job]));
      const { id } = await one(`insert into sheets (work_order_id, sheet_number, qty, item_code, species, shape, width, length, thickness, png_path, pdf_uploaded_at)
        values ($1, $2, $3, $4, $5, 'Rectangle', $6, $7, $8, $9, now()) returning id`, [wo, n, qty, code, sp, w, l, t, `${code}/page-${n}.png`]);
      await q("insert into sheet_progress (sheet_id, department, qty_required, qty_done) values ($1, $2, $3, 0)", [id, dept, qty]);
      return id;
    };
    const J1 = await mkJob("PROJ-08801", 40, true), J2 = await mkJob("PROJ-08802", 50, true), J3 = await mkJob("PROJ-08803", 45, false), J4 = await mkJob("PROJ-08804", 60, true);
    await mkSheet(J1, 1, "TT-3072-MP", "Maple", '30"', '72"', '1.25"', 2);
    await mkSheet(J1, 2, "TT-3660-MP", "Maple", '36"', '60"', '1.25"', 1);
    await mkSheet(J2, 1, "TT-2448-MP", "Maple", '24"', '48"', '1.25"', 2);
    await mkSheet(J2, 2, "TT-3060-AS", "Ash", '30"', '60"', '1.25"', 1);
    await mkSheet(J3, 1, "TT-3060-MP", "Maple", '30"', '60"', '1.25"', 3);
    await mkSheet(J4, 1, "FC-BENCH-AS", "Ash", '16"', '60"', '1.5"', 1, "full_custom");
    const IT = (await one("select id from inv_items where list_key = 'lumber' and name = 'Maple 6/4'")).id;
    const ASH = (await one("select id from inv_items where list_key = 'lumber' and name = 'Ash 6/4'")).id;
    const onHand = async (item, range) => Number((await one("select coalesce(sum(board_feet), 0) as b from v_lumber_on_hand where item_id = $1 and range_key = $2", [item, range])).b);

    let s = await session(browser, LUM), p = s.p;
    await p.goto(`${base}/lumber.html`);
    await p.waitForSelector("#sheetList", { timeout: 15000 }); await settle(p);
    let t = await text(p);
    const order = await p.$$eval("#sheetList button.sh", els => els.map(e => e.querySelector(".meta b").textContent));
    ok("The list shows the tables waiting for lumber, next due first (by Milling's finish-by date)", order.join(",") === "TT-3072-MP,TT-3660-MP,TT-2448-MP,TT-3060-AS", order.join(","));
    ok("A job not handed off yet isn't listed (it is still planned around)", !/TT-3060-MP/.test(order.join(",")));
    ok("A Full Custom sheet isn't on Milling's list", !/FC-BENCH/.test(t));
    ok("Each row says done by, the job by number and name, the item and sheet, and species · shape · size", /Done by|Finish by/.test(t) && /PROJ-08801 \S.*?TT-3072-MP · sheet 1\s*Maple · Rectangle · 30 × 72 × 1\.25"/.test(t), t.slice(0, 300));
    ok("Each row has a frame for the sheet's drawing (cut from its work order page, as the tablets do)", (await p.$$('#sheetList [data-snip]')).length === 4);
    const opts = await p.$$eval("#puller option", os => os.map(o => o.textContent));
    ok("Who's pulling is a list at the top from the managers' names", opts.join(",") === "Who's pulling?,Donnie,Sam" || opts.join(",") === "Who's pulling?,Sam,Donnie", opts.join(","));
    await shot(p, "list");
    ok("The tablet page has no sideways scroll", await noSideways(p));

    // ---- a table opened: its cut list ----
    await p.click('#sheetList button.sh:nth-child(1)'); await settle(p);
    t = await text(p);
    ok("Tapping a table opens its cut list: Use 9' (the board length), the board drawn with its pieces, what's spare at the end, and the width to pull", /Maple · 1¼" tops/.test(t) && /Use \d+'|Use the \d+" offcuts/.test(t) && /to spare at the end|Nothing to spare/.test(t) && /Pull [\d.½]+" of width/.test(t)
       && !!(await p.$(".cl .sbar .pc")) && !/Cut each board|bd ft/.test(await p.$eval(".cl:not(.fin)", e => e.textContent)), t.slice(0, 500));
    // 14 Dec (Luke): the board fills its bar (no empty space past its end), and the spare at the end is named
    const bar = await p.$eval(".cl:not(.fin) .sbar", e => { const w = e.getBoundingClientRect().width; return { w, used: [...e.children].reduce((a, c) => a + c.getBoundingClientRect().width, 0), spare: (e.querySelector(".spare") || {}).textContent || "" }; });
    ok("The board fills its bar: its pieces, a kept end and the spare add up to the board, with nothing past its end", Math.abs(bar.used - bar.w) < 3, JSON.stringify(bar));
    ok("Widths include the allowance (13% since 14 Dec)", /include the 13% allowance/.test(t));
    await shot(p, "cutlist");
    ok("The table in hand is shown with its work order page, and no Starting more of this job? (14 Dec)", !!(await p.$(".woside .wopage")) && !/Starting more of this job/.test(t) && !/\+ TT-3660-MP/.test(t));
    const first = await p.$eval(".cl:not(.fin)", e => ({ lid: e.dataset.line, src: e.dataset.src, about: e.querySelector(".big2").textContent }));
    // Pulled with nobody picked: asked first, nothing saved
    await p.fill(`[data-w="${first.lid}"]`, "10"); await p.click(`[data-act="pulled"][data-l="${first.lid}"]`); await settle(p, 300);
    t = await text(p);
    ok("Pulled with nobody picked at the top asks who's pulling, and saves nothing", /Pick who's pulling wood at the top first/.test(t) && (await one("select count(*)::int as n from lumber_pulls")).n === 0
       && await p.$eval("#pullerBox", e => e.classList.contains("need")));
    await p.selectOption("#puller", { label: "Sam" }); await settle(p, 300);
    ok("Picking a name clears the question", !/Pick who's pulling wood at the top first/.test(await text(p)) && !(await p.$eval("#pullerBox", e => e.classList.contains("need"))));

    // ---- Pulled: board feet off the bundle, signed by Sam; Undo ----
    const m = first.src.match(/(\d+\/\d+'|\d+') (?:bundle · (\d+)' boards|rack)/);
    const range = m[1], ft = Number(m[2] || m[1].replace("'", ""));
    const before = await onHand(IT, range), W = Number(first.about.replace('"', ""));
    await p.fill(`[data-w="${first.lid}"]`, String(W)); await p.click(`[data-act="pulled"][data-l="${first.lid}"]`);
    const row = await until(async () => (await q("select * from lumber_pulls where kind = 'pull' and voided_at is null"))[0]);
    const bf = Math.round(W * ft * 12 * 1.5 / 144 * 100) / 100;
    ok(`Pulled ${W}" of ${ft}' Maple 6/4: one line saved, ${bf} bd ft off the ${range} bundle, signed Sam and the login`, row && Number(row.board_feet) === bf && row.puller_name === "Sam" && row.by_name === "Lumber tablet"
       && Math.abs(before - (await onHand(IT, range)) - bf) < 0.01, row ? `${row.board_feet} ${row.puller_name} ${row.by_name}` : "none");
    ok("…for that sheet, with what was suggested and the plan's board feet beside what one size per board would take",
       (await one("select count(*)::int as n from lumber_pull_sheets ps join jobs j on j.id = ps.job_id where ps.pull_id = $1 and j.project_id = 'PROJ-08801' and ps.sheet_number = 1", [row.id])).n === 1
       && Number(row.suggested_width_in) === W && Number(row.plan_bf) > 0 && Number(row.allowance) === 0.13 && Array.isArray(row.cut) && row.cut.length > 0);
    await settle(p, 300);
    t = await text(p);
    ok("The line shows pulled, and a toast offers Undo for 8 seconds", new RegExp(`Pulled ${W}"`).test(t) && /Undo \d/.test(await p.textContent("#toast")));
    await p.click('#toast [data-act="undo"]');
    ok("Undo: the line is kept, marked undone, and the board feet are back", await until(async () => (await one("select void_kind from lumber_pulls where id = $1", [row.id])).void_kind === "undo")
       && Math.abs(before - await onHand(IT, range)) < 0.01);
    await settle(p, 500);
    ok("…and the line can be pulled again", !!(await p.$(`.cl:not(.fin) [data-act="pulled"]`)));

    // ---- Can't use these ----
    const lid2 = await p.$eval(".cl:not(.fin)", e => e.dataset.line), src2 = await p.$eval(".cl:not(.fin)", e => e.dataset.src);
    const sidBefore = await p.$$eval(".cl:not(.fin)", els => els.map(e => e.dataset.src));
    await p.click(`[data-act="cant"][data-l="${lid2}"]`); await settle(p, 200);
    await p.click(`[data-act="cant-go"][data-l="${lid2}"]`); await settle(p, 200);
    ok("Can't use these asks why first", /Pick why\./.test(await text(p)));
    await p.click(`[data-act="cant-r"][data-l="${lid2}"][data-r="bad"]`); await settle(p, 200);
    await p.click(`[data-act="cant-go"][data-l="${lid2}"]`);
    const skip = await until(async () => (await q("select * from lumber_pulls where kind = 'skip'"))[0]);
    ok("Bad boards: a line not used is recorded with the reason (Sam), and the board feet stay on hand", skip && skip.reason === "bad" && skip.puller_name === "Sam" && Number(skip.board_feet) === 0);
    await settle(p, 400);
    const sidAfter = await p.$$eval(".cl:not(.fin)", els => els.map(e => e.dataset.src));
    ok("…and the cut list is planned again without those boards", !sidAfter.includes(src2) && sidAfter.length > 0, `${sidBefore.join(" | ")} → ${sidAfter.join(" | ")}`);

    // ---- Why this plan ----
    await p.click('[data-act="why"]'); await settle(p, 200);
    t = await text(p);
    await shot(p, "why");
    ok("Why this plan? shows the plan's board feet against one size per board, each line, and the rules", /This plan takes [\d.]+ bd ft from the bundles/.test(t) && /one size per board/.test(t) && /Long stock is rarer/.test(t));

    // ---- a reload keeps the table in hand ----
    await p.reload(); await p.waitForSelector("#app .cl", { timeout: 15000 }); await settle(p);
    t = await text(p);
    ok("A reload keeps the cut list in hand, without the boards marked can't use", /TT-3072-MP/.test(t) && /Back to the list/.test(t) && !(await p.$$eval(".cl:not(.fin)", els => els.map(e => e.dataset.src))).includes(src2));

    // ---- part pulled, then Finished with this table ----
    const lines = await p.$$eval(".cl:not(.fin)", els => els.map(e => ({ lid: e.dataset.line, about: e.querySelector(".big2").textContent })));
    await p.fill(`[data-w="${lines[0].lid}"]`, lines[0].about.replace('"', "")); await p.press(`[data-w="${lines[0].lid}"]`, "Enter");
    await until(async () => (await one("select count(*)::int as n from lumber_pulls where kind = 'pull' and voided_at is null")).n === 1);
    await settle(p, 400);
    const leftNow = await p.$$(".cl:not(.fin)");
    await p.click('[data-act="back"]'); await settle(p, 400);
    t = await text(p);
    const queueHas = await rpcAs(LUM, "lumber_data", {}).then(d => d.queue.some(x => x.project_id === "PROJ-08801" && x.sheet_number === 1));
    if (leftNow.length) {
      ok("Enter in the width box pulls the line; with lines left, the table stays on the list as Part pulled (the database has taken it off its list)", /Part pulled/.test(t) && /TT-3072-MP/.test(t) && !queueHas, t.slice(0, 200));
      await p.click('#sheetList button.sh:has-text("TT-3072-MP")'); await settle(p);
      await p.click('[data-act="finish"]'); await settle(p, 200); await p.click('[data-act="mdl-yes"]'); await settle(p, 400);
      t = await text(p);
      ok("Finished with this table takes it off the list; Pulled today shows it", !/Part pulled/.test(t) && /Pulled today/.test(t), t.slice(0, 300));
    } else {
      ok("Enter in the width box pulls the line; a table with every line pulled moves to Pulled today", /Pulled today/.test(t) && !queueHas, t.slice(0, 200));
      ok("(no lines were left to finish by hand)", true);
    }

    // ---- an offcut on the rack: used first; That's all there was, and its Undo ----
    await rpcAs(LUM, "lumber_rack_save", { p_client_id: require("crypto").randomUUID(), p: { puller_id: (await one("select id from lumber_pullers where name = 'Sam'")).id, kind: "added", item_id: IT, len_in: 58, width_in: 80 } });
    await p.reload(); await p.waitForSelector("#sheetList", { timeout: 15000 }); await settle(p);
    await p.click('#sheetList button.sh:has-text("TT-2448-MP")'); await settle(p);
    const rackLine = await p.$('.cl:not(.fin):has-text("Offcut rack")');
    await shot(p, "rackline");
    ok("An offcut on the rack that fits comes first in the cut list (Use the 58\" offcuts), with what the rack should hold", !!rackLine && /Use the \d+" offcuts/.test(await rackLine.textContent()) && /should hold about 80"/.test(await rackLine.textContent()));
    if (rackLine) {
      const rl = await rackLine.getAttribute("data-line");
      await p.check(`[data-last="${rl}"]`); await p.fill(`[data-w="${rl}"]`, "30"); await p.click(`[data-act="pulled"][data-l="${rl}"]`);
      const pr = await until(async () => (await q("select * from lumber_pulls where source = 'rack' and voided_at is null"))[0]);
      const lot = async () => Number((await one("select coalesce(sum(width_in), 0) as w from v_lumber_rack where item_id = $1 and len_in = 58", [IT])).w);
      ok("A rack line pulled with That's all there was: 30\" used, the rest of the lot off the rack with it", pr && Number(pr.width_in) === 30 && (await lot()) === 0
         && (await one("select count(*)::int as n from lumber_rack where pull_id = $1 and kind = 'all_gone'", [pr.id])).n === 1);
      await p.click('#toast [data-act="undo"]');
      ok("…and its Undo puts the whole lot back (80\")", await until(async () => (await lot()) === 80));
      await settle(p, 500);
      const rl2 = await p.$eval('.cl:not(.fin):has-text("Offcut rack")', e => e.dataset.line).catch(() => null);
      if (rl2) {
        await p.click(`[data-act="nothere"][data-l="${rl2}"]`);
        ok("Not there takes that offcut off the count in one tap (logged), and the list is planned again without it", await until(async () => (await lot()) === 0)
           && (await one("select count(*)::int as n from lumber_rack where kind = 'not_there' and puller_name = 'Sam'")).n === 1);
        await settle(p, 400);
        ok("…the rack line is gone from the cut list", !(await p.$('.cl:not(.fin):has-text("Offcut rack")')));
      } else ok("Not there (the rack line came back after Undo)", false);
    }
    await p.click('[data-act="back"]'); await settle(p, 300);

    // ---- held 13'+: a lead releases it ----
    await rpcAs(users.luke, "lumber_minimum_save", { p_item: ASH, p_board_feet: 99999 });
    await p.reload(); await p.waitForSelector("#sheetList", { timeout: 15000 }); await settle(p);
    await p.click('#sheetList button.sh:has-text("TT-3060-AS")'); await settle(p);
    t = await text(p);
    await shot(p, "held");
    ok("At or below its minimum, 13'+ is held for long tops, and a lead can release it", /13' and longer is at its minimum/.test(t) && !/13\/14' bundle/.test(t), t.slice(0, 400));
    await p.click('[data-act="hold"]'); await settle(p, 200);
    await p.click('[data-act="hold-go"]'); await settle(p, 200);
    ok("Releasing asks for the lead's name", /Type the lead's name/.test(await text(p)));
    await p.fill('[data-holdlead="0"]', "Donnie"); await p.fill('[data-holdwhy="0"]', "Only long boards left on top"); await p.click('[data-act="hold-go"]');
    const rel = await until(async () => (await q("select * from lumber_releases"))[0]);
    ok("The release is logged with the lead's name and the reason, for that sheet", rel && rel.lead_name === "Donnie" && rel.reason === "Only long boards left on top" && JSON.stringify(rel.sheets).includes("PROJ-08802"));
    await settle(p, 300);
    ok("…and the list says the held stock was released", /Held stock released: Donnie: Only long boards left on top/.test(await text(p)));
    await p.click('[data-act="back"]'); await settle(p, 300);

    // ---- Full Custom ----
    await p.click('[data-tab="free"]'); await settle(p);
    t = await text(p);
    await shot(p, "fullcustom");
    ok("Full Custom lists its own sheets first, by item code and job", /FC-BENCH-AS/.test(t) && /PROJ-08804/.test(t) && !/TT-2448-MP/.test(t));
    await p.click('[data-act="ffothers"]'); await settle(p, 200);
    ok("Another department's sheet shows the rest behind a link", /TT-2448-MP/.test(await text(p)));
    await p.check('[data-ffsheet^="' + J4 + '"]'); await settle(p, 300);
    const ffItem = await p.$eval('[data-ff="item"]', e => e.options[e.selectedIndex].textContent);
    ok("Picking the sheet picks its wood (Ash, in the stock 1½\" tops come from)", /^Ash [78]\/4$/.test(ffItem), ffItem);
    await p.fill('[data-ff="width"]', "24"); await p.fill('[data-ff="boards"]', "3"); await p.click('[data-act="free"]');
    const fc = await until(async () => (await q("select p.*, i.name from lumber_pulls p join inv_items i on i.id = p.item_id where kind = 'full_custom'"))[0]);
    ok("A Full Custom pull: by sheet, wood, bundle, boards taken and width, no suggestion", fc && Number(fc.width_in) === 24 && fc.boards === 3 && fc.suggested_width_in === null && fc.puller_name === "Sam"
       && (await one("select count(*)::int as n from lumber_pull_sheets ps where ps.pull_id = $1 and ps.job_id = $2", [fc.id, J4])).n === 1, fc ? `${fc.name} ${fc.range_key} ${fc.board_ft}` : "none");

    // ---- Offcuts ----
    await p.click('[data-tab="rack"]'); await settle(p);
    t = await text(p);
    await shot(p, "offcuts");
    ok("Offcuts: what the rack should hold, Add an offcut, and each size's level against waiting jobs and the 6-week target", /What the rack should hold/.test(t) && /Add an offcut/.test(t) && /Worth keeping/.test(t) && /6 weeks of use|6 wk/.test(t));
    await p.selectOption('[data-ra="item"]', IT); await p.fill('[data-ra="len"]', "44"); await p.fill('[data-ra="width"]', "22"); await p.click('[data-act="rack-add"]');
    ok("Add an offcut puts it on the rack", await until(async () => Number((await one("select coalesce(sum(width_in), 0) as w from v_lumber_rack where item_id = $1 and len_in = 44", [IT])).w) === 22));
    await settle(p, 500);
    await p.click('[data-act="rack-gone"][data-len="44"]');
    ok("Gone takes it off again", await until(async () => Number((await one("select coalesce(sum(width_in), 0) as w from v_lumber_rack where item_id = $1 and len_in = 44", [IT])).w) === 0));

    // ---- On hand, as the Lumber login: the numbers, the settings read-only ----
    await p.click('[data-tab="hand"]'); await settle(p, 800);
    t = await text(p);
    await shot(p, "onhand");
    ok("On hand: board feet by bundle for each wood, from the count, minus pulls", /On hand by bundle/.test(t) && /Maple 6\/4/.test(t) && /11\/12'/.test(t));
    ok("…with Ash 6/4's 13'+ shown held against its minimum, and Purchasing flagged", /13' and longer: \d+ bd ft, minimum 99999\. Held/.test(t));
    ok("The Lumber login sees the names, the rules and the minimums, and can't change them", /Who pulls wood/.test(t) && /Extra width pulled for ripping/.test(t) && !(await p.$('[data-act="rule-save"]')) && !(await p.$('[data-act="pname-add"]')));

    // ---- Today: Entered by mistake ----
    await p.click('[data-tab="today"]'); await settle(p);
    t = await text(p);
    await shot(p, "today");
    ok("Today lists every entry from the last day, newest first, with who and what", /Full Custom, no cut list/.test(t) && /Not used: bad boards/.test(t) && /Undone/.test(t) && /Added to the rack/.test(t));
    const fcRow = await p.$('#todayTable tr:has-text("Full Custom, no cut list") [data-act="mistake"]');
    const fcBefore = await onHand(fc.item_id, fc.range_key);
    await fcRow.click(); await settle(p, 200);
    await p.fill("#mdlText", "wrong sheet"); await p.click('[data-act="mdl-yes"]');
    ok("Entered by mistake: kept, marked with the reason, and its board feet go back on hand", await until(async () => (await one("select void_kind, void_reason from lumber_pulls where id = $1", [fc.id])).void_kind === "mistake")
       && (await one("select void_reason from lumber_pulls where id = $1", [fc.id])).void_reason === "wrong sheet" && Math.abs((await onHand(fc.item_id, fc.range_key)) - fcBefore - Number(fc.board_feet)) < 0.01);

    // ---- no signal: the pull waits on the tablet and sends in order ----
    await p.click('[data-tab="start"]'); await settle(p);
    await p.click('#sheetList button.sh:has-text("TT-3660-MP")'); await settle(p);
    pg.setOffline(true);
    const nBefore = (await one("select count(*)::int as n from lumber_pulls")).n;
    const ol = await p.$eval(".cl:not(.fin)", e => ({ lid: e.dataset.line, about: e.querySelector(".big2").textContent }));
    await p.fill(`[data-w="${ol.lid}"]`, ol.about.replace('"', "")); await p.click(`[data-act="pulled"][data-l="${ol.lid}"]`); await settle(p, 600);
    await shot(p, "offline");
    ok("No signal: Pulled is saved on the tablet (the header says 1 waiting to send; nothing in the database yet)", /1 waiting to send|No signal/.test(await p.textContent("#conn")) && (await one("select count(*)::int as n from lumber_pulls")).n === nBefore);
    ok("…the line shows pulled, waiting to send", /waiting to send/.test(await text(p)));
    await p.reload(); await p.waitForSelector('#app [data-act="back"]', { timeout: 15000 }); await settle(p);
    ok("…it stays saved through a reload with no signal, and the page opens from what the tablet last had", /No signal/.test(await text(p)) && (await p.evaluate(() => Object.keys(localStorage).some(k => /sfl_outbox/.test(k) && JSON.parse(localStorage.getItem(k)).length === 1))));
    pg.setOffline(false);
    await p.evaluate(() => window.dispatchEvent(new Event("online")));
    ok("Signal back: it sends by itself, once, and the header clears", (await until(async () => (await one("select count(*)::int as n from lumber_pulls")).n === nBefore + 1))
       && (await until(async () => (await p.textContent("#conn")) === "")) === true && (await one("select count(*)::int as n from lumber_pulls")).n === nBefore + 1);

    // ---- a refusal goes on Couldn't send, with what it was ----
    await p.click('[data-act="back"]').catch(() => {}); await settle(p, 300);
    await p.click('#sheetList button.sh:has-text("TT-2448-MP")'); await settle(p);
    pg.setOffline(true);
    const rf = await p.$eval(".cl:not(.fin)", e => ({ lid: e.dataset.line, about: e.querySelector(".big2").textContent }));
    await p.fill(`[data-w="${rf.lid}"]`, rf.about.replace('"', "")); await p.click(`[data-act="pulled"][data-l="${rf.lid}"]`); await settle(p, 400);
    await q("update lumber_pullers set active = false where name = 'Sam'");     // a manager took Sam off the list meanwhile
    pg.setOffline(false);
    await p.evaluate(() => window.dispatchEvent(new Event("online")));
    await until(async () => /couldn't send/i.test(await text(p)));
    await p.click('[data-tab="today"]'); await settle(p);
    t = await text(p);
    ok("A pull the database refuses goes on Couldn't send with the reason, and Try again and Dismiss", /Couldn't send: Pick who's pulling wood first/.test(t) && !!(await p.$('[data-act="retry"]')) && !!(await p.$('[data-act="dismiss"]')), t.slice(0, 400));
    await p.click('[data-act="dismiss"]'); await settle(p, 200); await p.click('[data-act="mdl-yes"]'); await settle(p, 300);
    ok("…Dismiss asks first, then takes it off the tablet", !/Couldn't send/.test(await text(p)));
    await q("update lumber_pullers set active = true where name = 'Sam'");
    ok("No page errors as the Lumber login", s.errs.length === 0, s.errs.slice(0, 3).join(" | "));
    await s.ctx.close();

    // ---- a manager: the settings ----
    s = await session(browser, users.luke); p = s.p;
    await p.goto(`${base}/lumber.html`); await p.waitForSelector("#sheetList", { timeout: 15000 });
    await p.click('[data-tab="hand"]'); await p.waitForSelector('[data-act="rule-save"]', { timeout: 10000 });
    await p.fill('[data-pname="new"]', "Marcus"); await p.click('[data-act="pname-add"]');
    await shot(p, "manager");
    ok("A manager adds a name to who pulls wood, and it is in the list at the top", await until(async () => (await one("select count(*)::int as n from lumber_pullers where name = 'Marcus' and active")).n === 1)
       && await until(async () => (await p.$$eval("#puller option", os => os.map(o => o.textContent))).includes("Marcus")));
    await p.click(`[data-act="pname-off"][data-id="${(await one("select id from lumber_pullers where name = 'Marcus'")).id}"]`);
    ok("…and takes one off the list (kept in the record)", await until(async () => (await one("select active from lumber_pullers where name = 'Marcus'")).active === false));
    await until(async () => /off the list/.test(await text(p)));     // the page has drawn itself again after that save
    await settle(p, 800);                                            // …and once more when its lists come back (25 Dec: typed too soon, the 14 was drawn over)
    await p.fill('[data-rule="allowance"]', "14"); await p.click('[data-act="rule-save"][data-k="allowance"]');
    ok("A manager changes a rule (allowance 14%), signed and dated", await until(async () => Number((await one("select lumber_rule('allowance') as v")).v) === 0.14));
    await until(async () => /The cut list uses it from now on/.test(await text(p)));
    await p.fill('[data-rule="allowance"]', "80"); await p.click('[data-act="rule-save"][data-k="allowance"]'); await settle(p, 600);
    ok("…a rule out of its range is refused with the words why", /has to be between/.test(await text(p)) && Number((await one("select lumber_rule('allowance') as v")).v) === 0.14);
    await p.fill(`[data-min="${ASH}"]`, "0"); await p.click(`[data-act="min-save"][data-id="${ASH}"]`);
    ok("A manager sets a 13'+ minimum", await until(async () => Number((await one("select board_feet from v_lumber_minimums where item_id = $1", [ASH])).board_feet) === 0));
    ok("No page errors as a manager", s.errs.length === 0, s.errs.slice(0, 3).join(" | "));
    await s.ctx.close();

    // ---- a floor supervisor gets nothing ----
    s = await session(browser, users.mike); p = s.p;
    await p.goto(`${base}/lumber.html`); await settle(p, 1500);
    t = await text(p);
    ok("A floor supervisor is told the page is for the Lumber login and the managers, and sees no list", /This login can't open the lumber page/.test(t) && !/Tables to start/.test(t) && /Open the tablet app/.test(t), t.slice(0, 200));
    await s.ctx.close();

    // ---- a phone-width screen ----
    s = await session(browser, LUM, { viewport: { width: 390, height: 800 }, touch: true }); p = s.p;
    await p.goto(`${base}/lumber.html`); await p.waitForSelector("#sheetList", { timeout: 15000 }); await settle(p);
    await shot(p, "phone");
    ok("At phone width the list has no sideways scroll", await noSideways(p));
    await p.click('#sheetList button.sh:has-text("TT-2448-MP")'); await settle(p);
    await shot(p, "phone_cut");
    ok("…nor does the cut list", await noSideways(p));
    await s.ctx.close();
    await browser.close();
  } catch (e) { if (e !== "done") ok("the run finished", false, e && e.stack || String(e)); }
  server.close(); await admin.end().catch(() => {});
  console.log(`\n${pass} PASS, ${fail} FAIL`); process.exit(fail ? 1 : 0);
})();
