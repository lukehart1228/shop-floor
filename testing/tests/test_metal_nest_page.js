// 14 Dec (machine.html 2026-12-14.1, metal.html, sf-nest.js, metal_nest.sql): the Nest tab on the Bend-Tech's Machine files
// page, in Chromium, as the Bend-Tech's own login through the login path, with real Dragon part files (testing/dragon) sent
// through the real functions and a real folder (Chromium's private one stands in for the Dragon computer's).
//   - Get files, then the Nest tab: the parts read from the folder, by tube, with what's to cut
//   - a plan from cutoffs alone, then with the office's stick length; a job left out stays out; "already have";
//     full sticks limited; the Mark switch; (16 Dec) every job in a tube left out: the tube keeps its card and Put a job back
//   - Write the nest: the file in the folder's Nests folder passes the check and holds the plan; the database holds its parts
//   - Cut, Not all of it came off (21 Dec: Stick had errors, where the database has metal_stick_errors.sql), Not cut after all, Done with this nest
//   - a new revision at a new length asks before the count is trusted
//   - the Homag's login, the switch off, and (OLDDB=1) a database without metal_nest.sql: no Nest tab, Files as before
//   - the office's Metal page: To cut, Nests and the export, Setup (stick length, the numbers); ☰ Metal for managers
//   OUT=<folder with every page>  SHOTS=<folder for screenshots>  OLDDB=1
//   PLAYWRIGHT_BROWSERS_PATH=/opt/pw-browsers TZ=America/Indiana/Indianapolis node test_metal_nest_page.js
// Needs a seeded database (TEMPLATE=sync_base_new bash base/fresh.sh; with OLDDB=1, sync_base_old).
const fs = require("fs"), http = require("http"), path = require("path"), crypto = require("crypto");
const { chromium } = require("/home/claude/.npm-global/lib/node_modules/playwright");
const { makeClient, users, admin } = require("./pgsupa");
const SF = "/home/claude/sf", OUT = process.env.OUT || SF + "/out", SHOTS = process.env.SHOTS, OLDDB = !!process.env.OLDDB;
const DIRS = [OUT, SF + "/out", SF + "/test", SF + "/repo"];
const N = require(DIRS.map(d => path.join(d, "sf-nest.js")).find(f => fs.existsSync(f)));
const DRAGON = [process.env.DRAGON, SF + "/out/testing/dragon", SF + "/test/testing/dragon", SF + "/repo/testing/dragon"].filter(Boolean).find(d => fs.existsSync(path.join(d, "parts")));
let pass = 0, fail = 0;
const ok = (n, c, x = "") => { c ? pass++ : fail++; console.log(`${c ? "PASS" : "FAIL"}  ${n}${x ? "  — " + x : ""}`); };
const FAKE = (user) => `window.supabase = { createClient: () => {
  const call = (m) => window.__sb(m);
  const builder = (t) => { const calls = []; const p = new Proxy({}, { get(_, k) {
      if (k === "then") return (res, rej) => call({ kind: "from", t, calls }).then(res, rej);
      if (typeof k === "symbol") return undefined;
      return (...a) => { calls.push([k, a]); return p; }; } }); return p; };
  let session = { user: ${JSON.stringify(user)} };
  return { auth: { getSession: async () => ({ data: { session } }), signOut: async () => { session = null; return {}; }, onAuthStateChange: () => ({ data: { subscription: { unsubscribe() {} } } }),
                   signInWithPassword: async () => ({ data: null, error: { message: "not here" } }) },
    from: builder, rpc: (fn, args) => call({ kind: "rpc", fn, args }),
    storage: { from: (bucket) => ({
      download: async (path) => { const r = await call({ kind: "storage", op: "download", bucket, path });
        if (r.error) return r; const bin = atob(r.b64); const u = new Uint8Array(bin.length); for (let i = 0; i < bin.length; i++) u[i] = bin.charCodeAt(i); return { data: new Blob([u]), error: null }; },
      remove: async (paths) => call({ kind: "storage", op: "remove", bucket, paths }) }) } };
} };`;
const server = http.createServer((req, res) => {
  const p = req.url.split("?")[0].split("#")[0].replace(/^\/shop-floor\//, "/");
  const file = DIRS.map(d => path.join(d, p)).find(f => fs.existsSync(f) && fs.statSync(f).isFile());
  if (!file) { res.writeHead(404); return res.end(); }
  let body = fs.readFileSync(file);
  if (file.endsWith(".html")) body = Buffer.from(body.toString().replace(/(supabase\.js") integrity="[^"]+"/, "$1"));
  res.writeHead(200, { "Content-Type": file.endsWith(".js") ? "application/javascript" : file.endsWith(".css") ? "text/css" : "text/html" }); res.end(body);
});
const FOLDER = "Bend-Tech Parts";
const PICKER = (name) => { window.showDirectoryPicker = async () => (await navigator.storage.getDirectory()).getDirectoryHandle(name, { create: true }); };
async function session(browser, user, opt = {}) {
  const client = makeClient(user);
  const ctx = await browser.newContext({ viewport: { width: 1280, height: 1000 }, serviceWorkers: "block", acceptDownloads: true });
  await ctx.exposeBinding("__sb", async (_, m) => {
    if (m.kind === "rpc") return JSON.parse(JSON.stringify(await client.rpc(m.fn, m.args || {})));
    if (m.kind === "storage") { const st = client.storage.from(m.bucket);
      if (m.op === "remove") return JSON.parse(JSON.stringify(await st.remove(m.paths)));
      const r = await st.download(m.path); if (r.error) return { data: null, error: r.error };
      return { b64: Buffer.from(await r.data.arrayBuffer()).toString("base64"), error: null }; }
    let b = client.from(m.t); for (const [k, a] of m.calls) b = b[k](...a);
    return JSON.parse(JSON.stringify(await b));
  });
  await ctx.addInitScript(PICKER, FOLDER);
  if (opt.office) { await ctx.addInitScript(() => { if (!localStorage.getItem("sfo_pin")) localStorage.setItem("sfo_pin", JSON.stringify({ none: true })); });
    await ctx.route(/cdn\.jsdelivr\.net|cdnjs/, r => r.abort()); }
  await ctx.route(/fonts\.(googleapis|gstatic)/, r => r.abort());
  await ctx.route(/supabase-js@/, r => r.fulfill({ body: FAKE(user), contentType: "application/javascript", headers: { "Access-Control-Allow-Origin": "*" } }));
  const p = await ctx.newPage(); const errs = [];
  p.on("pageerror", e => errs.push(e.message));
  p.on("console", m => { if (m.type() === "error" && !/Failed to load resource/.test(m.text())) errs.push(m.text()); });
  p.on("dialog", d => { errs.push("a browser dialog opened: " + d.message()); d.dismiss().catch(() => {}); });
  return { ctx, p, errs };
}
const q = async (sql, a = []) => (await admin.query(sql, a)).rows;
const sha = (b) => crypto.createHash("sha256").update(b).digest("hex");
const L = makeClient(users.luke);
const partFile = (starts) => fs.readFileSync(path.join(DRAGON, "parts", fs.readdirSync(path.join(DRAGON, "parts")).find(f => f.startsWith(starts))));
let EXT = "btdp";      // a database from before dragon_parts.sql takes no .btdp: there the same bytes go as .step
async function send(project, item, part, body) {      // a Dragon part file sent to the Bend-Tech as Project Handoff sends it, through the real functions as Luke
  const r = await L.rpc("machine_file_new", { p_project: project, p_item: item, p_part: part, p_machine: "bendtech", p_original_name: `${part}.${EXT}`, p_size: body.length, p_sha256: sha(body), p_note: null });
  if (r.error) throw new Error(JSON.stringify(r.error));
  const up = await L.storage.from("machine-files").upload(r.data.path, body, { contentType: "application/octet-stream" }); if (up.error) throw new Error(JSON.stringify(up.error));
  const st = await L.rpc("machine_file_stored", { p_id: r.data.id }); if (st.error) throw new Error(JSON.stringify(st.error));
  return { id: r.data.id, name: r.data.file_name };
}
const text = (p, sel) => p.$eval(sel, e => e.innerText).catch(() => "");
const nestText = (p) => text(p, "#nestArea");
const shot = async (p, name) => { if (SHOTS) { fs.mkdirSync(SHOTS, { recursive: true }); await p.screenshot({ path: path.join(SHOTS, name + ".png"), fullPage: true }); } };
const until = async (fn, ms = 12000) => { const t = Date.now(); for (;;) { const v = await fn(); if (v) return v; if (Date.now() - t > ms) return v; await new Promise(r => setTimeout(r, 150)); } };
const idle = (p) => p.waitForFunction(() => !document.querySelector("#nestArea button[disabled]"), null, { timeout: 15000 }).catch(() => {});
const nestFiles = (p) => p.evaluate(async (folder) => { const out = {}; let d; try { d = await (await (await navigator.storage.getDirectory()).getDirectoryHandle(folder)).getDirectoryHandle("Nests"); } catch (e) { return out; }
  for await (const [k, h] of d.entries()) if (h.kind === "file") { const u = new Uint8Array(await (await h.getFile()).arrayBuffer()); let s = ""; for (let i = 0; i < u.length; i += 32768) s += String.fromCharCode.apply(null, u.subarray(i, i + 32768)); out[k] = btoa(s); } return out; }, FOLDER);
const TWO = '2.000" x 2.000" - 0.080" Square', ONE = '1.000" x 1.000" - 0.075" Square';

(async () => {
  await new Promise(r => server.listen(0, "127.0.0.1", r));
  const base = `http://127.0.0.1:${server.address().port}/shop-floor/`;
  const browser = await chromium.launch();
  await admin.query("select lab_allow('luke@example.com')");
  for (const m of ["homag", "bendtech"]) { await admin.query(`insert into auth.users (id, email) select gen_random_uuid(), '${m}@example.com' where not exists (select 1 from auth.users where email = '${m}@example.com')`);
    await admin.query(`select machine_allow('${m}@example.com', '${m}')`); }
  const userOf = async (e) => ({ id: (await q("select id from auth.users where email = $1", [e]))[0].id, email: e });
  const BT = await userOf("bendtech@example.com"), HO = await userOf("homag@example.com");
  const has = (await q("select to_regprocedure('public.metal_board()') is not null y"))[0].y;
  if (OLDDB && has) { console.log("SKIP  The new page on a database without metal_nest.sql: it's live since 15 Dec, so the old database has it (last shown 14 Dec 2026)"); await browser.close(); server.close(); process.exit(0); }
  if (!(await q("select to_regprocedure('public.zip_bendtech_kind(text)') is not null y"))[0].y) EXT = "step";
  const leg = partFile("Written - plain leg"), tab = partFile("T06"), cross = partFile("Written - plain cross"), miter = partFile("Written - miter");
  const sent = [await send("PROJ-00418", "TA-01", "Post Leg", leg), await send("PROJ-00418", "TA-01", "Tab Rail", tab), await send("PROJ-00501", "TB-02", "Cross Member", cross),
    await send("PROJ-00501", "TB-02", "Miter", miter), await send("PROJ-00502", "TC-01", "Leg", leg)];

  if (OLDDB || !has) {
    // ---- a database without metal_nest.sql: the new page is the old page ----
    const s = await session(browser, BT), p = s.p; await p.goto(base + "machine.html");
    await p.waitForSelector("#pickBtn", { timeout: 15000 }); await p.click("#pickBtn");
    await p.waitForSelector("#getBtn:not([disabled])", { timeout: 9000 }); await p.click("#getBtn");
    await p.waitForFunction(() => /Just now/.test(document.querySelector("#results").textContent) && !document.querySelector("#getBtn"), null, { timeout: 30000 });
    const got = (await q("select count(*)::int n from machine_files where id = any($1) and picked_up_at is not null", [sent.map(x => x.id)]))[0].n;
    ok("On a database without metal_nest.sql the new page shows no Nest tab, and Get files works as before (5 part files got)", !has && got === 5 && await p.$eval("#tabs", e => e.hidden) && !(await p.$eval("#filesArea", e => e.hidden)) && s.errs.length === 0, `got ${got}; ${s.errs.join("; ")}`);
    await s.ctx.close(); await browser.close(); server.close();
    console.log(`\n${pass} PASS, ${fail} FAIL`); process.exit(fail ? 1 : 0);
  }
  await admin.query("select metal_nest_switch(true)");

  // ---- 1. the Homag's login: no Nest tab ----
  let s = await session(browser, HO), p = s.p; await p.goto(base + "machine.html");
  await p.waitForSelector("#area:not([hidden])", { timeout: 15000 }); await p.waitForTimeout(600);
  ok("The Homag's login sees no Nest tab, with the switch on", await p.$eval("#tabs", e => e.hidden) && s.errs.length === 0, s.errs.join("; "));
  await s.ctx.close();

  // ---- 2. the Bend-Tech: Get files, then the Nest tab ----
  s = await session(browser, BT); p = s.p; await p.goto(base + "machine.html");
  await p.waitForSelector("#area:not([hidden])", { timeout: 15000 });
  await p.waitForSelector("#tabs:not([hidden])", { timeout: 9000 });
  await p.click("#tabNest");
  ok("Before the folder is chosen, the Nest tab says to choose it first", /Choose or allow the folder in the box above first/.test(await nestText(p)), await nestText(p));
  await p.click("#pickBtn"); await p.waitForFunction(() => /part files are waiting/.test(document.querySelector("#nestArea").innerText), null, { timeout: 9000 }).catch(() => {});
  ok("With part files not yet got, the Nest tab says 5 are waiting and points at the Files tab", /5 part files are waiting/.test(await nestText(p)) && /Nothing to cut/.test(await nestText(p)), await nestText(p));
  await p.click("#nestArea [data-act=files]"); await p.waitForSelector("#getBtn:not([disabled])", { timeout: 9000 }); await p.click("#getBtn");
  await p.waitForFunction(() => /Just now/.test(document.querySelector("#results").textContent) && !document.querySelector("#getBtn"), null, { timeout: 30000 });
  await until(async () => (await q("select count(*)::int n from metal_parts"))[0].n === 5);
  let parts = await q("select project_id, part, material_name, length_in::float len, qty_needed, plain, labelled, edited from metal_parts order by project_id, part");
  ok("Get files: the five part files are read from the folder and recorded: tube, length, how many, plain, labelled, none changed",
    parts.length === 5 && parts.find(x => x.part === "Post Leg").len === 29 && parts.find(x => x.part === "Post Leg").qty_needed === 80 && parts.find(x => x.part === "Post Leg").plain && parts.find(x => x.part === "Post Leg").labelled
    && parts.find(x => x.part === "Tab Rail").material_name === TWO && !parts.find(x => x.part === "Tab Rail").plain && parts.find(x => x.part === "Miter").len === 52 && parts.find(x => x.part === "Cross Member").material_name === ONE
    && parts.every(x => !x.edited), JSON.stringify(parts));
  await until(async () => /Nest \(189 to cut\)/.test(await text(p, "#tabNest")));
  ok("The Nest tab's label counts what's to cut: 189 (80 + 1 + 20 + 8 + 80)", /Nest \(189 to cut\)/.test(await text(p, "#tabNest")), await text(p, "#tabNest"));
  await p.click("#tabNest"); await p.waitForFunction(() => /161 to cut/.test(document.querySelector("#nestArea").innerText), null, { timeout: 9000 }).catch(() => {});
  let t = await nestText(p);
  ok("The Nest tab lists both tubes: the 2\" tube with 161 to cut across 2 jobs, the 1\" with 28; neither has a stick length yet, so cutoffs only",
    t.includes(TWO) && /161 to cut · 2 jobs/.test(t) && t.includes(ONE) && /28 to cut · 1 job/.test(t) && (t.match(/hasn’t set this tube’s stick length, so cutoffs only/g) || []).length === 2 && !/waiting/.test(t), t);
  await shot(p, "1 nest home");

  // ---- 3. a plan from a cutoff alone ----
  await p.click(`#nestArea [data-act=plan][data-tube='${TWO.replace(/'/g, "\\'")}']`);
  await p.waitForSelector("#cutForm");
  t = await nestText(p);
  ok("Plan a nest: jobs soonest due first as chips, the office hasn't set a stick length so only cutoffs, and the plan asks for the cutoffs", /Jobs in this nest/.test(t) && /PROJ-00418/.test(t) && /PROJ-00502/.test(t)
    && /only cutoffs can be nested/.test(t) && /Add the cutoffs you have/.test(t) && !(await p.$("#fullIn")) && !(await p.$("[data-act=write]")), t);
  await p.fill("#cutIn", "nine"); await p.press("#cutIn", "Enter");
  ok("A cutoff that isn't a length is turned away in words", /Type a length like/.test(await text(p, "#cutMsg")) && !(await p.$(".cutchip")));
  await p.fill("#cutIn", "96 1/2"); await p.press("#cutIn", "Enter"); await p.waitForSelector(".cutchip");
  t = await nestText(p);
  const want1 = N.plan({ parts: [{ id: "a", length: 29, owed: 80, plain: true }, { id: "b", length: 12.1425, owed: 1, plain: false }, { id: "c", length: 29, owed: 80, plain: true }], cutoffs: [96.5], full: null });
  ok(`The 96 1/2" cutoff becomes one stick, as the planner gives it (${want1.sticks[0].parts.length} parts, left ${Math.floor(want1.sticks[0].tail * 8) / 8}")`, /1 stick/.test(t) && /Stick 1 · the 96 1\/2" cutoff/.test(t)
    && (await p.$$(".stick .pc")).length === want1.sticks[0].parts.length && /Left over/.test(t) && !!(await p.$("[data-act=write]")), t);

  // ---- 4. the office sets the stick length; a job left out; already have; full sticks; marks ----
  let r = await L.rpc("metal_tube_save", { p_material: TWO, p_stick_length_in: 240 }); if (r.error) throw new Error(JSON.stringify(r.error));
  await p.click("#refreshBtn"); await p.waitForSelector("#fullIn", { timeout: 9000 });
  ok("Once the office has set 20 ft, Check again brings the full-stick box; the cutoff typed is still there", /Full 20 ft sticks/.test(await nestText(p)) && (await p.$$(".cutchip")).length === 1);
  await p.click("#nestArea [data-act=job][data-project='PROJ-00502']"); await idle(p);
  await until(async () => (await q("select left_out from metal_job_out where project_id = 'PROJ-00502'"))[0]?.left_out === true);
  t = await nestText(p);
  ok("Tapping PROJ-00502 leaves it out: the chip says left out, the database remembers it, and the plan is for PROJ-00418 alone", /left out/.test(t) && (await q("select left_out from metal_job_out where project_id = 'PROJ-00502'"))[0].left_out === true
    && !/PROJ-00502 · TC-01/.test(t.split("The plan")[1] || "") && /PROJ-00418 · TA-01/.test(t.split("The plan")[1] || ""), (t.split("The plan")[1] || "").slice(0, 300));
  await p.click("#nestArea [data-act=parts]"); await p.waitForSelector("[data-hand]");
  const legId = (await q("select id from metal_parts where part = 'Post Leg'"))[0].id, railId = (await q("select id from metal_parts where part = 'Tab Rail'"))[0].id;
  await p.fill(`[data-hand='${legId}']`, "10"); await p.dispatchEvent(`[data-hand='${legId}']`, "change"); await idle(p);
  await until(async () => (await q("select hand_n from metal_parts where id = $1", [legId]))[0].hand_n === 10);
  await p.fill(`[data-hand='${legId}']`, "10"); await p.dispatchEvent(`[data-hand='${legId}']`, "change"); await idle(p);
  ok("Already have 10 legs, typed twice: the database holds 10, and 70 are left to cut", (await q("select hand_n, owed from v_metal_parts where id = $1", [legId]))[0].hand_n === 10 && (await q("select owed from v_metal_parts where id = $1", [legId]))[0].owed === 70);
  const input = (full) => ({ parts: [{ id: legId, length: 29, owed: 70, plain: true }, { id: railId, length: 12.1425, owed: 1, plain: false }], cutoffs: [96.5], full: { length: 240, count: full } });
  const want = N.plan(input(null));
  t = await nestText(p);
  ok(`The plan is the planner's: ${want.totals.sticks} sticks (1 cutoff and ${want.totals.full} full), ${want.totals.parts} on the Dragon, ${want.totals.sawn} by saw`, new RegExp(`${want.totals.sticks} sticks \\(1 cutoff and ${want.totals.full} full\\) · ${want.totals.parts} on the Dragon, ${want.totals.sawn} by saw`).test(t)
    && (await p.$$eval(".stk", es => es.reduce((n, e) => n + Number(e.dataset.sticks), 0))) === want.totals.sticks && /Sticks 2 to \d+ · \d+ full 20 ft sticks, each like this/.test(t) && /saw 1 × Post Leg/.test(t), (t.split("The plan")[1] || "").slice(0, 400));
  await p.fill("#fullIn", "2"); await p.dispatchEvent("#fullIn", "change"); await p.waitForFunction(() => /won’t fit/.test(document.querySelector("#nestArea").innerText), null, { timeout: 5000 }).catch(() => {});
  const want2 = N.plan(input(2)); t = await nestText(p);
  ok(`With only 2 full sticks the plan says ${want2.totals.unplaced} parts won't fit and stay to cut`, new RegExp(`${want2.totals.unplaced} parts won’t fit`).test(t) && (await p.$$eval(".stk", es => es.reduce((n, e) => n + Number(e.dataset.sticks), 0))) === want2.totals.sticks, (t.split("The plan")[1] || "").slice(0, 300));
  await p.fill("#fullIn", ""); await p.dispatchEvent("#fullIn", "change"); await p.waitForFunction(() => !/won’t fit/.test(document.querySelector("#nestArea").innerText), null, { timeout: 5000 }).catch(() => {});
  ok("Marking starts on with two kinds of part, and says the Tab Rail has no label in its file", await p.$eval("[data-act=marks][data-on='1']", e => e.getAttribute("aria-pressed") === "true") && /More than one kind of part, so marking starts on/.test(await nestText(p))
    && /No label in the file, so not marked: Tab Rail/.test(await nestText(p)));
  await shot(p, "2 the plan");

  // ---- 5. Write the nest ----
  await p.click("[data-act=write]");
  await p.waitForFunction(() => /In Dragon, open/.test(document.querySelector("#nestArea").innerText) || document.querySelector("#nestArea > .bad"), null, { timeout: 30000 });
  t = await nestText(p);
  let files = await nestFiles(p), names = Object.keys(files).sort();
  let run = (await q("select * from metal_runs order by made_at desc limit 1"))[0];
  const all = names.map(n => new Uint8Array(Buffer.from(files[n], "base64")));
  const bad = names.length ? all.flatMap(b => N.verifyNest(b, { dead: 10.5 })) : ["no file"];
  const nests = all.map(b => N.readNest(b)), nest = { sticks: nests.flatMap(x => x.sticks), head: nests.length ? nests[0].head : [], masters: new Map(nests.flatMap(x => [...x.masters.values()]).map(m => [m.name, m])) };
  const big = all.reduce((t, b) => t + b.length, 0) / 1048576;
  ok(`Write the nest: the screen names the file${names.length > 1 ? "s" : ""} to open in Dragon, in the folder's Nests folder (${names.length} file${names.length > 1 ? "s, split by stick: " + big.toFixed(1) + " MB of marked legs against the office's 8 MB" : ""})`, /In Dragon, open/.test(t) && names.length >= 1 && names.every(n => t.includes(n))
    && names.every(n => /^Nest \d{4}-\d\d-\d\d \d{4} 2\.000in x 2\.000in - 0\.080in Square( \(\d of \d\))?\.btnp$/.test(n)) && (names.length === 1 || /a nest this size is split by stick/.test(t)) && all.every(b => b.length <= 8.4 * 1048576) && s.errs.length === 0, `${names.join(", ")} ${s.errs.join("; ")}`);
  ok(`The file${names.length > 1 ? "s" : ""} in the folder pass the nest check, hold the plan's ${want.totals.sticks} sticks in the plan's order, and each length is the entered one less 1", whole inches`, bad.length === 0 && nest.sticks.length === want.totals.sticks
    && nest.sticks.every((st, i) => st.length === want.sticks[i].given && st.parts.length === want.sticks[i].parts.length) && nest.sticks[0].length === 95 && nest.sticks[1].length === 239, bad.join("; "));
  ok("In the file: the 2\" tube's own header, parts named by job, item and part, AllowFlips False, and the labelled legs keep their marks",
    nest.head[9] === "MaterialName: " + TWO && [...nest.masters.keys()].sort().join("|") === "PROJ-00418 TA-01 Post Leg|PROJ-00418 TA-01 Tab Rail" && nests.every(x => x.head.includes("AllowFlips: False"))
    && [...nest.masters.values()].find(m => /Post Leg/.test(m.name)).actions.some(N.isLabel), nest.head[9]);
  const legRef = N.readPart(new Uint8Array(leg), "x"), legIn = [...nest.masters.values()].find(m => /Post Leg/.test(m.name));
  ok("The leg's cut list in the nest is its part file's, untouched", JSON.stringify(legIn.actions) === JSON.stringify(legRef.actions));
  const held = (await q("select in_nest, owed, cut_dragon from v_metal_parts where id = $1", [legId]))[0];
  ok(`The database keeps the nest: filed, with each file's fingerprint and its sticks; ${want.totals.parts - 1 + want.totals.sawn} legs held in it, none cut yet`, run && run.filed_at && run.files.length === names.length && run.files.every(f => names.includes(f.name) && f.sha256 === sha(Buffer.from(all[names.indexOf(f.name)])))
    && run.files.flatMap(f => f.sticks).join() === want.sticks.map((_, i) => i + 1).join()
    && held.in_nest === (want.placed[legId] || 0) + (want.sawn[legId] || 0) && held.cut_dragon === 0 && held.owed === 70 - held.in_nest, JSON.stringify(held));
  await shot(p, "3 the nest written");

  // ---- 6. cut, not all of it, not cut after all, done ----
  await p.click("[data-act=cut][data-no='1']"); await idle(p); await p.waitForSelector(".card.sk.done", { timeout: 9000 });
  let c = (await q("select cut_dragon, cut_hand - hand_n sawn from v_metal_parts where id = $1", [legId]))[0];
  const s1 = want.sticks[0], legs1 = s1.parts.filter(x => x === legId).length, saw1 = (s1.saw.find(x => x.id === legId) || { n: 0 }).n;
  ok(`Cut ✓ on stick 1: it turns to Cut with the time, and its ${legs1} legs${saw1 ? " and " + saw1 + " by saw" : ""} count`, c.cut_dragon === legs1 && c.sawn === saw1 && /Cut \w+ \d+/.test(await text(p, ".card.sk.done")), JSON.stringify(c));
  // 21 Dec: on a database with metal_stick_errors.sql the link is Stick had errors (how many came off wrong, and why); without it, Not all of it came off
  const errorsPage = /Stick had errors/.test(await text(p, "[data-act=fix][data-no='2']"));
  await p.click("[data-act=fix][data-no='2']"); await p.waitForSelector(errorsPage ? "form.errs" : "form.fix");
  if (errorsPage) { await p.fill(`form.errs [data-miss='${legId}']`, "2"); await p.click("form.errs [data-act=why][data-why=bad_cut]"); await p.click("form.errs button[type=submit]"); }
  else { await p.fill(`form.fix [data-cut='${legId}']`, "5"); await p.click("form.fix button[type=submit]"); }
  await idle(p);
  await until(async () => (await q("select cut from metal_stick_parts where run_id = $1 and stick_no = 2 and part_id = $2", [run.id, legId]))[0].cut === 5);
  c = (await q("select cut, sawn, planned, saw_planned from metal_stick_parts where run_id = $1 and stick_no = 2 and part_id = $2", [run.id, legId]))[0];
  ok(`${errorsPage ? "Stick had errors on stick 2: 2 legs bad, so 5" : "Not all of it came off stick 2: 5 legs typed, 5"} counted, and the screen says the rest are still to cut`, c.cut === 5 && c.planned === 7 && /Came off: 5 of 7 Post Leg/.test(await nestText(p)), JSON.stringify(c) + (await nestText(p)).slice(0, 200));
  await p.click("[data-act=uncutstick][data-no='2']"); await idle(p);
  await until(async () => (await q("select cut_at from metal_run_sticks where run_id = $1 and stick_no = 2", [run.id]))[0].cut_at === null);
  ok("Not cut after all: stick 2 is back to not cut and its parts are held again", (await q("select cut_at from metal_run_sticks where run_id = $1 and stick_no = 2", [run.id]))[0].cut_at === null && !!(await p.$("[data-act=cut][data-no='2']")));
  await p.click("[data-act=cut][data-no='2']"); await idle(p);
  await p.click("[data-act=sure]"); await p.waitForSelector("[data-act=done]");
  const openN = want.totals.sticks - 2;
  ok(`Done with this nest asks first: ${openN} sticks aren't marked cut and their parts go back`, new RegExp(`${openN} sticks aren’t marked cut`).test(await nestText(p)));
  await p.click("[data-act=done]"); await idle(p); await p.waitForFunction(() => /That nest is finished/.test(document.querySelector("#nestArea").innerText), null, { timeout: 9000 }).catch(() => {});
  run = (await q("select * from metal_runs where id = $1", [run.id]))[0];
  c = (await q("select cut_dragon, cut_hand, in_nest, owed from v_metal_parts where id = $1", [legId]))[0];
  const cutLegs = want.sticks.slice(0, 2).reduce((n, st) => n + st.parts.filter(x => x === legId).length, 0), sawLegs = want.sticks.slice(0, 2).reduce((n, st) => n + st.saw.reduce((m, x) => m + x.n, 0), 0);
  ok(`Yes, done: the nest is finished, ${cutLegs} legs cut and ${sawLegs} by saw stay counted, nothing is held, and ${80 - 10 - cutLegs - sawLegs} are to cut again`, run.status === "done" && c.cut_dragon === cutLegs && c.cut_hand === 10 + sawLegs && c.in_nest === 0
    && c.owed === 80 - 10 - cutLegs - sawLegs && /That nest is finished/.test(await nestText(p)) && /Nests lately/.test(await nestText(p)) && s.errs.length === 0, JSON.stringify(c) + s.errs.join("; "));
  await shot(p, "4 after the nest");

  // ---- 7. marks off, all one part: a second nest in the same tube ----
  await p.click(`#nestArea [data-act=plan][data-tube='${TWO.replace(/'/g, "\\'")}']`); await p.waitForSelector("#fullIn");
  await p.fill("#fullIn", "1"); await p.dispatchEvent("#fullIn", "change"); await p.waitForFunction(() => /1 stick/.test(document.querySelector("#nestArea .sum")?.innerText || ""), null, { timeout: 5000 }).catch(() => {});
  ok("The next nest, all legs: marking starts off", await p.$eval("[data-act=marks][data-on='0']", e => e.getAttribute("aria-pressed") === "true") && /All one part, so marking starts off/.test(await nestText(p)), (await nestText(p)).slice(0, 200));
  await p.click("[data-act=write]"); await p.waitForFunction(() => /In Dragon, open/.test(document.querySelector("#nestArea").innerText) || document.querySelector("#nestArea > .bad"), null, { timeout: 30000 });
  files = await nestFiles(p); const name2 = Object.keys(files).find(n => !names.includes(n));
  const txt2 = name2 ? Buffer.from(files[name2], "base64").toString("utf8") : "Part ID Text:";
  ok("Written with marks off: the file holds no label stroke and is a fraction of the size", !!name2 && !/Part ID Text:/.test(txt2) && N.verifyNest(new Uint8Array(Buffer.from(files[name2], "base64"))).length === 0 && files[name2].length < files[names[0]].length / 10, `${name2} · ${Object.keys(files).join(", ")} · ${(await nestText(p)).slice(0, 400)}`);
  await p.click("[data-act=resave]"); await idle(p); await p.waitForFunction(() => /Saved again/.test(document.querySelector("#nestArea").innerText), null, { timeout: 9000 }).catch(() => {});
  const again = await nestFiles(p);
  ok("Save the file again writes the same nest over itself (ID numbers aside)", /Saved again/.test(await nestText(p)) && Object.keys(again).length === names.length + 1
    && Buffer.from(again[name2], "base64").toString().replace(/ID: \{.*\}/g, "") === txt2.replace(/ID: \{.*\}/g, ""));
  await p.click("[data-act=sure]"); await p.click("[data-act=done]"); await idle(p);

  // ---- 7b. 16 Dec: every job left in a tube is left out; the tube keeps a way back ----
  const T2 = `[data-tube='${TWO.replace(/'/g, "\\'")}']`;
  await p.waitForSelector(`#nestArea [data-act=plan]${T2}`, { timeout: 9000 });
  const cardOf = (tube) => p.$$eval("#nestArea section.tube", (es, tube) => (es.find(e => e.querySelector("h3")?.textContent === tube) || {}).innerText || "", tube);
  t = await cardOf(TWO);
  ok("On the Nest tab's tubes, a tube with a job left out says so beside what's to cut (2\" tube: PROJ-00502 is out; the 1\" tube has none)", /to cut · 1 job · .*1 job left out/.test(t) && /Plan a nest/.test(t) && !/left out/.test(await cardOf(ONE)), t);
  await p.click(`#nestArea [data-act=plan]${T2}`); await p.waitForSelector("#nestArea [data-act=job][data-project='PROJ-00418']");
  await p.click("#nestArea [data-act=job][data-project='PROJ-00418']"); await idle(p);
  await until(async () => (await q("select left_out from metal_job_out where project_id = 'PROJ-00418'"))[0]?.left_out === true);
  await p.click("#nestArea [data-act=home]"); await p.waitForSelector("#nestArea [data-act=plan]", { timeout: 9000 });
  const owed418 = (await q("select coalesce(sum(owed), 0)::int n from v_metal_parts where project_id = 'PROJ-00418' and material_name = $1", [TWO]))[0].n;
  t = await nestText(p);
  const card2 = await cardOf(TWO);
  ok(`Both jobs in the 2" tube left out: the tube still has its card, saying nothing to cut now and naming PROJ-00418 (${owed418} to cut) and PROJ-00502 (80), with Put a job back`,
    owed418 > 0 && /Nothing to cut now\. Left out: PROJ-00418 \(\d+ to cut/.test(card2) && card2.includes(`PROJ-00418 (${owed418} to cut`) && /PROJ-00502 \(80 to cut/.test(card2) && /Put a job back/.test(card2)
    && !new RegExp("Nothing to cut in:[^\\n]*" + TWO.replace(/[.*+?^${}()|[\]\\"]/g, "\\$&")).test(t), card2 || t.slice(0, 500));
  await shot(p, "4b both jobs left out");
  await p.click(`#nestArea [data-act=plan]${T2}`); await p.waitForSelector("#nestArea [data-act=job][data-project='PROJ-00418']");
  t = await nestText(p);
  ok("Put a job back opens the tube: both chips say left out, and the plan says every job here is left out", (await p.$$("#nestArea .jobchip.out[data-act=job]")).length === 2 && /No parts to nest: every job here is left out/.test(t), t.slice(0, 400));
  await p.click("#nestArea [data-act=job][data-project='PROJ-00418']"); await idle(p);
  await until(async () => (await q("select left_out from metal_job_out where project_id = 'PROJ-00418'"))[0]?.left_out === false);
  await p.click("#nestArea [data-act=home]"); await p.waitForSelector(`#nestArea [data-act=plan]${T2}.go`, { timeout: 9000 }).catch(() => {});
  t = await cardOf(TWO);
  ok(`Tapping PROJ-00418 puts it back: the database says so, and the tube has Plan a nest again with ${owed418} to cut and 1 job left out`, (await q("select left_out from metal_job_out where project_id = 'PROJ-00418'"))[0].left_out === false
    && !!(await p.$(`#nestArea [data-act=plan]${T2}.go`)) && new RegExp(`${owed418} to cut · 1 job · .*1 job left out`).test(t) && s.errs.length === 0, t.slice(0, 400) + s.errs.join("; "));
  await shot(p, "4c one put back");

  // ---- 8. a new revision at a new length asks ----
  await send("PROJ-00418", "TA-01", "Post Leg", tab);                 // revision 2: the 12.1425" part in the leg's place
  await p.click("#tabFiles"); await p.click("#refreshBtn"); await p.waitForSelector("#getBtn:not([disabled])", { timeout: 9000 }); await p.click("#getBtn");
  await p.waitForFunction(() => /Just now/.test(document.querySelector("#results").textContent) && !document.querySelector("#getBtn"), null, { timeout: 30000 });
  await until(async () => (await q("select ask is not null y from metal_parts where id = $1", [legId]))[0].y);
  await p.click("#tabNest"); await p.waitForSelector("[data-act=restart]", { timeout: 9000 });
  t = await nestText(p);
  ok("A new revision of the leg at a new length: the old file goes to Old revisions, and the Nest tab asks whether the legs already made still count", /Post Leg \(PROJ-00418 · TA-01\) has a new revision: 29" is now 12\.143"/.test(t) && /already made\. Do they still count/.test(t)
    && /Moved into/.test(await text(p, "#results")), t.slice(0, 400));
  await p.click("[data-act=restart]"); await idle(p);
  await until(async () => (await q("select ask is null y from metal_parts where id = $1", [legId]))[0].y);
  await p.waitForSelector("[data-act=restart]", { state: "detached", timeout: 9000 }).catch(() => {});
  c = (await q("select cut_dragon, cut_hand, owed, qty_needed from v_metal_parts where id = $1", [legId]))[0];
  ok("Start the count again: nothing counts as made, and all the new file asks for are to cut", c.cut_dragon === 0 && c.cut_hand === 0 && c.owed === c.qty_needed && !(await p.$("[data-act=restart]")), JSON.stringify(c));

  // ---- 9. a part file edited on the Dragon's computer, and one gone from the folder ----
  await p.evaluate(async ([folder, name]) => { const d = await (await (await (await (await navigator.storage.getDirectory()).getDirectoryHandle(folder)).getDirectoryHandle("500s")).getDirectoryHandle("PROJ-00501")).getDirectoryHandle("TB-02");
    const fh = await d.getFileHandle(name), body = await (await fh.getFile()).text(); const w = await fh.createWritable(); await w.write(body.replace("Quantity: {35}", "Quantity: {36}")); await w.close();
    await d.removeEntry(name.replace("Cross-Member", "Miter")); }, [FOLDER, sent[2].name]);
  await p.click("#refreshBtn");
  await until(async () => (await q("select edited from metal_parts where part = 'Cross Member'"))[0].edited === true);
  await p.waitForFunction(() => /couldn’t be read/.test(document.querySelector("#nestArea").innerText), null, { timeout: 9000 }).catch(() => {});
  const cm = (await q("select edited, qty_needed from metal_parts where part = 'Cross Member'"))[0]; t = await nestText(p);
  ok("A part file changed on the Dragon's computer is read as it now is and marked changed (20 became 30); one moved out of its folder is named and left out of every nest",
    cm.edited === true && cm.qty_needed === 30 && /1 part file couldn’t be read/.test(t) && /Miter/.test(t) && /moved or renamed/.test(t), JSON.stringify(cm) + t.slice(0, 300));
  await s.ctx.close();

  // ---- 10. the office's Metal page ----
  s = await session(browser, users.luke); p = s.p; await p.goto(base + "metal.html");
  await p.waitForSelector("nav.tabs button", { timeout: 15000 });
  t = await text(p, "#app");
  ok("The office's Metal page, To cut: both tubes, each job with its parts and counts, the 1\" tube flagged for its stick length", /To cut/.test(t) && t.includes(TWO) && t.includes(ONE) && /PROJ-00418/.test(t) && /Tab Rail/.test(t)
    && /left out at the Dragon/.test(t) && /changed on the Dragon's computer/.test(t) && /no stick length yet/.test(t) && s.errs.length === 0, t.slice(0, 500) + s.errs.join("; "));
  await shot(p, "5 office to cut");
  await p.click("nav.tabs [data-tab=setup]"); await p.waitForSelector("#rules");
  await p.fill(`[data-tube='${ONE.replace(/'/g, "\\'")}']`, "24'"); await p.click(`[data-savetube='${ONE.replace(/'/g, "\\'")}']`);
  await until(async () => Number((await q("select stick_length_in from metal_tubes where material_name = $1", [ONE]))[0].stick_length_in) === 288);
  await p.waitForSelector(".banner.ok", { timeout: 9000 }).catch(() => {});
  ok("Setup: typing 24' for the 1\" tube saves 288\" and says so", Number((await q("select stick_length_in from metal_tubes where material_name = $1", [ONE]))[0].stick_length_in) === 288 && /A full stick of .* is 24 ft/.test(await text(p, ".banner.ok")));
  await p.fill("#rules [name=kerf]", "0.1875"); await p.fill("#rules [name=dead]", "9"); await p.click("#rules button[type=submit]");
  await p.waitForSelector(".banner:not(.ok)", { timeout: 9000 }).catch(() => {});
  ok("The numbers: a dead zone under the machine's 10.035\" is refused in words, and nothing is saved", /10\.035/.test(await text(p, "#app")) && Number((await q("select saw_kerf_in from metal_settings"))[0].saw_kerf_in) === 0.125);
  await p.waitForSelector("#rules"); await p.fill("#rules [name=kerf]", "0.1875"); await p.fill("#rules [name=dead]", "10.5"); await p.click("#rules button[type=submit]");
  await until(async () => Number((await q("select saw_kerf_in from metal_settings"))[0].saw_kerf_in) === 0.1875);
  ok("The numbers: a 3/16\" kerf is saved", Number((await q("select saw_kerf_in from metal_settings"))[0].saw_kerf_in) === 0.1875);
  await p.waitForSelector("#rules"); await p.fill("#rules [name=maxMb]", "100"); await p.click("#rules button[type=submit]");    // 16 Dec: up to 100 MB
  await until(async () => Number((await q("select max_nest_mb from metal_settings"))[0].max_nest_mb) === 100);
  const mb100 = Number((await q("select max_nest_mb from metal_settings"))[0].max_nest_mb) === 100;
  await p.waitForSelector("#rules"); await p.fill("#rules [name=maxMb]", "101"); await p.click("#rules button[type=submit]"); await p.waitForTimeout(800);
  ok("The numbers: the largest nest file takes 100 MB, says Up to 100, and 101 doesn't save", mb100 && Number((await q("select max_nest_mb from metal_settings"))[0].max_nest_mb) === 100
     && /Up to 100\./.test(await text(p, "#rules")) && (await p.getAttribute("#rules [name=maxMb]", "max")) === "100");
  await p.click("nav.tabs [data-tab=nests]"); await p.waitForSelector("details.run");
  t = await text(p, "#app");
  const [dl] = await Promise.all([p.waitForEvent("download", { timeout: 9000 }), p.click("#exp")]);
  const csv = fs.readFileSync(await dl.path(), "utf8").replace(/^﻿/, "").trim().split("\r\n");
  ok("Nests: both nests listed with how many sticks were cut; Export for Claude gives one row per nest with tube used, parts and scrap", (await p.$$("details.run")).length === 2 && /2 of \d+ sticks cut/.test(t)
    && csv.length === 3 && csv[0].startsWith("Nest,Tube,Written") && csv.slice(1).every(l => /Nest \d{4}/.test(l) && l.includes("PROJ-00418")) && /Dragon nests \d{4}-\d\d-\d\d\.csv/.test(dl.suggestedFilename()), csv.slice(0, 2).join(" | ").slice(0, 300));
  await shot(p, "6 office nests");
  await s.ctx.close();
  s = await session(browser, users.willie || users.mike); p = s.p; await p.goto(base + "metal.html"); await p.waitForFunction(() => /For managers/.test(document.body.innerText), null, { timeout: 15000 }).catch(() => {});
  ok("A floor login opening the Metal page is told it's for managers, and is shown nothing", /For managers/.test(await text(p, "#app")) && !/PROJ-00418/.test(await text(p, "#app")));
  await s.ctx.close();
  s = await session(browser, users.luke, { office: true }); p = s.p; await p.goto(base + "office.html"); await p.waitForSelector(".menu .mitem", { timeout: 20000 }); await p.waitForTimeout(1500);
  await p.waitForTimeout(400);
  let menu = await p.$$eval(".menu .mitem, .menu a", es => es.map(e => e.querySelector("span").textContent.trim()));      /* 30 Dec: a page's name, without its orange number */
  ok("The office's ☰ lists Metal for a manager while nesting is on", menu.includes("Metal"), menu.join(" · "));
  await s.ctx.close();

  // ---- 11. the switch off ----
  await admin.query("select metal_nest_switch(false)");
  s = await session(browser, users.luke, { office: true }); p = s.p; await p.goto(base + "office.html"); await p.waitForSelector(".menu .mitem", { timeout: 20000 }); await p.waitForTimeout(1500);
  await p.waitForTimeout(400);
  menu = await p.$$eval(".menu .mitem, .menu a", es => es.map(e => e.querySelector("span").textContent.trim()));      /* 30 Dec: a page's name, without its orange number */
  ok("Switch off: no Metal in the office's ☰", !menu.includes("Metal") && menu.includes("Inventory"), menu.join(" · "));
  await s.ctx.close();
  s = await session(browser, BT); p = s.p; await p.goto(base + "machine.html");
  await p.waitForSelector("#area:not([hidden])", { timeout: 15000 }); await p.waitForTimeout(1200);
  ok("Switch off: the Bend-Tech's page shows no Nest tab, and Files is as it was", await p.$eval("#tabs", e => e.hidden) && !(await p.$eval("#filesArea", e => e.hidden)) && /Got lately/.test(await text(p, "#area")) && s.errs.length === 0, s.errs.join("; "));
  await s.ctx.close();

  await browser.close(); server.close();
  console.log(`\n${pass} PASS, ${fail} FAIL`);
  process.exit(fail ? 1 : 0);
})().catch(e => { console.log("FAIL  the test stopped: " + (e && e.stack || e)); process.exit(1); });
