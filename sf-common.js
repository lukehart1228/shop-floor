/* =====================================================================
   sf-common.js — the parts the office-side pages share.

   Loaded by office.html, delivery.html, inventory.html, pace.html,
   purchasing.html, drop.html, status.html, machine.html, metal.html,
   lumber.html and testing.html, before each page's own script. One copy:
   change it here, not in the pages.
   17 Nov: the site block (live or test, from the address) replaces the
   two settings; the device id is kept under sfName().
   26 Dec: one name for good (it was sf-common-2026-11-17.1.js). The offline
   helper has fetched the shop's own scripts fresh, like pages, since
   21 Oct, so a change is made here, in place. For up to ten minutes after
   an upload a browser can still hold the copy from before, so a change must
   work with the pages before and after it.

   The tablet app (index.html) and the TV (tv.html) keep their own copies
   for now: they're what the floor depends on every minute.
   ===================================================================== */

/* ===== THE SITE: LIVE OR TEST, FROM THE ADDRESS (17 Nov 2026) =====================================
   Word for word the same in index.html, tv.html, sw.js and the shared script (test_site_block.js checks it).
   Live and test run the same files byte for byte; the folder this page was opened from says which it is:
   a folder named shop-floor is live, one named shop-floor-test is test, anything else stops.
   Both publishable keys are here; neither is secret. NEVER a secret key: these files are public.
   Live and test share one GitHub name, so a browser would mix what they save. On test every name a page
   saves under on the device ends in -test (sfName); live's names are unchanged. Plain old JavaScript:
   the floor TV's browser reads this too. */
var SF_SITES = {
  live: { folder: "shop-floor", url: "https://fueyfxjxlicqekaqtydi.supabase.co", key: "sb_publishable_A5rEVQSSejSsQW7nhAX6iw_gNA5EZ9A", ending: "" },
  test: { folder: "shop-floor-test", url: "https://qonmvdusaanbpgobzqep.supabase.co", key: "sb_publishable_ssHGsQ2IlMKJNU35kM9IAQ_JocxExB6", ending: "-test" }
};
var SF_TEST_WORDS = "TEST, not the real floor";
var SF_TEST_FOLDER = "Production TEST";
function sfSiteOf(path) {
  var parts = String(path || "").split("/"), folder = parts.length > 1 ? parts[parts.length - 2] : "";
  return folder === SF_SITES.live.folder ? "live" : folder === SF_SITES.test.folder ? "test" : null;
}
var SF_SITE = sfSiteOf(typeof location !== "undefined" ? location.pathname : "");
var SUPABASE_URL = SF_SITE ? SF_SITES[SF_SITE].url : "";
var SUPABASE_KEY = SF_SITE ? SF_SITES[SF_SITE].key : "";
/** Every name this page saves under on the device: as it always was on live, ending -test on test. */
function sfName(name) {
  if (!SF_SITE) throw new Error("This page isn't at the live or the test address, so it keeps nothing on this device.");
  return name + SF_SITES[SF_SITE].ending;
}
/** Why this page can't start at this address, in words; null when it can. */
function sfSiteProblem() {
  if (!SF_SITE) return "This page was opened from an address that is neither the live app (…/shop-floor/) nor the test app (…/shop-floor-test/), so it doesn't know which database to use. Open it from its usual link.";
  if (SF_SITE === "test" && (SUPABASE_URL.indexOf("PASTE-") >= 0 || SUPABASE_KEY.indexOf("PASTE-") >= 0))
    return "The test project's address and publishable key haven't been filled in yet. A chat puts them in the SF_SITES lines of index.html, tv.html, sw.js and the shared script.";
  return null;
}
/** The second lock. answer: "live" or "test" (what the database says), "missing" (a database from before 17 Nov,
 *  which can only be live) or null (couldn't ask: no connection). Words when this page must stop; null otherwise. */
function sfDatabaseProblem(answer) {
  if (SF_SITE === "test" && (answer === "live" || answer === "missing"))
    return "This is the test app, but the database it reached doesn't say it is the test database. It has stopped and saves nothing. Tell Luke.";
  if (SF_SITE === "live" && answer === "test")
    return "This is the live app, but the database it reached is the test database. It has stopped and saves nothing. Tell Luke.";
  return null;
}
/** Ask the database which it is (after sign-in; a login is needed) and call back with what sfDatabaseProblem takes. */
function sfAskDatabase(db, done) {
  try {
    Promise.resolve(db.rpc("which_database")).then(function (r) {
      if (r && !r.error && (r.data === "live" || r.data === "test")) return done(r.data);
      var e = (r && r.error) || {}, words = String(e.message || "");
      if (e.code === "PGRST202" || e.code === "42883" || /could not find the function|function .* does not exist/i.test(words)) return done("missing");
      done(null);
    }, function () { done(null); });
  } catch (e) { done(null); }
}
/** Stop the page for good: sign this device out of that database and say why. */
function sfStopPage(db, words) {
  try { if (db && db.auth) Promise.resolve(db.auth.signOut({ scope: "local" })).then(function () {}, function () {}); } catch (e) {}
  if (typeof document === "undefined" || !document.body) return;
  document.body.innerHTML = "";
  var box = document.createElement("div");
  box.setAttribute("role", "alert");
  box.style.cssText = "margin:40px auto; max-width:640px; padding:24px; border-radius:12px; background:#181D2E; color:#FFF4D5; font:18px/1.4 sans-serif";
  box.innerHTML = "<h1 style=\"margin:0 0 12px; font-size:26px\">Stop: wrong database</h1><p style=\"margin:0\"></p>";
  box.lastChild.textContent = words;
  document.body.appendChild(box);
}
/** Once a login is signed in, check the database is the one this address means; stop the page if not. */
function sfGuardDatabase(db) {
  var asked = false;
  function ask() {
    if (asked) return;
    asked = true;
    sfAskDatabase(db, function (answer) {
      var p = sfDatabaseProblem(answer);
      if (p) sfStopPage(db, p);
      else if (answer === null) asked = false;               // no connection: ask again at the next sign-in event
    });
  }
  try {
    if (db && db.auth && typeof db.auth.onAuthStateChange === "function")
      db.auth.onAuthStateChange(function (ev, session) { if (session) setTimeout(ask, 0); });
    else if (db && db.auth) Promise.resolve(db.auth.getSession()).then(function (r) { if (r && r.data && r.data.session) ask(); }, function () {});
  } catch (e) {}
}
/** On test: the bar across the top of the page, in the header's own midnight and sawdust (no new colour).
 *  Not inside the office's frames: the office above them carries it. */
function sfTestBar() {
  if (SF_SITE !== "test" || typeof document === "undefined" || !document.body || document.getElementById("sfTestBar")) return;
  try { if (window.parent !== window && /[?&]embed=1\b/.test(location.search)) return; } catch (e) {}
  var css = document.createElement("style");
  css.textContent = "#sfTestBar{position:sticky; top:0; z-index:2147483000; height:24px; line-height:24px; text-align:center;"
    + " background:#FFF4D5; color:#181D2E; border-bottom:2px solid #181D2E; font:700 14px/24px sans-serif; letter-spacing:.06em;"
    + " display:block; white-space:nowrap; overflow:hidden; text-overflow:ellipsis; text-decoration:none}"
    + " a#sfTestBar span{text-decoration:underline; text-underline-offset:3px}"
    + " body>.top, body>header{top:26px !important}"
    + " @media print{html body>#sfTestBar{display:block !important; position:static !important}}";
  document.head.appendChild(css);
  // 19 Nov: tapping the bar opens What's new and notes (testing.html); on that page it is plain words
  var here = /(^|\/)testing\.html$/.test(location.pathname);
  var bar = document.createElement(here ? "div" : "a");
  bar.id = "sfTestBar"; bar.textContent = SF_TEST_WORDS;
  if (here) bar.setAttribute("role", "note");
  else { bar.href = "testing.html"; var go = document.createElement("span"); go.textContent = "What\u2019s new"; bar.appendChild(document.createTextNode(" \u00B7 ")); bar.appendChild(go); }
  document.body.insertBefore(bar, document.body.firstChild);
  document.title = "TEST · " + document.title;
}
/** On test, a folder the app saves into must be named Production TEST; words when this one can't be used, else null. */
function sfFolderProblem(folderName) {
  if (SF_SITE !== "test" || folderName === SF_TEST_FOLDER) return null;
  return "This is the test app, so it saves only into a folder named " + SF_TEST_FOLDER + ", never the real Production folder, the backup drive, Claudes Shop System Folder or PD - POs. Make a folder named " + SF_TEST_FOLDER + " outside Production and choose that. Nothing was changed.";
}
/** On test, every PDF this app makes says so: a band across the top of each page. On live the PDF is untouched. */
function sfMarkPdf(PDFLib, doc) {
  if (SF_SITE !== "test") return Promise.resolve(doc);
  return doc.embedFont(PDFLib.StandardFonts.HelveticaBold).then(function (font) {
    var pages = doc.getPages(), i, pg, w, h;
    for (i = 0; i < pages.length; i++) {
      pg = pages[i]; w = pg.getWidth(); h = pg.getHeight();
      pg.drawRectangle({ x: 0, y: h - 20, width: w, height: 20, color: PDFLib.rgb(1, 0.957, 0.835) });
      pg.drawText(SF_TEST_WORDS, { x: 14, y: h - 14, size: 11, font: font, color: PDFLib.rgb(0.094, 0.114, 0.18) });
    }
    doc.setTitle("TEST · " + (doc.getTitle() || ""));
    return doc;
  });
}
/* ===== END OF THE SITE BLOCK ===== */
const SF_COMMON_VERSION = "2026-12-26.1";   // 26 Dec: the Feedback box in the one look, and whose frame a page is in; one name for good, changed in place (testing/README.md §6 (7))

/* the key check: refuses to run with the secret key, which bypasses every security rule */
function keyProblem(url, key) {
  const site = sfSiteProblem();                 // 17 Nov: the address first (neither live nor test, or test not filled in yet)
  if (site) return { secret: false, text: site };
  if (!url || !key || url.includes("PASTE-") || key.includes("PASTE-"))
    return { secret: false, text: "The project address and key haven't been filled in yet. Copy the two SUPABASE lines into sf-common (the shared file)." };
  const secret = { secret: true, text: "This is the SECRET key, not the publishable one. It bypasses every security rule, and this file is public. Take it out of the file now and use the publishable key. If this file was already put on GitHub with it, create a new secret key in Supabase so the old one stops working." };
  if (key.startsWith("sb_secret_")) return secret;
  const parts = key.split(".");
  if (parts.length === 3) {
    try { if (JSON.parse(atob(parts[1].replace(/-/g, "+").replace(/_/g, "/"))).role === "service_role") return secret; }
    catch (e) { /* not a readable token */ }
  }
  if (!/^https:\/\//.test(url)) return { secret: false, text: "The project address should start with https://." };
  return null;
}

/* no connection, as opposed to a refusal */
function isNetworkError(err) {
  const m = String((err && (err.message || err.details)) || err || "");
  return /failed to fetch|networkerror|load failed|network request failed|fetch failed|timeout|aborted/i.test(m);
}

/* an id made on this computer, so a resend can never be kept twice */
function newId() {
  if (typeof crypto !== "undefined" && crypto.randomUUID) return crypto.randomUUID();
  return "10000000-1000-4000-8000-100000000000".replace(/[018]/g, c => (c ^ (Math.random() * 16) >> (c / 4)).toString(16));
}

/* ---------- which page this computer runs (select * from devices();) ----------
   The same device id as the tablet app, so a computer that opens both shows as one device. */
function sfDeviceId() {
  try {
    let id = JSON.parse(localStorage.getItem(sfName("sf_device")) || "null");
    if (!id) { id = newId(); localStorage.setItem(sfName("sf_device"), JSON.stringify(id)); }
    return id;
  } catch (e) { return null; }
}
function sfReportDevice(db, page, version) {   // never waits, never shows anything, never fails the page
  try {
    const dev = sfDeviceId();
    if (!dev || (typeof navigator !== "undefined" && navigator.onLine === false)) return;
    db.auth.getSession().then(({ data }) => {
      if (data && data.session) db.rpc("report_device", { p_device: dev, p_page: page, p_version: version,
        p_agent: String(navigator.userAgent || "").slice(0, 300) }).then(() => {}, () => {});
    }, () => {});
  } catch (e) {}
}

/* ---------- inside the office app ----------
   The office shows Deliveries, Inventory, Pace and Upload inside itself, each its own page in a frame. Shown that
   way, a page hides its own title row (the office's header is above it) and leaves sign-in, the menu and the
   Feedback button to the office. Opened on its own, nothing changes. */
const SF_EMBEDDED = (() => {
  try { return window.parent !== window && /[?&]embed=1\b/.test(location.search) && window.parent.location.origin === location.origin; }
  catch (e) { return false; }
})();
function sfEmbed(hide) {
  if (!SF_EMBEDDED) return;
  document.documentElement.classList.add("sf-embedded");
  try { document.documentElement.classList.add(window.parent.document.documentElement.classList.contains("floor") ? "in-floor" : "in-office"); } catch (e) {}      // whose frame: the tablet app's or the office's
  const st = document.createElement("style");
  st.textContent = `${hide}{display:none !important}`;
  document.head.appendChild(st);
}

/* what's on screen, in words: the page's name, then whatever tab or section is marked current */
function sfDescribeScreen(doc, skipTitle) {
  const bits = [];
  const h = !skipTitle && doc.querySelector("header h1"); if (h) bits.push(h.textContent.trim());
  doc.querySelectorAll('main [aria-current="true"], #app [aria-current="true"], #tabs [aria-current="true"], [aria-selected="true"]')
    .forEach(el => { const t = el.textContent.replace(/\s+/g, " ").trim(); if (t && t.length < 60 && !bits.includes(t)) bits.push(t); });
  return bits.join(" › ");
}

/* ---------- the Feedback button (5 Oct) — the same piece on office, delivery, inventory, pace and upload ----------
   A note for the office, sent with who's signed in, this page, what's on screen and the page's version, through
   send_feedback() (feedback.sql). Nobody replies: it's a record for planning changes. The tablet page has its own,
   which waits on the device when there's no signal. */
function sfFeedbackSetup(o) {
  const ICON = '<svg width="18" height="18" viewBox="0 0 20 20" fill="none" stroke="currentColor" stroke-width="2" stroke-linejoin="round" aria-hidden="true"><path d="M3 4h14v9H8l-4 3v-3H3z"/></svg>';
  if (!document.getElementById("sf-fb-css")) {
    const st = document.createElement("style"); st.id = "sf-fb-css";
    st.textContent = `.sf-fb-btn{display:inline-flex; align-items:center; gap:6px; min-height:36px; padding:4px 14px; border:1px solid currentColor; border-radius:var(--r2,8px);
        background:none; color:inherit; font:inherit; font-size:14px; font-weight:600; white-space:nowrap; cursor:pointer}
      @media (max-width:560px){ .sf-fb-btn span{display:none} .sf-fb-btn{min-height:44px; padding:4px 11px} }
      .sf-fb-ovl{position:fixed; inset:0; z-index:1000; display:flex; align-items:center; justify-content:center; padding:16px; background:rgba(24,29,46,.55)}
      .sf-fb-box{width:100%; max-width:520px; padding:22px 24px; border-radius:12px; background:var(--cream,#FAF8F0); color:var(--ink,#181D2E); box-shadow:var(--lift,0 14px 40px rgba(24,29,46,.24)); font-size:16px}
      .sf-fb-box h3{margin:0 0 6px; font-size:22px; font-weight:800}
      .sf-fb-sub{margin:0 0 12px; font-size:15px; color:var(--sub,#645B4D)} .sf-fb-sub b{color:var(--ink,#181D2E)}
      .sf-fb-box textarea{display:block; width:100%; min-height:120px; padding:10px 12px; border:1px solid var(--edge,#9B957E); border-radius:var(--r2,8px); background:#fff; color:inherit; font:inherit; resize:vertical}
      .sf-fb-msg{margin:8px 0 0; font-size:15px; min-height:20px} .sf-fb-msg.warn{padding:10px 12px; border-radius:var(--r2,8px); background:var(--saw,#FFF4D5); font-weight:600}
      .sf-fb-btns{display:flex; justify-content:flex-end; gap:10px; margin-top:12px} .sf-fb-btns button{min-height:44px; padding:6px 20px; border:1px solid var(--navy,#181D2E); border-radius:var(--r2,8px); background:#fff; color:inherit; font:inherit; font-weight:700; cursor:pointer}
      .sf-fb-btns .sf-fb-go{background:var(--navy,#181D2E); color:#fff} .sf-fb-btns button:disabled{background:var(--track,#E9E3D1); border-color:var(--track,#E9E3D1); color:var(--sub,#645B4D); cursor:default}
      .sf-fb-done{padding:14px 0 4px; font-size:18px; font-weight:600}`;
    document.head.appendChild(st);
  }
  if (o.mount) {
    const m = document.querySelector(o.mount);
    if (m && !m.querySelector("[data-sffb]")) {
      const b = document.createElement("button"); b.type = "button"; b.className = "sf-fb-btn"; b.dataset.sffb = "1";
      b.setAttribute("aria-label", "Feedback"); b.innerHTML = ICON + "<span>Feedback</span>"; m.appendChild(b);
    }
  }
  const offline = (e) => /Failed to fetch|NetworkError|Load failed|network|fetch failed/i.test(String((e && (e.message || e)) || ""));
  const notSetUp = (e) => /send_feedback|schema cache|does not exist|PGRST202|42883/i.test(String((e && (e.message || e.code)) || "") + " " + String((e && e.code) || ""));
  function where() {
    let w = "";
    try { w = o.screen ? String(o.screen() || "") : ""; } catch (e) {}
    if (!w) w = sfDescribeScreen(document);
    return w.slice(0, 300) || document.title;
  }
  // The database takes a note from six page names (feedback.sql). A page added since was refused ("That page isn't one the
  // system knows"), so its note goes in as the office's, with its own name first in the screen line; the office's list reads that name.
  const KNOWN = ["index", "office", "delivery", "inventory", "pace", "upload"];
  const NAMES = { purchasing: "Purchasing", lumber: "Lumber", metal: "Metal", drop: "Project Handoff", status: "Job status", machine: "Machine files" };
  function from(here) {
    const p = typeof o.page === "function" ? o.page() : o.page, n = NAMES[p] || "";
    if (KNOWN.includes(p)) return { p_page: p, p_screen: here };
    return { p_page: "office", p_screen: (n && here.indexOf(n) !== 0 ? n + " › " + here : here).slice(0, 300) };
  }
  function open() {
    if (document.getElementById("sf-fb")) return;
    const id = (typeof crypto !== "undefined" && crypto.randomUUID) ? crypto.randomUUID()
      : "xxxxxxxx-xxxx-4xxx-yxxx-xxxxxxxxxxxx".replace(/[xy]/g, c => { const r = Math.random() * 16 | 0; return (c === "x" ? r : (r & 3 | 8)).toString(16); });
    const here = where();
    const ov = document.createElement("div"); ov.id = "sf-fb"; ov.className = "sf-fb-ovl";
    ov.innerHTML = `<div class="sf-fb-box" role="dialog" aria-modal="true" aria-labelledby="sf-fb-h"><h3 id="sf-fb-h">Feedback</h3>
      <p class="sf-fb-sub">What's wrong, what's missing, or what would help? It goes to the office with your name and this screen: <b></b></p>
      <textarea maxlength="2000" placeholder="Type it here" aria-label="Your feedback"></textarea>
      <p class="sf-fb-msg" role="status"></p>
      <div class="sf-fb-btns"><button type="button" data-sffbx="1">Cancel</button><button type="button" class="sf-fb-go" data-sffbsend="1" disabled>Send</button></div></div>`;
    ov.querySelector(".sf-fb-sub b").textContent = here;
    document.body.appendChild(ov);
    const ta = ov.querySelector("textarea"), go = ov.querySelector("[data-sffbsend]"), msg = ov.querySelector(".sf-fb-msg");
    const say = (t, warn) => { msg.textContent = t; msg.className = "sf-fb-msg" + (warn ? " warn" : ""); };
    ta.oninput = () => { go.disabled = !ta.value.trim(); };
    ov.querySelector("[data-sffbx]").onclick = () => ov.remove();
    ta.focus();
    go.onclick = async () => {
      go.disabled = true; say("Sending…");
      let r;
      try {
        const s = await o.db.auth.getSession();
        if (!s || !s.data || !s.data.session) { say("Sign in first, so the office knows who it's from. Your note is still here.", true); go.disabled = false; return; }
        r = await o.db.rpc("send_feedback", { p_client_id: id, ...from(here),
          p_version: (typeof o.version === "function" ? o.version() : o.version) || ("page dated " + new Date(document.lastModified).toLocaleDateString("en-US", { month: "short", day: "numeric", year: "numeric" })), p_body: ta.value.trim() });
      } catch (e) { r = { error: e }; }
      if (r && r.error) {
        say(offline(r.error) ? "No connection. Your note is still here: tap Send again when you're back online."
          : notSetUp(r.error) ? "Feedback isn't set up in the database yet (feedback.sql). Your note is still here."
          : (r.error.message || "That didn't send.") + " Your note is still here.", true);
        go.disabled = !ta.value.trim(); return;
      }
      const box = ov.querySelector(".sf-fb-box");
      box.innerHTML = `<div class="sf-fb-done" role="status">Thanks — sent to the office.</div><div class="sf-fb-btns"><button type="button" data-sffbx="1">Close</button></div>`;
      box.querySelector("[data-sffbx]").onclick = () => ov.remove();
      setTimeout(() => ov.remove(), 2500);
    };
  }
  document.addEventListener("click", (e) => { const b = e.target && e.target.closest && e.target.closest("[data-sffb]"); if (b) { e.preventDefault(); open(); } });
}

if (typeof module !== "undefined") module.exports = { keyProblem, isNetworkError, newId, sfDescribeScreen, SF_COMMON_VERSION, sfSiteOf, sfName, sfDatabaseProblem, sfFolderProblem, SF_SITES };
