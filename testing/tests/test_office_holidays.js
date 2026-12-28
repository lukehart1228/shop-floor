// 25 Dec, on the new look's Setup 26 Dec: Setup › Holidays on the office page (office.html, holidays.sql, sf-holidays.js): every holiday with its next dates and a switch, one switch
// for all of it, See it (a still picture), what the database holds after each switch, a database without holidays.sql, and without the shared art file.
//   PLAYWRIGHT_BROWSERS_PATH=/opt/pw-browsers TZ=America/Indiana/Indianapolis OUT=/tmp/allpages node test_office_holidays.js
const fs = require("fs"), http = require("http"), path = require("path");
const { chromium } = require("/home/claude/.npm-global/lib/node_modules/playwright");
const { makeClient, users, admin } = require("./pgsupa");
const OUT = process.env.OUT || "/home/claude/sf/out", REPO = "/home/claude/sf/repo";
let noArt = false, pass = 0, fail = 0;
const ok = (n, c, x = "") => { c ? pass++ : fail++; console.log(`${c ? "PASS" : "FAIL"}  ${n}${x ? "  — " + x : ""}`); };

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
  if (!file || (noArt && /sf-holidays/.test(p))) { res.writeHead(404); return res.end(); }
  let body = fs.readFileSync(file);
  if (file.endsWith(".html")) body = Buffer.from(body.toString().replace(/(supabase\.js") integrity="[^"]+"/, "$1"));
  res.writeHead(200, { "Content-Type": file.endsWith(".js") ? "application/javascript" : file.endsWith(".html") ? "text/html" : file.endsWith(".css") ? "text/css" : file.endsWith(".png") ? "image/png" : "application/octet-stream" });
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
  await ctx.route(/supabase-js@/, r => r.fulfill({ body: FAKE(user), contentType: "application/javascript", headers: { "Access-Control-Allow-Origin": "*" } }));
  const p = await ctx.newPage(); const errs = [];
  p.on("pageerror", e => errs.push(e.message));
  p.on("framenavigated", () => {}); p.on("console", m => { if (m.type() === "error" && !/Failed to load resource/.test(m.text())) errs.push(m.text()); });
  return { ctx, p, errs };
}
(async () => {
  await new Promise(r => server.listen(0, "127.0.0.1", r)); const base = `http://127.0.0.1:${server.address().port}/shop-floor/office.html`, browser = await chromium.launch();
  const SQL = [path.join(OUT, "sql/holidays.sql"), path.join(process.env.SQL || "/tmp/run_all_sql", "holidays.sql"), path.join(REPO, "sql/holidays.sql")].find(f => fs.existsSync(f));
  const setup = async () => { const s = await session(browser, users.luke), p = s.p; await p.goto(base); await p.waitForSelector('.leftmenu [data-tab="setup"]', { timeout: 15000 }); await p.click('.leftmenu [data-tab="setup"]'); await p.waitForSelector("#set-holidays", { timeout: 15000 }); await p.waitForTimeout(500); return s; };
  const text = (p) => p.$eval("#set-holidays", e => e.innerText.replace(/\s+/g, " ")), held = async () => ((await admin.query("select value from app_settings where key = 'celebrations'")).rows[0] || {}).value;
  const state = (p) => p.$$eval("#set-holidays [data-hol]", b => Object.fromEntries(b.map(x => [x.dataset.hol, x.getAttribute("aria-checked") === "true"])));
  const click = async (p, sel) => { await p.click(sel); await p.waitForFunction(() => !document.querySelector("#set-holidays [data-hol]:disabled"), null, { timeout: 8000 }); await p.waitForTimeout(300); };

  await admin.query("drop function if exists celebrations()");      // the kit's newest database has it; the file puts it back below
  let s = await setup(), p = s.p;
  ok("A database without holidays.sql: Setup opens, and this part says which file to run", /Run holidays\.sql/.test(await text(p)) && !(await p.$("[data-hol]")) && !!(await p.$("#set-arrow")) && !s.errs.length, s.errs.join(" | ")); await s.ctx.close();
  await admin.query(fs.readFileSync(SQL, "utf8")); s = await setup(); p = s.p;
  let st = await state(p), t = await text(p);
  ok("One switch for all of it and one for each of the eight, all on", Object.keys(st).length === 9 && Object.values(st).every(Boolean) && st.all, JSON.stringify(st));
  ok("Every holiday says when it's next, or that it's on now", (t.match(/(On now, until|Next:) [A-Z][a-z]+ \d+/g) || []).length === 8, t.slice(0, 900));
  ok("Setup's jump list has Holidays", !!(await p.$('[data-jump="set-holidays"]')));
  await p.click('[data-holsee="halloween"]'); await p.waitForTimeout(300);
  const see = await p.evaluate(() => { const b = document.querySelector(".holsee"), c = b.querySelector("canvas"), d = c.getContext("2d").getImageData(0, 0, c.width, c.height).data; let n = 0; for (let i = 3; i < d.length; i += 4) if (d[i] > 40) n++; return { say: b.innerText.trim(), dec: !!b.querySelector(".shoptable [data-p=dec]"), svgs: b.querySelectorAll("svg").length, n, w: b.scrollWidth <= b.clientWidth + 1 }; });
  ok("See it: the table, the truck and the pieces, and nothing moves", see.say === "Happy Halloween" && see.dec && see.svgs === 2 && see.n > 500 && see.w && (await p.evaluate(() => document.getAnimations().length)) === 0, JSON.stringify(see));
  if (process.env.SHOT) { await p.setViewportSize({ width: 1366, height: 1700 }); await (await p.$("#set-holidays")).screenshot({ path: process.env.SHOT + "-office.png" }); await p.setViewportSize({ width: 1366, height: 860 }); }
  await click(p, '[data-hol="halloween"]'); st = await state(p);
  ok("Halloween off: the database holds it, the page says so and keeps the rest", st.halloween === false && st.all && st.xmas && JSON.stringify(await held()) === '{"all":true,"off":["halloween"]}' && /Halloween is off\./.test(await text(p)), JSON.stringify([st, await held()]));
  await click(p, '[data-hol="all"]'); t = await text(p); ok("All of it off", (await held()).all === false && (await state(p)).all === false && /Nothing plays anywhere/.test(t) && /The celebrations are off\./.test(t), JSON.stringify(await held()));
  await click(p, '[data-hol="all"]'); await click(p, '[data-hol="halloween"]'); ok("Back on, both", JSON.stringify(await held()) === '{"all":true,"off":[]}' && Object.values(await state(p)).every(Boolean), JSON.stringify(await held()));
  await p.click('[data-holsee="everyday"]'); await p.waitForTimeout(200); ok("Everyday has a picture too, and only one is open", (await p.$$(".holsee")).length === 1 && /Job done/.test(await p.$eval(".holsee", e => e.innerText)) && !s.errs.length, s.errs.join(" | "));
  await p.setViewportSize({ width: 390, height: 844 }); await p.waitForTimeout(300); const wide = await p.evaluate(() => { const b = document.querySelector("#set-holidays"); return [...b.querySelectorAll("*")].filter(e => !e.closest("svg") && e.getBoundingClientRect().right > innerWidth + 1).length; }); ok("Nothing runs off a phone", wide === 0, String(wide));
  if (process.env.SHOT) { await p.setViewportSize({ width: 390, height: 2400 }); await (await p.$("#set-holidays")).screenshot({ path: process.env.SHOT + "-office-phone.png" }); } await s.ctx.close();
  noArt = true; s = await setup(); p = s.p; ok("Without the shared file: the switches, and no See it", Object.keys(await state(p)).length === 9 && !(await p.$("[data-holsee]")) && !s.errs.length, s.errs.join(" | ")); await s.ctx.close();
  await browser.close(); server.close(); await admin.end(); console.log(`\n${pass} passed, ${fail} failed`); process.exit(fail ? 1 : 0);
})().catch(e => { console.log("FAIL  stopped: " + e.message.split("\n").slice(0, 3).join(" ")); process.exit(1); });
