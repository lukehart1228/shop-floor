// 12 Dec (lumber pulls, build 1): sf-lumber.js, the cut-list planner the lumber page and Purchasing share. No database.
//  1. the handoff's per-size pick rule: its nine check cases (the fallback)
//  2. the planner is the design prototype's: on the 120 benchmark batches it takes exactly the board the prototype took
//  3. against the best possible cut (an LP worked out once in the design chat, stored in lumber_bench.json): within 2% on average
//  4. the data shapes: lumber_data() rows into stock, rack, homes and pieces; a mixed bundle's 78/22; 13'+ held; the queue
//  5. a cut list for the table in hand saves an end for a waiting job, names it, and keeps back boards that job needs
// Run: node test_lumber_planner.js   (OUT=… the folder with sf-lumber.js)
const fs = require("fs"), path = require("path");
const OUT = process.env.OUT || "/home/claude/sf/out";
const L = require(path.join(OUT, "sf-lumber.js"));
let pass = 0, fail = 0;
const ok = (n, c, x = "") => { c ? pass++ : fail++; console.log(`${c ? "PASS" : "FAIL"}  ${n}${!c && x ? "  — " + x : ""}`); };
const r3 = x => Math.round(x * 1000) / 1000;

// 1. the nine check cases
const M = 'Maple|1.18–1.25"', A = 'Ash|1.18–1.25"', A15 = 'Ash|1.5"', ALL = [8, 10, 12, 14], LOW = [8, 10];
const cases = [
  ["A", M, 38, ALL, [8, 0.667, 8.667, 3], "1st. 10'  2nd. 14'", []],
  ["B", M, 62, ALL, [30, 47.766, 8, 17.776], "1st. 12'  2nd. 14'", ['14\' offcut: save 40" for one 38"']],
  ["C", M, 62, LOW, [30, 47.766, 8, 17.776], "1st. 8'  2nd. 10'", ['10\' offcut: save 54" for one 44"']],
  ["D", M, 116.875, ALL, [null, null, 23.125, 3.125], "1st. 14'  2nd. 12'", ['14\' offcut: save 47.125" for one 44"']],
  ["E", M, 130, LOW, [null, null, 10, 34], "None on hand. Best to buy: 12'", []],
  ["F", M, 170, ALL, [null, null, null, null], "No stock fits. Split or special order.", []],
  ["G", M, 74, ALL, [18, 23.644, 4, 8], "1st. 12'  2nd. 14'", ['12\' offcut: save 66" for one 62"']],
  ["H", A, 74, ALL, [18, 4, 14, 8], "1st. 10'  2nd. 14'", ['10\' offcut: save 42" for one 38"']],
  ["I", A15, 62, ALL, [30, 54, 8, 20], "1st. 12'  2nd. 14'", []]
];
let nine = 0;
for (const [id, g, s, oh, want, line, off] of cases) {
  const r = L.pick(g, s, oh), got = r.rows.map(x => x.viable ? r3(x.scrap) : null);
  if (JSON.stringify(got) === JSON.stringify(want) && r.line === line && JSON.stringify(r.offcuts) === JSON.stringify(off)) nine++;
  else console.log(`   case ${id}: ${r.line} | ${r.offcuts.join("; ")} | ${JSON.stringify(got)}`);
}
ok("The per-size pick rule's nine check cases (A to I) all pass", nine === 9, `${nine} of 9`);

// 2 and 3. the benchmark
const B = JSON.parse(fs.readFileSync(path.join(__dirname, "lumber_bench.json"), "utf8"));
const RULES0 = L.rulesFrom({}); RULES0.prem = {};
const { BUNDLES, LONGS } = L.bundlesFrom([["6/7'", 7, 6], ["7'", 7, 7], ["7/8'", 8, 7], ["8'", 8, 8], ["9'", 9, 9], ["9/10'", 10, 9], ["10'", 10, 10], ["11/12'", 12, 11], ["13/14'", 14, 13], ["15/16'", 16, 15]]
  .map(([key, long_ft, short_ft]) => ({ key, long_ft, short_ft })));
let same = 0, diffs = [], ratios = [], ms = [];
for (const b of B) {
  const STOCK = { [b.key]: { min: 0, r: b.stock } }, sp = b.key.split("|")[0];
  const P = L.makePlanner({ RULES: RULES0, BUNDLES, LONGS, STOCK, RACK: [], HOMES: [], QUEUE: [] });
  const items = b.items.map(([start, need]) => ({ key: String(start), start, need }));
  const t0 = process.hrtime.bigint();
  const mix = P.planGroup(sp, b.g, items, { noCredit: true, noRack: true, planned: {} });
  ms.push(Number(process.hrtime.bigint() - t0) / 1e6);
  const one = P.planGroup(sp, b.g, items, { noCredit: true, noRack: true, single: true, planned: {} });
  if (r3(mix.boardIn) === b.proto_mix && r3(one.boardIn) === b.proto_one && mix.unmet.length === b.proto_unmet) same++;
  else diffs.push(`${b.key} ${JSON.stringify(b.items)}: ${r3(mix.boardIn)} vs ${b.proto_mix}`);
  if (b.best_in && !mix.unmet.length) ratios.push(mix.boardIn / b.best_in);
}
ok(`The planner takes exactly the board the design prototype took, on all ${B.length} benchmark batches (mixed and one size per board)`, same === B.length, diffs.slice(0, 2).join("; "));
const mean = ratios.reduce((a, x) => a + x, 0) / ratios.length, worst = Math.max(...ratios), within = ratios.filter(x => x <= 1.02).length / ratios.length;
ok(`Against the best possible cut on ${ratios.length} batches: within 2% on average (+${((mean - 1) * 100).toFixed(2)}%), 90%+ of batches within 2% (${(within * 100).toFixed(0)}%), none past 6% (worst +${((worst - 1) * 100).toFixed(1)}%)`,
   ratios.length >= 100 && mean <= 1.02 && within >= 0.9 && worst <= 1.06);
ms.sort((a, b) => a - b);
ok(`A plan is quick enough for a tablet (median ${ms[ms.length >> 1].toFixed(1)} ms here; under 50 ms)`, ms[ms.length >> 1] < 50);

// 4. the data shapes, as lumber_data() sends them
const data = {
  rules: { allowance: 0.15, trim: 4, short_share: 0.22, keep_weeks: 6, keep_queue: 0.9, keep: 0.75, rack_price: 0.5, min_line: 4, small_max: 44,
           prem_11: 0.05, prem_12: 0.05, prem_13: 0.12, prem_14: 0.12, prem_15: 0.2, prem_16: 0.2, long_piece: 140 },
  ranges: [{ key: "8'", long_ft: 8, short_ft: 8 }, { key: "9/10'", long_ft: 10, short_ft: 9 }, { key: "11/12'", long_ft: 12, short_ft: 11 }, { key: "13/14'", long_ft: 14, short_ft: 13 }],
  items: [{ id: "m6", name: "Maple 6/4", species: "Maple", sp: "maple", stock: "6/4", nom: 1.5, min_bf: 300 }, { id: "w4", name: "Walnut 4/4 SB", species: "Walnut SB", sp: "walnut sb", stock: "4/4", nom: 1 }],
  on_hand: [{ item_id: "m6", range_key: "11/12'", board_feet: 1000 }, { item_id: "m6", range_key: "13/14'", board_feet: 250 }, { item_id: "m6", range_key: null, board_feet: 400 },
            { item_id: "m6", range_key: "8'", board_feet: 0 }],
  rack: [{ item_id: "m6", sp: "maple", stock: "6/4", len_in: 66, width_in: 30, home: "Zz" }],
  homes: [{ species: "Maple", sp: "maple", g: '1.18–1.25"', C: 64, weekly: 10, avgW: 30, name: '62" tops at 1.25"', one: '62" top', small: false, jobs: 40 }],
  queue: [
    { job_id: "J1", sheet_number: 1, project_id: "PROJ-1", item_code: "TT-74", finish_by: "2026-12-20", tops: [{ sp: "maple", species: "Maple", thickness: 1.25, width: 30, length: 72, qty: 2 }] },
    { job_id: "J2", sheet_number: 1, project_id: "PROJ-2", item_code: "TT-62", finish_by: "2026-12-22", tops: [{ sp: "maple", species: "Maple", thickness: 1.25, width: 36, length: 60, qty: 1 }] },
    { job_id: "J3", sheet_number: 2, project_id: "PROJ-3", item_code: "CB", finish_by: "2026-12-23", tops: [{ sp: null, species: "Zebrawood", thickness: 1.25, width: 14, length: 20, qty: 1 }, { leave_out: true, species: "Steel", thickness: 1, width: 1, length: 1, qty: 1 }] }]
};
const F = L.fromData(data, [{ job_id: "J1", sheet_number: 1 }]);
ok("Stock is by wood and bundle range in board feet; a delivery with no range and an empty range aren't planned with; 4/4 isn't a top stock",
   JSON.stringify(F.STOCK["maple|6/4"].r) === JSON.stringify({ "11/12'": 1000, "13/14'": 250 }) && F.STOCK["maple|6/4"].min === 300 && !F.STOCK["walnut sb|4/4"].r["8'"], JSON.stringify(F.STOCK));
const sups = F.planner.suppliesFor("maple", '1.18–1.25"', {});
const w12 = sups.find(s => s.sid === "maple|6/4|11/12'|12"), w11 = sups.find(s => s.sid === "maple|6/4|11/12'|11");
ok("A mixed bundle is taken as 78% its longer length and 22% its shorter, in inches of width (11/12': 1000 bd ft → 520\" of 12' and 160\" of 11')",
   w12 && w11 && Math.abs(w12.w - 1000 * 0.78 * 12 / (1.5 * 12)) < 0.01 && Math.abs(w11.w - 1000 * 0.22 * 12 / (1.5 * 11)) < 0.01, JSON.stringify(sups.map(s => [s.sid, r3(s.w)])));
ok("At or below its 13'+ minimum (250 against 300), 13'+ is held: offered only for pieces over 140\"", sups.filter(s => s.id === "13/14'").every(s => s.held) && sups.some(s => s.id === "13/14'"));
ok("The rack's offcuts come in as lots of one wood and length", sups.some(s => s.kind === "rack" && s.len === 66 && s.w === 30));
const pc = L.piecesFor(data.queue[0], F.RULES);
ok("A sheet's tops become pieces: start = length + 2\", width needed = width × qty + 15%", pc.pieces.length === 1 && pc.pieces[0].start === 74 && Math.abs(pc.pieces[0].need - 69) < 1e-9 && pc.pieces[0].g === '1.18–1.25"');
const pc3 = L.piecesFor(data.queue[2], F.RULES);
ok("A top that isn't lumber, or whose species isn't matched, is left out with the reason", pc3.pieces.length === 0 && pc3.skipped.length === 2 && /isn't matched/.test(pc3.skipped[0].why) && pc3.skipped[1].why === "not lumber");
ok("The queue is every waiting sheet but the one in hand", F.QUEUE.length === 1 && F.QUEUE[0].sheet === "PROJ-2 TT-62" && F.QUEUE[0].start === 62);
ok("1\" tops fall back on 6/4 planed down; 1.5\" tops come from 7/4 or 8/4; thickness reads to its group", L.groupOf(1) === '1"' && L.groupOf(1.25) === '1.18–1.25"' && L.groupOf(1.5) === '1.5"' && L.GROUP_ALSO['1"'][0] === "6/4");

// 5. the cut list for the table in hand, with a job waiting
const G = L.groupPieces(pc.pieces)[0];
const plan = L.planCutList(F.planner, G, { planned: {} });
const total = plan.lines.reduce((a, l) => a + l.cut.reduce((b, c) => b + (c.start === 74 ? c.n : 0), 0) * l.w, 0);
const credit = plan.lines.find(l => l.credit && l.credit.queue);
ok("The cut list covers the table in hand (69\" of 74\" pieces) and leaves nothing unmet", Math.abs(total - 69) < 0.01 && plan.unmet.length === 0, JSON.stringify(plan.lines.map(l => [l.sid, r3(l.w), l.cut])));
ok("…its end is saved for the waiting job, at 90% of fresh board (12' board: 74\" + a 66\" end for the 62\" table)", !!credit && credit.credit.C === 62 && credit.credit.keep === 0.9 && credit.ft === 12,
   JSON.stringify(plan.lines.map(l => [l.sid, l.credit]))); 
ok("…and says what one size per board from fresh board would have taken (94.875 bd ft of 11', end scrapped, against 103.5 of 12' whose 66\" end feeds the waiting table)",
   plan.oneBf === 94.875 && plan.bf === 103.5, `${plan.oneBf} vs ${plan.bf}`);
const held = L.heldFor(F.planner, F.STOCK, G);
ok("The page is told 13'+ is held back for this wood", held === true);
console.log(`\n${pass} PASS, ${fail} FAIL`); process.exit(fail ? 1 : 0);
