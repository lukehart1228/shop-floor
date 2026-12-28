// 23 Dec: the floor TV's animations (tv.html 2026-12-23.1, TV_MOTION): the percent rolls, the floor's bar grows, Coming up moves up when a
// job leaves. The numbers are right on the screen first; the redraw every 10 seconds and each picture don't start one again; a new day's
// list, an older TV browser (none of the parts it needs), one where they fail, a device set to remove animations and TV_MOTION.on = false
// show the numbers with nothing moving and no error. No database: the snapshots are made here, shaped as tv_snapshot() sends them.
//   PLAYWRIGHT_BROWSERS_PATH=/opt/pw-browsers TZ=America/Indiana/Indianapolis OUT=/tmp/allpages node test_tv_motion.js
const fs = require("fs"), path = require("path");
const { chromium } = require("/home/claude/.npm-global/lib/node_modules/playwright");
const OUT = process.env.OUT || "/home/claude/sf/out", SHOTS = process.env.SHOTS;
let pass = 0, fail = 0; const ok = (n, c, x = "") => { c ? pass++ : fail++; console.log(`${c ? "PASS" : "FAIL"}  ${n}${x ? "  — " + x : ""}`); };
const sleep = (ms) => new Promise(r => setTimeout(r, ms));
const HTML = fs.readFileSync(path.join(OUT, "tv.html"), "utf8");
const day = (n) => { const d = new Date(Date.UTC(2026, 11, 28 + n)); return d.toISOString().slice(0, 10); };
const NAMES = ["Riverside Office", "Maple Clinic", "Northside Library", "Harbor Bank", "Oak Street Cafe", "Summit Church", "Lakeview School", "Pine Dental", "Granite Law", "Elm Hotel", "Cedar Co-op", "Willow Studio", "Birch Hall", "Aspen Gym"];
const snap = (from, finished, ready, n = 10) => ({ ok: true, version: 4, site: "live", today: day(0), live: [], critical: [], stopped: [], donut: { finished, ready, total: 200 }, trips: [], home: [], pace: null,
  coming: NAMES.slice(from, from + n).map((x, i) => ({ project_id: `PROJ-00${600 + from + i}`, job_name: x, delivery_date: day(1 + from + i) })) });
(async () => {
  const browser = await chromium.launch();
  const ver = (HTML.match(/TV_VERSION = "([^"]+)"/) || [])[1]; ok("tv.html carries a version at or after 2026-12-23.1", ver >= "2026-12-23.1", ver);
  async function open(opts = {}) {
    const ctx = await browser.newContext({ viewport: { width: 1920, height: 1080 }, reducedMotion: opts.calm ? "reduce" : "no-preference" }), p = await ctx.newPage(), errs = []; p.on("pageerror", e => errs.push(e.message));
    let now = snap(0, 100, 40);
    if (opts.before) await p.addInitScript(opts.before);
    await p.addInitScript(() => { window.__an = []; const o = Element.prototype.animate; if (!o) return; Element.prototype.animate = function (f, x) { const a = o.call(this, f, x), r = { cls: this.className, tag: this.tagName, f: JSON.stringify(f), ms: x.duration, from: 0, txt: this.textContent.slice(0, 40) }; window.__an.push(r); queueMicrotask(() => { r.from = a.currentTime; }); return a; }; });
    await p.route("**/*", r => { const u = r.request().url(); if (/tv_snapshot$/.test(u)) return r.fulfill({ status: 200, contentType: "application/json", body: JSON.stringify(now) }); return u.startsWith("file:") ? r.continue() : r.abort(); });
    await p.clock.install({ time: new Date("2026-12-28T15:00:05") }); await p.clock.resume();
    const dir = fs.mkdtempSync("/tmp/tv_motion-") + "/shop-floor"; fs.mkdirSync(dir); fs.writeFileSync(dir + "/tv.html", opts.edit ? opts.edit(HTML) : HTML);
    await p.goto("file://" + dir + "/tv.html#k=test"); await p.waitForSelector(".main", { timeout: 15000 }); await sleep(1500);
    const next = async (s) => { now = s; await p.evaluate(() => { window.__an = []; }); await p.clock.runFor(30500); await sleep(150); };
    return { ctx, p, errs, next, an: () => p.evaluate(() => window.__an), words: () => p.evaluate(() => document.getElementById("app").innerText.replace(/\s+/g, " ")) };
  }
  let t = await open();
  ok("The first screen just shows: nothing moves", (await t.an()).length === 0 && /50%/.test(await t.words()));
  await t.next(snap(0, 100, 40)); ok("The same numbers again: nothing moves", (await t.an()).length === 0);
  await t.next(snap(1, 110, 38));
  let a = await t.an();
  ok("Work done and a job gone: the new numbers are on the screen at once", /55%/.test(await t.words()) && /Cedar Co-op/.test(await t.words()));
  ok("…the percent rolls up", a.some(x => x.tag === "B" && /translateY\(45%\)/.test(x.f)));
  ok("…both parts of the bar grow or slide from where they were", a.some(x => /done/.test(x.cls) && /scaleX\(0\.90/.test(x.f)) && a.some(x => /ready/.test(x.cls) && /translateX\(-\d/.test(x.f)));
  ok("…the job that left slides off, the other nine move up one row, the new one fades in", a.filter(x => /translateX\(70%\)/.test(x.f) && /Riverside/.test(x.txt)).length >= 1 && new Set(a.filter(x => /crow/.test(x.cls) && /translateY\(\d/.test(x.f)).map(x => x.txt)).size === 9 && a.some(x => /Cedar/.test(x.txt) && /"opacity":0/.test(x.f)), String(a.length));
  if (SHOTS) { fs.mkdirSync(SHOTS, { recursive: true }); await t.p.screenshot({ path: SHOTS + "/tv-moving.png" }); }
  const wide = await t.p.evaluate(() => [document.documentElement.scrollWidth, innerWidth]); ok("…with nothing sticking out of the screen", wide[0] <= wide[1]);
  await sleep(1300); ok("…and nothing left behind", (await t.p.$$(".crow")).length === 10);
  const before = (await t.an()).length; await t.p.clock.runFor(10500); await sleep(200); ok("The redraw every 10 seconds doesn't start them again", (await t.an()).length === before);
  await t.next(snap(1, 106, 40)); a = await t.an(); ok("A count put back: the percent rolls down", /53%/.test(await t.words()) && a.some(x => x.tag === "B" && /translateY\(-45%\)/.test(x.f)));
  await t.next(snap(4, 106, 40)); a = await t.an(); ok("A new day changes most of the list: it's just the new list", !a.some(x => /crow/.test(x.cls)) && /Aspen Gym/.test(await t.words()));
  await t.next({ ...snap(4, 106, 40), donut: { finished: 0, ready: 0, total: 0 }, coming: [] }); ok("Nothing on the floor: no error", t.errs.length === 0 && /Nothing on the floor right now/.test(await t.words()), t.errs.join(" | "));
  await t.next(snap(0, 100, 40)); ok("…and back again: no error", t.errs.length === 0 && /50%/.test(await t.words()), t.errs.join(" | ")); await t.ctx.close();
  for (const [name, opts] of [["An older TV browser without them", { before: () => { delete Element.prototype.animate; } }], ["Every animation failing", { before: () => { Element.prototype.animate = function () { throw new Error("broke"); }; } }],
                              ["A device set to remove animations", { calm: true }], ["TV_MOTION.on = false", { edit: (h) => { if (!/  on: true, {8}\/\/ false: none/.test(h)) throw new Error("no on:"); return h.replace("  on: true,        // false: none", "  on: false,"); } }]]) {
    t = await open(opts); await t.next(snap(1, 110, 38)); const w = await t.words();
    ok(`${name}: the new numbers show, nothing moves, no error`, /55%/.test(w) && /Cedar Co-op/.test(w) && !/Riverside/.test(w) && t.errs.length === 0 && !(await t.an()).some(x => x.from !== undefined && !/broke/.test(name) && x.ms && opts.before === undefined), t.errs.join(" | ")); await t.ctx.close(); }
  await browser.close(); console.log(`\n${pass} passed, ${fail} failed`); process.exit(fail ? 1 : 0);
})().catch(e => { console.log("FAIL  stopped: " + e.message.split("\n").slice(0, 3).join(" ")); process.exit(1); });
