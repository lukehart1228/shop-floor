// 30 Dec (Luke): the orange numbers of the floor. index.html and machine.html 2026-12-30.1 (pages only), in real Chromium through the real
// database: a supervisor's Issues counts what the office has said since it was last opened there; a department that isn't open has what's
// due in it on its tab (routine tasks, the month-end count, answers); Metal-Cut's Files counts the Dragon part files to get, before it is ever
// opened; the Homag's page has it beside its heading and on the browser's tab, and goes on looking with another window in front.
//   TEMPLATE=sync_base_new bash /home/claude/sf/base/fresh.sh
//   PLAYWRIGHT_BROWSERS_PATH=/opt/pw-browsers TZ=America/Indiana/Indianapolis OUT=/tmp/allpages node test_floor_waits.js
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
async function session(browser, user, hidden = false) {
  const client = makeClient(user);
  const ctx = await browser.newContext({ viewport: { width: 1280, height: 800 }, serviceWorkers: "block" });
  if (hidden) await ctx.addInitScript(() => { Object.defineProperty(document, "visibilityState", { get: () => "hidden" }); Object.defineProperty(document, "hidden", { get: () => true }); });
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

{ const core = fs.readFileSync(path.join(OUT, "index.html"), "utf8").match(/<script>\n?([\s\S]*?)<\/script>/g).map(x => x.replace(/^<script>|<\/script>$/g, "")).find(x => x.includes("module.exports"));
  fs.writeFileSync("/tmp/floor_waits_core.js", core); const o = require("/tmp/floor_waits_core.js");
  const at = (h) => new Date(Date.parse("2026-12-30T00:00:00Z") + h * 36e5).toISOString(), x = (o) => ({ id: "a", department: "sanding", is_test: false, thread: [], ...o });
  const w = o.officeWords([x({ thread: [{ kind: "office_note", at: at(1) }, { kind: "reply", at: at(5) }, { kind: "answer", at: at(3) }] }), x({ id: "b" }), x({ id: "c", department: "cnc", thread: [{ kind: "answer", at: at(9) }] }),
    x({ id: "d", job_active: false, thread: [{ kind: "answer", at: at(9) }] }), x({ id: "e", is_test: true, thread: [{ kind: "answer", at: at(9) }] })], "sanding", false);
  ok("The office's last word on each of a department's own issues; a reply from the floor isn't one, nor a job out of production or a test", JSON.stringify(w) === JSON.stringify([{ id: "a", at: Date.parse(at(3)) }]), JSON.stringify(w));
  ok("New is what's later than the last one read; a device that never kept one starts with nothing new", o.unreadWords(w, Date.parse(at(2))) === 1 && o.unreadWords(w, Date.parse(at(3))) === 0 && o.unreadWords(w, undefined) === 0 && o.unreadWords(w, 0) === 1);
}

(async () => {
  await new Promise(r => server.listen(0, "127.0.0.1", r));
  const base = `http://127.0.0.1:${server.address().port}/shop-floor/`, SHOTS = process.env.SHOTS;
  const q = async (sql, args = []) => (await admin.query(sql, args)).rows, browser = await chromium.launch();
  const rail = (p, t) => p.$eval(`.rail [data-tab="${t}"] .badge`, e => (e.classList.contains("quiet") ? "plain " : "") + e.textContent).catch(() => null);
  const dept = (p, d) => p.$eval(`.top [data-dept="${d}"] .badge`, e => e.textContent).catch(() => null);
  const until = async (fn, ms = 15000) => { const t0 = Date.now(); while (Date.now() - t0 < ms) { if (await fn()) return true; await sleep(200); } return false; };
  const open = async (user, hidden) => { const s = await session(browser, user, hidden); await s.p.goto(base + "index.html"); await s.p.waitForSelector(".rail .subtab", { timeout: 15000 }); await sleep(6500); return s; };   // the other departments are read 5 s in

  // ---- 1. Mike: Sanding and Finishing
  const job = (await q("select id from jobs where project_id = 'PROJ-00418'"))[0].id;
  const issue = async (d, body) => (await q("insert into problems (department, job_id, body, raised_by_name) values ($1, $2, $3, 'Mike') returning id", [d, job, body]))[0].id;
  const say = (id, kind, body) => q("insert into problem_messages (problem_id, kind, body, written_by, written_by_name) values ($1, $2, $3, $4, 'Luke H')", [id, kind, body, users.luke.id]);
  await q("delete from routine_tasks").catch(() => {});
  await q("alter view v_inv_tablet_lists rename to v_inv_tablet_lists_kept"); await q("create view v_inv_tablet_lists with (security_invoker = true) as select * from v_inv_tablet_lists_kept where false"); await q("grant select on v_inv_tablet_lists to authenticated");      // no month-end count due, until the end
  const i1 = await issue("sanding", "Grit?"), i2 = await issue("finishing", "Which sheen?");
  await say(i1, "answer", "Old news: 150");                      // said before this tablet ever kept what it had read
  let s = await open(users.mike), p = s.p;
  ok("The first time on this version nothing old counts as new; an issue waiting on the office stays a plain number", (await rail(p, "issues")) === null || /^plain/.test(await rail(p, "issues")), String(await rail(p, "issues")));
  const here = await p.$eval('.top [data-dept][aria-current="true"]', e => e.dataset.dept), other = here === "sanding" ? "finishing" : "sanding", mine = here === "sanding" ? i1 : i2, theirs = here === "sanding" ? i2 : i1;
  ok("Nothing due in the other department: its tab has no orange number", (await dept(p, other)) === null);
  await sleep(1100); await say(mine, "office_note", "Look at the drawing"); await say(theirs, "answer", "Satin");
  await p.reload(); await p.waitForSelector(".rail .subtab"); await sleep(6500);
  ok("The office writes on this department's issue: Issues has an orange 1", (await rail(p, "issues")) === "1", String(await rail(p, "issues")));
  ok("…and on the other department's: its tab has an orange 1", (await dept(p, other)) === "1", String(await dept(p, other)));
  if (SHOTS) await p.screenshot({ path: `${SHOTS}/floor-waits.png` });
  await p.click('.rail [data-tab="issues"]'); await until(async () => /Look at the drawing/.test(await p.innerText("main"))); await sleep(400);
  const after = await rail(p, "issues");
  ok("Issues opened: the note is there and the orange number is gone", after === null || /^plain/.test(after), String(after));
  await p.reload(); await p.waitForSelector(".rail .subtab"); await sleep(6500); await p.click('.rail [data-tab="work"]').catch(() => {}); await sleep(300);
  ok("Read stays read after the app reopens; the other department's is still there", !/^\d/.test((await rail(p, "issues")) || "") && (await dept(p, other)) === "1", `${await rail(p, "issues")} / ${await dept(p, other)}`);
  await p.click(`.top [data-dept="${other}"]`); await sleep(1200);
  ok("The other department opened: Issues has it there, and its own tab no longer repeats it", (await rail(p, "issues")) === "1" && (await dept(p, other)) === null, `${await rail(p, "issues")} / ${await dept(p, other)}`);
  await p.click('.rail [data-tab="issues"]'); await until(async () => /Satin/.test(await p.innerText("main"))); await sleep(400);
  ok("…and opened there, it's read", !/^\d/.test((await rail(p, "issues")) || ""), String(await rail(p, "issues")));
  // a routine task due in the department that isn't open
  await q(`insert into routine_tasks (name, department, schedule_type, week_interval, weekday, start_date) values ('Clean the booth', $1, 'weekly', 1, extract(isodow from local_today())::int, local_today() - 7)`, [here]);
  await p.reload(); await p.waitForSelector(".rail .subtab"); await sleep(6500);
  const cur = await p.$eval('.top [data-dept][aria-current="true"]', e => e.dataset.dept), off = cur === "sanding" ? "finishing" : "sanding";
  if (cur === here) { await p.click(`.top [data-dept="${off}"]`); await sleep(1200); }
  ok("A routine task due in the department that isn't open shows on its tab", (await dept(p, here)) === "1", String(await dept(p, here)));
  if (here === "finishing" || off === "finishing") {       // Finishing's month-end count, asked for again
    await q("create or replace view v_inv_tablet_lists with (security_invoker = true) as select * from v_inv_tablet_lists_kept"); if ((await p.$eval('.top [data-dept][aria-current="true"]', e => e.dataset.dept)) === "finishing") { await p.click('.top [data-dept="sanding"]'); await sleep(800); }
    const was = Number((await dept(p, "finishing")) || 0); await p.reload(); await p.waitForSelector(".rail .subtab"); await sleep(6500); if ((await p.$eval('.top [data-dept][aria-current="true"]', e => e.dataset.dept)) === "finishing") { await p.click('.top [data-dept="sanding"]'); await sleep(1200); }
    ok("Finishing's month-end count due adds one to its tab", Number((await dept(p, "finishing")) || 0) === was + 1, `${was} → ${await dept(p, "finishing")}`); }
  if (SHOTS) await p.screenshot({ path: `${SHOTS}/floor-waits-dept.png` });
  ok("No page errors (Mike)", !s.errs.length, s.errs.join(" | ")); await s.ctx.close();

  // ---- 2. Luke: a manager has none of the supervisors' numbers
  s = await open(users.luke); ok("Luke: Issues has no orange number for his own answers", !/^\d/.test((await rail(s.p, "issues")) || "")); await s.ctx.close();

  // ---- 3. Metal-Cut: Files says how many part files wait, before Files is ever opened
  const file = (part, machine) => q(`insert into machine_files (project_id, item_id, part, machine, rev, file_name, path, size_bytes, sha256, uploaded_by, stored_at) values ('PROJ-00418', 'MC-01', $1, $2, 1, $1 || '_r1.x', $2 || '/' || $1, 1000, repeat('f6', 32), $3, now()) returning id`, [part, machine, users.luke.id]);
  const MC = { id: "cccccccc-0000-0000-0000-000000000009", email: "metalcut@example.com" };
  await q("insert into auth.users (id, email) values ($1, $2) on conflict do nothing", [MC.id, MC.email]); await q("select set_metal_cut_login($1)", [MC.email]);
  await q("select metal_nest_switch(true)"); await q("select metal_cut_switch(true)");
  const a = (await file("LegA", "bendtech"))[0].id; await file("LegB", "bendtech"); await file("TopA", "homag");
  s = await open(MC); p = s.p;
  ok("Metal-Cut: Files has an orange 2 without being opened (the router's file isn't its), and the browser's tab says it", (await rail(p, "files")) === "2" && /^\(2\) /.test(await p.title()), `${await rail(p, "files")} · ${await p.title()}`);
  if (SHOTS) await p.screenshot({ path: `${SHOTS}/floor-waits-dragon.png` });
  await p.click('.rail [data-tab="files"]'); await until(async () => p.frames().some(f => /machine\.html/.test(f.url())));
  await q("update machine_files set picked_up_at = now() where id = $1", [a]);
  const fr = p.frames().find(f => /machine\.html/.test(f.url())); await until(async () => /Waiting for this machine/.test(await fr.innerText("body").catch(() => ""))); await fr.click("#refreshBtn");
  ok("One got on the Files page: the number is 1 at once, on the menu and the browser's tab", await until(async () => (await rail(p, "files")) === "1", 5000) && /^\(1\) /.test(await p.title()), `${await rail(p, "files")} · ${await p.title()}`);
  ok("No page errors (Metal-Cut)", !s.errs.length, s.errs.join(" | ")); await s.ctx.close();

  // ---- 4. The Homag, with another window in front of the browser: it still looks once a minute
  await q("insert into auth.users (id, email) select gen_random_uuid(), 'homag@example.com' where not exists (select 1 from auth.users where email = 'homag@example.com')"); await q("select machine_allow('homag@example.com', 'homag')");
  s = await session(browser, { id: (await q("select id from auth.users where email = 'homag@example.com'"))[0].id, email: "homag@example.com" }, true); p = s.p;
  await p.clock.install(); await p.goto(base + "machine.html"); await p.clock.runFor(3000); await until(async () => !!(await p.$("#waitTitle .badge")));
  ok("The Homag's page: an orange 1 beside Waiting for this machine, and (1) on the browser's tab", (await p.$eval("#waitTitle .badge", e => e.textContent)) === "1" && /^\(1\) Homag router/.test(await p.title()), await p.title());
  await file("TopB", "homag"); await p.clock.runFor(61000); await until(async () => /^\(2\)/.test(await p.title()), 5000);
  ok("Another program sent while its window is behind another: (2) within a minute", /^\(2\) Homag router/.test(await p.title()), await p.title());
  if (SHOTS) await p.screenshot({ path: `${SHOTS}/floor-waits-homag.png` });
  await q("update machine_files set picked_up_at = now() where machine = 'homag'"); await p.clock.runFor(61000); await until(async () => /^Homag/.test(await p.title()), 5000);
  ok("All got: Nothing waiting, and the tab is plain again", (await p.textContent("#waitTitle")) === "Nothing waiting" && /^Homag router/.test(await p.title()), await p.title());
  ok("No page errors (the Homag)", !s.errs.length, s.errs.join(" | "));
  await browser.close(); server.close();
  console.log(`\n${pass} PASS, ${fail} FAIL`); process.exit(fail ? 1 : 0);
})().catch(e => { console.log("FAIL  crashed: " + e.message); process.exit(1); });
