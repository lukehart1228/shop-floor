// 25 Dec: the floor TV on a holiday (tv.html 2026-12-25.1, sf-holidays.js, tv_celebrations() in holidays.sql): each of the eight looks, nothing
// over a word or a number, what falls ends by itself, the truck for a delivery done and the table for a finished job come once and leave,
// neither while a flag or a work-stopped notice is up; and the everyday TV, unchanged, on a database without holidays.sql, without the shared
// file, with the celebrations off, and in an older browser. No database: the answers are made here, shaped as the two functions send them.
//   PLAYWRIGHT_BROWSERS_PATH=/opt/pw-browsers TZ=America/Indiana/Indianapolis OUT=/tmp/allpages node test_tv_holidays.js      (BREAK=<name>: shows a line fail)
const fs = require("fs"), path = require("path");
const { chromium } = require("/home/claude/.npm-global/lib/node_modules/playwright");
const OUT = process.env.OUT || "/home/claude/sf/out", REPO = process.env.REPO || "/home/claude/sf/repo", SHOTS = process.env.SHOTS;
let pass = 0, fail = 0; const ok = (n, c, x = "") => { c ? pass++ : fail++; console.log(`${c ? "PASS" : "FAIL"}  ${n}${x && !c ? "  — " + x : ""}`); };
const sleep = (ms) => new Promise(r => setTimeout(r, ms));
let HTML = fs.readFileSync(path.join(OUT, "tv.html"), "utf8"), ART = fs.readFileSync(path.join(OUT, "sf-holidays.js"), "utf8");
const BREAKS = {
  "over-the-words": () => { const a = "app.parentNode.insertBefore(back, app)"; if (!ART.includes(a)) throw new Error("break"); ART = ART.replace(a, "app.parentNode.insertBefore(back, app.nextSibling)"); },
  "never-ends": () => { const a = /\|\| t > ms \|\|/; if (!a.test(ART)) throw new Error("break"); ART = ART.replace(a, "|| false ||"); },
  "over-a-flag": () => { const a = "m.bands.length > 0 ||"; if (!HTML.includes(a)) throw new Error("break"); HTML = HTML.replace(a, ""); },
  "truck-on-load": () => { const a = "if (!was || !was.trips ||"; if (!HTML.includes(a)) throw new Error("break"); HTML = HTML.replace(a, "was = was || { trips: [] }; if ("); },
  "again-and-again": () => { const a = "done[list[i].project_id] = true;"; if (!HTML.includes(a)) throw new Error("break"); HTML = HTML.replace(a, ""); },
  "off-ignored": () => { const a = "c.all !== false &&"; if (!HTML.includes(a)) throw new Error("break"); HTML = HTML.replace(a, ""); },
};
if (process.env.BREAK) BREAKS[process.env.BREAK]();
const KEYS = ["newyear", "valentine", "patrick", "easter", "july", "halloween", "thanks", "xmas"];
const NAMES = ["Riverside Office", "Maple Clinic", "Northside Library", "Harbor Bank", "Oak Street Cafe", "Summit Church", "Lakeview School", "Pine Dental", "Granite Law", "Elm Hotel"];
const day = (n) => new Date(Date.UTC(2026, 11, 28 + n)).toISOString().slice(0, 10);
const trip = (o) => ({ kind: "delivery", project_id: "PROJ-00601", job_name: "Riverside Office", date: day(0), time: "1:30", ready: false, done_at: null, ...o });
const snap = (o = {}) => ({ ok: true, version: 4, site: "live", today: day(0), live: [], critical: [], stopped: [], donut: { finished: 100, ready: 40, total: 200 }, trips: [trip({})], home: [], pace: null,
  coming: NAMES.map((x, i) => ({ project_id: `PROJ-00${600 + i}`, job_name: x, delivery_date: day(1 + i) })), ...o });
const cel = (o = {}) => ({ ok: true, all: true, holiday: null, until: null, today: day(0), finished: [], ...o });
(async () => {
  const browser = await chromium.launch();
  async function open(opts = {}) {
    const ctx = await browser.newContext({ viewport: { width: opts.w || 1920, height: opts.h || 1080 }, reducedMotion: opts.calm ? "reduce" : "no-preference" }), p = await ctx.newPage(), errs = []; p.on("pageerror", e => errs.push(e.message));
    const st = { snap: opts.snap || snap(), cel: opts.cel === undefined ? cel() : opts.cel, asked: 0 };
    if (opts.before) await p.addInitScript(opts.before);
    await p.route("**/*", r => { const u = r.request().url();
      if (/tv_snapshot$/.test(u)) return r.fulfill({ status: 200, contentType: "application/json", body: JSON.stringify(st.snap) });
      if (/tv_celebrations$/.test(u)) { st.asked++; return st.cel ? r.fulfill({ status: 200, contentType: "application/json", body: JSON.stringify(st.cel) }) : r.fulfill({ status: 404, contentType: "application/json", body: '{"code":"PGRST202","message":"Could not find the function"}' }); }
      const f = (u.match(/^http:\/\/shop\.test\/shop-floor\/([\w.-]+)$/) || [])[1];      // the page as a website, so its logo loads as it will
      if (f === "tv.html") return r.fulfill({ status: 200, contentType: "text/html", body: HTML });
      if (f === "sf-holidays.js" && !opts.noArt) return r.fulfill({ status: 200, contentType: "application/javascript", body: ART });
      if (f === "pd-logo.png") return r.fulfill({ status: 200, contentType: "image/png", body: fs.readFileSync(path.join(REPO, "pd-logo.png")) });
      return r.fulfill({ status: 404, body: "" }); });
    await p.clock.install({ time: new Date("2026-12-28T15:00:05") }); await p.clock.resume();
    await p.goto("http://shop.test/shop-floor/tv.html#k=test"); await p.waitForSelector(".main", { timeout: 15000 }); await sleep(700);
    const next = async () => { await p.clock.runFor(30500); await sleep(250); };
    return { ctx, p, errs, st, next, app: () => p.evaluate(() => document.getElementById("app").innerHTML.replace(/\d+:\d\d [AP]M/, "")), show: () => p.evaluate(() => (document.getElementById("hol-show") || { innerText: "" }).innerText.replace(/\s+/g, " ").trim()) };
  }
  // ---- the everyday TV: the same page as without any of this
  const plain = await open({ noArt: true, cel: null }), want = await plain.app(); ok("Without the shared file: the TV as it was, and it never asks", plain.st.asked === 0 && !plain.errs.length, plain.errs.join(" | ")); await plain.ctx.close();
  for (const [n, o] of [["A database without holidays.sql", { cel: null }], ["No holiday today", {}], ["The celebrations switched off, on a holiday's day", { cel: cel({ all: false, holiday: "xmas", until: day(0) }) }], ["A holiday that ended yesterday, still in the answer", { cel: cel({ holiday: "xmas", until: day(-1) }) }]]) {
    const t = await open(o); await t.next(); ok(`${n}: the everyday TV, word for word`, (await t.app()) === want && !t.errs.length && (await t.p.evaluate(() => !document.querySelector("#hol-back svg, #hol-back canvas"))), t.errs.join(" | "));
    if (!o.cel && o.cel === null) { const a = t.st.asked; await t.next(); await t.next(); ok("…and it asks again only every ten minutes", a === 1 && t.st.asked === 1, String(t.st.asked)); }
    await t.ctx.close(); }
  // ---- the eight looks
  const lum = (c) => { const f = c.map(v => { v /= 255; return v <= .03928 ? v / 12.92 : Math.pow((v + .055) / 1.055, 2.4); }); return .2126 * f[0] + .7152 * f[1] + .0722 * f[2]; }, ratio = (a, b) => { const x = lum(a), y = lum(b); return (Math.max(x, y) + .05) / (Math.min(x, y) + .05); };
  for (const h of KEYS) {
    const t = await open({ cel: cel({ holiday: h, until: day(3) }) }); await sleep(900);
    const r = await t.p.evaluate(() => { const q = s => document.querySelector(s), R = e => { const b = e.getBoundingClientRect(); return { l: b.left, t: b.top, r: b.right, b: b.bottom }; }, off = (a, b) => a.r <= b.l + 1 || b.r <= a.l + 1 || a.b <= b.t + 1 || b.b <= a.t + 1, rgb = c => (c.match(/[\d.]+/g) || []).map(Number);
      const say = q(".hol-say"), head = q(".head"), g = document.createRange(); g.selectNodeContents(say.querySelector("span")); const words = R(g), pic = R(say.querySelector("svg"));
      const back = q("#hol-back"), app = q("#app"), pt = document.elementFromPoint(960, 560);
      const bg = rgb(getComputedStyle(document.body).backgroundColor), out = [];
      for (const s of [".coming .cw", ".coming .cp", ".coming .ch h2", ".coming .ch span", ".floor h2", ".floor .fs", ".floor .fs span", ".out > b", ".trip .p", ".date", ".brand", ".title", ".hol-say span"]) { const e = q(s); if (!e) { out.push([s, "missing"]); continue; } const c = rgb(getComputedStyle(e).color); let p = e, k = null; while (p && p !== document.body && !k) { const b = rgb(getComputedStyle(p).backgroundColor); if (b.length && (b.length < 4 || b[3] > 0)) k = b; p = p.parentElement; } const a = k && k.length === 4 ? k[3] : k ? 1 : 0; out.push([s, c, k ? [0, 1, 2].map(i => k[i] * a + bg[i] * (1 - a)) : bg]); }
      return { say: say.innerText.trim(), one: head.getBoundingClientRect().height, clear: off(words, R(q(".title"))) && off(words, R(q(".clock"))) && off(pic, R(q(".title"))) && off(words, pic), strip: [...back.querySelectorAll("svg")].length === 2, cor: !!q(".home .pic .hol-cor"), under: !!(back.compareDocumentPosition(app) & Node.DOCUMENT_POSITION_FOLLOWING), falling: !!back.querySelector("canvas"), wide: document.documentElement.scrollWidth <= innerWidth && head.scrollWidth <= head.clientWidth + 1, out, done: getComputedStyle(q(".floor .done")).backgroundColor, ready: getComputedStyle(q(".floor .ready")).backgroundColor }; });
    const low = r.out.filter(x => x[1] === "missing" || ratio(x[1], x[2]) < 4.5).map(x => x[0] + " " + (x[1] === "missing" ? "missing" : ratio(x[1], x[2]).toFixed(1)));
    ok(`${h}: "${r.say}" by the clock on one line, the strip, the photo's corner, all of it under the page`, /^(Happy|Merry) /.test(r.say) && r.one < 100 && r.clear && r.strip && r.cor && r.under && r.wide, JSON.stringify({ ...r, out: 0 }));
    ok("…every word reads as clearly as it should, and the bar keeps its turquoise and orange", !low.length && r.done === "rgb(0, 180, 178)" && r.ready === "rgb(237, 94, 15)", low.join(", "));
    ok("…something falls behind the words, with no error", r.falling && !t.errs.length, t.errs.join(" | "));
    if (SHOTS) { fs.mkdirSync(SHOTS, { recursive: true }); await sleep(h === "july" ? 1600 : 4200); await t.p.screenshot({ path: `${SHOTS}/tv-${h}.png` }); }
    if (h === "xmas") { const caps = await t.p.evaluate(() => { const ps = [...document.querySelectorAll(".panel.home, .panel.coming, .panel.out")].map(x => x.getBoundingClientRect()), cs = [...document.querySelectorAll(".hol-cap")].map(x => x.getBoundingClientRect()); return cs.length === 3 && cs.every((c, i) => Math.abs(c.top + 9 - ps[i].top) < 3 && Math.abs(c.width - ps[i].width - 6) < 3); }); ok("…and its snow sits on the panels' tops", caps); }
    if (h === "patrick") { await t.p.clock.runFor(16000); await sleep(300); const g1 = await t.p.evaluate(() => !document.querySelector("#hol-back canvas")); await t.p.clock.runFor(120000); await sleep(200); const g2 = await t.p.evaluate(() => !document.querySelector("#hol-back canvas")); await t.p.clock.runFor(480000); await sleep(300); const g3 = await t.p.evaluate(() => !!document.querySelector("#hol-back canvas"));
      ok("What falls stops by itself after 15 seconds, stays away, and comes back after ten minutes", g1 && g2 && g3, JSON.stringify([g1, g2, g3]));
      t.st.cel = cel(); await t.next(); await t.next(); ok("The holiday over: back to the everyday TV by itself", (await t.app()) === want && (await t.p.evaluate(() => document.getElementById("hol-back").innerHTML)) === ""); }
    await t.ctx.close(); }
  // ---- the truck
  let t = await open({ cel: cel({ holiday: "newyear", until: day(8) }), snap: snap({ trips: [trip({ done_at: "9:05", time: null }), trip({ project_id: "PROJ-00602", job_name: "Maple Clinic" }), trip({ project_id: "PROJ-00603", job_name: "Northside Library", kind: "customer_pickup" })] }) });
  const early = await t.show(); await t.next(); ok("The TV opening, with a delivery already done this morning: no truck", early === "" && (await t.show()) === "", early);
  t.st.snap = snap({ trips: [trip({ done_at: "9:05", time: null }), trip({ project_id: "PROJ-00602", job_name: "Maple <b>Clinic</b>", done_at: "3:01", time: null }), trip({ project_id: "PROJ-00603", job_name: "Northside Library", kind: "customer_pickup", done_at: "3:00", time: null })] }); await t.next(); await sleep(900);
  const lane = await t.p.evaluate(() => { const l = document.querySelector(".hol-lane"), b = l && l.querySelector(".hol-ban"), k = l && l.querySelector(".trk i"); return l && { in: l.getBoundingClientRect().bottom <= innerHeight + 1, orange: getComputedStyle(k).backgroundColor, logo: /pd-logo/.test(getComputedStyle(k).maskImage || getComputedStyle(k).webkitMaskImage), n: document.querySelectorAll(".hol-lane").length, tag: !!b.querySelector("b"), dressed: l.querySelectorAll("svg")[0].innerHTML.length }; });
  ok("A delivery marked done: our truck, once, towing the job's name as plain text; the customer's own pickup gets none", (await t.show()) === "Delivered Maple <b>Clinic</b>" && lane && lane.n === 1 && lane.orange === "rgb(237, 94, 15)" && lane.logo && lane.in && !lane.tag, JSON.stringify([await t.show(), lane]));
  if (SHOTS) { await sleep(1700); await t.p.screenshot({ path: `${SHOTS}/tv-truck.png` }); }
  await t.p.clock.runFor(8000); await sleep(200); await t.next(); ok("…then it's gone, and doesn't come again", (await t.show()) === "" && !(await t.p.$("#hol-show")));
  // ---- the finished job
  t.st.cel = { ...t.st.cel, finished: [{ project_id: "PROJ-00604", job_name: "Harbor Bank" }] }; await t.next(); await sleep(1500);
  const w = await t.p.evaluate(() => { const x = document.querySelector(".hol-win"); if (!x) return null; const b = x.getBoundingClientRect(); return { in: b.top >= 0 && b.bottom <= innerHeight && b.left >= 0 && b.right <= innerWidth, dec: !!x.querySelector("[data-p=dec]") }; });
  ok("A job's last piece through the shop: the table with the holiday on it, its number and name", /^Finished 00604 · Harbor Bank Every piece is through the shop Happy New Year$/.test((await t.show()).replace(/^20\d\d /, "")) && w && w.in && w.dec, JSON.stringify([await t.show(), w]));
  if (SHOTS) await t.p.screenshot({ path: `${SHOTS}/tv-finished.png` });
  await t.p.clock.runFor(6500); await sleep(200); await t.next(); ok("…once: the same answer half a minute later brings nothing", (await t.show()) === "" && !t.errs.length, t.errs.join(" | "));
  // ---- never over a flag
  t.st.snap = snap({ critical: [{ project_id: "PROJ-00601", job_name: "Riverside Office", note: "Wrong stain" }], trips: [trip({ project_id: "PROJ-00605", job_name: "Oak Street Cafe", done_at: "3:20", time: null })] }); t.st.cel = { ...t.st.cel, finished: [...t.st.cel.finished, { project_id: "PROJ-00606", job_name: "Summit Church" }] }; await t.next(); await sleep(500);
  const band = await t.p.evaluate(() => { const b = document.querySelector(".band.critical"); return b && getComputedStyle(b).backgroundColor + " " + /Wrong stain/.test(b.innerText); });
  ok("A critical flag up: nothing comes over the page, and the flag looks as it always does", (await t.show()) === "" && band === "rgb(237, 94, 15) true", JSON.stringify([await t.show(), band])); await t.ctx.close();
  t = await open({ cel: cel({ finished: [{ project_id: "PROJ-00604", job_name: "Harbor Bank" }] }) }); await t.next(); ok("The TV opening just after a job finished: no show for what's already done", (await t.show()) === "");
  t.st.cel = cel({ finished: [{ project_id: "PROJ-00604", job_name: "Harbor Bank" }, { project_id: "PROJ-00607", job_name: "Pine Dental" }] }); await t.next(); await sleep(900); ok("An ordinary day: the plain table for the next one", /^Finished 00607 · Pine Dental Every piece is through the shop$/.test(await t.show()), await t.show()); await t.ctx.close();
  t = await open({ cel: cel({ all: false }) }); t.st.snap = snap({ trips: [trip({ done_at: "3:01", time: null })] }); t.st.cel = cel({ all: false, finished: [{ project_id: "PROJ-00607", job_name: "Pine Dental" }] }); await t.next(); await sleep(500); ok("The celebrations off: no truck and no table", (await t.show()) === ""); await t.ctx.close();
  // ---- other screens and browsers
  for (const [n, o] of [["A device set to remove animations", { calm: true }], ["An older browser that can't animate", { before: () => { delete Element.prototype.animate; } }], ["One that can't draw on a canvas", { before: () => { HTMLCanvasElement.prototype.getContext = () => null; } }], ["A 4K TV", { w: 3840, h: 2160 }], ["A small screen", { w: 1280, h: 720 }]]) {
    t = await open({ ...o, cel: cel({ holiday: "xmas", until: day(1) }) }); await sleep(500); const say = await t.p.evaluate(() => document.querySelector(".hol-say").innerText.trim()), fell = await t.p.evaluate(() => !!document.querySelector("#hol-back canvas"));
    t.st.snap = snap({ trips: [trip({ done_at: "3:01", time: null })] }); t.st.cel = cel({ holiday: "xmas", until: day(1), finished: [{ project_id: "PROJ-00607", job_name: "Pine Dental" }] }); await t.next(); await sleep(600); const a = await t.show(); await t.p.clock.runFor(7300); await sleep(300); const b = await t.show(); await t.p.clock.runFor(6000); await sleep(200);
    ok(`${n}: dressed, the truck and then the table show and leave, no error`, say === "Merry Christmas" && /^Delivered Riverside/.test(a) && /Finished 00607/.test(b) && (await t.show()) === "" && !t.errs.length && (o.calm ? !fell : true), JSON.stringify([say, a, b, fell, t.errs])); await t.ctx.close(); }
  await browser.close(); console.log(`\n${pass} passed, ${fail} failed`); process.exit(fail ? 1 : 0);
})().catch(e => { console.log("FAIL  stopped: " + e.message.split("\n").slice(0, 3).join(" ")); process.exit(1); });
