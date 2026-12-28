// 12 Dec: index.html sends the Lumber login to the lumber page (lumber pulls build 1). In Chromium through the real test database:
//   the Lumber login (no floor department, marked by set_lumber_login()) opening the tablet app lands on lumber.html;
//   a floor supervisor and a manager stay on the tablet app as before; a login with no department that isn't the Lumber login
//   still gets the department message; with no signal the tablet app remembers the login is the Lumber login; and when the
//   offline helper hands the tablet app back for lumber.html (the lumber page never saved here), it says so and doesn't loop.
//   OLDDB=1 (on TEMPLATE=sync_base_old): with no lumber.sql, the same login gets the department message, as before.
//   PLAYWRIGHT_BROWSERS_PATH=/opt/pw-browsers TZ=America/Indiana/Indianapolis OUT=/tmp/allpages node test_lumber_login.js
const fs = require("fs"), http = require("http"), path = require("path");
const OUT = process.env.OUT || "/home/claude/sf/out", REPO = "/home/claude/sf/repo";
const OLDDB = !!process.env.OLDDB;
let pass = 0, fail = 0;
const ok = (n, c, x = "") => { c ? pass++ : fail++; console.log(`${c ? "PASS" : "FAIL"}  ${n}${x ? "  — " + x : ""}`); };

(async () => {
  const { chromium } = require("/home/claude/.npm-global/lib/node_modules/playwright");
  const { makeClient, users, admin } = require("./pgsupa");
  const LUM = { id: "1b1b1b1b-0000-4000-8000-000000000021", email: "lumber2@example.com" };
  const NODEPT = { id: "1b1b1b1b-0000-4000-8000-000000000022", email: "nodept@example.com" };
  const FAKE = (user) => `window.supabase = { createClient: () => {
    const call = (m) => window.__sb(m);
    const builder = (t) => { const calls = []; const p = new Proxy({}, { get(_, k) {
        if (k === "then") return (res, rej) => call({ kind: "from", t, calls }).then(res, rej);
        if (typeof k === "symbol") return undefined;
        return (...a) => { calls.push([k, a]); return p; }; } }); return p; };
    return { auth: { getSession: async () => ({ data: { session: { user: ${JSON.stringify(user)} } } }), signOut: async () => ({}),
                     onAuthStateChange: () => ({ data: { subscription: { unsubscribe() {} } } }), signInWithPassword: async () => ({ data: null, error: { message: "not here" } }) },
      from: builder, rpc: (fn, args) => call({ kind: "rpc", fn, args }),
      storage: { from: () => ({ download: async () => ({ data: null, error: { message: "not in this test" } }), createSignedUrl: async () => ({ data: null, error: { message: "not in this test" } }) }) } };
  } };`;
  let swapLumber = false;      // serve the tablet app at lumber.html's address, as the offline helper does when the lumber page was never saved
  const server = http.createServer((req, res) => {
    let p = req.url.split("?")[0].replace(/^\/shop-floor/, ""); if (p === "/" || p === "") p = "/index.html";
    if (swapLumber && p === "/lumber.html") p = "/index.html";
    const file = [path.join(OUT, p), path.join(REPO, p)].find(f => fs.existsSync(f) && fs.statSync(f).isFile());
    if (!file) { res.writeHead(404); return res.end(); }
    let body = fs.readFileSync(file);
    if (file.endsWith(".html")) body = Buffer.from(body.toString().replace(/(supabase\.js") integrity="[^"]+"/, "$1"));
    res.writeHead(200, { "Content-Type": file.endsWith(".js") ? "application/javascript" : file.endsWith(".css") ? "text/css" : file.endsWith(".html") ? "text/html" : "application/octet-stream" });
    res.end(body);
  });
  async function session(browser, user, pre) {
    const client = makeClient(user), st = { offline: false };
    const ctx = await browser.newContext({ viewport: { width: 1280, height: 800 }, serviceWorkers: "block" });
    if (pre) await ctx.addInitScript((kv) => { for (const [k, v] of Object.entries(kv)) localStorage.setItem(k, v); }, pre);
    await ctx.exposeBinding("__sb", async (_, m) => {
      if (st.offline) return { data: null, error: { message: "TypeError: Failed to fetch" } };
      if (m.kind === "rpc") return JSON.parse(JSON.stringify(await client.rpc(m.fn, m.args || {})));
      let b = client.from(m.t); for (const [k, a] of m.calls) b = b[k](...a);
      return JSON.parse(JSON.stringify(await b));
    });
    await ctx.route(/fonts\.(googleapis|gstatic)/, r => r.abort());
    await ctx.route(/jsdelivr|unpkg|cdnjs/, r => /supabase-js@2\.45\.4/.test(r.request().url())
      ? r.fulfill({ body: FAKE(user), contentType: "application/javascript", headers: { "Access-Control-Allow-Origin": "*" } }) : r.abort());
    const p = await ctx.newPage(); const errs = [];
    p.on("pageerror", e => errs.push(e.message));
    return { ctx, p, st, errs };
  }
  const q = async (s, a) => (await admin.query(s, a)).rows;
  const appText = (p) => p.evaluate(() => (document.getElementById("app") || document.body).innerText.replace(/\s+/g, " "));
  try {
    await new Promise(r => server.listen(0, "127.0.0.1", r));
    const base = `http://127.0.0.1:${server.address().port}/shop-floor`;
    const idx = fs.readFileSync(path.join(OUT, "index.html"), "utf8");
    ok("index.html's version was bumped for this", ((idx.match(/const PAGE_VERSION = "([^"]+)"/) || [])[1] || "") >= "2026-12-12.1");
    await q("insert into auth.users (id, email) values ($1, $2), ($3, $4) on conflict do nothing", [LUM.id, LUM.email, NODEPT.id, NODEPT.email]);
    await q("insert into profiles (id, full_name, role, departments) values ($1, 'No department yet', 'supervisor', '{}') on conflict do nothing", [NODEPT.id]);
    if (OLDDB) await q("insert into profiles (id, full_name, role, departments) values ($1, 'Lumber tablet', 'supervisor', '{}') on conflict do nothing", [LUM.id]);
    else await q("select set_lumber_login($1)", [LUM.email]);
    const browser = await chromium.launch();

    let s = await session(browser, LUM);
    await s.p.goto(`${base}/index.html`);
    if (OLDDB) {
      await s.p.waitForTimeout(2500);
      ok("Old database (no lumber.sql): a login with no department gets the department message, as before, and stays put",
         /isn't assigned to a department yet/.test(await appText(s.p)) && /\/index\.html$/.test(new URL(s.p.url()).pathname));
    } else {
      const landed = await s.p.waitForURL(/\/lumber\.html$/, { timeout: 10000 }).then(() => true, () => false);
      ok("The Lumber login opening the tablet app lands on the lumber page", landed, s.p.url());
      const t = landed ? await s.p.waitForSelector("#sheetList", { timeout: 10000 }).then(() => appText(s.p), () => "") : "";
      ok("…which opens its list", /Tables to start/i.test(t), t.slice(0, 120));
      const me = await s.p.evaluate(() => JSON.parse(localStorage.getItem("sf_me") || "null"));
      ok("The tablet app remembers the login is the Lumber login (for a start with no signal)", me && me.lumber === true);
    }
    ok("No page errors", s.errs.length === 0, s.errs.slice(0, 3).join(" | "));
    await s.ctx.close();

    for (const [who, u] of [["A floor supervisor (Mike)", users.mike], ["A manager (Luke)", users.luke]]) {
      s = await session(browser, u);
      await s.p.goto(`${base}/index.html`);
      await s.p.waitForFunction(() => /Work orders/.test(document.getElementById("app").innerText), null, { timeout: 15000 }).catch(() => {});
      await s.p.waitForTimeout(800);
      ok(`${who} stays on the tablet app, on its department's work`, /\/index\.html$/.test(new URL(s.p.url()).pathname) && /jobs? (ready )?·|Nothing waiting/.test(await appText(s.p)), (await appText(s.p)).slice(0, 100));
      await s.ctx.close();
    }
    s = await session(browser, NODEPT);
    await s.p.goto(`${base}/index.html`); await s.p.waitForTimeout(2500);
    ok("A login with no department that isn't the Lumber login still gets the department message", /isn't assigned to a department yet/.test(await appText(s.p))
       && /\/index\.html$/.test(new URL(s.p.url()).pathname));
    await s.ctx.close();

    if (!OLDDB) {
      // no signal, the lumber page never saved on this tablet: the offline helper hands back the tablet app at lumber.html's address
      const me = { id: LUM.id, email: LUM.email, name: "Lumber tablet", role: "supervisor", departments: [], is_test: false, look: [], lumber: true };
      s = await session(browser, LUM, { sf_me: JSON.stringify(me) });
      s.st.offline = true;
      await s.p.goto(`${base}/index.html`);
      const went = await s.p.waitForURL(/\/lumber\.html$/, { timeout: 10000 }).then(() => true, () => false);
      ok("With no signal the tablet app still knows the Lumber login and goes to the lumber page", went);
      swapLumber = true;
      let navs = 0; s.p.on("framenavigated", f => { if (f === s.p.mainFrame()) navs++; });
      await s.p.goto(`${base}/lumber.html`); await s.p.waitForTimeout(3000);
      const t = await appText(s.p);
      ok("Handed the tablet app at lumber.html's address, it says the lumber page isn't saved here yet, with Try again, and doesn't loop",
         /isn't saved on this tablet yet/.test(t) && /Try again/.test(t) && navs <= 1, `${navs} loads · ${t.slice(0, 120)}`);
      swapLumber = false;
      await s.ctx.close();
    }
    await browser.close();
  } catch (e) { ok("the run finished", false, e && e.stack || String(e)); }
  server.close(); await admin.end().catch(() => {});
  console.log(`\n${pass} PASS, ${fail} FAIL`); process.exit(fail ? 1 : 0);
})();
