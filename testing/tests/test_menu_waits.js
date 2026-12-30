// 30 Dec (Luke): the orange numbers of the office's menu. office.html, delivery.html, inventory.html, metal.html and drop.html
// 2026-12-30.1 (pages only), in real Chromium through the real database: Deliveries (the rest of a part delivery with no day yet), Inventory,
// Lumber, Metal (a tube with parts to cut and no stick length), Project Handoff (held files; a job's newest zip that didn't finish or had
// problems), OneDrive and Feedback each say how many things wait there, nothing when none does, and follow what's done without a reload.
// Julia has Deliveries' number. On a phone, More has a dot while a page under it has one.
//   TEMPLATE=sync_base_new bash /home/claude/sf/base/fresh.sh
//   PLAYWRIGHT_BROWSERS_PATH=/opt/pw-browsers TZ=America/Indiana/Indianapolis OUT=/tmp/allpages node test_menu_waits.js
// OFFICE=<an older office.html> runs its inner pages under the office page before it: nothing may break.
const fs = require("fs"), http = require("http"), path = require("path"), cp = require("child_process");
const { chromium } = require("/home/claude/.npm-global/lib/node_modules/playwright");
const { makeClient, users, admin } = require("./pgsupa");
const OUT = process.env.OUT || "/home/claude/sf/out", REPO = "/home/claude/sf/repo", OLDDB = process.env.OLDDB === "1";
const PDFLIB = "/tmp/pdflib/package/dist/pdf-lib.min.js";
if (!fs.existsSync(PDFLIB)) cp.execSync("mkdir -p /tmp/pdflib && cd /tmp/pdflib && npm pack pdf-lib@1.17.1 >/dev/null 2>&1 && tar xzf pdf-lib-1.17.1.tgz");
let pass = 0, fail = 0;
const ok = (n, c, x = "") => { c ? pass++ : fail++; console.log(`${c ? "PASS" : "FAIL"}  ${n}${x ? "  — " + x : ""}`); };
const sleep = (ms) => new Promise(r => setTimeout(r, ms));
const FAKE = (user) => `window.supabase = { createClient: () => {
  const call = (m) => window.__sb(m);
  const builder = (t) => { const calls = []; const p = new Proxy({}, { get(_, k) {
      if (k === "then") return (res, rej) => call({ kind: "from", t, calls }).then(res, rej);
      if (typeof k === "symbol") return undefined;
      return (...a) => { calls.push([k, a]); return p; }; } }); return p; };
  let session = { user: ${JSON.stringify(user)} };
  return { auth: { getSession: async () => ({ data: { session: localStorage.getItem("fake_signed_out") ? null : session } }),
                   signOut: async () => { localStorage.setItem("fake_signed_out", "1"); return {}; }, onAuthStateChange: () => ({ data: { subscription: { unsubscribe() {} } } }),
                   signInWithPassword: async () => ({ data: null, error: { message: "not here" } }) },
    from: builder, rpc: (fn, args) => call({ kind: "rpc", fn, args }),
    storage: { from: (b) => ({ download: async () => ({ data: null, error: { message: "not in this test" } }),
      createSignedUrl: async () => ({ data: null, error: { message: "not in this test" } }), upload: async () => ({ data: null, error: { message: "not in this test" } }) }) } };
} };`;

const server = http.createServer((req, res) => {
  let p = req.url.split("?")[0].replace(/^\/shop-floor/, ""); if (p === "/" || p === "") p = "/office.html";
  const file = [path.join(OUT, p), path.join(REPO, p)].find(f => fs.existsSync(f) && fs.statSync(f).isFile());
  if (!file) { res.writeHead(404); return res.end(); }
  let body = fs.readFileSync(file);
  if (file.endsWith(".html")) body = Buffer.from(body.toString().replace(/(supabase\.js") integrity="[^"]+"/, "$1"));
  res.writeHead(200, { "Content-Type": file.endsWith(".js") ? "application/javascript" : file.endsWith(".css") ? "text/css" : file.endsWith(".html") ? "text/html" : "application/octet-stream" });
  res.end(body);
});
async function session(browser, user) {
  const client = makeClient(user);
  const ctx = await browser.newContext({ viewport: { width: 1366, height: 860 }, serviceWorkers: "block" });
  await ctx.addInitScript(() => { if (!localStorage.getItem("sfo_pin")) localStorage.setItem("sfo_pin", JSON.stringify({ none: true })); });
  await ctx.exposeBinding("__sb", async (_, m) => {
    if (m.kind === "rpc") return JSON.parse(JSON.stringify(await client.rpc(m.fn, m.args || {})));
    let b = client.from(m.t); for (const [k, a] of m.calls) b = b[k](...a);
    return JSON.parse(JSON.stringify(await b));
  });
  await ctx.route(/fonts\.(googleapis|gstatic)/, r => r.abort());
  await ctx.route(/cdn\.jsdelivr\.net|cdnjs/, r => r.abort());          // (the last rule added wins in Playwright)
  await ctx.route(/pdf-lib@1\.17\.1/, r => r.fulfill({ body: fs.readFileSync(PDFLIB), contentType: "application/javascript", headers: { "Access-Control-Allow-Origin": "*" } }));
  await ctx.route(/supabase-js@/, r => r.fulfill({ body: FAKE(user), contentType: "application/javascript", headers: { "Access-Control-Allow-Origin": "*" } }));
  const p = await ctx.newPage(); const errs = [];
  p.on("pageerror", e => errs.push(e.message));
  p.on("framenavigated", () => {}); p.on("console", m => { if (m.type() === "error" && !/Failed to load resource/.test(m.text())) errs.push(m.text()); });
  return { ctx, p, errs };
}

// ---- the rules alone (no browser) ----
{ const o = require(path.join(OUT, "office.html").replace(/office\.html$/, "") && (() => { const m = fs.readFileSync(path.join(OUT, "office.html"), "utf8").match(/<script>\n?([\s\S]*?)<\/script>/g).map(x => x.replace(/^<script>|<\/script>$/g, "")).find(x => x.includes("module.exports")); const f = "/tmp/menu_waits_core.js"; fs.writeFileSync(f, m); return f; })());
  const now = Date.parse("2026-12-30T12:00:00Z"), z = (project_id, min, finished, problems, zip_name = project_id + ".zip") => ({ project_id, zip_name, dropped_at: new Date(now - min * 60000).toISOString(), finished_at: finished ? new Date(now).toISOString() : null, summary: { problems: problems ? ["x"] : [] } });
  const n = (l) => o.zipsToRedo(l, now).length;
  ok("A job's zip that had problems counts, until it's dropped again and fine", n([z("PROJ-00451", 60, 1, 1)]) === 1 && n([z("PROJ-00451", 60, 1, 1), z("PROJ-00451", 5, 1, 0)]) === 0);
  ok("One that didn't finish counts after ten minutes, not while it may still be going", n([z("PROJ-00451", 20, 0, 0)]) === 1 && n([z("PROJ-00451", 3, 0, 0)]) === 0);
  ok("A test job's zip never counts", n([z("TEST-00451", 60, 1, 1)]) === 0);
  const h = (x) => o.heldFiles([{ held: "A different file is there", stored_at: "x", project_id: "PROJ-00451", ...x }]).length;
  ok("A held file counts; one edited in OneDrive, already told to replace, a test job's, or not there yet doesn't", h({}) === 1 && !h({ held: "Edited in OneDrive after it was filed." }) && !h({ replace_ok_at: "x" }) && !h({ project_id: "TEST-00451" }) && !h({ stored_at: null }));
  ok("A tube counts with parts to cut and no length; not with a length, nothing to cut, or nesting off", o.tubesUnset({ on: true, tubes: [{ stick: null, owed: 4 }, { stick: 240, owed: 4 }, { stick: null, owed: 0 }] }) === 1 && o.tubesUnset({ on: false, tubes: [{ stick: null, owed: 4 }] }) === 0 && o.tubesUnset(null) === 0);
}

(async () => {
  await new Promise(r => server.listen(0, "127.0.0.1", r));
  const base = `http://127.0.0.1:${server.address().port}/shop-floor/office.html`, SHOTS = process.env.SHOTS;
  const q = async (sql, args = []) => (await admin.query(sql, args)).rows;
  const browser = await chromium.launch();
  const LUKE = users.luke.id, sha = "ab".repeat(32);
  const M = { ops: '[data-tab="tasks"]', jobs: '[data-tab="jobs"]', deliveries: '[data-section="deliveries"]', purchasing: '[data-section="purchasing"]', inventory: '[data-section="inventory"]', lumber: '[data-section="lumber"]',
    metal: '[data-section="metal"]', data: '[data-section="pace"]', handoff: '[data-section="drop"]', onedrive: '[data-tab="photos"]', feedback: '[data-tab="feedback"]', setup: '[data-tab="setup"]' };
  let s = await session(browser, users.luke), p = s.p;
  const load = async () => { await p.goto(base); await p.waitForSelector(".menu [data-tab]", { timeout: 15000 }); await p.waitForFunction(() => /Due in the next 90 days/.test(document.getElementById("app").innerText), null, { timeout: 15000 }); await sleep(700); };
  const all = async () => Object.fromEntries((await Promise.all(Object.entries(M).map(async ([k, sel]) => [k, await p.$eval(`.leftmenu ${sel} .badge`, e => e.textContent).catch(() => null)]))).filter(([, v]) => v !== null));
  const reach = async (k, v) => { await p.waitForFunction(([sel, v]) => ((document.querySelector(`.leftmenu ${sel} .badge`) || {}).textContent || null) === v, [M[k], v], { timeout: 12000 }).catch(() => {}); const a = await all(); return (a[k] === undefined ? null : a[k]) === v; };
  const frame = async (file, sel) => { for (let i = 0; i < 60; i++) { const f = p.frames().find(f => f.url().includes(file)); if (f && await f.$(sel).catch(() => null)) return f; await sleep(250); } throw new Error(`${file} never showed ${sel}`); };

  // everything switched on, and nothing waiting anywhere
  await q("select lab_allow('luke@example.com')"); await q("select metal_nest_switch(true)"); await q("update lumber_switches set is_on = true");
  await q("update jobs set handed_off = true, monday_stages = monday_stages - 'metal'"); await q("delete from supply_requests");
  await q("delete from feedback_closes"); await q("delete from feedback");
  await q("update inv_months set status = 'closed'");
  // Inventory's own list, emptied and filled by hand: what puts a line on it is inventory.sql's, checked there
  await q("create table test_needs (kind text, month_end date, list_key text, name text, text text)"); await q("grant select on test_needs to authenticated");
  await q("drop view v_inv_needs"); await q("create view v_inv_needs as select * from test_needs"); await q("grant select on v_inv_needs to authenticated");
  await q("create table test_flags (kind text, item_id uuid, name text, on_date date, text text)"); await q("grant select on test_flags to authenticated");
  await q("drop view v_lumber_flags"); await q("create view v_lumber_flags as select * from test_flags"); await q("grant select on v_lumber_flags to authenticated");
  await load();
  let a = await all();
  delete a.ops; delete a.onedrive;                                                    // the save has never run on this database: that is a wait of its own, below
  ok("Nothing waiting: no page has a number", JSON.stringify(a) === "{}", JSON.stringify(a));

  // one of everything
  const job = (await q("select id from jobs where project_id = 'PROJ-00418'"))[0].id;
  const went = (await q("insert into loadouts (client_id, job_id, kind, scheduled_for, completed_at) values (gen_random_uuid(), $1, 'delivery', now() - interval '1 day', now()) returning id", [job]))[0].id;
  const rest = (await q("insert into loadouts (client_id, job_id, kind) values (gen_random_uuid(), $1, 'delivery') returning id", [job]))[0].id;
  await q("insert into trip_parts (loadout_id, rest_id, reason, went_pieces, left_pieces) values ($1, $2, 'Site not ready', '{1:1}', '{1:2}')", [went, rest]);
  await q("insert into test_needs values ('late', current_date, 'metal', 'Metal', 'Metal count isn''t in yet'), ('close', current_date, null, null, 'Close the month')");
  await q("insert into test_flags values ('out', null, 'Maple 6/4', current_date, 'Sam: out of Maple 6/4'), ('no_range', null, 'Ash 6/4', current_date, 'Ash has no bundle range'), ('reorder', null, 'Maple 6/4', null, 'Reorder long stock')");
  await q("insert into metal_tubes (material_name, stick_length_in) values ('2x2x11GA', null), ('1x1x14GA', 240), ('3x3x11GA', null)");
  const mf = (await q(`insert into machine_files (project_id, item_id, part, rev, machine, uploaded_by, sha256, size_bytes, path, file_name, stored_at, picked_up_at) values ('PROJ-00418', 'TA-01', 'Leg', 1, 'bendtech', $1, $2, 10, 'bendtech/x', 'PROJ-00418_TA-01_Leg_r1.btdp', now(), now()) returning id`, [LUKE, sha]))[0].id;
  await q(`insert into metal_parts (project_id, item_id, part, file_id, file_name, rev, sha256, part_name, material_name, length_in, qty_needed, plain, labelled, read_by_name) values ('PROJ-00418', 'TA-01', 'Leg', $1, 'x.btdp', 1, $2, 'Leg', '2x2x11GA', 28, 4, false, false, 'Dragon')`, [mf, sha]);
  const drop = async (name, pid, days, fin, probs) => (await q(`insert into zip_drops (project_id, zip_name, format, contents, dropped_by, dropped_at, finished_at, summary) values ($1, $2, 4, '{}', $3, now() - make_interval(days => $4), $5, $6) returning id`, [pid, name, LUKE, days, fin ? new Date() : null, JSON.stringify({ problems: probs })]))[0].id;
  const z1 = await drop("PROJ-00418.zip", "PROJ-00418", 1, true, ["Production/x.pdf wasn't parked"]);
  await drop("PROJ-00099.zip", "PROJ-00099", 2, true, ["old trouble"]); await drop("PROJ-00099 r2.zip", "PROJ-00099", 1, true, []);      // dropped again, fine
  await drop("PROJ-00501.zip", "PROJ-00501", 30, true, ["a month ago"]);                                                                    // long past
  const park = (name, held, extra = "") => q(`insert into parked_files (drop_id, place, rel_path, what, size_bytes, sha256, zip_path, stored_at, held) values ($1, 'library', $2, 'cut sheet', 10, $3, $2, now(), $4) returning id`, [z1, name, sha, held]);
  await park("Database/a.pdf", "A different file with this name is in the library"); await park("Database/b.pdf", null); await park("Database/c.pdf", "Edited in OneDrive after it was filed");
  const note = async (body) => (await q("insert into feedback (client_id, user_id, person_name, page, body) values (gen_random_uuid(), $1, 'Mike', 'index', $2) returning id", [users.mike.id, body]))[0].id;
  await note("Bigger buttons"); await note("The list jumps"); const done = await note("Solved long ago");
  await q("insert into feedback_closes (feedback_id, state, by_name) values ($1, 'solved', 'Luke')", [done]);
  await load(); a = await all();
  const want = { deliveries: "1", inventory: "3", lumber: "1", metal: "1", handoff: "2", feedback: "2" };
  for (const [k, v] of Object.entries(want)) ok(`${k} says ${v}`, a[k] === v, a[k]);
  ok("Jobs, Data and Setup have none, and Purchasing's isn't touched", !a.jobs && !a.data && !a.setup && !a.purchasing, JSON.stringify(a));
  ok("OneDrive says 1: no save has reached both places", a.onedrive === "1", a.onedrive);
  ok("Operations' number is still everything under Needs you", (await p.$eval(".ops .sechead .badge", e => e.textContent)) === a.ops && Number(a.ops) >= (await p.$$(".needs .nrow")).length, a.ops);
  ok("They're the same orange as Operations'", await p.evaluate(() => new Set([...document.querySelectorAll(".leftmenu .badge")].map(e => getComputedStyle(e).backgroundColor)).size === 1));
  if (SHOTS) { await p.screenshot({ path: `${SHOTS}/menu-waits.png` }); }

  // dealt with on its page: the number goes without a reload
  await p.evaluate(() => { window.__same = 1; });
  await p.click(`.leftmenu ${M.deliveries}`);
  let f = await frame("delivery.html", "[data-restoff]"); await f.click("[data-restoff]");
  for (let i = 0; i < 20 && !(await f.$("[data-askyes]")); i++) await sleep(100);
  if (await f.$("[data-askyes]")) await f.click("[data-askyes]");
  ok("Deliveries: the rest marked Not needed, and the number is gone at once", await reach("deliveries", null), JSON.stringify(await all()));
  await p.click(`.leftmenu ${M.metal}`);
  f = await frame("metal.html", '[data-tab="setup"]'); await f.click('[data-tab="setup"]'); await f.fill('[data-tube="2x2x11GA"]', "20 ft"); await f.click('[data-savetube="2x2x11GA"]');
  ok("Metal: the tube given its length, and the number is gone at once", await reach("metal", null), JSON.stringify(await all()));
  await p.click(`.leftmenu ${M.handoff}`);
  f = await frame("drop.html", "[data-replace]"); await f.evaluate(() => document.querySelectorAll("details").forEach(d => { d.open = true; })); await f.click("[data-replace]");
  for (let i = 0; i < 20 && !(await f.$("[data-askyes]")); i++) await sleep(100);
  await f.click("[data-askyes]");
  ok("Project Handoff: the library's copy to be replaced, and 2 is 1", await reach("handoff", "1"), JSON.stringify(await all()));
  await p.click(`.leftmenu ${M.feedback}`); await p.waitForSelector('[data-fbkstate="solved"]', { timeout: 10000 }); await p.click('[data-fbkstate="solved"]');
  ok("Feedback: a note marked Solved, and 2 is 1", await reach("feedback", "1"), JSON.stringify(await all()));
  await q("delete from test_needs"); await p.click(`.leftmenu ${M.inventory}`);
  ok("Inventory: going to the page reads it again (only Ash's bundle range is left)", await reach("inventory", "1"), JSON.stringify(await all()));
  ok("All of that without the office page reloading", await p.evaluate(() => window.__same === 1));

  // a phone
  await p.setViewportSize({ width: 390, height: 800 }); await sleep(400);
  ok("On a phone, More has a dot while a page under it has a number, and nothing runs off the side", !!(await p.$(".bottombar [data-menu] .badge.dot")) && await p.evaluate(() => document.documentElement.scrollWidth <= innerWidth));
  if (SHOTS) await p.screenshot({ path: `${SHOTS}/menu-waits-phone.png` });
  ok("No page errors", !s.errs.length, s.errs.join(" | ")); await s.ctx.close();

  // Julia: Deliveries only, with its number
  await q("update loadouts set voided_at = null where id = $1", [rest]);
  await q("insert into auth.users (id, email) select gen_random_uuid(), 'julia@example.com' where not exists (select 1 from auth.users where email = 'julia@example.com')");
  await q("select set_person('julia@example.com', 'Julia R', 'supervisor', '{finishing}')");
  await q("update profiles set schedules_deliveries = true where id = (select id from auth.users where email = 'julia@example.com')");
  s = await session(browser, { id: (await q("select id from auth.users where email = 'julia@example.com'"))[0].id, email: "julia@example.com" }); p = s.p;
  await p.goto(base); await p.waitForSelector(".leftmenu .mitem", { timeout: 15000 });
  ok("Julia: Deliveries says 1", await reach("deliveries", "1"), JSON.stringify(await all()));
  ok("Julia: no other page, and no errors", (await p.$$(".leftmenu .mitem")).length === 1 && !s.errs.length, s.errs.join(" | ")); await s.ctx.close();

  // David: a manager without the lab has no Project Handoff, and everything else
  s = await session(browser, users.david); p = s.p; await load(); a = await all();
  ok("David: Feedback and Deliveries have theirs; Project Handoff isn't his", a.feedback === "1" && a.deliveries === "1" && !(await p.$(`.leftmenu ${M.handoff}`)) && !s.errs.length, JSON.stringify(a) + s.errs.join(" | "));
  await browser.close(); server.close();
  console.log(`\n${pass} PASS, ${fail} FAIL`); process.exit(fail ? 1 : 0);
})().catch(e => { console.log("FAIL  crashed: " + e.message); process.exit(1); });
