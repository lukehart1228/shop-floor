// Every supervisor's tablet: each screen byte-for-byte the same on the new index.html as on the live one,
// and the new page reports its version once per start. NAV=ignore sets the tab strip aside (for a build that adds a tab); HEADER=ignore the top bar;
// PICTURES=ignore sets the drawing pictures aside (for a build that adds or moves them).
// LOADOUT=ignore sets Shawn's Load-out tab aside (his landing screen and the tab: for a build that changes them, 22 Oct).
// Run on a seeded database; set NEWPAGE / LIVEPAGE to compare other files.
const fs = require("fs");
const { JSDOM } = require("jsdom");
const { makeClient, users, admin } = require("./pgsupa");
const strip = (h) => h.replace(/<script src="[^"]+"[^>]*><\/script>/g, "");
const NEW = strip(fs.readFileSync(process.env.NEWPAGE || "/home/claude/sf/out/index.html", "utf8"));
const LIVE = strip(fs.readFileSync(process.env.LIVEPAGE || "/home/claude/sf/repo/index.html", "utf8"));
// 26 Dec (the new look): when the page before doesn't use sf-look.css and the new one does, every screen is drawn differently on
// purpose. The letter-for-letter lines are then skipped (test_nothing_lost.js compares what can be done on them instead); the rest runs.
const REDRAWN = /sf-look\.css/.test(NEW) && !/sf-look\.css/.test(LIVE);
const wait = (ms) => new Promise(r => setTimeout(r, ms));
let pass = 0, fail = 0;
const ok = (n, c, x = "") => { c ? pass++ : fail++; console.log(`${c ? "PASS" : "FAIL"}  ${n}${x ? "  — " + x : ""}`); };
async function until(fn, ms = 5000) { const t0 = Date.now(); while (Date.now() - t0 < ms) { try { if (await fn()) return true; } catch (e) {} await wait(25); } return false; }
function boot(html, user) {
  const client = makeClient(user);
  const dom = new JSDOM(html, { runScripts: "outside-only", url: "https://lukehart1228.github.io/shop-floor/index.html" });
  const w = dom.window;
  const fidb = require("fake-indexeddb"); w.indexedDB = new fidb.IDBFactory(); w.IDBKeyRange = fidb.IDBKeyRange;
  w.supabase = { createClient: () => client };
  w.Blob = Blob; w.URL.createObjectURL = () => "blob:page"; w.print = () => {}; w.open = () => {}; w.scrollTo = () => {};
  w.eval([...html.matchAll(/<script>([\s\S]*?)<\/script>/g)].pop()[1]);
  return { w, client };
}
const $ = (w, s) => w.document.querySelector(s);
async function click(w, sel, pause = 80) { const el = typeof sel === "string" ? $(w, sel) : sel; if (!el) throw new Error("no " + sel); el.click(); await wait(pause); }
async function screens(html, user) {
  const { w, client } = boot(html, user);
  await until(() => /PROJ-00418/.test(w.document.getElementById("app").textContent)); await wait(400);
  const out = [];
  const snap = async (name) => { await wait(350); out.push([name, $(w, "#app").innerHTML]); };
  await snap("queue");
  // 20 Oct: the queue is rows (.qrow); .job stays on Recently completed. (22 Oct: this comment had swallowed the line below,
  // so from 20 to 22 Oct the job and sheet screens weren't compared at all.)
  const job = $(w, "button.qrow, button.job");
  if (job) { await click(w, job); await snap("job"); const sh = $(w, "button.sheet"); if (sh) { await click(w, sh); await snap("sheet"); } }
  const back = $(w, "[data-back]"); if (back) { await click(w, back); const b2 = $(w, "[data-back]"); if (b2) await click(w, b2); }
  for (const t of [...w.document.querySelectorAll("[data-tab]")].map(b => b.dataset.tab)) {
    if (!$(w, `[data-tab="${t}"]`) && $(w, '[data-tab="work"]')) await click(w, '[data-tab="work"]');       // Finished shows only on Work orders (26 Dec)
    await click(w, `[data-tab="${t}"]`); await snap("tab " + t); }
  await wait(500);
  const reports = client.rpcs.filter(([fn]) => fn === "report_device");
  const dev = JSON.parse(w.localStorage.getItem("sf_device") || "null");
  w.close();
  return { out, reports, dev };
}
(async () => {
  const hasFn = (await admin.query("select to_regprocedure('public.report_device(text,text,text,text)') is not null as h")).rows[0].h;
  console.log(hasFn ? "(database has report_device)" : "(database WITHOUT install_log.sql: no report_device)");
  const before = hasFn ? Number((await admin.query("select count(*) n from device_versions")).rows[0].n) : 0;
  for (const [who, user] of [["Mike", users.mike], ["Donnie", users.donnie], ["Willie", users.willie], ["KP", users.kp], ["Jim", users.jim], ["Eric", users.eric], ["Shawn", users.shawn]]) {
    const a = REDRAWN ? { out: [] } : await screens(LIVE, user), b = await screens(NEW, user);
    const norm = (h) => { h = h.replace(/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/g, "ID");
      // 22 Oct: a drawing picture's frame is compared; whether it has been filled in yet, and the picture's address, are not
      h = h.replace(/<span class="snip(?: none)?" (data-snip="[^"]*" aria-hidden="true")(?: style="[^"]*")?><\/span>/g, '<span class="snip" $1></span>');
      if (process.env.PICTURES === "ignore") h = h.replace(/<span class="snip" data-snip="[^"]*" aria-hidden="true"><\/span>/g, "");
      // 4 Nov: HEADER=ignore sets the top bar aside (Arrow became a department: Willie, KP, Eric and Shawn get department buttons there)
      // 23 Dec, the animations: the check's own mark, Undo's line, a task row's name for itself and the wrapper round the number are set aside on both
      // sides (they are looks); every word, button and count beside them is still compared
      h = h.replace(/<svg class="tick[^"]*"[\s\S]*?<\/svg>\s?/g, "").replace(/<i class="ut"><\/i>/g, "").replace(/(<div class="taskrow[^"]*") data-task="[^"]*"/g, "$1").replace(/<div class="n num"><span>(\d+)<\/span><\/div>/g, '<div class="n num">$1</div>');
      if (process.env.HEADER === "ignore") h = h.replace(/<header[\s\S]*?<\/header>/g, "HEADER");
      return process.env.NAV === "ignore" ? h.replace(/<nav[\s\S]*?<\/nav>/g, "NAV") : h; };
    const only = (o) => o.filter(([n]) => !(process.env.SKIP_TABS || "").split(",").includes(n.replace(/^tab /, ""))
                                       && !(process.env.LOADOUT === "ignore" && who === "Shawn" && (n === "queue" || n === "tab loadout")));
    const ao = only(a.out), bo = only(b.out);
    const diffs = ao.filter(([n, h], i) => !bo[i] || bo[i][0] !== n || norm(h) !== norm(bo[i][1])).map(([n]) => n);
    if (process.env.SHOWDIFF) for (const n of diffs) { const i = ao.findIndex(x => x[0] === n); const x = norm(ao[i][1]), y = norm((bo[i] || [,''])[1]); let k = 0; while (x[k] === y[k]) k++; console.log(`  DIFF ${who} ${n}\n   live: ${x.slice(Math.max(0, k - 120), k + 160)}\n   new:  ${y.slice(Math.max(0, k - 120), k + 160)}`); }
    if (REDRAWN) { console.log(`SKIP  ${who}: the page before is from before the new look (26 Dec), so its screens aren't compared letter for letter; test_nothing_lost.js compares what they do`); ok(`${who}: ${b.out.length} screens drawn`, b.out.length > 2 && b.out.every(([, h]) => h.length > 200)); }
    else ok(`${who}: ${ao.length} screens identical to the live page`, diffs.length === 0 && ao.length === bo.length && ao.length > 0, diffs.join(", "));
    ok(`${who}: the new page reports once`, b.reports.length === 1 && b.reports[0][1].p_page === "index" && /^\d{4}-\d\d-\d\d\.\d+$/.test(b.reports[0][1].p_version) && b.dev && b.reports[0][1].p_device === b.dev,
       JSON.stringify(b.reports.map(r => r[1].p_version)));
  }
  if (hasFn) {
    const r = await admin.query("select d.version, p.full_name from device_versions d join profiles p on p.id = d.user_id order by 2");
    ok(`database has a row per tablet (${r.rows.length - before} new)`, r.rows.length - before >= 7, r.rows.map(x => x.full_name + " " + x.version).join(", "));
  }
  console.log(`\n${pass} PASS, ${fail} FAIL`); process.exit(fail ? 1 : 0);
})().catch(e => { console.error(e); process.exit(1); });
