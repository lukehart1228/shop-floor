// 25 Dec: the holidays on the tablets (index.html 2026-12-25.1, sf-holidays.js, celebrations() in holidays.sql): the confetti, the table and
// the truck wear the day's holiday, never over the count or the buttons; the everyday ones on a database without holidays.sql, on an
// ordinary day, past the holiday's last day and without the shared file; none at all while they're switched off; the tablet asks every
// five minutes, never waits for the answer, and keeps it for when there's no signal. Seeded test database; this file loads sql/holidays.sql.
//   PLAYWRIGHT_BROWSERS_PATH=/opt/pw-browsers TZ=America/Indiana/Indianapolis OUT=/tmp/allpages node test_holidays_page.js      (BREAK=<name>: shows a line fail)
const fs = require("fs"), http = require("http"), path = require("path"), crypto = require("crypto");
const { chromium } = require("/home/claude/.npm-global/lib/node_modules/playwright");
const { makeClient, users, admin } = require("./pgsupa");
const OUT = process.env.OUT || "/home/claude/sf/out", REPO = "/home/claude/sf/repo", BREAK = process.env.BREAK || "";
let pass = 0, fail = 0;
const ok = (n, c, x = "") => { c ? pass++ : fail++; console.log(`${c ? "PASS" : "FAIL"}  ${n}${x ? "  — " + x : ""}`); };
const sleep = (ms) => new Promise(r => setTimeout(r, ms));
const q = async (s, a = []) => (await admin.query(s, a)).rows;
const one = async (s, a) => (await q(s, a))[0] || {};
const until = async (fn, ms = 10000) => { const t0 = Date.now(); let v; while (Date.now() - t0 < ms) { try { v = await fn(); } catch (e) { v = null; } if (v) return v; await sleep(60); } return v; };
const BREAKS = {
  "off-ignored": [/if \(!partyOn\(\)\) return;/, ""],
  "past-its-day": [/String\(cel\.until\) >= todayISO\(\)/, "true"],
  "asks-all-the-time": [/if \(Date\.now\(\) - celAt < 300000\) return;/, ""],
  "waits-for-it": [/    loadCelebrations\(\);\n/g, "    await loadCelebrations();\n"],
  "forgets": [/let cel = store\.get\("celebrations"\)/, "let cel = null"],
};
function edit(html, extra) {
  const b = [...(BREAKS[BREAK] || []), ...(extra || [])];
  for (let i = 0; i < b.length; i += 2) { if (!b[i].test(html)) throw new Error("nothing to change for " + b[i]); html = html.replace(b[i], () => b[i + 1]); }
  return html;
}
let noArt = false, served = null;       // the tablet page as this session gets it
const FAKE = (user) => `window.supabase = { createClient: () => {
  const call = (m) => window.__sb(m);
  const builder = (t) => { const calls = []; const p = new Proxy({}, { get(_, k) {
      if (k === "then") return (res, rej) => call({ kind: "from", t, calls }).then(res, rej);
      if (typeof k === "symbol") return undefined;
      return (...a) => { calls.push([k, a]); return p; }; } }); return p; };
  const b64 = async (blob) => { const u = new Uint8Array(await blob.arrayBuffer()); let s = ""; for (let i = 0; i < u.length; i += 8192) s += String.fromCharCode.apply(null, u.subarray(i, i + 8192)); return btoa(s); };
  return { auth: { getSession: async () => ({ data: { session: { user: ${JSON.stringify(user)} } } }), signOut: async () => ({}), onAuthStateChange: () => ({ data: { subscription: { unsubscribe() {} } } }) },
    from: (t) => { (window.__from = window.__from || []).push(t); return builder(t); }, rpc: (fn, args) => { (window.__sent = window.__sent || []).push({ fn, args, at: performance.now() }); return call({ kind: "rpc", fn, args }); },
    storage: { from: (b) => ({ upload: async (p, body, o) => call({ kind: "up", b, p, b64: await b64(body), type: (o && o.contentType) || body.type }),
      download: async () => ({ data: null, error: { message: "Object not found", statusCode: "404" } }), createSignedUrl: async () => ({ data: null, error: { message: "not in this test" } }), remove: async () => ({ data: [], error: null }) }) } };
} };`;
const server = http.createServer((req, res) => {
  let p = decodeURIComponent(req.url.split("?")[0]).replace(/^\/shop-floor/, ""); if (p === "/" || p === "") p = "/index.html";
  const file = [path.join(OUT, p), path.join(REPO, p)].find(f => fs.existsSync(f) && fs.statSync(f).isFile());
  if (!file) { res.writeHead(404); return res.end(); }
  let body = fs.readFileSync(file);
  if (p === "/sf-holidays.js" && noArt) { res.writeHead(404); return res.end(); }
  if (p === "/index.html") body = Buffer.from((served || body.toString()).replace(/(supabase\.js") integrity="[^"]+"/, "$1"));
  res.writeHead(200, { "Content-Type": file.endsWith(".js") ? "application/javascript" : file.endsWith(".html") ? "text/html" : file.endsWith(".png") ? "image/png" : file.endsWith(".css") ? "text/css" : "application/octet-stream" }); res.end(body);
});
/* Every animation the page starts, kept with where it started from and what it moved. */
const WATCH = () => { window.__an = []; const o = Element.prototype.animate; if (!o) return;
  Element.prototype.animate = function (frames, opts) { const a = o.call(this, frames, opts), me = this;
    const what = (me.closest && me.closest(".mo-logo, .mo-truck, .mo-gone, .mo-pop, .mo-party, .ovl, .toast.undo") || me).className;
    const rec = { cls: String(me.getAttribute && me.getAttribute("class") || me.tagName), in: String(what && what.baseVal !== undefined ? me.tagName : what), tag: me.tagName, job: me.dataset && me.dataset.job, step: me.dataset && me.dataset.step, frames: JSON.stringify(frames), ms: opts.duration, pseudo: opts.pseudoElement || "", at: performance.now(), from: 0 };
    window.__an.push(rec); queueMicrotask(() => { rec.from = a.currentTime; }); return a; }; };
async function session(browser, user, opts = {}) {
  const client = makeClient(user), st = { offline: false, slow: 0, refuse: null };
  const ctx = await browser.newContext({ viewport: opts.viewport || { width: 1280, height: 800 }, hasTouch: true, serviceWorkers: "block", reducedMotion: opts.calm ? "reduce" : "no-preference" });
  if (opts.before) await ctx.addInitScript(opts.before);
  if (!opts.noWatch) await ctx.addInitScript(WATCH);
  await ctx.addInitScript(() => { window.sfShrinkPhoto = async () => { const c = document.createElement("canvas"); c.width = 64; c.height = 48; const g = c.getContext("2d"); g.fillStyle = "#A88B66"; g.fillRect(0, 0, 64, 48);
    return { blob: await new Promise(r => c.toBlob(r, "image/jpeg", 0.8)), width: 64, height: 48 }; }; });
  await ctx.exposeBinding("__sb", async (_, m) => {
    if (st.offline) return { data: null, error: { message: "Failed to fetch" } };
    if (m.kind === "rpc" && m.fn === "set_count") { if (st.slow) await sleep(st.slow); if (st.refuse) return { data: null, error: { message: st.refuse, code: "P0001" }, status: 400 }; }
    if (m.kind === "rpc") return JSON.parse(JSON.stringify(await client.rpc(m.fn, m.args || {})));
    if (m.kind === "up") return JSON.parse(JSON.stringify(await client.storage.from(m.b).upload(m.p, Buffer.from(m.b64, "base64"), { contentType: m.type })));
    let b = client.from(m.t); for (const [k, a] of m.calls) b = b[k](...a); const got = JSON.parse(JSON.stringify(await b)); if (st.slowRead && m.t === "v_floor_sheets") { st.reading = true; await sleep(st.slowRead); st.reading = false; } return got; });
  await ctx.route(/fonts\.(googleapis|gstatic)/, r => r.abort());
  await ctx.route(/cdn\.jsdelivr\.net|cdnjs|unpkg/, r => /supabase-js@/.test(r.request().url()) ? r.fulfill({ body: FAKE(user), contentType: "application/javascript", headers: { "Access-Control-Allow-Origin": "*" } }) : r.abort());
  const p = await ctx.newPage(), errs = []; p.on("pageerror", e => errs.push(e.message));
  p.on("filechooser", fc => fc.setFiles({ name: "shot.jpg", mimeType: "image/jpeg", buffer: Buffer.from("a photo") }));
  return { ctx, p, st, errs, client };
}
const app = (p) => p.evaluate(() => document.getElementById("app").innerText.replace(/\s+/g, " "));
const an = (p, re, key = "in") => p.evaluate(([s, f, k]) => window.__an.filter(a => new RegExp(s, f).test(a[k] + "|" + a.cls)), [re.source, re.flags, key]);
const clear = (p) => p.evaluate(() => { window.__an = []; window.__sent = []; });
const touch = async (p, sel, dx, dy, i = 0) => { let b = null; for (let k = 0; k < 5 && !b; k++) { const el = (await p.$$(sel))[i]; if (!el && k === 4) throw new Error("no " + sel); try { await el.scrollIntoViewIfNeeded(); b = await el.boundingBox(); } catch (e) { await sleep(40); } }      // a redraw can swap the button in between
  await p.touchscreen.tap(b.x + (dx === undefined ? b.width / 2 : dx < 0 ? b.width + dx : dx), b.y + (dy === undefined ? b.height / 2 : dy)); };
const tickShown = (p) => p.evaluate(() => { const t = document.querySelector(".cbar .complete .okmark"); return t ? getComputedStyle(t).visibility === "visible" && t.getClientRects().length > 0 : null; });
const n = async (p) => Number(await p.evaluate(() => document.querySelector(".counter .readout .n > span").textContent));

(async () => {
  await new Promise(r => server.listen(0, "127.0.0.1", r)); const base = `http://127.0.0.1:${server.address().port}/shop-floor`;
  const PAGE = fs.readFileSync(path.join(OUT, "index.html"), "utf8"); served = edit(PAGE);
  const browser = await chromium.launch();
  const ver = (PAGE.match(/const PAGE_VERSION = "([^"]+)"/) || [])[1];
  ok("index.html carries a version at or after 2026-12-25.1", ver >= "2026-12-25.1", ver);
  ok("Every setting is in one block near the top of the script", PAGE.indexOf("const MOTION = {") > 0 && PAGE.indexOf("const MOTION = {") - PAGE.indexOf("const PAGE_VERSION") < 1200 && (PAGE.match(/const MOTION\b/g) || []).length === 1);

  // ---- the floor: five Sanding jobs, sheets that need no stage before them ----
  const mk = async (i, sheets, dept = "sanding") => {
    const id = (await one(`insert into jobs (monday_item_id, project_id, name, is_active, phase, delivery_date, handed_off) values ($1, $2, $3, true, 'In Production', local_today() + $4::int, true) returning id`, [-890000 - i, `PROJ-0890${i}`, `Animation job ${i}`, i])).id;
    const wo = (await one("insert into work_orders (job_id, version, is_current) values ($1, 1, true) returning id", [id])).id, prog = [];
    for (let s = 0; s < sheets.length; s++) { const sh = (await one("insert into sheets (work_order_id, sheet_number, item_code, qty, spec_hash) values ($1, $2, $3, $4, $5) returning id", [wo, s + 1, `AN-${s + 1}`, sheets[s], `an${i}${s}`])).id;
      prog.push((await one("insert into sheet_progress (sheet_id, department, qty_required, qty_done) values ($1, $3, $2, 0) returning id", [sh, sheets[s], dept])).id); }
    return { id, prog };
  };
  const A = await mk(1, [6, 3]), B = await mk(2, [2]), C = await mk(3, [4]);
  const done = async (pid) => Number((await one("select qty_done d from sheet_progress where id = $1", [pid])).d);

  let k = await session(browser, users.mike), p = k.p;
  const list = async () => { await p.waitForSelector(".qhead, .head", { timeout: 15000 }); await sleep(900); const all = await p.$('[data-qmode="all"]'); if (all) { await all.click(); await sleep(300); } };
  const home = async () => { await p.goto(`${base}/index.html`); await list(); };
  const back = async () => { for (const b of ["job", "queue"]) if (await p.$(`[data-back="${b}"]`)) { await p.click(`[data-back="${b}"]`); await sleep(250); } };
  const open = async (j, s) => { await back(); await p.click(`.qrow[data-job="${j.id}"]`); await sleep(250); if (s) { await p.click(`button.sheet:has(.no:text-is("${s}"))`); await sleep(500); } };
  const SQL = [path.join(OUT, "sql/holidays.sql"), path.join(process.env.SQL || "/tmp/run_all_sql", "holidays.sql"), path.join(REPO, "sql/holidays.sql")].find(f => fs.existsSync(f));
  const party = () => p.evaluate(() => { const w = document.querySelector(".mo-party .win"); return { pop: !!document.querySelector(".mo-pop canvas"), big: !!document.querySelector(".mo-party"), win: w ? w.innerText.replace(/\s+/g, " ") : "", dec: !!(w && w.querySelector("[data-p=dec]")), table: !!(w && w.querySelector("svg [data-p=top]")), em: w && w.querySelector("em") ? w.querySelector("em").innerText : "" }; });
  const gone = () => until(async () => { const x = await party(); return !x.pop && !x.big; }, 6000);
  const asked = () => p.evaluate(() => window.__sent.filter(x => x.fn === "celebrations").length);
  let N = 30; const finish = async () => { const J = await mk(++N, [3, 2]); await home(); await open(J, 1); await touch(p, "[data-all]"); const a = await until(async () => { const x = await party(); return x.pop && x; }, 4000); await sleep(250); if (process.env.SHOT) await p.screenshot({ path: `${process.env.SHOT}-${N}-pop.png` }); await until(async () => (await done(J.prog[0])) === 3); await gone();
    await open(J, 2); await touch(p, "[data-all]"); const b = await until(async () => { const x = await party(); return x.win && x; }, 4000); await sleep(1300); if (process.env.SHOT) await p.screenshot({ path: `${process.env.SHOT}-${N}-job.png` });
    const free = await p.evaluate(() => { const w = document.querySelector(".mo-party .win"); if (!w) return null; const c = w.getBoundingClientRect(); return c.left >= 0 && c.right <= innerWidth && [".cbar", ".toast.undo"].every(s => { const e = document.querySelector(s); if (!e) return true; const b = e.getBoundingClientRect(); return c.bottom <= b.top || c.top >= b.bottom; }); });
    await until(async () => (await done(J.prog[1])) === 2); const ticks = await tickShown(p); await gone(); return { a: a || {}, b: b || {}, free, ticks }; };
  const day = async (d) => { await q(`do $x$ declare s text; begin s := pg_get_functiondef('celebrations_now(date)'::regprocedure); s := regexp_replace(s, 'coalesce\\(p_today, [^)]*\\)?\\)', 'coalesce(p_today, ' || ${d ? `quote_literal('${d}') || '::date)'` : `'local_today())'`}); execute s; end $x$`); };


  console.log("--- A database without holidays.sql");
  await q("drop function if exists celebrations()");      // the kit's newest database has it; the file puts it back below
  await home(); await sleep(600); let f = await finish();
  ok("The everyday confetti and table, and no error", f.a.pop && f.b.table && !f.b.dec && !f.b.em && /^Job done PROJ-0890/.test(f.b.win) && f.ticks === true && !k.errs.length, JSON.stringify([f, k.errs]));
  ok("…it asked once, and nothing about it went on the Couldn't send list", (await asked()) === 1 && !/Couldn't send/.test(await app(p)), String(await asked())); await k.ctx.close();

  console.log("--- With it");
  await q(fs.readFileSync(SQL, "utf8"));
  const bad = await q("select * from check_holidays() where result <> 'PASS'"); ok("holidays.sql is in, every line of its check PASS", !bad.length, JSON.stringify(bad));
  await day("2027-06-10"); k = await session(browser, users.mike); p = k.p; await home(); await sleep(700); f = await finish(); ok("An ordinary day: the everyday ones", f.a.pop && f.b.table && !f.b.dec && !f.b.em, JSON.stringify(f)); await k.ctx.close();
  const NAMES = { newyear: ["2026-12-31", "Happy New Year"], july: ["2027-07-04", "Happy Fourth of July"], halloween: ["2027-10-30", "Happy Halloween"], thanks: ["2027-11-25", "Happy Thanksgiving"] };
  for (const [h, [d, say]] of Object.entries(NAMES)) { await day(d); k = await session(browser, users.mike, h === "thanks" ? { viewport: { width: 390, height: 844 } } : {}); p = k.p; await home(); await sleep(700); f = await finish();
    ok(`${h}${h === "thanks" ? ", on a phone" : ""}: confetti on a sheet, the table dressed, "${say}", clear of the count and Undo`, f.a.pop && f.b.table && f.b.dec && f.b.em === say && f.free === true && f.ticks === true && !k.errs.length, JSON.stringify([f, k.errs])); if (h !== "thanks") await k.ctx.close(); }
  await k.ctx.close(); await day("2027-10-30"); k = await session(browser, users.mike); p = k.p; await home(); await sleep(700);
  const drew = await p.evaluate(() => { const H = window.SFHolidays, c = document.createElement("canvas"); return H.keys.map(h => { c.width = c.height = 60; const g = c.getContext("2d"); let n = 0; for (let i = 0; i < 6; i++) { g.clearRect(0, 0, 60, 60); g.save(); g.translate(30, 30); H.piece(g, h, i, 14); g.restore(); const d = g.getImageData(0, 0, 60, 60).data; let s = 0; for (let j = 3; j < d.length; j += 4) if (d[j] > 40) s++; if (s > 30) n++; } return n === 6 && /data-p="dec"/.test(H.table(h)) && H.truck(h).length > H.truck().length; }); });
  ok("All eight draw every piece, their table and their truck", drew.length === 8 && drew.every(Boolean), JSON.stringify(drew));
  // the next reopen has no signal: the tablet still knows; and past the last day it's over by itself
  const kept = await p.evaluate(() => Object.keys(localStorage).filter(x => /celebrations/.test(x)).map(x => localStorage.getItem(x)).join());
  ok("The tablet keeps the answer: on or off, which one, until when", /"holiday":"halloween"/.test(kept) && /"until":"2027-10-31"/.test(kept) && !/list/.test(kept), kept);
  await q("alter function celebrations() rename to celebrations_gone"); await q("create function celebrations() returns jsonb language plpgsql as $$ begin raise exception 'busy' using errcode = '57014'; end $$; grant execute on function celebrations() to authenticated");
  await home(); await sleep(700); f = await finish(); ok("The answer can't be had for a while: the one it kept", f.b.em === "Happy Halloween", JSON.stringify(f.b));
  await p.evaluate(() => { for (const x of Object.keys(localStorage)) if (/celebrations/.test(x)) localStorage.setItem(x, localStorage.getItem(x).replace("2027-10-31", "2026-01-01")); });
  await home(); await sleep(700); f = await finish(); ok("…and past its last day, the everyday ones", f.b.table && !f.b.em && !f.b.dec, JSON.stringify(f.b));
  await q("drop function celebrations()"); await q("alter function celebrations_gone() rename to celebrations"); await k.ctx.close();
  // the switches
  await q("update app_settings set value = '{\"all\": true, \"off\": [\"newyear\"]}' where key = 'celebrations'"); await day("2026-12-31"); k = await session(browser, users.mike); p = k.p; await home(); await sleep(700); f = await finish();
  ok("New Year's switched off: the everyday ones", f.a.pop && f.b.table && !f.b.em, JSON.stringify(f)); await k.ctx.close();
  await q("update app_settings set value = '{\"all\": false, \"off\": []}' where key = 'celebrations'"); k = await session(browser, users.mike); p = k.p; await home(); await sleep(700); f = await finish();
  ok("All of it switched off: no confetti, no table, and the check still draws", !f.a.pop && !f.b.win && f.ticks === true && !k.errs.length, JSON.stringify(f));
  await back(); await sleep(400); const asks = await asked(), looks = await p.evaluate(() => window.__from.filter(t => t === "v_flags").length); for (let i = 0; i < 4; i++) { await p.evaluate(() => document.dispatchEvent(new Event("visibilitychange"))); await sleep(350); }
  const again = await p.evaluate(() => window.__from.filter(t => t === "v_flags").length); ok("It asks when the app opens, then not again for five minutes, though the rest is read again", asks === 1 && (await asked()) === 1 && again > looks, `${asks} then ${await asked()}; flags ${looks} then ${again}`); await k.ctx.close();
  await q("update app_settings set value = '{\"all\": true, \"off\": []}' where key = 'celebrations'");
  // it never holds anything up, and the app does without the shared file
  await q("create or replace function celebrations() returns jsonb language plpgsql as $$ begin perform pg_sleep(4); return '{\"all\": true, \"holiday\": null, \"until\": null}'::jsonb; end $$"); const J = await mk(99, [1]); k = await session(browser, users.mike); p = k.p; let t0 = Date.now(); await p.goto(`${base}/index.html`); await p.waitForSelector(`.qrow[data-job="${J.id}"], .qhead`, { timeout: 15000 }); await p.waitForFunction(() => (window.__from || []).includes("v_routine_tasks"), null, { timeout: 15000 }); const took = Date.now() - t0;
  ok("Neither the list nor anything read after it waits for the answer", took < 3500, took + " ms"); await k.ctx.close();
  noArt = true; k = await session(browser, users.mike); p = k.p; await home(); await sleep(700); f = await finish(); ok("Without the shared file: confetti, and the words without the table", f.a.pop && /^Job done/.test(f.b.win) && !f.b.table && f.free && !k.errs.length, JSON.stringify([f, k.errs])); await k.ctx.close();
  await browser.close(); server.close(); await admin.end(); console.log(`\n${pass} passed, ${fail} failed`); process.exit(fail ? 1 : 0);
})().catch(e => { console.log("FAIL  stopped: " + e.message.split("\n").slice(0, 3).join(" ")); process.exit(1); });
