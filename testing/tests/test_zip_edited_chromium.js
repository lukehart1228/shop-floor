// 22 Dec (settled 23 Nov; office.html and drop.html 2026-12-22.1, page only): a zip's file the save filed in OneDrive, and that
// someone then edited there (a cut sheet opened in Word), is no longer a problem on every save or "held: need you" on Project
// Handoff. In real Chromium, the browser's real folder API standing in for OneDrive and the backup drive, as Luke:
//  - the save files PROJ-00418's Cut sheet.docx in both places; it's edited in OneDrive; the next save leaves the edited copy
//    alone, keeps the original in the backup folder and on Supabase, lists nothing under the problems, and shows one quiet
//    line with a count that opens to the file;
//  - a different file that was there before the app's copy arrived (PROJ-00501: filed in the backup while its OneDrive folder
//    didn't exist, then a different Cut sheet.docx put in the new folder by hand) keeps today's warning, and stays "need you";
//  - Project Handoff keeps the edited one out of the waiting list and "need you", in a quiet line of its own that opens to it.
//   TEMPLATE=sync_base_new bash base/fresh.sh, then
//   OUT=<folder with the new pages> PLAYWRIGHT_BROWSERS_PATH=/opt/pw-browsers TZ=America/Indiana/Indianapolis node test_zip_edited_chromium.js
const fs = require("fs"), http = require("http"), path = require("path"), crypto = require("crypto");
const { chromium } = require("/home/claude/.npm-global/lib/node_modules/playwright");
const { makeClient, users, admin } = require("./pgsupa");
const OUT = process.env.OUT || "/home/claude/sf/out", REPO = "/home/claude/sf/repo";
let pass = 0, fail = 0;
const ok = (n, c, x = "") => { c ? pass++ : fail++; console.log(`${c ? "PASS" : "FAIL"}  ${n}${x ? "  — " + x : ""}`); };

const FAKE = (user) => `window.supabase = { createClient: () => {
  const call = (m) => window.__sb(m);
  const builder = (t) => { const calls = []; const p = new Proxy({}, { get(_, k) {
      if (k === "then") return (res, rej) => call({ kind: "from", t, calls }).then(res, rej);
      if (typeof k === "symbol") return undefined;
      return (...a) => { calls.push([k, a]); return p; }; } }); return p; };
  let session = { user: ${JSON.stringify(user)} };
  return { auth: { getSession: async () => ({ data: { session } }), signOut: async () => ({}), onAuthStateChange: () => ({ data: { subscription: { unsubscribe() {} } } }) },
    from: builder, rpc: (fn, args) => call({ kind: "rpc", fn, args }),
    storage: { from: (b) => ({ remove: async (paths) => call({ kind: "rm", b, paths }), download: async (p) => { const r = await call({ kind: "dl", b, p }); if (r.error) return { data: null, error: r.error };
      const bin = Uint8Array.from(atob(r.b64), c => c.charCodeAt(0)); return { data: new Blob([bin], { type: r.type }), error: null }; } }) } };
} };`;

const server = http.createServer((req, res) => {
  let p = req.url.split("?")[0].replace(/^\/shop-floor/, ""); if (p === "/" || p === "") p = "/office.html";
  const file = [path.join(OUT, p), path.join(REPO, p)].find(f => fs.existsSync(f) && fs.statSync(f).isFile());
  if (!file) { res.writeHead(404); return res.end(); }
  let body = fs.readFileSync(file);
  if (file.endsWith(".html")) body = Buffer.from(body.toString().replace(/(supabase\.js") integrity="[^"]+"/, "$1"));
  res.writeHead(200, { "Content-Type": file.endsWith(".js") ? "application/javascript" : file.endsWith(".html") ? "text/html" : file.endsWith(".css") ? "text/css" : "application/octet-stream" });
  res.end(body);
});
const LIST = async (p, name) => p.evaluate(async (name) => {
  const out = {}; let root; try { root = await (await navigator.storage.getDirectory()).getDirectoryHandle(name); } catch (e) { return out; }
  const walk = async (d, pre) => { for await (const [k, h] of d.entries()) {
    if (h.kind === "file") out[pre + k] = await (await h.getFile()).text(); else await walk(h, pre + k + "/"); } };
  await walk(root, ""); return out; }, name);
const q = async (sql, a = []) => (await admin.query(sql, a)).rows;
const sha = (b) => crypto.createHash("sha256").update(b).digest("hex");
(async () => {
  await new Promise(r => server.listen(0, "127.0.0.1", r));
  const base = `http://127.0.0.1:${server.address().port}/shop-floor/office.html`;
  await admin.query("select lab_allow('luke@example.com')");
  const luke = makeClient(users.luke);
  // park a zip as the drop page does
  const park = async (name, job, fmt, files) => {
    const contents = { kind: "shop-floor-zip", format: fmt, job, made_at: "2026-11-01T09:00:00-05:00",
      files: files.map(([path, data, m]) => ({ path, what: m.what || "file", bytes: Buffer.byteLength(data), ...m, what: m.what || "file" })) };
    const r = await luke.rpc("zip_drop_new", { p_zip_name: name, p_contents: contents, p_files: files.map(([path, data]) => ({ path, bytes: Buffer.byteLength(data), sha256: sha(Buffer.from(data)) })) });
    if (r.error) throw new Error(r.error.message);
    for (const x of r.data.files) if (x.storage_path) {
      const data = files.find(f => f[0] === x.path)[1];
      const up = await luke.storage.from("parked-files").upload(x.storage_path, Buffer.from(data), { contentType: "application/octet-stream" });
      if (up.error) throw new Error(up.error.message);
      const st = await luke.rpc("parked_file_stored", { p_id: x.id }); if (st.error) throw new Error(st.error.message);
    }
    return r.data;
  };
  await park("PROJ-00418.zip", "PROJ-00418", 2, [["Files/Metal drawings/Cut sheet.docx", "PK docx: the cut sheet as the zip made it", { what: "metal cut sheet" }]]);
  await park("PROJ-00501.zip", "PROJ-00501", 2, [["Files/Metal drawings/Cut sheet.docx", "PK docx: hotel cut sheet from the zip", { what: "metal cut sheet" }]]);
  const browser = await chromium.launch();
  const ctx = await browser.newContext({ viewport: { width: 1366, height: 860 }, serviceWorkers: "block" });
  await ctx.addInitScript(() => {
    localStorage.setItem("sfo_pin", JSON.stringify({ none: true })); localStorage.setItem("sfo_tab", JSON.stringify("photos"));
    window.showDirectoryPicker = async () => { const n = (JSON.parse(localStorage.getItem("pick") || "[]")).shift();
      localStorage.setItem("pick", "[]"); if (!n) { const e = new Error("cancelled"); e.name = "AbortError"; throw e; }
      let d = await navigator.storage.getDirectory(); for (const x of n.split("/")) d = await d.getDirectoryHandle(x, { create: true }); return d; };
  });
  const client = makeClient(users.luke);
  await ctx.exposeBinding("__sb", async (_, m) => {
    if (m.kind === "dl") { const r = await client.storage.from(m.b).download(m.p); if (r.error) return { error: r.error };
      return { b64: Buffer.from(await r.data.arrayBuffer()).toString("base64"), type: r.data.type }; }
    if (m.kind === "rm") return JSON.parse(JSON.stringify(await client.storage.from(m.b).remove(m.paths)));
    if (m.kind === "rpc") return JSON.parse(JSON.stringify(await client.rpc(m.fn, m.args || {})));
    let b = client.from(m.t); for (const [k, a] of m.calls) b = b[k](...a);
    return JSON.parse(JSON.stringify(await b));
  });
  await ctx.route(/fonts\.(googleapis|gstatic)/, r => r.abort());
  await ctx.route(/cdn\.jsdelivr\.net|cdnjs/, r => r.abort());
  await ctx.route(/supabase-js@/, r => r.fulfill({ body: FAKE(users.luke), contentType: "application/javascript", headers: { "Access-Control-Allow-Origin": "*" } }));
  // the real pdf-lib 1.17.1 (the office checks its hash), from npm instead of jsDelivr: the Arrow POs' PDFs
  const PDFLIB = "/tmp/pdflib/package/dist/pdf-lib.min.js";
  if (!fs.existsSync(PDFLIB)) require("child_process").execSync("mkdir -p /tmp/pdflib && cd /tmp/pdflib && npm pack pdf-lib@1.17.1 >/dev/null 2>&1 && tar xzf pdf-lib-1.17.1.tgz");
  await ctx.route(/pdf-lib@1\.17\.1/, r => r.fulfill({ body: fs.readFileSync(PDFLIB), contentType: "application/javascript", headers: { "Access-Control-Allow-Origin": "*" } }));
  const p = await ctx.newPage(); const errs = [];
  p.on("pageerror", e => errs.push(e.message));
  await p.goto(base);
  await p.waitForSelector("[data-savepick]", { timeout: 15000 });
  const put = (segs, n, text) => p.evaluate(async ([segs, n, text]) => { let d = await navigator.storage.getDirectory();
    for (const s of segs) d = await d.getDirectoryHandle(s, { create: true });
    const w = await (await d.getFileHandle(n, { create: true })).createWritable(); await w.write(text); await w.close(); }, [segs, n, text]);
  await put(["od", "400s", "PROJ-00418 Enid's Table"], "readme.txt", "the job's folder");          // PROJ-00418 has a OneDrive folder; PROJ-00501 not yet
  const pick = async (k, folder, re) => { await p.evaluate((f) => localStorage.setItem("pick", JSON.stringify([f])), folder); await p.click(`[data-savepick="${k}"]`);
    await p.waitForFunction((s) => new RegExp(s).test(document.body.innerText), re); };
  await pick("od", "od", "OneDrive projects folder chosen: od"); await pick("bk", "bk", "Backup folder chosen: bk");
  const saveOnce = async () => { const n0 = (await q("select count(*) n from save_runs"))[0].n; await p.click("[data-savenow]");
    await p.waitForFunction(() => !/Saving|Reading|Filing/.test((document.getElementById("saveProgress") || {}).textContent || ""), null, { timeout: 30000 });
    for (let i = 0; i < 40 && (await q("select count(*) n from save_runs"))[0].n === n0; i++) await p.waitForTimeout(250);
    await p.waitForTimeout(500); return (await q("select * from save_runs order by finished_at desc limit 1"))[0]; };
  // the next day: every sighting so far moved back 25 hours (as the real next day's save finds them)
  const aDayLater = async () => { await q(`update parked_files set onedrive_first_at = onedrive_first_at - interval '25 hours', backup_first_at = backup_first_at - interval '25 hours',
                                             onedrive_at = onedrive_at - interval '25 hours', backup_at = backup_at - interval '25 hours' where removed_at is null`); };
  const row = async (job) => (await q("select filed_name, onedrive_bytes, size_bytes, held, removed_at from parked_files where project_id = $1", [job]))[0];
  const F18 = "400s/PROJ-00418 Enid's Table/Production/Files/Metal/", B18 = "PROJ-00418/Production/Files/Metal/";

  // 1. Today's save files PROJ-00418's cut sheet in both places; PROJ-00501's in the backup only (no OneDrive folder yet)
  let run = await saveOnce();
  let od = await LIST(p, "od"), bk = await LIST(p, "bk"), r18 = await row("PROJ-00418"), r01 = await row("PROJ-00501");
  ok("The save files PROJ-00418's Cut sheet.docx in OneDrive and the backup folder, at its own size", od[F18 + "Cut sheet.docx"] === "PK docx: the cut sheet as the zip made it"
     && bk[B18 + "Cut sheet.docx"] === "PK docx: the cut sheet as the zip made it" && r18.filed_name === "Cut sheet.docx" && Number(r18.onedrive_bytes) === Number(r18.size_bytes), JSON.stringify(r18));
  ok("…PROJ-00501's goes to the backup only and waits for its OneDrive folder", !!bk["PROJ-00501/Production/Files/Metal/Cut sheet.docx"] && r01.filed_name === "Cut sheet.docx" && r01.onedrive_bytes === null, JSON.stringify(r01));

  // 2. Someone opens PROJ-00418's cut sheet in Word and saves it; PROJ-00501's folder is made with a different Cut sheet.docx put in by hand
  await put(["od", "400s", "PROJ-00418 Enid's Table", "Production", "Files", "Metal"], "Cut sheet.docx", "PK docx: the cut sheet, EDITED in Word with the sizes changed");
  await put(["od", "500s", "Proj-00501 Hotel", "Production", "Files", "Metal"], "Cut sheet.docx", "PK docx: a cut sheet someone made by hand");
  await aDayLater();
  run = await saveOnce();
  od = await LIST(p, "od"); bk = await LIST(p, "bk"); r18 = await row("PROJ-00418"); r01 = await row("PROJ-00501");
  const probs = (run.problems || []).join(" | ");
  ok("The next save leaves the edited copy alone in OneDrive", od[F18 + "Cut sheet.docx"] === "PK docx: the cut sheet, EDITED in Word with the sizes changed" && !od[F18 + "Cut sheet r2.docx"]);
  ok("…the original stays in the backup folder and on Supabase", bk[B18 + "Cut sheet.docx"] === "PK docx: the cut sheet as the zip made it" && r18.removed_at === null);
  ok("…and it isn't one of the save's problems (as kept in save_runs)", !/PROJ-00418/.test(probs), probs);
  ok("…it's held quietly, in words Project Handoff knows: Edited in OneDrive after it was filed", /^Edited in OneDrive after it was filed \(Cut sheet\.docx\): the edited copy is kept there, and the original is in the backup folder\.$/.test(r18.held || ""), r18.held);
  const quiet = await p.evaluate(() => { const d = document.getElementById("saveEdited"); return d ? { sum: d.querySelector("summary").innerText, open: d.open, li: [...d.querySelectorAll("li")].map(x => x.textContent) } : null; });
  ok("The saving panel shows one quiet line with the count, folded: 1 file from dropped zips was edited in OneDrive after it was filed",
     !!quiet && /^1 file from dropped zips was edited in OneDrive after it was filed\. The edited copy is kept; the original is in the backup folder\.$/.test(quiet.sum) && !quiet.open, JSON.stringify(quiet));
  ok("…which opens to the file: PROJ-00418 · Cut sheet.docx", !!quiet && quiet.li.join() === "PROJ-00418 · Cut sheet.docx");
  ok("…and the warning banner doesn't name it", !/PROJ-00418/.test(await p.evaluate(() => [...document.querySelectorAll(".banner.warn")].map(b => b.innerText).join(" "))));
  ok("A different file that was there before the app's copy (PROJ-00501) keeps today's warning, in the problems and on the record",
     /PROJ-00501: A different file called Cut sheet\.docx is already in OneDrive \(PROJ-00501 › Production › Files\); it was left alone\./.test(probs)
     && /^A different file called Cut sheet\.docx is already in OneDrive/.test(r01.held || "") && od["500s/Proj-00501 Hotel/Production/Files/Metal/Cut sheet.docx"] === "PK docx: a cut sheet someone made by hand", probs);
  await aDayLater(); run = await saveOnce(); r18 = await row("PROJ-00418");
  ok("The next day it's still on Supabase: an edited file never comes off (known and accepted, 23 Nov)", r18.removed_at === null);
  ok("A third save: still nothing written, still one quiet line, still no PROJ-00418 problem", run.files_written === 0 && !/PROJ-00418/.test((run.problems || []).join(" ")) && !!(await p.$("#saveEdited")), `${run.files_written} written`);

  // 3. Project Handoff
  await p.goto(base.replace("office.html", "drop.html")); await p.waitForSelector("#waiting h3", { timeout: 15000 }); await p.waitForTimeout(800);
  const w = await p.evaluate(() => { const box = document.getElementById("waiting"), q = box.querySelector("#editedQuiet");
    const fold = box.querySelector("details.fold");
    return { all: box.innerText.replace(/\s+/g, " "), list: fold ? fold.textContent.replace(/\s+/g, " ") : "", sum: q ? q.querySelector("summary").innerText : "", open: q ? q.open : null,
             li: q ? [...q.querySelectorAll("li")].map(x => x.textContent.replace(/\s+/g, " ").trim()) : [] }; });
  ok("Project Handoff: the waiting list is 1 file, held: needs you is 1, and it's PROJ-00501's", /1 file waiting/.test(w.list) && /1 held: needs you/.test(w.list) && /PROJ-00501/.test(w.list) && !/PROJ-00418/.test(w.list), w.list.slice(0, 300));
  ok("…PROJ-00418's edited cut sheet is in a quiet line of its own, folded: 1 file was edited in OneDrive after the save filed it", /^1 file was edited in OneDrive after the save filed it \(cut sheets opened in Word, most often\)\. Nothing to do: the edited copy is kept, and the original is in the backup folder\.$/.test(w.sum) && w.open === false, w.sum);
  ok("…which opens to PROJ-00418 · Cut sheet.docx, with what it is and its size", w.li.length === 1 && /^PROJ-00418 · Cut sheet\.docx ?metal cut sheet · \d/.test(w.li[0]), w.li.join(" | "));
  ok("No page errors", !errs.length, errs.join(" | "));
  console.log(`\ntest_zip_edited_chromium: ${pass} PASS, ${fail} FAIL`); await browser.close(); server.close(); process.exit(fail ? 1 : 0);
})().catch(e => { console.error(e); process.exit(1); });
