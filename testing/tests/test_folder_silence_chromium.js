// 1 Dec (hotfix): Chrome stops answering about folders. On the office computer queryPermission() never answered for any
// of the three remembered folders (seen through Claude in Chrome, 1 Dec), so the office's OneDrive page read "not chosen
// on this computer", Save now sat on "Saving…" for good, the half-hourly save never started, and nothing was saved after
// 25 Nov. Before that, the save had stopped on "Failed to execute 'transaction' on 'IDBDatabase': The database connection
// is closing": the page opened Chrome's storage once and never again. Purchasing asks the same question before it loads.
// In real Chromium, with the folders in the browser's private storage area (the same folder API), this test makes:
//   silent: queryPermission and requestPermission never answer;
//   deaf:   the folder can't be read either (keys and entries never answer);
//   closed: the page's own storage connection closed under it (Chrome's own "The database connection is closing");
//   nodb:   the storage never opens.
// The new pages must show the folders, save when the folder opens anyway, stop with a plain message when it doesn't,
// reconnect, and say when the storage won't open. Purchasing must load. The pages from before must show the fault
// (those lines skip themselves once the old page has the fix, §8).
//   bash /home/claude/sf/base/fresh.sh
//   OUT=<folder with every page> LIVEREPO=/home/claude/sf/repo PLAYWRIGHT_BROWSERS_PATH=/opt/pw-browsers \
//     TZ=America/Indiana/Indianapolis node test_folder_silence_chromium.js
const fs = require("fs"), http = require("http"), path = require("path");
const { chromium } = require("/home/claude/.npm-global/lib/node_modules/playwright");
const { makeClient, users, admin } = require("./pgsupa");
const OUT = process.env.OUT || "/tmp/allpages", OLD = process.env.LIVEREPO || "/home/claude/sf/repo";
let pass = 0, fail = 0, skip = 0;
const ok = (n, c, x = "") => { c ? pass++ : fail++; console.log(`${c ? "PASS" : "FAIL"}  ${n}${x ? "  — " + x : ""}`); };
const skipped = (n, why) => { skip++; console.log(`SKIP  ${n}: ${why}`); };

const FAKE = (user) => `window.supabase = { createClient: () => {
  const call = (m) => window.__sb(m);
  const builder = (t) => { const calls = []; const p = new Proxy({}, { get(_, k) {
      if (k === "then") return (res, rej) => call({ kind: "from", t, calls }).then(res, rej);
      if (typeof k === "symbol") return undefined;
      return (...a) => { calls.push([k, a]); return p; }; } }); return p; };
  let session = { user: ${JSON.stringify(user)} };
  return { auth: { getSession: async () => ({ data: { session } }), signOut: async () => ({}), onAuthStateChange: () => ({ data: { subscription: { unsubscribe() {} } } }) },
    from: builder, rpc: (fn, args) => call({ kind: "rpc", fn, args }),
    storage: { from: (b) => ({ download: async (p) => { const r = await call({ kind: "dl", b, p }); if (r.error) return { data: null, error: r.error };
      const bin = Uint8Array.from(atob(r.b64), c => c.charCodeAt(0)); return { data: new Blob([bin], { type: r.type }), error: null }; },
      upload: async () => ({ data: {}, error: null }), remove: async () => ({ data: [], error: null }) }) } };
} };`;

function serve(root) {
  return http.createServer((req, res) => {
    let p = decodeURIComponent(req.url.split("?")[0]).replace(/^\/shop-floor/, ""); if (p === "/" || p === "") p = "/office.html";
    const file = [path.join(root, p), path.join(OUT, p), path.join(OLD, p)].find(f => fs.existsSync(f) && fs.statSync(f).isFile());
    if (!file) { res.writeHead(404); return res.end(); }
    let body = fs.readFileSync(file);
    if (file.endsWith(".html")) body = Buffer.from(body.toString().replace(/ integrity="[^"]+"/g, ""));
    res.writeHead(200, { "Content-Type": file.endsWith(".js") ? "application/javascript" : file.endsWith(".html") ? "text/html" : file.endsWith(".css") ? "text/css" : "application/octet-stream" });
    res.end(body);
  });
}
const runs = async () => (await admin.query("select * from save_runs order by finished_at")).rows;
const text = (p) => p.evaluate(() => (document.getElementById("app") || document.body).innerText);

async function context(browser) {
  const ctx = await browser.newContext({ viewport: { width: 1366, height: 860 }, serviceWorkers: "block" });
  await ctx.addInitScript(() => {
    localStorage.setItem("sfo_pin", JSON.stringify({ none: true })); localStorage.setItem("sfo_tab", JSON.stringify("photos"));
    const flag = (k) => localStorage.getItem("t_" + k);
    if (flag("ask")) { window.SF_SAVE_ASK_MS = Number(flag("ask")); window.SF_SAVE_LOOK_MS = Number(flag("look") || 2000); }
    const never = () => new Promise(() => {});
    if (flag("silent")) { FileSystemHandle.prototype.queryPermission = never; FileSystemHandle.prototype.requestPermission = never; }
    if (flag("deaf")) {
      const stuck = function () { return { [Symbol.asyncIterator]() { return this; }, next: never }; };
      FileSystemDirectoryHandle.prototype.keys = stuck; FileSystemDirectoryHandle.prototype.entries = stuck; FileSystemDirectoryHandle.prototype.values = stuck;
    }
    const open = indexedDB.open.bind(indexedDB); window.__dbs = [];
    indexedDB.open = (...a) => {
      if (flag("nodb") && /sf-save|sf-purchasing/.test(a[0])) return {};      // a request that never answers
      const r = open(...a); r.addEventListener("success", () => window.__dbs.push(r.result)); return r;
    };
    window.showDirectoryPicker = async () => { const n = (JSON.parse(localStorage.getItem("pick") || "[]")).shift();
      localStorage.setItem("pick", "[]"); if (!n) { const e = new Error("cancelled"); e.name = "AbortError"; throw e; }
      let d = await navigator.storage.getDirectory(); for (const x of n.split("/")) d = await d.getDirectoryHandle(x, { create: true }); return d; };
  });
  const client = makeClient(users.luke);
  await ctx.exposeBinding("__sb", async (_, m) => {
    if (m.kind === "dl") { const r = await client.storage.from(m.b).download(m.p); if (r.error) return { error: r.error };
      return { b64: Buffer.from(await r.data.arrayBuffer()).toString("base64"), type: r.data.type }; }
    if (m.kind === "rpc") return JSON.parse(JSON.stringify(await client.rpc(m.fn, m.args || {})));
    let b = client.from(m.t); for (const [k, a] of m.calls) b = b[k](...a);
    return JSON.parse(JSON.stringify(await b));
  });
  await ctx.route(/fonts\.(googleapis|gstatic)/, r => r.abort());
  await ctx.route(/cdnjs|unpkg|pdf-lib|pdfjs/, r => r.abort());
  await ctx.route(/supabase-js@/, r => r.fulfill({ body: FAKE(users.luke), contentType: "application/javascript", headers: { "Access-Control-Allow-Origin": "*" } }));
  return ctx;
}
const flags = (p, f) => p.evaluate((f) => { for (const k of ["silent", "deaf", "nodb", "ask", "look"]) localStorage.removeItem("t_" + k);
  for (const [k, v] of Object.entries(f)) localStorage.setItem("t_" + k, String(v)); }, f);
const chosen = (t) => /OneDrive projects folder: od/.test(t) && /Backup folder \(hard drive\): bk/.test(t);

/** picks the two folders on a fresh page and makes one job folder; returns the page */
async function setUp(ctx, base) {
  const p = await ctx.newPage(); p.errs = []; p.on("pageerror", e => p.errs.push(e.message));
  await p.goto(base); await p.waitForSelector("[data-savepick]", { timeout: 20000 });
  await p.evaluate(async () => { const r = await navigator.storage.getDirectory();
    await (await r.getDirectoryHandle("od", { create: true })).getDirectoryHandle("PROJ-00418 Enid's Table", { create: true });
    await r.getDirectoryHandle("bk", { create: true }); });
  await p.evaluate(() => localStorage.setItem("pick", JSON.stringify(["od"]))); await p.click('[data-savepick="od"]');
  await p.waitForFunction(() => /OneDrive projects folder chosen: od/.test(document.body.innerText));
  await p.evaluate(() => localStorage.setItem("pick", JSON.stringify(["bk"]))); await p.click('[data-savepick="bk"]');
  await p.waitForFunction(() => /Backup folder chosen: bk/.test(document.body.innerText));
  return p;
}
async function waitFor(p, fn, ms) { try { await p.waitForFunction(fn, null, { timeout: ms }); return true; } catch (e) { return false; } }

(async () => {
  const newSrv = serve(OUT), oldSrv = serve(OLD);
  await new Promise(r => newSrv.listen(0, "127.0.0.1", r)); await new Promise(r => oldSrv.listen(0, "127.0.0.1", r));
  const NEW = `http://127.0.0.1:${newSrv.address().port}/shop-floor/office.html`, OLDURL = `http://127.0.0.1:${oldSrv.address().port}/shop-floor/office.html`;
  const oldFixed = /SAVE_ASK_MS/.test(fs.readFileSync(path.join(OLD, "office.html"), "utf8"));
  const browser = await chromium.launch();

  // ---- the new office page
  let ctx = await context(browser), p = await setUp(ctx, NEW);
  const errs = p.errs;

  // 1. Chrome silent, with the page's own 6 seconds
  await flags(p, { silent: 1 });
  let t0 = Date.now(); await p.reload();
  let seen = await waitFor(p, () => /OneDrive projects folder: od/.test(document.body.innerText) && /Backup folder \(hard drive\): bk/.test(document.body.innerText), 12000);
  const secs = (Date.now() - t0) / 1000;
  ok("Chrome silent about every folder: the page still shows both folders, within its 6 seconds", seen && secs < 11, `${secs.toFixed(1)} s`);
  let t = await text(p);
  ok("…it says Chrome didn't answer, and to press Save now", /Chrome didn't answer whether this page may still save/.test(t), t.slice(0, 300));
  ok("…not \"wants permission again\" (there's nothing to allow), and Save now can be pressed",
     !/wants permission again/.test(t) && await p.$eval("[data-savenow]", b => !b.disabled).catch(() => false));

  // 2. silent, but the folder opens: the save runs as usual
  await flags(p, { silent: 1, ask: 1500 }); await p.reload();
  await waitFor(p, () => /OneDrive projects folder: od/.test(document.body.innerText), 8000);
  let n0 = (await runs()).length;
  await p.click("[data-savenow]");
  let saved = await waitFor(p, () => /Saved .*files? written/.test(document.body.innerText), 40000);
  let r = (await runs()).slice(-1)[0];
  ok("Silent, Save now pressed: the folders open, so the save runs to the end in both places", saved && r && (await runs()).length > n0 && r.onedrive_ok && r.backup_ok,
     r ? `onedrive ${r.onedrive_ok}, backup ${r.backup_ok}, ${r.files_written} files` : "no run logged");
  t = await text(p);
  ok("…and the Chrome-didn't-answer line is gone once the save got in", !/Chrome didn't answer whether/.test(t));
  const wrote = await p.evaluate(async () => { const r = await navigator.storage.getDirectory();
    const d = await (await (await (await r.getDirectoryHandle("od")).getDirectoryHandle("PROJ-00418 Enid's Table")).getDirectoryHandle("Production")).getDirectoryHandle("Job Data");
    return !!(await d.getFileHandle("Production record.csv")); }).catch(() => false);
  ok("…PROJ-00418's records are in its OneDrive folder", wrote);

  // 3. silent and the folder can't be read: stops with a plain message, never stuck on Saving…
  await flags(p, { silent: 1, deaf: 1, ask: 1500, look: 2000 }); await p.reload();
  await waitFor(p, () => /OneDrive projects folder: od/.test(document.body.innerText), 8000);
  n0 = (await runs()).length; t0 = Date.now();
  await p.click("[data-savenow]");
  const stopped = await waitFor(p, () => /Chrome isn't answering about the OneDrive projects folder/.test(document.body.innerText), 15000);
  ok("Silent and the folder won't open: the save stops within seconds and says Chrome isn't answering, and to restart",
     stopped && /restart the computer/.test(await text(p)), `${((Date.now() - t0) / 1000).toFixed(1)} s`);
  const freed = await waitFor(p, () => { const b = document.querySelector("[data-savenow]"); const s = document.getElementById("saveProgress");
    return b && !b.disabled && s && !/Saving|trying/.test(s.textContent); }, 5000);
  ok("…Save now can be pressed again (not left on Saving…)", freed, await p.$eval("#saveProgress", e => e.textContent).catch(() => "?"));
  r = (await runs()).slice(-1)[0];
  ok("…the failed try is logged, so the office's \"latest try\" line shows it", (await runs()).length === n0 + 1 && r && !r.onedrive_ok);

  // 4. Chrome closes the page's storage under it ("The database connection is closing"): the save reconnects
  await flags(p, {}); await p.reload();
  await waitFor(p, () => /OneDrive projects folder: od/.test(document.body.innerText), 10000);
  await p.waitForTimeout(500);
  const closedMsg = await p.evaluate(() => { for (const d of window.__dbs) if (/sf-save/.test(d.name)) d.close();
    try { window.__dbs.find(d => /sf-save/.test(d.name)).transaction("kv"); return "no error"; } catch (e) { return e.message; } });
  ok("(stand-in) Chrome's own error after the connection closes is the one seen on 1 Dec", /database connection is closing/.test(closedMsg), closedMsg);
  n0 = (await runs()).length;
  await p.click("[data-savenow]");
  saved = await waitFor(p, () => /Saved .*files? written/.test(document.body.innerText), 40000);
  t = await text(p);
  ok("Connection closed under the page: Save now opens a new one and saves, with no \"connection is closing\" error",
     saved && !/connection is closing/.test(t) && (await runs()).length === n0 + 1 && (await runs()).slice(-1)[0].onedrive_ok);

  // 5. the storage never opens: the page says so, instead of showing the folders as never chosen
  await flags(p, { nodb: 1, ask: 1500 }); t0 = Date.now(); await p.reload();
  seen = await waitFor(p, () => /Chrome didn't open what it remembers on this computer/.test(document.body.innerText), 10000);
  ok("Storage won't open: the OneDrive page says Chrome didn't open what it remembers, and not to choose the folders again",
     seen && /Don't choose the folders again/.test(await text(p)), `${((Date.now() - t0) / 1000).toFixed(1)} s`);
  await flags(p, {}); await p.reload();
  seen = await waitFor(p, () => /OneDrive projects folder: od/.test(document.body.innerText), 10000);
  ok("…and once it opens again, the folders are there as they were", seen && !/Chrome didn't open/.test(await text(p)));
  ok("No page errors on the new office page", errs.length === 0, errs.join(" | "));

  // 6. Purchasing loads while Chrome is silent about its PD - POs folder
  const pu = await ctx.newPage(); const puErrs = []; pu.on("pageerror", e => puErrs.push(e.message));
  await pu.goto(NEW.replace("office.html", "purchasing.html"));
  await waitFor(pu, () => /Buy/.test(document.body.innerText), 20000);
  await pu.evaluate(async () => { const h = await (await navigator.storage.getDirectory()).getDirectoryHandle("pdpos", { create: true });
    await new Promise((res, rej) => { const r = indexedDB.open("sf-purchasing", 1); r.onupgradeneeded = () => r.result.createObjectStore("kv");
      r.onsuccess = () => { const tx = r.result.transaction("kv", "readwrite"); tx.objectStore("kv").put(h, "pd-pos"); tx.oncomplete = () => { r.result.close(); res(); }; }; r.onerror = rej; }); });
  await flags(pu, { silent: 1 }); t0 = Date.now(); await pu.reload();
  const loaded = await waitFor(pu, () => /Buy/.test(document.body.innerText) && /Savings/.test(document.body.innerText) && /Log a purchase|Ordered|To order|request/i.test(document.body.innerText), 15000);
  ok("Purchasing, Chrome silent about PD - POs: the page loads within seconds", loaded && (Date.now() - t0) < 12000, `${((Date.now() - t0) / 1000).toFixed(1)} s`);
  ok("No page errors on Purchasing", puErrs.length === 0, puErrs.join(" | "));
  await ctx.close();

  // ---- the pages from before (live's today): the fault, shown
  if (oldFixed) {
    skipped("The office page from before shows the folders as not chosen when Chrome is silent", "the old page has the fix now (shown failing on 1 Dec)");
    skipped("The office page from before stops on \"The database connection is closing\"", "the old page has the fix now (shown failing on 1 Dec)");
    skipped("Purchasing from before never loads when Chrome is silent", "the old page has the fix now (shown failing on 1 Dec)");
  } else {
    ctx = await context(browser); p = await setUp(ctx, OLDURL);
    await flags(p, { silent: 1 }); await p.reload();
    const shown = await waitFor(p, () => /OneDrive projects folder: od/.test(document.body.innerText), 12000);
    t = await text(p);
    ok("The office page from before: Chrome silent, and after 12 seconds the folders still read \"not chosen\" (the 1 Dec fault)",
       !shown && /not chosen on this computer/.test(t));
    await flags(p, {}); await p.reload();
    await waitFor(p, () => /OneDrive projects folder: od/.test(document.body.innerText), 10000);
    await p.waitForTimeout(500);
    await p.evaluate(() => { for (const d of window.__dbs) if (/sf-save/.test(d.name)) d.close(); });
    await p.click("[data-savenow]");
    const failed = await waitFor(p, () => /connection is closing/.test(document.body.innerText), 15000);
    ok("The office page from before: its storage closed under it, Save now stops on \"The database connection is closing\"", failed);
    const pu2 = await ctx.newPage();
    await pu2.goto(OLDURL.replace("office.html", "purchasing.html"));
    await waitFor(pu2, () => /Savings/.test(document.body.innerText), 20000);
    await pu2.evaluate(async () => { const h = await (await navigator.storage.getDirectory()).getDirectoryHandle("pdpos", { create: true });
      await new Promise((res, rej) => { const r = indexedDB.open("sf-purchasing", 1); r.onupgradeneeded = () => r.result.createObjectStore("kv");
        r.onsuccess = () => { const tx = r.result.transaction("kv", "readwrite"); tx.objectStore("kv").put(h, "pd-pos"); tx.oncomplete = () => { r.result.close(); res(); }; }; r.onerror = rej; }); });
    await flags(pu2, { silent: 1 }); await pu2.reload();
    const oldLoaded = await waitFor(pu2, () => /Log a purchase|Ordered|To order|request/i.test(document.body.innerText) && /Savings/.test(document.body.innerText), 12000);
    ok("Purchasing from before: Chrome silent about PD - POs, and after 12 seconds the page still hasn't loaded", !oldLoaded);
    await ctx.close();
  }
  await browser.close(); newSrv.close(); oldSrv.close();
  console.log(`\n${pass} PASS, ${fail} FAIL${skip ? `, ${skip} SKIP` : ""}`); process.exit(fail ? 1 : 0);
})().catch(e => { console.error(e); process.exit(1); });
