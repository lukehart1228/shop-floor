// 28 Dec (Luke), office.html and purchasing.html 2026-12-28.1 (pages only), in real Chromium through the real database: Operations'
// Needs you leads with handoffs and metal cut sheets as one list by days left (no date last, ten before it folds), then Arrow over
// its days, then supplies to order, then the rest; an issue from the floor stays above them. Purchasing in the menu carries the
// orange number while supply requests wait, and it follows what's ordered inside Purchasing without a reload.
//   TEMPLATE=sync_base_new bash /home/claude/sf/base/fresh.sh
//   PLAYWRIGHT_BROWSERS_PATH=/opt/pw-browsers TZ=America/Indiana/Indianapolis OUT=/tmp/allpages node test_ops_order.js
const fs = require("fs"), http = require("http"), path = require("path"), cp = require("child_process");
const { chromium } = require("/home/claude/.npm-global/lib/node_modules/playwright");
const { makeClient, users, admin } = require("./pgsupa");
const OUT = process.env.OUT || "/home/claude/sf/out", REPO = "/home/claude/sf/repo", OLDDB = process.env.OLDDB === "1";
const PDFLIB = "/tmp/pdflib/package/dist/pdf-lib.min.js";
if (!fs.existsSync(PDFLIB)) cp.execSync("mkdir -p /tmp/pdflib && cd /tmp/pdflib && npm pack pdf-lib@1.17.1 >/dev/null 2>&1 && tar xzf pdf-lib-1.17.1.tgz");
let pass = 0, fail = 0;
const ok = (n, c, x = "") => { c ? pass++ : fail++; console.log(`${c ? "PASS" : "FAIL"}  ${n}${x ? "  — " + x : ""}`); };
const sleep = (ms) => new Promise(r => setTimeout(r, ms));
const FAKE = (user) => `window.supabase = { createClient: () => {
  const call = (m) => window.__sb(m);
  const builder = (t) => { const calls = []; const p = new Proxy({}, { get(_, k) {
      if (k === "then") return (res, rej) => call({ kind: "from", t, calls }).then(res, rej);
      if (typeof k === "symbol") return undefined;
      return (...a) => { calls.push([k, a]); return p; }; } }); return p; };
  let session = { user: ${JSON.stringify(user)} };
  return { auth: { getSession: async () => ({ data: { session: localStorage.getItem("fake_signed_out") ? null : session } }),
                   signOut: async () => { localStorage.setItem("fake_signed_out", "1"); return {}; }, onAuthStateChange: () => ({ data: { subscription: { unsubscribe() {} } } }),
                   signInWithPassword: async () => ({ data: null, error: { message: "not here" } }) },
    from: builder, rpc: (fn, args) => call({ kind: "rpc", fn, args }),
    storage: { from: (b) => ({ download: async () => ({ data: null, error: { message: "not in this test" } }),
      createSignedUrl: async () => ({ data: null, error: { message: "not in this test" } }), upload: async () => ({ data: null, error: { message: "not in this test" } }) }) } };
} };`;

const server = http.createServer((req, res) => {
  let p = req.url.split("?")[0].replace(/^\/shop-floor/, ""); if (p === "/" || p === "") p = "/office.html";
  const file = [path.join(OUT, p), path.join(REPO, p)].find(f => fs.existsSync(f) && fs.statSync(f).isFile());
  if (!file) { res.writeHead(404); return res.end(); }
  let body = fs.readFileSync(file);
  if (file.endsWith(".html")) body = Buffer.from(body.toString().replace(/(supabase\.js") integrity="[^"]+"/, "$1"));
  res.writeHead(200, { "Content-Type": file.endsWith(".js") ? "application/javascript" : file.endsWith(".css") ? "text/css" : file.endsWith(".html") ? "text/html" : "application/octet-stream" });
  res.end(body);
});
async function session(browser, user) {
  const client = makeClient(user);
  const ctx = await browser.newContext({ viewport: { width: 1366, height: 860 }, serviceWorkers: "block" });
  await ctx.addInitScript(() => { if (!localStorage.getItem("sfo_pin")) localStorage.setItem("sfo_pin", JSON.stringify({ none: true })); });
  await ctx.exposeBinding("__sb", async (_, m) => {
    if (m.kind === "rpc") return JSON.parse(JSON.stringify(await client.rpc(m.fn, m.args || {})));
    let b = client.from(m.t); for (const [k, a] of m.calls) b = b[k](...a);
    return JSON.parse(JSON.stringify(await b));
  });
  await ctx.route(/fonts\.(googleapis|gstatic)/, r => r.abort());
  await ctx.route(/cdn\.jsdelivr\.net|cdnjs/, r => r.abort());          // (the last rule added wins in Playwright)
  await ctx.route(/pdf-lib@1\.17\.1/, r => r.fulfill({ body: fs.readFileSync(PDFLIB), contentType: "application/javascript", headers: { "Access-Control-Allow-Origin": "*" } }));
  await ctx.route(/supabase-js@/, r => r.fulfill({ body: FAKE(user), contentType: "application/javascript", headers: { "Access-Control-Allow-Origin": "*" } }));
  const p = await ctx.newPage(); const errs = [];
  p.on("pageerror", e => errs.push(e.message));
  p.on("framenavigated", () => {}); p.on("console", m => { if (m.type() === "error" && !/Failed to load resource/.test(m.text())) errs.push(m.text()); });
  return { ctx, p, errs };
}

(async () => {
  await new Promise(r => server.listen(0, "127.0.0.1", r));
  const base = `http://127.0.0.1:${server.address().port}/shop-floor/office.html`, SHOTS = process.env.SHOTS;
  const q = async (sql, args = []) => (await admin.query(sql, args)).rows;
  const browser = await chromium.launch();
  let s = await session(browser, users.luke), p = s.p;
  const load = async () => { await p.goto(base); await p.waitForSelector(".menu [data-tab]", { timeout: 15000 }); await p.waitForFunction(() => /Due in the next 90 days/.test(document.getElementById("app").innerText), null, { timeout: 15000 }); await sleep(600); };
  const badge = (sel) => p.$eval(sel + " .badge", e => e.textContent).catch(() => null);
  const BUY = '.leftmenu [data-section="purchasing"]', OPS = '.leftmenu [data-tab="tasks"]';

  // nothing to buy, nothing late at Arrow
  await q("update jobs set handed_off = true, monday_stages = monday_stages - 'metal'");
  await q("delete from supply_requests");
  await q(`update monday_columns set column_id = 'ho', col_type = 'checkbox' where key = 'handed_off'`);
  await load();
  ok("Nothing to buy: no number on Purchasing", (await badge(BUY)) === null);

  // a handoff at 28 days (which needs metal too), 70 days; metal at 12 days, 55 days and with no date
  await q("update jobs set handed_off = false where project_id in ('PROJ-00099', 'PROJ-00325')");
  await q(`update jobs set monday_stages = monday_stages || '{"metal":"Not Ready"}' where project_id in ('PROJ-00099', 'PROJ-00501', 'PROJ-00418', 'PROJ-00502') and not is_test`);
  await q("insert into supply_requests (department, item, qty, requested_by_name) values ('cnc', 'Rubber pod pads', 6, 'Sam D'), ('sanding', '120 grit discs', 2, 'Mike'), ('metal', 'Welding wire', 1, 'Willie')");
  // a sheet at Arrow longer than its alert
  const j418 = (await q("select id from jobs where project_id = 'PROJ-00418'"))[0].id;
  await q(`insert into outside_jobs (job_id, department, vendor, service, description, sent_on, sent_by_name) values ($1, 'metal', 'Arrow', 'powdercoat', 'Two frames', local_today() - 20, 'Willie')`, [j418]);
  await load();
  const kinds = () => p.$$eval(".needs .need", es => es.map(e => e.dataset.need));
  const rows = () => p.$$eval("#need-work .nrow", es => es.map(e => `${e.querySelector(".kind").textContent.trim()} ${(e.querySelector(".pid") || {}).textContent.trim()} ${e.querySelector(".when").textContent.trim()}`));
  let k = await kinds();
  ok("Needs you: handoffs and metal first, then Arrow, then supplies to order", JSON.stringify(k.slice(0, 3)) === JSON.stringify(["work", "arrow", "ordering"]), k.join(", "));
  let r = await rows();
  ok("One list by days left, handoffs and metal mixed; a job needing both has its handoff first; no date last", JSON.stringify(r) === JSON.stringify(
    ["Metal PROJ-00501 12 days left", "Handoff PROJ-00099 28 days left", "Metal PROJ-00099 28 days left", "Metal PROJ-00418 55 days left", "Handoff PROJ-00325 70 days left", "Metal PROJ-00502 no delivery date"]), r.join(" | "));
  ok("Purchasing in the menu says 3, in the same orange as Operations' number", (await badge(BUY)) === "3" && await p.evaluate(([a, b]) => { const c = (x) => { const s = getComputedStyle(document.querySelector(x + " .badge")); return [s.backgroundColor, s.color, s.height, s.borderRadius].join(); }; return c(a) === c(b); }, [BUY, OPS]), await badge(BUY));
  const need = await p.$eval(".ops .sechead .badge", e => e.textContent);
  ok("Operations' number is still everything under Needs you", (await badge(OPS)) === need, `${await badge(OPS)} / ${need}`);
  if (SHOTS) await p.screenshot({ path: `${SHOTS}/ops-order.png` });

  // the floor waiting on an answer goes above them
  await q(`insert into problems (department, job_id, body, raised_by_name, work_stopped) values ('metal', $1, 'Tube is the wrong size', 'Willie', true)`, [j418]);
  await load(); k = await kinds();
  ok("An issue from the floor stays above them", k[0] === "problems" && k[1] === "work", k.join(", "));

  // inside Purchasing: one request ordered, and the number follows without a reload
  await p.click(BUY);
  await p.waitForFunction(() => { const f = [...document.querySelectorAll("#secs iframe")].find(f => /purchasing/.test(f.src)); return f && /Rubber pod pads/.test(((f.contentDocument || {}).body || {}).innerText || ""); }, null, { timeout: 15000 });
  ok("On Purchasing the number stays in the menu", (await badge(BUY)) === "3");
  await p.evaluate(() => { window.__same = 1; });
  const fr = p.frames().find(f => f.url().includes("purchasing.html"));
  const id = (await q("select id from supply_requests where item = 'Welding wire'"))[0].id;
  await fr.click(`[data-noorder="${id}"]`); await fr.fill("[data-noreason]", "We have two rolls"); await fr.click(`[data-nosave="${id}"]`);
  await p.waitForFunction((b) => (document.querySelector(b + " .badge") || {}).textContent === "2", BUY, { timeout: 10000 }).catch(() => {});
  ok("One dealt with there (Not ordering): the menu says 2 at once, the office page not reloaded", (await badge(BUY)) === "2" && await p.evaluate(() => window.__same === 1), await badge(BUY));

  // a long list folds after ten
  await q(`insert into jobs (monday_item_id, project_id, name, delivery_date, phase, is_active, materials_ordered, handed_off, monday_stages) select 15000000000 + g, 'PROJ-007' || lpad(g::text, 2, '0'), 'Long list ' || g, local_today() + 100 + g, 'In Production', true, true, false, '{}' from generate_series(1, 8) g`);
  await p.click(OPS); await load();
  const n = await p.evaluate(() => ({ open: document.querySelectorAll("#need-work > .nrow").length, more: (document.querySelector("#need-work summary") || {}).textContent, all: document.querySelectorAll("#need-work .nrow").length }));
  ok("Fourteen of them: ten show, the other four fold", n.open === 10 && n.all === 14 && n.more === "4 more: handoffs and metal cut sheets", JSON.stringify(n));

  // a phone: the number sits on Purchasing along the bottom too
  await p.setViewportSize({ width: 390, height: 800 }); await sleep(400);
  ok("On a phone, Purchasing along the bottom carries it, and nothing runs off the side", (await badge('.bottombar [data-section="purchasing"]')) === "2" && await p.evaluate(() => document.documentElement.scrollWidth <= innerWidth));
  if (SHOTS) await p.screenshot({ path: `${SHOTS}/ops-order-phone.png` });
  ok("No page errors", !s.errs.length, s.errs.join(" | "));
  await browser.close(); server.close();
  console.log(`\n${pass} PASS, ${fail} FAIL`); process.exit(fail ? 1 : 0);
})().catch(e => { console.log("FAIL  crashed: " + e.message); process.exit(1); });
