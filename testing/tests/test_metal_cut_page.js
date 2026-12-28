// 14 Dec: Metal-Cut on the tablet app (index.html 2026-12-14.2, machine.html 2026-12-14.2, metal_cut.sql), in Chromium through
// the real database as the Metal-Cut login (made by set_metal_cut_login()), Willie (Metal) and Luke (a manager):
//   the Metal-Cut login opens on Metal-Cut with Work orders, Files, Nest, Recently completed, Tasks, Issues and Supplies; its
//   queue holds the job Monday says is Ready for cut and not the one at Work Order Received; the Dragon's count beside the job,
//   its sheet and on the sheet's page; counting a sheet; Files and Nest are the Machine files page inside the app (no header,
//   no Sign out, no tab strip of its own), kept while another tab shows (no reload); Willie's Metal has Ready / All and the
//   pieces Metal-Cut counted, a sheet not counted waiting on Metal-Cut; Luke has Metal-Cut just before Metal in the Department
//   menu; switched off: no Metal-Cut for Luke, no Ready / All for Willie; machine.html opened on its own as the Metal-Cut login
//   is the Bend-Tech's page; the core (departmentsFor, tabsFor, DEPT_NAME).
//   OLDDB=1 (on TEMPLATE=sync_base_old): Willie's Metal and Luke's menu as before, no errors.
//   LIVEPAGE=<live's index.html>: that page on the new database with Metal-Cut on: Willie's Metal works, no errors.
//   SHOTS=<folder>: a screenshot of Metal-Cut's queue, a job, Files, and Willie's Metal.
//   PLAYWRIGHT_BROWSERS_PATH=/opt/pw-browsers TZ=America/Indiana/Indianapolis OUT=/tmp/allpages node test_metal_cut_page.js
const fs = require("fs"), http = require("http"), path = require("path");
const OUT = process.env.OUT || "/home/claude/sf/out", REPO = "/home/claude/sf/repo", TESTREPO = "/home/claude/sf/test";
const OLDDB = !!process.env.OLDDB, LIVEPAGE = process.env.LIVEPAGE || "", SHOTS = process.env.SHOTS || "";
let pass = 0, fail = 0;
const ok = (n, c, x = "") => { c ? pass++ : fail++; console.log(`${c ? "PASS" : "FAIL"}  ${n}${x ? "  — " + x : ""}`); };

// ---- the core, from the page itself (no browser) ----
if (!LIVEPAGE && !OLDDB) {
  const html = fs.readFileSync(path.join(OUT, "index.html"), "utf8");
  const core = html.slice(html.indexOf("const DEPTS = ["), html.indexOf("/* ---- Inventory (inventory.sql)"));
  const m = new Function("atob", core + "; return { departmentsFor, tabsFor, DEPT_NAME, PAST_DEPTS, HANDOFF_DEPTS };")(s => Buffer.from(s, "base64").toString());
  const J = JSON.stringify, mgr = (on) => m.departmentsFor({ role: "manager", departments: [], mc: { on } });
  ok("Core: the Metal-Cut login has Metal-Cut and nothing else", J(m.departmentsFor({ role: "supervisor", departments: ["metal_cut"], look: [] })) === J(["metal_cut"]));
  ok("Core: a manager has Metal-Cut just before Metal only while it is switched on", !mgr(false).includes("metal_cut") && mgr(true).indexOf("metal_cut") === mgr(true).indexOf("metal") - 1);
  ok("Core: Metal-Cut's areas: Work orders, Files and Nest (for the Bend-Tech's files), Recently completed, Tasks, Issues, Supplies",
     J(m.tabsFor("metal_cut", { files: true, nest: true })) === J(["work", "files", "nest", "past", "tasks", "issues", "supplies"])
     && J(m.tabsFor("metal_cut", { files: true, nest: false })) === J(["work", "files", "past", "tasks", "issues", "supplies"])
     && J(m.tabsFor("metal_cut", {})) === J(["work", "past", "tasks", "issues", "supplies"]) && J(m.tabsFor("metal")) === J(["work", "past", "tasks", "issues", "supplies"]));
  ok("Core: it is called Metal-Cut, has Recently completed and waits for Monday", m.DEPT_NAME.metal_cut === "Metal-Cut" && m.PAST_DEPTS.includes("metal_cut") && m.HANDOFF_DEPTS.includes("metal_cut"));
}

(async () => {
  const { chromium } = require("/home/claude/.npm-global/lib/node_modules/playwright");
  const { makeClient, users, admin } = require("./pgsupa");
  const MC = { id: "1f1f1f1f-2222-4000-8000-000000000001", email: "metalcut-page@example.com" };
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
  const server = http.createServer((req, res) => {
    let p = req.url.split("?")[0].split("#")[0].replace(/^\/shop-floor/, ""); if (p === "/" || p === "") p = "/index.html";
    let file = [path.join(OUT, p), path.join(TESTREPO, p), path.join(REPO, p)].find(f => fs.existsSync(f) && fs.statSync(f).isFile());
    if (LIVEPAGE && p === "/index.html") file = LIVEPAGE;
    if (!file) { res.writeHead(404); return res.end(); }
    let body = fs.readFileSync(file);
    if (file.endsWith(".html")) body = Buffer.from(body.toString().replace(/(supabase\.js") integrity="[^"]+"/, "$1"));
    res.writeHead(200, { "Content-Type": file.endsWith(".js") ? "application/javascript" : file.endsWith(".html") ? "text/html" : file.endsWith(".css") ? "text/css" : "application/octet-stream" });
    res.end(body);
  });
  async function session(browser, user) {
    const client = makeClient(user);
    const ctx = await browser.newContext({ viewport: { width: 1280, height: 900 }, serviceWorkers: "block" });
    await ctx.exposeBinding("__sb", async (_, m) => {
      if (m.kind === "rpc") return JSON.parse(JSON.stringify(await client.rpc(m.fn, m.args || {})));
      let b = client.from(m.t); for (const [k, a] of m.calls) b = b[k](...a);
      return JSON.parse(JSON.stringify(await b));
    });
    await ctx.route(/fonts\.(googleapis|gstatic)/, r => r.abort());
    await ctx.route(/cdn\.jsdelivr\.net|unpkg|cdnjs/, r => /supabase-js@/.test(r.request().url())
      ? r.fulfill({ body: FAKE(user), contentType: "application/javascript", headers: { "Access-Control-Allow-Origin": "*" } }) : r.abort());
    const p = await ctx.newPage(); const errs = [];
    p.on("pageerror", e => errs.push(e.message));
    p.on("dialog", d => d.accept()); if (require("./pgsupa").yesOnPage) await require("./pgsupa").yesOnPage(p);
    return { ctx, p, errs };
  }
  const q = async (s, a) => (await admin.query(s, a)).rows;
  const one = async (s, a) => (await q(s, a))[0] || {};
  const appText = (p) => p.evaluate(() => (document.getElementById("app") || document.body).innerText.replace(/\s+/g, " "));
  const shot = async (p, name) => { if (SHOTS) { fs.mkdirSync(SHOTS, { recursive: true }); await p.screenshot({ path: path.join(SHOTS, name + ".png") }); } };
  const until = async (fn, ms = 10000) => { const t0 = Date.now(); let v; while (Date.now() - t0 < ms) { v = await fn(); if (v) return v; await new Promise(r => setTimeout(r, 200)); } return v; };
  const openApp = async (s, base, page = "index.html") => {
    await s.p.goto(`${base}/${page}`);
    await s.p.waitForFunction(() => /pieces? (left|ready)|Nothing waiting|Machine files|Get files|Bend-Tech|department/i.test(document.body.innerText || ""), null, { timeout: 15000 }).catch(() => {});
    await s.p.waitForTimeout(1200);
  };
  const subtabs = (p) => p.$$eval(".rail [data-tab] > span:not(.badge), .qseg [data-tab]", bs => bs.map(b => b.childNodes[0].textContent.trim()));      // 26 Dec: the rail, and Finished beside the filter
  const menu = async (p) => { await p.click("[data-deptmenu]").catch(() => {}); await p.waitForTimeout(300);
    const items = await p.$$eval(".deptmenu [data-dept]", bs => bs.map(b => b.textContent.trim())).catch(() => []);
    await p.click("[data-dmclose]").catch(() => {}); return items; };
  const upload = (pid, sheets) => q("select upload_work_order($1::jsonb)", [JSON.stringify({ project_id: pid, project_name: "Metal-Cut page " + pid, sheets })]);
  const sheet = (n, code, qty, depts) => ({ sheet_number: n, qty, item_code: code, species: "Ash", shape: "Rectangle", width: '30"', length: '60"', departments: depts });
  try {
    await new Promise(r => server.listen(0, "127.0.0.1", r));
    const base = `http://127.0.0.1:${server.address().port}/shop-floor`;
    const browser = await chromium.launch();

    if (OLDDB || LIVEPAGE) {
      if (LIVEPAGE) {
        await q("select metal_cut_switch(true)");
        await upload("PROJ-08831", [sheet(1, "MC-01", 4, ["metal", "assembly_qc"])]);
        await q(`update jobs set monday_item_id = -883101, is_active = true, phase = 'In Production', delivery_date = local_today() + 30, handed_off = true, monday_stages = '{"metal": "Ready for cut"}' where project_id = 'PROJ-08831'`);
      }
      const who = OLDDB ? "On the old database (no metal_cut.sql)" : "Live's page on the new database with Metal-Cut on";
      const w = await session(browser, users.willie); await openApp(w, base);
      const t = await appText(w.p);
      ok(`${who}: Willie's Metal opens on its work orders`, /Metal/.test(t) && /jobs? (ready )?·|Nothing waiting/.test(t), t.slice(0, 120));
      ok(`${who}: no page errors for Willie`, w.errs.length === 0, w.errs.slice(0, 3).join(" | "));
      if (OLDDB) {
        const l = await session(browser, users.luke); await openApp(l, base);
        const items = await menu(l.p);
        ok(`${who}: Luke's Department menu has no Metal-Cut`, items.length > 3 && !items.includes("Metal-Cut"), items.join(","));
        ok(`${who}: no page errors for Luke`, l.errs.length === 0, l.errs.slice(0, 3).join(" | "));
      }
      await browser.close(); throw "done";
    }

    // ---- setup: the login, the switches, two jobs, a Dragon part file and its count
    await q("insert into auth.users (id, email) values ($1, $2) on conflict do nothing", [MC.id, MC.email]);
    await q("select set_metal_cut_login($1)", [MC.email]);
    await q("select metal_nest_switch(true)"); await q("select metal_cut_switch(true)");
    await upload("PROJ-08831", [sheet(1, "MC-01", 4, ["metal", "assembly_qc"]), sheet(2, "MC-02", 2, ["metal"])]);
    await upload("PROJ-08832", [sheet(1, "MC-09", 1, ["metal"])]);
    await q(`update jobs set monday_item_id = -883101, is_active = true, phase = 'In Production', delivery_date = local_today() + 30, handed_off = false, monday_stages = '{"metal": "Ready for cut"}' where project_id = 'PROJ-08831'`);
    await q(`update jobs set monday_item_id = -883201, is_active = true, phase = 'In Production', delivery_date = local_today() + 20, handed_off = true, monday_stages = '{"metal": "Work Order Received"}' where project_id = 'PROJ-08832'`);
    const fid = (await one(`insert into machine_files (project_id, item_id, part, machine, rev, file_name, path, size_bytes, sha256, uploaded_by, stored_at)
      values ('PROJ-08831', 'MC-01', 'Leg', 'bendtech', 1, 'PROJ-08831_MC-01_Leg_r1.btdp', 'bendtech/mcpage1', 1000, repeat('f6', 32), $1, now()) returning id`, [users.luke.id])).id;
    await q("insert into metal_tubes (material_name) values ('MC page tube') on conflict do nothing");
    await q(`insert into metal_parts (project_id, item_id, part, file_id, file_name, rev, sha256, part_name, material_name, length_in, qty_needed, plain, labelled, read_by_name, hand_n)
      values ('PROJ-08831', 'MC-01', 'Leg', $1, 'PROJ-08831_MC-01_Leg_r1.btdp', 1, repeat('f6', 32), 'Leg', 'MC page tube', 29, 8, true, false, 'test', 3)`, [fid]);

    // ---- 1. the Metal-Cut login on the tablet app
    const s = await session(browser, MC); await openApp(s, base);
    let t = await appText(s.p);
    const st = await subtabs(s.p);
    ok("The Metal-Cut login opens on Metal-Cut with Work, Files, Nest, Tasks, Issues, Supplies and Finished",
       /Metal-Cut/.test(t) && JSON.stringify(st) === JSON.stringify(["Work", "Files", "Nest", "Tasks", "Issues", "Supplies", "Finished"]), st.join(",") + " · " + t.slice(0, 80));
    ok("Its queue has the job Monday says is Ready for cut, not the one at Work Order Received (counted as 1 not ready for cut yet)", /PROJ-08831/.test(t) && !/PROJ-08832/.test(t) && /1 not ready for cut yet/.test(t), t.slice(0, 200));
    t = await until(async () => { const x = await appText(s.p); return /Dragon: 3 of 8 parts cut/.test(x) && x; }) || await appText(s.p);
    await shot(s.p, "1-metal-cut-queue");
    ok("The job's row has the Dragon's count: Dragon: 3 of 8 parts cut", /Dragon: 3 of 8 parts cut/.test(t), t.slice(0, 240));
    await s.p.click('[data-job]'); await s.p.waitForTimeout(500);
    t = await appText(s.p);
    ok("On the job, sheet 1 (MC-01) has the Dragon's count and sheet 2, with no part files, has none", (t.match(/Dragon: 3 of 8 parts cut/g) || []).length === 1 && /MC-02/.test(t), t.slice(0, 260));
    await shot(s.p, "2-metal-cut-job");
    await s.p.click('[data-sheet]'); await s.p.waitForTimeout(500);
    t = await appText(s.p);
    ok("The sheet's page lists its Dragon parts: Leg 3 of 8", /Dragon parts for this sheet: 3 of 8 cut/.test(t) && /Leg: 3 of 8/.test(t), t.slice(0, 300));
    await s.p.click('[data-step="1"]'); await s.p.waitForTimeout(200); await s.p.click('[data-step="1"]');
    const pc = (await one(`select c.id from sheet_progress c join sheets sh on sh.id = c.sheet_id join work_orders w on w.id = sh.work_order_id and w.is_current
      join jobs j on j.id = w.job_id where j.project_id = 'PROJ-08831' and sh.sheet_number = 1 and c.department = 'metal_cut'`)).id;
    const counted = await until(async () => (await one("select qty_done from sheet_progress where id = $1", [pc])).qty_done === 2, 12000);
    ok("Counting the sheet on Metal-Cut: 2 of 4 reach the database", !!counted, String((await one("select qty_done from sheet_progress where id = $1", [pc])).qty_done));

    // ---- 2. Files and Nest: the Machine files page inside the app
    await s.p.click('[data-back]').catch(() => {}); await s.p.waitForTimeout(300); await s.p.click('[data-back]').catch(() => {}); await s.p.waitForTimeout(300);
    await s.p.click('[data-tab="files"]');
    const fr = await until(async () => s.p.frames().find(f => /\/machine\.html\?embed=1/.test(f.url())));
    const shown = () => s.p.evaluate(() => { const b = document.getElementById("machineBox"); return !!b && !b.hidden && b.getBoundingClientRect().height > 200; });
    let ftxt = fr ? await until(async () => { const x = await fr.evaluate(() => document.body.innerText).catch(() => ""); return /Waiting for this machine/.test(x) && x; }, 12000) : "";
    const chrome = fr ? await fr.evaluate(() => ({ header: getComputedStyle(document.querySelector("body>header")).display, tabs: getComputedStyle(document.getElementById("tabs")).display,
      signout: getComputedStyle(document.getElementById("signOutBtn")).display })).catch(() => ({})) : {};
    ok("Files shows the Machine files page inside the app, below the tabs, with the Bend-Tech's file waiting",
       !!fr && await shown() && /Waiting for this machine \(1\)/.test(ftxt || "") && /PROJ-08831_MC-01_Leg_r1\.btdp/.test(ftxt || ""), (ftxt || "").slice(0, 160));
    await shot(s.p, "3-metal-cut-files");
    ok("Inside the app the page has no header, no Sign out and no tab strip of its own", chrome.header === "none" && chrome.tabs === "none" && chrome.signout === "none", JSON.stringify(chrome));
    if (fr) await fr.evaluate(() => { window.__mark = "kept"; });
    await s.p.click('[data-tab="nest"]'); await s.p.waitForTimeout(800);
    const nestShown = fr ? await fr.evaluate(() => !document.getElementById("nestArea").hidden && document.getElementById("filesArea").hidden).catch(() => false) : false;
    ok("Nest shows the page's Nest, in the same frame", nestShown && await shown());
    await s.p.click('[data-tab="work"]'); await s.p.waitForTimeout(500);
    const hidden = !(await shown());
    await s.p.click('[data-tab="files"]'); await s.p.waitForTimeout(500);
    const mark = fr ? await fr.evaluate(() => window.__mark).catch(() => null) : null;
    ok("Work orders hides it; Files again shows the same page, not reloaded", hidden && mark === "kept" && await shown(), `hidden ${hidden}, mark ${mark}`);
    ok("No page errors for the Metal-Cut login", s.errs.length === 0, s.errs.slice(0, 3).join(" | "));

    // ---- 3. Willie's Metal waits on Metal-Cut
    const w = await session(browser, users.willie); await openApp(w, base);
    t = await appText(w.p);
    const seg = await w.p.$(".qseg");
    const rd = await w.p.evaluate(() => { const r = [...document.querySelectorAll(".qrow")].find(x => /PROJ-08831/.test(x.innerText)); return r && (r.querySelector(".rd") || {}).innerText; });
    ok("Willie's Metal has Ready / All, and the job shows 2 pieces ready (what Metal-Cut counted)", !!seg && /Ready/.test(await seg.innerText()) && rd === "2", `ready ${rd} · ` + t.slice(0, 260));
    await w.p.click('button.qrow[data-job]:has-text("PROJ-08831")'); await w.p.waitForTimeout(500);
    t = await appText(w.p);
    ok("On the job, the sheet Metal-Cut hasn't counted waits on Metal-Cut", /Metal-Cut/.test(t), t.slice(0, 300));
    await shot(w.p, "4-metal-job-waits-on-metal-cut");
    ok("No page errors for Willie", w.errs.length === 0, w.errs.slice(0, 3).join(" | "));

    // ---- 4. Luke's Department menu
    const l = await session(browser, users.luke); await openApp(l, base);
    let items = await menu(l.p);
    ok("Luke has Metal-Cut just before Metal in the Department menu", items.indexOf("Metal-Cut") >= 0 && items.indexOf("Metal-Cut") === items.indexOf("Metal") - 1, items.join(","));

    // ---- 5. machine.html on its own as the Metal-Cut login
    const mo = await session(browser, MC); await openApp(mo, base, "machine.html");
    const mt = await until(async () => { const x = await mo.p.evaluate(() => document.body.innerText); return /Waiting for this machine/.test(x) && x; }, 12000) || "";
    ok("machine.html opened on its own as the Metal-Cut login is the Bend-Tech's page, with its header and Sign out", /Bend-Tech \(Dragon\)/.test(mt) && /Sign out/.test(mt) && /Waiting for this machine \(1\)/.test(mt), mt.slice(0, 160));
    ok("No page errors on machine.html", mo.errs.length === 0, mo.errs.slice(0, 3).join(" | "));

    // ---- 6. switched off
    await q("select metal_cut_switch(false)");
    const l2 = await session(browser, users.luke); await openApp(l2, base);
    items = await menu(l2.p);
    const w2 = await session(browser, users.willie); await openApp(w2, base);
    ok("Switched off: Luke has no Metal-Cut; Willie's Metal has no Ready / All", items.length > 3 && !items.includes("Metal-Cut") && !(await w2.p.$('.qseg [data-qmode="ready"]')), items.join(","));
    ok("No page errors after switching off", l2.errs.length === 0 && w2.errs.length === 0, [...l2.errs, ...w2.errs].slice(0, 3).join(" | "));
    await browser.close();
  } catch (e) { if (e !== "done") { console.log("FAIL  The test ran to the end  — " + (e && e.stack || e)); fail++; } }
  server.close(); await admin.end().catch(() => {});
  console.log(`\n${pass} PASS, ${fail} FAIL`);
  process.exit(fail ? 1 : 0);
})();
