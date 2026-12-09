// testing.html + test_notes.sql + sf-whats-new.js (19 Nov): the test app's What's new and notes page.
// Through the login path (pgsupa), on a seeded copy of the NEW database marked test (database_site), then as live:
//   - a supervisor signs in, sees the changes from sf-whats-new.js, ticks a line (then unticks, ticks), adds a note
//     (Add note twice with no answer in between still keeps one), and can't mark a note dealt with
//   - a manager sees the supervisor's tick and note, marks it dealt with (turquoise tag), takes it back, copies all notes
//   - the network down: the note stays in its box and says so
//   - at the live address the page says it is for test only and calls nothing; on the live database writes are refused
//   - the TEST bar on the tablet page and the office links to testing.html; on testing.html it is plain words; no bar on live
// OUT=<the pages folder> (testing.html, sf-common-….js, sf-whats-new.js, index.html, office.html)
// Run: TEMPLATE=sync_base_new bash /home/claude/sf/base/fresh.sh && TZ=America/Indiana/Indianapolis node test_testing_page.js
const fs = require("fs");
const { JSDOM } = require("jsdom");
const { makeClient, admin, setOffline } = require("./pgsupa");
const OUT = process.env.OUT || "/home/claude/sf/out";
const wait = (ms) => new Promise(r => setTimeout(r, ms));
let pass = 0, fail = 0;
const ok = (n, c, x = "") => { c ? pass++ : fail++; console.log(`${c ? "PASS" : "FAIL"}  ${n}${x ? "  — " + x : ""}`); };
async function until(fn, ms = 6000) { const t0 = Date.now(); while (Date.now() - t0 < ms) { try { if (await fn()) return true; } catch (e) {} await wait(25); } return false; }
const strip = (h) => h.replace(/<script src="https:[^"]+"[^>]*><\/script>/g, "");
const pageScript = (raw, html) => [...raw.matchAll(/<script src="([^"/:]+\.js)"><\/script>/g)].map(m => fs.readFileSync(OUT + "/" + m[1], "utf8"))
  .concat([[...html.matchAll(/<script>([\s\S]*?)<\/script>/g)].pop()[1]]).join("\n;\n");
const MIKE = { id: "11111111-1111-1111-1111-111111111111", email: "mike@example.com" };
const LUKE = { id: "22222222-2222-2222-2222-222222222222", email: "luke@example.com" };

function boot(user, folder = "shop-floor-test", page = "testing.html") {
  const raw = fs.readFileSync(`${OUT}/${page}`, "utf8"), html = strip(raw);
  const client = makeClient(user);
  const dom = new JSDOM(html, { runScripts: "outside-only", url: `https://lukehart1228.github.io/${folder}/${page}`, pretendToBeVisual: true });
  const w = dom.window;
  const fidb = require("fake-indexeddb"); w.indexedDB = new fidb.IDBFactory(); w.IDBKeyRange = fidb.IDBKeyRange;
  w.supabase = { createClient: () => client };
  w.scrollTo = () => {}; w.CSS = w.CSS || {}; w.CSS.escape = w.CSS.escape || ((s) => String(s).replace(/"/g, '\\"'));
  const copied = []; Object.defineProperty(w.navigator, "clipboard", { value: { writeText: async (t) => { copied.push(t); } }, configurable: true });
  w.eval(pageScript(raw, html));
  return { w, client, copied };
}
const $ = (w, s) => w.document.querySelector(s);
const $$ = (w, s) => [...w.document.querySelectorAll(s)];
const text = (w, s) => (($(w, s) || {}).textContent || "").replace(/\s+/g, " ");
const shown = (w, words) => $$(w, ".note p").some(p => p.textContent.includes(words));   // a saved note, not the words still in a box
const tickBox = (w, change, line) => $(w, `input[data-change="${change}"][data-line="${line}"]`);
async function type(w, about, words) { const t = $(w, `textarea[data-box="${about}"]`); t.value = words; t.dispatchEvent(new w.Event("input", { bubbles: true })); }
async function tick(w, change, line) { const c = tickBox(w, change, line); c.checked = !c.checked; c.dispatchEvent(new w.Event("change", { bubbles: true })); await until(() => !$(w, "button[data-add]").disabled && !tickBox(w, change, line).disabled); await wait(50); }

(async () => {
  const W = (() => { const s = { window: {} }; new Function("window", fs.readFileSync(OUT + "/sf-whats-new.js", "utf8") + "; window.SF_WHATS_NEW = SF_WHATS_NEW;")(s.window); return s.window.SF_WHATS_NEW; })();
  ok("sf-whats-new.js loads: a line saying when it goes to the floor, changes with keyed tries, and a coming list", W && W.release && W.changes.length > 0 && W.changes.every(c => c.key && c.tries.every(t => t.key)) && W.coming.length > 0);
  const keys = W.changes.flatMap(c => [c.key, ...c.tries.map(t => c.key + "/" + t.key)]);
  ok("every change key and try key is unique", new Set(keys).size === keys.length);

  await admin.query("insert into database_site (site) values ('test') on conflict do nothing");
  const first = W.changes[0].key;

  // ---- a supervisor ----
  let m = boot(MIKE);
  await until(() => !$(m.w, "#area").hidden && text(m.w, "#whoLine").includes("Mike"));
  ok("Mike signs in and sees What's new", text(m.w, "#whoLine").includes("Mike B") && text(m.w, "#p-now").includes(W.changes[0].title));
  ok("…with every change and its tries, and the tabs counted", $$(m.w, "#p-now article").length === W.changes.length + 1 && text(m.w, "#t-now") === `On test (${W.changes.length})` && text(m.w, "#t-coming") === `Coming (${W.coming.length})`);
  await tick(m.w, first, "a");
  ok("Mike ticks a line: it stays ticked and says Tried by Mike B", tickBox(m.w, first, "a").checked && text(m.w, "#p-now").includes("Tried by Mike B"));
  await tick(m.w, first, "a"); await tick(m.w, first, "a");
  let r = await admin.query("select count(*)::int n, bool_and(ticked) t from test_ticks where change_key = $1 and line_key = 'a'", [first]);
  ok("unticked and ticked again: one row, ticked (sent as an absolute, not a toggle)", r.rows[0].n === 1 && r.rows[0].t === true);
  await type(m.w, first, "The bar covers the clock on the TV.");
  $(m.w, `button[data-add="${first}"]`).click(); $(m.w, `button[data-add="${first}"]`).click();
  await until(() => shown(m.w, "The bar covers the clock"));
  r = await admin.query("select count(*)::int n, max(by_name) b from test_notes where about = $1", [first]);
  ok("Mike adds a note (Add note pressed twice): kept once, with his name", r.rows[0].n === 1 && r.rows[0].b === "Mike B");
  ok("…and the box is empty again", $(m.w, `textarea[data-box="${first}"]`).value === "");
  $(m.w, `button[data-good=""]`).click(); await until(() => shown(m.w, "Looks good."));
  ok("Looks good with an empty box saves \"Looks good.\" under Something else", (await admin.query("select count(*)::int n from test_notes where about = '' and body = 'Looks good.'")).rows[0].n === 1);
  ok("Mike sees no Mark dealt with and no Copy button", !$(m.w, "[data-mark]") && !$(m.w, "[data-copy]"));
  const nid = (await admin.query("select id from test_notes where about = $1", [first])).rows[0].id;
  r = await m.client.rpc("test_note_mark", { p_id: nid, p_done: true });
  ok("the database refuses Mike marking it dealt with", !!r.error && /Luke and David/.test(r.error.message), r.error && r.error.message);
  setOffline(true);
  await type(m.w, "", "Written with no connection");
  $(m.w, `button[data-add=""]`).click(); await until(() => !$(m.w, "#problem").hidden);
  setOffline(false);
  ok("with no connection the note stays in its box and the page says so", $(m.w, `textarea[data-box=""]`).value === "Written with no connection" && /Your note is still in the box/.test(text(m.w, "#problem")), text(m.w, "#problem"));
  $(m.w, `button[data-add=""]`).click(); await until(() => shown(m.w, "Written with no connection"));
  ok("back online, Add note saves it", (await admin.query("select count(*)::int n from test_notes where body = 'Written with no connection'")).rows[0].n === 1);

  // ---- a manager ----
  let l = boot(LUKE);
  await until(() => !$(l.w, "#area").hidden && shown(l.w, "The bar covers the clock"));
  ok("Luke sees Mike's tick and note", text(l.w, "#p-now").includes("Tried by Mike B") && text(l.w, "#p-now").includes("The bar covers the clock"));
  ok("…the Notes tab counts 3 open", text(l.w, "#t-notes") === "Notes (3)", text(l.w, "#t-notes"));
  $(l.w, `[data-mark="${nid}"]`).click(); await until(() => text(l.w, "#t-notes") === "Notes (2)");
  ok("Luke marks it dealt with: the turquoise tag shows and the count drops", text(l.w, "#p-now").includes("Dealt with") && $(l.w, ".tag") !== null);
  $(l.w, `[data-mark="${nid}"]`).click(); await until(() => text(l.w, "#t-notes") === "Notes (3)");
  r = await admin.query("select done_at is null d, done_changed_at is not null c from test_notes where id = $1", [nid]);
  ok("…and takes it back: open again, the change recorded", r.rows[0].d && r.rows[0].c);
  $(l.w, '[data-tab="notes"]').click(); await wait(50);
  $(l.w, "[data-copy]").click(); await wait(100);
  ok("Copy all notes for Claude: every note and every tick line, copied and shown", l.copied.length === 1 && /The bar covers the clock/.test(l.copied[0]) && /Mike B/.test(l.copied[0]) && /nobody yet/.test(l.copied[0]) && $(l.w, ".copied textarea") !== null);
  ok("nothing was deleted: 3 notes", (await admin.query("select count(*)::int n from test_notes")).rows[0].n === 3);

  // ---- the live address ----
  const live = boot(MIKE, "shop-floor");
  await wait(300);
  ok("at the live address the page says it is for test only, shows no bar, and calls nothing", !$(live.w, "#liveOnly").hidden && $(live.w, "#area").hidden && live.client.rpcs.length === 0 && !$(live.w, "#sfTestBar"));
  await admin.query("delete from database_site");
  r = await m.client.rpc("test_note_add", { p_client_id: "33333333-3333-4333-8333-333333333333", p_about: "", p_body: "x" });
  ok("on the live database a note is refused", !!r.error && /test app only/.test(r.error.message), r.error && r.error.message);
  await admin.query("insert into database_site (site) values ('test')");

  // ---- the TEST bar ----
  const t = boot(MIKE);
  await until(() => $(t.w, "#sfTestBar"));
  ok("on testing.html the TEST bar is plain words", $(t.w, "#sfTestBar").tagName === "DIV" && !$(t.w, "#sfTestBar").getAttribute("href"));
  for (const page of ["index.html", "office.html"]) {
    const raw = fs.readFileSync(`${OUT}/${page}`, "utf8");
    const dom = new JSDOM("<!doctype html><body></body>", { runScripts: "outside-only", url: `https://lukehart1228.github.io/shop-floor-test/${page}` });
    const block = raw.slice(raw.indexOf("/* ===== THE SITE"), raw.indexOf("/* ===== END OF THE SITE BLOCK"));
    const src = block || fs.readFileSync(`${OUT}/sf-common-2026-11-17.1.js`, "utf8");
    dom.window.eval(src.replace(/^const /gm, "var ") + "\n;sfTestBar();");
    const bar = dom.window.document.getElementById("sfTestBar");
    ok(`on ${page} the TEST bar links to testing.html and still says ${"TEST, not the real floor"}`, bar && bar.tagName === "A" && bar.getAttribute("href") === "testing.html" && bar.textContent.startsWith("TEST, not the real floor") && /What.s new/.test(bar.textContent), bar && bar.outerHTML.slice(0, 160));
  }

  console.log(`\n${pass} PASS, ${fail} FAIL`);
  await admin.end().catch(() => {});
  process.exit(fail ? 1 : 0);
})().catch(e => { console.log("FAIL  " + e.stack); process.exit(1); });
