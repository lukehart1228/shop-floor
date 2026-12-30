// 13 Dec: lumber pulls build 1, part D — the office side, in real Chromium through the real test database, as Luke (a manager,
// let into the lab) and Mike (a supervisor). Each part behind its switch in lumber.sql (lumber_on()):
//   Inventory (inventory switch): a lumber slip goes in by bundle range (add_lumber_receipt), a slip entered without one is flagged
//     until it is given one (lumber_receipt_range_save); month-end goes by the pulls for sheets uploaded after the switch went on
//     (pulled, not pulled, counted with no pull) and only the older ones keep the Not pulled tick; Results shows a lumber count's gap
//     from on hand (v_lumber_count_gaps) and exports the pulls (v_lumber_export).
//   The drop page (drop switch): each sheet's tops from the upload file saved through set_sheet_tops(); a list that can't be read
//     is set aside with the reason and never stops the zip; dropped again, saved before.
//   Purchasing (purchasing switch): the buying estimate, marked Estimate, from Purchasing's own buys (lumber_buying()), the same
//     numbers as the page's own estCard(); this computer's changes kept; a quote judged; the reorder flag.
//   The office (inventory switch): ☰ Lumber for managers, opening lumber.html inside the office; the lumber flags on Operations.
//   Every switch off: each page as before. OLDDB=1: the new pages on a database without lumber.sql (fresh.sh from sync_base_old).
//   OLDPAGES=1 OUT=<the live repo>: the pages on GitHub today on the new database with every switch on (a slip goes in with no range
//   and is flagged; the drop loads the floor and keeps no tops; Purchasing and the office as before).
//   PLAYWRIGHT_BROWSERS_PATH=/opt/pw-browsers TZ=America/Indiana/Indianapolis OUT=/tmp/allpages node test_lumber_office.js
const fs = require("fs"), http = require("http"), path = require("path");
const { chromium } = require("/home/claude/.npm-global/lib/node_modules/playwright");
const { makeClient, users, admin } = require("./pgsupa");
const OUT = process.env.OUT || "/home/claude/sf/out", REPO = "/home/claude/sf/repo", OLDDB = process.env.OLDDB === "1", ZIPS = "/tmp/zips_lumber";
const OLDPAGES = process.env.OLDPAGES === "1", SHOTS = process.env.SHOTS || "";   // SHOTS=<folder>: pictures of the new screens, for Luke
const shot = async (p, name, sel) => { if (!SHOTS) return; fs.mkdirSync(SHOTS, { recursive: true });
  if (sel) { const el = await p.$(sel); if (el) return el.screenshot({ path: path.join(SHOTS, name + ".png") }); } return p.screenshot({ path: path.join(SHOTS, name + ".png") }); };       // OUT= the pages on GitHub today (the live repo), on the new database
let pass = 0, fail = 0;
const ok = (n, c, x = "") => { c ? pass++ : fail++; console.log(`${c ? "PASS" : "FAIL"}  ${n}${x ? "  — " + x : ""}`); };
const pageFile = (n) => [path.join(OUT, n), path.join(REPO, n)].find(f => fs.existsSync(f));
const FAKE = (user) => `window.supabase = { createClient: () => {
  const call = (m) => window.__sb(m);
  const builder = (t) => { const calls = []; const p = new Proxy({}, { get(_, k) {
      if (k === "then") return (res, rej) => call({ kind: "from", t, calls }).then(res, rej);
      if (typeof k === "symbol") return undefined;
      return (...a) => { calls.push([k, a]); return p; }; } }); return p; };
  const b64 = async (blob) => { const u = new Uint8Array(await blob.arrayBuffer()); let s = ""; for (let i = 0; i < u.length; i += 8192) s += String.fromCharCode.apply(null, u.subarray(i, i + 8192)); return btoa(s); };
  let session = { user: ${JSON.stringify(user)} };
  return { auth: { getSession: async () => ({ data: { session } }), signOut: async () => { session = null; return {}; }, onAuthStateChange: () => ({ data: { subscription: { unsubscribe() {} } } }),
                   signInWithPassword: async () => ({ data: null, error: { message: "not here" } }) },
    from: builder, rpc: (fn, args) => call({ kind: "rpc", fn, args }),
    storage: { from: (bucket) => ({
      upload: async (path, body, opts) => call({ kind: "storage", op: "upload", bucket, path, b64: await b64(body),
        opts: Object.assign({}, opts, { contentType: (typeof Blob !== "undefined" && body instanceof Blob) ? (body.type || "application/octet-stream") : ((opts && opts.contentType) || "text/plain;charset=UTF-8") }) }),
      download: async () => ({ data: null, error: { message: "not in this test" } }),
      createSignedUrl: async () => ({ data: null, error: { message: "not in this test" } }),
      remove: async (paths) => call({ kind: "storage", op: "remove", bucket, paths }) }) } };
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
async function session(browser, user, opts = {}) {
  const client = makeClient(user);
  const ctx = await browser.newContext({ viewport: opts.viewport || { width: 1366, height: 900 }, serviceWorkers: "block", acceptDownloads: true });
  await ctx.addInitScript(() => { if (!localStorage.getItem("sfo_pin")) localStorage.setItem("sfo_pin", JSON.stringify({ none: true })); });
  await ctx.exposeBinding("__sb", async (_, m) => {
    if (m.kind === "rpc") return JSON.parse(JSON.stringify(await client.rpc(m.fn, m.args || {})));
    if (m.kind === "storage") {
      const st = client.storage.from(m.bucket);
      if (m.op === "upload") return JSON.parse(JSON.stringify(await st.upload(m.path, Buffer.from(m.b64, "base64"), m.opts || {})));
      if (m.op === "remove") return JSON.parse(JSON.stringify(await st.remove(m.paths)));
      return { data: null, error: { message: "not in this test" } };
    }
    let b = client.from(m.t); for (const [k, a] of m.calls) b = b[k](...a);
    return JSON.parse(JSON.stringify(await b));
  });
  await ctx.route(/fonts\.(googleapis|gstatic)/, r => r.abort());
  await ctx.route(/cdn\.jsdelivr\.net|cdnjs/, r => r.abort());
  await ctx.route(/supabase-js@/, r => r.fulfill({ body: FAKE(user), contentType: "application/javascript", headers: { "Access-Control-Allow-Origin": "*" } }));
  const p = await ctx.newPage(); const errs = [];
  p.on("pageerror", e => errs.push(e.message));
  p.on("console", m => { if (m.type() === "error" && !/Failed to load resource/.test(m.text())) errs.push(m.text()); });
  p.on("dialog", d => d.accept()); if (require("./pgsupa").yesOnPage) await require("./pgsupa").yesOnPage(p);
  return { ctx, p, errs, client };
}
const q = async (s, a) => (await admin.query(s, a)).rows;
const asLuke = () => makeClient(users.luke);
const rpcAs = async (who, fn, args) => { const r = await makeClient(users[who]).rpc(fn, args || {}); if (r.error) throw new Error(`${who} ${fn}: ${r.error.message}`); return r.data; };
const viewAs = async (who, v, f = (b) => b) => { const r = await f(makeClient(users[who]).from(v).select("*")); if (r.error) throw new Error(`${v}: ${r.error.message}`); return r.data; };
const settle = (p, ms = 600) => p.waitForTimeout(ms);
const text = (p, sel = "body") => p.$eval(sel, e => e.innerText.replace(/\s+/g, " ").trim());
const sw = (key, on, at) => q(`update lumber_switches set is_on = $2, set_at = coalesce($3::timestamptz, set_at) where key = $1`, [key, on, at || null]);
// the page's own core, out of the page (no screen code runs)
function core(file, from, to) { const h = fs.readFileSync(pageFile(file), "utf8"); const i = h.indexOf(from), j = h.indexOf(to, i);
  return new Function("isNetworkError", h.slice(i, j) + "; return { estCard, estKey, estVerdict, EST_RANGES };")(() => false); }
function readCsv(s) { const rows = []; let row = [], cell = "", inq = false;
  for (let i = 0; i < s.length; i++) { const c = s[i];
    if (inq) { if (c === '"') { if (s[i + 1] === '"') { cell += '"'; i++; } else inq = false; } else cell += c; }
    else if (c === '"') inq = true; else if (c === ",") { row.push(cell); cell = ""; } else if (c === "\n") { row.push(cell.replace(/\r$/, "")); rows.push(row); row = []; cell = ""; } else cell += c; }
  if (cell || row.length) { row.push(cell); rows.push(row); } return rows; }

(async () => {
  require("child_process").execSync(`rm -rf ${ZIPS} && python3 ${path.join(__dirname, "make_test_zips.py")} ${ZIPS}`);
  await new Promise(r => server.listen(0, "127.0.0.1", r));
  const base = `http://127.0.0.1:${server.address().port}/shop-floor/`;
  const browser = await chromium.launch();
  await q("select lab_allow('luke@example.com')");
  if (!OLDPAGES) {
    const vers = Object.fromEntries(["inventory.html", "drop.html", "purchasing.html", "lumber.html"].map(f => [f, (fs.readFileSync(pageFile(f), "utf8").match(/(?:var|const) PAGE_VERSION = "([^"]+)"/) || [])[1]]));
    vers["office.html"] = (fs.readFileSync(pageFile("office.html"), "utf8").match(/OFFICE_VERSION = "([^"]+)"/) || [])[1];
    ok("Every page this build changes has its version bumped (inventory, drop, purchasing, lumber, office 2026-12-13.1 or later)",
       Object.values(vers).every(v => v && v >= "2026-12-13.1"), JSON.stringify(vers));
  }

  // ---------------- OLDDB: the new pages on a database without lumber.sql ----------------
  if (OLDDB) {
    const has = (await q("select to_regprocedure('public.lumber_on(text)') is not null as x"))[0].x;
    if (has) { console.log("SKIP  The new pages on a database without lumber.sql: it's live since 15 Dec, so the old database has it (last shown 14 Dec 2026)"); await browser.close(); server.close(); process.exit(0); }
    ok("Older database: lumber.sql isn't there (fresh.sh from sync_base_old)", !has);
    const L = await session(browser, users.luke);
    await L.p.goto(base + "inventory.html"); await L.p.waitForSelector("text=Deliveries in", { timeout: 15000 }); await settle(L.p);
    await L.p.click("details[data-fold=deliv] > summary"); await settle(L.p, 300);
    ok("…Inventory loads as before: no bundle range on the slip form, no lumber pulls export", !(await L.p.$("#rr")) && !(await L.p.$("[data-lumexport]")));
    await L.p.goto(base + "purchasing.html#buy"); await L.p.waitForSelector("text=Needs buying", { timeout: 15000 }); await settle(L.p);
    ok("…Purchasing's Buy loads as before: no estimate, no reorder flag", !/what the loads you get are worth|Reorder long stock/.test(await text(L.p)));
    await L.p.goto(base + "office.html"); await L.p.waitForSelector("h1:has-text('Operations')", { timeout: 15000 }); await settle(L.p, 900);
    await settle(L.p, 300);
    ok("…the office: no Lumber in the menu, no Lumber section on Operations", !/\bLumber\b/.test(await text(L.p, ".menu")) && !(await L.p.$("#need-lumber")));
    await L.p.goto(base + "drop.html"); await L.p.waitForSelector("#dropArea:not([hidden])", { timeout: 15000 });
    await L.p.setInputFiles("#pick", path.join(ZIPS, "tops.zip"));
    await L.p.waitForFunction(() => /Here’s what Send does|wasn’t used/.test(document.querySelector("#out").textContent), null, { timeout: 15000 });
    const t = await text(L.p, "#out");
    ok("…the drop page reads a zip with tops as before: its plan says nothing of tops", /Here’s what Send does/.test(t) && !/Tops' sizes|tops can't be read/.test(t), t.slice(0, 160));
    ok("No page errors", !L.errs.length, L.errs.join(" | "));
    await browser.close(); server.close(); console.log(`\n${pass} passed, ${fail} failed`); process.exit(fail ? 1 : 0);
  }

  // ---------------- OLDPAGES: the pages on GitHub today on the new database, every switch on ----------------
  // (the SQL pasted before the zip is uploaded, or a computer still showing yesterday's page)
  if (OLDPAGES && /data-lumexport/.test(fs.readFileSync(path.join(REPO, "inventory.html"), "utf8"))) {
    console.log("SKIP  The pages from before lumber pulls on the new database: the pages on GitHub know lumber since 15 Dec (last shown 14 Dec 2026)"); await browser.close(); server.close(); process.exit(0); }
  if (OLDPAGES) {
    for (const k of ["inventory", "drop", "purchasing"]) await sw(k, true);
    const [{ id: maple }] = await q("select id from inv_items where list_key = 'lumber' and species = 'Maple' and stock = '6/4'");
    const L = await session(browser, users.luke), p = L.p;
    await p.goto(base + "inventory.html"); await p.waitForSelector("text=Deliveries in", { timeout: 15000 }); await settle(p, 900);
    await p.click("details[data-fold=deliv] > summary"); await settle(p, 300);
    await p.selectOption("#rk", maple); await p.fill("#rs", "Zz Old Page"); await p.fill("#rb", "120");
    await p.click("[data-addslip]"); await settle(p, 1200);
    const r = (await viewAs("luke", "v_lumber_receipts", b => b.eq("supplier", "Zz Old Page")))[0] || {};
    const fl = await viewAs("luke", "v_lumber_flags", b => b.eq("kind", "no_range"));
    ok("Today's Inventory page on the new database: a lumber slip still goes in the old way, with no range, and the office is flagged to give it one",
       Number(r.board_feet) === 120 && !r.range_key && fl.some(f => /120 bd ft/.test(f.text)), JSON.stringify(r));
    await p.goto(base + "purchasing.html#buy"); await p.waitForSelector("text=Needs buying", { timeout: 15000 }); await settle(p, 900);
    ok("…today's Purchasing page loads on Buy as before", /Needs buying/.test(await text(p)) && !/what the loads you get are worth/.test(await text(p)));
    await p.goto(base + "office.html"); await p.waitForSelector("h1:has-text('Operations')", { timeout: 15000 }); await settle(p, 1200);
    ok("…today's office loads Operations as before", /Needs you/i.test(await text(p)));
    await p.goto(base + "drop.html"); await p.waitForSelector("#dropArea:not([hidden])", { timeout: 15000 });
    await p.setInputFiles("#pick", path.join(ZIPS, "tops.zip"));
    await p.waitForFunction(() => /Here’s what Send does|wasn’t used/.test(document.querySelector("#out").textContent), null, { timeout: 15000 });
    await p.click("#send");
    await p.waitForFunction(() => /parked for the save|wasn’t used/.test((document.querySelector("#result") || document.querySelector("#out")).textContent), null, { timeout: 40000 });
    const n = Number((await q(`select count(*) n from sheet_tops t join sheets s on s.id = t.sheet_id join work_orders w on w.id = s.work_order_id join jobs j on j.id = w.job_id where j.project_id = 'PROJ-00502'`))[0].n);
    ok("…today's drop page loads the floor from a zip with tops, and keeps none (it doesn't know them)", /parked for the save/.test(await text(p, "#out")) && n === 0, (await text(p, "#out")).slice(-200));
    ok("No page errors", !L.errs.length, L.errs.join(" | "));
    await browser.close(); server.close(); console.log(`\n${pass} passed, ${fail} failed`); process.exit(fail ? 1 : 0);
  }

  // ---------------- the seed, and the switches ----------------
  const [{ m: month }] = await q("select inv_current_month()::text as m");
  const [{ id: maple, name: mapleName }] = await q("select id, name from inv_items where list_key = 'lumber' and species = 'Maple' and stock = '6/4'");
  const SWITCH_AT = `${month.slice(0, 8)}01 08:00:00-04`;           // the pulls began on the 1st of the open month
  for (const k of ["inventory", "drop", "purchasing"]) await sw(k, true, k === "inventory" ? SWITCH_AT : null);
  const day = (n) => `${month.slice(0, 8)}${String(n).padStart(2, "0")}`;
  // a job uploaded after the switch, three sheets: pulled, not pulled, Milling counted with no pull; and an older job
  const job = async (pid, created) => (await q(`insert into jobs (monday_item_id, project_id, name, is_active, phase, delivery_date, handed_off)
      values ($1, $2, 'Lumber office test', true, 'In Production', $3::date + 40, true) returning id`, [-880000 - Number(pid.slice(-3)), pid, month]))[0].id;
  const jNew = await job("PROJ-08401", null), jOld = await job("PROJ-08402", null);
  const wo = async (j, at) => (await q(`insert into work_orders (job_id, created_at) values ($1, $2::timestamptz) returning id`, [j, at]))[0].id;
  const woNew = await wo(jNew, `${day(10)} 09:00:00-04`), woOld = await wo(jOld, `${month.slice(0, 5)}${String(Number(month.slice(5, 7)) - 1).padStart(2, "0")}-25 09:00:00-04`);
  const sheet = async (w, n, qty, done) => { const [{ id }] = await q(`insert into sheets (work_order_id, sheet_number, qty, item_code, species, shape, width, length, thickness)
      values ($1, $2::int, $3::int, 'LO-' || $2::text, 'Maple', 'Rectangle', '30"', '60"', '1.25"') returning id`, [w, n, qty]);
    await q("insert into sheet_progress (sheet_id, department, qty_required, qty_done) values ($1, 'milling', $2, $3)", [id, qty, done]); return id; };
  await sheet(woNew, 1, 2, 0); await sheet(woNew, 2, 1, 0); await sheet(woNew, 3, 2, 1); await sheet(woOld, 1, 1, 0);
  // a name to pull under, one pull for PROJ-08401 sheet 1 (made through the page's own function, dated the 15th), and a line not used
  const puller = (await rpcAs("luke", "lumber_puller_save", { p_id: null, p_name: "Zz Office Test", p_active: true })).id;
  const list1 = "0a0a0a0a-0000-4000-8000-000000000001", list2 = "0a0a0a0a-0000-4000-8000-000000000002";
  await rpcAs("luke", "lumber_pull_save", { p_list_id: list1, p: { puller_id: puller, sheets: [{ job_id: jNew, sheet_number: 1 }], plan_bf: 12.5, one_size_bf: 14, allowance: 0.15,
    lines: [{ client_id: "0a0a0a0a-0000-4000-8000-0000000000a1", line_no: 1, kind: "pull", source: "bundle", item_id: maple, range_key: "9/10'", board_ft: 10,
              width_in: 40, suggested_width_in: 38, cut: [{ start: 62, n: 1 }], leftover_in: 54, end_action: "scrap" }] } });
  await q(`update lumber_pulls set pulled_at = $2::timestamptz where list_id = $1`, [list1, `${day(15)} 10:00:00-04`]);
  await rpcAs("luke", "lumber_pull_save", { p_list_id: list2, p: { puller_id: puller, sheets: [{ job_id: jNew, sheet_number: 2 }],
    lines: [{ client_id: "0a0a0a0a-0000-4000-8000-0000000000a2", line_no: 1, kind: "skip", source: "bundle", item_id: maple, range_key: "8'", board_ft: 8, reason: "out" }] } });

  // ================= Inventory =================
  const L = await session(browser, users.luke), p = L.p;
  const openInv = async () => { await p.goto(base + "inventory.html"); await p.waitForSelector("#tabs:not([hidden])", { timeout: 15000 }); await settle(p, 500);
    if (await p.$("[data-tab=month]")) await p.click("[data-tab=month]"); else if (await p.$("[data-go=month]")) await p.click("[data-go=month]");    // the page remembers its tab
    await p.waitForSelector("text=Deliveries in", { timeout: 15000 }); await settle(p, 500); };
  const fold = async (k) => { if (!(await p.$eval(`details[data-fold=${k}]`, d => d.open))) { await p.click(`details[data-fold=${k}] > summary`); await settle(p, 300); } };
  await openInv(); await fold("deliv");
  const opts = await p.$$eval("#rr option", os => os.map(o => o.textContent));
  ok("Inventory, switch on: the lumber slip asks for its bundle range (bundles and single lengths, 6' to 16')",
     opts.includes("9/10' bundle") && opts.includes("8' only") && opts.includes("11/12' bundle") && opts.includes("6/7' bundle") && opts.includes("15/16' bundle")
     && !opts.some(o => /4\/5'|17'|8\/9'|10\/11'/.test(o)), opts.join(", "));
  await p.selectOption("#rk", maple); await p.fill("#rs", "Zz Test Supplier"); await p.fill("#rb", "500");
  await p.click("[data-addslip]"); await settle(p, 900);
  ok("…a lumber slip with no range is refused with the database's words, and nothing is added", /Choose the bundle range/.test(await text(p))
     && Number((await q("select count(*) n from inv_receipts where supplier = 'Zz Test Supplier'"))[0].n) === 0);
  await fold("deliv");
  await p.selectOption("#rk", maple); await p.fill("#rs", "Zz Test Supplier"); await p.fill("#rb", "500"); await p.selectOption("#rr", "11/12'");
  await p.click("[data-addslip]"); await settle(p, 1200); await fold("deliv");
  const rec1 = (await viewAs("luke", "v_lumber_receipts", b => b.eq("supplier", "Zz Test Supplier")))[0] || {};
  const sel1 = rec1.receipt_id ? await p.$eval(`[data-lrange="${rec1.receipt_id}"]`, s => s.value).catch(() => null) : null;
  ok("…with its range it goes in through add_lumber_receipt: the slip shows 11/12', and on hand has it on that bundle",
     rec1.range_key === "11/12'" && Number(rec1.board_feet) === 500 && sel1 === "11/12'", JSON.stringify({ rec1, sel1 }));
  const oh = (await viewAs("luke", "v_lumber_on_hand", b => b.eq("item_id", maple).eq("range_key", "11/12'")))[0] || {};
  ok("…on hand: Maple 6/4 11/12' shows the 500 bd ft received", Number(oh.received_bf) === 500, JSON.stringify(oh));
  // a slip entered the old way (before the switch): no range
  const old = await rpcAs("luke", "add_inventory_receipt", { p_kind: "lumber", p_date: day(20), p_supplier: "Zz Old Way", p_item: maple, p_board_feet: 300, p_sheets: null, p_note: null, p_client_id: "0a0a0a0a-0000-4000-8000-0000000000b1" });
  await openInv(); await fold("deliv");
  const t1 = await text(p, "details[data-fold=deliv]");
  ok("…a slip with no range shows No bundle range, flagged, and the fold's line counts it", /Give it its range/.test(t1) && /1 without a bundle range/.test(t1)
     && (await p.$eval(`[data-lrange="${old.id}"]`, s => s.value)) === "", t1.slice(0, 200));
  await p.selectOption(`[data-lrange="${old.id}"]`, "9/10'"); await settle(p, 1200); await fold("deliv");
  const rr = (await viewAs("luke", "v_lumber_receipts", b => b.eq("receipt_id", old.id)))[0] || {};
  await shot(p, "1-inventory-deliveries", "details[data-fold=deliv]");
  ok("…choosing its range saves it (lumber_receipt_range_save) and the flag goes", rr.range_key === "9/10'" && !/without a bundle range/.test(await text(p, "details[data-fold=deliv]")));

  // month-end from the pulls
  await fold("roll");
  const roll = await text(p, "details[data-fold=roll]"); await shot(p, "2-inventory-rollover", "details[data-fold=roll]");
  const row = async (pid, n) => p.$$eval("details[data-fold=roll] .ro", (rs, k) => (rs.find(r => r.innerText.includes(k[0]) && r.innerText.includes(`Sheet ${k[1]} ·`)) || {}).innerText || "", [pid, n]);
  const [r1, r2, r3, r4] = [await row("PROJ-08401", 1), await row("PROJ-08401", 2), await row("PROJ-08401", 3), await row("PROJ-08402", 1)];
  ok("…month-end: a sheet uploaded since the switch whose lumber was pulled counts this month (no tick)", /Lumber pulled [A-Z][a-z]{2} 15\b/.test(r1) && /counts this month/.test(r1) && !/Not pulled/.test(r1), r1.replace(/\s+/g, " ").slice(-90));
  ok("…one with no pull rolls over by itself", /No lumber pulled yet\. It rolls over by itself/.test(r2) && !/Not pulled/.test(r2), r2.replace(/\s+/g, " ").slice(-90));
  ok("…one Milling counted with no pull is flagged and counts", /No pull recorded/.test(r3) && /counts this month/.test(r3), r3.replace(/\s+/g, " ").slice(-90));
  ok("…an older sheet keeps the Not pulled tick, and the step asks for the older sheets only", /Not pulled/.test(r4) && /Tick the older sheets/.test(roll) && /went in after the lumber pulls began/.test(roll)
     && !!(await p.$("[data-rodone='1']")), roll.slice(0, 200));
  // with only sheets by the pulls, nothing to tick (the database's own rule in inv_close_month_now())
  const pool = await viewAs("luke", "v_inv_pool");
  const tickJobs = [...new Set(pool.filter(x => x.rolled_by !== "pulls").map(x => x.job_id))];
  await q("update jobs set is_test = true where id = any($1::uuid[])", [tickJobs]);
  await openInv(); await fold("roll");
  const roll2 = await text(p, "details[data-fold=roll]"), close = await text(p, ".closebar");
  ok("…with every sheet going by the pulls: the step is done, nothing to tick, and Close no longer waits on the roll-over",
     /From the lumber page's pulls: nothing to tick/.test(roll2) && /Nothing to tick/.test(roll2) && !(await p.$("[data-rodone='1']")) && !/the roll-over/.test(close), close.slice(0, 160));
  await q("update jobs set is_test = false where id = any($1::uuid[])", [tickJobs]);

  // ================= the office =================
  await p.goto(base + "office.html"); await p.waitForSelector("h1:has-text('Operations')", { timeout: 15000 }); await settle(p, 1500);
  const ops = await text(p, "#need-lumber").catch(() => ""); await shot(p, "4-office-operations-lumber", "#need-lumber");
  ok("Office, switch on: Operations has a Lumber section with the floor's flags (out of those boards; Milling counted with no pull)",
     /out of Maple 6\/4 8'/.test(ops) && /PROJ-08401 LO-3 \(sheet 3\): Milling has counted it, but no lumber pull is recorded/.test(ops), ops.slice(0, 240));
  ok("…each says where to go: Open Inventory for the sheet, Open Lumber for the pull", !!(await p.$("#need-lumber [data-section=inventory]")) && !!(await p.$("#need-lumber [data-section=lumber]")));
  ok("…the reorder flag isn't here (it's Purchasing's)", !/Reorder long stock/.test(ops));
  await settle(p, 300);
  const menu = await p.$$eval(".menu .mitem, .menu a", es => es.map(e => e.querySelector("span").textContent.trim()));      /* 30 Dec: a page's name, without its orange number */
  ok("…the menu lists Lumber for a manager, after Inventory", menu.indexOf("Lumber") > menu.indexOf("Inventory") && menu.indexOf("Inventory") >= 0, menu.join(" · "));
  await p.click(".menu [data-section=lumber]"); await settle(p, 400);
  const fr = await p.waitForSelector("#secs iframe[src^='lumber.html']", { timeout: 10000 }).catch(() => null);
  const frame = fr && await fr.contentFrame();
  if (frame) await frame.waitForSelector(".foot", { timeout: 15000 }).catch(() => null);
  const inner = frame ? await frame.evaluate(() => ({ h1: getComputedStyle(document.querySelector("header.top h1")).display, foot: (document.querySelector(".foot") || {}).innerText || "",
    office: !!document.querySelector(".foot a[href='office.html']"), out: !!document.querySelector(".foot [data-act=signout]"), fb: getComputedStyle(document.querySelector("#fbMount")).display })) : null;
  ok("…Lumber opens lumber.html inside the office: its name shows, its own Feedback is hidden, no way out to the office or Sign out from inside",
     inner && inner.h1 !== "none" && inner.fb === "none" && /lumber\.html 2026-12-\d\d/.test(inner.foot) && !inner.office && !inner.out, JSON.stringify(inner));
  ok("…the office's address says #lumber, so a link or a reload opens it again", (await p.evaluate(() => location.hash)) === "#lumber");

  // ================= Purchasing: the buying estimate =================
  // Purchasing's own buys, made up here (no real price is ever in a kit file): 6/4 maple random at $3.10 then $3.20, and a sorted 11-12' bundle at $4.00
  const [{ id: file }] = await q("insert into purchase_files (client_id, file_name, dropped_by_name) values (gen_random_uuid(), 'zz test.csv', 'test') returning id");
  const [{ id: pItem }] = await q(`insert into purchase_items (name, category_key, unit, quarters, inv_item_id, changed_by_name) values ('Zz 6/4 Maple', 'lumber', 'bd ft', 6, $1, 'test') returning id`, [maple]);
  const today = (await q("select local_today()::text as d"))[0].d, ago = (n) => (q(`select ($1::date - $2::int)::text as d`, [today, n]));
  const buys = [[await ago(200), "1", 1000, 3100, "6/4 Hard Maple 1000 BF"], [await ago(20), "2", 2000, 6400, "6/4 hard maple, random lengths"], [await ago(10), "3", 800, 3200, "6/4 maple (11-12' lengths)"]];
  for (const [d, k, bf, amt, desc] of buys) await q(`insert into purchase_buys (file_id, supplier_name, doc_number, line_key, bought_on, description, item_id, qty, amount)
      values ($1, 'Zz Lumber Co', 'ZZ-9', $2, $3::date, $4, $5, $6, $7)`, [file, k, d[0].d, desc, pItem, bf, amt]);
  const lb = await rpcAs("luke", "lumber_buying");
  const gm = (lb.groups || []).find(g => g.species === "Maple" && g.grp === '1.18–1.25"') || {};
  ok("lumber_buying(): Maple 6/4 has its 3,800 bd ft bought and the latest random-length price ($3.20, not the sorted bundle's $4.00)",
     Number(gm.bought_bf) === 3800 && Number((gm.price || {}).price) === 3.2, JSON.stringify({ b: gm.bought_bf, price: gm.price }));
  const C = core("purchasing.html", "/* ---- the lumber buying estimate", "/* ---- end core ---- */");
  const want = C.estCard(gm, null, lb.rules, lb.bought_days);
  await p.goto(base + "purchasing.html#buy"); await p.waitForSelector("text=Needs buying", { timeout: 15000 }); await settle(p, 900);
  ok("Purchasing, switch on: Buy has the estimate, folded, marked Estimate", /Lumber: what the loads you get are worth Estimate/.test(await text(p, "details[data-keep=lumberest] > summary")));
  await p.click("details[data-keep=lumberest] > summary"); await settle(p, 300);
  const K = C.estKey(gm), card = async () => text(p, `[data-est='${K}']`);
  let ct = await card();
  ok("…the Maple 6/4 card: bought in the last 12 months, the latest random-length price paid, and the same factor as estCard()",
     /3,800 bd ft bought in the last 12 months/.test(ct) && /Latest random-length price paid: \$3\.20, Zz Lumber Co/.test(ct) && ct.includes(`about ${want.factor.toFixed(2)} times its own board feet`),
     `want ${want.factor.toFixed(3)}; ${ct.slice(0, 260)}`);
  ok("…by area, maple 6/4 one size per board reads about 1.39 on the placeholder load at the 13% allowance (1.41 at 15%; the review's own model: about 1.4)", Math.abs(want.factor - 1.39) < 0.02, want.factor.toFixed(3));
  const be12 = want.pay.find(x => x.id === "11/12'").ratio * 3.2;
  ok("…the sorted bundles' break-evens are shown at the usual price", ct.includes(`$${be12.toFixed(2)}`) || ct.includes(`$${be12.toFixed(3)}`), be12.toFixed(3));
  await p.selectOption(`[data-estqr='${K}']`, "11/12'"); await settle(p, 300);
  await p.fill(`[data-estqp='${K}']`, "3.40"); await p.press(`[data-estqp='${K}']`, "Tab"); await settle(p, 400);
  const verdict = C.estVerdict(3.4, be12), words = { win: "Likely a win", not: "Likely not a win", close: "Too close to call" }[verdict];
  ct = await card();
  ok(`…a quote of $3.40 for 11/12' is judged (${words})`, ct.includes(words), ct.match(/(Likely[^.]*|Too close[^.]*)\./) ? ct.match(/(Likely[^.]*|Too close[^.]*)\./)[0] : "no verdict");
  await p.fill(`[data-estmix='${K}|2']`, "45"); await p.press(`[data-estmix='${K}|2']`, "Tab"); await settle(p, 400);
  const edited = C.estCard(gm, JSON.parse(await p.evaluate(() => { for (const k of Object.keys(localStorage)) if (/sfpu_est/.test(k)) return localStorage.getItem(k); return "{}"; }))[C.estKey(gm)], lb.rules, lb.bought_days);
  await p.reload(); await p.waitForSelector("text=Needs buying"); await settle(p, 900);
  if (!(await p.$eval("details[data-keep=lumberest]", d => d.open))) { await p.click("details[data-keep=lumberest] > summary"); await settle(p, 300); }
  ct = await card();
  ok("…a changed load is kept on this computer (after a reload), shown as typed, says so, and the numbers follow it", /Your own numbers, on this computer/.test(ct) && /These add up to 120%/.test(ct) && ct.includes(`about ${edited.factor.toFixed(2)} times`)
     && (await p.$eval(`[data-estmix='${K}|2']`, e => e.value)) === "45", edited.factor.toFixed(3));
  await p.click(`[data-estreset='${K}']`); await settle(p, 400);
  await shot(p, "3-purchasing-estimate-maple", `[data-est='${K}']`);
  ok("…Back to the usual puts the load back", (await card()).includes(`about ${want.factor.toFixed(2)} times`) && !/Your own numbers/.test(await card()));
  // the reorder flag: a 13'+ minimum above what's on hand
  await rpcAs("luke", "lumber_minimum_save", { p_item: maple, p_board_feet: 99999 });
  await p.reload(); await p.waitForSelector("text=Needs buying"); await settle(p, 900);
  ok("…the reorder flag: 13'+ at or below its minimum shows at the top of Buy", /Reorder long stock/.test(await text(p, "#reorder").catch(() => "")) && /Maple 6\/4: 13'\+ is down to/.test(await text(p, "#reorder").catch(() => "")));
  let refused = false; try { await rpcAs("mike", "lumber_buying"); } catch (e) { refused = /manager/i.test(e.message); }
  ok("…a supervisor can't read the estimate (lumber_buying() refuses)", refused);

  // ================= the drop page: each top's sizes =================
  const outText = () => text(p, "#out");
  await p.goto(base + "drop.html"); await p.waitForSelector("#dropArea:not([hidden])", { timeout: 15000 });
  const dropZip = async (name) => { await p.setInputFiles("#pick", path.join(ZIPS, name));
    await p.waitForFunction(() => /Here’s what Send does|wasn’t used/.test(document.querySelector("#out").textContent), null, { timeout: 15000 }); return outText(); };
  const send = async () => { await p.click("#send");
    await p.waitForFunction(() => /parked for the save|wasn’t used/.test((document.querySelector("#result") || document.querySelector("#out")).textContent), null, { timeout: 40000 }); return outText(); };
  let dt = await dropZip("tops.zip");
  ok("Drop page, switch on: the plan says the tops ride along, and names the sheet whose list can't be read (and why)",
     /Tops' sizes ride along for the lumber page: 1 top on 1 sheet\./.test(dt) && /Sheet 2's tops can't be read \(top 1's width should be inches, over 0 and up to 120\), so it uses its own sizes/.test(dt), dt.slice(0, 400));
  dt = await send();
  const topsRows = await q(`select s.sheet_number, t.species, t.width_in, t.length_in, t.thickness_in, t.qty from sheet_tops t join sheets s on s.id = t.sheet_id
      join work_orders w on w.id = s.work_order_id join jobs j on j.id = w.job_id where j.project_id = 'PROJ-00502' and w.is_current order by 1`);
  ok("…Send saves sheet 1's tops through set_sheet_tops() and says so; sheet 2 has none and the zip still went", /Tops' sizes saved for the lumber page on 1 sheet\./.test(dt) && /parked for the save/.test(dt)
     && topsRows.length === 1 && topsRows[0].sheet_number === 1 && Number(topsRows[0].width_in) === 30 && Number(topsRows[0].length_in) === 60 && topsRows[0].qty === 4, JSON.stringify(topsRows));
  const [{ s1, s2 }] = await q(`select (select s.id from sheets s join work_orders w on w.id = s.work_order_id join jobs j on j.id = w.job_id where j.project_id = 'PROJ-00502' and w.is_current and s.sheet_number = 1) s1,
      (select s.id from sheets s join work_orders w on w.id = s.work_order_id join jobs j on j.id = w.job_id where j.project_id = 'PROJ-00502' and w.is_current and s.sheet_number = 2) s2`);
  const [{ a, b }] = await q("select lumber_tops_for($1) -> 0 ->> 'from' a, lumber_tops_for($2) -> 0 ->> 'from' b", [s1, s2]);
  ok("…the lumber page plans sheet 1 from the zip's tops and sheet 2 from its own sizes", a === "zip" && b === "sizes", `${a} / ${b}`);
  dt = await dropZip("tops.zip"); dt = await send();
  ok("…dropped again: the floor isn't loaded again and the tops were saved before", /wasn’t loaded again/.test(dt) && /The tops' sizes were saved before\./.test(dt), dt.slice(-300));

  // ================= Inventory's Results: a count's gap from on hand, and the export =================
  await rpcAs("luke", "set_lumber_line", { p_item: maple, p_length: 114, p_bundles: [10], p_width: 42 });     // the month's count, as Inventory's lumber count sends it
  await rpcAs("luke", "set_lumber_done", { p_done: true });
  const gaps = await viewAs("luke", "v_lumber_count_gaps", b => b.eq("as_of", month));
  const gm9 = gaps.find(g => g.name === mapleName && g.range_key === "9/10'") || {};
  await openInv(); await p.click("[data-tab=results]"); await settle(p, 600);
  if (await p.$("#xm")) { await p.selectOption("#xm", month); await settle(p, 500); }
  const gt = await text(p).catch(() => ""); if (SHOTS) { await p.setViewportSize({ width: 1366, height: 2400 }); await shot(p, "5-inventory-results"); await p.setViewportSize({ width: 1366, height: 900 }); }
  const gapCell = async () => p.$$eval("table", (ts, k) => { for (const t of ts) for (const r of t.querySelectorAll("tr")) { const c = [...r.cells].map(x => x.innerText.trim());
      if (c[0] === k[0] && c[1] === k[1]) return c; } return null; }, [mapleName, "9/10'"]);
  const cells = await gapCell();
  const fmt = (n) => Math.round(Number(n)).toLocaleString("en-US");
  ok("Inventory Results: a lumber count marked done shows its gap from on hand, by bundle range, as v_lumber_count_gaps has it",
     /Lumber count against on hand/i.test(gt) && gaps.length > 0 && cells && cells[2] === fmt(gm9.on_hand_said) && cells[3] === fmt(gm9.counted)
     && cells[4].replace(/[+−]/, "") === (Math.abs(Number(gm9.gap)) < 0.5 ? "0" : fmt(Math.abs(Number(gm9.gap)))), JSON.stringify({ cells, gm9 }));
  const [dl] = await Promise.all([p.waitForEvent("download", { timeout: 15000 }).catch(() => null), p.click("[data-lumexport]")]);
  const csv = dl ? fs.readFileSync(await dl.path(), "utf8") : "", rows = readCsv(csv.replace(/^﻿/, "")).filter(r => r.length > 1);
  const exp = await viewAs("luke", "v_lumber_export", b => b.gte("date", day(1)).lte("date", month));
  ok("…Export lumber pulls downloads the month's lines from v_lumber_export, one row each, with the head the tab lists",
     dl && dl.suggestedFilename() === `lumber-pulls-${month.slice(0, 7)}.csv` && rows[0][0] === "Date" && rows[0].includes("Width suggested (in)") && rows.length - 1 === exp.length && exp.length >= 1,
     `${dl && dl.suggestedFilename()} ${rows.length - 1} rows, view ${exp.length}`);
  const pr = rows.find(r => r[4] === "pulled") || [];
  ok("…the pull's row: who, wood, bundle, the cut, the widths suggested and pulled, board feet", pr[2] === "Zz Office Test" && pr[6] === mapleName && pr[7] === "9/10'"
     && pr[10] === '62"' && pr[13] === "38" && pr[14] === "40", pr.join(" | "));

  // ================= every switch off: each page as before =================
  for (const k of ["inventory", "drop", "purchasing"]) await sw(k, false);
  await openInv(); await fold("deliv");
  ok("Switch off, Inventory: no bundle range on the form or the slips", !(await p.$("#rr")) && !(await p.$("[data-lrange]")));
  await fold("roll");
  const offRow = await row("PROJ-08401", 2);
  ok("…the sheets go back to the Not pulled tick", /Not pulled/.test(offRow), offRow.replace(/\s+/g, " ").slice(-60));
  await p.click("[data-tab=results]"); await settle(p, 500);
  ok("…Results: no gaps table and no lumber export", !/Lumber count against on hand/i.test(await text(p)) && !(await p.$("[data-lumexport]")));
  await p.goto(base + "purchasing.html#buy"); await p.waitForSelector("text=Needs buying"); await settle(p, 900);
  ok("Switch off, Purchasing: no estimate, no reorder flag", !/what the loads you get are worth|Reorder long stock/.test(await text(p)));
  await p.goto(base + "office.html#lumber"); await p.waitForSelector("h1:has-text('Operations')", { timeout: 15000 }); await settle(p, 1500);
  await settle(p, 300);
  ok("Switch off, the office: an old #lumber link opens Operations; no Lumber in the menu, no Lumber section", !/\bLumber\b/.test(await text(p, ".menu")) && !(await p.$("#need-lumber")) && !(await p.$("#secs iframe[src^='lumber.html']:not([hidden])")));
  await p.goto(base + "drop.html"); await p.waitForSelector("#dropArea:not([hidden])", { timeout: 15000 });
  dt = await dropZip("tops.zip");
  ok("Switch off, the drop page: its plan says nothing of tops", !/Tops' sizes|tops can't be read/.test(dt));
  ok("No page errors", !L.errs.length, L.errs.join(" | "));
  await browser.close(); server.close();
  console.log(`\n${pass} passed, ${fail} failed`); process.exit(fail ? 1 : 0);
})().catch(e => { console.log("FAIL  the test itself stopped: " + (e && e.stack || e)); process.exit(1); });
