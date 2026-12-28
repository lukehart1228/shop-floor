// 26 Dec (the new look): everything a person could tap, type into or read on the page before is still there on the new one.
// It takes the place of test_same.js and test_same_office.js for a release that redraws the screens on purpose: those two
// compare the drawing, letter for letter; this one compares what can be done.
//   1. Read from the pages' own code: every mark a control carries (data-…), every database function and table a page uses.
//   2. Seen on the screen: each login's departments and tabs, and on every screen (list, job, sheet, each tab) the controls
//      the page before shows there. What moved or went on purpose is named below, with why.
//   OUT=<folder with every new page>  LIVE=<folder with the pages before>  node test_nothing_lost.js      (needs a seeded database)
const fs = require("fs"), path = require("path"), { JSDOM } = require("jsdom");
const { makeClient, users, admin } = require("./pgsupa");
const OUT = process.env.OUT || "/home/claude/sf/out", LIVE = process.env.LIVE || "/home/claude/sf/repo";
let pass = 0, fail = 0; const ok = (n, c, x = "") => { c ? pass++ : fail++; console.log(`${c ? "PASS" : "FAIL"}  ${n}${x ? "  — " + x : ""}`); };
const wait = (ms) => new Promise(r => setTimeout(r, ms));
const read = (d, f) => fs.existsSync(path.join(d, f)) ? fs.readFileSync(path.join(d, f), "utf8") : null;

// ---- gone or moved on purpose, by page: the mark, and why ----
const GONE = {
  "index.html": { dept: "inside a job or a sheet the department tabs step aside for the job's own title and Back; one tap (Back, or Work orders in the rail) brings them back" },
  "office.html": { jump: "Operations' row of counts, which jumped down to each part: Needs you is one list now, so there is nowhere to jump (Setup keeps its own list of sections)" },
};
// "Recently completed" was a tab of its own; it is Finished now, the third choice beside Ready and All on Work orders
const why = (p, k) => (GONE[p] || {})[k] !== undefined;

// ---- 1. the code ----
const code = (s) => s.replace(/<style>[\s\S]*?<\/style>/g, "").replace(/<!--[\s\S]*?-->/g, "");
const marks = (s, handlers = false) => new Set([...code(s).matchAll(/[\s"'`]data-([a-z][a-z0-9-]*)(?==|[\s>`"'$])/g)].map(m => m[1])
  .concat(handlers ? [...code(s).matchAll(/\[data-([a-z][a-z0-9-]*)[\]=]/g)].map(m => m[1]) : []));      // on the new page a mark may be put together (pagerHtml's data-${attr}); the screens below see it for real
const calls = (s) => new Set([...code(s).matchAll(/\.rpc\(\s*["'`]([a-z_0-9]+)["'`]/g)].map(m => "function " + m[1]).concat([...code(s).matchAll(/\.from\(\s*["'`]([a-z_0-9]+)["'`]/g)].map(m => "table " + m[1])));
const PAGES = ["index", "office", "purchasing", "inventory", "pace", "metal", "delivery", "drop", "machine", "lumber", "status", "testing"].map(p => p + ".html");
for (const p of PAGES) {
  const a = read(LIVE, p), b = read(OUT, p); if (!a || !b) { ok(`${p} is in both folders`, false); continue; }
  const ma = marks(a), mb = marks(b, true), lost = [...ma].filter(k => !mb.has(k) && !why(p, k));
  ok(`${p}: every control the page had is still in it (${ma.size} kinds, ${[...mb].filter(k => !ma.has(k)).length} new)`, !lost.length, lost.map(k => "data-" + k).join(", "));
  const ca = calls(a), cb = calls(b), lostC = [...ca].filter(k => !cb.has(k));
  ok(`${p}: every database function and table it used is still used (${ca.size})`, !lostC.length, lostC.join(", "));
  const newC = [...cb].filter(k => !ca.has(k)); if (newC.length) console.log(`      (new here: ${newC.join(", ")})`);
}

// ---- 2. the screens ----
const strip = (h) => h.replace(/<script src="[^"]+"[^>]*><\/script>/g, "");
function boot(dir, page, user, pre = {}) {
  const raw = fs.readFileSync(path.join(dir, page), "utf8"), html = strip(raw), client = makeClient(user);
  const own = [...raw.matchAll(/<script src="([^"/:]+\.js)"><\/script>/g)].map(m => fs.readFileSync(path.join(dir, m[1]), "utf8"));
  const w = new JSDOM(html, { runScripts: "outside-only", url: "https://lukehart1228.github.io/shop-floor/" + page, pretendToBeVisual: true }).window;
  const f = require("fake-indexeddb"); w.indexedDB = new f.IDBFactory(); w.IDBKeyRange = f.IDBKeyRange;
  for (const [k, v] of Object.entries(pre)) w.localStorage.setItem(k, JSON.stringify(v));
  w.supabase = { createClient: () => client }; w.Blob = Blob; w.URL.createObjectURL = () => "blob:x"; w.URL.revokeObjectURL = () => {}; w.scrollTo = () => {}; w.print = () => {}; w.open = () => null; w.confirm = () => false;
  w.eval(own.concat([...html.matchAll(/<script>([\s\S]*?)<\/script>/g)].pop()[1]).join("\n;\n"));
  return w;
}
const until = async (fn, ms = 9000) => { const t = Date.now(); for (;;) { let v = false; try { v = fn(); } catch (e) {} if (v) return v; if (Date.now() - t > ms) return false; await wait(60); } };
const shown = (w) => { const o = new Set(); w.document.querySelectorAll("body *").forEach(e => { for (const a of e.attributes) if (a.name.startsWith("data-")) o.add(a.name.slice(5)); if (e.id && /^(INPUT|SELECT|TEXTAREA)$/.test(e.tagName)) o.add("#" + e.id); }); return o; };
const values = (w, k) => [...new Set([...w.document.querySelectorAll(`[data-${k}]`)].map(e => e.getAttribute("data-" + k)))].sort();
const tap = async (w, sel, ms = 450) => { const e = typeof sel === "string" ? w.document.querySelector(sel) : sel; if (!e) return false; e.click(); await wait(ms); return true; };
// marks that say how a thing is drawn, not what it does; and the ones that moved to another screen, with where
const DRAWN = new Set(["keep", "fold", "screen", "of", "fresh", "act", "menu", "menuclose", "navtoggle"]);

async function tablet(dir, user) {
  const w = boot(dir, "index.html", user); await until(() => w.document.querySelector("[data-tab], [data-dept], [data-deptmenu]")); await wait(900);
  const out = { depts: values(w, "dept"), tabs: values(w, "tab"), screens: {} };
  for (const t of out.tabs) {
    if (!w.document.querySelector(`[data-tab="${t}"]`)) await tap(w, '[data-tab="work"]');      // Finished shows on Work orders
    if (!(await tap(w, `[data-tab="${t}"]`))) continue; await wait(300); out.screens["tab " + t] = shown(w);
    if (t === "work" || t === "past") { const j = w.document.querySelector("[data-job]");
      if (j && await tap(w, j)) { out.screens[t + ", a job"] = shown(w); const s = w.document.querySelector("[data-sheet]");
        if (s && await tap(w, s)) out.screens[t + ", a sheet"] = shown(w); for (let i = 0; i < 2; i++) await tap(w, "[data-back]", 250); } }
  }
  return out;      // (left open: a page still finishing a load when its window closes would stop the test)
}
async function office(dir, pre) { const w = boot(dir, "office.html", users.luke, { sfo_pin: { none: true }, ...pre }); await wait(2600); const s = shown(w), secs = values(w, "section"), tabs = values(w, "tab"); return { s, secs, tabs }; }

(async () => {
  for (const who of ["mike", "donnie", "willie", "kp", "jim", "eric", "shawn", "luke"]) {
    const a = await tablet(LIVE, users[who]), b = await tablet(OUT, users[who]);
    ok(`${who}'s tablet: the same departments and the same tabs (${a.tabs.join(", ")})`, a.depts.every(d => b.depts.includes(d)) && a.tabs.every(t => b.tabs.includes(t)),
       [...a.depts.filter(d => !b.depts.includes(d)), ...a.tabs.filter(t => !b.tabs.includes(t))].join(", "));
    const lost = [];
    for (const [name, had] of Object.entries(a.screens)) { const has = b.screens[name]; if (!has) { lost.push(`${name}: no such screen`); continue; }
      const gone = [...had].filter(k => !has.has(k) && !DRAWN.has(k) && !why("index.html", k)); if (gone.length) lost.push(`${name}: ${gone.join(" ")}`); }
    ok(`${who}'s tablet: every control on each of its ${Object.keys(a.screens).length} screens is on the new one`, !lost.length, lost.join(" | "));
  }
  for (const t of ["tasks", "jobs", "photos", "feedback", "setup"]) {
    const a = await office(LIVE, { sfo_tab: t }), b = await office(OUT, { sfo_tab: t });
    const gone = [...a.s].filter(k => !b.s.has(k) && !DRAWN.has(k) && !why("office.html", k));
    ok(`The office's ${t}: every control on it is on the new one`, !gone.length, gone.join(" "));
    if (t === "tasks") ok("The office's menu opens every page it did", a.secs.every(x => b.secs.includes(x)) && a.tabs.every(x => b.tabs.includes(x)), [...a.secs.filter(x => !b.secs.includes(x)), ...a.tabs.filter(x => !b.tabs.includes(x))].join(", "));
  }
  console.log(`\n${pass} PASS, ${fail} FAIL`); process.exit(fail ? 1 : 0);
})().catch(e => { console.log("FAIL  the test stopped: " + (e.stack || e)); process.exit(1); });
