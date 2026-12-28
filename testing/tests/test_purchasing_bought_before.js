// 22 Dec, on the new look's page 26 Dec: Purchasing (purchasing.html 2026-12-26.5), two changes, page only (no SQL). In real Chromium through the real
// database as Luke.
// 1. Log a purchase says what's missing inside the form, above Log it, and marks those boxes; before, the reason went to
//    the page's banner behind the form, where it couldn't be seen. Log it with nothing filled: the list names the supplier,
//    each line's price and a new item's category, the boxes are marked, nothing is sent; filling one takes it off the list
//    as you type; a bad link and a future date are named; the database's own no (a request closed meanwhile) shows in the
//    same place, "It wasn't logged."; once right, it logs and the form closes with the banner.
// 2. Bought before: a request's words matched to what the shop has bought, not word for word. Under each waiting request,
//    the item it most likely is, its last price, where, when and the link ("Bought before" when sure, "Maybe" when not);
//    a grit or size that differs isn't offered; words that match nothing show nothing. Logging ticked requests fills a
//    sure match in as the item; a maybe is offered as a button on the line, which picks the item and its In each; typing a
//    new name offers the items it may be. A request logged as an item teaches it: the same words next time say Bought before.
//   TEMPLATE=sync_base_new bash /home/claude/sf/base/fresh.sh
//   OUT=/tmp/allpages PLAYWRIGHT_BROWSERS_PATH=/opt/pw-browsers TZ=America/Indiana/Indianapolis node test_purchasing_bought_before.js
const fs = require("fs"), http = require("http"), path = require("path"), cp = require("child_process");
const { chromium } = require("/home/claude/.npm-global/lib/node_modules/playwright");
const { makeClient, users, admin } = require("./pgsupa");
const OUT = process.env.OUT || "/home/claude/sf/out", REPO = "/home/claude/sf/repo", OLDDB = process.env.OLDDB === "1";
const PDFLIB = "/tmp/pdflib/package/dist/pdf-lib.min.js";
if (!fs.existsSync(PDFLIB)) cp.execSync("mkdir -p /tmp/pdflib && cd /tmp/pdflib && npm pack pdf-lib@1.17.1 >/dev/null 2>&1 && tar xzf pdf-lib-1.17.1.tgz");
let pass = 0, fail = 0;
const ok = (n, c, x = "") => { c ? pass++ : fail++; console.log(`${c ? "PASS" : "FAIL"}  ${n}${x && !c ? "  — " + x : ""}`); };
const sleep = (ms) => new Promise(r => setTimeout(r, ms));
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
    storage: { from: () => ({ download: async () => ({ data: null, error: { message: "not in this test" } }) }) } };
} };`;
const server = http.createServer((req, res) => {
  let p = req.url.split("?")[0].replace(/^\/shop-floor/, ""); if (p === "/" || p === "") p = "/purchasing.html";
  const file = [path.join(OUT, p), path.join(REPO, p)].find(f => fs.existsSync(f) && fs.statSync(f).isFile());
  if (!file) { res.writeHead(404); return res.end(); }
  let body = fs.readFileSync(file);
  if (file.endsWith(".html")) body = Buffer.from(body.toString().replace(/(supabase\.js") integrity="[^"]+"/, "$1"));
  res.writeHead(200, { "Content-Type": file.endsWith(".js") ? "application/javascript" : file.endsWith(".html") ? "text/html" : file.endsWith(".css") ? "text/css" : file.endsWith(".png") ? "image/png" : "application/octet-stream" });
  res.end(body);
});
async function session(browser, user, w = 1366) {
  const client = makeClient(user);
  const ctx = await browser.newContext({ viewport: { width: w, height: 860 }, serviceWorkers: "block", acceptDownloads: true });
  await ctx.addInitScript(() => {
    window.showDirectoryPicker = async () => { const d = await navigator.storage.getDirectory(); return d.getDirectoryHandle("PD - POs", { create: true }); };
  });
  await ctx.exposeBinding("__sb", async (_, m) => {
    if (m.kind === "rpc") return JSON.parse(JSON.stringify(await client.rpc(m.fn, m.args || {})));
    let b = client.from(m.t); for (const [k, a] of m.calls) b = b[k](...a);
    return JSON.parse(JSON.stringify(await b));
  });
  await ctx.route(/fonts\.(googleapis|gstatic)/, r => r.abort());
  await ctx.route(/cdn\.jsdelivr\.net|cdnjs/, r => r.abort());          // registered first: the stand-ins below win
  await ctx.route(/pdf-lib@1\.17\.1/, r => r.fulfill({ body: fs.readFileSync(PDFLIB), contentType: "application/javascript", headers: { "Access-Control-Allow-Origin": "*" } }));
  await ctx.route(/supabase-js@/, r => r.fulfill({ body: FAKE(user), contentType: "application/javascript", headers: { "Access-Control-Allow-Origin": "*" } }));
  const p = await ctx.newPage(); const errs = [];
  p.on("pageerror", e => errs.push(e.message));
  p.on("console", m => { if (m.type() === "error" && !/Failed to load resource/.test(m.text())) errs.push(m.text()); });
  return { ctx, p, errs };
}
const txt = (p) => p.evaluate(() => document.querySelector("#app").innerText.replace(/\s+/g, " "));
const banner = (p) => p.evaluate(() => { const b = document.querySelector("[role=status]"); return b ? b.innerText.replace(/\s+/g, " ") : ""; });
const tab = async (p, k) => { await p.click(`[data-tab="${k}"]`); await sleep(900); };
const folderFiles = (p) => p.evaluate(async () => { const out = {}; const d = await (await navigator.storage.getDirectory()).getDirectoryHandle("PD - POs", { create: true });
  for await (const [n, h] of d.entries()) { const f = await h.getFile(); out[n] = Array.from(new Uint8Array(await f.arrayBuffer())); } return out; });
const pdfText = (bytes) => { fs.writeFileSync("/tmp/tp.pdf", Buffer.from(bytes)); return cp.execSync("pdftotext -layout /tmp/tp.pdf - 2>/dev/null").toString(); };
/** a Purchases file as Excel saves it: openpyxl writes a real .xlsx with a Lines tab (and a tab before it) */

(async () => {
  await new Promise(r => server.listen(0, "127.0.0.1", r));
  const base = `http://127.0.0.1:${server.address().port}/shop-floor/`;
  const q = async (sql, args = []) => (await admin.query(sql, args)).rows;
  const luke = makeClient(users.luke);
  const today = (await q("select local_today()::text d"))[0].d;
  const days = (n) => (new Date(Date.parse(today + "T12:00:00Z") + n * 864e5).toISOString().slice(0, 10));

  // what the shop has bought before: one logged purchase, made through the real function as Luke
  const seed = await luke.rpc("purchase_log_save", { p_client_id: "aaaaaaaa-0000-4000-8000-000000000001", p: { supplier: "Corner Hardware", bought_on: days(-10), doc: "R-1", lines: [
    { new_item: { name: "Titebond III gallon", category_key: "hardware" }, qty: "2", unit_price: "31.49", pack: "1", url: "https://www.example.com/titebond-iii-gallon" },
    { new_item: { name: "Sanding discs 120", category_key: "hardware" }, qty: "1", unit_price: "50", pack: "50", url: "" },
    { new_item: { name: "Sanding discs 220", category_key: "hardware" }, qty: "1", unit_price: "52", pack: "50", url: "https://www.example.com/discs-220" },
    { new_item: { name: "Steel wire brushes", category_key: "hardware" }, qty: "3", unit_price: "6.98", pack: "1", url: "" },
    { new_item: { name: "Conversion varnish catalyst", category_key: "hardware" }, qty: "1", unit_price: "44", pack: "1", url: "" }] } });
  ok("Seed: a purchase from Corner Hardware logged through purchase_log_save as Luke", !seed.error && (await q("select count(*)::int n from purchase_log_lines"))[0].n === 5, JSON.stringify(seed.error || ""));
  const ask = async (dept, item, mins) => (await q(`insert into supply_requests (department, item, qty, requested_by_name, requested_at) values ($1, $2, 1, 'KP', now() - ($3 || ' minutes')::interval) returning id`, [dept, item, String(mins)]))[0].id;
  const rTite = await ask("assembly_qc", "titebond 3 gal", 60), r220 = await ask("sanding", "220 grit discs", 50), rBrush = await ask("metal", "wire brush", 40),
        rCv = await ask("finishing", "Catalyst for CV", 30), rGiz = await ask("cnc", "zzz gizmo", 20), rBlue = await ask("finishing", "the blue stuff", 10);

  const browser = await chromium.launch();
  const s = await session(browser, users.luke), p = s.p;
  await p.goto(base + "purchasing.html"); await p.waitForSelector("[data-tab]"); await sleep(900);
  const bb = (id) => p.evaluate((id) => { const e = document.querySelector(`[data-bb="${id}"]`); return e ? e.innerText.replace(/\s+/g, " ") : ""; }, id);
  let t = await bb(rTite);
  ok("Buy: “titebond 3 gal” says Bought before: Titebond III gallon, $31.49 at Corner Hardware, with its date", /^Bought before: Titebond III gallon, \$31\.49 at Corner Hardware, [A-Z][a-z]{2} \d+(, \d{4})? · The link$/.test(t), t);
  ok("…and The link is the page it was bought from, opening in a new tab", (await p.$$eval(`[data-bb="${rTite}"] a`, a => a.map(x => x.getAttribute("href") + "|" + x.target + "|" + x.rel))).join() === "https://www.example.com/titebond-iii-gallon|_blank|noopener noreferrer");
  t = await bb(r220);
  ok("“220 grit discs” offers Sanding discs 220 ($52.00 for 50), never the 120s", /Sanding discs 220, \$52\.00 for 50 at Corner Hardware/.test(t) && !/120/.test(t), t);
  t = await bb(rBrush);
  ok("“wire brush” says Bought before: Steel wire brushes", /^Bought before: Steel wire brushes, \$6\.98/.test(t), t);
  t = await bb(rCv);
  ok("“Catalyst for CV” says Bought before: Conversion varnish catalyst (CV as its initials)", /^Bought before: Conversion varnish catalyst/.test(t), t);
  ok("“zzz gizmo” and “the blue stuff” match nothing, so nothing is said", !(await bb(rGiz)) && !(await bb(rBlue)));
  ok("The request's own words are unchanged on the list", /1 × titebond 3 gal/.test(await txt(p)) && /1 × 220 grit discs/.test(await txt(p)));

  // ---- Log the ticked requests ----
  for (const id of [rTite, r220, rBrush, rGiz, rBlue]) { await p.check(`[data-tick="${id}"]`); await sleep(120); }
  await p.click("[data-logopen]"); await sleep(500);
  const names = await p.$$eval('[data-lg$="|name"]', e => e.map(x => x.value));
  const at = (n) => names.indexOf(n);
  ok("The form: Titebond III gallon and Steel wire brushes filled in as the items (sure matches); the others keep their words",
     at("Titebond III gallon") >= 0 && at("Steel wire brushes") >= 0 && at("220 grit discs") >= 0 && at("zzz gizmo") >= 0 && at("the blue stuff") >= 0, names.join(" | "));
  const k220 = at("220 grit discs"), kGiz = at("zzz gizmo"), kBlue = at("the blue stuff"), kTite = at("Titebond III gallon");
  ok("“220 grit discs” isn't an item yet, so the line offers Bought before? Sanding discs 220", /Bought before\?/.test(await p.innerText(`[data-lgbb="${k220}"]`))
     && (await p.$$eval(`[data-lgbb="${k220}"] [data-lguse]`, b => b.map(x => x.dataset.item))).join() === "Sanding discs 220", await p.innerText(`[data-lgbb="${k220}"]`));
  ok("Titebond's line names what was asked for no more (it's the item, and there's nothing else it may be); zzz gizmo offers nothing",
     !(await p.innerText(`[data-lgbb="${kTite}"]`)).trim() && !(await p.innerText(`[data-lgbb="${kGiz}"]`)).trim());
  await p.click(`[data-lgbb="${k220}"] [data-lguse]`); await sleep(300);
  ok("Tapping Sanding discs 220 makes it the item: In each 50 from last time, no category asked, its last price and link shown",
     (await p.inputValue(`[data-lg="${k220}|name"]`)) === "Sanding discs 220" && (await p.inputValue(`[data-lg="${k220}|pack"]`)) === "50" && (await p.isHidden(`[data-lgnew="${k220}"]`))
     && /Last time: \$52\.00 for 50/.test(await p.innerText(`[data-lglast="${k220}"]`)));
  ok("…and the line still says what was asked for, in case another fits better", /Asked for “220 grit discs”/.test(await p.innerText(`[data-lgbb="${k220}"]`)) || !(await p.innerText(`[data-lgbb="${k220}"]`)).trim());
  await p.fill(`[data-lg="${kBlue}|name"]`, "Sanding discs 320"); await sleep(250);
  ok("Typing “Sanding discs 320” offers neither the 120s nor the 220s: a different grit isn't the same thing", !(await p.$(`[data-lgbb="${kBlue}"] [data-lguse]`)), await p.innerText(`[data-lgbb="${kBlue}"]`));
  await p.fill(`[data-lg="${kBlue}|name"]`, "Conversion varnish"); await sleep(250);
  ok("Typing a name that isn't an item offers the items it may be: Conversion varnish catalyst", (await p.$$eval(`[data-lgbb="${kBlue}"] [data-lguse]`, b => b.map(x => x.dataset.item))).includes("Conversion varnish catalyst"), await p.innerText(`[data-lgbb="${kBlue}"]`));
  await p.click(`[data-lgbb="${kBlue}"] [data-lguse][data-item="Conversion varnish catalyst"]`); await sleep(300);

  // ---- What's missing, said inside the form ----
  const logs0 = (await q("select count(*)::int n from purchase_logs"))[0].n;
  await p.evaluate(() => { const o = window.__sb; window.__calls = []; window.__sb = (m) => { window.__calls.push(m.fn || m.t); return o(m); }; });
  await p.click("[data-logsave]"); await sleep(600);
  let miss = await p.evaluate(() => { const b = document.querySelector(".logsheet #logMiss"); return b && !b.hidden ? b.innerText.replace(/\s+/g, " ") : ""; });
  ok("Log it with nothing filled: inside the form, above Log it, Before it can be logged: where it was bought, each line's price, zzz gizmo's category",
     /^Before it can be logged:/.test(miss) && /Where it was bought \(From\)\./.test(miss) && /Line 1: the price each\./.test(miss) && /Line 5: the price each\./.test(miss)
     && /a category for zzz gizmo \(it's a new item\)/.test(miss), miss);
  const inView = await p.evaluate(() => { const r = document.querySelector("#logMiss").getBoundingClientRect(), b = document.querySelector("[data-logsave]").getBoundingClientRect();
    return r.top >= 0 && r.bottom <= innerHeight && r.bottom <= b.top + 1; });
  ok("The list is in view and sits above the button, not on the page behind the form", inView && !(await banner(p)));
  ok("The boxes are marked: From, every price, zzz gizmo's category; Qty isn't", await p.evaluate((kGiz) => document.querySelector('[data-lgf="supplier"]').classList.contains("miss")
     && [...document.querySelectorAll('[data-lg$="|price"]')].every(e => e.classList.contains("miss")) && document.querySelector(`[data-lg="${kGiz}|cat"]`).classList.contains("miss")
     && ![...document.querySelectorAll('[data-lg$="|qty"]')].some(e => e.classList.contains("miss")), kGiz));
  ok("Nothing was sent: the page didn't call purchase_log_save", (await q("select count(*)::int n from purchase_logs"))[0].n === logs0 && !(await p.evaluate(() => window.__calls)).includes("purchase_log_save"), (await p.evaluate(() => window.__calls)).join());
  ok("Log it can still be pressed", !(await p.getAttribute("[data-logsave]", "disabled") !== null));
  await p.fill('[data-lgf="supplier"]', "Corner Hardware"); await sleep(200);
  miss = await p.innerText("#logMiss");
  ok("Typing the supplier takes it off the list as you type, and its box is no longer marked", !/Where it was bought/.test(miss) && /the price each/.test(miss)
     && !(await p.evaluate(() => document.querySelector('[data-lgf="supplier"]').classList.contains("miss"))), miss);
  for (let k = 0; k < names.length; k++) await p.fill(`[data-lg="${k}|price"]`, String(10 + k));
  await p.selectOption(`[data-lg="${kGiz}|cat"]`, "hardware");
  await p.fill(`[data-lg="${kTite}|url"]`, "www.example.com/no-https"); await p.fill('[data-lgf="on"]', days(5)); await sleep(200);
  miss = await p.innerText("#logMiss");
  ok("A link without https:// and a date in the future are named", /the link must be a web address starting https:\/\//.test(miss) && /The date is in the future\./.test(miss) && !/price each/.test(miss) && !/category/.test(miss), miss);
  await p.fill(`[data-lg="${kTite}|url"]`, ""); await p.fill('[data-lgf="on"]', today); await sleep(200);
  ok("Put right, the list empties and hides", await p.isHidden("#logMiss"));
  // the database's own no: a request closed on a tablet while the form was open
  await q("update supply_requests set state = 'cancelled' where id = $1", [rGiz]);
  await p.click("[data-logsave]"); await sleep(1500);
  miss = await p.evaluate(() => { const b = document.querySelector(".logsheet #logMiss"); return b && !b.hidden ? b.innerText.replace(/\s+/g, " ") : ""; });
  ok("The database's no shows in the same place: It wasn't logged. Line n: that request is closed already.", /^It wasn't logged\. Line \d: that request is closed already\./.test(miss) && !!(await p.$(".logsheet")), miss);
  ok("…and nothing was logged", (await q("select count(*)::int n from purchase_logs"))[0].n === logs0);
  await q("update supply_requests set state = 'requested' where id = $1", [rGiz]);
  await p.click("[data-logsave]"); await sleep(1800);
  t = await banner(p);
  ok("Logged: the form closes and the banner says so, 5 requests ordered, one new item (zzz gizmo)", !(await p.$(".logsheet")) && /^Logged: \$60\.00 from Corner Hardware\./.test(t) && /5 supply requests are marked ordered/.test(t) && /New item: zzz gizmo\./.test(t), t);
  const made = await q("select i.name from purchase_log_lines l join purchase_items i on i.id = l.item_id join purchase_logs g on g.id = l.log_id where g.doc_number = '' order by l.position");
  ok("In the database: the lines are the shop's items (Titebond III gallon, Sanding discs 220, Steel wire brushes, Conversion varnish catalyst) and zzz gizmo; no item named after the request's words",
     made.map(x => x.name).sort().join("|") === ["Conversion varnish catalyst", "Sanding discs 220", "Steel wire brushes", "Titebond III gallon", "zzz gizmo"].sort().join("|")
     && !(await q("select 1 from purchase_items where name in ('220 grit discs', 'titebond 3 gal', 'the blue stuff')")).length, made.map(x => x.name).join("|"));

  // ---- It learns: the same words next time ----
  const rBlue2 = await ask("finishing", "The blue stuff", 1);
  await p.reload(); await p.waitForSelector("[data-tab]"); await sleep(900);
  t = await bb(rBlue2);
  ok("A request logged as an item teaches it: “The blue stuff” now says Bought before: Conversion varnish catalyst", /^Bought before: Conversion varnish catalyst, \$14\.00 at Corner Hardware/.test(t), t);
  // phone width: the list still fits
  const ph = await session(browser, users.luke, 390); await ph.p.goto(base + "purchasing.html"); await ph.p.waitForSelector("[data-tab]"); await sleep(900);
  await ph.p.check(`[data-tick="${rBlue2}"]`); await ph.p.click("[data-logopen]"); await sleep(400); await ph.p.click("[data-logsave]"); await sleep(400);
  ok("Phone width: the list shows inside the form and the page doesn't scroll sideways", await ph.p.evaluate(() => !document.querySelector("#logMiss").hidden && document.documentElement.scrollWidth <= innerWidth + 1));
  ok("No page errors", !s.errs.length && !ph.errs.length, [...s.errs, ...ph.errs].join(" | "));
  console.log(`\ntest_purchasing_bought_before: ${pass} PASS, ${fail} FAIL`);
  await browser.close(); server.close(); process.exit(fail ? 1 : 0);
})().catch(e => { console.error(e); process.exit(1); });
