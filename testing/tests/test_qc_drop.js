// 13 Dec: the drop page saves each sheet's QC sections (drop.html 2026-12-13.2; qc_checklist.sql's set_sheet_qc_sections()),
// in real Chromium through the real test database as Luke. The page's reader against the limits the database keeps (numbered
// 1, 2, 3… in order, on the page, 40 at most; none or an empty list is the whole page); then a zip made as the Outputs project makes
// it (make_test_zips.py's qcsections.zip): the plan says the sections ride along and names the sheet whose sections can't be read;
// Send saves sheet 1's three and says so, sheet 2 stays on the whole page and the zip still goes; dropped again, saved before. A zip
// with no sections says QC checks against the whole page. 27 Dec: a sheet with no tops is named for the lumber page only when it goes
// through Milling (a repair and a base alone never reach it), and counts that carry over are put down to the specs, which is what is compared.
//   The same page on the old database (live's, where set_sheet_qc_sections()
// has been since 7 Nov) saves them the same.
//   OUT=<pages> PLAYWRIGHT_BROWSERS_PATH=/opt/pw-browsers TZ=America/Indiana/Indianapolis node test_qc_drop.js
const fs = require("fs"), http = require("http"), path = require("path");
const { chromium } = require("/home/claude/.npm-global/lib/node_modules/playwright");
const { makeClient, users, admin } = require("./pgsupa");
const OUT = process.env.OUT || "/home/claude/sf/out", REPO = "/home/claude/sf/repo", ZIPS = "/tmp/zips_qc";
let pass = 0, fail = 0;
const ok = (n, c, x = "") => { c ? pass++ : fail++; console.log(`${c ? "PASS" : "FAIL"}  ${n}${x ? "  — " + x : ""}`); };
const FAKE = (user) => `window.supabase = { createClient: () => {
  const call = (m) => window.__sb(m);
  const builder = (t) => { const calls = []; const p = new Proxy({}, { get(_, k) {
      if (k === "then") return (res, rej) => call({ kind: "from", t, calls }).then(res, rej);
      if (typeof k === "symbol") return undefined;
      return (...a) => { calls.push([k, a]); return p; }; } }); return p; };
  const b64 = async (blob) => { const u = new Uint8Array(await blob.arrayBuffer()); let s = ""; for (let i = 0; i < u.length; i += 8192) s += String.fromCharCode.apply(null, u.subarray(i, i + 8192)); return btoa(s); };
  let session = { user: ${JSON.stringify(user)} };
  return { auth: { getSession: async () => ({ data: { session } }), signOut: async () => ({}), onAuthStateChange: () => ({ data: { subscription: { unsubscribe() {} } } }) },
    from: builder, rpc: (fn, args) => call({ kind: "rpc", fn, args }),
    storage: { from: (bucket) => ({
      upload: async (path, body, opts) => call({ kind: "up", bucket, path, b64: await b64(body), type: (body && body.type) || (opts && opts.contentType) || "application/octet-stream" }),
      download: async () => ({ data: null, error: { message: "not in this test" } }),
      createSignedUrl: async () => ({ data: null, error: { message: "not in this test" } }),
      remove: async () => ({ data: [], error: null }) }) } };
} };`;
const server = http.createServer((req, res) => {
  let p = req.url.split("?")[0].replace(/^\/shop-floor/, ""); if (p === "/" || p === "") p = "/drop.html";
  const file = [path.join(OUT, p), path.join(REPO, p)].find(f => fs.existsSync(f) && fs.statSync(f).isFile());
  if (!file) { res.writeHead(404); return res.end(); }
  let body = fs.readFileSync(file);
  if (file.endsWith(".html")) body = Buffer.from(body.toString().replace(/(supabase\.js") integrity="[^"]+"/, "$1"));
  res.writeHead(200, { "Content-Type": file.endsWith(".js") ? "application/javascript" : file.endsWith(".css") ? "text/css" : file.endsWith(".html") ? "text/html" : "application/octet-stream" }); res.end(body);
});
const q = async (s, a) => (await admin.query(s, a)).rows;
(async () => {
  require("child_process").execSync(`rm -rf ${ZIPS} && python3 ${path.join(__dirname, "make_test_zips.py")} ${ZIPS}`);
  await new Promise(r => server.listen(0, "127.0.0.1", r));
  const base = `http://127.0.0.1:${server.address().port}/shop-floor/`;
  await q("select lab_allow('luke@example.com')");
  const client = makeClient(users.luke), browser = await chromium.launch();
  const ctx = await browser.newContext({ viewport: { width: 1280, height: 900 }, serviceWorkers: "block" });
  await ctx.exposeBinding("__sb", async (_, m) => {
    if (m.kind === "rpc") return JSON.parse(JSON.stringify(await client.rpc(m.fn, m.args || {})));
    if (m.kind === "up") return JSON.parse(JSON.stringify(await client.storage.from(m.bucket).upload(m.path, Buffer.from(m.b64, "base64"), { contentType: m.type })));
    let b = client.from(m.t); for (const [k, a] of m.calls) b = b[k](...a);
    return JSON.parse(JSON.stringify(await b));
  });
  await ctx.route(/fonts\.(googleapis|gstatic)/, r => r.abort());
  await ctx.route(/cdn\.jsdelivr\.net|cdnjs/, r => r.abort());
  await ctx.route(/supabase-js@/, r => r.fulfill({ body: FAKE(users.luke), contentType: "application/javascript", headers: { "Access-Control-Allow-Origin": "*" } }));
  const p = await ctx.newPage(); const errs = []; p.on("pageerror", e => errs.push(e.message));
  await p.goto(base + "drop.html"); await p.waitForSelector("#dropArea:not([hidden])", { timeout: 15000 });

  // the reader, from the page itself
  const R = await p.evaluate(() => {
    const pk = (sheets) => ({ payload: { sheets } }), s = (n, q) => ({ sheet_number: n, ...(q === undefined ? {} : { qc_sections: q }) });
    const good = [{ n: 1, x: 0.1, y: 0.1, w: 0.2, h: 0.1 }, { n: 2, x: 0.5, y: 0.1, w: 0.2, h: 0.1 }];
    return {
      good: sheetQcSections(pk([s(1, good)])),
      none: sheetQcSections(pk([s(1), s(2, []), s(3, null)])),
      order: sheetQcSections(pk([s(1, [{ n: 2, x: 0.1, y: 0.1, w: 0.1, h: 0.1 }])])),
      off: sheetQcSections(pk([s(1, [{ n: 1, x: 0.95, y: 0.1, w: 0.1, h: 0.1 }])])),
      many: sheetQcSections(pk([s(1, Array.from({ length: 41 }, (_, i) => ({ n: i + 1, x: 0, y: 0, w: 0.01, h: 0.01 })))])),
      text: sheetQcSections(pk([s(1, [{ n: 1, x: "0.1", y: 0.1, w: 0.1, h: 0.1 }])])),
      edge: sheetQcSections(pk([s(1, [{ n: 1, x: 0.9, y: 0.9, w: 0.1004, h: 0.1004 }])])),
      words: qcSectionsWords(sheetQcSections(pk([s(1, good), s(2)]))) };
  });
  const T = await p.evaluate(() => {
    const top = [{ species: "Maple", shape: "Round", thickness: 1, width: 24, length: 24, qty: 1 }], s = (n, departments, tops) => ({ sheet_number: n, departments, ...(tops ? { tops } : {}) });
    const words = (sheets) => topsWords(sheetTops({ payload: { sheets } })), mill = ["milling", "cnc"], not = ["sanding", "assembly_qc"];
    return { mixed: words([s(1, mill, top), s(2, not), s(5, ["metal"]), s(101, ["milling", "assembly_qc"])]), two: words([s(1, mill, top), s(4, mill), s(6, mill, [])]), all: words([s(1, mill, top), s(2, not)]), old: words([s(1, mill), s(2, mill)]), repair: words([s(1, not)]),
      kept: explainResult({ project_id: "PROJ-1", version: 2, sheets: 3, pieces: 4, carried_forward: [1, 4], reset_by_change: [2] }) };
  });
  ok("A sheet with no tops is named only if it goes through Milling: not the repair or the base alone", T.mixed === "Tops' sizes ride along for the lumber page: 1 top on 1 sheet. No tops for sheet 101: the lumber page uses its own sizes." && / No tops for sheets 4 and 6: the lumber page uses their own sizes\.$/.test(T.two) && !/No tops/.test(T.all), JSON.stringify(T));
  ok("…a file with no tops at all says so as before, and a job that never goes through Milling says nothing of lumber", T.old === "No tops' sizes in the upload file: the lumber page uses each sheet's own sizes." && T.repair === "", JSON.stringify([T.old, T.repair]));
  ok("Counts that carry over are put down to the specs, not the drawing", T.kept.some(x => /^Counts kept on sheets 1 and 4, because their specs \(size, wood, base, finish, CNC, glue-up\) haven't changed\.$/.test(x)), T.kept.join(" "));
  ok("The page's reader keeps good sections as sent", R.good.sheets.length === 1 && R.good.sheets[0].qc_sections.length === 2 && R.good.bad.length === 0);
  ok("…none, an empty list or null is the whole page", R.none.without === 3 && !R.none.sheets.length && !R.none.bad.length);
  ok("…numbered out of order, off the page, more than 40, or a share as text: that sheet is set aside with the reason",
     /numbered 1, 2, 3/.test((R.order.bad[0] || {}).why) && /isn't on the page/.test((R.off.bad[0] || {}).why) && /more than 40/.test((R.many.bad[0] || {}).why) && /needs x, y, w and h as numbers/.test((R.text.bad[0] || {}).why), JSON.stringify([R.order.bad, R.off.bad, R.many.bad, R.text.bad]));
  ok("…a section just inside the page's edge, as the database allows (1.0005), is kept", R.edge.sheets.length === 1);
  ok("…and the plan's words", R.words === "QC sections ride along for 1 sheet; 1 sheet without is checked against the whole page.", R.words);

  // the zip
  const outText = () => p.$eval("#out", e => e.innerText.replace(/\s+/g, " "));
  const dropZip = async (name) => { await p.setInputFiles("#pick", path.join(ZIPS, name));
    await p.waitForFunction(() => /Here’s what Send does|wasn’t used/.test(document.querySelector("#out").textContent), null, { timeout: 15000 }); return outText(); };
  const send = async () => { await p.click("#send");
    await p.waitForFunction(() => /parked for the save|wasn’t used/.test((document.querySelector("#result") || document.querySelector("#out")).textContent), null, { timeout: 40000 }); return outText(); };
  let t = await dropZip("qcsections.zip");
  ok("The plan: QC sections ride along for sheet 1, and sheet 2's can't be read (why), so it's checked against the whole page",
     /QC sections ride along for 1 sheet\./.test(t) && /Sheet 2's QC sections can't be read \(the sections should be numbered 1, 2, 3… in order \(section 1 says 2\)\), so QC checks it against the whole page/.test(t), t.slice(0, 600));
  t = await send();
  const rows = await q(`select s.sheet_number, jsonb_array_length(q.sections) n, q.sections from sheet_qc_sections q join sheets s on s.id = q.sheet_id join work_orders w on w.id = s.work_order_id
                         join jobs j on j.id = w.job_id where j.project_id = 'PROJ-00502' and w.is_current order by 1`);
  ok("Send saves sheet 1's three sections and says so; sheet 2 stays on the whole page and the zip still goes",
     /QC sections saved on 1 sheet\./.test(t) && /Sheet 2's QC sections can't be read/.test(t) && /parked for the save/.test(t) && rows.length === 1 && rows[0].sheet_number === 1 && rows[0].n === 3
     && Number(rows[0].sections[2].w) === 0.2672, JSON.stringify(rows) + " " + t.slice(-400));
  t = await dropZip("qcsections.zip"); t = await send();
  ok("Dropped again: the floor isn't loaded again and the sections were saved before", /wasn’t loaded again/.test(t) && /The QC sections were saved before\./.test(t), t.slice(-300));
  t = await dropZip("PROJ-00502-v2.zip");
  ok("A zip with no sections: the plan says QC checks each piece against the whole page", /No QC sections in the upload file: QC checks each piece against the whole page\./.test(t), t.slice(0, 500));
  ok("No page errors", errs.length === 0, errs.join(" | "));
  await browser.close(); server.close(); await admin.end();
  console.log(`\n${pass} passed, ${fail} failed`); process.exit(fail ? 1 : 0);
})().catch(e => { console.log("FAIL  the test stopped: " + (e && e.stack || e)); process.exit(1); });
