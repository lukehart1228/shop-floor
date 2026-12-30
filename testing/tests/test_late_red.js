// 30 Dec (Luke), office.html 2026-12-30.2 (page only), in real Chromium through the real database: in Operations' Due in the next
// 90 days, a department past its own done-by date with pieces still to do is brick red (bar, the track behind it and the count), at 0 too;
// done stays turquoise, in time or due today stays navy, no delivery date is never past; the Jobs page's same table stays as it was.
//   TEMPLATE=sync_base_new bash /home/claude/sf/base/fresh.sh
//   PLAYWRIGHT_BROWSERS_PATH=/opt/pw-browsers TZ=America/Indiana/Indianapolis OUT=/tmp/allpages node test_late_red.js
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

  const RED = "rgb(168, 64, 58)", NAVY = "rgb(24, 29, 46)", TEAL = "rgb(0, 180, 178)";
  // Luke's own example: sanding is due 18 days before delivery. 501 has 17 days left (a day past), 418 has 18 (due today), 99 has 19.
  const setDays = (dep, n) => q("insert into finish_by_days (department, days, set_by_name) values ($1, $2, 'test')", [dep, n]);
  await setDays("sanding", 18); await setDays("cnc", 18); await setDays("finishing", 18); await setDays("milling", 18); await setDays("metal", 5); await setDays("assembly_qc", 5);
  await q("update jobs set delivery_date = local_today() + case project_id when 'PROJ-00501' then 17 when 'PROJ-00418' then 18 else 19 end where project_id in ('PROJ-00501', 'PROJ-00418', 'PROJ-00099')");
  const setQty = (pid, dep, done) => q(`update sheet_progress sp set qty_done = $3 from sheets s join work_orders w on w.id = s.work_order_id join jobs j on j.id = w.job_id where sp.sheet_id = s.id and w.is_current and j.project_id = $1 and not j.is_test and sp.department = $2`, [pid, dep, done]);
  for (const pid of ["PROJ-00501", "PROJ-00418"]) { await setQty(pid, "sanding", 1); await setQty(pid, "finishing", 0); }
  await setQty("PROJ-00501", "cnc", 2);
  await load();
  const cells = (root) => p.evaluate((root) => { const o = {}; for (const tr of document.querySelectorAll(root + " tr[data-openjob]")) { const pid = tr.querySelector(".pid").textContent.trim();
    for (const c of tr.querySelectorAll(".cell[title]")) { const i = c.querySelector(".bar i"); o[pid + " " + c.title.split(":")[0]] = { t: c.title, n: c.textContent.trim(), late: c.classList.contains("late"), bar: getComputedStyle(i).backgroundColor, track: getComputedStyle(c.querySelector(".bar")).backgroundColor, ink: getComputedStyle(c).color }; } } return o; }, root);
  let c = await cells("#soon"); const J = (x) => JSON.stringify(x);
  const s5 = c["PROJ-00501 Sanding"], f5 = c["PROJ-00501 Finishing"], c5 = c["PROJ-00501 CNC"], s4 = c["PROJ-00418 Sanding"], a5 = c["PROJ-00501 Assembly / QC"];
  ok("17 days to delivery, sanding due at 18, part done: the bar and the count are red", s5 && s5.late && s5.bar === RED && s5.ink === RED, J(s5));
  ok("Pointing at it says how far past", s5 && /, done by \w{3} \d+, 1 day past$/.test(s5.t), s5 && s5.t);
  ok("Nothing done yet and past: red too, with the track behind the empty bar tinted", f5 && /^0\//.test(f5.n) && f5.late && f5.ink === RED && s4 && f5.track !== s4.track, J(f5));
  ok("Done is still turquoise, however late the job", c5 && !c5.late && c5.bar === TEAL && !/past/.test(c5.t), J(c5));
  ok("Due today isn't past: navy", s4 && !s4.late && s4.bar === NAVY, J(s4));
  ok("Another department of the same job, not due yet: not red", a5 && !a5.late, J(a5));
  const v = await makeClient(users.luke).from("v_finish_by").select("project_id, department_name, is_test, is_active, pieces_required, all_done, days_left");      // read as Luke: the view shows nothing without a login
  const db = v.data.filter(r => r.is_active && !r.is_test && r.pieces_required > 0 && !r.all_done && r.days_left !== null && r.days_left < 0).map(r => `${r.project_id} ${r.department_name}`).sort();
  const red = Object.keys(c).filter(k => c[k].late).sort();
  ok(`The red ones are exactly the database's past and unfinished ones (${db.length})`, db.length > 1 && J(db) === J(red), `${red.join(", ")} / ${db.join(", ")}`);
  ok("A job with no delivery date has nothing red", !Object.keys(c).some(k => k.startsWith("PROJ-00502") && c[k].late));
  if (SHOTS) { const el = await p.$("#soon"); await el.scrollIntoViewIfNeeded(); await el.screenshot({ path: `${SHOTS}/late-red.png` }); }

  await setQty("PROJ-00501", "sanding", 2); await load(); c = await cells("#soon");
  ok("Its last piece counted: turquoise", c["PROJ-00501 Sanding"].bar === TEAL && !c["PROJ-00501 Sanding"].late, J(c["PROJ-00501 Sanding"]));

  await p.click('.leftmenu [data-tab="jobs"]'); await p.waitForSelector("#jobhits .jt"); const jc = await cells("#jobhits");
  ok("The Jobs page's table has no red", Object.keys(jc).length > 5 && !Object.values(jc).some(x => x.late || x.bar === RED));

  await p.click('.leftmenu [data-tab="tasks"]'); await p.setViewportSize({ width: 390, height: 800 }); await sleep(400); c = await cells("#soon");
  ok("On a phone, where only the bars show, a past one is red at 0 (its track), and nothing runs off the side", c["PROJ-00501 Finishing"].late && c["PROJ-00501 Finishing"].track !== c["PROJ-00418 Finishing"].track && await p.evaluate(() => document.documentElement.scrollWidth <= innerWidth));
  if (SHOTS) { const el = await p.$("#soon"); await el.scrollIntoViewIfNeeded(); await el.screenshot({ path: `${SHOTS}/late-red-phone.png` }); }
  ok("No page errors", !s.errs.length, s.errs.join(" | "));
  await browser.close(); server.close();
  console.log(`\n${pass} PASS, ${fail} FAIL`); process.exit(fail ? 1 : 0);
})().catch(e => { console.log("FAIL  crashed: " + e.message); process.exit(1); });
