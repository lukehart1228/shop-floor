// 21 Dec: Project Handoff saves a job's quoted hours (drop.html 2026-12-21.1, quoted_hours.sql) in Chromium through the bridge, as Luke:
// a zip with Files/Other/Quoted hours.json says the total before Send and saves it after the floor; the same hours again, or in a
// later zip, are kept once; changed hours are a new version, the first quote named; a zip holding only the hours file saves them and
// leaves the floor alone; an older zip dropped late doesn't take over; a file that can't be read never stops the zip (the floor loads,
// the file is filed, nothing is saved, the page says why); a zip with none says so; a line whose quantity isn't clear, a code on no
// sheet and a total that disagrees are named. The page's own reading of each file and the database's agree.
// OLDDB=1: a database without quoted_hours.sql (the zip goes through as before, and the page says the hours are filed, not saved yet).
//   PLAYWRIGHT_BROWSERS_PATH=/opt/pw-browsers TZ=America/Indiana/Indianapolis OUT=<pages> node test_quoted_hours_page.js
const fs = require("fs"), http = require("http"), path = require("path"), crypto = require("crypto");
const { chromium } = require("/home/claude/.npm-global/lib/node_modules/playwright");
const { makeClient, users, admin, files } = require("./pgsupa");
const OUT = process.env.OUT || "/home/claude/sf/newrepo", REPO = "/home/claude/sf/repo", MODE = process.env.MODE || "new";
let pass = 0, fail = 0;
const ok = (n, c, x = "") => { c ? pass++ : fail++; console.log(`${c ? "PASS" : "FAIL"}  ${n}${x ? "  — " + x : ""}`); };
const FAKE = (user) => `window.supabase = { createClient: () => {
  const call = (m) => window.__sb(m);
  const builder = (t) => { const calls = []; const p = new Proxy({}, { get(_, k) {
      if (k === "then") return (res, rej) => call({ kind: "from", t, calls }).then(res, rej);
      if (typeof k === "symbol") return undefined;
      return (...a) => { calls.push([k, a]); return p; }; } }); return p; };
  const b64 = async (blob) => { const u = new Uint8Array(await blob.arrayBuffer()); let s = ""; for (let i = 0; i < u.length; i += 8192) s += String.fromCharCode.apply(null, u.subarray(i, i + 8192)); return btoa(s); };
  let session = ${JSON.stringify(user)} ? { user: ${JSON.stringify(user)} } : null;
  return { auth: { getSession: async () => ({ data: { session } }), signOut: async () => { session = null; return {}; }, onAuthStateChange: () => ({ data: { subscription: { unsubscribe() {} } } }),
                   signInWithPassword: async () => ({ data: null, error: { message: "not here" } }) },
    from: builder, rpc: (fn, args) => call({ kind: "rpc", fn, args }),
    storage: { from: (bucket) => ({
      upload: async (path, body, opts) => call({ kind: "storage", op: "upload", bucket, path, b64: await b64(body),   // the type supabase-js really sends: a Blob as its own type, anything else as contentType (2 Nov)
        opts: Object.assign({}, opts, { contentType: (typeof Blob !== "undefined" && body instanceof Blob) ? (body.type || "application/octet-stream") : ((opts && opts.contentType) || "text/plain;charset=UTF-8") }) }),
      download: async (path) => { const r = await call({ kind: "storage", op: "download", bucket, path });
        if (r.error) return r; const bin = atob(r.b64); const u = new Uint8Array(bin.length); for (let i = 0; i < bin.length; i++) u[i] = bin.charCodeAt(i); return { data: new Blob([u]), error: null }; },
      remove: async (paths) => call({ kind: "storage", op: "remove", bucket, paths }) }) } };
} };`;
const server = http.createServer((req, res) => {
  let p = req.url.split("?")[0].replace(/^\/shop-floor/, "");
  const file = [path.join(OUT, p), path.join(REPO, p)].find(f => fs.existsSync(f) && fs.statSync(f).isFile());
  if (!file) { res.writeHead(404); return res.end(); }
  let body = fs.readFileSync(file);
  if (file.endsWith(".html")) body = Buffer.from(body.toString().replace(/(supabase\.js") integrity="[^"]+"/, "$1"));
  res.writeHead(200, { "Content-Type": file.endsWith(".js") ? "application/javascript" : file.endsWith(".css") ? "text/css" : "text/html" }); res.end(body);
});
async function session(browser, user, opts = {}) {
  const client = makeClient(user);
  const ctx = await browser.newContext({ viewport: { width: 1280, height: 900 }, serviceWorkers: "block", acceptDownloads: true });
  await ctx.exposeBinding("__sb", async (_, m) => {
    if (m.kind === "rpc") return JSON.parse(JSON.stringify(await client.rpc(m.fn, m.args || {})));
    if (m.kind === "storage") {
      const st = client.storage.from(m.bucket);
      if (m.op === "upload") return JSON.parse(JSON.stringify(await st.upload(m.path, Buffer.from(m.b64, "base64"), m.opts || {})));
      if (m.op === "remove") return JSON.parse(JSON.stringify(await st.remove(m.paths)));
      const r = await st.download(m.path); if (r.error) return { data: null, error: r.error };
      return { b64: Buffer.from(await r.data.arrayBuffer()).toString("base64"), error: null };
    }
    let b = client.from(m.t); for (const [k, a] of m.calls) b = b[k](...a);
    return JSON.parse(JSON.stringify(await b));
  });
  if (opts.folder) await ctx.addInitScript((name) => {   // the folder picker opens Chrome's private folder instead: same folder API
    window.showDirectoryPicker = async () => (await navigator.storage.getDirectory()).getDirectoryHandle(name, { create: true }); }, opts.folder);
  if (opts.noFolder) await ctx.addInitScript(() => { delete window.showDirectoryPicker; window.showDirectoryPicker = undefined; });
  await ctx.route(/fonts\.(googleapis|gstatic)/, r => r.abort());
  await ctx.route(/cdn\.jsdelivr\.net|cdnjs/, r => r.abort());
  await ctx.route(/supabase-js@/, r => r.fulfill({ body: FAKE(user), contentType: "application/javascript", headers: { "Access-Control-Allow-Origin": "*" } }));
  const p = await ctx.newPage(); const errs = [];
  p.on("pageerror", e => errs.push(e.message));
  p.on("console", m => { if (m.type() === "error" && !/Failed to load resource/.test(m.text())) errs.push(m.text()); });
  return { ctx, p, errs, client };
}
const q = async (sql, a = []) => (await admin.query(sql, a)).rows;

const OLDDB = process.env.OLDDB === "1", ZIPS = "/tmp/hourzips";
(async () => {
  require("child_process").execSync(`rm -rf ${ZIPS} && python3 ${path.join(__dirname, "make_hours_zips.py")} ${ZIPS}`);
  await new Promise(r => server.listen(0, "127.0.0.1", r));
  const base = `http://127.0.0.1:${server.address().port}/shop-floor/`;
  const browser = await chromium.launch();
  if (OLDDB && (await q("select to_regprocedure('public.quoted_hours_save(uuid,jsonb)') is not null y"))[0].y) {
    console.log("SKIP  The new page on a database without quoted_hours.sql: it's live since 22 Dec, so the old database has it (last shown 22 Dec 2026)"); await browser.close(); server.close(); process.exit(0); }
  await admin.query("select lab_allow('luke@example.com')");
  const S = await session(browser, users.luke), p = S.p;
  await p.goto(base + "drop.html"); await p.waitForSelector("#dropArea:not([hidden])", { timeout: 15000 }); await p.waitForSelector("#fSend", { timeout: 15000 });
  const text = async () => (await p.textContent("#out")).replace(/\s+/g, " ");
  const drop = async (name) => { await p.setInputFiles("#pick", path.join(ZIPS, name));
    await p.waitForFunction(() => /Here’s what Send does|wasn’t used/.test(document.querySelector("#out").textContent), null, { timeout: 15000 }); return text(); };
  const send = async () => { await p.click("#send");
    await p.waitForFunction(() => /parked for the save|wasn’t used/.test((document.querySelector("#result") || document.querySelector("#out")).textContent), null, { timeout: 30000 }); return (await p.textContent("#result")).replace(/\s+/g, " "); };
  const n = async (sql, a = []) => Number((await q(sql, a))[0].n);
  const version = () => n("select coalesce(max(w.version), 0) n from work_orders w join jobs j on j.id = w.job_id where j.project_id = 'PROJ-00502'");
  const V0 = await version();

  if (OLDDB) {
    let t = await drop("whole.zip");
    ok("Older database: the plan still reads the hours (55.6 hours on 3 lines)", /Quoted hours\s*55\.6 hours quoted, on 3 lines/.test(t), t.slice(0, 500));
    t = await send();
    ok("…Send: the floor loads and the files are parked as before, and the page says the hours are filed, not saved yet, and what to do", /Done/.test(t) && /Saved PROJ-00502/.test(t) && /3 files parked/.test(t)
       && /The quoted hours are filed\. The database can't save them yet: quoted_hours\.sql hasn't run\. Drop this zip again once it has/.test(t), t);
    ok("…the floor got its new version", await version() === V0 + 1);
    ok("No page errors", !S.errs.length, S.errs.join(" | "));
    console.log(`\n${pass} passed, ${fail} failed`); await browser.close(); server.close(); process.exit(fail ? 1 : 0);
  }
  const jobRow = async () => (await q("select total_hours::float t, metal::float m, first_quote_hours::float f, versions v, lines l, lines_without_quantity w, source s from v_quoted_hours_jobs where project_id = 'PROJ-00502'"))[0];

  let t = await drop("whole.zip");
  ok("The plan says the hours before Send: 55.6 hours quoted on 3 lines (2 × 2.5, 46.6268, 4)", /Quoted hours\s*55\.6 hours quoted, on 3 lines from the PCS\. Send saves them for the office\./.test(t) && !/isn.t clear|add up|No sheet has|No quoted hours for/.test(t), t.slice(0, 700));
  ok("…and the file is still listed as filed", /Other\/Quoted hours\.json/.test(t));
  ok("…nothing is saved before Send", await n("select count(*) n from quoted_hours") === 0);
  t = await send();
  let r = await jobRow();
  ok("Send: Done, the floor loaded, 3 files parked, the hours saved", /Done/.test(t) && /Saved PROJ-00502/.test(t) && /3 files parked/.test(t) && /Quoted hours saved: 55\.6 hours\./.test(t), t);
  ok("…the database has them: 55.63 in all, 3 of them metal, one version, the PCS named", r && r.t === 55.63 && r.m === 3 && r.v === 1 && r.l === 3 && r.s === "PCS PROJ-00502-Test.xlsx", JSON.stringify(r));
  ok("…the drop's own record has them too", (await q("select summary -> 'quoted_hours' ->> 'state' s from zip_drops order by dropped_at desc limit 1"))[0].s === "first");
  const V1 = await version();

  t = await drop("whole.zip"); t = await send();
  ok("The same zip again: saved before, kept once, the floor not loaded again", /The quoted hours were saved before\./.test(t) && /already has this upload file/.test(t) && await n("select count(*) n from quoted_hours") === 1 && await version() === V1, t);
  t = await drop("later-same.zip"); t = await send();
  ok("A later zip with the same hours: kept once", /saved before/.test(t) && await n("select count(*) n from quoted_hours") === 1, t);
  t = await drop("changed.zip"); t = await send(); r = await jobRow();
  ok("Changed hours: a new version, the new total and the first quote both said, both kept", /Quoted hours changed, so the new ones are saved: 57\.6 hours\. The first quote was 55\.6 hours\./.test(t) && r.t === 57.63 && r.f === 55.63 && r.v === 2, t + JSON.stringify(r));
  t = await drop("older.zip");
  ok("A zip with only the hours file: no floor in the plan", !/Loads the floor/.test(t) && /Quoted hours\s*\d/.test(t), t.slice(0, 400));
  t = await send(); r = await jobRow();
  ok("…an older one dropped late is kept but doesn't take over", /This zip is older than one already dropped/.test(t) && /still count: 57\.6 hours/.test(t) && r.t === 57.63 && r.v === 3, t + JSON.stringify(r));
  t = await drop("only-hours.zip"); t = await send(); r = await jobRow();
  ok("…a newer one saves its hours, with Done, and the floor keeps its version", /Done/.test(t) && /new ones are saved: 55\.6 hours/.test(t) && r.t === 55.63 && r.v === 4 && await version() === V1, t + JSON.stringify(r));

  const kept = await n("select count(*) n from quoted_hours");
  for (const [z, re, why] of [["text.zip", /line 1 \(X-1\)'s wood hours should be a number/, "hours sent as text"], ["notjson.zip", /it isn't valid JSON/, "not JSON"],
      ["otherjob.zip", /it is for PROJ-00517, and the zip is for PROJ-00502/, "another job's hours"], ["nodept.zip", /line 2 \(X-2\) has no metal hours/, "a department left out"], ["newer.zip", /it says format 2, and this reads format 1/, "a newer format"]]) {
    t = await drop(z); const plan = /The quoted hours can't be read/.test(t) && re.test(t) && /Tell the Outputs project/.test(t) && !!(await p.$("#send"));
    const s = await send();
    ok(`A file that can't be read never stops the zip (${why}): said before and after, filed, nothing saved`, plan && /Done/.test(s) && re.test(s) && /filed, not saved/.test(s) && await n("select count(*) n from quoted_hours") === kept, s);
    if (z !== "notjson.zip") {     // the database, asked directly with the same file, gives the same reason
      const f = JSON.parse(require("child_process").execSync(`unzip -p ${ZIPS}/${z} "Files/Other/Quoted hours.json"`).toString());
      const id = (await q("select id from zip_drops order by dropped_at desc limit 1"))[0].id;
      const e = await S.client.rpc("quoted_hours_save", { p_drop: id, p_file: f });
      ok("…and the database refuses it for the same reason", !!e.error && re.test(e.error.message), e.error ? e.error.message : JSON.stringify(e.data));
    }
  }
  t = await drop("none.zip");
  ok("A zip with no hours file says so", /No quoted hours in this zip\./.test(t));
  t = await send();
  ok("…and goes through as before, saying nothing about them after", /Done/.test(t) && !/quoted hours/i.test(t), t);
  t = await drop("unclear.zip");
  ok("What doesn't fit is named: a quantity that isn't clear, a total that disagrees, a code on no sheet, a sheet with no hours", /Not counted, because how many isn't clear: X-2\./.test(t)
     && /don't add up to the PCS's own total on X-2\./.test(t) && /No sheet has the item code X-9\./.test(t) && /No quoted hours for X-2\./.test(t) && /Quoted hours\s*9 hours quoted/.test(t), t.slice(0, 900));
  t = await send(); r = await jobRow();
  ok("…saved, the unclear line counted as nothing and named", r.t === 9 && r.w === "X-2", t + JSON.stringify(r));

  // who sees them
  const mike = makeClient(users.mike), david = makeClient(users.david);
  const seen = async (c) => { let k = 0; for (const x of ["quoted_hours", "quoted_hours_lines", "v_quoted_hours", "v_quoted_hours_jobs"]) { const d = await c.from(x).select("*"); if (d.error) return d.error.message; k += d.data.length; } return k; };
  ok("Mike (a supervisor) sees none of it; David (a manager) reads it", await seen(mike) === 0 && await seen(david) > 0, `${await seen(mike)} / ${await seen(david)}`);
  const w = await david.rpc("quoted_hours_save", { p_drop: (await q("select id from zip_drops limit 1"))[0].id, p_file: {} });
  ok("David, not let in to drop zips, can't save any", !!w.error && /let in to drop zips/.test(w.error.message));
  await p.setViewportSize({ width: 390, height: 800 });
  ok("At phone width the page doesn’t scroll sideways", await p.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth + 1));
  if (process.env.SHOTS) { await p.setViewportSize({ width: 900, height: 900 }); await drop("whole.zip"); await p.screenshot({ path: path.join(process.env.SHOTS, "hours_plan.png"), fullPage: false }); await send(); await p.screenshot({ path: path.join(process.env.SHOTS, "hours_sent.png"), fullPage: false }); }
  ok("No page errors", !S.errs.length, S.errs.join(" | "));
  console.log(`\n${pass} passed, ${fail} failed`); await browser.close(); server.close(); process.exit(fail ? 1 : 0);
})().catch(e => { console.error(e); console.log("FAIL  the test stopped: " + e.message); process.exit(1); });
