// 21 Dec, on the new look's Operations 26 Dec (office.html 2026-12-26.5, monday_status.sql): Statuses for Monday, in Chromium, as Luke through
// the login path, with the stand-in Orders board (helpers/monday_board_standin.py) as Monday.
//   - the section under Needs you, never folded, and the menu's number (one, however long the list); steps forward ticked, a step back not, with why
//   - Send 2 to Monday: the board gets nothing until the timer's run, then exactly those; the line On their way, then the folded list
//   - Leave Monday as it is; one Monday refuses, in words, and Try again; Untick all / Tick all; a job's name opens its page
//   - by itself; switched off: no section, no folded list; the sync broken: it says nothing new is asked
//   - at the test address on a database marked test: it says nothing is sent, and Monday is never called
//   - on a phone's width nothing runs off the side
//   - OLDDB=1: the new page on a database without the file, no section and nothing broken; OLDPAGES=1: the page now live on the new one
//   OUT=<folder with every page>  SHOTS=<folder for screenshots>
//   PLAYWRIGHT_BROWSERS_PATH=/opt/pw-browsers TZ=America/Indiana/Indianapolis node test_monday_status_page.js   (seeded sync)
const fs = require("fs"), http = require("http"), path = require("path"), cp = require("child_process");
const { chromium } = require("/home/claude/.npm-global/lib/node_modules/playwright");
const { makeClient, users, admin } = require("./pgsupa");
const SF = "/home/claude/sf", OUT = process.env.OUT || SF + "/out", REPO = SF + "/repo", SHOTS = process.env.SHOTS, OLDDB = !!process.env.OLDDB, OLDPAGES = !!process.env.OLDPAGES;
if (SHOTS) fs.mkdirSync(SHOTS, { recursive: true });
let pass = 0, fail = 0;
const ok = (n, c, x = "") => { c ? pass++ : fail++; console.log(`${c ? "PASS" : "FAIL"}  ${n}${x && !c ? "  — " + x : ""}`); };
const FAKE = (user) => `window.supabase = { createClient: () => {
  const call = (m) => window.__sb(m);
  const builder = (t) => { const calls = []; const p = new Proxy({}, { get(_, k) {
      if (k === "then") return (res, rej) => call({ kind: "from", t, calls }).then(res, rej);
      if (typeof k === "symbol") return undefined;
      return (...a) => { calls.push([k, a]); return p; }; } }); return p; };
  return { auth: { getSession: async () => ({ data: { session: { user: ${JSON.stringify(user)} } } }), signOut: async () => ({}), onAuthStateChange: () => ({ data: { subscription: { unsubscribe() {} } } }),
                   signInWithPassword: async () => ({ data: null, error: { message: "not here" } }) },
    from: builder, rpc: (fn, args) => call({ kind: "rpc", fn, args }),
    storage: { from: () => ({ download: async () => ({ data: null, error: { message: "no" } }), createSignedUrl: async () => ({ data: null, error: { message: "no" } }), upload: async () => ({ data: null, error: { message: "no" } }) }) } };
} };`;
const FONTS = SF + "/node_modules/@fontsource", face = (f, w) => `<link rel="stylesheet" href="/fonts/${f}/${w}.css">`;
const server = http.createServer((req, res) => {
  let p = req.url.split("?")[0].split("#")[0];
  if (p.startsWith("/fonts/")) { const f = path.join(FONTS, p.slice(7)); if (!fs.existsSync(f)) { res.writeHead(404); return res.end(); }
    res.writeHead(200, { "Content-Type": f.endsWith(".css") ? "text/css" : "font/woff2" }); return res.end(fs.readFileSync(f)); }
  p = p.replace(/^\/shop-floor(-test)?/, ""); if (p === "/" || p === "") p = "/office.html";
  const file = [path.join(OLDPAGES ? REPO : OUT, p), path.join(REPO, p)].find(f => fs.existsSync(f) && fs.statSync(f).isFile());
  if (!file) { res.writeHead(404); return res.end(); }
  let body = fs.readFileSync(file);
  if (file.endsWith(".html")) body = Buffer.from(body.toString().replace(/(supabase\.js") integrity="[^"]+"/, "$1")
    .replace(/<link[^>]*fonts\.googleapis[^>]*>/, [400, 500, 600, 700].map(w => face("barlow", w)).join("") + [600, 700].map(w => face("barlow-condensed", w)).join("")));
  res.writeHead(200, { "Content-Type": file.endsWith(".js") ? "application/javascript" : file.endsWith(".css") ? "text/css" : file.endsWith(".html") ? "text/html" : "application/octet-stream" }); res.end(body);
});
const W = "http://127.0.0.1:8766/";
const g = async (p) => (await fetch(W + p)).text();
const q = async (sql, args = []) => (await admin.query(sql, args)).rows;
const run = async () => (await q("select monday_status_run($1) r", [W]))[0].r;
const WOOD = "color_mkxk9za2", IDS = { "PROJ-00418": 13060952631, "PROJ-00099": 11462549625, "PROJ-00501": 14000000001, "PROJ-00502": 14000000002 };

(async () => {
  let board = null;
  await new Promise(r => server.listen(0, "127.0.0.1", r));
  const root = `http://127.0.0.1:${server.address().port}`;
  const browser = await chromium.launch();
  const open = async (at = "shop-floor", width = 1366) => {
    const client = makeClient(users.luke);
    const ctx = await browser.newContext({ viewport: { width, height: 900 }, serviceWorkers: "block" });
    await ctx.addInitScript(() => { for (const k of ["sfo_pin", "sfo_pin-test"]) if (!localStorage.getItem(k)) localStorage.setItem(k, JSON.stringify({ none: true })); });
    await ctx.exposeBinding("__sb", async (_, m) => { if (m.kind === "rpc") return JSON.parse(JSON.stringify(await client.rpc(m.fn, m.args || {})));
      let b = client.from(m.t); for (const [k, a] of m.calls) b = b[k](...a); return JSON.parse(JSON.stringify(await b)); });
    await ctx.route(/fonts\.(googleapis|gstatic)/, r => r.abort()); await ctx.route(/cdn\.jsdelivr\.net|cdnjs/, r => r.abort());
    await ctx.route(/supabase-js@/, r => r.fulfill({ body: FAKE(users.luke), contentType: "application/javascript", headers: { "Access-Control-Allow-Origin": "*" } }));
    const p = await ctx.newPage(); const errs = []; p.on("pageerror", e => errs.push(e.message));
    const load = async () => { await p.goto(`${root}/${at}/office.html`); await p.waitForFunction(() => document.querySelector("#opsarrow") && /Operations/.test((document.querySelector("main h1") || {}).innerText || ""), null, { timeout: 20000 }); await p.waitForTimeout(400); };
    await load(); return { ctx, p, errs, load };
  };
  const text = (p, sel) => p.$eval(sel, e => e.innerText.replace(/\s+/g, " ")).catch(() => "");

  if (OLDDB || OLDPAGES) {
    const has = (await q("select to_regprocedure('monday_status_list()') is not null as y"))[0].y;
    if (OLDDB && has) console.log("SKIP  the new page on a database without monday_status.sql: it's live now (shown 21 Dec 2026)");
    else if (!OLDDB && /monday_status_list/.test(fs.readFileSync(`${OUT}/office.html`, "utf8"))) console.log("SKIP  the page before Statuses for Monday on the new database: the page with them is the live one since 28 Dec (last shown 27 Dec 2026)");
    else {
      if (has) await q("select monday_status_switch('approve')");
      const { p, errs } = await open();
      ok(OLDDB ? "The new page on a database without the file: Operations opens as before, no section, no folded list, no error" : "The page now live on the new database: Operations opens as before",
         !(await p.$("#need-mst")) && !/Statuses for Monday/.test(await text(p, "main")) && /Operations/.test(await text(p, "main h1")) && !errs.length && !/isn't in the database yet/.test(await text(p, "main")), errs.join(" | "));
    }
    console.log(`\n${pass} passed, ${fail} failed`); await browser.close(); server.close(); await admin.end(); process.exit(fail ? 1 : 0);
  }

  try { await g("calls"); } catch (e) { board = cp.spawn("python3", [SF + "/base/monday_board_standin.py"], { env: { ...process.env, PORT: "8766" }, stdio: "ignore" }); await new Promise(r => setTimeout(r, 1500)); }
  const setBoard = async () => { await g("mode?m=ok");
    for (const [n, i] of Object.entries(IDS)) await g(`put?id=${i}&name=${n}%20Job`);
    await g(`set?id=${IDS["PROJ-00418"]}&col=${WOOD}&val=CNC`); await g(`set?id=${IDS["PROJ-00099"]}&col=${WOOD}&val=CNC`); await g(`set?id=${IDS["PROJ-00099"]}&col=color_mkvyy10r&val=No%20Metal`);
    await g(`set?id=${IDS["PROJ-00501"]}&col=${WOOD}&val=Finishing`); await g(`set?id=${IDS["PROJ-00502"]}&col=${WOOD}&val=Milling`);
    await q("select vault.create_secret('a-token', 'monday_token') where not exists (select 1 from vault.decrypted_secrets where name = 'monday_token')");
    await q("select setup_monday_columns($1)", [W]); await q("select run_monday_sync($1)", [W]); await g("reset"); };
  await setBoard();

  let { p, errs, load, ctx } = await open();
  ok("Switched off (live's start): no section, no folded list", !(await p.$("#need-mst")) && !/Statuses for Monday/.test(await text(p, "main")));
  const badge = async () => Number(await p.$eval('.leftmenu [data-tab="tasks"] .badge', e => e.textContent).catch(() => 0));
  const before = await badge();
  await q("select monday_status_switch('approve')"); await run(); await load();
  let t = await text(p, "#need-mst");
  ok("On: Statuses for Monday, 3 waiting, all of them in sight under Needs you, and one on the menu's number", /^Statuses for Monday 3 /.test(t) && (await badge()) === before + 1 && await p.evaluate(() => { const s = document.querySelector("#need-mst"), h = [...document.querySelectorAll("main h2")].find(x => x.textContent === "Needs you"); return !!h && !!(h.compareDocumentPosition(s) & 4) && !s.closest("details") && !s.querySelector("details") && s.querySelectorAll("[data-msttick]").length === 3; }), t.slice(0, 200) + ` badge ${before} → ${await badge()}`);
  ok("Nothing needs you isn't said over them", !/Nothing needs you/.test(await text(p, "main")));
  ok("Each says the job by its number, the status now and what it would become, then its name and the counts behind it", /PROJ-00418 Wood Status: CNC → Sanding Job · /.test(t) && /Wood Status: CNC → Sanding/.test(t) && /Milling 20 of 20, CNC 20 of 20, Sanding 5 of 20/.test(t), t);
  ok("The step back is under Look at these first, with why", /Look at these first PROJ-00501 Wood Status: Finishing → Sanding Job · (due [^·]+ · )?Monday is further along than the floor's counts/.test(t) && t.indexOf("Look at these first") < t.indexOf("Steps forward") && t.indexOf("Steps forward") < t.indexOf("PROJ-00418"), t);
  const ticks = await p.$$eval("[data-msttick]", els => els.map(e => e.getAttribute("aria-label").slice(5, 10) + ":" + e.checked));
  ok("Steps forward are ticked, the one to look at isn't: Send 2 to Monday", ticks.sort().join(" ") === "00418:true 00501:false 00502:true" && (await text(p, "[data-mstsend]")) === "Send 2 to Monday", ticks.join(" ") + " " + (await text(p, "[data-mstsend]")));
  ok("It says marking Assembly/QC Done stays with the manager", /Marking Assembly\/QC Done stays with you, in Monday/.test(t));
  if (SHOTS) { await p.$eval("#need-mst", e => e.scrollIntoView()); await p.screenshot({ path: `${SHOTS}/mst-live.png` }); }
  await p.click("[data-mstall]"); ok("Untick all: nothing to press", (await text(p, "[data-mstsend]")) === "Nothing ticked" && await p.$eval("[data-mstsend]", e => e.disabled));
  await p.click("[data-mstall]"); ok("Tick all takes the one to look at too", (await text(p, "[data-mstsend]")) === "Send 3 to Monday");
  await p.click('[data-msttick][aria-label^="PROJ-00501"]');
  await p.click("[data-mstsend]"); await p.waitForFunction(() => /approved, going to Monday/.test((document.querySelector("#need-mst") || {}).innerText || ""), null, { timeout: 10000 }).catch(() => {});
  t = await text(p, "#need-mst");
  ok("Send 2: said beside the list, and shown on their way; nothing has gone yet", /2 approved\. They go to Monday within five minutes\./.test(t) && /2 approved, going to Monday within five minutes PROJ-00418 .*Wood Status: CNC → Sanding.* PROJ-00502 .*Wood Status: Milling → Sanding/.test(t) && (await g("writes")) === "", t);
  await run(); await load();
  ok("The timer's run sends exactly those two", (await g("writes")).split("\n").sort().join("|") === [`${IDS["PROJ-00418"]} ${WOOD} Sanding`, `${IDS["PROJ-00502"]} ${WOOD} Sanding`].sort().join("|"), await g("writes"));
  await p.click('details[data-keep="mst"] summary');
  t = await text(p, 'details[data-keep="mst"]');
  ok("They move to the folded list, with who approved them", /last 30 days \(2\)/.test(t) && /PROJ-00418 [^“]*Wood Status: “CNC” → “Sanding”\. Sent, approved by Luke H\./.test(t), t);
  // Monday refuses the login; Try again
  await p.click('[data-msttick][aria-label^="PROJ-00501"]'); await p.click("[data-mstsend]"); await p.waitForFunction(() => /1 approved/.test(document.querySelector("#need-mst").innerText), null, { timeout: 10000 }).catch(() => {});
  await g("mode?m=perm"); await run(); await load(); t = await text(p, "#need-mst");
  ok("Monday refuses the app's login: Monday didn't take these, in words", /Monday didn't take these/.test(t) && /Not sent\. Monday's login for the app isn't allowed to change this/.test(t), t);
  if (SHOTS) { await p.$eval("#need-mst", e => e.scrollIntoView()); await p.screenshot({ path: `${SHOTS}/mst-refused.png` }); }
  await g("mode?m=ok"); await p.click("[data-mstretry]"); await p.waitForFunction(() => /on|going to Monday within/.test(document.querySelector("#need-mst").innerText) && !document.querySelector("[data-mstretry]"), null, { timeout: 10000 }).catch(() => {});
  await run(); ok("Try again sends it", new RegExp(`${IDS["PROJ-00501"]} ${WOOD} Sanding`).test(await g("writes")), await g("writes"));
  // leave one
  await g(`set?id=${IDS["PROJ-00502"]}&col=${WOOD}&val=Done`); await q("select run_monday_sync($1)", [W]); await run(); await load(); t = await text(p, "#need-mst");
  ok("Changed by hand in Monday since: it says so", /Someone changed this in Monday after the app set it to Sanding/.test(t), t);
  await p.click("[data-mstleave]"); await p.waitForFunction(() => !document.querySelector("#need-mst"), null, { timeout: 10000 }).catch(() => {});
  await run(); await load();
  ok("Leave Monday as it is: gone, not asked again, and Monday untouched", !(await p.$("#need-mst")) && (await g(`get?id=${IDS["PROJ-00502"]}&col=${WOOD}`)) === "Done" && (await badge()) === before);
  // by itself, and the sync broken
  await g(`set?id=${IDS["PROJ-00418"]}&col=${WOOD}&val=Done`); await q("select run_monday_sync($1)", [W]); await q("select monday_status_switch('auto')"); await run();
  await q("update monday_sync_log set run_at = run_at - interval '3 hours'"); await load(); t = await text(p, "#need-mst");
  ok("By itself: it says plain steps go without asking, and these wait; the sync broken: nothing new is asked", /Plain steps forward go to Monday by themselves\. These wait for you/.test(t) && /hasn't been read in the last hour/.test(t), t);
  await p.click('#need-mst [data-openjob]'); await p.waitForSelector("[data-jobback]", { timeout: 10000 }).catch(() => {});
  ok("The PROJ number opens the job", !!(await p.$("[data-jobback]")));
  ok("No page errors", !errs.length, errs.join(" | ")); await ctx.close();
  // a phone's width
  ({ p, errs, load, ctx } = await open("shop-floor", 390));
  const over = await p.evaluate(() => { const s = document.querySelector("#need-mst").getBoundingClientRect(); return [...document.querySelectorAll("#need-mst *")].filter(e => e.getBoundingClientRect().right > innerWidth + 1).length + (s.right > innerWidth + 1 ? 1 : 0); });
  ok("On a phone's width nothing runs off the side", over === 0, over + " elements past the edge");
  for (const w of [390, 800]) { await p.setViewportSize({ width: w, height: 900 }); await p.waitForTimeout(200);
    const r = await p.evaluate(() => { const m = document.querySelector("#need-mst .nrow .main"), t = document.querySelector("#need-mst [data-msttick]"), a = m.getBoundingClientRect(), b = t.getBoundingClientRect(); return { words: Math.round(a.width), beside: b.right <= a.left && b.top < a.bottom && b.bottom > a.top }; });
    ok(`At ${w} px the words have the room and the tick is beside them`, r.words > 250 && r.beside, JSON.stringify(r)); }
  await p.setViewportSize({ width: 390, height: 900 }); await p.waitForTimeout(200);
  if (SHOTS) { await p.$eval("#need-mst", e => e.scrollIntoView()); await p.screenshot({ path: `${SHOTS}/mst-phone.png` }); }
  await ctx.close();
  // the test address, a database marked test
  await q("delete from monday_status_changes where true"); await q("insert into database_site (one, site) values (true, 'test') on conflict do nothing"); await setBoard(); await q("select monday_status_switch('approve')"); await run(); await g("reset");
  ({ p, errs, load, ctx } = await open("shop-floor-test")); t = await text(p, "#need-mst");
  const b = await text(p, "[data-mstsend]");
  ok("At the test address it says nothing here is ever sent, and the button says test", /This is the test app: nothing here is ever sent to Monday/.test(t) && /^Approve \d+ \(test\)$/.test(b), t.slice(0, 260) + " | " + b);
  if (SHOTS) { await p.$eval("#need-mst", e => e.scrollIntoView()); await p.screenshot({ path: `${SHOTS}/mst-test.png` }); }
  await p.click("[data-mstsend]"); await p.waitForFunction(() => /approved, moving to the folded list/.test((document.querySelector("#need-mst") || {}).innerText || ""), null, { timeout: 10000 }).catch(() => {});
  await run(); await load(); await p.click('details[data-keep="mst"] summary'); t = await text(p, 'details[data-keep="mst"]');
  ok("Approved there: Monday is never called, and the folded list says what it would have sent", (await g("calls")) === "0" && /The test app would have sent it; nothing went to Monday/.test(t), (await g("calls")) + " calls; " + t);
  ok("No page errors at the test address", !errs.length, errs.join(" | "));

  console.log(`\n${pass} passed, ${fail} failed`);
  await browser.close(); server.close(); if (board) board.kill(); await admin.end(); process.exit(fail ? 1 : 0);
})().catch(e => { console.log("FAIL  the test stopped: " + e.stack); process.exit(1); });
