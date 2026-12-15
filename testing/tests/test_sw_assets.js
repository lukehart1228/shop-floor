// sw.js (21 Oct, shell v4): the shop's own scripts and stylesheets are fetched fresh when connected and served from the
// saved copy when not — like pages — so a shared file can change in place. Libraries, icons: saved copy first, as before.
// 18 Nov (review finding R-31): only a good answer is saved. When the server answers with an error page (503, 404) the saved
// copy is shown and stays saved; a device whose older helper already saved an error page is put right; a page taken off
// GitHub for good (RETIRED) never comes back from a saved copy.
// Runs the real sw.js in Chromium against a local stand-in for GitHub Pages. SW=/home/claude/sf/repo/sw.js (the helper
// before 18 Nov) fails the R-31 lines: that is the finding. OLDSW=<the helper before this one> for the take-over lines.
// Run with PLAYWRIGHT_BROWSERS_PATH=/opt/pw-browsers PW_EXPERIMENTAL_SERVICE_WORKER_NETWORK_EVENTS=1
const fs = require("fs"), path = require("path"), http = require("http");
const { chromium } = require(process.env.PW || "/home/claude/.npm-global/lib/node_modules/playwright");
const SW = process.env.SW || "/home/claude/sf/out/sw.js", REPO = "/home/claude/sf/repo";
const OLDSW = process.env.OLDSW || REPO + "/sw.js";
let pass = 0, fail = 0; const ok = (n, c, x = "") => { c ? pass++ : fail++; console.log(`${c ? "PASS" : "FAIL"}  ${n}${x ? "  — " + x : ""}`); };
const skip = (n) => console.log(`SKIP  ${n}`);
const NEWSW = fs.readFileSync(SW, "utf8"), OLD = fs.readFileSync(OLDSW, "utf8");
const pageOf = (words) => `<!doctype html><html><head><link rel="stylesheet" href="./sf-style-test.css"><script src="./sf-common-test.js"></script></head>
<body><p id="p">${words}</p><script>navigator.serviceWorker.register("./sw.js");</script></body></html>`;
const makeFiles = (sw) => ({
  "/sw.js": [sw, "application/javascript"],
  "/manifest.webmanifest": [fs.readFileSync(REPO + "/manifest.webmanifest"), "application/manifest+json"],
  "/icon-192.png": [fs.readFileSync(REPO + "/icon-192.png"), "image/png"],
  "/icon-512.png": [fs.readFileSync(REPO + "/icon-512.png"), "image/png"],
  "/sf-common-test.js": ["window.SF_MARK = 'one';", "application/javascript"],
  "/sf-style-test.css": ["body { --sf-mark: 'one'; }", "text/css"],
  "/index.html": [pageOf("page one"), "text/html"],
  "/office.html": [pageOf("the office"), "text/html"],
  "/lab.html": [pageOf("the retired lab page"), "text/html"],
});
let files = makeFiles(NEWSW), online = true, down = 0, hits = {};   // down: 0, or the status the server answers everything with (an incident)
const server = http.createServer((req, res) => {
  let p = req.url.split("?")[0].replace(/^\/shop-floor/, ""); if (p === "/" || p === "") p = "/index.html";
  hits[p] = (hits[p] || 0) + 1;
  if (!online) { req.socket.destroy(); return; }
  if (down) { res.writeHead(down, { "Content-Type": "text/html", "Cache-Control": "no-store" }); return res.end(`<html><body><p id="p">GitHub error ${down}</p></body></html>`); }
  const f = files[p]; if (!f) { res.writeHead(404, { "Content-Type": "text/html" }); return res.end(`<html><body><p id="p">GitHub error 404</p></body></html>`); }
  res.writeHead(200, { "Content-Type": f[1], "Cache-Control": "no-store" }); res.end(f[0]);
});
const words = (page) => page.textContent("#p").catch(() => "");
const controlled = (page) => page.waitForFunction(() => navigator.serviceWorker && navigator.serviceWorker.controller, null, { timeout: 15000 });
const savedList = (page) => page.evaluate(async () => {
  const out = []; for (const k of await caches.keys()) { const c = await caches.open(k); for (const r of await c.keys()) { const h = await c.match(r); out.push(k + " " + new URL(r.url).pathname + " " + h.status); } } return out; });
(async () => {
  await new Promise(r => server.listen(0, "127.0.0.1", r)); const base = `http://127.0.0.1:${server.address().port}/shop-floor/`;
  const browser = await chromium.launch(); let ctx = await browser.newContext({ serviceWorkers: "allow" }); let page = await ctx.newPage();
  const mark = async () => page.evaluate(() => [window.SF_MARK, getComputedStyle(document.body).getPropertyValue("--sf-mark").trim().replace(/'/g, "")]);
  await page.goto(base); await controlled(page);
  ok("the worker installs and takes the page (with the lumber page missing from GitHub: it never holds the install up, 12 Dec)", true);
  await page.reload(); await page.waitForLoadState("load");
  let [js, css] = await mark(); ok("under the worker the page gets the script and the stylesheet", js === "one" && css === "one", `${js} ${css}`);
  files["/sf-common-test.js"][0] = "window.SF_MARK = 'two';"; files["/sf-style-test.css"][0] = "body { --sf-mark: 'two'; }";
  await page.reload(); await page.waitForLoadState("load"); [js, css] = await mark();
  ok("a script changed in place arrives on the next load with a connection", js === "two", js);
  ok("a stylesheet changed in place arrives too", css === "two", css);
  online = false;
  await page.reload().catch(() => {}); await page.waitForLoadState("load").catch(() => {}); [js, css] = await mark().catch(() => ["", ""]);
  ok("with no connection the page still opens from the saved copy", (await words(page)) === "page one");
  ok("and gets the saved script and stylesheet (the newest it saw)", js === "two" && css === "two", `${js} ${css}`);
  online = true; files["/sf-common-test.js"][0] = "window.SF_MARK = 'three';";
  await page.reload(); await page.waitForLoadState("load"); [js] = await mark(); ok("back online, the next change arrives again", js === "three", js);
  const names = await page.evaluate(async () => (await caches.keys()).join(","));
  ok("the saved copies live in shop-floor-shell-v4 only", names === "shop-floor-shell-v4", names);

  // ---- R-31: the server answers with an error page ----
  await page.goto(base + "office.html"); await page.waitForLoadState("load");
  ok("the office page opens and is saved", (await words(page)) === "the office");
  for (const status of [503, 404]) {
    down = status;
    await page.goto(base).catch(() => {}); await page.waitForLoadState("load").catch(() => {}); [js, css] = await mark().catch(() => ["", ""]);
    ok(`GitHub answers ${status}: the app still opens, from the saved copy`, (await words(page)) === "page one", await words(page));
    ok(`…with its saved script and stylesheet (${status})`, js === "three" && css === "two", `${js} ${css}`);
    await page.goto(base + "office.html").catch(() => {});
    ok(`…and so does another saved page (${status})`, (await words(page)) === "the office", await words(page));
    online = false;
    await page.goto(base).catch(() => {}); await page.waitForLoadState("load").catch(() => {}); [js] = await mark().catch(() => [""]);
    ok(`then no connection at all: still the app, not the error page (${status})`, (await words(page)) === "page one" && js === "three", `${await words(page)} ${js}`);
    online = true; down = 0;
    const bad = (await savedList(page)).filter(l => !/ (200|0)$/.test(l));
    ok(`nothing but good answers is saved (${status})`, bad.length === 0, bad.join("; "));
  }
  files["/index.html"][0] = pageOf("page two");
  await page.goto(base); await page.waitForLoadState("load");
  ok("GitHub well again: the newest page arrives", (await words(page)) === "page two", await words(page));
  down = 503;
  const never = await page.goto(base + "never-opened.html").catch(() => null);
  ok("a page this device never saved shows GitHub's own error, honestly", never && never.status() === 503 && (await words(page)) === "GitHub error 503", never ? String(never.status()) : "no answer");
  down = 0;
  ok("…and that error wasn't saved", !(await savedList(page)).some(l => /never-opened/.test(l)));

  // ---- a retired page never comes back from a saved copy ----
  const kitList = fs.readFileSync((fs.existsSync("/home/claude/sf/out/testing/RETIRED_PAGES") ? "/home/claude/sf/out" : REPO) + "/testing/RETIRED_PAGES", "utf8").split(/\s+/).filter(Boolean).sort();
  const swList = ((NEWSW.match(/const RETIRED = \[([^\]]*)\]/) || [])[1] || "").split(",").map(s => s.trim().replace(/"/g, "")).filter(Boolean).sort();
  ok(`sw.js's retired pages are the kit's RETIRED_PAGES (${kitList.join(", ")})`, kitList.length > 0 && kitList.join() === swList.join(), `sw.js: ${swList.join(", ")}`);
  await ctx.close();

  // ---- a device that already runs the helper before this one: it takes the new one by itself, and is put right ----
  if (OLD === NEWSW) { skip("the take-over from the helper before 18 Nov: this sw.js is live, so there is no older helper to start from (shown 18 Nov)"); }
  else {
    files = makeFiles(OLD); ctx = await browser.newContext({ serviceWorkers: "allow" }); page = await ctx.newPage();
    await page.goto(base); await controlled(page); await page.reload(); await page.waitForLoadState("load");
    await page.goto(base + "lab.html"); await page.waitForLoadState("load");
    ok("the older helper: the lab page, while it was still on GitHub, is saved", (await words(page)) === "the retired lab page");
    await page.goto(base + "office.html"); await page.waitForLoadState("load");
    down = 503; await page.goto(base + "office.html").catch(() => {});
    const poisoned = (await savedList(page)).filter(l => / 503$/.test(l));
    // 12 Dec: live's helper has R-31's fix since 9 Dec, so the helper this one takes over from saves no error page (§8: the line skips itself)
    if (/const good = /.test(OLD)) skip("the older helper saving GitHub's error page: live's helper has R-31's fix since 9 Dec (shown 18 Nov on the helper before it)");
    else ok("the older helper saves GitHub's error page over the office page (the finding, as found)", (await words(page)) === "GitHub error 503" && poisoned.some(l => /office\.html/.test(l)), poisoned.join("; "));
    down = 0; delete files["/lab.html"]; files["/sw.js"][0] = NEWSW;          // the release: the new helper on GitHub, the lab page gone
    await page.goto(base); await page.waitForLoadState("load");
    await page.evaluate(async () => {
      const reg = await navigator.serviceWorker.getRegistration();
      const changed = new Promise(r => navigator.serviceWorker.addEventListener("controllerchange", r, { once: true }));
      await reg.update(); await Promise.race([changed, new Promise(r => setTimeout(r, 8000))]);
    });
    let list = [];
    for (let i = 0; i < 40; i++) { list = await savedList(page); if (!list.some(l => / 503$|lab\.html/.test(l))) break; await page.waitForTimeout(250); }
    ok("the device takes the new helper without the saved copies' name changing", (await page.evaluate(async () => (await caches.keys()).join(","))) === "shop-floor-shell-v4");
    ok("on taking over it clears the saved error page and the retired page", !list.some(l => / 503$/.test(l)) && !list.some(l => /lab\.html/.test(l)), list.filter(l => / 503$|lab\.html/.test(l)).join("; "));
    ok("and keeps the good saved copies (the app, its script and stylesheet)", ["/shop-floor/index.html 200", "sf-common-test.js 200", "sf-style-test.css 200"].every(w => list.some(l => l.includes(w))), list.join("; "));
    online = false;
    await page.goto(base).catch(() => {}); await page.waitForLoadState("load").catch(() => {}); [js] = await mark0(page);
    ok("so with no connection straight after the update the app opens with its script", (await words(page)) === "page one" && js === "one", `${await words(page)} ${js}`);
    online = true;
    const lab = await page.goto(base + "lab.html").catch(() => null);
    ok("the retired page answers as GitHub does (not found), not from a saved copy", lab && lab.status() === 404 && (await words(page)) === "GitHub error 404", lab ? String(lab.status()) : "no answer");
    online = false; const labOff = await page.goto(base + "lab.html").then(() => words(page), () => "didn't open");
    ok("…and doesn't open with no connection either", labOff !== "the retired lab page", labOff);
    online = true; await ctx.close();
  }
  // ---- 12 Dec: the lumber tablet opens with no signal before it has ever opened the lumber page ----
  if (!/const LUMBER = \[/.test(NEWSW)) skip("the lumber page saved at install: this sw.js is from before 12 Dec");
  else {
    files = makeFiles(NEWSW);
    files["/lumber.html"] = [pageOf("the lumber page"), "text/html"];
    files["/sf-lumber.js"] = ["window.SF_LUMBER_MARK = 1;", "application/javascript"];
    files["/sf-common-2026-11-17.1.js"] = ["window.SF_MARK = 'shared';", "application/javascript"];
    ctx = await browser.newContext({ serviceWorkers: "allow" }); page = await ctx.newPage();
    await page.goto(base); await controlled(page);
    let list = [];
    for (let i = 0; i < 40; i++) { list = await savedList(page); if (list.some(l => /lumber\.html 200/.test(l))) break; await page.waitForTimeout(250); }
    ok("on install the worker saves the lumber page and its two scripts", ["/shop-floor/lumber.html 200", "/shop-floor/sf-lumber.js 200", "/shop-floor/sf-common-2026-11-17.1.js 200"].every(w => list.some(l => l.endsWith(w))), list.join("; "));
    online = false;
    const lum = await page.goto(base + "lumber.html").then(() => words(page), () => "didn't open");
    ok("…so with no signal the lumber page opens though this device never opened it", lum === "the lumber page", lum);
    online = true; await ctx.close();
  }
  await browser.close(); server.close(); console.log(`\n${pass} PASS, ${fail} FAIL`); process.exit(fail ? 1 : 0);
})().catch(e => { console.log("FAIL  " + e.message); server.close(); process.exit(1); });
async function mark0(page) { return page.evaluate(() => [window.SF_MARK]).catch(() => [""]); }
