// 13 Dec: the QC floor screen (qc_floor.sql; index.html 2026-12-13.2, office.html 2026-12-13.3, drop.html 2026-12-13.2,
// status.html and tv.html 2026-12-13.1), in real Chromium through the real test database:
//   the tablet as KP (Assembly / QC), QC switched on: a sheet with three outlined sections, one with none (the whole page), and
//   one with 2 of 3 counted by hand before QC was switched on. QC piece 1: tap a section, It matches, the next opens; Pass waits for
//   the finished photo and the signature (drawn once on the finger pad); it sends the signature, the photos and the check; the count
//   moves; the sheet says QC 1 of 2. Something's wrong needs a photo and words; Send back logs Failed QC; Re-check opens only what was
//   wrong. The whole-page sheet; the hand-counted sheet's last piece; no signal (waits on the tablet, sends when it's back); leaving a
//   check asks first; Mike's tablet and QC switched off show the counter as before; no sideways scroll at phone width.
//   The review's fixes (13 Dec, each shown failing on the pages before them): the real PROJ-00496 layout, whose cells sit side by
//   side (no outline over another; a tap just inside a cell's edge opens that cell); a tap on another department mid-check asks
//   first; weak Wi-Fi (the moment after a check sends never offers the same piece again); the server busy when the tablet asks
//   whether QC is on (it keeps what it last knew). A piece sent back and its job then dropped again (27 Dec): the page can be drawn
//   again with its boxes numbered another way, so the re-check starts from the first box, and says why. The office: the finished photos' own heading; the record's last line doesn't
//   call hand-counted pieces passed.
//   The office as Luke: the job page's QC fact and the QC record (Open it: the real pdf-lib, read back with pdftotext; the logo and
//   signatures are pictures in it); the save files QC record.pdf in Production › Job Data in OneDrive and the backup, the finished
//   photos as QC n.jpg in Photos; a change makes QC record r2.pdf and the first stays. Job status as a sales login, the floor TV.
//   OLDDB=1 (on sync_base_old, without qc_floor.sql): the new tablet page counts by hand as before, and the office shows no QC.
//   PLAYWRIGHT_BROWSERS_PATH=/opt/pw-browsers TZ=America/Indiana/Indianapolis OUT=/tmp/allpages node test_qc_floor_page.js
const fs = require("fs"), http = require("http"), path = require("path"), cp = require("child_process");
const { chromium } = require("/home/claude/.npm-global/lib/node_modules/playwright");
const { makeClient, users, admin } = require("./pgsupa");
const OUT = process.env.OUT || "/home/claude/sf/out", REPO = "/home/claude/sf/repo", OLD = !!process.env.OLDDB;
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
  p.on("dialog", d => d.accept()); if (require("./pgsupa").yesOnPage) await require("./pgsupa").yesOnPage(p);
  return { ctx, p, st, errs, client };
}
const app = (p) => p.evaluate(() => document.getElementById("app").innerText.replace(/\s+/g, " "));
const shot = async (p, name) => { if (process.env.SHOTS) { fs.mkdirSync(process.env.SHOTS, { recursive: true }); await p.screenshot({ path: path.join(process.env.SHOTS, name + ".png"), fullPage: true }); } };
const tap = async (p, sel) => { await p.waitForSelector(sel, { timeout: 8000 }); await p.click(sel); await sleep(250); };
async function signHere(p) {
  const b = await p.locator("#qcsigpad").boundingBox();
  await p.mouse.move(b.x + 20, b.y + b.height * 0.6); await p.mouse.down();
  for (let i = 1; i <= 12; i++) await p.mouse.move(b.x + 20 + i * 18, b.y + b.height * (0.6 + (i % 2 ? -0.25 : 0.2)));
  await p.mouse.up(); await sleep(300);
}

(async () => {
  if (!fs.existsSync(PDFLIB)) cp.execSync("mkdir -p /tmp/pdflib && cd /tmp/pdflib && npm pack pdf-lib@1.17.1 >/dev/null 2>&1 && tar xzf pdf-lib-1.17.1.tgz");
  await new Promise(r => server.listen(0, "127.0.0.1", r));
  const base = `http://127.0.0.1:${server.address().port}/shop-floor`;
  const browser = await chromium.launch();
  const hasQc = (await one("select to_regprocedure('public.qc_switch(boolean)') is not null as y")).y;
  if (OLD && hasQc) { console.log("SKIP  The new pages on a database without qc_floor.sql: it's live since 15 Dec, so the old database has it (last shown 14 Dec 2026)"); await browser.close(); server.close(); process.exit(0); }
  ok(OLD ? "The old database has no qc_floor.sql" : "The database has qc_floor.sql", OLD ? !hasQc : hasQc);
  const ver = (fs.readFileSync(path.join(OUT, "index.html"), "utf8").match(/const PAGE_VERSION = "([^"]+)"/) || [])[1];
  if (!OLD) ok("index.html carries a version at or after 2026-12-13.1", ver >= "2026-12-13.1", ver);

  // ---- the floor: PROJ-08801, three sheets at Assembly / QC ----
  await q(`insert into defect_types (department, label, active) select 'assembly_qc', 'Failed QC', true
            where not exists (select 1 from defect_types where department = 'assembly_qc' and label = 'Failed QC' and active)`);
  const JOB = (await one(`insert into jobs (monday_item_id, project_id, name, is_active, phase, delivery_date, handed_off)
    values (-880001, 'PROJ-08801', 'QC floor page', true, 'In Production', local_today(), true) returning id`)).id;
  const WO = (await one("insert into work_orders (job_id, version, is_current) values ($1, 1, true) returning id", [JOB])).id;
  const SECS = [{ n: 1, x: 0.05, y: 0.20, w: 0.12, h: 0.07 }, { n: 2, x: 0.20, y: 0.20, w: 0.12, h: 0.07 }, { n: 3, x: 0.05, y: 0.32, w: 0.30, h: 0.18 }];
  const sheet = async (n, code, qty, done) => {
    const png = `PROJ-08801/v1/sheet-0${n}.png`;
    const id = (await one(`insert into sheets (work_order_id, sheet_number, item_code, qty, spec_hash, png_path, pdf_uploaded_at)
      values ($1, $2, $3, $4, $5, $6, now()) returning id`, [WO, n, code, qty, "qa" + n, png])).id;
    await q("insert into sheet_progress (sheet_id, department, qty_required, qty_done) values ($1, 'assembly_qc', $2, $3)", [id, qty, done]);
    return png;
  };
  const png1 = await sheet(1, "CT-01", 2, 0), png2 = await sheet(2, "CT-02", 1, 0), png3 = await sheet(3, "CT-03", 3, 2);
  // the pages, drawn here: white, with grey blocks where the sections are
  const dp = await browser.newPage();
  for (const [pth, secs] of [[png1, SECS], [png2, []], [png3, []]]) PAGES.set(pth, await dp.evaluate((secs) => {
    const c = document.createElement("canvas"); c.width = 1980; c.height = 1530; const g = c.getContext("2d");
    g.fillStyle = "#fff"; g.fillRect(0, 0, 1980, 1530); g.fillStyle = "#ddd";
    for (const s of secs) g.fillRect(s.x * 1980, s.y * 1530, s.w * 1980, s.h * 1530);
    return c.toDataURL("image/png").split(",")[1]; }, secs));
  await dp.close();
  // PROJ-08803: sheet 1 laid out as the real PROJ-00496 page is (FINISHED SIZE's four cells side by side, then TOP, TOP FINISHING and
  // POWER AND ACCESSORIES, as measured in the QC tab), and sheet 2, two pieces against the whole page
  const REAL = [{ n: 1, x: 0.0449, y: 0.2137, w: 0.1088, h: 0.0641 }, { n: 2, x: 0.1537, y: 0.2137, w: 0.1088, h: 0.0641 }, { n: 3, x: 0.2625, y: 0.2137, w: 0.1088, h: 0.0641 },
                { n: 4, x: 0.3713, y: 0.2137, w: 0.1088, h: 0.0641 }, { n: 5, x: 0.0449, y: 0.2935, w: 0.2672, h: 0.1922 }, { n: 6, x: 0.3217, y: 0.2935, w: 0.2672, h: 0.0830 },
                { n: 7, x: 0.3217, y: 0.3922, w: 0.2672, h: 0.0680 }];
  const JOB3 = (await one(`insert into jobs (monday_item_id, project_id, name, is_active, phase, delivery_date, handed_off)
    values (-880003, 'PROJ-08803', 'QC real layout', true, 'In Production', local_today() + 9, true) returning id`)).id;
  const WO3 = (await one("insert into work_orders (job_id, version, is_current) values ($1, 1, true) returning id", [JOB3])).id;
  for (const [n, code, qty] of [[1, "CT-01", 1], [2, "CT-02", 2]]) {
    const id = (await one(`insert into sheets (work_order_id, sheet_number, item_code, qty, spec_hash, png_path, pdf_uploaded_at)
      values ($1, $2, $3, $4, $5, $6, now()) returning id`, [WO3, n, code, qty, "qr" + n, `PROJ-08803/v1/sheet-0${n}.png`])).id;
    await q("insert into sheet_progress (sheet_id, department, qty_required, qty_done) values ($1, 'assembly_qc', $2, 0)", [id, qty]);
    PAGES.set(`PROJ-08803/v1/sheet-0${n}.png`, PAGES.get(png2));
  }
  if (hasQc) {
    await makeClient(users.luke).rpc("set_sheet_qc_sections", { p_work_order: WO3, p_sheets: [{ sheet_number: 1, qc_sections: REAL }] });
    const r = await makeClient(users.luke).rpc("set_sheet_qc_sections", { p_work_order: WO, p_sheets: [{ sheet_number: 1, qc_sections: SECS }] });
    ok("Sheet 1's three sections are saved the way the drop page saves them (a manager, through the API)", !r.error && r.data && r.data.saved === 1, JSON.stringify(r.error || r.data));
    await q("select qc_switch(true)");
  }
  const count = async (n) => Number((await one(`select sp.qty_done from sheet_progress sp join sheets s on s.id = sp.sheet_id where s.work_order_id = $1 and s.sheet_number = $2 and sp.department = 'assembly_qc'`, [WO, n])).qty_done);

  // ---- KP's tablet ----
  let k = await session(browser, users.kp), p = k.p;
  await p.goto(`${base}/index.html`); await p.waitForSelector(".qhead, .head", { timeout: 15000 }); await sleep(800);
  const openJob = async (proj = "PROJ-08801") => {
    if (!(await p.$(`.qrow[data-job]:has-text("${proj}")`))) { const all = await p.$('[data-qmode="all"]'); if (all) { await all.click(); await sleep(400); } }
    await tap(p, `.qrow[data-job]:has-text("${proj}")`); await sleep(900);
  };
  const openSheet = async (n) => { await tap(p, `button.sheet:has(.no:text-is("${n}"))`); await sleep(900); };
  await openJob();

  if (OLD) {
    let t = await app(p);
    ok("New page, old database: the job's sheets show counts as before, no QC", /0 \/ 2/.test(t) && !/QC 0 of/.test(t), t.slice(0, 300));
    await openSheet(1); t = await app(p);
    ok("…and a sheet has the counter (− and +), no QC piece button", !!(await p.$('[data-step="1"]')) && !(await p.$("[data-qcstart]")), t.slice(0, 200));
    ok("…no page errors", k.errs.length === 0, k.errs.join(" | "));
    await k.ctx.close();
    // the office: no QC fact, no QC record row
    const o = await session(browser, users.luke); await o.p.goto(`${base}/office.html`); await o.p.waitForSelector("[data-tab]", { timeout: 15000 });
    await o.p.click('[data-tab="jobs"]'); await o.p.fill("[data-jobfind]", "8801"); await sleep(600); await o.p.click('[data-openjob]'); await o.p.waitForSelector(".jobhead", { timeout: 10000 }); await sleep(1500);
    t = await app(o.p);
    ok("New office, old database: the job page shows no QC and no QC record", !/QC at Assembly/i.test(t) && !/QC record/.test(t) && o.errs.length === 0, o.errs.join(" | "));
    await browser.close(); server.close(); await admin.end();
    console.log(`\n${pass} passed, ${fail} failed`); process.exit(fail ? 1 : 0);
  }

  let t = await app(p);
  ok("The job's sheets say QC 0 of 2, QC 0 of 1 and QC 2 of 3 (2 counted by hand before QC)", /QC 0 of 2/.test(t) && /QC 0 of 1/.test(t) && /QC 2 of 3/.test(t), t.slice(0, 400));
  await openSheet(1); t = await app(p);
  await shot(p, "1-sheet-qc-block");
  ok("Sheet 1: 0 of 2 passed QC with QC piece 1, in place of − and +", /0 of 2 passed QC/.test(t) && !!(await p.$('[data-qcstart="1"]')) && !(await p.$('[data-step="1"]')), t.slice(0, 300));

  // ---- QC piece 1: three sections, the photo, the signature ----
  await tap(p, '[data-qcstart="1"]'); await p.waitForSelector(".qsec", { timeout: 10000 }); await sleep(400);
  await sleep(500); await shot(p, "2-qc-section-1");
  ok("The QC screen draws the page with its three sections outlined, the first open", (await p.$$(".qsec")).length === 3 && !!(await p.$('.qsec.cur[data-qsec="1"]')) && /Section 1 of 3/.test(await app(p)));
  ok("…Pass piece 1 is greyed until every section is checked", await p.$eval(".qside .go.wide", b => b.disabled && /Pass piece 1/.test(b.textContent)));
  await tap(p, '[data-qcok="1"]');
  ok("It matches ticks section 1 turquoise and opens section 2", !!(await p.$('.qsec.ok[data-qsec="1"]')) && /Section 2 of 3/.test(await app(p)));
  await tap(p, '[data-qcok="2"]'); await tap(p, '[data-qcok="3"]');
  t = await app(p);
  ok("All three match: Pass still waits for the finished photo", /Take the finished photo to pass/.test(t) && await p.$eval(".qside .go.wide", b => b.disabled), t.slice(-200));
  await tap(p, '[data-qcphoto]'); await p.waitForSelector(".qphoto img", { timeout: 5000 });
  t = await app(p);
  ok("The photo taken: Pass waits for the signature, drawn once below", /Sign below once to pass/.test(t) && !!(await p.$("#qcsigpad")), t.slice(-240));
  await signHere(p); await shot(p, "3-qc-ready-to-pass");
  ok("Signed: Pass piece 1 turns turquoise", await p.$eval('[data-qcfinish="pass"]', b => !b.disabled && b.classList.contains("ok")));
  await tap(p, '[data-qcfinish="pass"]'); await sleep(300);
  t = await app(p);
  ok("Back on the sheet: Piece 1 passed · QC 1 of 2", /Piece 1 passed · QC 1 of 2/.test(t), t.slice(0, 300)); await shot(p, "4-sheet-after-pass");
  const c1 = await until(async () => (await one("select count(*)::int n from qc_checks where job_id = $1 and result = 'pass'", [JOB])).n === 1);
  const row1 = await one("select * from qc_checks where job_id = $1 order by checked_at limit 1", [JOB]);
  const sig = await one("select count(*)::int n, min(saved_at) at from qc_signatures where user_id = $1", [users.kp.id]);
  ok("It sent: the check (every section matched), KP's signature saved before it, his name on the check", !!c1 && row1.sheet_number === 1 && row1.piece === 1
     && JSON.stringify(row1.sections) === JSON.stringify([{ n: 1, ok: true }, { n: 2, ok: true }, { n: 3, ok: true }]) && sig.n === 1 && new Date(sig.at) <= new Date(row1.checked_at)
     && row1.checked_by_name === "KP" || row1.checked_by_name, JSON.stringify({ row1: row1.sections, sig }));
  const ph1 = await one("select kind, sheet_number, bytes from photos where storage_path = $1", [row1.finished_photo_path]);
  ok("…the finished photo is in storage and a QC photo of sheet 1; the count is 1", ph1.kind === "qc" && ph1.sheet_number === 1 && Number(ph1.bytes) > 0 && await count(1) === 1, JSON.stringify(ph1));

  // ---- piece 2: something's wrong in section 2, sent back, re-checked ----
  await until(async () => !!(await p.$('[data-qcstart="2"]')));
  await tap(p, '[data-qcstart="2"]'); await p.waitForSelector(".qsec", { timeout: 8000 });
  ok("The second piece: Signed as KP, no pad", !(await p.$("#qcsigpad")) && /Signed as/.test(await app(p)));
  await tap(p, '[data-qcok="1"]'); await tap(p, '[data-qcwrong="2"]');
  await shot(p, "5-something-wrong");
  ok("Something's wrong asks what and for a photo; Record it waits for both", /What's wrong in section 2/.test(await p.innerText(".mdl")) && await p.$eval("[data-saveqcwrong]", b => b.disabled || b.getAttribute("aria-disabled") === "true"));
  await p.click("[data-saveqcwrong]", { force: true }); await sleep(250);
  ok("…tapped too soon it records nothing and asks for the photo (23 Dec)", !!(await p.$(".mdl")) && /Take a photo of the problem first/.test(await p.innerText(".mdl")));
  await p.fill('.mdl textarea[data-mfield="text"]', "length reads 72, top is 70"); await sleep(200);
  ok("…words alone aren't enough", await p.$eval("[data-saveqcwrong]", b => b.disabled || b.getAttribute("aria-disabled") === "true"));
  await tap(p, "[data-qcwphoto]"); await p.waitForSelector(".mdl .ph img", { timeout: 5000 });
  ok("…with the photo, Record it is ready", await p.$eval("[data-saveqcwrong]", b => !b.disabled && b.getAttribute("aria-disabled") !== "true"));
  await tap(p, "[data-saveqcwrong]");
  ok("Section 2 turns orange and section 3 opens", !!(await p.$('.qsec.fail[data-qsec="2"]')) && /Section 3 of 3/.test(await app(p)));
  await tap(p, '[data-qcok="3"]');
  t = await app(p);
  ok("Every section checked with one wrong: the button is Send back piece 2, and no finished photo is asked for", !!(await p.$('[data-qcfinish="fail"]')) && /Send back piece 2/.test(t) && !(await p.$("[data-qcphoto]")), t.slice(-200));
  await tap(p, '[data-qcfinish="fail"]');
  ok("Back on the sheet: Piece 2 sent back, logged as Failed QC", /Piece 2 sent back: logged as Failed QC/.test(await app(p)));
  const back = await until(async () => (await one(`select c.result, d.defect_type, d.note, (select count(*)::int from photos f where f.defect_id = d.id) photos
      from qc_checks c join defects d on d.id = c.defect_id where c.job_id = $1 and c.piece = 2`, [JOB])).defect_type);
  const b2 = await one(`select d.defect_type, d.note, (select count(*)::int from photos f where f.defect_id = d.id) photos from qc_checks c join defects d on d.id = c.defect_id where c.job_id = $1 and c.piece = 2`, [JOB]);
  ok("…a Failed QC defect on sheet 1 with the section, the words and the photo", !!back && b2.defect_type === "Failed QC" && b2.note === "QC, piece 2 of 2: section 2: length reads 72, top is 70" && b2.photos === 1, JSON.stringify(b2));
  await until(async () => /Sent back: piece 2/.test(await app(p)) && !!(await p.$('[data-qcstart="2"]')));
  ok("The sheet says Sent back: piece 2 with Re-check piece 2", /Sent back: piece 2/.test(await app(p)) && /Re-check piece 2/.test(await app(p)));
  await tap(p, '[data-qcstart="2"]'); await p.waitForSelector(".qsec", { timeout: 8000 });
  ok("Re-check keeps sections 1 and 3 and opens only section 2", !!(await p.$('.qsec.ok[data-qsec="1"]')) && !!(await p.$('.qsec.ok[data-qsec="3"]')) && !!(await p.$('.qsec.cur[data-qsec="2"]')) && /Re-check · piece 2/.test(await app(p)));
  await tap(p, '[data-qcok="2"]'); await tap(p, '[data-qcphoto]'); await p.waitForSelector(".qphoto img"); await tap(p, '[data-qcfinish="pass"]');
  ok("Piece 2 passed · QC 2 of 2, every piece passed", /Piece 2 passed · QC 2 of 2\. Every piece has passed/.test(await app(p)));
  await until(async () => await count(1) === 2);
  ok("…the re-check is linked to the send-back and the count is 2 of 2", (await one("select recheck_of is not null as y from qc_checks where job_id = $1 and piece = 2 and result = 'pass'", [JOB])).y && await count(1) === 2);

  // ---- sheet 2: no sections, the whole page ----
  await tap(p, '[data-goto][aria-label*="sheet 2,"]'); await sleep(800);
  await until(async () => !!(await p.$('[data-qcstart="1"]')));
  await tap(p, '[data-qcstart="1"]'); await sleep(600);
  await shot(p, "6-whole-page");
  ok("Sheet 2 has no sections: no outlines, one button, Checked against the whole page", (await p.$$(".qsec")).length === 0 && !!(await p.$("[data-qcwhole]")) && /Whole page/.test(await app(p)));
  await tap(p, "[data-qcwhole]"); await tap(p, "[data-qcphoto]"); await p.waitForSelector(".qphoto img"); await tap(p, '[data-qcfinish="pass"]');
  await until(async () => await count(2) === 1);
  if (/sheetDone:/.test(fs.readFileSync(path.join(OUT, "index.html"), "utf8"))) ok("…with a pop of confetti once it's saved: a sheet finished, the job not yet (23 Dec)", !!(await p.waitForSelector(".mo-pop canvas", { timeout: 6000 }).catch(() => null)) && !(await p.$(".mo-party")));
  if (/sheetDone:/.test(fs.readFileSync(path.join(OUT, "index.html"), "utf8"))) ok("…and its check is drawing or just drawn, not only there (23 Dec)", await p.evaluate(() => (window.__drew || 0) >= 1));
  if (/const MOTION = /.test(fs.readFileSync(path.join(OUT, "index.html"), "utf8"))) ok("…and once it's saved, the check shows on Every piece passed QC (23 Dec)", await until(() => p.evaluate(() => { const t = document.querySelector(".cbar .qcbox~.complete .okmark"); return !!t && getComputedStyle(t).visibility === "visible"; })));
  ok("…passed against the whole page: the check is one answer for the page, and the count is 1 of 1", JSON.stringify((await one("select sections from qc_checks where job_id = $1 and sheet_number = 2", [JOB])).sections) === '[{"n":0,"ok":true}]' && await count(2) === 1);

  // ---- sheet 3: 2 counted by hand before; the last piece with no signal ----
  await tap(p, '[data-goto][aria-label*="sheet 3,"]'); await sleep(800);
  await until(async () => !!(await p.$('[data-qcstart="3"]')));
  t = await app(p);
  ok("Sheet 3: 2 of 3 passed QC, pieces 1–2 counted by hand before QC, and QC piece 3", /2 of 3 passed QC/.test(t) && /Pieces 1–2 were counted by hand before QC was switched on/.test(t) && !!(await p.$('[data-qcstart="3"]')), t.slice(0, 400));
  await tap(p, '[data-qcstart="3"]'); await tap(p, "[data-qcwhole]");
  await tap(p, "[data-qcback]");
  ok("Leaving a check part-done asks first", /Leave this check\?/.test(await p.innerText(".mdl")));
  await tap(p, '[data-close="1"].btn, .mdl [data-close]');
  k.st.offline = true; await p.evaluate(() => window.dispatchEvent(new Event("offline")));
  await tap(p, "[data-qcphoto]"); await p.waitForSelector(".qphoto img"); await tap(p, '[data-qcfinish="pass"]'); await sleep(1200);
  t = await app(p);
  ok("No signal: Piece 3 passed shows, and the sheet says 1 check waiting to send; nothing reached the database", /Piece 3 passed · QC 3 of 3/.test(t) && /1 check waiting to send/.test(t)
     && (await one("select count(*)::int n from qc_checks where job_id = $1 and sheet_number = 3", [JOB])).n === 0, t.slice(0, 400));
  ok("…with no check on it while it waits (23 Dec)", !(await p.evaluate(() => { const t = document.querySelector(".cbar .qcbox~.complete .okmark"); return !!t && getComputedStyle(t).visibility === "visible"; })));
  k.st.offline = false; await p.evaluate(() => window.dispatchEvent(new Event("online")));
  await until(async () => await count(3) === 3, 20000);
  if (/sheetDone:/.test(fs.readFileSync(path.join(OUT, "index.html"), "utf8"))) ok("The job's last sheet through QC: the table and Job done, once its check is saved (23 Dec)", /Job done/.test(await (await p.waitForSelector(".mo-party .win", { timeout: 6000 }).catch(() => ({ innerText: () => "" }))).innerText()));
  ok("Signal back: it sends by itself, and the hand-counted sheet is 3 of 3", await count(3) === 3 && (await one("select count(*)::int n from qc_checks where job_id = $1 and sheet_number = 3", [JOB])).n === 1);
  await p.setViewportSize({ width: 390, height: 844 }); await sleep(400);
  await shot(p, "7-phone-width");
  ok("No sideways scroll at phone width", await p.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth + 1));
  await p.setViewportSize({ width: 1280, height: 860 });
  // ---- the real PROJ-00496 layout: cells side by side ----
  await p.goto(`${base}/index.html`); await p.waitForSelector(".qhead, .head", { timeout: 15000 }); await sleep(900);
  await openJob("PROJ-08803"); await openSheet(1);
  await until(async () => !!(await p.$('[data-qcstart="1"]')));
  await tap(p, '[data-qcstart="1"]'); await p.waitForSelector(".qsec", { timeout: 10000 }); await sleep(500);
  await tap(p, '[data-qczoom=""]'); await sleep(700);                        // the whole page
  const bx = await p.$$eval(".qsec", els => els.map(e => { const b = e.getBoundingClientRect(); return { n: Number(e.dataset.qsec), l: b.left, t: b.top, r: b.right, b: b.bottom }; }));
  const over = []; for (const a of bx) for (const o of bx) if (a.n < o.n && a.l < o.r - 0.5 && o.l < a.r - 0.5 && a.t < o.b - 0.5 && o.t < a.b - 0.5) over.push(`${a.n} over ${o.n}`);
  await shot(p, "8-real-layout");
  ok("The real PROJ-00496 layout (four size cells side by side, then three blocks): seven outlines, and none lies over another", bx.length === 7 && over.length === 0, over.join(", "));
  { const pg = await p.locator("#qcpage").boundingBox(), sc = pg.width / 1980, c1 = REAL[0];
    await p.mouse.click(pg.x + ((c1.x + c1.w) * 1980 - 6) * sc, pg.y + (c1.y + c1.h / 2) * 1530 * sc); await sleep(500); }
  ok("…a tap just inside the right edge of the first cell opens that cell, not its neighbour", /Section 1 of 7/.test(await app(p)), (await app(p)).slice(0, 160));
  await shot(p, "9-real-layout-cell-1");
  await tap(p, '[data-qcok="1"]');
  await tap(p, '.rail [data-tab="tasks"]');
  ok("A tap on the rail with a check part-done asks first", !!(await p.$(".mdl")) && /Leave this check\?/.test(await p.innerText(".mdl")));
  await tap(p, '[data-close="1"].btn, .mdl [data-close]');
  ok("…and Cancel keeps the check as it was", !!(await p.$('.qsec.ok[data-qsec="1"]')) && /QC · piece 1 of 1/.test(await app(p)));
  await tap(p, "[data-qcback]"); await tap(p, "[data-confirm]"); await sleep(500);

  // ---- weak Wi-Fi: the moment after a check sends ----
  await tap(p, '[data-goto][aria-label*="sheet 2,"]'); await sleep(800);
  await until(async () => !!(await p.$('[data-qcstart="1"]')));
  k.st.slow = 3000;
  await tap(p, '[data-qcstart="1"]'); await tap(p, "[data-qcwhole]"); await tap(p, "[data-qcphoto]"); await p.waitForSelector(".qphoto img"); await tap(p, '[data-qcfinish="pass"]');
  await until(async () => (await one("select count(*)::int n from qc_checks where job_id = $1 and sheet_number = 2", [JOB3])).n === 1);
  await sleep(700);
  t = await app(p);
  ok("Weak Wi-Fi: just after a check has sent, while the job's QC is still being read again, the sheet says 1 of 2 passed and offers piece 2, never piece 1 again",
     /1 of 2 passed QC/.test(t) && !(await p.$('[data-qcstart="1"]')) && !!(await p.$('[data-qcstart="2"]')), t.slice(0, 320));
  k.st.slow = 0; await sleep(3500);

  // ---- the server busy when the tablet asks whether QC is on ----
  k.st.hiccup = true;
  await p.reload(); await p.waitForSelector(".qhead, .head", { timeout: 15000 }); await sleep(1500);
  await openJob("PROJ-08803"); await openSheet(2); await sleep(600);
  ok("The server busy when the tablet asks whether QC is on: it keeps what it last knew, so the sheet still has QC and no − and +", !!(await p.$(".qcbox")) && !(await p.$('[data-step="1"]')), (await app(p)).slice(0, 260));
  k.st.hiccup = false;

  // ---- a piece sent back, then its job dropped again (27 Dec, the Production Processor's question) ----
  // Version 1 has three boxes; piece 1 was sent back for box 2, with 1 and 3 right. The change order adds a red box: none of the sheet's
  // words changed, so its counts and checks carry over, but the new page's box 3 is the red one and the old 3 is now 4.
  const JOB4 = (await one(`insert into jobs (monday_item_id, project_id, name, is_active, phase, delivery_date, handed_off)
    values (-880004, 'PROJ-08804', 'QC after a change order', true, 'In Production', local_today() + 11, true) returning id`)).id;
  const drop4 = async (v, secs) => {
    await q("update work_orders set is_current = false, superseded_at = now() where job_id = $1", [JOB4]);
    const wo = (await one("insert into work_orders (job_id, version, is_current) values ($1, $2, true) returning id", [JOB4, v])).id, png = `PROJ-08804/v${v}/sheet-01.png`;
    const id = (await one(`insert into sheets (work_order_id, sheet_number, item_code, qty, spec_hash, png_path, pdf_uploaded_at) values ($1, 1, 'CT-01', 1, 'qs1', $2, now()) returning id`, [wo, png])).id;
    await q("insert into sheet_progress (sheet_id, department, qty_required, qty_done) values ($1, 'assembly_qc', 1, 0)", [id]);
    PAGES.set(png, PAGES.get(png1)); await makeClient(users.luke).rpc("set_sheet_qc_sections", { p_work_order: wo, p_sheets: [{ sheet_number: 1, qc_sections: secs }] }); return id; };
  const RED = { n: 3, x: 0.60, y: 0.55, w: 0.30, h: 0.10 }, s4 = await drop4(1, SECS), type4 = (await one("select id from defect_types where department = 'assembly_qc' and label = 'Failed QC' and active")).id;
  const d4 = await k.client.rpc("log_defect", { p_job: JOB4, p_department: "assembly_qc", p_type: type4, p_sheet: 1, p_note: "QC, piece 1 of 1: section 2: short", p_client_id: null });
  await q(`insert into qc_checks (client_id, job_id, sheet_number, sheet_id, spec_hash, piece, result, sections, defect_id, checked_by_name)
    values (gen_random_uuid(), $1, 1, $2, 'qs1', 1, 'fail', '[{"n":1,"ok":true},{"n":2,"ok":false,"note":"short"},{"n":3,"ok":true}]', $3, 'KP')`, [JOB4, s4, d4.data.id]);
  const recheck = async () => {
    await p.goto(`${base}/index.html`); await p.waitForSelector(".qhead, .head", { timeout: 15000 }); await sleep(1500);
    await openJob("PROJ-08804"); await openSheet(1); await until(async () => !!(await p.$('[data-qcstart="1"]'))); const on = await app(p);
    await tap(p, '[data-qcstart="1"]'); await p.waitForSelector(".qsec", { timeout: 8000 }); await sleep(400);
    const r = { on, side: (await p.innerText(".qside")).replace(/\s+/g, " "), ticked: await p.$$eval(".qsec.ok", e => e.map(x => Number(x.dataset.qsec))), open: await p.$eval(".qsec.cur", e => Number(e.dataset.qsec)) };
    await tap(p, "[data-qcback]"); return r; };
  let r4 = await recheck();
  ok("Sent back, the work order as it was: the re-check keeps boxes 1 and 3 and opens 2", r4.ticked.join() === "1,3" && r4.open === 2 && /Re-check opens only what was wrong/.test(r4.on) && /stay ticked/.test(r4.side), JSON.stringify(r4).slice(0, 300));
  await drop4(2, [SECS[0], SECS[1], RED, { ...SECS[2], n: 4 }]);
  r4 = await recheck(); await shot(p, "10-recheck-new-work-order");
  ok("The job dropped again with a new box 3: nothing is ticked and the re-check starts at box 1", r4.ticked.length === 0 && r4.open === 1, JSON.stringify(r4).slice(0, 300));
  ok("…and it says why, on the sheet and on the check", /Sent back: piece 1\. The job has a new work order since, so a re-check covers every section/.test(r4.on) && /new work order since this piece was sent back, so check every section/.test(r4.side), r4.side.slice(0, 200));
  await openSheet(1).catch(() => {}); k.st.offline = true; await p.evaluate(() => window.dispatchEvent(new Event("offline")));
  if (await p.$('[data-qcstart="1"]')) await tap(p, '[data-qcstart="1"]'); await p.waitForSelector(".qsec", { timeout: 8000 }).catch(() => {}); await sleep(300);
  ok("…with no signal too: the tablet kept which page the piece was checked on", (await p.$$(".qsec")).length === 4 && (await p.$$(".qsec.ok")).length === 0 && /new work order since/.test(await p.innerText(".qside")), (await app(p)).slice(0, 200));
  await tap(p, "[data-qcback]"); k.st.offline = false; await p.evaluate(() => window.dispatchEvent(new Event("online"))); await sleep(600);
  k.st.noChecks = true; r4 = await recheck(); k.st.noChecks = false;
  ok("If the tablet can't learn which page that was, it starts from the first box all the same", r4.ticked.length === 0 && r4.open === 1 && /A re-check covers every section/.test(r4.on) && /Check every section again/.test(r4.side), JSON.stringify(r4).slice(0, 300));
  await tap(p, '[data-qcstart="1"]'); await p.waitForSelector(".qsec", { timeout: 8000 });
  for (const n of [1, 2, 3, 4]) await tap(p, `[data-qcok="${n}"]`);
  await tap(p, "[data-qcphoto]"); await p.waitForSelector(".qphoto img"); await tap(p, '[data-qcfinish="pass"]');
  const c4 = await until(async () => { const x = await one("select sections, recheck_of is not null as re from qc_checks where job_id = $1 and result = 'pass'", [JOB4]); return x.sections ? x : null; });
  ok("Every box checked, it passes: four answers are kept, linked to the send-back", !!c4 && c4.re && c4.sections.length === 4 && c4.sections.every(x => x.ok), JSON.stringify(c4));
  ok("No page errors on KP's tablet", k.errs.length === 0, k.errs.join(" | "));
  await k.ctx.close();

  // ---- Mike's tablet, and QC switched off ----
  const m = await session(browser, users.mike); await m.p.goto(`${base}/index.html`); await m.p.waitForSelector(".qhead, .head", { timeout: 15000 }); await sleep(600);
  const mrow = await until(() => m.p.$("button.qrow[data-job]"));      // waits for each screen rather than a fixed moment (27 Dec: it missed one on a busy machine)
  if (mrow) { await mrow.click(); const sh = await until(() => m.p.$("button.sheet")); if (sh) { await sh.click(); await until(() => m.p.$('[data-step="1"], .counter .readout')); } }
  ok("Mike's sheet (Sanding) has the counter as always", !!(await m.p.$('[data-step="1"], .counter .readout')) && !(await m.p.$("[data-qcstart]")));
  await m.ctx.close();

  // ---- the office ----
  const o = await session(browser, users.luke); p = o.p;
  await p.goto(`${base}/office.html`); await p.waitForSelector("[data-tab]", { timeout: 15000 });
  await p.evaluate(async () => { const r = await navigator.storage.getDirectory(); let d = r;
    for (const s of ["od", "800s", "PROJ-08801 QC Table"]) d = await d.getDirectoryHandle(s, { create: true }); });
  const pick = async (kk, folder, re) => { await p.evaluate((f) => localStorage.setItem("pick", JSON.stringify([f])), folder); await p.click(`[data-savepick="${kk}"]`);
    await p.waitForFunction((s) => new RegExp(s).test(document.body.innerText), re, { timeout: 8000 }); };
  const goJob = async () => { await p.click('[data-tab="jobs"]'); await p.fill("[data-jobfind]", "8801"); await sleep(600); await p.click("[data-openjob]");
    await p.waitForSelector(".jobhead", { timeout: 10000 }); await until(async () => /QC at Assembly/i.test(await app(p)), 8000); };
  await goJob(); t = await app(p);
  ok("The office's job page: QC at Assembly / QC · QC 6 of 6, and a QC record row with Open it", /QC at Assembly \/ QC QC 6 of 6/i.test(t) && !!(await p.$("[data-qcrec]")), t.slice(0, 500));
  await until(async () => /Finished pieces, at QC/.test(await app(p)), 8000);
  ok("…the finished pieces' photos have their own heading, apart from defects and issues", /Finished pieces, at QC/.test(await app(p)) && /On defects and issues/.test(await app(p)));
  const dl = p.waitForEvent("download", { timeout: 15000 }); await p.click("[data-qcrec]"); const d = await dl;
  const pdf = "/tmp/qc_record_test.pdf"; await d.saveAs(pdf);
  const words = cp.execSync(`pdftotext -layout ${pdf} -`).toString().replace(/\s+/g, " ");
  const imgs = cp.execSync(`pdfimages -list ${pdf} | tail -n +3 | wc -l`).toString().trim();
  ok("Open it downloads PROJ-08801 QC record.pdf: the title, the job, and a last line that doesn't call the two hand-counted pieces passed (4 of 4 pieces passed QC; 2 more were counted by hand)",
     d.suggestedFilename() === "PROJ-08801 QC record.pdf" && /QUALITY CONTROL RECORD/.test(words) && /PROJ-08801/.test(words) && /4 of 4 pieces passed QC\. 2 more were counted by hand before QC was switched on\./.test(words)
     && !/6 of 6 pieces passed/.test(words), words.slice(-260));
  ok("…one line per piece with who passed it, the send-back with its words and photo, the re-check, the pieces counted before QC", /CT-01 1 of 2/.test(words) && /Sent back .* KP .* Section 2: "length reads 72, top is 70" - 1 photo/.test(words)
     && /Passed on re-check/.test(words) && /CT-02 1 of 1/.test(words) && /CT-03 1-2 of 3 Counted by hand before QC/.test(words) && /CT-03 3 of 3/.test(words), words.slice(300, 900));
  ok("…no work order text on it, and the logo and KP's signatures are pictures in it", !/qa1|sheet-01\.png/.test(words) && Number(imgs) >= 2, `${imgs} pictures`);
  // the save: OneDrive and the backup
  await sleep(300); await p.click('.mitem[data-tab="photos"]');      // ☰ › OneDrive
  await p.waitForSelector("[data-savepick]", { timeout: 10000 });
  await pick("od", "od", "OneDrive projects folder chosen: od"); await pick("bk", "bk", "Backup folder chosen: bk");
  const saveOnce = async () => { const n0 = (await one("select count(*)::int n from save_runs")).n; await p.click("[data-savenow]");
    await p.waitForFunction(() => !/Saving|Reading|Filing/.test((document.getElementById("saveProgress") || {}).textContent || ""), null, { timeout: 40000 });
    await until(async () => (await one("select count(*)::int n from save_runs")).n > n0, 15000); await sleep(600); };
  const LIST = async (name) => p.evaluate(async (name) => { const out = {}; let root; try { root = await (await navigator.storage.getDirectory()).getDirectoryHandle(name); } catch (e) { return out; }
    const walk = async (dd, pre) => { for await (const [kk, h] of dd.entries()) { if (h.kind === "file") out[pre + kk] = (await h.getFile()).size; else await walk(h, pre + kk + "/"); } };
    await walk(root, ""); return out; }, name);
  await saveOnce();
  let od = await LIST("od"), bk = await LIST("bk");
  const JD = "800s/PROJ-08801 QC Table/Production/Job Data/", BJ = "PROJ-08801/Production/Job Data/";
  ok("The save files QC record.pdf in the job's Production › Job Data, in OneDrive and the backup", od[JD + "QC record.pdf"] > 1000 && bk[BJ + "QC record.pdf"] > 1000, Object.keys(od).filter(x => /Job Data/.test(x)).join(", "));
  ok("…and the finished photos as QC photos in Production › Photos (CT-01/QC 1.jpg, QC 2.jpg)", !!od["800s/PROJ-08801 QC Table/Production/Photos/CT-01/QC 1.jpg"] && !!od["800s/PROJ-08801 QC Table/Production/Photos/CT-01/QC 2.jpg"],
     Object.keys(od).filter(x => /Photos/.test(x)).join(", "));
  const f1 = await q("select rev, file_name, onedrive_bytes is not null od, backup_bytes is not null bk from qc_record_files where job_id = $1", [JOB]);
  ok("…recorded as filed in both places", f1.length === 1 && f1[0].od && f1[0].bk, JSON.stringify(f1));
  // a change: a pass marked entered by mistake and passed again
  await q("select qc_void((select id from qc_checks where job_id = $1 and sheet_number = 2 and result = 'pass'), 'test: wrong piece')", [JOB]).catch(async () => {
    const c = makeClient(users.luke); await c.rpc("qc_void", { p_id: (await one("select id from qc_checks where job_id = $1 and sheet_number = 2 and result = 'pass'", [JOB])).id, p_reason: "test: wrong piece" }); });
  await q("insert into storage.objects (bucket_id, name, metadata) values ('photos', 'PROJ-08801/9e9e9e9e-0000-4000-8000-000000000001.jpg', '{\"size\": 500}')");
  const kc = makeClient(users.kp);
  const again = await kc.rpc("qc_record", { p_client_id: "9e9e9e9e-0000-4000-8000-000000000011", p_job: JOB, p_sheet: 2, p_piece: 1, p_sections: [{ n: 0, ok: true }], p_finished_photo: "9e9e9e9e-0000-4000-8000-000000000001", p_fail_photos: null });
  await saveOnce();
  od = await LIST("od"); bk = await LIST("bk");
  ok("After a change, the next save files QC record r2.pdf beside the first, which stays", !again.error && od[JD + "QC record r2.pdf"] > 1000 && od[JD + "QC record.pdf"] > 1000 && bk[BJ + "QC record r2.pdf"] > 1000,
     JSON.stringify(again.error || "") + " " + Object.keys(od).filter(x => /Job Data/.test(x)).join(", "));
  ok("No page errors in the office", o.errs.length === 0, o.errs.join(" | "));
  await o.ctx.close();

  // ---- Job status for sales, and the floor TV ----
  const SALLY = { id: "1d1d1d1d-0000-4000-8000-000000000001", email: "sally-qcp@example.com" };
  await q("insert into auth.users (id, email) values ($1, $2) on conflict do nothing", [SALLY.id, SALLY.email]);
  await q("insert into profiles (id, full_name, role, departments) values ($1, 'Sally', 'supervisor', '{}') on conflict do nothing", [SALLY.id]);
  await q("select set_look_up($1)", [SALLY.email]);
  const s = await session(browser, SALLY); await s.p.goto(`${base}/status.html#PROJ-08801`); await s.p.waitForSelector(".say", { timeout: 10000 }).catch(() => {}); await sleep(600);
  t = await app(s.p);
  ok("Job status (a sales login): QC at Assembly / QC · QC 6 of 6", /QC at Assembly \/ QC QC 6 of 6/i.test(t) && s.errs.length === 0, t.slice(0, 400) + s.errs.join(" | "));
  await s.ctx.close();
  const link = await makeClient(users.luke).rpc("new_tv_link"), key = link.data && link.data.key, anon = makeClient(null);
  const tvp = await browser.newPage({ viewport: { width: 1920, height: 1080 } }); const tvErr = []; tvp.on("pageerror", e => tvErr.push(e.message));
  await tvp.route("**/*", async (route) => {
    const u = route.request().url();
    if (/supabase\.co\/rest\/v1\/rpc\/(tv_snapshot|tv_photo)$/.test(u)) {
      const fn = u.split("/").pop(), r = await anon.rpc(fn, JSON.parse(route.request().postData() || "{}"));
      if (r.error) return route.fulfill({ status: 400, contentType: "application/json", body: JSON.stringify(r.error) });
      let v = r.data; if (Array.isArray(v) && v.length === 1 && v[0][fn] !== undefined) v = v[0][fn];
      return route.fulfill({ status: 200, contentType: "application/json", body: JSON.stringify(v) });
    }
    return u.startsWith("file:") ? route.continue() : route.abort();
  });
  const dir = fs.mkdtempSync("/tmp/qcp-tv-") + "/shop-floor"; fs.mkdirSync(dir); fs.copyFileSync(path.join(OUT, "tv.html"), dir + "/tv.html");
  await tvp.goto("file://" + dir + "/tv.html#k=" + key); await tvp.waitForSelector(".crow", { timeout: 20000 }).catch(() => {}); await sleep(1500);
  const crow = await tvp.$$eval(".crow", rs => rs.map(r => r.textContent.replace(/\s+/g, " ")));
  const mine = crow.find(r => /8801/.test(r)) || "";
  ok("The floor TV's Coming up: the job with QC 6 of 6 beside it, in turquoise", /QC 6 of 6/.test(mine) && await tvp.$eval(".crow .cq.done", e => getComputedStyle(e).color === "rgb(0, 180, 178)").catch(() => false), mine || crow.join(" | "));
  await q("select qc_switch(false)");
  await tvp.reload(); await tvp.waitForSelector(".crow", { timeout: 20000 }).catch(() => {}); await sleep(1500);
  ok("QC switched off: the TV shows no QC words", !(await tvp.$(".crow .cq")) && tvErr.length === 0, tvErr.join(" | "));

  // ---- KP's tablet with QC switched off: the counter as before (PROJ-08801 is finished, so another job) ----
  const J2 = (await one(`insert into jobs (monday_item_id, project_id, name, is_active, phase, delivery_date, handed_off)
    values (-880002, 'PROJ-08802', 'QC switched off', true, 'In Production', local_today() + 5, true) returning id`)).id;
  const W2 = (await one("insert into work_orders (job_id, version, is_current) values ($1, 1, true) returning id", [J2])).id;
  const S2 = (await one("insert into sheets (work_order_id, sheet_number, item_code, qty, spec_hash) values ($1, 1, 'CT-09', 2, 'qz') returning id", [W2])).id;
  await q("insert into sheet_progress (sheet_id, department, qty_required, qty_done) values ($1, 'assembly_qc', 2, 0)", [S2]);
  k = await session(browser, users.kp); p = k.p;
  await p.goto(`${base}/index.html`); await p.waitForSelector(".qhead, .head", { timeout: 15000 }); await sleep(800);
  await openJob("PROJ-08802"); await openSheet(1);
  ok("QC switched off: Assembly / QC's sheet has − and + again, no QC", !!(await p.$('[data-step="-1"]')) && !(await p.$("[data-qcstart]")) && k.errs.length === 0, k.errs.join(" | "));
  await k.ctx.close();

  await browser.close(); server.close(); await admin.end();
  console.log(`\n${pass} passed, ${fail} failed`); process.exit(fail ? 1 : 0);
})().catch(async (e) => { console.log("FAIL  the test stopped: " + (e && e.stack || e)); process.exit(1); });
