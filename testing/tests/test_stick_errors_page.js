// 21 Dec (machine.html 2026-12-21.1, metal.html 2026-12-21.1, metal_stick_errors.sql): Stick had errors and Re-nest the misses on the
// Bend-Tech's Nest tab, in Chromium, as the Bend-Tech's own login through the login path, with real Dragon part files (testing/dragon)
// and a real folder (Chromium's private one stands in for the Dragon computer's).
//   - a nest of full sticks written; stick 1 Cut ✓; stick 2 Stick had errors: misses need a why, then 2 legs bad (bad cut)
//   - the stick says Had errors and the nest offers Re-nest the misses; Change what came off wrong comes back filled in
//   - Re-nest the misses: what goes in (the misses and the sticks not cut yet), the plan the planner gives, a full stick added only
//     when they don't fit, the bad stick's leftover added; Write: the -2 file in Nests passes the nest check, the old nest is
//     finished with its sticks not cut crossed off, the screen names the old file to close and the sticks crossed off
//   - a re-nest of the -2 is the -3
//   - the office's ☰ Metal: the stick's why, Replaced by, and Export for Claude's error columns
//   - (OLDDB=1) a database without metal_stick_errors.sql: the new page shows Not all of it came off, and no re-nest
//   OUT=<folder with every page>  SHOTS=<folder for screenshots>  OLDDB=1
//   PLAYWRIGHT_BROWSERS_PATH=/opt/pw-browsers TZ=America/Indiana/Indianapolis node test_stick_errors_page.js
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
const TWO = '2.000" x 2.000" - 0.080" Square';
const T2 = `[data-tube='${TWO.replace(/'/g, "\\'")}']`;
const runOf = async (id) => (await q("select * from metal_runs where id = $1", [id]))[0];
const stickParts = async (run, no) => q("select part_id, planned, cut, saw_planned, sawn from metal_stick_parts where run_id = $1 and stick_no = $2 order by part_id", [run, no]);

(async () => {
  await new Promise(r => server.listen(0, "127.0.0.1", r));
  const base = `http://127.0.0.1:${server.address().port}/shop-floor/`;
  const browser = await chromium.launch();
  await admin.query("select lab_allow('luke@example.com')");
  await admin.query(`insert into auth.users (id, email) select gen_random_uuid(), 'bendtech@example.com' where not exists (select 1 from auth.users where email = 'bendtech@example.com')`);
  await admin.query(`select machine_allow('bendtech@example.com', 'bendtech')`);
  const BT = { id: (await q("select id from auth.users where email = 'bendtech@example.com'"))[0].id, email: "bendtech@example.com" };
  const hasErr = (await q("select to_regprocedure('public.metal_run_renest(uuid,uuid,jsonb)') is not null y"))[0].y;
  if (OLDDB && hasErr) { console.log("SKIP  The new page on a database without metal_stick_errors.sql: it's live since 22 Dec, so the old database has it (last shown 21 Dec 2026)"); await browser.close(); server.close(); process.exit(0); }
  if (!(await q("select to_regprocedure('public.zip_bendtech_kind(text)') is not null y"))[0].y) EXT = "step";
  const leg = partFile("Written - plain leg"), tab = partFile("T06");
  await send("PROJ-00418", "TA-01", "Post Leg", leg); await send("PROJ-00418", "TA-01", "Tab Rail", tab);
  await admin.query("select metal_nest_switch(true)");
  let r = await L.rpc("metal_tube_save", { p_material: TWO, p_stick_length_in: 240 }); if (r.error) throw new Error(JSON.stringify(r.error));

  const s = await session(browser, BT), p = s.p; await p.goto(base + "machine.html");
  await p.waitForSelector("#area:not([hidden])", { timeout: 15000 }); await p.click("#pickBtn");
  await p.waitForSelector("#getBtn:not([disabled])", { timeout: 9000 }); await p.click("#getBtn");
  await p.waitForFunction(() => /Just now/.test(document.querySelector("#results").textContent) && !document.querySelector("#getBtn"), null, { timeout: 30000 });
  await until(async () => (await q("select count(*)::int n from metal_parts"))[0].n === 2);
  const legId = (await q("select id from metal_parts where part = 'Post Leg'"))[0].id, railId = (await q("select id from metal_parts where part = 'Tab Rail'"))[0].id;
  await p.click("#tabNest"); await p.waitForSelector(`#nestArea [data-act=plan]${T2}`, { timeout: 9000 });
  await p.click(`#nestArea [data-act=plan]${T2}`); await p.waitForSelector("#fullIn");
  await p.fill("#fullIn", "4"); await p.dispatchEvent("#fullIn", "change");
  await p.waitForFunction(() => /4 sticks/.test(document.querySelector("#nestArea .sum")?.innerText || ""), null, { timeout: 5000 }).catch(() => {});
  await p.click("[data-act=write]");
  await p.waitForFunction(() => /In Dragon, open/.test(document.querySelector("#nestArea").innerText) || document.querySelector("#nestArea > .bad"), null, { timeout: 30000 });
  let run = (await q("select * from metal_runs order by made_at desc limit 1"))[0];
  const oldFiles = (run.files || []).map(f => f.name);
  ok("A nest of 4 full sticks is written to start from", run && run.status === "open" && oldFiles.length >= 1 && s.errs.length === 0, `${oldFiles.join(", ")} ${s.errs.join("; ")}`);

  if (OLDDB || !hasErr) {
    // ---- a database without metal_stick_errors.sql: the new page as before ----
    const t = await nestText(p);
    ok("On a database without metal_stick_errors.sql the new page offers Not all of it came off, never Stick had errors or a re-nest", !hasErr && /Not all of it came off/.test(t) && !/Stick had errors|Re-nest/.test(t), t.slice(0, 300));
    await p.click("[data-act=fix][data-no='2']"); await p.waitForSelector("form.fix");
    await p.fill(`form.fix [data-cut='${legId}']`, "5"); await p.click("form.fix button[type=submit]"); await idle(p);
    await until(async () => (await stickParts(run.id, 2)).find(x => x.part_id === legId)?.cut === 5);
    const t2 = await nestText(p);
    ok("Not all of it came off stick 2 still works there: 5 counted, and no re-nest is offered", (await stickParts(run.id, 2)).find(x => x.part_id === legId).cut === 5 && !/Re-nest/.test(t2) && /Came off: 5 of 7 Post Leg/.test(t2) && s.errs.length === 0, t2.slice(0, 300) + s.errs.join("; "));
    await s.ctx.close(); await browser.close(); server.close();
    console.log(`\n${pass} PASS, ${fail} FAIL`); process.exit(fail ? 1 : 0);
  }

  // ---- 1. Cut ✓, then Stick had errors ----
  await p.click("[data-act=cut][data-no='1']"); await idle(p); await p.waitForSelector(".card.sk.done", { timeout: 9000 });
  ok("Cut ✓ on stick 1 counts in full, and its why stays empty", (await stickParts(run.id, 1)).every(x => x.cut === x.planned && x.sawn === x.saw_planned)
    && (await q("select why from metal_stick_whys where run_id = $1 and stick_no = 1", [run.id]))[0]?.why == null);
  let t = await nestText(p);
  ok("A stick not cut offers Stick had errors in place of Not all of it came off", /Stick had errors/.test(await text(p, "[data-act=fix][data-no='2']")) && !/Not all of it came off/.test(t), t.slice(0, 300));
  await p.click("[data-act=fix][data-no='2']"); await p.waitForSelector("form.errs");
  t = await text(p, "form.errs");
  ok("Stick had errors asks how many of each came off bad or didn't cut, says the rest count as cut, and has the four whys", /How many of each came off bad or didn’t cut\. The rest count as cut/.test(t)
    && (await p.$$("form.errs [data-act=why]")).length === 4 && /Bad cut/.test(t) && /Didn’t cut/.test(t) && /Bad material/.test(t) && /Machine stopped/.test(t), t);
  const planned2 = (await stickParts(run.id, 2)).find(x => x.part_id === legId).planned;
  await p.fill(`form.errs [data-miss='${legId}']`, "2"); await p.click("form.errs button[type=submit]");
  await p.waitForTimeout(300);
  ok("Saving misses without a why is stopped on the tablet: Tap why it went wrong, and nothing is sent", /Tap why it went wrong/.test(await text(p, "#errMsg")) && (await q("select cut_at from metal_run_sticks where run_id = $1 and stick_no = 2", [run.id]))[0].cut_at === null);
  await p.click("form.errs [data-act=why][data-why=bad_cut]");
  ok("Tapping Bad cut marks it, and the 2 typed stay in the box", await p.$eval("form.errs [data-why=bad_cut]", e => e.getAttribute("aria-pressed") === "true") && await p.$eval(`form.errs [data-miss='${legId}']`, e => e.value) === "2");
  await shot(p, "e1 stick had errors");
  await p.click("form.errs button[type=submit]"); await idle(p);
  await until(async () => (await q("select why from metal_stick_whys where run_id = $1 and stick_no = 2", [run.id]))[0]?.why === "bad_cut");
  const sp2 = (await stickParts(run.id, 2)).find(x => x.part_id === legId);
  t = await nestText(p);
  ok(`Saved: 2 of the ${planned2} legs are to cut again, the rest count as cut; the stick says Had errors: bad cut`, sp2.cut === planned2 - 2 && /Had errors: bad cut\./.test(t) && new RegExp(`Came off: ${planned2 - 2} of ${planned2} Post Leg`).test(t)
    && /Had errors/.test(await text(p, ".card.sk.done:nth-of-type(3) .tag, .card.sk .tag.warn")), JSON.stringify(sp2) + t.slice(0, 300));
  ok("The nest says 2 parts came off wrong on 1 stick, can be planned again with the 2 sticks not cut yet, and offers Re-nest the misses", /2 parts came off wrong on 1 stick\. They can be planned again with the 2 sticks not cut yet/.test(t) && !!(await p.$("[data-act=renest]")), t.slice(0, 600));
  await p.click("[data-act=fix][data-no='2']"); await p.waitForSelector("form.errs");
  ok("Change what came off wrong opens with 2 and Bad cut already set", await p.$eval(`form.errs [data-miss='${legId}']`, e => e.value) === "2" && await p.$eval("form.errs [data-why=bad_cut]", e => e.getAttribute("aria-pressed") === "true"));
  await p.click("form.errs [data-act=nofix]");
  await shot(p, "e2 the nest with errors");

  // ---- 2. Re-nest the misses ----
  await p.click("[data-act=renest]"); await p.waitForSelector("#rnForm");
  t = await nestText(p);
  const rn = await runOf(run.id), sticks = await q("select stick_no, cut_at from metal_run_sticks where run_id = $1 order by stick_no", [run.id]);
  const uncut = sticks.filter(x => !x.cut_at).map(x => x.stick_no);
  const onUncut = async (id) => { let n = 0; for (const no of uncut) for (const x of await stickParts(run.id, no)) if (x.part_id === id) n += x.planned + x.saw_planned; return n; };
  const legsIn = 2 + await onUncut(legId), railsIn = await onUncut(railId);
  ok(`Re-nest the misses names the new file (${run.name}-2) and lists what goes in: the 2 legs that came off wrong and the ${legsIn - 2} on the ${uncut.length} sticks not cut yet`, /Re-nest the misses/.test(t) && t.includes(`It becomes a new nest file, ${run.name}-2.`) && /2 came off wrong/.test(t) && new RegExp(`${legsIn - 2} on sticks not cut yet`).test(t)
    && new RegExp(`Sticks of this nest not cut yet: ${uncut.map(n => `Stick ${n}`).join(".* · ")}`).test(t), t.slice(0, 700));
  const inp = (cutoffs, full) => ({ parts: [{ id: legId, length: 29, owed: legsIn, plain: true }].concat(railsIn ? [{ id: railId, length: 12.1425, owed: railsIn, plain: false }] : []), cutoffs, full: { length: 240, count: full }, rules: { dead: 10.5, trim: 1, keep: 28, kerf: 0.125 } });
  let k = 0, want; for (; k < 20; k++) { want = N.plan(inp([], uncut.length + k)); if (!want.left.length) break; }
  const sticksShown = () => p.$$eval(".stk", es => es.reduce((n, e) => n + Number(e.dataset.sticks), 0));
  ok(`The plan is the planner's on the sticks not cut yet: ${want.totals.sticks} sticks, ${want.totals.parts} on the Dragon${k ? `, ${k} full stick added` : ", none added"}`, (await sticksShown()) === want.totals.sticks
    && new RegExp(`${want.totals.parts} on the Dragon`).test(await text(p, "#nestArea .sum")) && (k ? /full stick(s are| is) added/.test(await nestText(p)) : !/added: the misses/.test(await nestText(p))), (await text(p, "#nestArea .sum")) + " k=" + k);
  // three more legs than fit on what's there: a stick is added
  const extra = await q("select owed from v_metal_parts where id = $1", [legId]);
  await p.fill("#rnIn", "abc"); await p.press("#rnIn", "Enter");
  ok("A leftover that isn't a length is turned away in words", /Type a length like/.test(await text(p, "#rnMsg")));
  await p.fill("#rnIn", "60"); await p.press("#rnIn", "Enter"); await p.waitForSelector("#nestArea .cutchip");
  let k2 = 0, want2; for (; k2 < 20; k2++) { want2 = N.plan(inp([60], uncut.length + k2)); if (!want2.left.length) break; }
  t = await nestText(p);
  ok(`The bad stick's 60" leftover is added and the plan follows the planner: ${want2.totals.sticks} sticks (${want2.totals.cutoffs} cutoff), ${want2.totals.parts} on the Dragon`, (await sticksShown()) === want2.totals.sticks
    && new RegExp(`${want2.totals.parts} on the Dragon`).test(await text(p, "#nestArea .sum")) && (want2.totals.cutoffs ? /Stick 1 · the 60" cutoff/.test(t) : /60" leftover isn’t used/.test(t)), t.split("The plan")[1]?.slice(0, 300));
  await shot(p, "e3 re-nest plan");
  await p.click("[data-act=rnwrite]");
  await p.waitForFunction(() => /This nest replaces/.test(document.querySelector("#nestArea").innerText) || document.querySelector("#nestArea > .bad:not(:has(b))"), null, { timeout: 30000 }).catch(() => {});
  const files = await nestFiles(p), newName = `${run.name}-2.btnp`;
  const run2 = (await q("select r.*, n.renest_no, n.crossed from metal_runs r join metal_renests n on n.run_id = r.id where n.old_run_id = $1", [run.id]))[0];
  const bytes2 = files[newName] ? new Uint8Array(Buffer.from(files[newName], "base64")) : null;
  const bad2 = bytes2 ? N.verifyNest(bytes2, { dead: 10.5 }) : ["no file " + newName + " among " + Object.keys(files).join(", ")];
  const n2 = bytes2 ? N.readNest(bytes2) : { sticks: [] };
  ok(`Write: ${newName} is in the Nests folder beside the old file, passes the nest check and holds the plan's ${want2.totals.sticks} sticks`, bad2.length === 0 && n2.sticks.length === want2.totals.sticks
    && oldFiles.every(f => files[f]) && n2.sticks.every((st, i) => st.length === want2.sticks[i].given), bad2.join("; "));
  const oldNow = await runOf(run.id), released = await q("select stick_no from metal_run_sticks where run_id = $1 and released_at is not null order by stick_no", [run.id]);
  ok(`The old nest is finished: its sticks not cut (${uncut.join(", ")}) are crossed off; the new one is open as -2 and holds what was missed and those sticks`, oldNow.status === "done" && released.map(x => x.stick_no).join() === uncut.join()
    && run2 && run2.status === "open" && run2.renest_no === 2 && run2.crossed.join() === uncut.join() && run2.filed_at, JSON.stringify({ released, run2: run2 && { no: run2.renest_no, crossed: run2.crossed } }));
  const c = (await q("select in_nest, owed, cut_dragon from v_metal_parts where id = $1", [legId]))[0];
  ok(`The count: legs held in the -2 (${(want2.placed[legId] || 0) + (want2.sawn[legId] || 0)}), nothing cut twice`, c.in_nest === (want2.placed[legId] || 0) + (want2.sawn[legId] || 0) && c.cut_dragon === (await stickParts(run.id, 1)).filter(x => x.part_id === legId).reduce((t, x) => t + x.cut, 0) + planned2 - 2, JSON.stringify(c));
  t = await nestText(p);
  ok("The screen opens the -2 nest, says to close the old file in Dragon and open this one, and names the old sticks crossed off", new RegExp(`In Dragon, open[\\s\\S]*${newName.replace(/[.*+?^${}()|[\]\\]/g, "\\$&")}`).test(t)
    && new RegExp(`This nest replaces ${run.name.replace(/[.*+?^${}()|[\]\\]/g, "\\$&")}`).test(t) && oldFiles.every(f => t.includes(f)) && uncut.every(n => new RegExp(`Stick ${n} \\(a full 20 ft stick\\)`).test(t))
    && (await p.$$("#nestArea .xoff")).length === uncut.length && s.errs.length === 0, t.slice(0, 700) + s.errs.join("; "));
  await shot(p, "e4 the -2 nest");

  // ---- 3. a re-nest of the -2 is the -3 ----
  await p.click("[data-act=fix][data-no='1']"); await p.waitForSelector("form.errs");
  const first = (await stickParts(run2.id, 1))[0];
  await p.fill(`form.errs [data-miss='${first.part_id}']`, "1"); await p.click("form.errs [data-act=why][data-why=machine_stopped]"); await p.click("form.errs button[type=submit]"); await idle(p);
  await until(async () => (await q("select why from metal_stick_whys where run_id = $1 and stick_no = 1", [run2.id]))[0]?.why === "machine_stopped");
  await p.click("[data-act=renest]"); await p.waitForSelector("#rnForm");
  await p.click("[data-act=rnwrite]"); await p.waitForFunction(() => /This nest replaces/.test(document.querySelector("#nestArea").innerText) && /-3/.test(document.querySelector("#nestArea").innerText), null, { timeout: 30000 }).catch(() => {});
  const run3 = (await q("select r.name, n.renest_no from metal_runs r join metal_renests n on n.run_id = r.id where n.old_run_id = $1", [run2.id]))[0];
  ok("A stick of the -2 marked Machine stopped and re-nested: the next nest is the -3, named from the first", run3 && run3.renest_no === 3 && run3.name === `${run.name}-3` && !!(await nestFiles(p))[`${run.name}-3.btnp`] && s.errs.length === 0, JSON.stringify(run3) + s.errs.join("; "));
  await s.ctx.close();

  // ---- 4. the office's ☰ Metal ----
  const o = await session(browser, users.luke), op = o.p;
  await op.goto(base + "metal.html"); await op.waitForSelector("nav.tabs button", { timeout: 15000 });
  await op.click("nav.tabs [data-tab=nests]"); await op.waitForSelector("details.run", { timeout: 9000 });
  await op.$$eval("details.run", es => es.forEach(e => e.open = true));
  t = await text(op, "#app");
  ok("☰ Metal › Nests: the first nest says Replaced by its -2, its stick shows (bad cut), its sticks crossed off say where they went; the -2 says it is a re-nest", new RegExp(`Replaced by ${run.name.replace(/[.*+?^${}()|[\]\\]/g, "\\$&")}-2`).test(t)
    && /came off \(bad cut\)/.test(t) && /not cut: crossed off, on /.test(t) && new RegExp(`Re-nest of ${run.name.replace(/[.*+?^${}()|[\]\\]/g, "\\$&")}:`).test(t) && o.errs.length === 0, t.slice(0, 600) + o.errs.join("; "));
  const [dl] = await Promise.all([op.waitForEvent("download", { timeout: 9000 }), op.click("#exp")]);
  const csv = fs.readFileSync(await dl.path(), "utf8").replace(/^\ufeff/, ""), rows = csv.trim().split(/\r\n/).map(l => { const out = []; let cur = "", qd = false;
    for (let i = 0; i < l.length; i++) { const ch = l[i]; if (qd) { if (ch === '"' && l[i + 1] === '"') { cur += '"'; i++; } else if (ch === '"') qd = false; else cur += ch; }
      else if (ch === '"') qd = true; else if (ch === ",") { out.push(cur); cur = ""; } else cur += ch; } out.push(cur); return out; });
  const hd = rows[0], row1 = rows.find(x => x[0] === run.name), col = (n) => hd.indexOf(n);
  ok("Export for Claude: the error columns at the end, and the first nest's row: 1 stick with errors, 2 parts, 2 bad cut, why by stick, replaced by the -2",
    ["Sticks with errors", "Parts that came off wrong", "Bad cut", "Didn't cut", "Bad material", "Machine stopped", "Why, by stick", "Re-nest of", "Replaced by", "Sticks crossed off"].every(n => col(n) > col("Keep (in)"))
    && row1 && row1[col("Sticks with errors")] === "1" && row1[col("Parts that came off wrong")] === "2" && row1[col("Bad cut")] === "2" && row1[col("Why, by stick")] === "2: bad cut" && row1[col("Replaced by")] === `${run.name}-2`, csv.split("\r\n").slice(0, 3).join(" | "));
  await o.ctx.close();
  await browser.close(); server.close();
  console.log(`\n${pass} PASS, ${fail} FAIL`); process.exit(fail ? 1 : 0);
})().catch(e => { console.log("FAIL  the test stopped: " + (e && e.stack || e)); process.exit(1); });
