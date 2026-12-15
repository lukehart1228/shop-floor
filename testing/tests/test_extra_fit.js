// 13 Dec (lumber pulls build 3, extra tops): the fit rule is written twice, in sf-lumber.js (extraFit, which the lumber page uses
// to offer a top) and in lumber.sql (lumber_extra_fit(), which lumber_extra_use() checks before it records a use). This test holds
// them to the same answer, case by case, so the page never offers a top the database refuses, or hides one it would take.
//   The cases Luke settled (13 Dec): each way the same size (to 1/16") or at least the trim bigger per piece, with no upper limit
//   (a big top makes one smaller table or several); grain runs the length, so a rectangle is never turned; a round is counted
//   across; any thickness at least as thick; least waste first. Then 4,000 random sizes on both, and extrasFor() on a made-up sheet.
//   Needs a seeded sync with lumber.sql.  node test_extra_fit.js   (OUT=… the folder with sf-lumber.js)
const path = require("path");
const OUT = process.env.OUT || "/home/claude/sf/out";
const L = require(path.join(OUT, "sf-lumber.js"));
const { Pool } = require("pg");
const admin = new Pool({ host: "/tmp/pg", port: 5433, database: process.env.DB || "sync", user: "postgres", max: 1 });
let pass = 0, fail = 0;
const ok = (n, c, x = "") => { c ? pass++ : fail++; console.log(`${c ? "PASS" : "FAIL"}  ${n}${x ? "  — " + x : ""}`); };

(async () => {
  try {
    ok("sf-lumber.js has the extra-top functions and its version says so", typeof L.extraFit === "function" && typeof L.extrasFor === "function" && L.SF_LUMBER_VERSION >= "2026-12-13.1", L.SF_LUMBER_VERSION);
    ok("the extra_trim rule reads from the database's rules (0.5 when it has none)", L.rulesFrom({}).extraTrim === 0.5 && L.rulesFrom({ extra_trim: 1 }).extraTrim === 1);

    // [w, l, tw, tl, round, trim, expected, words]
    const CASES = [
      [30, 72, 30, 72, false, 0.5, 1, "the same size"],
      [30.05, 71.95, 30, 72, false, 0.5, 1, "the same size to 1/16\""],
      [30, 72, 30, 60, false, 0.5, 1, "the same width, longer"],
      [30.25, 72, 30, 60, false, 0.5, 0, "1/4\" wider: neither the same nor 1/2\" bigger"],
      [30.5, 60.5, 30, 60, false, 0.5, 1, "1/2\" bigger each way"],
      [36, 72, 30, 60, false, 0.5, 1, "a lot bigger: still one"],
      [40, 80, 30, 36, false, 0.5, 2, "a big top makes two smaller ones"],
      [61, 61, 30, 30, false, 0.5, 4, "four 30\" squares from a 61\" square"],
      [30, 60, 60, 30, false, 0.5, 0, "grain runs the length: a rectangle is never turned"],
      [30, 60, 18, 18, true, 0.5, 3, "three 18\" rounds from a 30 × 60 (the spec's example)"],
      [60, 30, 18, 18, true, 0.5, 3, "a round sits either way"],
      [20, 20, 30, 60, false, 0.5, 0, "too small"],
      [30, 72, 30, 72, false, 0, 1, "trim 0: the same size"],
      [30.25, 72, 30, 60, false, 0, 1, "trim 0: a little wider is enough"],
      [36.6, 36.6, 18, 18, false, 0.3, 4, "decimals: 36.6 over 18.3 is two each way, not one"],
    ];
    const sqlFit = async (c) => (await admin.query("select lumber_extra_fit($1, $2, $3, $4, $5, $6) as n", c.slice(0, 6))).rows[0].n;
    let bad = [];
    for (const c of CASES) {
      const js = L.extraFit(...c.slice(0, 6)), sq = await sqlFit(c);
      if (js !== c[6] || sq !== c[6]) bad.push(`${c[7]}: expected ${c[6]}, page ${js}, database ${sq}`);
    }
    ok(`the ${CASES.length} settled cases: page and database both right`, !bad.length, bad.join("; "));

    // 4,000 random sizes, both sides
    let seed = 12345; const rnd = () => (seed = (seed * 1103515245 + 12345) % 2147483648) / 2147483648;
    const pick = (a) => a[Math.floor(rnd() * a.length)];
    const rows = [];
    for (let i = 0; i < 4000; i++) {
      const tw = pick([14, 18, 24, 30, 30, 36, 42, 48]), tl = pick([18, 24, 30, 36, 48, 60, 60, 72, 84, 96]);
      const w = Math.round((tw * (0.6 + rnd() * 2.2)) * 8) / 8, l = Math.round((tl * (0.6 + rnd() * 2.2)) * 8) / 8;
      const exact = rnd() < 0.15;
      rows.push([exact ? tw : w, exact ? tl : l, tw, tl, rnd() < 0.2, pick([0, 0.25, 0.5, 0.5, 1])]);
    }
    const vals = rows.map((r, i) => `(${i}, ${r[0]}, ${r[1]}, ${r[2]}, ${r[3]}, ${r[4]}, ${r[5]})`).join(",");
    const got = (await admin.query(`select i, lumber_extra_fit(w, l, tw, tl, rd, tr) as n from (values ${vals}) v(i, w, l, tw, tl, rd, tr) order by i`)).rows;
    bad = [];
    got.forEach((g, i) => { const js = L.extraFit(...rows[i]); if (js !== g.n) bad.push(`${rows[i].join(" ")}: page ${js}, database ${g.n}`); });
    ok("4,000 random sizes: the page and the database give the same count every time", !bad.length, bad.slice(0, 5).join("; "));
    ok("the random sizes cover fits of 0, 1 and several", [0, 1, 2].every(k => got.some(g => (k < 2 ? g.n === k : g.n >= 2))));

    // extrasFor on a made-up sheet: the same wood, at least as thick (any thicker), Won't work for this sheet only, least waste first
    const sheet = { job_id: "j1", sheet_number: 2, tops: [{ sp: "maple", thickness: 1.25, width: 30, length: 60, qty: 2, shape: "Rectangle" }] };
    const X = (id, o) => ({ id, label: id, sp: "maple", thickness_in: 1.25, width_in: 30, length_in: 60, logged_at: "2026-12-0" + id.slice(-1), number: Number(id.slice(-1)), no: [], ...o });
    const extras = [
      X("S-1", { width_in: 40, length_in: 80 }),            // fits, more waste
      X("S-2", { width_in: 30, length_in: 61 }),            // fits, least waste
      X("S-3", { sp: "walnut" }),                           // another wood
      X("S-4", { thickness_in: 1.1 }),                      // thinner
      X("S-5", { thickness_in: 2.0, width_in: 31, length_in: 62 }),   // much thicker: still fits (any thickness)
      X("S-6", { no: ["j1|2"] }),                           // Won't work for this sheet
      X("S-7", { no: ["j1|3"] }),                           // Won't work for another sheet only
      X("S-8", { width_in: 61, length_in: 121 }),           // makes four, but the sheet has two left
    ];
    const R = L.rulesFrom({});
    const m = L.extrasFor(sheet, extras, R, () => 2);
    const ids = m.map(e => e.x.id);
    ok("extrasFor offers the same wood, at least as thick (any thicker), and skips Won't work for this sheet only", ["S-1", "S-2", "S-5", "S-7", "S-8"].every(i => ids.includes(i)) && !["S-3", "S-4", "S-6"].some(i => ids.includes(i)), ids.join(", "));
    ok("least waste first: the same size, then 30 × 61, 31 × 62, 40 × 80, and the 61 × 121 that makes both", ids.join(",") === "S-7,S-2,S-5,S-1,S-8", ids.join(", "));
    const s8 = m.find(e => e.x.id === "S-8");
    ok("a big top makes several, but never more than the sheet still needs", s8 && s8.n === 2, s8 && String(s8.n));
    ok("nothing is offered once every top on the sheet is covered", L.extrasFor(sheet, extras, R, () => 0).length === 0);
    const rnd18 = { job_id: "j2", sheet_number: 1, tops: [{ sp: "ash", thickness: 1, width: 18, length: 18, qty: 4, shape: "Round" }] };
    const m2 = L.extrasFor(rnd18, [{ id: "S-9", sp: "ash", thickness_in: 1.1, width_in: 30, length_in: 60, no: [] }], R, () => 4);
    ok("rounds: a 30 × 60 at 1.10\" makes three 18\" rounds at 1\"", m2.length === 1 && m2[0].n === 3 && m2[0].round, JSON.stringify(m2.map(e => e.n)));
    ok("the board feet reclaimed count at the lumber a thickness comes from (5/4, 6/4, 7/4)", L.lumberIn(1) === 1.25 && L.lumberIn(1.25) === 1.5 && L.lumberIn(1.5) === 1.75);
    const sqlIn = (await admin.query("select lumber_extra_lumber_in(1) a, lumber_extra_lumber_in(1.25) b, lumber_extra_lumber_in(1.5) c")).rows[0];
    ok("… the same in the database", Number(sqlIn.a) === 1.25 && Number(sqlIn.b) === 1.5 && Number(sqlIn.c) === 1.75);
  } catch (e) { ok("ran without an error", false, e.stack); }
  await admin.end();
  console.log(`\n${pass} PASS, ${fail} FAIL`);
  process.exit(fail ? 1 : 0);
})();
