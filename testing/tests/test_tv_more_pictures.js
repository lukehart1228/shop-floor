// 25 Dec: pickups and dock to docks on the floor TV (tv_more_pictures.sql, index.html and tv.html 2026-12-25.2). Shawn's phone, the real page: each
// table's photo on a dock to dock, a BOL pickup and a customer pickup saves as before and its small copy follows; a pallet's doesn't; the copy refused,
// silent or not there at all never costs the photo. Then the real floor TV page on what the database really sends: the picture and its words.
//   PLAYWRIGHT_BROWSERS_PATH=/opt/pw-browsers TZ=America/Indiana/Indianapolis OUT=/tmp/allpages node test_tv_more_pictures.js      (BREAK=<name>)
const fs = require("fs"), path = require("path");
const { JSDOM } = require("jsdom");
const { chromium } = require("/home/claude/.npm-global/lib/node_modules/playwright");
const { makeClient, users, admin } = require("./pgsupa");
const OUT = process.env.OUT || "/home/claude/sf/out", REPO = process.env.REPO || "/home/claude/sf/repo";
const BREAKS = {
  "no-copy-asked": s => s.replace("tv: fresh && !!extra.piece && !lo.is_test", "tv: false"),
  "copy-waited-for": s => s.replace("res.data.ok) blobBase64(rec.tv)", "res.data.ok) await blobBase64(rec.tv)"),
  "pallets-too": s => s.replace("tv: fresh && !!extra.piece && !lo.is_test", "tv: fresh"),
  "tv-words": s => s.replace("if (isPickup(kind)) return", "if (false) return"),
};
let broke = false; const broken = (s) => { const f = BREAKS[process.env.BREAK]; if (!f) return s; const o = f(s); if (o !== s) broke = true; return o; };
const wait = (ms) => new Promise(r => setTimeout(r, ms));
let pass = 0, fail = 0;
const ok = (n, c, x = "") => { c ? pass++ : fail++; console.log(`${c ? "PASS" : "FAIL"}  ${n}${x ? "  — " + x : ""}`); };
async function until(fn, ms = 6000) { const t0 = Date.now(); while (Date.now() - t0 < ms) { try { if (await fn()) return true; } catch (e) {} await wait(25); } return false; }
const q1 = async (sql, a = []) => (await admin.query(sql, a)).rows[0];
const $ = (w, s) => w.document.querySelector(s), $$ = (w, s) => [...w.document.querySelectorAll(s)];
const txt = (w, sel = "#app") => (($(w, sel) || {}).textContent || "").replace(/\s+/g, " ");
async function click(w, sel, pause = 200) { const el = typeof sel === "string" ? $(w, sel) : sel; if (!el) throw new Error("no " + sel); el.click(); await wait(pause); }

// 22 Oct: the Load-out tab is a calendar, a week at a time. The nth trip matching `want` (a PROJ, or a test on the button):
// this week first, then the next two, since a trip "tomorrow" is next week's on a Sunday. A page with no calendar: the list.
async function tripButton(w, want, nth = 0) {
  const match = () => [...w.document.querySelectorAll("#app [data-loopen]")].filter(b => typeof want === "function" ? want(b) : b.textContent.includes(want));
  const cal = () => w.document.querySelector("#app [data-calnext]");
  await until(() => match().length > nth || cal(), 8000);
  if (!cal()) return match()[nth] || null;
  w.document.querySelector("#app [data-caltoday]").click(); await wait(150);
  const found = [];
  for (let k = 0; k < 3; k++) {
    await until(() => match().some(b => !found.includes(b.dataset.loopen)), k ? 500 : 6000);
    for (const b of match()) if (!found.includes(b.dataset.loopen)) found.push(b.dataset.loopen);
    if (found.length > nth) return match().find(b => b.dataset.loopen === found[nth]) || null;
    cal().click(); await wait(250);
  }
  return null;
}

// a real JPEG (632 bytes) for the copy, and a bigger "full" photo
const tvJpg = Buffer.from("/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDABALDA4MChAODQ4SERATGCgaGBYWGDEjJR0oOjM9PDkzODdASFxOQERXRTc4UG1RV19iZ2hnPk1xeXBkeFxlZ2P/2wBDARESEhgVGC8aGi9jQjhCY2NjY2NjY2NjY2NjY2NjY2NjY2NjY2NjY2NjY2NjY2NjY2NjY2NjY2NjY2NjY2NjY2P/wAARCAACAAIDASIAAhEBAxEB/8QAHwAAAQUBAQEBAQEAAAAAAAAAAAECAwQFBgcICQoL/8QAtRAAAgEDAwIEAwUFBAQAAAF9AQIDAAQRBRIhMUEGE1FhByJxFDKBkaEII0KxwRVS0fAkM2JyggkKFhcYGRolJicoKSo0NTY3ODk6Q0RFRkdISUpTVFVWV1hZWmNkZWZnaGlqc3R1dnd4eXqDhIWGh4iJipKTlJWWl5iZmqKjpKWmp6ipqrKztLW2t7i5usLDxMXGx8jJytLT1NXW19jZ2uHi4+Tl5ufo6erx8vP09fb3+Pn6/8QAHwEAAwEBAQEBAQEBAQAAAAAAAAECAwQFBgcICQoL/8QAtREAAgECBAQDBAcFBAQAAQJ3AAECAxEEBSExBhJBUQdhcRMiMoEIFEKRobHBCSMzUvAVYnLRChYkNOEl8RcYGRomJygpKjU2Nzg5OkNERUZHSElKU1RVVldYWVpjZGVmZ2hpanN0dXZ3eHl6goOEhYaHiImKkpOUlZaXmJmaoqOkpaanqKmqsrO0tba3uLm6wsPExcbHyMnK0tPU1dbX2Nna4uPk5ebn6Onq8vP09fb3+Pn6/9oADAMBAAIRAxEAPwAooorwT6U//9k=", "base64");

function boot(user) {
  let raw = fs.readFileSync(`${OUT}/index.html`, "utf8"); const client = makeClient(user); raw = broken(raw);
  const w = new JSDOM(raw, { runScripts: "outside-only", url: "https://lukehart1228.github.io/shop-floor/index.html", pretendToBeVisual: true }).window;
  const fidb = require("fake-indexeddb"); w.indexedDB = new fidb.IDBFactory(); w.IDBKeyRange = fidb.IDBKeyRange;
  w.supabase = { createClient: () => client };
  w.Blob = Blob; w.File = File; w.URL.createObjectURL = () => "blob:page"; w.URL.revokeObjectURL = () => {};
  w.print = () => {}; w.open = () => null; w.scrollTo = () => {}; w.confirm = () => true; if (require("./pgsupa").yesInBoxes) require("./pgsupa").yesInBoxes(w); w.alert = () => {};
  w.HTMLCanvasElement.prototype.getContext = function () { return new Proxy({}, { get: (o, k) => k in o ? o[k] : () => {}, set: (o, k, v) => (o[k] = v, true) }); };
  w.__shrinks = [];                                        // what the camera stand-in was asked for
  w.sfShrinkPhoto = async (file, opts = {}) => { w.__shrinks.push(!!opts.tv);
    return { blob: new Blob([Buffer.alloc(150000, 7)], { type: "image/jpeg" }), width: 1600, height: 1200, tv: opts.tv ? new Blob([tvJpg], { type: "image/jpeg" }) : undefined }; };
  w.sfWhere = async () => ({ lat: 39.7684, lng: -86.1581, accuracy: 7 });
  w.eval([...raw.matchAll(/<script>([\s\S]*?)<\/script>/g)].pop()[1]);
  return { w, client };
}
async function snap(w) {                                   // the driver takes the photo
  const cam = w.document.getElementById("camera");
  const f = new w.File(["x"], "IMG_0001.jpg", { type: "image/jpeg", lastModified: Date.now() });
  Object.defineProperty(cam, "files", { value: [f], configurable: true });
  cam.dispatchEvent(new w.Event("change")); await wait(250);
}

(async () => {
  const SQL = [path.join(OUT, "sql/tv_more_pictures.sql"), path.join(process.env.SQL || "/tmp/run_all_sql", "tv_more_pictures.sql"), path.join(REPO, "sql/tv_more_pictures.sql")].find(f => fs.existsSync(f));
  const job = await q1("select id from jobs where project_id = 'PROJ-00418'"), KINDS = [["dock", "dock to dock"], ["shipping", "BOL pickup"], ["customer_pickup", "customer pickup"]];
  const trip = async (kind) => { const cid = (await q1("select gen_random_uuid() as id")).id;
    await admin.query(`insert into loadouts (job_id, kind, client_id, scheduled_for, ready_at, scheduled_by_name) values ($1, $2, $3, ${kind === "dock" ? "now() + interval '1 hour', null" : "null, now()"}, 'Julia R')`, [job.id, kind, cid]); return q1("select * from loadouts where client_id = $1", [cid]); };
  const count = async (lo, more = "") => (await q1(`select count(*)::int n from photos p where p.loadout_id = $1 ${more}`, [lo.id])).n, copies = async (lo) => (await q1("select count(*)::int n from tv_photo_copies c join photos p on p.id = c.photo_id where p.loadout_id = $1", [lo.id])).n;
  /** Shawn opens the trip and photographs its first table still to do. */
  const shoot = async (lo, w) => { const b = await tripButton(w, (b) => b.dataset.loopen === lo.client_id); if (b) await click(w, b, 800); await until(() => $$(w, "[data-loshoot][data-piece]").length > 0, 6000); const n = await count(lo); await click(w, "[data-loshoot][data-piece]"); await snap(w); return until(async () => (await count(lo)) === n + 1, 14000); };
  const clean = (w) => !/waiting to send|Couldn't send/.test(txt(w));

  console.log("--- A database without tv_more_pictures.sql");
  await admin.query("drop function if exists add_tv_copy(uuid, text)");
  let lo = await trip("dock"), { w } = boot(users.shawn); let got = await shoot(lo, w); await wait(400);
  ok("The photo saves, no copy, and nothing waits or complains", got && (await copies(lo)) === 0 && clean(w), txt(w).slice(0, 120)); w.close(); await admin.query("update loadouts set voided_at = now(), void_reason = 'test' where id = $1", [lo.id]);

  console.log("--- With it");
  await admin.query(fs.readFileSync(SQL, "utf8")); const bad = (await admin.query("select * from check_tv_more_pictures() where result <> 'PASS'")).rows; ok("Every line of its check PASS", !bad.length, JSON.stringify(bad));
  const trips = {};
  for (const [kind, name] of KINDS) { lo = trips[kind] = await trip(kind); ({ w } = boot(users.shawn)); got = await shoot(lo, w); await until(async () => (await copies(lo)) === 1, 4000);
    const c = await q1("select c.jpeg, p.sheet_number, p.piece, p.stage from tv_photo_copies c join photos p on p.id = c.photo_id where p.loadout_id = $1", [lo.id]);
    ok(`A ${name}: a table's photo saves, and the TV's copy is the one the phone made`, got && c && Buffer.compare(c.jpeg, tvJpg) === 0 && c.sheet_number && c.piece && c.stage === null && clean(w), c ? "" : "no copy; photo " + got);
    if (kind === "shipping") { const n = w.__shrinks.length; await until(() => $(w, "[data-lopallet]"), 3000); await click(w, "[data-lopallet]"); await snap(w); await until(async () => (await count(lo)) === 2, 8000);
      ok("…a wrapped pallet's photo saves without one", (await count(lo, "and p.pallet = 1")) === 1 && w.__shrinks.length === n + 1 && w.__shrinks[n] === false && (await copies(lo)) === 1, String(w.__shrinks)); }
    w.close(); }
  // the copy going wrong
  await admin.query("alter function add_tv_copy(uuid, text) rename to add_tv_copy_kept"); await admin.query("create function add_tv_copy(p_client_id uuid, p_tv text) returns boolean language plpgsql as $$ begin raise exception 'busy'; end $$; grant execute on function add_tv_copy(uuid, text) to authenticated");
  lo = await trip("customer_pickup"); ({ w } = boot(users.shawn)); got = await shoot(lo, w); await wait(500); ok("The copy refused: the photo is saved and nothing waits", got && (await copies(lo)) === 0 && clean(w)); w.close(); await admin.query("update loadouts set voided_at = now(), void_reason = 'test' where id = $1", [lo.id]);
  lo = await trip("customer_pickup"); let b2 = boot(users.shawn); w = b2.w; const rpc = b2.client.rpc.bind(b2.client); b2.client.rpc = (fn, a) => fn === "add_tv_copy" ? new Promise(() => {}) : rpc(fn, a);
  got = await shoot(lo, w); const t0 = Date.now(), two = await until(async () => { if (Date.now() - t0 < 400) return false; const x = $(w, "[data-loshoot][data-piece]"); return !!x; }, 3000); await click(w, "[data-loshoot][data-piece]"); await snap(w);
  const next = await until(async () => (await count(lo)) === 2, 14000); ok("The copy never answered: the next photo still goes, in seconds", got && two && next, `${got} ${two} ${next} ${Date.now() - t0} ms`); w.close(); await admin.query("update loadouts set voided_at = now(), void_reason = 'test' where id = $1", [lo.id]);
  await admin.query("drop function add_tv_copy(uuid, text)"); await admin.query("alter function add_tv_copy_kept(uuid, text) rename to add_tv_copy");

  console.log("--- The floor TV");
  const key = (await q1("select new_tv_link()->>'key' as k")).k, snapOf = async () => (await q1("select tv_snapshot($1) as v", [key])).v; ok("Nothing on the TV while the trips are still out", !(await snapOf()).home.length);
  const browser = await chromium.launch(), HTML = broken(fs.readFileSync(path.join(OUT, "tv.html"), "utf8"));
  const pic = process.env.PIC ? fs.readFileSync(process.env.PIC).toString("base64") : null, tv = async (sn, shot) => { const ctx = await browser.newContext({ viewport: { width: 1920, height: 1080 } }), p = await ctx.newPage(), errs = []; p.on("pageerror", e => errs.push(e.message));
    await p.route("**/*", async r => { const u = r.request().url(), J = (o) => r.fulfill({ status: 200, contentType: "application/json", body: JSON.stringify(o) });
      if (/tv_snapshot$/.test(u)) return J(sn); if (/tv_photo$/.test(u)) { const v = (await q1("select tv_photo($1, $2) as v", [key, r.request().postDataJSON().p_photo])).v; return J(pic && v.ok ? { ok: true, jpeg: pic } : v); }
      if (/shop-floor\/tv\.html$/.test(u.split("#")[0])) return r.fulfill({ status: 200, contentType: "text/html", body: HTML }); return r.fulfill({ status: 404, body: "" }); });
    await p.goto(`http://shop.test/shop-floor/tv.html#k=${key}`); await p.waitForSelector(".home", { timeout: 15000 }); await p.waitForFunction(() => document.querySelector(".home .img, .home .waiting"), null, { timeout: 8000 }); await wait(1500);
    const o = await p.evaluate(() => { const e = document.querySelector(".panel.home"); return { text: e.innerText.replace(/\s+/g, " ").trim(), img: !!e.querySelector(".img"), fits: [...e.querySelectorAll(".tag, .cap span")].every(x => { const b = x.getBoundingClientRect(), c = e.getBoundingClientRect(); return b.left >= c.left && b.right <= c.right + 1; }) }; });
    if (process.env.SHOT) await p.screenshot({ path: `${process.env.SHOT}-${shot}.png` }); await ctx.close(); return { ...o, errs }; };
  const none = await tv(await snapOf(), "none"); ok("With no pictures yet, its words cover deliveries and pickups", /after the next delivery or pickup/.test(none.text) && /Deliveries and pickups, last 14 days/.test(none.text) && !none.errs.length, none.text);
  const WANT = { dock: /^On its way to a new home 00418 Delivered today 1 table delivered 1 of 1$/i, shipping: /^On its way to a new home 00418 Picked up today 1 table picked up 1 of 1$/i, customer_pickup: /^On its way to a new home 00418 Picked up today 1 table picked up 1 of 1$/i, delivery: /^In its new home 00418 Delivered today 1 table delivered 1 of 1$/i };
  for (const [kind, name] of KINDS) { await admin.query("update loadouts set completed_at = case when id = $1 then now() end, signed_name = 'Pat', signed_at = now() where id = any ($2)", [trips[kind].id, Object.values(trips).map(x => x.id)]);
    const sn = await snapOf(), r = await tv(sn, kind); ok(`A finished ${name}: its picture and its words`, sn.home.length === 1 && sn.home[0].kind === kind && r.img && WANT[kind].test(r.text) && r.fits && !r.errs.length, JSON.stringify(r)); }
  const sn = await snapOf(); sn.home[0].kind = "delivery"; let r = await tv(sn, "delivery"); ok("A white glove delivery reads as it always has", WANT.delivery.test(r.text), r.text);
  delete sn.home[0].kind; r = await tv(sn, "old"); ok("…and so does everything on a database that doesn't say the kind", WANT.delivery.test(r.text) && !r.errs.length, r.text);
  sn.home[0].kind = "customer_pickup"; sn.home[0].tables = 12; sn.home[0].delivered_on = sn.today.slice(0, 8) + "01"; r = await tv(sn, "many"); ok("Twelve tables, earlier this month: Picked up, 12 tables picked up", /Picked up \w+( \d+)? 12 tables picked up|Picked up today 12 tables/.test(r.text), r.text);
  if (process.env.BREAK && !broke) ok("The break took", false);
  await browser.close(); await admin.end(); console.log(`\n${pass} passed, ${fail} failed`); process.exit(fail ? 1 : 0);
})().catch(e => { console.log("FAIL  stopped: " + e.message.split("\n").slice(0, 3).join(" ")); process.exit(1); });
