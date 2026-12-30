// 29 Dec (Luke), office.html 2026-12-29.1 with pipeline.sql: the pipeline at the bottom of Operations, in real Chromium through the real
// database, reading made-up PCS files (this repo is public) from the browser's private storage, which has the same folder API as OneDrive.
//   Part 1, the reader alone: columns found by heading in today's layout, the older one and one with extra columns in front; ordered or
//   quoted; options (the one at Monday's hours, else Option 1; a typo; two names for one item; the same number throughout); which file counts
//   when a folder has several; Old ones, Excel's own lock files and other workbooks passed over.
//   Part 2, the page: the two tables add up to what the database holds, Sold / High / Mid, Biggest / Soonest first, no price anywhere; Read again
//   reads, saves and says so; a damaged file keeps its job's last hours; the wrong folder changes nothing; no folder here: no button; a
//   phone; by itself once a day; a supervisor's office isn't there; OLDDB=1: the database without the file, no section and no errors.
//   TEMPLATE=sync_base_new bash base/fresh.sh && OUT=/tmp/allpages TZ=America/Indiana/Indianapolis PLAYWRIGHT_BROWSERS_PATH=/opt/pw-browsers node test_pipeline_page.js
const fs = require("fs"), http = require("http"), path = require("path"), zlib = require("zlib");
const { chromium } = require("/home/claude/.npm-global/lib/node_modules/playwright");
const { makeClient, users, admin } = require("./pgsupa");
const OUT = process.env.OUT || "/home/claude/sf/out", REPO = "/home/claude/sf/repo", OLDDB = process.env.OLDDB === "1", SHOTS = process.env.SHOTS;
let pass = 0, fail = 0; const ok = (n, c, x = "") => { c ? pass++ : fail++; console.log(`${c ? "PASS" : "FAIL"}  ${n}${x ? "  — " + x : ""}`); };
const eq = (n, a, b) => ok(n, JSON.stringify(a) === JSON.stringify(b), JSON.stringify(a) === JSON.stringify(b) ? "" : `got ${JSON.stringify(a)}, wanted ${JSON.stringify(b)}`);

// ---- a made-up workbook: real zip, real sheet XML, packed the way Excel packs it (and one sheet left unpacked)
const CRC = (b) => { let c = ~0; for (const x of b) { c ^= x; for (let k = 0; k < 8; k++) c = c & 1 ? (c >>> 1) ^ 0xEDB88320 : c >>> 1; } return ~c >>> 0; };
function zip(files) { const parts = [], dir = []; let at = 0;
  for (const [name, text, store] of files) { const raw = Buffer.from(text), body = store ? raw : zlib.deflateRawSync(raw), n = Buffer.from(name), h = Buffer.alloc(30), d = Buffer.alloc(46);
    h.writeUInt32LE(0x04034b50, 0); h.writeUInt16LE(20, 4); h.writeUInt16LE(store ? 0 : 8, 8); h.writeUInt32LE(CRC(raw), 14); h.writeUInt32LE(body.length, 18); h.writeUInt32LE(raw.length, 22); h.writeUInt16LE(n.length, 26);
    d.writeUInt32LE(0x02014b50, 0); d.writeUInt16LE(store ? 0 : 8, 10); d.writeUInt32LE(CRC(raw), 16); d.writeUInt32LE(body.length, 20); d.writeUInt32LE(raw.length, 24); d.writeUInt16LE(n.length, 28); d.writeUInt32LE(at, 42);
    parts.push(h, n, body); dir.push(d, n); at += 30 + n.length + body.length; }
  const cd = Buffer.concat(dir), e = Buffer.alloc(22); e.writeUInt32LE(0x06054b50, 0); e.writeUInt16LE(files.length, 8); e.writeUInt16LE(files.length, 10); e.writeUInt32LE(cd.length, 12); e.writeUInt32LE(at, 16); return Buffer.concat([...parts, cd, e]); }
const L = (i) => { let s = ""; for (i++; i; i = Math.floor((i - 1) / 26)) s = String.fromCharCode(65 + (i - 1) % 26) + s; return s; }, X = (s) => String(s).replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/"/g, "&quot;");
function xlsx(rows, tab = "QuoteReview") { const shared = [], si = (t) => { let i = shared.indexOf(t); if (i < 0) i = shared.push(t) - 1; return i; };
  const sheet = `<worksheet><sheetData>${rows.map((r, y) => `<row r="${y + 1}" spans="1:9" x14ac:dyDescent="0.3">${r.map((v, x) => v === null || v === undefined ? "" : typeof v === "number" ? `<c r="${L(x)}${y + 1}" s="4"><f>A1*2</f><v>${v}</v></c>`
    : v === "" ? `<c r="${L(x)}${y + 1}" s="9"/>` : v.startsWith("#") ? `<c r="${L(x)}${y + 1}" t="e"><f>X</f><v>${v}</v></c>` : y % 2 ? `<c r="${L(x)}${y + 1}" t="s"><v>${si(v)}</v></c>` : `<c r="${L(x)}${y + 1}" t="str"><v>${X(v)}</v></c>`).join("")}</row>`).join("")}<row r="99" spans="1:9"/></sheetData></worksheet>`;
  return zip([["[Content_Types].xml", "<Types/>"], ["xl/workbook.xml", `<workbook><sheets><sheet name="Price Inputs" sheetId="1" state="hidden" r:id="rId1"/><sheet name="${tab}" sheetId="2" r:id="rId2"/></sheets></workbook>`],
    ["xl/_rels/workbook.xml.rels", `<Relationships><Relationship Id="rId2" Type="x" Target="worksheets/sheet2.xml"/><Relationship Id="rId1" Type="x" Target="worksheets/sheet1.xml"/></Relationships>`],
    ["xl/worksheets/sheet1.xml", "<worksheet>not looked at", true], ["xl/worksheets/sheet2.xml", sheet], ["xl/sharedStrings.xml", `<sst>${shared.map(t => `<si><r><t xml:space="preserve">${X(t)}</t></r></si>`).join("")}</sst>`]]); }
const H = ["Wood Production", "Caseworks", "Metal", "Finish Room", "Assembly", "Delivery"].map(x => x + " Hours per Unit, PQ"), PRICE = 88123;
/** lines: [item, quoted, ordered, wood, casework, metal, finish, assembly, delivery] in today's layout, the older one, or shifted */
const NEW = (ls, pad = 0) => [["This tab will contain a summary"], [...Array(pad).fill(""), "Item ID PQ", "Item Description PQ", "Design Lane PQ", "Quantity Quoted PQ", "Quantity Ordered PQ", ...H, "Sales EXT QUOTE"],
  ...ls.map(l => [...Array(pad).fill(47.2), l[0], "Item & description", "Custom", l[1], l[2], ...l.slice(3), PRICE]), ...Array(3).fill([...Array(pad).fill("#REF!")])];
const OLD = (ls) => [[null, "This tab will contain a summary"], [null, "Quantity Quoted PQ", "Item ID PQ", "Item Description PQ", ...H, "TOTAL CPU"], ...ls.map(l => [12.5, l[1], l[0], "x", ...l.slice(3), PRICE])];

const FAKE = (user) => `window.supabase = { createClient: () => {
  const call = (m) => window.__sb(m);
  const builder = (t) => { const calls = []; const p = new Proxy({}, { get(_, k) {
      if (k === "then") return (res, rej) => call({ kind: "from", t, calls }).then(res, rej);
      if (typeof k === "symbol") return undefined;
      return (...a) => { calls.push([k, a]); return p; }; } }); return p; };
  return { auth: { getSession: async () => ({ data: { session: { user: ${JSON.stringify(user)} } } }), signOut: async () => ({}), onAuthStateChange: () => ({ data: { subscription: { unsubscribe() {} } } }) },
    from: builder, rpc: (fn, args) => call({ kind: "rpc", fn, args }), storage: { from: () => ({ download: async () => ({ data: null, error: { message: "not here" } }), createSignedUrl: async () => ({ data: null, error: { message: "not here" } }) }) } };
} };`;
const server = http.createServer((req, res) => { let p = req.url.split("?")[0].replace(/^\/shop-floor/, ""); const file = [path.join(OUT, p), path.join(REPO, p)].find(f => fs.existsSync(f) && fs.statSync(f).isFile());
  if (p === "/blank") { res.writeHead(200, { "Content-Type": "text/html" }); return res.end("<p>"); }
  if (!file) { res.writeHead(404); return res.end(); } let body = fs.readFileSync(file);
  if (file.endsWith(".html")) body = Buffer.from(body.toString().replace(/(supabase\.js") integrity="[^"]+"/, "$1"));
  res.writeHead(200, { "Content-Type": file.endsWith(".js") ? "application/javascript" : file.endsWith(".css") ? "text/css" : file.endsWith(".html") ? "text/html" : "application/octet-stream" }); res.end(body); });

(async () => {
  await new Promise(r => server.listen(0, "127.0.0.1", r)); const base = `http://127.0.0.1:${server.address().port}/shop-floor/office.html`;
  const browser = await chromium.launch(), q = async (s, a = []) => (await admin.query(s, a)).rows;
  async function open({ folder = null, user = users.luke, vp = { width: 1366, height: 900 }, files = null, first = 1e9 } = {}) {
    const ctx = await browser.newContext({ viewport: vp, serviceWorkers: "block" }), errs = [], client = makeClient(user);
    await ctx.addInitScript(([first]) => { window.SF_PIPE_FIRST_MS = first; localStorage.setItem("sfo_pin", JSON.stringify({ none: true })); localStorage.setItem("sfo_tab", JSON.stringify("tasks"));
      for (const f of ["queryPermission", "requestPermission"]) FileSystemHandle.prototype[f] = async function () { return window.__perm || "granted"; }; }, [first]);
    await ctx.exposeBinding("__sb", async (_, m) => { if (m.kind === "rpc") return JSON.parse(JSON.stringify(await client.rpc(m.fn, m.args || {}))); let b = client.from(m.t); for (const [k, a] of m.calls) b = b[k](...a); return JSON.parse(JSON.stringify(await b)); });
    await ctx.route("**/*", r => { const u = r.request().url(); if (/supabase(\.min)?\.js/.test(u) && !u.includes("127.0.0.1")) return r.fulfill({ contentType: "application/javascript", body: FAKE({ id: user.id, email: user.email }) }); return u.includes("127.0.0.1") ? r.continue() : r.abort(); });
    const p = await ctx.newPage(); p.on("pageerror", e => errs.push(e.message));
    const put = (name, fs) => p.evaluate(async ([name, fs]) => { const root = await (await navigator.storage.getDirectory()).getDirectoryHandle(name, { create: true });
      for (const [path, b64] of fs) { let d = root; const s = path.split("/"), n = s.pop(); for (const x of s) d = await d.getDirectoryHandle(x, { create: true }); if (!n) continue;
        const w = await (await d.getFileHandle(n, { create: true })).createWritable(); await w.write(Uint8Array.from(atob(b64), c => c.charCodeAt(0))); await w.close(); } }, [name, fs.map(([k, b]) => [k, (b || Buffer.alloc(0)).toString("base64")])]);
    if (folder) { await p.goto(base.replace("office.html", "blank")); await put(folder, files || []);   // the folder, and the page's memory of it, before the page opens
      await p.evaluate(async (n) => { const h = await (await navigator.storage.getDirectory()).getDirectoryHandle(n); await new Promise((res, rej) => { const r = indexedDB.open("sf-save", 1); r.onupgradeneeded = () => r.result.createObjectStore("kv");
        r.onsuccess = () => { const t = r.result.transaction("kv", "readwrite"); t.objectStore("kv").put(h, "onedrive"); t.oncomplete = () => { r.result.close(); res(); }; t.onerror = () => rej(t.error); }; }); }, folder); }
    await p.goto(base); await p.waitForSelector("main[data-screen] h1", { timeout: 20000, state: "attached" }); await p.waitForFunction(() => /Flags on the floor|Other flags/.test(document.body.innerText), null, { timeout: 20000 });
    if (OLDDB) await p.waitForTimeout(4000); else await p.waitForSelector("#pipeline", { timeout: 20000 });
    return { p, errs, ctx, put };
  }
  const tables = (p) => p.evaluate(() => [...document.querySelectorAll("#pipeline table")].map(t => [...t.querySelectorAll("tr")].map(r => [...r.cells].filter(c => !c.classList.contains("barcell")).map(c => c.innerText.replace(/\s+/g, " ").trim()))));
  const settled = (p) => p.waitForFunction(() => { const b = document.querySelector("[data-piperead]"); return b && !b.disabled; }, null, { timeout: 30000 });

  if (OLDDB && (await q("select to_regclass('public.pipeline_quotes') is not null t"))[0].t) { console.log("SKIP the new page on the database before the file: it's live now (shown 29 Dec)"); await browser.close(); server.close(); process.exit(0); }
  if (OLDDB) { const o = await open({ folder: "Deals", files: [["PROJ-08001 A/", null]] });
    ok("The new page on the database before the file: Operations as before, no pipeline, no errors", !(await o.p.$("#pipeline")) && !o.errs.length && !(await o.p.innerText("main")).includes("isn't in the database yet"), o.errs.join(" | ")); await browser.close(); server.close(); console.log(`${pass} PASS, ${fail} FAIL`); process.exit(fail ? 1 : 0); }

  // ---------- 1. the reader ----------
  const core = require("module"); const src = [...fs.readFileSync(path.join(OUT, "office.html"), "utf8").matchAll(/<script>([\s\S]*?)<\/script>/g)].map(m => m[1]).find(x => x.includes("function pcsHours"));
  const a = src.indexOf("/* ---------- the pipeline (29 Dec"), z = src.indexOf("/** The job folders in the OneDrive projects folder");
  const api = new Function(src.slice(a, z) + ";return { xlsxSheet, pcsHours, pipePick, pipeReadJob, pipeItem };")();
  const read = async (rows, sold = false, monday = 0) => { const b = xlsx(rows), r = api.pcsHours(await api.xlsxSheet(b.buffer.slice(b.byteOffset, b.byteOffset + b.length), "QuoteReview"), sold, monday); return [r.wood, r.casework, r.metal, r.finish, r.assembly, r.delivery, r.one_option ? "*" : "", r.state]; };
  const T = ["TB-01", 2, null, 5, 1, 1.5, .7, .5, 0], DEL = ["DEL-01", 1, null, 0, 0, 0, 0, 0, 12.6], NOT = ["DELIVERY NOT INCLUDED", 0, null, 0, 0, 0, 0, 0, 0];
  eq("Quantity times hours per unit, by department, in today's layout", await read(NEW([T, DEL, NOT])), [10, 2, 3, 1.4, 1, 12.6, "", "hours"]);
  eq("The older layout, its columns in another order", await read(OLD([T, DEL])), [10, 2, 3, 1.4, 1, 12.6, "", "hours"]);
  eq("Extra columns in front, with error rows under", await read(NEW([T, DEL], 1)), [10, 2, 3, 1.4, 1, 12.6, "", "hours"]);
  eq("Sold, with a quantity ordered: a blank one wasn't ordered", await read(NEW([["TB-01 - Option 1", 8, 8, 5, 0, 1, 0, 0, 0], ["TB-01 - Option 2", 8, null, 9, 0, 1, 0, 0, 0], ["DEL-01", 1, null, 0, 0, 0, 0, 0, 4]]), true), [40, 0, 8, 0, 0, 0, "", "hours"]);
  eq("The same PCS while it's a quote: quantities quoted, one option", await read(NEW([["TB-01 - Option 1", 8, 8, 5, 0, 1, 0, 0, 0], ["TB-01 - Option 2", 8, null, 9, 0, 1, 0, 0, 0]]), false), [40, 0, 8, 0, 0, 0, "*", "hours"]);
  eq("Sold with nothing ordered yet: what was quoted", await read(NEW([T]), true), [10, 2, 3, 1.4, 1, 0, "", "hours"]);
  const O = (n, h) => [n, 1, null, h, 0, 0, 0, 0, 0];
  eq("Options: the one that comes to Monday's hours", await read(NEW([O("C-01-option 1", 32), O("C-01-option 2", 29.5)]), false, 30), [29.5, 0, 0, 0, 0, 0, "*", "hours"]);
  eq("None near Monday's hours: Option 1", await read(NEW([O("C-01-option 1", 32), O("C-01-option 2", 29.5)]), false, 90), [32, 0, 0, 0, 0, 0, "*", "hours"]);
  eq("A plain name is Option 1 of the ones after it", await read(NEW([O("TB01", 137), O("TB01- Option 2", 121), O("TB02", 59)])), [196, 0, 0, 0, 0, 0, "*", "hours"]);
  eq("Two names for one table, both options", await read(NEW([O("Front Hallway Display Table-Option 1", 8), O("Front Hallway Table-Option2", 9), O("Front Coffee Table", 6)])), [14, 0, 0, 0, 0, 0, "*", "hours"]);
  eq("The same option number throughout, and a typo in one", await read(NEW([O("TT1-Option 2 Ash", 10), O("TT6FF Opton 2 Ash", 20), O("TT1-option 1 Butcher Block", 11), O("TT6-FF option 1 Butcher Block", 22), O("TB1", 5)]), false, 35), [35, 0, 0, 0, 0, 0, "*", "hours"]);
  eq("One option left on its own just counts", await read(NEW([O("Café table Option 2", 28)])), [28, 0, 0, 0, 0, 0, "", "hours"]);
  eq("No hours in it: not quoted", (await read(NEW([["", null, null], NOT]))).pop(), "not_quoted");
  let why = ""; try { await read([["x"], ["Item ID PQ", "Quantity"]]); } catch (e) { why = e.message; } ok("A tab without the hours columns is an error, not a zero", /Wood Production Hours/.test(why), why);
  const dir = (fs) => ({ async *entries() { for (const [n, b, t = 1] of fs) yield [n, { kind: b ? "file" : "directory", getFile: async () => ({ lastModified: t, arrayBuffer: async () => b.buffer.slice(b.byteOffset, b.byteOffset + b.length) }) }]; } });
  const pcs = (h) => xlsx(NEW([O("A", h)])), pick = async (fs, monday = 0) => { const r = await api.pipeReadJob([dir(fs)], false, monday); return r.source || r.state; };
  eq("Old ones, Excel's lock files, other workbooks and other files are passed over", await pick([["Old", null], ["PCS PROJ-1 A- Old.xlsx", pcs(9)], ["~$PCS PROJ-1 A.xlsx", pcs(9)], ["By floor.xlsx", xlsx([["x"]], "By Floor")], ["Quote.pdf", Buffer.from("x")], ["PCS PROJ-1 Arnold.xlsx", pcs(5)]]), "PCS PROJ-1 Arnold.xlsx");
  eq("Several: the one at Monday's hours", await pick([["PCS A.xlsx", pcs(9)], ["PCS A - Floor 1.xlsx", pcs(5)]], 5), "PCS A - Floor 1.xlsx");
  eq("Several and none near: the plain name, not a part of it", await pick([["PCS A - Floor 1.xlsx", pcs(5), 9], ["PCS A.xlsx", pcs(9), 1]], 50), "PCS A.xlsx");
  eq("A folder with no PCS says so", await pick([["Quote.pdf", Buffer.from("x")]]), "no_pcs");

  const past = new Function(src.slice(a, z) + ";return pipePast;")();
  eq("The history's percent is of the ones decided; none decided is no percent; nothing kept is noughts", [past([{ grade: "high", came_in: 122, fell_through: 41, undecided: 63, undecided_long: 26 }, { grade: "low", came_in: 9, fell_through: 1 }, { grade: "mid", came_in: 0, fell_through: 0, undecided: 3 }]).map(x => x.pct), past([]).map(x => [x.name, x.pct, x.open])], [[75, null], [["High", null, 0], ["Mid", null, 0]]]);

  // ---------- 2. the page ----------
  const day = (n) => `(local_today() + ${n})`;
  await admin.query(`insert into pipeline_quotes (monday_item_id, project_id, name, phase, deal, probability, need_by, monday_hours) values
    (1, 'PROJ-08001', 'Sold & big', 'Approvals', 'Won', 'High', ${day(20)}, 20), (2, 'PROJ-08002', 'Sold no date', 'Approvals', 'Won', '', null, 9), (3, 'PROJ-08003', 'High job', 'Quote Sent to Customer', 'In process', 'High', ${day(30)}, 30),
    (4, 'PROJ-08004', 'High, damaged', 'Quote Sent to Customer', 'In process', 'High', ${day(5)}, 7), (5, 'PROJ-08005', 'Mid job', 'Quote Sent to Customer', 'In process', 'Mid', ${day(40)}, 1000), (6, 'PROJ-08006', 'Mid no folder', 'Quote Sent to Customer', 'In process', 'Mid', ${day(9)}, null)`);
  await admin.query("update pipeline_board set good_at = now() where id");
  let o = await open(), t = await tables(o.p);
  ok("Before anything is read: the jobs are there with Monday's hours, and it says where the files are read; no button here", t[1].length === 3 && t[1][1].join("|").includes("Not read yet") && !(await o.p.$("[data-piperead]")) && (await o.p.innerText("#pipeWhen")) === "The PCS files are read on the office computer", JSON.stringify(t[1]));
  ok("Before the past is read, the history is folded and says so", !(await o.p.$("#pipepast[open]")) && /hasn't been read from Monday yet/.test(await o.p.evaluate(() => document.querySelector("#pipepast").textContent)));
  ok("It's the last thing on Operations", await o.p.evaluate(() => document.querySelector("main").lastElementChild.id === "pipeline")); ok("No page errors", !o.errs.length, o.errs.join(" | ")); await o.ctx.close();

  const files = [["PROJ-08001-08100/PROJ-08001 Sold/PCS PROJ-08001-Sold.xlsx", xlsx(NEW([["TB", 2, 2, 5, 1, 1.5, .7, .5, 0], ["DEL", 1, 1, 0, 0, 0, 0, 0, 12.6]]))], ["PROJ-08001-08100/PROJ-08001 Sold/Old/PCS.xlsx", xlsx(NEW([O("A", 999)]))],
    ["PROJ-08001-08100/PROJ-08002 No date/PCS.xlsx", xlsx(OLD([O("A", 9)]))], ["PROJ-08003 High/PCS.xlsx", xlsx(NEW([O("A-option 1", 1200), O("A-option 2", 30)]))], ["PROJ-08004 Damaged/PCS.xlsx", Buffer.from("not a workbook at all, sorry")], ["PROJ-08005 Mid/PCS.xlsx", xlsx(NEW([["A", 100, null, 10, 0, 2, 0, 0, 0]]))]];
  await makeClient(users.luke).rpc("pipeline_save", { p_rows: [{ project_id: "PROJ-08004", state: "hours", wood: 7, casework: 0, metal: 0, finish: 0, assembly: 0, delivery: 0, source: "PCS.xlsx" }] });
  o = await open({ folder: "Deals", files }); await o.p.click("[data-piperead]"); await o.p.waitForTimeout(150); await settled(o.p); t = await tables(o.p);
  eq("Read again: Sold, biggest first, each job's hours by department beside Monday's", t[1].slice(1).map(r => r.join("|")), ["PROJ-08001 Sold & big|" + t[1][1][1] + "|10|2|3|1|1|13|30|20", "PROJ-08002 Sold no date|No date|9|–|–|–|–|–|9|9"]);
  eq("Hours by department add up across and down, Monday's under them", t[0].slice(1).map(r => r.join("|")), ["Wood|19|37|1,000|1,056", "Casework|2|–|–|2", "Metal|3|–|200|203", "Finish|1|–|–|1", "Assembly|1|–|–|1", "Delivery|13|–|–|13", "All hours|39|37|1,200|1,276", "Monday|29|37|1,000|1,066"]);
  const db = await q("select project_id, state, wood, one_option, source from v_pipeline order by project_id");
  eq("The database holds the same, and the damaged file's job kept its last hours", db.map(r => [r.project_id.slice(-1), r.state, Number(r.wood || 0), r.one_option]), [["1", "hours", 10, false], ["2", "hours", 9, false], ["3", "hours", 30, true], ["4", "hours", 7, false], ["5", "hours", 1000, false], ["6", "no_pcs", 0, false]]);
  let text = await o.p.innerText("#pipeline"); ok("It says which PCS couldn't be read, and the day the files were read", /One PCS couldn't be read \(PROJ-08004\), so its last hours stay/.test(text) && /PCS files read /.test(text), text.slice(0, 260));
  await o.p.click('[data-pipegroup="high"]'); t = await tables(o.p); eq("High, biggest first; * on the one with options", t[1].slice(1).map(r => r[0]), ["PROJ-08003 High job *", "PROJ-08004 High, damaged"]);
  await o.p.click("[data-pipesort]"); t = await tables(o.p); eq("Soonest first", t[1].slice(1).map(r => r[0]), ["PROJ-08004 High, damaged", "PROJ-08003 High job *"]);
  await o.p.click('[data-pipegroup="mid"]'); t = await tables(o.p); ok("Mid: a job with no folder says No PCS found", t[1].some(r => r[0].startsWith("PROJ-08006") && r[8] === "No PCS found"), JSON.stringify(t[1]));
  // how it turned out: 3 of 4 High came in, one High still open for 5 months; Mid 1 of 3
  await admin.query("insert into pipeline_quotes (monday_item_id, name, phase, deal, on_board) select 100 + n, 'Old ' || n, case when n in (1, 2, 3, 5) then 'Approved; See ''Orders''' when n in (4, 6, 7) then 'Closed; Lost' else 'Quoting' end, 'In process', true from generate_series(1, 8) n");
  await admin.query("insert into pipeline_marks (monday_item_id, grade, marked_at) select 100 + n, case when n in (5, 6, 7) then 'mid' else 'high' end, timestamptz '2026-03-30 12:00-04' from generate_series(1, 8) n"); await admin.query("update pipeline_board set past_at = now() where id");
  await o.p.click("[data-piperead]"); await o.p.waitForTimeout(150); await settled(o.p); ok("Folded until it's tapped", !(await o.p.isVisible("#pipepast table"))); await o.p.click("#pipepast summary");
  const hist = await o.p.evaluate(() => [...document.querySelectorAll("#pipepast tbody tr")].map(r => [...r.cells].filter(c => !c.classList.contains("barcell")).map(c => c.innerText.trim()).join("|"))), words = await o.p.innerText("#pipepast");
  eq("Pipeline history: the share that came in, won, lost and undecided", hist, ["High|75%|3|1|1", "Mid|33%|1|2|0"]); ok("since when, and what's been undecided for months", /since Mar 30/.test(words) && /Still undecided after 4 months: 1 High\./.test(words) && !/hasn't been read/.test(words), words);
  await o.p.click('[data-pipegroup="high"]'); ok("It stays open while the rest is used", await o.p.isVisible("#pipepast table")); if (SHOTS) await (await o.p.$("#pipepast")).screenshot({ path: SHOTS + "/past.png" }); await o.p.click('[data-pipegroup="mid"]');
  const html = await o.p.content(), stored = JSON.stringify(await q("select * from pipeline_hours")) + JSON.stringify(await q("select * from pipeline_quotes")); ok("No price is on the page or in the database", !html.includes(String(PRICE)) && !html.includes("88,123") && !stored.includes(String(PRICE)));
  const lined = await o.p.evaluate(() => { const [h, r] = [0, 1].map(i => [...document.querySelectorAll("#pipeline .hrs tr")[i].cells].map(c => Math.round(c.getBoundingClientRect().right))); return JSON.stringify(h) === JSON.stringify(r) && h[h.length - 1] >= document.querySelector("#pipeline .hrs").getBoundingClientRect().right - 2; });
  ok("The hours sit under their headings, the full width of the page", lined);
  if (SHOTS) { await o.p.click('[data-pipegroup="sold"]'); await (await o.p.$("#pipeline")).screenshot({ path: SHOTS + "/pipe.png" }); }
  const n1 = (await q("select count(*)::int n from pipeline_hours"))[0].n; await o.p.click("[data-piperead]"); await o.p.waitForTimeout(150); await settled(o.p); eq("Read again with nothing changed keeps nothing twice", (await q("select count(*)::int n from pipeline_hours"))[0].n, n1);
  await o.put("Deals", [["PROJ-08004 Damaged/PCS.xlsx", xlsx(NEW([O("A", 8)]))]]); await o.p.click("[data-piperead]"); await o.p.waitForTimeout(150); await settled(o.p); text = await o.p.innerText("#pipeline");
  ok("Mended, it's read and the note goes", Number((await q("select wood from v_pipeline where project_id = 'PROJ-08004'"))[0].wood) === 8 && !/couldn't be read/.test(text));
  await o.p.evaluate(() => { window.__perm = "denied"; }); await o.p.click("[data-piperead]"); await o.p.waitForTimeout(300); await settled(o.p); ok("Chrome saying no to the folder is said, and nothing changes", /Chrome didn't allow the OneDrive projects folder/.test(await o.p.innerText("#pipeline")));
  ok("No page errors", !o.errs.length, o.errs.join(" | ")); await o.ctx.close();

  const was = JSON.stringify(await q("select id, wood, last_read_at from pipeline_hours order by id"));
  o = await open({ folder: "Wrong", files: [["PROJ-00001 Something/a.pdf", Buffer.from("x")]] }); await o.p.click("[data-piperead]"); await o.p.waitForTimeout(150); await settled(o.p);
  ok("The wrong folder changes nothing and says so", /None of these jobs' folders are in the OneDrive projects folder/.test(await o.p.innerText("#pipeline")) && JSON.stringify(await q("select id, wood, last_read_at from pipeline_hours order by id")) === was); await o.ctx.close();

  // by itself: not again the same day, and yes the next
  o = await open({ folder: "Deals", files, first: 300 }); await o.p.waitForTimeout(1500); ok("Read today already: it isn't read again by itself", JSON.stringify(await q("select id, wood, last_read_at from pipeline_hours order by id")) === was); await o.ctx.close();
  await admin.query("update pipeline_hours set last_read_at = last_read_at - interval '21 hours', first_read_at = first_read_at - interval '21 hours'");
  o = await open({ folder: "Deals", files, first: 300 }); let fresh = false; for (let i = 0; i < 40 && !fresh; i++) { await o.p.waitForTimeout(250); fresh = (await q("select max(last_read_at) > now() - interval '1 minute' f from pipeline_hours"))[0].f; }
  ok("A day later, with the office open where the folder is, it reads them by itself", fresh); await o.ctx.close();

  o = await open({ vp: { width: 390, height: 844 } }); const wide = await o.p.evaluate(() => ({ page: document.documentElement.scrollWidth, dept: document.querySelector("#pipeline .hrs").scrollWidth <= document.querySelector("#pipeline .hrs").parentElement.clientWidth + 1 }));
  ok("On a phone nothing runs off the side: the hours fit, the job list scrolls inside its box", wide.page <= 390 && wide.dept, JSON.stringify(wide)); if (SHOTS) await (await o.p.$("#pipeline")).screenshot({ path: SHOTS + "/pipe-phone.png" }); await o.ctx.close();

  await admin.query("update pipeline_board set good_at = now() - interval '2 days', problem = 'x' where id"); o = await open(); ok("The Quotes board not read for days: it says how old the list is", /These jobs are from .*couldn't be read since/.test(await o.p.innerText("#pipeline"))); await o.ctx.close();
  await admin.query("update pipeline_quotes set on_board = false"); o = await open(); ok("Nothing in the pipeline: it says so", /Nothing on the Quotes board is sold or likely right now/.test(await o.p.innerText("#pipeline"))); await o.ctx.close();
  await browser.close(); server.close(); console.log(`${pass} PASS, ${fail} FAIL`); process.exit(fail ? 1 : 0);
})().catch(e => { console.log("CRASH", e); process.exit(1); });
