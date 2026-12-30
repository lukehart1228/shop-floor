// 24 Nov (hotfix, machine.html 2026-11-24.1 live / 2026-11-24.2 test): the Machine files page's folder box always fills in.
// On 24 Nov the Homag's Chrome never answered which folder it remembered: the box stayed empty with no button and Get files
// stayed grey, so four programs couldn't be got. Here Chromium is made to do the same (IndexedDB that never answers, a
// permission question that never answers, an answer that comes late, a folder Chrome has blocked) and the page must give a way
// on each time, ending with the files saved and checked by fingerprint. The plain path is shown unchanged.
//   PAGE=<machine.html to try>  LIVEPAGE=<today's live machine.html, to show the bug>  DIR=<folder with the other files>  SHOTS=<folder for screenshots>
//   PLAYWRIGHT_BROWSERS_PATH=/opt/pw-browsers TZ=America/Indiana/Indianapolis node test_machine_folder.js
// Needs a seeded database with machine_files.sql (TEMPLATE=sync_base_new bash base/fresh.sh).
const fs = require("fs"), http = require("http"), path = require("path"), crypto = require("crypto");
const { chromium } = require("/home/claude/.npm-global/lib/node_modules/playwright");
const { makeClient, users, admin } = require("./pgsupa");
const PAGE = process.env.PAGE || "/home/claude/sf/out/machine.html";
const SHOTS = process.env.SHOTS;   // a folder: screenshots of the new boxes, for a look before handing over
const LIVEPAGE = process.env.LIVEPAGE || "/home/claude/sf/repo/machine.html";
const DIRS = [process.env.DIR, "/home/claude/sf/out", "/home/claude/sf/test", "/home/claude/sf/repo"].filter(Boolean);
let pass = 0, fail = 0, skip = 0;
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
let pageFile = PAGE;
const server = http.createServer((req, res) => {
  const p = req.url.split("?")[0].split("#")[0].replace(/^\/shop-floor\//, "/");
  const file = p === "/machine.html" ? pageFile : DIRS.map(d => path.join(d, p)).find(f => fs.existsSync(f) && fs.statSync(f).isFile());
  if (!file) { res.writeHead(404); return res.end(); }
  let body = fs.readFileSync(file);
  if (file.endsWith(".html")) body = Buffer.from(body.toString().replace(/(supabase\.js") integrity="[^"]+"/, "$1"));
  res.writeHead(200, { "Content-Type": file.endsWith(".js") ? "application/javascript" : file.endsWith(".css") ? "text/css" : "text/html" }); res.end(body);
});
// Chrome on the Homag, made to misbehave by the address's #flags: hangidb (IndexedDB never answers), lateidb (answers after
// 9 s), hangperm (the permission question never answers), denied (Chrome has blocked the folder until it's picked again).
const MISBEHAVE = () => {
  const f = location.hash;
  window.showDirectoryPicker = async () => { window.__picked = true; return (await navigator.storage.getDirectory()).getDirectoryHandle("homag", { create: true }); };
  if (/hangidb|lateidb/.test(f)) { const real = IDBFactory.prototype.open;
    IDBFactory.prototype.open = function (name, v) { const fake = {}; if (/lateidb/.test(f)) setTimeout(() => { const r = real.call(indexedDB, name, v);
      r.onupgradeneeded = (e) => { fake.result = r.result; fake.onupgradeneeded && fake.onupgradeneeded(e); };
      r.onsuccess = (e) => { fake.result = r.result; fake.onsuccess && fake.onsuccess(e); }; r.onerror = (e) => { fake.error = r.error; fake.onerror && fake.onerror(e); }; }, 9000);
      return fake; }; }
  if (/hangperm/.test(f)) FileSystemHandle.prototype.queryPermission = () => new Promise(() => {});
  if (/denied/.test(f)) { FileSystemHandle.prototype.queryPermission = async () => window.__picked ? "granted" : "prompt";
    FileSystemHandle.prototype.requestPermission = async () => "denied"; }
};
async function session(browser, user) {
  const client = makeClient(user);
  const ctx = await browser.newContext({ viewport: { width: 1280, height: 900 }, serviceWorkers: "block" });
  await ctx.exposeBinding("__sb", async (_, m) => {
    if (m.kind === "rpc") return JSON.parse(JSON.stringify(await client.rpc(m.fn, m.args || {})));
    if (m.kind === "storage") { const st = client.storage.from(m.bucket);
      if (m.op === "remove") return JSON.parse(JSON.stringify(await st.remove(m.paths)));
      const r = await st.download(m.path); if (r.error) return { data: null, error: r.error };
      return { b64: Buffer.from(await r.data.arrayBuffer()).toString("base64"), error: null }; }
    let b = client.from(m.t); for (const [k, a] of m.calls) b = b[k](...a);
    return JSON.parse(JSON.stringify(await b));
  });
  await ctx.addInitScript(MISBEHAVE);
  await ctx.route(/fonts\.(googleapis|gstatic)/, r => r.abort());
  await ctx.route(/supabase-js@/, r => r.fulfill({ body: FAKE(user), contentType: "application/javascript", headers: { "Access-Control-Allow-Origin": "*" } }));
  const p = await ctx.newPage(); const errs = [];
  p.on("pageerror", e => errs.push(e.message));
  p.on("console", m => { if (m.type() === "error" && !/Failed to load resource/.test(m.text())) errs.push(m.text()); });
  return { ctx, p, errs };
}
const q = async (sql, a = []) => (await admin.query(sql, a)).rows;
const sha = (b) => crypto.createHash("sha256").update(b).digest("hex");
const L = makeClient(users.luke);
let n = 0;
async function send(count) {   // files sent to the router as Drop a job's zip sends them, through the real functions as Luke
  const made = [];
  for (let i = 0; i < count; i++) { n++; const body = Buffer.from(`<?xml version="1.0"?><Program>top ${n} ${"x".repeat(200)}</Program>`);
    const r = await L.rpc("machine_file_new", { p_project: "PROJ-00418", p_item: `T-${String(n).padStart(2, "0")}`, p_part: "Top", p_machine: "homag",
      p_original_name: `t${n}.mpr`, p_size: body.length, p_sha256: sha(body), p_note: null });
    if (r.error) throw new Error(JSON.stringify(r.error));
    const up = await L.storage.from("machine-files").upload(r.data.path, body, { contentType: "application/octet-stream" }); if (up.error) throw new Error(JSON.stringify(up.error));
    const st = await L.rpc("machine_file_stored", { p_id: r.data.id }); if (st.error) throw new Error(JSON.stringify(st.error));
    made.push({ name: r.data.short_name || r.data.file_name, sha: sha(body), id: r.data.id }); }
  return made;
}
const card = (p) => p.textContent("#folderCard");
const folder = (p) => p.evaluate(async () => { const out = {}; const d = await (await navigator.storage.getDirectory()).getDirectoryHandle("homag", { create: true });
  const walk = async (dir) => { for await (const [k, h] of dir.entries()) { if (h.kind === "directory") await walk(h); else out[k] = [...new Uint8Array(await (await h.getFile()).arrayBuffer())]; } };   // 28 Dec: each job has its own folder
  await walk(d); return out; });
async function getAndCheck(s, made, label) {
  const { p } = s;
  await p.waitForSelector("#getBtn:not([disabled])", { timeout: 9000 });
  await p.click("#getBtn");
  await p.waitForFunction(() => /Just now/.test(document.querySelector("#results").textContent) && !document.querySelector("#getBtn"), null, { timeout: 20000 });
  const there = await folder(p);
  const rows = await q("select id, picked_up_at is not null got from machine_files where id = any($1)", [made.map(m => m.id)]);
  const good = made.every(m => there[m.name] && sha(Buffer.from(there[m.name])) === m.sha) && rows.length === made.length && rows.every(r => r.got);
  ok(label, good, good ? "" : (await p.textContent("#results")));
}

(async () => {
  await new Promise(r => server.listen(0, "127.0.0.1", r));
  const base = `http://127.0.0.1:${server.address().port}/shop-floor/`;
  const browser = await chromium.launch();
  await admin.query("select lab_allow('luke@example.com')");
  await admin.query(`insert into auth.users (id, email) select gen_random_uuid(), 'homag@example.com' where not exists (select 1 from auth.users where email = 'homag@example.com')`);
  await admin.query("select machine_allow('homag@example.com', 'homag')");
  const HO = { id: (await q("select id from auth.users where email = 'homag@example.com'"))[0].id, email: "homag@example.com" };
  const live = fs.readFileSync(LIVEPAGE, "utf8"), page = fs.readFileSync(PAGE, "utf8");
  const ver = (s) => (s.match(/var PAGE_VERSION = "([^"]+)"/) || [])[1];
  console.log(`page tried: ${PAGE} (${ver(page)}); the floor's page: ${LIVEPAGE} (${ver(live)})`);
  let s, p, made;

  // ---- 1. The floor's page as it was on 24 Nov, with Chrome not answering: the empty box from Luke's photo ----
  if (/ASK_MS/.test(live)) { skip++; console.log("SKIP  The floor's page shows an empty folder box when Chrome doesn't answer: the floor's page has the fix (shown failing 24 Nov on 2026-11-04.1)"); }
  else {
    pageFile = LIVEPAGE; made = await send(2);
    s = await session(browser, HO); p = s.p; await p.goto(base + "machine.html#hangidb");
    await p.waitForSelector("#area:not([hidden])", { timeout: 15000 }); await p.waitForTimeout(8000);
    await p.click("#refreshBtn"); await p.waitForSelector("#getBtn", { timeout: 10000 });   // the list itself comes with Check again (or the once-a-minute check), as on the Homag
    ok("The floor's page (24 Nov photo): with Chrome not answering, the folder box stays empty, no button anywhere, Get files grey with Choose or allow the folder first",
       (await card(p)).trim() === "" && !(await p.$("#pickBtn")) && !(await p.$("#allowBtn")) && await p.$eval("#getBtn", e => e.disabled) && /Choose or allow the folder first/.test(await p.textContent("#getRow")), JSON.stringify(await card(p)));
    await s.ctx.close(); await q("update machine_files set cleared_at = now() where picked_up_at is null and cleared_at is null");
    pageFile = PAGE;
  }

  // ---- 2. The same Chrome on the new page: the box fills in within 6 seconds and Choose the folder gets the files ----
  made = await send(2);
  s = await session(browser, HO); p = s.p; const t0 = Date.now(); await p.goto(base + "machine.html#hangidb");
  await p.waitForSelector("#folderCard #pickBtn", { timeout: 9000 }).catch(() => {});
  const waited = (Date.now() - t0) / 1000; let c = await card(p);
  ok("IndexedDB never answers: within 6 seconds the box says Chrome didn’t say which folder, and offers Choose the folder",
     /Chrome didn’t say which folder this computer uses/.test(c) && /the folder it remembers/.test(c) && /WoodWOP opens programs from/.test(c)
     && (await p.textContent("#pickBtn")) === "Choose the folder" && waited < 9, `${waited.toFixed(1)} s · ${c}`);
  if (SHOTS) await p.screenshot({ path: path.join(SHOTS, "1-no-answer.png") });
  ok("…Get files stays grey and points at the box above", await p.$eval("#getBtn", e => e.disabled) && /in the box above first/.test(await p.textContent("#getRow")));
  await p.click("#pickBtn"); await p.waitForFunction(() => /Files go into/.test(document.querySelector("#folderCard").textContent), null, { timeout: 15000 });
  c = await card(p);
  ok("…Choose the folder works even though Chrome can’t remember it: Files go into homag, with a line that it may ask again next time",
     /Files go into homag/.test(c) && /may ask for the folder again next time/.test(c), c);
  await getAndCheck(s, made, "…Get files saves both programs into the folder, each checked by its fingerprint, and the database records the pickup");
  if (SHOTS) await p.screenshot({ path: path.join(SHOTS, "2-got-them.png") });
  ok("…no errors in the page", s.errs.length === 0, s.errs.join(" | ")); await s.ctx.close();

  // ---- 3. The plain path: a folder chosen, the page reopened, nothing changed ----
  made = await send(1);
  s = await session(browser, HO); p = s.p; await p.goto(base + "machine.html");
  await p.waitForSelector("#folderCard #pickBtn", { timeout: 15000 }); c = await card(p);
  ok("A computer with no folder yet: Choose the folder … You only do this once, as before", /Choose the folder WoodWOP opens programs from\. You only do this once on this computer\./.test(c), c);
  await p.click("#pickBtn"); await p.waitForFunction(() => /Files go into/.test(document.querySelector("#folderCard").textContent), null, { timeout: 15000 });
  ok("…chosen and kept: Files go into homag, no extra line", /Files go into homag/.test(await card(p)) && !/next time/.test(await card(p)));
  const t1 = Date.now(); await p.reload(); await p.waitForFunction(() => /Files go into homag/.test(document.querySelector("#folderCard").textContent), null, { timeout: 15000 });
  ok("…reopened: Files go into homag straight away (no 6-second wait when Chrome answers)", Date.now() - t1 < 4000, `${(Date.now() - t1) / 1000} s`);
  await getAndCheck(s, made, "…Get files as before");

  // ---- 4. Chrome forgot permission after a restart (Allow), unchanged ----
  await p.addInitScript(() => { if (!window.__allowed) FileSystemHandle.prototype.queryPermission = async () => sessionStorage.allowed ? "granted" : "prompt";
    FileSystemHandle.prototype.requestPermission = async () => { sessionStorage.allowed = "1"; return "granted"; }; });
  made = await send(1); await p.reload(); await p.waitForSelector("#allowBtn", { timeout: 15000 }); c = await card(p);
  ok("Permission forgotten after a restart: Allow saving into homag and Choose another, as before", /Folder: homag/.test(c) && /Allow saving into homag/.test(c) && /Choose another/.test(c), c);
  await p.click("#allowBtn"); await p.waitForFunction(() => /Files go into homag/.test(document.querySelector("#folderCard").textContent), null, { timeout: 10000 });
  await getAndCheck(s, made, "…Allow, then Get files");
  ok("…no errors in the page", s.errs.length === 0, s.errs.join(" | ")); await s.ctx.close();

  // ---- 5. Chrome answers late: the box fills itself in ----
  s = await session(browser, HO); p = s.p; await p.goto(base + "machine.html");
  await p.waitForSelector("#folderCard #pickBtn", { timeout: 15000 }); await p.click("#pickBtn");
  await p.waitForFunction(() => /Files go into homag/.test(document.querySelector("#folderCard").textContent), null, { timeout: 15000 });
  made = await send(1); await p.goto(base + "machine.html#lateidb"); await p.reload();
  await p.waitForFunction(() => /Chrome didn’t say/.test(document.querySelector("#folderCard").textContent), null, { timeout: 9000 }).catch(() => {});
  const early = await card(p);
  await p.waitForFunction(() => /Files go into homag/.test(document.querySelector("#folderCard").textContent), null, { timeout: 12000 }).catch(() => {});
  ok("Chrome answers after 9 seconds: the box first offers Choose the folder, then fills in by itself with the folder it remembered",
     /Chrome didn’t say/.test(early) && /Files go into homag/.test(await card(p)) && !/next time/.test(await card(p)), await card(p));
  await getAndCheck(s, made, "…and Get files works without choosing anything");
  await s.ctx.close();

  // ---- 6. The permission question never answers ----
  s = await session(browser, HO); p = s.p; await p.goto(base + "machine.html");
  await p.waitForSelector("#folderCard #pickBtn", { timeout: 15000 }); await p.click("#pickBtn");
  await p.waitForFunction(() => /Files go into homag/.test(document.querySelector("#folderCard").textContent), null, { timeout: 15000 });
  made = await send(2); await p.goto(base + "machine.html#hangperm"); await p.reload();
  await p.waitForSelector("#folderCard #pickBtn", { timeout: 9000 }).catch(() => {}); c = await card(p);
  ok("The permission question never answers: the box names it (permission for homag) and offers Choose the folder", /no answer about permission for homag/.test(c), c);
  await p.click("#pickBtn"); await p.waitForFunction(() => /Files go into homag/.test(document.querySelector("#folderCard").textContent), null, { timeout: 15000 });
  await getAndCheck(s, made, "…chosen again, and Get files saves both (it waits 6 seconds for Chrome, then saves anyway)");
  ok("…no errors in the page", s.errs.length === 0, s.errs.join(" | ")); await s.ctx.close();

  // ---- 7. Chrome has the folder blocked: Allow can't ask, so the box says so and offers picking it again ----
  s = await session(browser, HO); p = s.p; await p.goto(base + "machine.html");
  await p.waitForSelector("#folderCard #pickBtn", { timeout: 15000 }); await p.click("#pickBtn");
  await p.waitForFunction(() => /Files go into homag/.test(document.querySelector("#folderCard").textContent), null, { timeout: 15000 });
  made = await send(1); await p.goto(base + "machine.html#denied"); await p.reload();
  await p.waitForSelector("#allowBtn", { timeout: 15000 }); await p.click("#allowBtn");
  await p.waitForFunction(() => /has blocked/.test(document.querySelector("#folderCard").textContent), null, { timeout: 10000 }).catch(() => {}); c = await card(p);
  ok("Allow answered with blocked: the box says Chrome has blocked homag, with an orange Choose homag again button",
     /Chrome has blocked saving into homag/.test(c) && (await p.textContent("#pickBtn")) === "Choose homag again" && await p.$eval("#pickBtn", e => e.classList.contains("go")) && !(await p.$("#allowBtn")), c);
  if (SHOTS) await p.screenshot({ path: path.join(SHOTS, "3-blocked.png") });
  ok("…Get files stays grey meanwhile", await p.$eval("#getBtn", e => e.disabled));
  await p.click("#pickBtn"); await p.waitForFunction(() => /Files go into homag/.test(document.querySelector("#folderCard").textContent), null, { timeout: 15000 });
  await getAndCheck(s, made, "…picked again: Files go into homag and Get files saves it");
  ok("…no errors in the page", s.errs.length === 0, s.errs.join(" | ")); await s.ctx.close();

  await browser.close(); server.close();
  console.log(`\n${pass} passed, ${fail} failed${skip ? `, ${skip} skipped` : ""}`); process.exit(fail ? 1 : 0);
})().catch(e => { console.log("FAIL  crashed: " + (e && e.stack || e)); process.exit(1); });
