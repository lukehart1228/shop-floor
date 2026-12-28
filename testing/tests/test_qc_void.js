// 28 Dec: Entered by mistake for a QC check, in the office (office.html 2026-12-28.2; page only: qc_void() has been in the database since
// 7 Nov with no button). In real Chromium as Luke, through the real test database, the checks made as KP through qc_record():
//   an item's QC checks: each piece, passed or sent back with what was wrong, who and when; nothing there with QC switched off or no
//   checks. A pass taken back: it asks why and waits for words; Cancel changes nothing; the count comes down by one, the finished photo
//   goes with it, KP's tablet offers the piece again, the record and QC n of m follow, and it stays under the fold with who and why. A
//   pass after a send-back goes back to Sent back. A send-back taken back takes its Failed QC defect with it; one with a later pass
//   leaves the pass. A second step lost on the way leaves the check listed, and the button finishes it. A pass on a test job has no
//   button, and the database would refuse it. Checks on an older drawing aren't listed. More than ten fold. The photo's own button says
//   it leaves the pass alone. KP's login is refused by the database.
//   PLAYWRIGHT_BROWSERS_PATH=/opt/pw-browsers TZ=America/Indiana/Indianapolis OUT=/tmp/allpages node test_qc_void.js
const fs = require("fs"), http = require("http"), path = require("path"), cp = require("child_process");
const { chromium } = require("/home/claude/.npm-global/lib/node_modules/playwright");
const { makeClient, users, admin } = require("./pgsupa");
const OUT = process.env.OUT || "/home/claude/sf/out", REPO = "/home/claude/sf/repo";
let pass = 0, fail = 0;
const ok = (n, c, x = "") => { c ? pass++ : fail++; console.log(`${c ? "PASS" : "FAIL"}  ${n}${x ? "  — " + x : ""}`); };
const sleep = (ms) => new Promise(r => setTimeout(r, ms));
const q = async (s, a = []) => (await admin.query(s, a)).rows;
const one = async (s, a) => (await q(s, a))[0] || {};
const until = async (fn, ms = 12000) => { const t0 = Date.now(); let v; while (Date.now() - t0 < ms) { v = await fn(); if (v) return v; await sleep(250); } return v; };

const FAKE = (user) => `window.supabase = { createClient: () => {
  const call = (m) => window.__sb(m);
  const builder = (t) => { const calls = []; const p = new Proxy({}, { get(_, k) {
      if (k === "then") return (res, rej) => call({ kind: "from", t, calls }).then(res, rej);
      if (typeof k === "symbol") return undefined;
      return (...a) => { calls.push([k, a]); return p; }; } }); return p; };
  const b64 = async (blob) => { const u = new Uint8Array(await blob.arrayBuffer()); let s = ""; for (let i = 0; i < u.length; i += 8192) s += String.fromCharCode.apply(null, u.subarray(i, i + 8192)); return btoa(s); };
  const toBlob = (r) => new Blob([Uint8Array.from(atob(r.b64), c => c.charCodeAt(0))], { type: r.type });
  let session = { user: ${JSON.stringify(user)} };
  return { auth: { getSession: async () => ({ data: { session } }), signOut: async () => { session = null; return {}; },
                   onAuthStateChange: () => ({ data: { subscription: { unsubscribe() {} } } }), signInWithPassword: async () => ({ data: null, error: { message: "not here" } }) },
    from: builder, rpc: (fn, args) => call({ kind: "rpc", fn, args }),
    storage: { from: (b) => ({
      upload: async (p, body, o) => call({ kind: "up", b, p, b64: await b64(body), type: (o && o.contentType) || body.type }),
      download: async (p) => { const r = await call({ kind: "dl", b, p }); return r.error ? { data: null, error: r.error } : { data: toBlob(r), error: null }; },
      remove: async (paths) => call({ kind: "rm", b, paths }),
      createSignedUrl: async () => ({ data: null, error: { message: "not in this test" } }) }) } };
} };`;
const server = http.createServer((req, res) => {
  let p = decodeURIComponent(req.url.split("?")[0]).replace(/^\/shop-floor/, ""); if (p === "/" || p === "") p = "/index.html";
  const file = [path.join(OUT, p), path.join(REPO, p)].find(f => fs.existsSync(f) && fs.statSync(f).isFile());
  if (!file) { res.writeHead(404); return res.end(); }
  let body = fs.readFileSync(file);
  if (file.endsWith(".html")) body = Buffer.from(body.toString().replace(/(supabase\.js") integrity="[^"]+"/, "$1"));
  const type = file.endsWith(".js") ? "application/javascript" : file.endsWith(".html") ? "text/html" : file.endsWith(".png") ? "image/png" : file.endsWith(".css") ? "text/css" : "application/octet-stream";
  res.writeHead(200, { "Content-Type": type }); res.end(body);
});
const PAGES = new Map();                     // work order page path -> base64 PNG, drawn below
const PDFLIB = "/tmp/pdflib/package/dist/pdf-lib.min.js";
async function session(browser, user, opts = {}) {
  const client = makeClient(user), st = { offline: false };
  const ctx = await browser.newContext({ viewport: opts.viewport || { width: 1280, height: 860 }, serviceWorkers: "block", acceptDownloads: true });
  await ctx.addInitScript(() => {
    localStorage.setItem("sfo_pin", JSON.stringify({ none: true }));
    window.sfShrinkPhoto = async () => { const c = document.createElement("canvas"); c.width = 64; c.height = 48; const g = c.getContext("2d");
      g.fillStyle = "#A88B66"; g.fillRect(0, 0, 64, 48); const blob = await new Promise(r => c.toBlob(r, "image/jpeg", 0.8)); return { blob, width: 64, height: 48 }; };
    window.showDirectoryPicker = async () => { const n = (JSON.parse(localStorage.getItem("pick") || "[]")).shift();
      localStorage.setItem("pick", "[]"); if (!n) { const e = new Error("cancelled"); e.name = "AbortError"; throw e; }
      let d = await navigator.storage.getDirectory(); for (const x of n.split("/")) d = await d.getDirectoryHandle(x, { create: true }); return d; };
  });
  await ctx.exposeBinding("__sb", async (_, m) => {
    if (st.offline) return m.kind === "dl" ? { error: { message: "Failed to fetch" } } : { data: null, error: { message: "Failed to fetch" } };
    if (st.hiccup && m.kind === "rpc" && m.fn === "qc_tablet") return { data: null, error: { message: "remaining connection slots are reserved", code: "53300" } };   // the server busy: neither "no signal" nor "no such function"
    if (st.noChecks && m.kind === "from" && m.t === "qc_checks") return { data: null, error: { message: "canceling statement due to statement timeout", code: "57014" } };   // one read lost, the rest fine
    if (st.lose && m.kind === "rpc" && m.fn === st.lose) return { data: null, error: { message: "Failed to fetch" } };          // one call lost on the way
    if (st.slow && (m.kind === "from" || (m.kind === "rpc" && m.fn === "qc_job"))) await sleep(st.slow);     // weak Wi-Fi: every read is slow; sending isn't
    if (m.kind === "rpc") return JSON.parse(JSON.stringify(await client.rpc(m.fn, m.args || {})));
    if (m.kind === "up") return JSON.parse(JSON.stringify(await client.storage.from(m.b).upload(m.p, Buffer.from(m.b64, "base64"), { contentType: m.type })));
    if (m.kind === "rm") return JSON.parse(JSON.stringify(await client.storage.from(m.b).remove(m.paths)));
    if (m.kind === "dl") {
      if (m.b === "work-orders") return PAGES.has(m.p) ? { b64: PAGES.get(m.p), type: "image/png" } : { error: { message: "Object not found", statusCode: "404" } };
      const r = await client.storage.from(m.b).download(m.p); if (r.error) return { error: r.error };
      return { b64: Buffer.from(await r.data.arrayBuffer()).toString("base64"), type: r.data.type };
    }
    let b = client.from(m.t); for (const [k, a] of m.calls) b = b[k](...a);
    return JSON.parse(JSON.stringify(await b));
  });
  await ctx.route(/fonts\.(googleapis|gstatic)/, r => r.abort());
  await ctx.route(/cdn\.jsdelivr\.net|cdnjs|unpkg/, r => /supabase-js@/.test(r.request().url())
    ? r.fulfill({ body: FAKE(user), contentType: "application/javascript", headers: { "Access-Control-Allow-Origin": "*" } }) : r.abort());
  // the real pdf-lib 1.17.1 (the office checks its hash), from npm: added last, so it wins over the catch-all above
  await ctx.route(/pdf-lib@1\.17\.1/, r => r.fulfill({ body: fs.readFileSync(PDFLIB), contentType: "application/javascript", headers: { "Access-Control-Allow-Origin": "*" } }));
  await ctx.addInitScript(() => { const o = Element.prototype.animate; if (o) Element.prototype.animate = function (f, x) { if (/strokeDashoffset/.test(JSON.stringify(f)) && this.closest(".cbar")) window.__drew = (window.__drew || 0) + 1; return o.call(this, f, x); }; });
  const p = await ctx.newPage(); const errs = [];
  p.on("pageerror", e => errs.push(e.message));
  p.on("filechooser", fc => fc.setFiles({ name: "shot.jpg", mimeType: "image/jpeg", buffer: Buffer.from("a photo") }));
  p.on("dialog", d => d.accept()); if (require("./pgsupa").yesOnPage) { /* this test answers the boxes itself */ }
  return { ctx, p, st, errs, client };
}
const app = (p) => p.evaluate(() => document.getElementById("app").innerText.replace(/\s+/g, " "));
const shot = async (p, name) => { if (process.env.SHOTS) { fs.mkdirSync(process.env.SHOTS, { recursive: true }); await p.screenshot({ path: path.join(process.env.SHOTS, name + ".png"), fullPage: true }); } };

(async () => {
  await new Promise(r => server.listen(0, "127.0.0.1", r));
  const base = `http://127.0.0.1:${server.address().port}/shop-floor`, browser = await chromium.launch();
  const kp = makeClient(users.kp), luke = makeClient(users.luke);
  await q("select qc_switch(false)");
  await q(`insert into defect_types (department, label, active) select 'assembly_qc', 'Failed QC', true
            where not exists (select 1 from defect_types where department = 'assembly_qc' and label = 'Failed QC' and active)`);
  const mkJob = async (n, pid, name, test = false) => (await one(`insert into jobs (monday_item_id, project_id, name, is_active, phase, delivery_date, handed_off, is_test)
    values ($1, $2, $3, true, 'In Production', local_today() + 9, true, $4) returning id`, [n, pid, name, test])).id;
  const mkSheets = async (job, v, sheets) => {
    await q("update work_orders set is_current = false, superseded_at = now() where job_id = $1 and is_current", [job]);
    const wo = (await one("insert into work_orders (job_id, version, is_current) values ($1, $2, true) returning id", [job, v])).id;
    for (const [n, code, qty, hash, done] of sheets) {
      const id = (await one("insert into sheets (work_order_id, sheet_number, item_code, qty, spec_hash) values ($1, $2, $3, $4, $5) returning id", [wo, n, code, qty, hash])).id;
      await q("insert into sheet_progress (sheet_id, department, qty_required, qty_done) values ($1, 'assembly_qc', $2, $3)", [id, qty, done]);
    }
  };
  let ph = 0;
  const photo = async (pid) => { const id = `9e9e0000-0000-4000-8000-${String(++ph).padStart(12, "0")}`;
    await q("insert into storage.objects (bucket_id, name, metadata) values ('photos', $1, '{\"size\": 500}')", [`${pid}/${id}.jpg`]); return id; };
  const check = async (client, job, pid, sheet, piece, bad = null) => {
    const f = await photo(pid), r = await client.rpc("qc_record", { p_client_id: `9e9e0001-0000-4000-8000-${String(ph).padStart(12, "0")}`, p_job: job, p_sheet: sheet, p_piece: piece,
      p_sections: [bad ? { n: 0, ok: false, note: bad } : { n: 0, ok: true }], p_finished_photo: bad ? null : f, p_fail_photos: bad ? [f] : null });
    if (r.error) throw new Error(`qc_record sheet ${sheet} piece ${piece}: ${r.error.message}`); return r.data.id; };
  const count = async (job, sheet) => (await one(`select sp.qty_done n from sheet_progress sp join sheets s on s.id = sp.sheet_id join work_orders w on w.id = s.work_order_id
    where w.job_id = $1 and w.is_current and s.sheet_number = $2 and sp.department = 'assembly_qc'`, [job, sheet])).n;
  const qcOf = async (job, sheet) => (await kp.rpc("qc_job", { p_job: job })).data.sheets.find(s => s.sheet === sheet);

  // PROJ-08811: sheet 1 has one of its three counted by hand before QC; sheet 4 has nothing checked
  const JOB = await mkJob(-881101, "PROJ-08811", "QC mistakes");
  await mkSheets(JOB, 1, [[1, "CT-01", 3, "v1", 1], [2, "CT-02", 2, "v2", 0], [3, "CT-03", 14, "v3", 0], [4, "CT-04", 1, "v4", 0], [5, "CT-05", 1, "v5old", 0]]);
  await q("select qc_switch(true)");
  const c1p2 = await check(kp, JOB, "PROJ-08811", 1, 2), c1p3 = await check(kp, JOB, "PROJ-08811", 1, 3);
  const c2back = await check(kp, JOB, "PROJ-08811", 2, 1, "chipped corner"), c2pass = await check(kp, JOB, "PROJ-08811", 2, 1), c2b2 = await check(kp, JOB, "PROJ-08811", 2, 2, "wrong stain");
  for (let i = 1; i <= 12; i++) await check(kp, JOB, "PROJ-08811", 3, i);
  await check(kp, JOB, "PROJ-08811", 5, 1);                                       // on a drawing that then changes
  await mkSheets(JOB, 2, [[1, "CT-01", 3, "v1", 3], [2, "CT-02", 2, "v2", 1], [3, "CT-03", 14, "v3", 12], [4, "CT-04", 1, "v4", 0], [5, "CT-05", 1, "v5new", 0]]);
  // TEST-08812: a test job, checked by the Test Supervisor
  const TJ = await mkJob(-881201, "TEST-08812", "QC on a test job", true);
  await mkSheets(TJ, 1, [[1, "CT-01", 2, "t1", 0]]);
  const tester = makeClient(users.test || { id: "33333333-3333-3333-3333-333333333333", email: "test@example.com" });
  const t1 = await check(tester, TJ, "TEST-08812", 1, 1), t2 = await check(tester, TJ, "TEST-08812", 1, 2, "loose leg");
  ok("Set up as the floor would: sheet 1 is 3 of 3 (one by hand, two passed), sheet 2 is 1 of 2 with piece 2 sent back", await count(JOB, 1) === 3 && await count(JOB, 2) === 1);

  const o = await session(browser, users.luke), p = o.p;
  const open = async (find, n) => {
    await p.goto(`${base}/office.html`); await p.waitForSelector("[data-tab]", { timeout: 15000 });
    await p.click('[data-tab="jobs"]'); await p.waitForSelector("[data-jobfind]"); await p.fill("[data-jobfind]", find);
    await until(async () => (await p.$$("[data-openjob]")).length === 1); await p.click("[data-openjob]"); await p.waitForSelector(`[data-item="${n}"]`, { timeout: 12000 });
    if (n) await p.click(`[data-item="${n}"]`); await p.waitForSelector("[data-itemback]"); await sleep(400); };
  const panel = async () => p.evaluate(() => { const e = document.querySelector("#qcchecks"); return e ? e.innerText.replace(/\s+/g, " ") : null; });
  const box = async () => p.evaluate(() => { const e = document.querySelector(".askbox .mdl"); return e ? e.innerText.replace(/\s+/g, " ") : null; });
  const press = async (id) => { await p.waitForSelector(`[data-qcvoid="${id}"]`, { timeout: 8000 }); await p.click(`[data-qcvoid="${id}"]`); await p.waitForSelector(".askbox", { timeout: 5000 }); return box(); };
  const say = async (why) => { await p.fill("#askIn", why); await p.click("[data-askyes]"); await until(async () => !(await p.$(".askbox"))); };
  const voided = (id) => until(async () => { const x = await one("select voided_at, voided_by_name, void_reason from qc_checks where id = $1", [id]); return x.voided_at ? x : null; });
  const settled = (re) => until(async () => re.test(await panel() || ""));
  const row = async (id) => p.evaluate((id) => { const b = document.querySelector(`[data-qcvoid="${id}"]`); return b ? b.closest(".srow").innerText.replace(/\s+/g, " ") : null; }, id);

  // KP's own tablet, on sheet 1, with every piece passed
  const k = await session(browser, users.kp); await k.p.goto(`${base}/index.html`); await k.p.waitForSelector(".qhead, .head", { timeout: 15000 }); await sleep(1200);
  const kpSheet = async () => {
    await k.p.goto(`${base}/index.html`); await k.p.waitForSelector(".qhead, .head", { timeout: 15000 }); await sleep(1200);
    if (!(await k.p.$('.qrow[data-job]:has-text("PROJ-08811")'))) { const all = await k.p.$('[data-qmode="all"]'); if (all) { await all.click(); await sleep(400); } }
    await k.p.click('.qrow[data-job]:has-text("PROJ-08811")'); await k.p.waitForSelector("button.sheet", { timeout: 8000 }); await sleep(600);
    await k.p.click('button.sheet:has(.no:text-is("1"))'); await k.p.waitForSelector(".qcbox", { timeout: 8000 }); await sleep(900); };
  await kpSheet(); ok("KP's tablet, sheet 1: every piece passed QC, no piece to check", /Every piece passed QC/.test(await app(k.p)) && !(await k.p.$("[data-qcstart]")), (await app(k.p)).slice(0, 300));

  // ---- a pass taken back ----
  await open("8811", 1); let t = await panel(); await shot(p, "1-qc-checks");
  ok("Sheet 1's QC checks: pieces 3 and 2, passed, by KP with the day and time, newest first", /QC checks Piece 3 Passed KP · \w{3} \w{3} \d+, \d+:\d\d [ap]m Entered by mistake Piece 2 Passed KP/.test(t || ""), t);
  let b = await press(c1p2); await sleep(500); await shot(p, "2-the-question");
  ok("Entered by mistake asks, and says what it does: the count down by one, the piece checked again, kept in history", /Was piece 2's pass a mistake\?/.test(b) && /count comes down by one, and the piece is checked again/.test(b) && /check stays in history/.test(b), b);
  ok("…It was a mistake waits for a reason", await p.$eval("[data-askyes]", e => e.disabled));
  await p.fill("#askIn", "   "); ok("…spaces aren't a reason", await p.$eval("[data-askyes]", e => e.disabled));
  await p.click("[data-askno]"); await sleep(600);
  ok("…Cancel changes nothing", await count(JOB, 1) === 3 && !(await one("select voided_at v from qc_checks where id = $1", [c1p2])).v);
  await press(c1p2); await say("Checked the wrong table"); const v = await voided(c1p2);
  ok("With a reason, the check is marked, with Luke's name and the reason", v && v.voided_by_name === "Luke H" && v.void_reason === "Checked the wrong table", JSON.stringify(v));
  ok("…the count comes down by one, 3 to 2 (the hand-counted piece and piece 3 stand)", await count(JOB, 1) === 2, String(await count(JOB, 1)));
  let s = await qcOf(JOB, 1);
  ok("…KP's tablet is told piece 2 has no check, so it offers it again", s.passed === 1 && s.before === 1 && !s.pieces.some(x => x.piece === 2), JSON.stringify(s));
  await k.p.click(".back, [data-back]").catch(() => {}); await sleep(500); await kpSheet().catch(() => {}); await shot(k.p, "3-kp-tablet");
  ok("…and KP's tablet does: 2 of 3 passed, QC piece 2 to do, and nothing else", /2 of 3 passed QC/.test(await app(k.p)) && (await k.p.$$("[data-qcstart]")).length === 1 && !!(await k.p.$('[data-qcstart="2"]')), (await app(k.p)).slice(0, 300));
  ok("No page errors on KP's tablet", k.errs.length === 0, k.errs.join(" | ")); await k.ctx.close();
  await settled(/marked entered by mistake/); t = await panel(); await shot(p, "3-taken-back");
  ok("…the item page says so and stays where it was: piece 3 listed, piece 2 under the fold", /Piece 2 of sheet 1: that check is marked entered by mistake/.test(t) && /Piece 3 Passed/.test(t) && !(await p.$(`[data-qcvoid="${c1p2}"]`)) && /1 entered by mistake/.test(t), t);
  ok("…and QC at Assembly / QC reads 2 of 3", /QC at Assembly \/ QC QC 2 of 3/i.test(await app(p)), (await app(p)).slice(0, 400));
  await p.click('#qcchecks details[data-keep="qcgone"] summary'); await sleep(200);
  ok("…the fold says who, when and why", /Piece 2 Passed KP .* Marked a mistake by Luke H, .*: Checked the wrong table/.test(await panel()), await panel());
  ok("…its finished photo goes with it", (await one("select count(*)::int n from photos where job_id = $1 and sheet_number = 1 and kind = 'qc' and voided_at is not null", [JOB])).n === 1);
  let rec = (await luke.rpc("qc_record_data", { p_job: JOB })).data;
  ok("…and the QC record leaves it out", !rec.lines.some(l => l.sheet === 1 && l.piece === 2 && l.kind === "pass") && rec.lines.some(l => l.sheet === 1 && l.piece === 3));
  await check(kp, JOB, "PROJ-08811", 1, 2);
  ok("KP can pass piece 2 again, and the count is back to 3", await count(JOB, 1) === 3);

  // ---- a pass after a send-back; a send-back with and without a later pass ----
  await open("8811", 2); t = await panel();
  ok("Sheet 2: a send-back shows what was wrong, in KP's words", /Piece 2 Sent back\. “wrong stain”/.test(t) && /Piece 1 Sent back\. “chipped corner”/.test(t), t);
  b = await press(c2pass);
  ok("A pass that followed a send-back: the question says it goes back to Sent back", /goes back to Sent back for a re-check/.test(b), b);
  await say("Repair not finished"); await voided(c2pass); s = await qcOf(JOB, 2);
  ok("…and it does: piece 1 is sent back again, the count 1 to 0", await count(JOB, 2) === 0 && (s.pieces.find(x => x.piece === 1) || {}).state === "fail", JSON.stringify(s.pieces));
  const c2again = await check(kp, JOB, "PROJ-08811", 2, 1); await open("8811", 2);
  b = await press(c2back); ok("A send-back with a later pass: the question says the piece keeps its pass", /send-back and its Failed QC defect come off\. The piece keeps its pass/.test(b), b);
  await say("Meant for another job"); await voided(c2back);
  ok("…the pass and the count stand, and the defect is marked too", await count(JOB, 2) === 1 && !(await one("select voided_at v from qc_checks where id = $1", [c2again])).v
     && !!(await one("select d.voided_at v from defects d join qc_checks c on c.defect_id = d.id where c.id = $1", [c2back])).v);
  await settled(/marked entered by mistake/);
  // the second step lost on the way
  o.st.lose = "qc_void"; b = await press(c2b2);
  ok("A send-back on its own: the piece is checked again from the start", /The piece is checked again from the start/.test(b), b);
  await say("Right stain after all"); await until(async () => !!(await p.$("#qcchecks .banner.warn"))); await shot(p, "4-lost");
  ok("The second step lost on the way: it says so, and the check is still listed with its button", !!(await p.$(`[data-qcvoid="${c2b2}"]`)) && !(await one("select voided_at v from qc_checks where id = $1", [c2b2])).v, await panel());
  o.st.lose = null; await press(c2b2); await say("Right stain after all"); const again = await voided(c2b2);
  s = await qcOf(JOB, 2);
  ok("…pressed again, it finishes: the send-back gone, its defect off the lists, piece 2 with no check", !!again && !s.pieces.some(x => x.piece === 2)
     && (await one("select count(*)::int n from v_defects where job_id = $1 and not voided", [JOB])).n === 0, JSON.stringify(s.pieces));
  await settled(/marked entered by mistake/); await p.click("[data-itemback]"); await sleep(300); t = await app(p);
  ok("The job page: Defects says None logged, and QC says nothing is sent back", /Defects None logged/.test(t) && !/sent back/.test(t), t.slice(0, 700));
  ok("…and points to an item's QC checks", /its QC checks and where it is/.test(t));

  // ---- many checks; none; an older drawing ----
  await open("8811", 3); t = await panel(); const seen = await p.$$eval("#qcchecks > .srow", e => e.length);
  ok("Twelve checks: the ten newest show and 2 earlier fold", seen === 10 && /2 earlier checks/.test(t) && /^QC checks Piece 12 /.test(t), `${seen} ${t && t.slice(0, 80)}`); await shot(p, "5-many");
  await open("8811", 4); ok("A sheet nobody has checked has no QC checks part", await panel() === null);
  await open("8811", 5); ok("A check made on a drawing the sheet no longer has isn't listed (the record leaves it out too)", await panel() === null, await panel());

  // ---- the finished piece's photo has its own button ----
  await p.click("[data-itemback]"); await until(async () => /Finished pieces, at QC/.test(await app(p)));
  await p.click('.deptname:text("Finished pieces, at QC") + * button, .deptname:text("Finished pieces, at QC") + * [data-photo]'); await p.waitForSelector("[data-voidphoto]"); await p.click("[data-voidphoto]"); await p.waitForSelector(".askbox"); b = await box();
  ok("A finished piece's photo, Entered by mistake: it says the piece keeps its pass, and where to take that back", /keeps its QC pass: to take that back, open the sheet and use QC checks/.test(b), b); await p.click("[data-askno]");

  // ---- a test job ----
  await open("TEST-08812", 1); t = await panel(); await shot(p, "6-test-job");
  ok("A test job: the pass has no button and a line says why; the send-back has one", !(await p.$(`[data-qcvoid="${t1}"]`)) && !!(await p.$(`[data-qcvoid="${t2}"]`)) && /Only the Test Supervisor changes a test job's counts/.test(t), t);
  const refT = await luke.rpc("qc_void", { p_id: t1, p_reason: "x" });
  ok("…because the database refuses it, and nothing changes", !!refT.error && /Test jobs are counted by the Test Supervisor/.test(refT.error.message) && !(await one("select voided_at v from qc_checks where id = $1", [t1])).v, JSON.stringify(refT.error));
  await press(t2); await say("Test"); ok("…the send-back comes off", !!(await voided(t2)));

  // ---- who may; phone width; QC off ----
  const refK = await kp.rpc("qc_void", { p_id: c1p3, p_reason: "x" });
  ok("KP's own login is refused by the database: only a manager", !!refK.error && /Only a manager/.test(refK.error.message));
  await open("8811", 1); await p.setViewportSize({ width: 390, height: 844 }); await sleep(400); await shot(p, "7-phone");
  ok("On a phone nothing runs off the side", await p.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth + 1));
  await p.setViewportSize({ width: 1280, height: 860 });
  await q("select qc_switch(false)"); await open("8811", 1); t = await app(p);
  ok("QC switched off: no QC checks, and nothing else about QC on the item or the job", await panel() === null && !/QC checks|QC at Assembly/.test(t));
  await p.click("[data-itemback]"); await sleep(300); ok("…the job page doesn't mention them either", !/its QC checks/.test(await app(p)));
  ok("No page errors in the office", o.errs.length === 0, o.errs.join(" | "));
  await browser.close(); server.close();
  console.log(`${pass} PASS, ${fail} FAIL`); process.exit(fail ? 1 : 0);
})().catch(e => { console.log("FAIL  the test stopped: " + (e && e.stack || e)); process.exit(1); });
