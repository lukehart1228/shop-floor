// 14 Dec: the Lumber tab (lumber.sql's set_lumber_tab() and lumber_tab_shows(); index.html 2026-12-14.1, lumber.html 2026-12-14.1).
// In Chromium through the real test database, as a floor login given the tab, a manager, and the logins it must refuse:
//   set_lumber_tab() gives a floor login the tab and refuses a manager, the Lumber login, a look-up login, a login with no department
//   and an unknown address, and runs only in the SQL Editor; the login keeps its departments;
//   on the tablet app the login gets Lumber first in its list and opens on its own department; Lumber shows the lumber page inside the
//   app (its own title and Sign out hidden, the app's header above it); a pull made there is signed by the login and the name picked;
//   another department hides the page without reloading it (the table in hand stays); a reload on Lumber opens on Lumber;
//   a manager gets Lumber in the Department menu and still opens on Milling; the inventory switch off, or the tab taken away, and the
//   tab is gone (and the lumber page refuses the login); with no signal the app remembers the tab; the offline helper handing the
//   tablet app back inside the frame says the lumber page isn't saved yet and runs no second app; Sign out counts the lumber page's
//   waiting entries and forgets its things; the core: Lumber first, never the home department, and no reload while the page is busy.
//   OLDDB=1 (on TEMPLATE=sync_base_old): with no lumber.sql the same login gets no Lumber tab and its own department works.
//   LIVEPAGE=<an index.html from before 14 Dec>: that page on the new database shows no Lumber tab and works as before.
//   PLAYWRIGHT_BROWSERS_PATH=/opt/pw-browsers TZ=America/Indiana/Indianapolis OUT=/tmp/allpages node test_lumber_tab.js
const fs = require("fs"), http = require("http"), path = require("path");
const OUT = process.env.OUT || "/home/claude/sf/out", REPO = "/home/claude/sf/repo", TESTREPO = "/home/claude/sf/test";
const OLDDB = !!process.env.OLDDB, LIVEPAGE = process.env.LIVEPAGE || "";
let pass = 0, fail = 0;
const ok = (n, c, x = "") => { c ? pass++ : fail++; console.log(`${c ? "PASS" : "FAIL"}  ${n}${x ? "  — " + x : ""}`); };

// ---- the core, from the page itself (no browser) ----
if (!LIVEPAGE) {
  const html = fs.readFileSync(path.join(OUT, "index.html"), "utf8");
  const core = html.slice(html.indexOf("const DEPTS = ["), html.indexOf("/* ---- Inventory (inventory.sql)"));
  const m = new Function("atob", core + "; return { departmentsFor, tabsFor, safeToReload, UPDATE_SAFE_TABS, DEPT_NAME };")(s => Buffer.from(s, "base64").toString());
  const J = JSON.stringify;
  ok("Core: a floor login given the tab gets Lumber first, then its own departments", J(m.departmentsFor({ role: "supervisor", departments: ["milling"], look: [], lumberTab: true })) === J(["lumber", "milling"]));
  ok("Core: without the tab, exactly as before", J(m.departmentsFor({ role: "supervisor", departments: ["milling"], look: [] })) === J(["milling"]));
  ok("Core: a manager with the tab gets Lumber first, then every department", J(m.departmentsFor({ role: "manager", departments: [], lumberTab: true }).slice(0, 2)) === J(["lumber", "milling"]));
  ok("Core: Lumber's only area is the lumber page, and it is called Lumber", J(m.tabsFor("lumber")) === J(["lumber"]) && m.DEPT_NAME.lumber === "Lumber");
  const x = { me: {}, screen: "queue", tab: "lumber", idle: 10 * 60000 };
  ok("Core: the app may reload for a new version on Lumber only when the lumber page says it isn't busy", m.safeToReload({ ...x, frameBusy: false }) && !m.safeToReload({ ...x, frameBusy: true }));
}

(async () => {
  const { chromium } = require("/home/claude/.npm-global/lib/node_modules/playwright");
  const { makeClient, users, admin } = require("./pgsupa");
  const TAB = { id: "1b1b1b1b-0000-4000-8000-000000000031", email: "samtab@example.com" };
  const LUM = { id: "1b1b1b1b-0000-4000-8000-000000000032", email: "lumbertab@example.com" };
  const SALLY = { id: "1b1b1b1b-0000-4000-8000-000000000033", email: "sallytab@example.com" };
  const NODEPT = { id: "1b1b1b1b-0000-4000-8000-000000000034", email: "nodepttab@example.com" };
  const FAKE = (user) => `window.supabase = { createClient: () => {
    const call = (m) => window.__sb(m);
    const builder = (t) => { const calls = []; const p = new Proxy({}, { get(_, k) {
        if (k === "then") return (res, rej) => call({ kind: "from", t, calls }).then(res, rej);
        if (typeof k === "symbol") return undefined;
        return (...a) => { calls.push([k, a]); return p; }; } }); return p; };
    let session = { user: ${JSON.stringify(user)} };
    return { auth: { getSession: async () => ({ data: { session } }), signOut: async () => { session = null; return {}; },
                     onAuthStateChange: () => ({ data: { subscription: { unsubscribe() {} } } }), signInWithPassword: async () => ({ data: null, error: { message: "not here" } }) },
      from: builder, rpc: (fn, args) => ({ then: (res, rej) => call({ kind: "rpc", fn, args }).then(res, rej) }),
      storage: { from: () => ({ download: async () => ({ data: null, error: { message: "not in this test" } }), createSignedUrl: async () => ({ data: null, error: { message: "not in this test" } }) }) } };
  } };`;
  let swapLumber = false;      // the offline helper handing back the tablet app for lumber.html (the lumber page never saved here)
  const server = http.createServer((req, res) => {
    let p = req.url.split("?")[0].replace(/^\/shop-floor/, ""); if (p === "/" || p === "") p = "/index.html";
    if (swapLumber && p === "/lumber.html") p = "/index.html";
    let file = [path.join(OUT, p), path.join(TESTREPO, p), path.join(REPO, p)].find(f => fs.existsSync(f) && fs.statSync(f).isFile());
    if (LIVEPAGE && p === "/index.html") file = LIVEPAGE;
    if (!file) { res.writeHead(404); return res.end(); }
    let body = fs.readFileSync(file);
    if (file.endsWith(".html")) body = Buffer.from(body.toString().replace(/(supabase\.js") integrity="[^"]+"/, "$1"));
    res.writeHead(200, { "Content-Type": file.endsWith(".js") ? "application/javascript" : file.endsWith(".html") ? "text/html" : file.endsWith(".css") ? "text/css" : "application/octet-stream" });
    res.end(body);
  });
  async function session(browser, user, pre) {
    const client = makeClient(user), st = { offline: false, dialogs: [] };
    const ctx = await browser.newContext({ viewport: { width: 1280, height: 800 }, serviceWorkers: "block" });
    if (pre) await ctx.addInitScript((kv) => { if (window === window.top) for (const [k, v] of Object.entries(kv)) localStorage.setItem(k, v); }, pre);
    await ctx.exposeBinding("__sb", async (_, m) => {
      if (st.offline) return { data: null, error: { message: "TypeError: Failed to fetch" } };
      if (m.kind === "rpc") return JSON.parse(JSON.stringify(await client.rpc(m.fn, m.args || {})));
      let b = client.from(m.t); for (const [k, a] of m.calls) b = b[k](...a);
      return JSON.parse(JSON.stringify(await b));
    });
    await ctx.route(/fonts\.(googleapis|gstatic)/, r => r.abort());
    await ctx.route(/cdn\.jsdelivr\.net|unpkg|cdnjs/, r => /supabase-js@/.test(r.request().url())
      ? r.fulfill({ body: FAKE(user), contentType: "application/javascript", headers: { "Access-Control-Allow-Origin": "*" } }) : r.abort());
    const p = await ctx.newPage(); const errs = [];
    p.on("pageerror", e => errs.push(e.message));
    p.on("dialog", d => { st.dialogs.push(d.message()); d.accept(); });
    // 26 Dec: the app asks in its own box; its words are kept with the pop-ups', and it is told yes
    await ctx.exposeBinding("__asked", (_, t) => { st.dialogs.push(t); });
    await ctx.addInitScript(() => new MutationObserver(() => { const y = document.querySelector(".askbox [data-askyes]"); if (y && !y.disabled) { window.__asked(document.querySelector(".askbox").innerText); y.click(); } }).observe(document, { childList: true, subtree: true }));
    return { ctx, p, st, errs };
  }
  const q = async (s, a) => (await admin.query(s, a)).rows;
  const one = async (s, a) => (await q(s, a))[0] || {};
  const sqlErr = async (s, a) => { try { await q(s, a); return ""; } catch (e) { return e.message; } };
  const appText = (p) => p.evaluate(() => (document.getElementById("app") || document.body).innerText.replace(/\s+/g, " "));
  const deptTabs = (p) => p.$$eval("header.top nav.tabs [data-dept]", bs => bs.map(b => b.textContent.trim().replace(/\d+$/, "") + (b.getAttribute("aria-current") === "true" ? "*" : "")));
  const frameOf = (p) => p.frames().find(f => /\/lumber\.html/.test(f.url()));
  const boxShown = (p) => p.evaluate(() => { const b = document.getElementById("lumberBox"); return !!b && !b.hidden && b.getBoundingClientRect().height > 100; });
  const until = async (fn, ms = 10000) => { const t0 = Date.now(); let v; while (Date.now() - t0 < ms) { v = await fn(); if (v) return v; await new Promise(r => setTimeout(r, 200)); } return v; };
  const openApp = async (s, base) => {
    await s.p.goto(`${base}/index.html`);
    await s.p.waitForFunction(() => /Work orders|Lumber/.test((document.getElementById("app") || {}).innerText || ""), null, { timeout: 15000 }).catch(() => {});
    await s.p.waitForTimeout(800);
  };
  try {
    await new Promise(r => server.listen(0, "127.0.0.1", r));
    const base = `http://127.0.0.1:${server.address().port}/shop-floor`;
    const browser = await chromium.launch();
    await q("insert into auth.users (id, email) values ($1, $2), ($3, $4), ($5, $6), ($7, $8) on conflict do nothing",
            [TAB.id, TAB.email, LUM.id, LUM.email, SALLY.id, SALLY.email, NODEPT.id, NODEPT.email]);
    await q("select set_person($1, 'Sam (tab)', 'supervisor', '{milling}')", [TAB.email]);
    // a job waiting for lumber, handed off, its sheets through Milling
    const job = (await one(`insert into jobs (monday_item_id, project_id, name, is_active, phase, delivery_date, handed_off)
      values (-881101, 'PROJ-08811', 'Lumber tab', true, 'In Production', local_today() + 30, true) returning id`)).id;
    const wo = (await one("insert into work_orders (job_id) values ($1) returning id", [job])).id;
    for (const [n, code, w, l] of [[1, "TT-3072-MP", '30"', '72"'], [2, "TT-3660-MP", '36"', '60"']]) {
      const sid = (await one(`insert into sheets (work_order_id, sheet_number, qty, item_code, species, shape, width, length, thickness)
        values ($1, $2, 1, $3, 'Maple', 'Rectangle', $4, $5, '1.25"') returning id`, [wo, n, code, w, l])).id;
      await q("insert into sheet_progress (sheet_id, department, qty_required, qty_done) values ($1, 'milling', 1, 0)", [sid]);
    }

    if (LIVEPAGE && /lumber_tab_shows/.test(fs.readFileSync(LIVEPAGE, "utf8"))) {     // that page has the tab: the page from before is gone
      console.log("SKIP  The page from before 14 Dec on the new database: the page given already has the Lumber tab (it is live)");
      await browser.close(); throw "done";
    }
    if (OLDDB || LIVEPAGE) {
      const s = await session(browser, TAB);
      await openApp(s, base);
      const t = await appText(s.p), tabs = await deptTabs(s.p);
      const who = OLDDB ? "On the old database (no lumber.sql)" : "The page from before 14 Dec on the new database";
      ok(`${who}: the floor login gets no Lumber tab and opens on Milling's work orders, as before`, !tabs.length && /jobs? (ready )?·|Nothing waiting/.test(t) && !(await boxShown(s.p)), tabs.join(",") + " · " + t.slice(0, 100));
      ok(`${who}: no page errors`, s.errs.length === 0, s.errs.slice(0, 3).join(" | "));
      await s.ctx.close(); await browser.close(); throw "done";
    }

    // ---- 1. giving the tab ----
    await q("select set_lumber_login($1)", [LUM.email]);
    await q("insert into profiles (id, full_name, role, departments) values ($1, 'Sally (sales)', 'supervisor', '{}'), ($2, 'No department', 'supervisor', '{}') on conflict do nothing", [SALLY.id, NODEPT.id]);
    await q("select set_look_up($1)", [SALLY.email]);
    const refusals = {
      manager: await sqlErr("select set_lumber_tab($1)", [users.luke.email]), lumber: await sqlErr("select set_lumber_tab($1)", [LUM.email]),
      lookup: await sqlErr("select set_lumber_tab($1)", [SALLY.email]), nodept: await sqlErr("select set_lumber_tab($1)", [NODEPT.email]),
      unknown: await sqlErr("select set_lumber_tab('nobody-at-all@example.com')") };
    ok("set_lumber_tab() refuses a manager (they have it), the Lumber login, a look-up login, a login with no department and an unknown address, each in words",
       /already have the Lumber tab/.test(refusals.manager) && /is the Lumber login/.test(refusals.lumber) && /look-up login/.test(refusals.lookup)
       && /no department of its own/.test(refusals.nodept) && /No login has the address/.test(refusals.unknown), JSON.stringify(refusals).slice(0, 300));
    const off = (await one("select set_lumber_tab($1) as t", [TAB.email])).t;
    ok("…and with the inventory switch off it gives the tab and says it shows once the switch is on", /now has a Lumber tab/.test(off) && /once the inventory switch is on/.test(off), off);
    await q("update lumber_switches set is_on = true");
    const said = (await one("select set_lumber_tab($1) as t", [TAB.email])).t;
    ok("With the switch on it says the tab shows the next time the app is opened; run twice, one row", /now has a Lumber tab on the tablet app, first in its list/.test(said)
       && (await one("select count(*)::int as n from lumber_tabs where user_id = $1", [TAB.id])).n === 1, said);
    const viaApi = await makeClient(users.luke).rpc("set_lumber_tab", { p_email: TAB.email });
    ok("set_lumber_tab() runs only in the SQL Editor (a manager's login is refused)", !!viaApi.error, viaApi.error ? viaApi.error.message : "ran");
    ok("The login keeps its department", JSON.stringify((await one("select departments from profiles where id = $1", [TAB.id])).departments) === JSON.stringify(["milling"]));
    await makeClient(users.luke).rpc("lumber_puller_save", { p_id: null, p_name: "Sam", p_active: true });

    // ---- 2. the tablet app, as the floor login ----
    let s = await session(browser, TAB), p = s.p;
    await openApp(s, base);
    let tabs = await deptTabs(p);
    ok("On the tablet app the login has Lumber first, then Milling, and opens on Milling (its own department)", tabs.join(",") === "Lumber,Milling*", tabs.join(","));
    ok("…with no lumber page showing until Lumber is tapped", !(await boxShown(p)) && /jobs? (ready )?·|Nothing waiting/.test(await appText(p)));
    await p.click('header.top [data-dept="lumber"]');
    ok("Tapping Lumber shows the lumber page below the app's header", await until(() => boxShown(p)) && (await deptTabs(p)).join(",") === "Lumber*,Milling");
    let f = await until(() => frameOf(p));
    await f.waitForSelector("#sheetList button.sh", { timeout: 15000 }).catch(() => {});
    const inner = await f.evaluate(() => document.body.innerText.replace(/\s+/g, " "));
    if (process.env.SHOTS) await p.screenshot({ path: `${process.env.SHOTS}/lumber_tab_list.png` });
    ok("…with the tables waiting for lumber, the job's sheets on it", /Tables to start/i.test(inner) && /TT-3072-MP/.test(inner) && /TT-3660-MP/.test(inner), inner.slice(0, 200));
    const geo = await p.evaluate(() => ({ head: Math.round(document.querySelector("header.top").getBoundingClientRect().bottom), box: Math.round(document.getElementById("lumberBox").getBoundingClientRect().top) }));
    const own = await f.evaluate(() => ({ h1: (() => { const h = document.querySelector("header.top h1"); return h ? getComputedStyle(h).display : "none"; })(),
      signout: !!document.querySelector('[data-act="signout"]'), testbar: !!document.getElementById("sfTestBar") }));
    ok("The app's header stays above it; the lumber page's own title, Sign out and Feedback are left to the app", geo.box >= geo.head && own.h1 === "none" && !own.signout && !own.testbar, JSON.stringify({ ...geo, ...own }));
    // a pull, signed by the login and the name picked
    await f.selectOption("#puller", { label: "Sam" }); await f.waitForTimeout(300);
    await f.click("#sheetList button.sh:nth-child(1)"); await f.waitForTimeout(600);
    const lid = await f.$eval(".cl:not(.fin)", e => e.dataset.line).catch(() => null);
    if (lid) { await f.fill(`[data-w="${lid}"]`, "20"); await f.click(`[data-act="pulled"][data-l="${lid}"]`); }
    await p.waitForTimeout(400); if (process.env.SHOTS) await p.screenshot({ path: `${process.env.SHOTS}/lumber_tab_cutlist.png` });
    const row = await until(async () => (await q("select by_name, puller_name, board_feet from lumber_pulls where kind = 'pull' and voided_at is null order by pulled_at desc limit 1"))[0], 8000);
    ok("A pull made there is saved, signed by the login (Sam (tab)) and the name picked (Sam)", !!lid && row && row.by_name === "Sam (tab)" && row.puller_name === "Sam" && Number(row.board_feet) > 0,
       row ? JSON.stringify(row) : "no row");
    await f.evaluate(() => { window.__stillHere = "yes"; });
    await p.click('header.top [data-dept="milling"]'); await p.waitForTimeout(800);
    ok("Milling hides the lumber page and shows Milling's work orders", !(await boxShown(p)) && /jobs? (ready )?·|Nothing waiting/.test(await appText(p)) && (await deptTabs(p)).join(",") === "Lumber,Milling*");
    await p.click('header.top [data-dept="lumber"]'); await p.waitForTimeout(500);
    f = frameOf(p);
    const kept = await f.evaluate(() => ({ here: window.__stillHere, cut: !!document.querySelector(".cl") }));
    ok("Back on Lumber, the same page is there, not reloaded, with the table still in hand", await boxShown(p) && kept.here === "yes" && kept.cut, JSON.stringify(kept));
    await p.reload(); await p.waitForTimeout(2500);
    ok("A reload on Lumber opens on Lumber again", (await deptTabs(p)).join(",") === "Lumber*,Milling" && await until(() => boxShown(p)));
    ok("No page errors on the tablet app", s.errs.length === 0, s.errs.slice(0, 3).join(" | "));
    // Sign out: the lumber page's waiting entries counted, its things forgotten
    await p.click('header.top [data-dept="milling"]'); await p.waitForTimeout(600);
    await p.evaluate(() => { localStorage.setItem("sfl_outbox", JSON.stringify([{ id: "x" }])); localStorage.setItem("sfl_puller", JSON.stringify("someone")); });
    await p.click("[data-signout]"); await p.waitForTimeout(1200);
    const left = await p.evaluate(() => ["sfl_outbox", "sfl_puller", "sfl_inhand"].filter(k => localStorage.getItem(k) !== null));
    ok("Sign out asks first when the lumber page has entries waiting, then forgets the lumber page's things", s.st.dialogs.some(d => /haven't sent yet/.test(d)) && !left.length && !(await p.$("#lumberBox iframe")),
       s.st.dialogs.join(" | ") + " · left " + left.join(","));
    await s.ctx.close();

    // ---- 3. a manager ----
    s = await session(browser, users.luke); p = s.p;
    await openApp(s, base);
    await p.click("[data-deptmenu]").catch(() => {}); await p.waitForTimeout(300);
    const items = await p.$$eval(".deptmenu [data-dept]", bs => bs.map(b => b.textContent.trim()));
    ok("A manager has Lumber first in the Department menu, and still opens on a floor department", items[0] === "Lumber" && /Milling|CNC|Sanding/.test(await p.$eval(".deptbtn", b => b.textContent)), items.slice(0, 3).join(","));
    await s.ctx.close();

    // ---- 4. switch off, tab taken away, no signal, the offline helper ----
    await q("update lumber_switches set is_on = false where key = 'inventory'");
    s = await session(browser, TAB); await openApp(s, base);
    ok("With the inventory switch off, the login has no Lumber tab (live's tablets don't change until lumber is turned on)", !(await deptTabs(s.p)).length && /jobs? (ready )?·|Nothing waiting/.test(await appText(s.p)));
    await s.ctx.close();
    await q("update lumber_switches set is_on = true where key = 'inventory'");
    const gone = (await one("select set_lumber_tab($1, false) as t", [TAB.email])).t;
    s = await session(browser, TAB); await openApp(s, base);
    const refused = await makeClient(TAB).rpc("lumber_data", {});
    ok("Taken away (set_lumber_tab(…, false)), the tab is gone and the lumber page refuses the login", /no longer has the Lumber tab/.test(gone) && !(await deptTabs(s.p)).length && !!refused.error, gone);
    await s.ctx.close();
    await q("select set_lumber_tab($1)", [TAB.email]);
    const me = { id: TAB.id, email: TAB.email, name: "Sam (tab)", role: "supervisor", departments: ["milling"], is_test: false, look: [], lumberTab: true };
    s = await session(browser, TAB, { sf_me: JSON.stringify(me), sf_dept: JSON.stringify("milling") });
    s.st.offline = true;
    await s.p.goto(`${base}/index.html`); await s.p.waitForTimeout(2500);
    ok("With no signal the app remembers the login has the Lumber tab", (await deptTabs(s.p)).join(",") === "Lumber,Milling*", (await deptTabs(s.p)).join(","));
    await s.ctx.close();
    swapLumber = true;
    s = await session(browser, TAB); await openApp(s, base);
    await s.p.click('header.top [data-dept="lumber"]'); await s.p.waitForTimeout(2500);
    f = frameOf(s.p);
    const fb = f ? await f.evaluate(() => document.body.innerText.replace(/\s+/g, " ")) : "";
    ok("Handed the tablet app inside the frame (the lumber page never saved here), it says so and runs no second app", /isn't saved on this tablet yet/.test(fb) && !/PRODUCTION/.test(fb), fb.slice(0, 160));
    swapLumber = false;
    await s.ctx.close();
    await browser.close();
  } catch (e) { if (e !== "done") ok("the run finished", false, e && e.stack || String(e)); }
  server.close(); await admin.end().catch(() => {});
  console.log(`\n${pass} PASS, ${fail} FAIL`); process.exit(fail ? 1 : 0);
})();
