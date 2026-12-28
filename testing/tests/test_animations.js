// 23 Dec, on the new look's screens 26 Dec: the animations (index.html 2026-12-26.5; MOTION at the top of index.html's script),
// in real Chromium with a touch screen, through the real test database. What it holds the page to:
//   looks only: a save leaves in the same moment with animations as without; the counts are the same; nothing is ever sent by an
//   empty form; an animation that fails, or a browser without them, changes nothing; MOTION.on = false and a device set to
//   remove animations play none at all;
//   honest: the check draws only once the count is saved, once, and never for a count undone, refused, moved to another sheet or
//   still waiting for a connection; a job slides off only when this department finished it;
//   taps: fast taps at a button's very edge all count, and a tap goes through the logo.
//   celebrations (index.html 2026-12-23.2): confetti for a sheet and the table for a job come only once the count is saved, once each,
//   never over the count, the send buttons or Undo; taps go through; a touch clears the table, and Undo clears everything.
//   PLAYWRIGHT_BROWSERS_PATH=/opt/pw-browsers TZ=America/Indiana/Indianapolis OUT=/tmp/allpages node test_animations.js
//   BREAK=<name> breaks one thing in the page it serves, to show the line that guards it fails (names: BREAKS below).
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
  "dip-on-touch": [/live = live\.filter\(x => x\.kind !== "dip"\); \}\), \{ capture: true, passive: true \}\);/, `}), { capture: true, passive: true });`, /for \(const x of live\) if \(x\.kind === "dip"\) quit\(x\);/, ""],
  "early-check": [/okMark\(!!S\.outbox\[r\.progress_id\]\)/, "okMark()"],
  "check-anyway": [/ && justNow\(tappedAt\[x\.from\]\)\)\) Mo\.check\(\);/, ")) Mo.check();"],
  "redraw-restarts": [/for \(const a of x\.anims\) a\.currentTime = now - x\.t0;/, ""],
  "empty-send": [/S\.modal\.asked = true;\n\s*const x = modalReady\(\); Mo\.shake\(x\.f\);\n\s*return true;/, "return false;"],
  "logo-blocks": [/\.mo-logo\{position:fixed; inset:0; z-index:60; pointer-events:none;/, ".mo-logo{position:fixed; inset:0; z-index:60;"],
  "any-leaver": [/return s\.length && s\.every\(r => r\.qty_done >= r\.qty_required\);/, "return true;"],
  "no-guard": [/const quiet = \(fn\) => \(\.\.\.a\) => \{ try \{ return fn\(\.\.\.a\); \} catch \(e\) \{ return undefined; \} \};/, "const quiet = (fn) => fn;", /catch \(e\) \{\}\n      \}\n    \}\n    const one/, "finally {}\n      }\n    }\n    const one"],
  "party-again": [/cheered\.add\(job\); cheered\.add\(r\.progress_id\); return jobParty/, "return jobParty", /\n      cheered\.add\(r\.progress_id\); sheetPop/, "\n      sheetPop"],
  "party-blocks": [/z-index:44; pointer-events:none;/, "z-index:44;"],
  "party-late": [/&& justNow\(at, 10000\)\)/, ")", /!justNow\(at, within\) \|\| /, ""],
  "party-stays": [/if \(qty < r\.qty_done\) Mo\.hush\(\);/, ""],
  "party-any-sheet": [/rows\.every\(x => x\.qty_done >= x\.qty_required && !S\.outbox\[x\.progress_id\]\)/, "true"],
  "party-unsaved": [/if \(qty < r\.qty_done\) Mo\.hush\(\);/, "setTimeout(() => { if (qty >= r.qty_required) Mo.cheer({ ...r, qty_done: qty }, new Date().toISOString()); }, 0);"],
  "old-read": [/return c && c\.at >= began \? /, "return false ? "],
  "calm-ignored": [/ && !calm\(\);/, ";"],
};
function edit(html, extra) {
  const b = [...(BREAKS[BREAK] || []), ...(extra || [])];
  for (let i = 0; i < b.length; i += 2) { if (!b[i].test(html)) throw new Error("nothing to change for " + b[i]); html = html.replace(b[i], () => b[i + 1]); }
  return html;
}
let served = null;       // the tablet page as this session gets it
const FAKE = (user) => `window.supabase = { createClient: () => {
  const call = (m) => window.__sb(m);
  const builder = (t) => { const calls = []; const p = new Proxy({}, { get(_, k) {
      if (k === "then") return (res, rej) => call({ kind: "from", t, calls }).then(res, rej);
      if (typeof k === "symbol") return undefined;
      return (...a) => { calls.push([k, a]); return p; }; } }); return p; };
  const b64 = async (blob) => { const u = new Uint8Array(await blob.arrayBuffer()); let s = ""; for (let i = 0; i < u.length; i += 8192) s += String.fromCharCode.apply(null, u.subarray(i, i + 8192)); return btoa(s); };
  return { auth: { getSession: async () => ({ data: { session: { user: ${JSON.stringify(user)} } } }), signOut: async () => ({}), onAuthStateChange: () => ({ data: { subscription: { unsubscribe() {} } } }) },
    from: builder, rpc: (fn, args) => { (window.__sent = window.__sent || []).push({ fn, args, at: performance.now() }); return call({ kind: "rpc", fn, args }); },
    storage: { from: (b) => ({ upload: async (p, body, o) => call({ kind: "up", b, p, b64: await b64(body), type: (o && o.contentType) || body.type }),
      download: async () => ({ data: null, error: { message: "Object not found", statusCode: "404" } }), createSignedUrl: async () => ({ data: null, error: { message: "not in this test" } }), remove: async () => ({ data: [], error: null }) }) } };
} };`;
const server = http.createServer((req, res) => {
  let p = decodeURIComponent(req.url.split("?")[0]).replace(/^\/shop-floor/, ""); if (p === "/" || p === "") p = "/index.html";
  const file = [path.join(OUT, p), path.join(REPO, p)].find(f => fs.existsSync(f) && fs.statSync(f).isFile());
  if (!file) { res.writeHead(404); return res.end(); }
  let body = fs.readFileSync(file);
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
const tickShown = (p) => p.evaluate(() => { const t = document.querySelector(".cbar .complete .okmark"); return t ? getComputedStyle(t).visibility === "visible" && t.getClientRects().length > 0 && !!t.querySelector("svg path") : null; });
const n = async (p) => Number(await p.evaluate(() => document.querySelector(".counter .readout .n > span").textContent));

(async () => {
  await new Promise(r => server.listen(0, "127.0.0.1", r)); const base = `http://127.0.0.1:${server.address().port}/shop-floor`;
  const PAGE = fs.readFileSync(path.join(OUT, "index.html"), "utf8"); served = edit(PAGE);
  const browser = await chromium.launch();
  const ver = (PAGE.match(/const PAGE_VERSION = "([^"]+)"/) || [])[1];
  ok("index.html carries a version at or after 2026-12-26.5", ver >= "2026-12-26.5", ver);
  ok("Every setting is in one block near the top of the script", PAGE.indexOf("const MOTION = {") > 0 && PAGE.indexOf("const MOTION = {") - PAGE.indexOf("const PAGE_VERSION") < 1200 && (PAGE.match(/const MOTION\b/g) || []).length === 1);

  await admin.query("drop function if exists celebrations()");      // the everyday looks, whatever the day; the holidays are test_holidays_page.js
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

  console.log("--- The logo");
  await p.goto(`${base}/index.html`); const up = await until(() => p.$(".mo-logo"), 4000);
  ok("The logo shows as the app opens", !!up && (await an(p, /mo-logo/)).length >= 1);
  await p.waitForSelector(".qrow, .empty", { timeout: 15000 });
  await until(async () => !(await p.$(".mo-logo")), 3000); ok("…and is gone by itself", !(await p.$(".mo-logo")));
  { await p.evaluate(() => sessionStorage.clear());
    const s = await session(browser, users.mike, { before: () => { const o = Element.prototype.animate; Element.prototype.animate = function (f, x) { if (this.closest(".mo-logo")) x = { ...x, duration: 60000 }; return o.call(this, f, x); }; const t = window.setTimeout; window.setTimeout = (fn, ms, ...a) => t(fn, /parentNode\.removeChild/.test(String(fn)) ? 60000 : ms, ...a); } });
    await s.p.goto(`${base}/index.html`); await s.p.waitForSelector(".qhead", { timeout: 15000 }); await sleep(1200);
    const there = !!(await s.p.$(".mo-logo")); await touch(s.p, '[data-tab="tasks"], [data-tab="issues"]'); await sleep(300);
    ok("A tap goes straight through the logo to the app underneath", there && (await s.p.evaluate(() => document.querySelector('.subtab[aria-current="true"]').dataset.tab)) !== "work"); await s.ctx.close(); }
  await list();

  console.log("--- A tap");
  await open(A, 1); await clear(p);
  await touch(p, '[data-step="1"]'); await sleep(350);
  let dips = (await an(p, /step/, "cls")).filter(a => /scale/.test(a.frames));
  ok("+ dips, and the dip carries on over the redraw instead of starting again", dips.length >= 1 && dips.slice(1).every(a => a.from > 0) && dips[0].ms === 160, JSON.stringify(dips.map(a => [a.ms, Math.round(a.from)])));
  const roll = (await an(p, /.*/)).filter(a => a.tag === "SPAN" && /translateY\(60%\)/.test(a.frames));
  ok("The number rolls up for one more", roll.length >= 1 && (await n(p)) === 1);
  await clear(p); await touch(p, '[data-step="-1"]'); await sleep(300);
  ok("…and down for one fewer", (await an(p, /.*/)).some(a => a.tag === "SPAN" && /translateY\(-60%\)/.test(a.frames)) && (await n(p)) === 0);
  await until(async () => /All saved/.test(await app(p)));
  // fast taps at the very edge
  await p.evaluate(() => { MOTION.dipPx = 6; MOTION.ms.dip = 400; });       // the deepest and slowest dip anyone would set
  let lost = 0, taps = 0;
  for (const gap of [15, 45, 80, 130]) for (const dx of [2, 5, -5, -2]) {
    while ((await n(p)) > 0) { await p.click('[data-step="-1"]'); await sleep(20); }
    await sleep(450); const b = await (await p.$('[data-step="1"]')).boundingBox(), x = b.x + (dx < 0 ? b.width + dx : dx), y = b.y + 30;      // the button at rest: a finger aims at the whole button, not the shrunk one
    for (let i = 0; i < 4; i++) { await p.touchscreen.tap(x, y); await sleep(gap); } taps += 4; lost += 4 - (await n(p));
  }
  ok(`Fast taps at the edge of + all count (${taps} taps, the deepest dip)`, lost === 0, `${lost} lost`);
  { // the reason they do: a new touch ends the dip, so the button is its full size again before the tap is decided
    while ((await n(p)) > 1) { await p.click('[data-step="-1"]'); await sleep(60); } await sleep(500);
    const wide = () => p.evaluate(() => document.querySelector('[data-step="1"]').getBoundingClientRect().width), full = await wide(), b = await (await p.$('[data-step="1"]')).boundingBox(), c = await k.ctx.newCDPSession(p);
    await p.touchscreen.tap(b.x + 30, b.y + 30); await sleep(110); const mid = await wide();
    await c.send("Input.dispatchTouchEvent", { type: "touchStart", touchPoints: [{ x: b.x + 30, y: b.y + 30 }] }); await sleep(20); const held = await wide(); await c.send("Input.dispatchTouchEvent", { type: "touchEnd", touchPoints: [] }); await sleep(500);
    ok("A new touch ends the dip: the button is full size when it's touched", mid < full - 2 && held === full, `${full} at rest, ${Math.round(mid)} dipping, ${held} touched`);
    while ((await n(p)) < 4) { await p.click('[data-step="1"]'); await sleep(60); } while ((await n(p)) > 4) { await p.click('[data-step="-1"]'); await sleep(60); } }
  await p.evaluate(() => { MOTION.dipPx = 3; MOTION.ms.dip = 160; });
  await until(async () => /All saved/.test(await app(p)) && (await done(A.prog[0])) === 4); ok("…and the database has the same number", (await done(A.prog[0])) === 4, String(await done(A.prog[0])));

  console.log("--- The check");
  k.st.slow = 700; await clear(p); await touch(p, "[data-all]"); await sleep(250);
  ok("All 6 done, tapped: turquoise at once, with no check while it's saving", /Sheet complete/.test(await app(p)) && (await tickShown(p)) === false);
  const sent = await p.evaluate(() => window.__sent.filter(x => x.fn === "set_count"));
  ok("The count left at once, as the number itself", sent.length === 1 && sent[0].args.p_qty === 6);
  await until(async () => (await tickShown(p)) === true); await sleep(650);
  let ck = (await an(p, /.*/)).filter(a => a.tag === "path" && /strokeDashoffset/.test(a.frames));
  ok("Saved: the check draws, once", ck.length >= 1 && ck.filter(a => a.from < 20).length === 1 && ck[0].ms === 400, JSON.stringify(ck.map(a => Math.round(a.from))));
  ok("…and the database has it", (await done(A.prog[0])) === 6);
  let ut = (await an(p, /undo/)).filter(a => a.ms === 8000);
  // since 26 Dec a redraw keeps the line that's there (SFLook.draw), so it may be started once only; started again, it carries on
  const line = () => p.evaluate(() => { const u = document.querySelector(".toast.undo .ut"); return u ? u.getBoundingClientRect().width / u.offsetWidth : null; }), at1 = await line(); await p.evaluate(() => document.dispatchEvent(new Event("visibilitychange"))); await sleep(900); const at2 = await line();
  ok("Undo's line runs its 8 seconds down, carrying on over each redraw", ut.length >= 1 && ut[0].from < 60 && ut.slice(1).every((a, i) => a.from > ut[i].from) && at1 < .9 && at1 - at2 > .08 && at1 - at2 < .2, JSON.stringify([ut.map(a => Math.round(a.from)), at1, at2]));
  await until(async () => !(await p.$(".toast.undo")), 9000); await sleep(200);
  ck = (await an(p, /.*/)).filter(a => a.tag === "path" && /strokeDashoffset/.test(a.frames));
  ok("The redraw when Undo goes away doesn't draw the check again", ck.filter(a => a.from < 20).length === 1 && (await tickShown(p)) === true);

  await clear(p); await touch(p, '[data-step="-1"]'); await sleep(100); await touch(p, "[data-all]"); await sleep(120); await touch(p, "[data-undo]"); await sleep(2200);
  ck = (await an(p, /.*/)).filter(a => a.tag === "path" && /strokeDashoffset/.test(a.frames));
  ok("Undone before it saved: no check, and the count is what Undo put back", ck.length === 0 && (await n(p)) === 5 && (await done(A.prog[0])) === 5, `${ck.length} drawn, ${await done(A.prog[0])} saved`);
  k.st.refuse = "That sheet is closed."; await clear(p); await touch(p, "[data-all]"); await until(async () => /couldn't be sent/.test(await app(p))); await sleep(300);
  ck = (await an(p, /.*/)).filter(a => a.tag === "path" && /strokeDashoffset/.test(a.frames));
  ok("Refused by the database: no check is drawn, and it's on Couldn't send", ck.length === 0 && (await done(A.prog[0])) === 5); k.st.refuse = null; k.st.slow = 0;
  await p.click("[data-failed]"); await sleep(200); await p.click("[data-faildismiss]"); await sleep(200); await p.click("[data-confirm]"); await sleep(400); if (await p.$(".mdl [data-close]")) await p.click(".mdl [data-close]"); await sleep(200);
  if ((await n(p)) !== 5) { await p.click('[data-step="-1"]'); await sleep(300); }

  console.log("--- No Wi-Fi");
  k.st.offline = true; await clear(p); await touch(p, "[data-all]"); await until(async () => /waiting to send/.test(await app(p))); await sleep(3300);
  ok("No Wi-Fi: turquoise, no check, 1 count waiting to send", (await tickShown(p)) === false && /1 count waiting to send/.test(await app(p)) && (await done(A.prog[0])) === 5);
  k.st.offline = false; await p.evaluate(() => window.dispatchEvent(new Event("online")));
  await until(async () => (await tickShown(p)) === true); await sleep(400);
  ck = (await an(p, /.*/)).filter(a => a.tag === "path" && a.ms === 400 && /strokeDashoffset/.test(a.frames));
  ok("Back on: it sends, and the check is there without drawing (it was tapped a while ago)", ck.length === 0 && (await done(A.prog[0])) === 6);
  ok("…and All saved lights up, once", (await an(p, /sync/, "cls")).filter(a => a.from < 20).length === 1);
  await clear(p); await touch(p, '[data-step="-1"]'); await sleep(700); ok("An ordinary save doesn't light it up", (await an(p, /sync/, "cls")).filter(a => a.from < 20).length === 0);

  console.log("--- Work orders");
  await back(); await sleep(600); await open(A, 2); await clear(p); await touch(p, '[data-step="1"]'); await sleep(500); await back(); await sleep(250);
  ok("Back on the list, the job's bar grows from where it was", (await an(p, /.*/)).some(a => a.tag === "I" && /scaleX\((0|0?\.\d+)\)/.test(a.frames)));
  await open(B, 1); await touch(p, "[data-all]"); await until(async () => (await done(B.prog[0])) === 2); await sleep(400); await clear(p);
  const order = await p.evaluate(() => null); await p.click('[data-back="job"]'); await sleep(100); await p.click('[data-back="queue"]'); await sleep(120);
  let gone = await p.$(".mo-gone .qrow.done"); const said = gone ? (await gone.innerText()).replace(/\s+/g, " ") : "";
  ok("A job this department finished slides off, turquoise, its bar full, with its last count", !!gone && /PROJ-08902/.test(said) && /2 of 2/.test(said) && !/ready/.test(said) && await gone.evaluate(e => { const i = e.querySelector(".bar i"); return i.classList.contains("full") && i.style.width === "100%"; }), said);
  ok("…exactly where it was on the list, at its own width", await p.evaluate(() => { const g = document.querySelector(".mo-gone .qrow"), r = [...document.querySelectorAll("main .list > .qrow")][0]; if (!g || !r) return false; const a = g.getBoundingClientRect(), b = r.getBoundingClientRect(); return Math.abs(a.width - b.width) < 1.5; }));
  ok("…nothing on it can be tapped, and the list under it is already the new one", await p.evaluate(() => { const g = document.querySelector(".mo-gone"); return !!g && getComputedStyle(g).pointerEvents === "none" && !g.querySelector("[data-job]") && !!document.querySelector("main .list > .qrow") && ![...document.querySelectorAll("main .list > .qrow")].some(r => /PROJ-08902/.test(r.textContent)); }));
  ok("…with no sideways scroll", await p.evaluate(() => document.documentElement.scrollWidth <= innerWidth + 1));
  await sleep(600); ok("…and leaves nothing behind", !(await p.$(".mo-gone")));
  await clear(p); await q("update jobs set phase = 'Pre-Production', is_active = false where id = $1", [C.id]); await p.evaluate(() => document.dispatchEvent(new Event("visibilitychange"))); await until(async () => !/PROJ-08903/.test(await app(p))); await sleep(150);
  ok("A job Monday takes out of production just goes: no slide", !(await p.$(".mo-gone")) && !(await an(p, /mo-gone/)).length);
  await clear(p); const D = await mk(4, [5]); await p.evaluate(() => document.dispatchEvent(new Event("visibilitychange"))); await until(async () => /PROJ-08904/.test(await app(p))); await sleep(120);
  const came = (await an(p, /.*/)).filter(a => a.job === D.id);
  ok("A new job slides in, with a grey that fades (never a flag's colour)", came.some(a => /translateX\(-60px\)/.test(a.frames)) && came.some(a => /var\(--dim\)/.test(a.frames)) && !came.some(a => /orange|saw|teal|#/.test(a.frames)), String(came.length));
  await sleep(1600); await clear(p); for (const i of [5, 6, 7, 8]) await mk(i, [2]); await p.evaluate(() => document.dispatchEvent(new Event("visibilitychange"))); await until(async () => /PROJ-08908/.test(await app(p))); await sleep(200);
  ok("Four at once: they're just there, no show", !(await an(p, /qrow/, "cls")).some(a => /translate/.test(a.frames)));
  await clear(p); await touch(p, `.qrow[data-job="${D.id}"]`, 2, 30); await sleep(300); ok("A tap on the very edge of a job opens it", /PROJ-08904/.test(await p.innerText(".head h1").catch(() => "")));


  console.log("--- Celebrations");
  const party = () => p.evaluate(() => ({ pop: !!document.querySelector(".mo-pop canvas"), win: (document.querySelector(".mo-party .win") || { innerText: "" }).innerText.replace(/\s+/g, " "), big: !!document.querySelector(".mo-party") }));
  const quiet2 = () => until(async () => { const x = await party(); return !x.pop && !x.big; }, 6000);
  { await home(); const E = await mk(11, [6, 3]), F = await mk(12, [2, 2]), G = await mk(13, [1]), H = await mk(14, [4]); await home();
    k.st.slow = 700; await open(E, 1); await touch(p, "[data-all]"); await sleep(400); let x = await party();
    ok("A finished sheet: nothing while it's saving", !x.pop && !x.big);
    const seen = await until(async () => { const y = await party(); return y.pop && y; }, 4000); ok("…then a pop of confetti from the check once it's saved, and no job card", !!seen && !seen.big && (await done(E.prog[0])) === 6);
    ok("…it starts at the check, and touches go through it", await p.evaluate(() => { const b = document.querySelector(".mo-pop"), t = document.querySelector(".cbar .complete .okmark").getBoundingClientRect(), r = b.getBoundingClientRect(); return getComputedStyle(b).pointerEvents === "none" && !document.elementFromPoint(t.left + 4, t.top + 4).closest(".mo-pop") && r.left < t.left && r.right > t.right && r.top < t.top && r.bottom > t.bottom; }));
    ok("…with no sideways scroll", await p.evaluate(() => document.documentElement.scrollWidth <= innerWidth + 1));
    await quiet2(); ok("…and is gone by itself", !(await party()).pop); k.st.slow = 0;
    await touch(p, '[data-step="-1"]'); await until(async () => (await done(E.prog[0])) === 5); await touch(p, "[data-all]"); await until(async () => (await done(E.prog[0])) === 6); await sleep(350);
    ok("One fewer, then finished again: the check draws, with no second pop", !(await party()).pop && (await tickShown(p)) === true);
    // the last sheet of the job
    await open(E, 2); await touch(p, "[data-all]"); await until(async () => (await party()).win); await sleep(700); x = await party();
    ok("The last sheet of a job: the table, the job and how many pieces, instead of the small pop", /^Job done PROJ-089011 Animation job 11 9 pieces through Sanding$/.test(x.win) && !x.pop, x.win);
    ok("…clear of the count, the check and Undo", await p.evaluate(() => { const w = document.querySelector(".mo-party .win").getBoundingClientRect(); return [".cbar", ".toast.undo", ".head h1"].every(s => { const b = document.querySelector(s).getBoundingClientRect(); return w.bottom <= b.top || w.top >= b.bottom || w.right <= b.left || w.left >= b.right; }); }));
    ok("…with confetti, and nothing on it can be touched", await p.evaluate(() => { const w = document.querySelector(".mo-party .win").getBoundingClientRect(); return !!document.querySelector(".mo-party canvas") && !document.elementFromPoint(w.left + w.width / 2, w.top + w.height / 2).closest(".mo-party"); }));
    await touch(p, '[data-back="job"]'); await sleep(260); x = await party();
    ok("A tap while it's up counts, and clears the table out of the way", !(await p.$(".counter")) && !x.win && x.big, JSON.stringify(x));
    await quiet2(); ok("…and the rest is gone by itself", !(await party()).big && !(await p.$(".mo-party")));
    // Undo
    await open(F, 1); await touch(p, "[data-all]"); await until(async () => (await party()).pop); await touch(p, "[data-undo]"); await sleep(60);
    ok("Undo clears the confetti at once", !(await party()).pop); await until(async () => (await done(F.prog[0])) === 0);
    await touch(p, "[data-all]"); await until(async () => (await done(F.prog[0])) === 2); await sleep(400); ok("…and marking it again doesn't set it off again", !(await party()).pop);
    await open(F, 2); await touch(p, "[data-all]"); await until(async () => (await party()).win); await sleep(250); await touch(p, "[data-undo]"); await sleep(60);
    ok("Undo on the last sheet takes the table and its confetti away", !(await party()).big); await until(async () => (await done(F.prog[1])) === 0); await touch(p, "[data-all]"); await until(async () => (await done(F.prog[1])) === 2); await sleep(400);
    ok("…once for the job, too", !(await party()).big && !(await party()).pop);
    // left the sheet before it had saved
    k.st.slow = 900; await open(G, 1); await touch(p, "[data-all]"); await sleep(120); await touch(p, '[data-back="job"]'); await sleep(200); const early = (await party()).big; await until(async () => (await party()).win, 4000); x = await party();
    ok("Off the sheet before it saved: the job's celebration still comes, once it has", !early && /^Job done PROJ-089013/.test(x.win) && /1 piece through/.test(x.win), x.win); k.st.slow = 0; await quiet2();
    // no Wi-Fi for a while
    await open(H, 1); k.st.offline = true; await touch(p, "[data-all]"); await until(async () => /waiting to send/.test(await app(p))); await sleep(10400); const none = !(await party()).big;
    k.st.offline = false; await p.evaluate(() => window.dispatchEvent(new Event("online"))); await until(async () => (await done(H.prog[0])) === 4); await sleep(500);
    ok("No Wi-Fi: none while it waits, and none for something finished a while ago", none && !(await party()).big && !(await party()).pop && (await tickShown(p)) === true, JSON.stringify({ none, now: await party(), tick: await tickShown(p) }));
    // a list being read while a count saves (every minute on the list, and on coming back online): the saved number stays
    const L = await mk(15, [3]); await home(); await back(); k.st.slowRead = 2500; await p.evaluate(() => document.dispatchEvent(new Event("visibilitychange"))); await until(() => k.st.reading);
    await open(L, 1); await touch(p, "[data-all]"); await until(async () => (await done(L.prog[0])) === 3); const saved3 = await n(p); await until(() => !k.st.reading, 6000); k.st.slowRead = 0; await sleep(1500);
    ok("A count saved while the list was being read stays on screen (on live it went back to the number before, and + would have sent that plus one)", saved3 === 3 && (await n(p)) === 3 && (await done(L.prog[0])) === 3, `${await n(p)} on screen, ${await done(L.prog[0])} saved`);
    await back(); await sleep(400); }
  console.log("--- Forms");
  await open(D, 1); await clear(p); await touch(p, '[data-report="here"]'); await sleep(350);
  const pops = async () => (await an(p, /ovl/)).filter(a => a.from < 20).length;
  ok("The box rises as it opens", (await pops()) === 2);
  await p.click('[data-reportkind="problem"]'); await sleep(300); ok("…and not again when it moves on to the form", (await pops()) === 2);
  const GREY = "rgb(233, 227, 209)", LIT = "rgb(237, 94, 15)";      // --track and --orange, sf-look.css
  const form = async (btn, type, words, field) => {
    await clear(p); await sleep(250); const look = await p.$eval(btn, b => ({ dim: getComputedStyle(b).backgroundColor, dis: b.disabled, aria: b.getAttribute("aria-disabled") }));
    await touch(p, btn); await sleep(250);
    const s = await p.evaluate(() => (window.__sent || []).filter(x => /problem|defect|feedback/.test(x.fn)).length), sh = (await an(p, /.*/)).filter(a => /translateX\(-9px\)/.test(a.frames)).length, m = await p.innerText(".mdl .lacks").catch(() => "");
    return look.dim === GREY && !look.dis && look.aria === "true" && s === 0 && sh === 1 && m === words ? "" : JSON.stringify({ look, s, sh, m });
  };
  let r = await form("[data-saveproblem]", "problem", "Say what's wrong first."); ok("Send it, empty: grey as before, sends nothing, shakes the box and says what's missing", !r, r);
  await p.fill('.mdl [data-mfield="text"]', "Drawing is missing"); await sleep(350);      // the button's color changes over .15 s
  ok("Typing clears the words and lights the button, with the keyboard left up", (await p.$eval("[data-saveproblem]", b => getComputedStyle(b).backgroundColor)) === LIT && !(await p.innerText(".mdl .lacks")) && await p.evaluate(() => document.activeElement.matches("[data-mfield]")));
  await p.fill('.mdl [data-mfield="text"]', "   "); await sleep(350); ok("…and spaces alone don't count", (await p.$eval("[data-saveproblem]", b => getComputedStyle(b).backgroundColor)) === GREY);
  await p.fill('.mdl [data-mfield="text"]', "Drawing is missing"); await touch(p, "[data-saveproblem]"); await until(async () => (await one("select count(*)::int n from problems where body = 'Drawing is missing'")).n === 1);
  ok("Filled in, it sends once", (await one("select count(*)::int n from problems where body = 'Drawing is missing'")).n === 1); await sleep(500);
  await q("insert into defect_types (department, label, active, sort_order) select 'sanding', 'Animation test defect', true, 1"); await home(); await open(D, 1);
  await touch(p, '[data-report="here"]'); await sleep(200); await p.click('[data-reportkind="defect"]'); await sleep(200);
  r = await form("[data-savedefect]", "defect", "Pick what happened first."); ok("Log it with nothing picked: the list shakes and says so", !r, r);
  await p.click('.mdl .pick:has-text("Animation test defect")'); await sleep(150); ok("…picked, it's ready", (await p.$eval("[data-savedefect]", b => b.getAttribute("aria-disabled"))) === "false" && !(await p.innerText(".mdl .lacks").catch(() => "")));
  await p.click(".mdl [data-mask]"); await sleep(150); r = await form("[data-savedefect]", "defect", "Say what you need from the office first."); ok("…Ask the office ticked with no words: it asks for them", !r, r);
  await p.click(".mdl .btn[data-close]"); await sleep(200);
  await p.click("[data-feedback]"); await sleep(250); r = await form("[data-savefeedback]", "feedback", "Type your note first."); ok("Feedback, empty: the same", !r, r); await p.click(".mdl .btn[data-close]"); await sleep(200);
  await back(); await p.click('[data-tab="issues"]'); await sleep(700); await p.click('[data-report="pick"]'); await sleep(250); await p.click('[data-reportkind="problem"]'); await sleep(250);
  r = await form("[data-saveproblem]", "problem", "Pick the job first."); ok("From Issues, with no job picked: it asks for the job", !r, r); await p.click(".mdl .btn[data-close]"); await sleep(200);
  const rep = await p.$("[data-reply]"); if (rep) { await rep.click(); await sleep(250); r = await form("[data-savereply]", "reply", "Say what still needs sorting first."); ok("A reply, empty: the same", !r, r); await p.click(".mdl .btn[data-close]"); await sleep(200); } else ok("A reply, empty: the same", false, "no open issue to reply to");

  console.log("--- Routine tasks");
  { const L = makeClient(users.luke), r = await L.rpc("add_routine_task", { p_name: "Animation task", p_department: "sanding", p_schedule_type: "weekly", p_weekday: 1, p_week_interval: 1, p_monthly_occurrence: null, p_start_date: (await one("select (local_today() - 7)::text d")).d, p_assigned_to: null, p_is_test: false });
    if (r.error) { const a = (await one("select pg_get_function_arguments('add_routine_task'::regproc) a")).a; console.log("  add_routine_task(" + a + "): " + r.error.message); } }
  await p.click('[data-tab="tasks"]'); await until(async () => /Animation task/.test(await app(p))); await sleep(400); await clear(p);
  const row = '.taskrow:has-text("Animation task")'; await touch(p, row + " [data-taskdone]"); await until(() => p.$(row + ".ok .okmark")); await sleep(250);
  ok("Done on a task: its check draws once it's saved, once", (await an(p, /.*/)).filter(a => a.tag === "path" && a.from < 20).length === 1 && (await one("select count(*)::int n from routine_task_logs l join routine_tasks t on t.id = l.task_id where t.name = 'Animation task'").catch(() => ({ n: 1 }))).n === 1, JSON.stringify((await an(p, /.*/)).filter(a => a.tag === "path").map(a => [Math.round(a.from), a.ms])));
  ok("…and it's saved (a routine task's Done did nothing from 5 Oct to 23 Dec: Delivery's own task button had taken it over)", (await one("select count(*)::int n from routine_task_logs")).n === 1);
  ok("No page errors on Mike's tablet", k.errs.length === 0, k.errs.join(" | ")); await k.ctx.close();

  console.log("--- Full Custom");
  { const M = await mk(16, [2], "full_custom"); k = await session(browser, users.luke); p = k.p; await p.goto(`${base}/index.html`); await p.waitForSelector(".qhead, .head, .empty", { timeout: 15000 }); await sleep(900);
    if (await p.$("[data-deptmenu]")) { await p.click("[data-deptmenu]"); await sleep(250); } await p.click('[data-dept="full_custom"]'); await until(() => p.$(`.qrow[data-job="${M.id}"]`)); await sleep(500);
    await p.click(`.qrow[data-job="${M.id}"]`); await sleep(250); await p.click("button.sheet"); await sleep(600); await touch(p, "[data-all]"); await until(() => p.$(".mo-party .win")); await sleep(700); const w = await p.innerText(".mo-party .win").catch(() => "");
    ok("Full Custom's last sheet: the table, and a reminder that it still has to be sent on", /2 pieces through Full Custom\. Next: send it on\./.test(w.replace(/\s+/g, " ")), w.replace(/\s+/g, " "));
    ok("…clear of the send buttons", await p.evaluate(() => { const c = document.querySelector(".mo-party .win"), b = [...document.querySelectorAll(".sendbtn")]; if (!c || !b.length) return false; const w = c.getBoundingClientRect(); return b.every(x => { const r = x.getBoundingClientRect(); return w.top >= r.bottom || w.bottom <= r.top || w.left >= r.right || w.right <= r.left; }); }));
    if (process.env.SHOT) await p.screenshot({ path: process.env.SHOT }); ok("No page errors for Full Custom", k.errs.length === 0, k.errs.join(" | ")); await k.ctx.close(); }

  console.log("--- Shawn's phone");
  k = await session(browser, users.shawn, { viewport: { width: 390, height: 844 } }); p = k.p;
  const luke = makeClient(users.luke), when = new Date(Date.now() + 3600000), J = (await one("select id from jobs where project_id = 'PROJ-00418'")).id;
  await luke.rpc("schedule_delivery", { p_job: J, p_when: when.toISOString(), p_note: null, p_loadout: null, p_client_id: crypto.randomUUID(), p_kind: "dock" });
  await p.goto(`${base}/index.html`); await p.waitForSelector("#app main", { timeout: 15000 }); await sleep(1200);
  if (await p.$('[data-tab="loadout"]')) { await p.click('[data-tab="loadout"]'); await sleep(900); }
  await until(() => p.$("[data-loopen]")); await p.click('[data-loopen]:has-text("00418")'); await until(() => p.$("button[data-loshoot]")); await sleep(900); if (!(await p.$("button[data-loshoot]"))) console.log("  the phone shows: " + (await app(p)).slice(0, 700)); await clear(p);
  await touch(p, "button[data-loshoot]"); await until(() => p.$("button.here[data-loshoot]")); await sleep(500);
  const ph = await an(p, /.*/); ok("A photo taken: its button answers as it turns turquoise", ph.some(a => /scale\(\.86\)|scale\(0?\.86\)/.test(a.frames)) || ph.some(a => /scale\(1\.5\)/.test(a.frames)), String(ph.length));
  await clear(p); await p.click('[data-dlnosign="1"]'); await sleep(200); await p.click('[data-dlreason="Nobody on site"]'); await sleep(200); await p.click("[data-dldone]"); await sleep(300);
  if (await p.$("[data-askall]")) { await p.click("[data-askall]"); await sleep(300); } if (await p.$("[data-confirm]")) await p.click("[data-confirm]");
  const tr = await until(() => p.$(".mo-truck"), 9000), dl = await one("select completed_at from loadouts where job_id = $1 and kind = 'dock' order by scheduled_at desc limit 1", [J]);
  ok("Delivered: once it's saved, the truck rolls across", !!tr && !!dl.completed_at, JSON.stringify(dl));
  ok("…taps go through it, and it doesn't widen the page", await p.evaluate(() => { const t = document.querySelector(".mo-truck"); return !!t && getComputedStyle(t).pointerEvents === "none" && document.documentElement.scrollWidth <= innerWidth + 1; }));
  ok("…above the words along the bottom, none of it behind them", await p.evaluate(() => { const t = document.querySelector(".mo-truck"), b = document.querySelector(".toast"); return !!t && !!b && t.getBoundingClientRect().bottom <= b.getBoundingClientRect().top; }));
  if (process.env.SHOT) { await sleep(650); await p.screenshot({ path: process.env.SHOT.replace(/\.png$/, "-truck.png") }); }
  ok("…white, with the logo in orange, the whole truck inside its strip", await p.evaluate(() => { const l = document.querySelector(".mo-truck i"), s = getComputedStyle(l), t = document.querySelector(".mo-truck svg").getBoundingClientRect(), b = document.querySelector(".mo-truck").getBoundingClientRect(); return s.backgroundColor === "rgb(237, 94, 15)" && /^url\("data:image/.test(s.maskImage || s.webkitMaskImage) && !!document.querySelector('.mo-truck rect[fill="#fff"]') && t.top >= b.top && t.bottom <= b.bottom + 1; }));
  await until(async () => !(await p.$(".mo-truck")), 4000); ok("…and is gone by itself", !(await p.$(".mo-truck")));
  // a load-out with no delivery steps: The truck is leaving
  await q("insert into loadouts (client_id, job_id, kind, site_steps, started_by, started_by_name) values ($1, (select id from jobs where project_id = 'PROJ-00501'), 'delivery', false, $2, 'Shawn K')", [crypto.randomUUID(), users.shawn.id]);
  await p.reload(); await p.waitForSelector("#app main", { timeout: 15000 }); await sleep(1500); if (await p.$("[data-loback]")) { await p.click("[data-loback]"); await sleep(600); }
  const lo = await until(() => p.$('[data-loopen]:has-text("00501")'), 6000); if (lo) { await lo.click(); await until(() => p.$("[data-lofinish]"), 6000); await p.click("[data-lofinish]"); await sleep(200); await p.click("[data-confirm]"); }
  ok("The truck is leaving, on a load-out: the same", !!lo && !!(await until(() => p.$(".mo-truck"), 6000)), lo ? "" : (await app(p)).slice(0, 300));
  ok("No page errors on Shawn's phone", k.errs.length === 0, k.errs.join(" | "));
  ok("All saved, with its check, fits the strip along the top of the phone", await p.evaluate(() => { const t = document.querySelector(".rail .me"), s = t && t.querySelector(".sync"), b = s && s.getBoundingClientRect(), w = t && t.querySelector(".who").getBoundingClientRect(); return !!b && b.width > 0 && !!s.querySelector("svg") && t.scrollWidth <= t.clientWidth + 1 && b.left >= w.right && b.right <= innerWidth; })); await k.ctx.close();

  console.log("--- Off, and out of the way");
  const flow = async (opts, extra) => { served = edit(PAGE, extra); const s = await session(browser, users.mike, opts), was = p; p = s.p; k = s; let out;
    try { await home(); await open(D, 1); await p.evaluate(() => { window.__sent = []; });
      const t = await p.evaluate(async () => { const at = performance.now(); document.querySelector('[data-step="1"]').click(); const x = window.__sent.find(y => y.fn === "set_count"); return x ? x.at - at : null; });
      await until(async () => /All saved/.test(await app(p))); await p.click("[data-all]"); await until(async () => (await done(D.prog[0])) === 5); await sleep(500); const party = !!(await p.$(".mo-party, .mo-pop"));
      const whole = /Sheet complete/.test(await app(p)) && (await tickShown(p)) === true; await p.click("[data-undo]"); await until(async () => (await done(D.prog[0])) === 1); await p.click('[data-step="-1"]'); await until(async () => (await done(D.prog[0])) === 0);
      await p.click('[data-report="here"]'); await sleep(150); await p.click('[data-reportkind="problem"]'); await sleep(150); await touch(p, "[data-saveproblem]"); await sleep(200);
      const asks = (await p.innerText(".mdl .lacks")) === "Say what's wrong first." && !(await p.evaluate(() => window.__sent.some(x => x.fn === "flag_problem")));
      out = { t, whole, asks, party, moved: await p.evaluate(() => (window.__an || []).length), over: !!(await p.$(".mo-logo, .mo-truck, .mo-gone, .mo-pop, .mo-party")), errs: s.errs };
    } catch (e) { out = { err: e.message.replace(/\s+/g, " ").slice(0, 240), shows: (await app(p).catch(() => "")).slice(0, 160), errs: s.errs }; } await s.ctx.close(); p = was; return out; };
  const good = (f) => f.whole && f.asks && f.errs.length === 0, say = (f) => JSON.stringify(f);
  let f = await flow({ calm: true }); ok("A device set to remove animations: none plays, and counting, the check and the forms work", good(f) && f.moved === 0 && !f.over && !f.party, say(f));
  f = await flow({}, [/  on: true, {9}\/\/ false: every animation off/, "  on: false,"]); ok("MOTION.on = false: the same", good(f) && f.moved === 0 && !f.over && !f.party, say(f));
  f = await flow({ noWatch: true, before: () => { Element.prototype.animate = function () { throw new Error("animation broke"); }; } }); ok("Every animation failing: the app doesn't notice", good(f), say(f));
  f = await flow({ noWatch: true, before: () => { delete Element.prototype.animate; } }); ok("A browser without animations: the same", good(f), say(f));
  f = await flow({}, [/sheetDone: 1000,/, "sheetDone: 0,", /jobDone: 2600,/, "jobDone: 0,", /truck: 2300,/, "truck: 0,"]); ok("The celebrations at 0: none, and the check still draws", good(f) && !f.party && f.moved > 0, say(f));
  f = await flow({ before: () => { HTMLCanvasElement.prototype.getContext = () => null; } }); ok("A tablet that can't draw confetti: the table alone, and nothing breaks", good(f) && f.party, say(f));
  const on = await flow({}); ok("With them on, the save leaves in the same moment as the tap (under 50 ms)", good(on) && on.t !== null && on.t < 50, say(on));
  served = edit(PAGE);
  await browser.close(); server.close(); await admin.end();
  console.log(`\n${pass} passed, ${fail} failed`); process.exit(fail ? 1 : 0);
})().catch(e => { console.log("FAIL  stopped: " + e.message.split("\n").slice(0, 3).join(" ")); process.exit(1); });
