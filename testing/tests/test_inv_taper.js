// 9 Dec: a tapered top on Inventory (inv_taper.sql, inventory.html 2026-12-09.1), in real Chromium through the real test
// database as Luke. A sheet written 48" → 30" taper × 162" × 1.5" counts as 48 × 162 × 8/4 (108 bd ft a top), like
// a round's diameter × diameter. A size that still can't be read says to fix it on the work order, not in Setup: the
// roll-over row, the roll-over bar, Close's line and the Setup banner. Match in Setup shows only for what Setup can fix.
//   bash /home/claude/sf/base/fresh.sh        (TEMPLATE=sync_base_old and OLDDB=1: the new page on the old database)
//   PLAYWRIGHT_BROWSERS_PATH=/opt/pw-browsers TZ=America/Indiana/Indianapolis OUT=/tmp/allpages node test_inv_taper.js
const fs = require("fs"), http = require("http"), path = require("path");
const OUT = process.env.OUT || "/home/claude/sf/out", REPO = "/home/claude/sf/repo";
let pass = 0, fail = 0;
const ok = (n, c, x = "") => { c ? pass++ : fail++; console.log(`${c ? "PASS" : "FAIL"}  ${n}${x ? "  — " + x : ""}`); };

(async () => {
  const { chromium } = require("/home/claude/.npm-global/lib/node_modules/playwright");
  const { makeClient, users, admin } = require("./pgsupa");
  const html = fs.readFileSync([path.join(OUT, "inventory.html"), path.join(REPO, "inventory.html")].find(f => fs.existsSync(f)), "utf8");
  const ver = (html.match(/var PAGE_VERSION = "([^"]+)"/) || [])[1];
  ok("inventory.html's version was bumped", ver && ver >= "2026-12-09.1", ver);

  const FAKE = (user) => `window.supabase = { createClient: () => {
    const call = (m) => window.__sb(m);
    const builder = (t) => { const calls = []; const p = new Proxy({}, { get(_, k) {
        if (k === "then") return (res, rej) => call({ kind: "from", t, calls }).then(res, rej);
        if (typeof k === "symbol") return undefined;
        return (...a) => { calls.push([k, a]); return p; }; } }); return p; };
    let session = { user: ${JSON.stringify(user)} };
    return { auth: { getSession: async () => ({ data: { session } }), signOut: async () => ({}), onAuthStateChange: () => ({ data: { subscription: { unsubscribe() {} } } }),
                     signInWithPassword: async () => ({ data: null, error: { message: "not here" } }) },
      from: builder, rpc: (fn, args) => call({ kind: "rpc", fn, args }),
      storage: { from: () => ({ download: async () => ({ data: null, error: { message: "not in this test" } }), createSignedUrl: async () => ({ data: null, error: { message: "not in this test" } }) }) } };
  } };`;
  const server = http.createServer((req, res) => {
    let p = req.url.split("?")[0].replace(/^\/shop-floor/, ""); if (p === "/" || p === "") p = "/office.html";
    const file = [path.join(OUT, p), path.join(REPO, p)].find(f => fs.existsSync(f) && fs.statSync(f).isFile());
    if (!file) { res.writeHead(404); return res.end(); }
    let body = fs.readFileSync(file);
    if (file.endsWith(".html")) body = Buffer.from(body.toString().replace(/(supabase\.js") integrity="[^"]+"/, "$1"));
    res.writeHead(200, { "Content-Type": file.endsWith(".js") ? "application/javascript" : file.endsWith(".html") ? "text/html" : "text/css" });
    res.end(body);
  });
  async function session(browser, user, opts = {}) {
    const client = makeClient(user);
    const ctx = await browser.newContext({ viewport: opts.viewport || { width: 1366, height: 860 }, serviceWorkers: "block", acceptDownloads: true });
    await ctx.addInitScript((pre) => { if (!localStorage.getItem("sfo_pin")) localStorage.setItem("sfo_pin", JSON.stringify({ none: true }));
      for (const [k, v] of Object.entries(pre || {})) if (!sessionStorage.getItem("pre_" + k)) { localStorage.setItem(k, v); sessionStorage.setItem("pre_" + k, "1"); } }, opts.pre || {});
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
    return { ctx, p, errs };
  }
  const q = async (s, a) => (await admin.query(s, a)).rows;
  const rpcAs = async (who, fn, args) => { const r = await makeClient(users[who]).rpc(fn, args); if (r.error) throw new Error(`${who} ${fn}: ${r.error.message}`); return r.data; };
  const navText = (p) => p.$eval("#tabs", e => e.innerText.replace(/\s+/g, " ").trim());
  const noSideways = (p) => p.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth + 1);
  const settle = (p, ms = 700) => p.waitForTimeout(ms);

  const OLDDB = !!process.env.OLDDB;
  try {
    await new Promise(r => server.listen(0, "127.0.0.1", r));
    const base = `http://127.0.0.1:${server.address().port}/shop-floor`;
    const [{ m: month }] = await q("select inv_current_month()::text as m");
    const [{ id: job }] = await q(`insert into jobs (monday_item_id, project_id, name, is_active, phase, delivery_date)
      values (-888801, 'PROJ-08312', 'Taper test', true, 'In Production', $1::date + 40) returning id`, [month]);
    const [{ id: wo }] = await q(`insert into work_orders (job_id, created_at) values ($1, ($2::date - 2)::timestamp at time zone 'America/Indiana/Indianapolis') returning id`, [job, month]);
    const sheets = [[1, 2, "Maple", "Taper", '48" → 30" taper', '162"', '1.5"'],
                    [2, 1, "Maple", "Rectangle", "about 3 ft", '60"', '1.5"'],
                    [3, 1, "Zebrawoodish", "Rectangle", '30"', '60"', '1.5"']];
    for (const [n, qty, sp, sh, w, l, t] of sheets) {
      const [{ id }] = await q(`insert into sheets (work_order_id, sheet_number, qty, item_code, species, shape, width, length, thickness)
        values ($1, $2::int, $3, 'TT-' || $2::text, $4, $5, $6, $7, $8) returning id`, [wo, n, qty, sp, sh, w, l, t]);
      await q("insert into sheet_progress (sheet_id, department, qty_required, qty_done) values ($1, 'milling', $2, 0)", [id, qty]);
    }
    const browser = await chromium.launch();
    let s = await session(browser, users.luke), p = s.p;
    const rows = async () => { await p.goto(`${base}/inventory.html`); await p.waitForSelector("#tabs button", { timeout: 15000 }); await settle(p);
      if (await p.$('#tabs button.back[data-go="month"]')) { await p.click('#tabs button.back[data-go="month"]'); await settle(p); }
      if (await p.$('[data-tab="month"]')) { await p.click('[data-tab="month"]'); await settle(p); }
      const f = await p.$('details[data-fold="roll"]'); if (f && !(await f.evaluate(e => e.open))) { await p.click('details[data-fold="roll"] > summary'); await settle(p, 300); }
      return p.$$eval("div.ro", els => els.map(e => e.innerText.replace(/\s+/g, " ").trim())); };
    const row = (all, n) => all.find(x => x.includes("PROJ-08312") && x.includes(`Sheet ${n} `)) || "";

    let all = await rows();
    const tap = row(all, 1), bad = row(all, 2), unm = row(all, 3);
    if (!OLDDB) ok("The taper counts as the full rectangle of its wide end: 48 × 162 × 2 in (8/4) × 2 tops ÷ 144 = 216 bd ft", /216 bd ft 8\/4/.test(tap) && !/Can't read/.test(tap), tap);
    else ok("Old database: the taper still can't be read, and its row says to fix the work order", /Can't read the size/.test(tap) && /fix the work order/.test(tap), tap);
    ok("A size that can't be read says fix the work order, not Setup", /Can't read the size/.test(bad) && /fix the work order/.test(bad) && !/fix in Setup/.test(bad), bad);
    if (!OLDDB) ok("…and its flag says where", /work order and upload it again/.test(bad), bad);
    ok("An unmatched species still says fix in Setup", /isn't matched/.test(unm) && /fix in Setup/.test(unm), unm);
    const bar = all.find(x => /roll.* to next month/.test(x)) || "";
    const nSize = OLDDB ? 2 : 1;
    ok("The roll-over bar names both: one to match in Setup, the size on the work order", /1 sheet to match in Setup/.test(bar)
       && new RegExp(`${nSize} sheets? whose size needs fixing on the work order`).test(bar), bar);
    ok("Match in Setup is offered for the species", !!(await p.$('.robar [data-go="setup"]')));
    const page = (await p.textContent("#app")).replace(/\s+/g, " ");
    ok("Close says what's left in the same words", new RegExp(`${nSize} sheets? whose size needs fixing on the work order`).test(page), page.slice(0, 400));
    ok("No step says the size needs Setup", !/needs? Setup/.test(page));

    await p.click('[data-go="setup"]'); await settle(p);
    const setup = (await p.textContent("#app")).replace(/\s+/g, " ");
    ok("Setup's banner says left out until fixed, not until matched", /left out of the scrap rate until fixed/.test(setup) && !/until matched/.test(setup), setup.slice(0, 300));

    // the species matched: only the size is left, and Match in Setup goes
    await rpcAs("luke", "set_species_match", { p_wo_species: "Zebrawoodish", p_inventory_species: "Maple", p_leave_out: false });
    all = await rows();
    const bar2 = all.find(x => /roll.* to next month/.test(x)) || "";
    ok("With the species matched, the bar names only the size and offers no Match in Setup",
       !/match in Setup/i.test(bar2) && /whose size needs fixing on the work order/.test(bar2) && !(await p.$('.robar [data-go="setup"]')), bar2);
    await p.click('[data-tab="results"]').catch(() => {}); await settle(p);
    const res = (await p.textContent("#app")).replace(/\s+/g, " ");
    ok("Results' banner doesn't send a size to Setup", /left out of 0-scrap/.test(res) && !/fixed in Setup/.test(res), (res.match(/left out of 0-scrap.{0,200}/) || [""])[0]);
    ok("No page errors", s.errs.length === 0, s.errs.slice(0, 3).join(" | "));
    await s.ctx.close(); await browser.close();
  } catch (e) { ok("the run finished", false, e.stack); }
  server.close(); await admin.end().catch(() => {});
  console.log(`\n${pass} PASS, ${fail} FAIL`); process.exit(fail ? 1 : 0);
})();
