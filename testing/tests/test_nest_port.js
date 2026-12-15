// 14 Dec: sf-nest.js, the app's Dragon nest writer and planner, held to the Production Processor's reference
// (helpers/dragon_nest_ref.py v1.0, DRAGON_NESTING_HANDOFF.md) and to the files Dragon itself saved (testing/dragon/).
//   OUT=<folder with sf-nest.js>  DRAGON=<folder with parts/ and dragon_saved/; default testing/dragon>  node test_nest_port.js
// No database. Python runs the reference; without python3 the lines that need it SKIP themselves.
// What it shows: the number code and digits equal the reference's on 4,000 numbers; every part file reads the same; a
// nest Dragon saved is rebuilt line for line; what sf-nest.js writes equals what the reference writes, byte for byte,
// marks on and off; a written nest reads back clean and each kind of damage is caught; the planner keeps the stick rule
// on every stick of 300 made-up runs, loses no part, gives the same plan twice, and matches the handoff's worked example.
const fs = require("fs"), path = require("path"), os = require("os"), cp = require("child_process");
const SF = "/home/claude/sf";
const OUT = process.env.OUT || SF + "/out";
const N = require([OUT, SF + "/out", SF + "/test", SF + "/repo"].map(d => path.join(d, "sf-nest.js")).find(f => fs.existsSync(f)));
const DRAGON = [process.env.DRAGON, SF + "/out/testing/dragon", SF + "/test/testing/dragon", SF + "/repo/testing/dragon"].filter(Boolean).find(d => fs.existsSync(path.join(d, "parts")));
const DUMP = [SF + "/out/testing/helpers", SF + "/base", SF + "/test/testing/helpers", SF + "/repo/testing/helpers"].map(d => path.join(d, "dragon_ref_dump.py"))
  .find(f => fs.existsSync(f) && fs.existsSync(path.join(path.dirname(f), "dragon_nest_ref.py")));
let pass = 0, fail = 0;
const ok = (n, c, x = "") => { c ? pass++ : fail++; console.log(`${c ? "PASS" : "FAIL"}  ${n}${x ? "  — " + x : ""}`); };
const skip = (n, why) => console.log(`SKIP ${n}: ${why}`);
const py = (args, input) => cp.execFileSync("python3", ["-I", DUMP, ...args], { input, maxBuffer: 1 << 28 }).toString();
let HAVE_PY = !!DUMP; if (HAVE_PY) try { cp.execFileSync("python3", ["-I", "-c", "print(1)"]); } catch (e) { HAVE_PY = false; }
const rnd = (() => { let s = 20261214; return () => { s = (Math.imul(s, 1664525) + 1013904223) >>> 0; return s / 4294967296; }; })();   // the same numbers every run
const read = (f) => new Uint8Array(fs.readFileSync(f));
const stripIds = (lines) => lines.map(l => l.replace(/^(\s*)(ID|GroupID|ParentID): \{.*\}$/, "$1$2: {}"));
const sameNumber = (x, y) => { try { return Math.abs(parseFloat(N.val(x)) - parseFloat(N.val(y))) < 1e-9 && x.split("{")[0] === y.split("{")[0]; } catch (e) { return false; } };
const sameBlock = (a, b) => { const A = stripIds(a), B = stripIds(b); return A.length === B.length && A.every((x, i) => x === B[i] || sameNumber(x, B[i])); };
function sameActions(A, B) {      // cuts, holes and layout marks in the same order; label strokes the same set in any order
  if (A.length !== B.length) return false;
  const cutA = A.filter(a => !N.isLabel(a)), cutB = B.filter(b => !N.isLabel(b));
  if (cutA.length !== cutB.length || !cutA.every((a, i) => sameBlock(a, cutB[i]))) return false;
  const left = B.filter(b => N.isLabel(b));
  for (const a of A.filter(a => N.isLabel(a))) { const k = left.findIndex(b => sameBlock(a, b)); if (k < 0) return false; left.splice(k, 1); }
  return !left.length;
}

// ---------- 1. numbers
ok("The number code: 0, 1, 12, 60, 0.5, 0.155 and 239 are written as the handoff says", N.num(0) === "{3}" && N.num(1) === "{4}" && N.num(12) === "{54}" && N.num(60) === "{39}"
  && N.num(0.5) === "{712}" && N.num(0.155) === "{77202}" && N.num(239) === "{;64}");
ok("A code reads back as the text it was made from, 18-digit IDs included", ["0", "1", "12", "5.46875", "0.074700000000000003", "639322661989962434"].every(v => N.dec(N.enc(v)) === v));
ok("Digits: 0.0747 is 0.074700000000000003, a third is 0.33333333333333331, a tie rounds to even (2^-25)", N.g17(0.0747) === "0.074700000000000003"
  && N.g17(1 / 3) === "0.33333333333333331" && N.g17(Math.pow(2, -25)) === "2.9802322387695312e-08" && N.g17(1e-7) === "9.9999999999999995e-08" && N.g17(-12.5) === "-12.5");
if (HAVE_PY) {
  const nums = [0, 1, -1, 12, 239, 0.155, 0.5, 10.5, 1e15, 1e16, 123456789012345680, 1e-5, 1.5e-5, 0.0001, Math.pow(2, -25), Math.pow(2, -30) * 3, 5e-324, 1.7976931348623157e308, -0.0747, 12.655000007874017];
  for (let i = 0; i < 4000; i++) { const k = i % 4; nums.push(k === 0 ? rnd() * 300 : k === 1 ? Math.round(rnd() * 3e5) / 1e3 : k === 2 ? (rnd() - 0.5) * Math.pow(10, Math.floor(rnd() * 40) - 20) : Math.round(rnd() * 4800) / 16); }
  const ref = JSON.parse(py(["nums"], JSON.stringify(nums))); const bad = nums.filter((v, i) => N.num(v) !== ref[i]);
  ok(`${nums.length} numbers are written exactly as the reference writes them`, bad.length === 0, bad.length ? `first: ${bad[0]} → ${N.num(bad[0])}, reference ${ref[nums.indexOf(bad[0])]}` : "");
} else skip("numbers against the reference", "no python3 or no helpers/dragon_ref_dump.py here");

// ---------- 2. the stick rule
ok("The stick rule: eighteen 12\" parts fit a 240\" stick entered as 239, nineteen don't", N.fits(new Array(18).fill(12), 239) && !N.fits(new Array(19).fill(12), 239));
ok("Stick used: 12 + 12 + 12.5 takes 37.655\"", Math.abs(N.used([12, 12, 12.5]) - 37.655) < 1e-9);
ok("A leftover of 39.655\" goes back on the rack, 39.6\" is for the saw, 27.9\" is scrap", N.tailClass(39.655) === "stock" && N.tailClass(39.6) === "hand" && N.tailClass(27.9) === "waste");
ok("An entered length loses 1\" and is given to Dragon in whole inches, rounded down (240 → 239, 96.5 → 95, 40.99 → 39)", N.given(240) === 239 && N.given(96.5) === 95 && N.given(40.99) === 39);

// ---------- 3. the files Dragon saved
if (!DRAGON) { ok("The Dragon test files are in the kit (testing/dragon)", false, "not found"); }
else {
  const saved = path.join(DRAGON, "dragon_saved"), partdir = path.join(DRAGON, "parts"), known = new Map();
  for (const f of fs.readdirSync(saved).sort()) {
    const raw = read(path.join(saved, f));
    ok(`${f}: starts with the byte-order mark and has Windows line ends`, raw[0] === 0xEF && raw[1] === 0xBB && raw[2] === 0xBF && Buffer.from(raw).includes("\r\n"));
    const lines = N.textOf(raw).split("\n");
    const off = lines.filter(l => /^\s*(?!ID|GroupID|ParentID)\w+: \{.*\}$/.test(l)).filter(l => parseFloat(N.val(N.num(parseFloat(N.val(l))))) !== parseFloat(N.val(l)));
    ok(`${f}: every number Dragon wrote is read and written back as the same value`, off.length === 0, off[0] || "");
    if (!f.endsWith(".btnp")) continue;
    const nest = N.readNest(raw); let layout = true, slid = true;
    for (const s of nest.sticks) { let x = N.FIRST;
      for (const p of s.parts) { if (Math.abs(p.x - x) > 1e-6) layout = false;
        if (!sameActions(nest.masters.get(p.master).actions.map(a => N.slide(a, p.x)), p.actions)) slid = false;
        x += p.length + N.WEB; } }
    const placed = nest.sticks.reduce((t, s) => t + s.parts.length, 0);
    ok(`${f}: Dragon's own layout is the rule's (first part at 0.155", each next one a part and 0.5" on): ${placed} placements`, layout);
    ok(`${f}: every placed part is its master slid along the stick, nothing else changed`, slid);
    for (const m of nest.masters.values()) if (!known.has(m.name)) known.set(m.name, m);
    // writing the same layout gives Dragon's file back
    const h = nest.head, mat = { MaterialName: h[9].slice(14), MaterialWidth: h[10].slice(15), MaterialWallThick: h[11].slice(15), MaterialHeight: h[12].slice(16),
      MaterialHeight2: h[13].slice(17), MaterialCorner: h[14].slice(16), MaterialType: h[16].slice(14) };
    const asPart = new Map([...nest.masters].map(([k, m]) => [k, Object.assign({}, m, { version: h[2].slice(9), machine: h[28].slice(13), material: mat })]));
    const mine = N.nest(h[4].slice(6), h[5].slice(6), nest.sticks.map(s => [s.length, s.parts.map(p => asPart.get(p.master))]), { dead: 0 });   // Luke's test nests weren't held to the dead zone
    const back = N.readNest(mine), noflip = (ls) => ls.filter(l => !l.startsWith("AllowFlips"));
    const m1 = [...nest.masters.values()], m2 = [...back.masters.values()];
    ok(`${f}: rebuilt, the header is Dragon's (but AllowFlips, which the shop writes False)`, JSON.stringify(noflip(back.head)) === JSON.stringify(noflip(h)));
    ok(`${f}: rebuilt, the parts, their colours and their cut lists are Dragon's`, m1.length === m2.length && m1.every((m, i) => m.name === m2[i].name && m.length === m2[i].length && m.color === m2[i].color
      && JSON.stringify(m.actions) === JSON.stringify(m2[i].actions)));
    ok(`${f}: rebuilt, every stick and every placement is Dragon's`, nest.sticks.length === back.sticks.length && nest.sticks.every((s, i) => { const t = back.sticks[i];
      return s.name === t.name && s.length === t.length && s.qty === t.qty && s.parts.length === t.parts.length
        && s.parts.every((p, j) => p.name === t.parts[j].name && Math.abs(p.x - t.parts[j].x) < 1e-9 && p.length === t.parts[j].length && sameActions(t.parts[j].actions, p.actions)); }));
    if (![...nest.masters.values()].some(m => m.actions.some(N.isLabel))) {
      const a = stripIds(noflip(mine.split("\r\n"))), b = stripIds(noflip(lines));
      ok(`${f}: rebuilt line for line (${b.length} lines, ID numbers aside)`, a.length === b.length && a.every((x, i) => x === b[i] || sameNumber(x, b[i])));
    }
    ok(`${f}: Dragon's own file passes the check a written nest must pass`, N.verifyNest(raw, { dead: 0 }).length === 0, N.verifyNest(raw, { dead: 0 }).join("; "));
  }

  // ---------- 4. part files read as the reference reads them
  const files = []; for (const d of fs.readdirSync(DRAGON).sort().map(d => path.join(DRAGON, d)).filter(d => fs.statSync(d).isDirectory())) for (const f of fs.readdirSync(d).sort()) if (f.endsWith(".btdp")) files.push(path.join(d, f));
  const mineParts = Object.fromEntries(files.map(f => [path.basename(f), N.readPart(read(f))]));
  if (HAVE_PY) {
    const ref = JSON.parse(py(["parts", DRAGON]));
    const bad = Object.keys(ref).filter(f => { const r = ref[f], p = mineParts[f];
      return !p || r.error || p.name !== r.name || p.version !== r.version || p.length !== r.length || p.qty !== r.qty || p.machine !== r.machine || p.plain !== r.plain || p.labelled !== r.labelled
        || JSON.stringify(p.material) !== JSON.stringify(Object.fromEntries(N.MATERIAL_KEYS.map(k => [k, r.material[k]])))
        || JSON.stringify(p.actions.map(a => a.length)) !== JSON.stringify(r.actions) || JSON.stringify(p.actions.map(a => a[0])) !== JSON.stringify(r.first); });
    ok(`${Object.keys(ref).length} part files read the same as the reference reads them: name, length, quantity, material, plain, labelled, every action`, bad.length === 0 && Object.keys(ref).length === files.length, bad.join(", "));
  } else skip("part files against the reference", "no python3 here");
  const P = (n) => mineParts[Object.keys(mineParts).find(f => f.startsWith(n))];
  ok("Read from the files: the plain cross member is 10\" × 20, plain, unlabelled; the labelled leg is 29\" × 80 in 2\" tube, plain; the mitered part isn't plain",
    P("Written - plain cross").length === 10 && P("Written - plain cross").qty === 20 && P("Written - plain cross").plain && !P("Written - plain cross").labelled
    && P("Written - plain leg").length === 29 && P("Written - plain leg").qty === 80 && P("Written - plain leg").plain && P("Written - plain leg").labelled
    && P("Written - plain leg").material.MaterialName === '2.000" x 2.000" - 0.080" Square' && !P("Written - miter").plain && !P("T01").plain);
  const sameMaster = Object.keys(mineParts).filter(f => known.has(mineParts[f].name) && sameActions(mineParts[f].actions, known.get(mineParts[f].name).actions));
  ok("Where a nest Dragon saved holds one of these parts with its path untouched, reading the part file gives Dragon's own cut list", sameMaster.length >= 2, sameMaster.join(", "));
  let threw = ""; try { N.readPart("Bend-Tech Dragon Part: DocType:BTF\nInterface: Designer\nVersion: 1.17.21.0\n PartSettings; [1]\n Name: x\n"); } catch (e) { threw = e.message; }
  ok("A part with no Cut Start and Cut End is refused, in words", /exactly one Cut Start and one Cut End/.test(threw), threw);
  threw = ""; try { N.readPart(read(path.join(saved, fs.readdirSync(saved).find(f => f.endsWith(".btnp"))))); } catch (e) { threw = e.message; }
  ok("A nest file handed in as a part is refused", /not a Dragon part file/.test(threw), threw);

  // ---------- 5. what sf-nest.js writes is what the reference writes, byte for byte
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), "nest-"));
  const by = (n) => files.find(f => path.basename(f).startsWith(n));
  const layouts = [
    { name: "One inch, three jobs", sticks: [[239, ["Label Test 4", "T01", "T02", "T01", "Label Test 5"]], [95, ["T02", "Label Test 4"]], [239, ["T01"]]] },
    { name: "One inch square, mitered and plain", sticks: [[239, ["Written - miter", "Written - miter", "Written - plain cross", "Written - hole", "T05"]], [143, ["Written - plain cross", "Written - plain cross", "Written - hole"]]] },
    { name: "Two inch legs", sticks: [[239, new Array(7).fill("Written - plain leg")], [239, ["T06", "Written - plain leg", "T06"]]] },
    { name: "Round tube", sticks: [[239, ["T08", "T08", "T08"]]] }];
  let written = null;
  for (const lay of layouts) for (const marks of [true, false]) {
    const start = 639010000000000000n + BigInt(layouts.indexOf(lay)) * 1000000n;
    const ids = (() => { let t = start; return () => "{" + N.enc(String(t++)) + "}"; })();
    const parts = new Map(); const part = (n) => { const f = by(n); if (!parts.has(f)) parts.set(f, N.readPart(read(f), f)); return parts.get(f); };
    const text = N.nest(lay.name, "12/14/2026", lay.sticks.map(([len, ps]) => [len, ps.map(part)]), { marks, ids });
    const bytes = N.toBytes(text); if (!written && marks) written = { bytes, text };
    const bad = N.verifyNest(bytes);
    ok(`${lay.name}, marks ${marks ? "on" : "off"}: the written nest reads back clean (block counts, parents, layout, dead zone)`, bad.length === 0, bad.join("; "));
    if (!marks) ok(`${lay.name}, marks off: no label stroke is left, and every cut, hole and layout mark still is`, !/Part ID Text:/.test(text)
      && (text.match(/Description: (?!Part ID Text)/g) || []).length === (N.nest(lay.name, "12/14/2026", lay.sticks.map(([len, ps]) => [len, ps.map(part)]), { ids }).match(/Description: (?!Part ID Text)/g) || []).length);
    if (HAVE_PY) {
      const spec = path.join(tmp, "spec.json"), out = path.join(tmp, "ref.btnp");
      fs.writeFileSync(spec, JSON.stringify({ name: lay.name, date: "12/14/2026", start: String(start), marks, sticks: lay.sticks.map(([len, ps]) => [len, ps.map(by)]) }));
      py(["nest", spec, out]);
      const ref = fs.readFileSync(out);
      ok(`${lay.name}, marks ${marks ? "on" : "off"}: byte for byte what the reference writes (${(bytes.length / 1024).toFixed(0)} KB)`, Buffer.compare(Buffer.from(bytes), ref) === 0,
        `${bytes.length} bytes here, ${ref.length} from the reference`);
    } else skip(`${lay.name}, marks ${marks ? "on" : "off"}: byte for byte against the reference`, "no python3 here");
  }
  let mixed = ""; try { N.nest("x", "12/14/2026", [[239, [N.readPart(read(by("T01"))), N.readPart(read(by("T06")))]]]); } catch (e) { mixed = e.message; }
  ok("Two materials in one nest are refused", /one material/.test(mixed), mixed);
  let tooLong = ""; try { N.nest("x", "12/14/2026", [[40, new Array(3).fill(N.readPart(read(by("T01"))))]]); } catch (e) { tooLong = e.message; }
  ok("A stick whose parts reach the dead zone is refused (three 12\" parts on a 40\" stick)", /do not fit/.test(tooLong), tooLong);

  // ---------- 6. the check on a written nest catches each kind of damage
  const lines = written.text.split("\r\n");
  const damaged = (fn) => { const L = lines.slice(); fn(L); return N.verifyNest(L.join("\r\n")); };
  const iPart = lines.findIndex(l => l.startsWith(" StockPart;")), iStart = lines.findIndex((l, i) => i > iPart && l.startsWith("  StartX:")), iParent = lines.findIndex((l, i) => i > iPart && l.startsWith("  ParentID:"));
  const second = lines.findIndex((l, i) => i > iStart && l.startsWith("  StartX:"));
  ok("Damage caught: a line lost from inside a part", damaged(L => L.splice(iPart + 12, 1)).some(b => /says \d+ lines and holds/.test(b)));
  ok("Damage caught: a placed part that names no part in the file", damaged(L => { L[iParent] = "  ParentID: " + N.num(5); }).some(b => /names a part that isn't in the file/.test(b)));
  ok("Damage caught: a part moved off the layout rule", damaged(L => { L[second] = "  StartX: " + N.num(40); }).some(b => /the layout puts it at/.test(b)));
  ok("Damage caught: a stick too short for its parts and the dead zone", damaged(L => { const i = L.findIndex(l => l.startsWith(" TotalLength:")); L[i] = " TotalLength: " + N.num(60); }).some(b => /reach into the last/.test(b)));
  ok("Damage caught: plain line ends instead of Dragon's", N.verifyNest(written.text.replace(/\r\n/g, "\n")).some(b => /CR LF/.test(b)));
  ok("Damage caught: no byte-order mark", N.verifyNest(new TextEncoder().encode(written.text)).some(b => /byte-order mark/.test(b)));

  // ---------- 8. a big run split into several files
  const leg = N.readPart(read(by("Written - plain leg")), "leg"), run = []; for (let i = 0; i < 6; i++) run.push({ given: 239, parts: new Array(7).fill(leg) });
  const one = N.buildFiles({ name: "Legs", date: "12/14/2026", sticks: run, marks: true, maxMb: 50 });
  const many = N.buildFiles({ name: "Legs", date: "12/14/2026", sticks: run, marks: true, maxMb: 2.5 });
  ok(`A run under the size limit is one file (${(one[0].text.length / 1048576).toFixed(1)} MB); over it, it is split by stick, each file whole and at about the limit or under`, one.length === 1 && many.length > 1
    && many.every(f => N.verifyNest(N.toBytes(f.text)).length === 0 && f.text.length <= 2.5 * 1048576 * 1.05) && many.map(f => f.sticks).flat().join() === "0,1,2,3,4,5"
    && many.every((f, i) => f.name === `Legs (${i + 1} of ${many.length})`), many.map(f => (f.text.length / 1048576).toFixed(1) + " MB").join(", "));
  ok("Marks off makes the same run a fraction of the size", N.buildFiles({ name: "Legs", date: "12/14/2026", sticks: run, marks: false })[0].text.length < one[0].text.length / 5);
  fs.rmSync(tmp, { recursive: true, force: true });
}

// ---------- 7. the planner
const legs = (plain) => [{ id: "leg", length: 29, owed: 80, plain }];
let p = N.plan({ parts: legs(false), cutoffs: [], full: { length: 240 } });
ok("The handoff's example: 80 legs at 29\" on 20' sticks is 12 sticks, seven a stick, each tail 32.845\" for the saw", p.totals.sticks === 12 && p.sticks[0].parts.length === 7 && Math.abs(p.sticks[0].tail - 32.845) < 1e-9 && p.sticks[0].cls === "hand" && p.totals.unplaced === 0);
p = N.plan({ parts: legs(true), cutoffs: [], full: { length: 240 } });
ok("The same legs, plain: one more sawn from each tail, so 10 sticks, 70 on the Dragon and 10 by saw", p.totals.sticks === 10 && p.totals.parts === 70 && p.totals.sawn === 10 && p.sticks.every(s => s.saw.length === 1 && s.saw[0].n === 1));
p = N.plan({ parts: [{ id: "a", length: 29, owed: 6, plain: false }, { id: "b", length: 12, owed: 4, plain: false }], cutoffs: [96, 60.5, 30], full: { length: 240 } });
ok("Cutoffs he entered are used before a full stick is opened; one nothing fits is left out and said so", p.sticks.length && p.sticks.filter(s => s.kind === "cutoff").length === 2
  && p.notUsed.length === 1 && p.notUsed[0].entered === 30 && p.sticks.findIndex(s => s.kind === "full") > p.sticks.map(s => s.kind).lastIndexOf("cutoff") || !p.sticks.some(s => s.kind === "full"), JSON.stringify(p.sticks.map(s => [s.kind, s.entered, s.parts.length])));
p = N.plan({ parts: [{ id: "a", length: 29, owed: 30, plain: false }], cutoffs: [], full: { length: 240, count: 2 } });
ok("With two full sticks and no more, 14 go on and 16 are left for another run", p.totals.parts === 14 && p.totals.unplaced === 16 && p.left[0].n === 16);
p = N.plan({ parts: [{ id: "long", length: 250, owed: 1, plain: false }, { id: "a", length: 20, owed: 2, plain: false }], cutoffs: [], full: { length: 240 } });
ok("A part longer than a stick can hold is left off and the rest still planned", p.left.length === 1 && p.left[0].id === "long" && p.totals.parts === 2);
p = N.plan({ parts: [{ id: "a", length: 29, owed: 3, plain: false }], cutoffs: [], full: null });
ok("With no stick length for the tube and no cutoffs, nothing is planned", p.sticks.length === 0 && p.totals.unplaced === 3);
const jobA = [{ id: "A leg", length: 70, owed: 4, plain: false }], jobB = [{ id: "B rail", length: 50, owed: 3, plain: false }];
const together = N.plan({ parts: jobA.concat(jobB), cutoffs: [], full: { length: 240 } }), apart = N.plan({ parts: jobA, cutoffs: [], full: { length: 240 } }).totals.sticks + N.plan({ parts: jobB, cutoffs: [], full: { length: 240 } }).totals.sticks;
ok(`Two jobs pooled take fewer sticks than one job at a time (${together.totals.sticks} against ${apart})`, together.totals.sticks < apart);
// 300 made-up runs: the rule on every stick, no part lost, saws only where allowed, the same plan twice
let broken = "", runs = 0;
for (let t = 0; t < 300 && !broken; t++) {
  const kinds = 1 + Math.floor(rnd() * 7), parts = [];
  for (let k = 0; k < kinds; k++) parts.push({ id: "p" + k, length: Math.round((6 + rnd() * 90) * 16) / 16, owed: 1 + Math.floor(rnd() * (rnd() < 0.2 ? 60 : 12)), plain: rnd() < 0.4 });
  const cutoffs = []; for (let k = Math.floor(rnd() * 5); k > 0; k--) cutoffs.push(Math.round((20 + rnd() * 200) * 4) / 4);
  const rules = { dead: 10.5, trim: 1, keep: 28, kerf: rnd() < 0.5 ? 0.125 : 0 };
  const input = { parts, cutoffs, full: rnd() < 0.9 ? { length: [192, 240, 288][Math.floor(rnd() * 3)], count: rnd() < 0.2 ? Math.floor(rnd() * 4) : null } : null, rules };
  const a = N.plan(input), b = N.plan(JSON.parse(JSON.stringify(input))); runs++;
  const len = Object.fromEntries(parts.map(x => [x.id, x.length])), plain = Object.fromEntries(parts.map(x => [x.id, x.plain]));
  if (JSON.stringify(a) !== JSON.stringify(b)) broken = `run ${t}: two plans from the same inputs differ`;
  for (const s of a.sticks) {
    if (!N.fits(s.parts.map(id => len[id]), s.given, rules.dead)) broken = `run ${t}: a stick breaks the stick rule`;
    if (s.given !== N.given(s.entered, rules)) broken = `run ${t}: a stick's given length isn't the entered length less the trim, rounded down`;
    if (s.saw.length && s.cls === "stock") broken = `run ${t}: a part is sawn from a leftover that goes back on the rack`;
    if (s.saw.some(x => !plain[x.id])) broken = `run ${t}: a part that isn't plain is sawn by hand`;
    if (s.saw.reduce((u, x) => u + x.n * len[x.id], 0) > s.tail + 1e-6) broken = `run ${t}: more is sawn from a tail than it holds`;
    if (!s.parts.length) broken = `run ${t}: a stick with no parts is in the plan`;
    if (s.kind === "cutoff" && !cutoffs.includes(s.entered)) broken = `run ${t}: a cutoff he didn't enter is used`;
  }
  for (const x of parts) { const n = (a.placed[x.id] || 0) + (a.sawn[x.id] || 0) + ((a.left.find(l => l.id === x.id) || {}).n || 0); if (n !== x.owed) broken = `run ${t}: ${x.id} owed ${x.owed}, planned ${n}`; }
  if (a.sticks.filter(s => s.kind === "cutoff").length + a.notUsed.length !== cutoffs.length) broken = `run ${t}: a cutoff is neither used nor listed as not used`;
  if (input.full && input.full.count != null && a.totals.full > input.full.count) broken = `run ${t}: more full sticks used than he has`;
  if (!input.full && a.totals.full) broken = `run ${t}: a full stick used with no stick length`;
  const firstFull = a.sticks.findIndex(s => s.kind === "full"); if (firstFull >= 0 && a.sticks.slice(firstFull).some(s => s.kind === "cutoff")) broken = `run ${t}: a cutoff is listed after a full stick`;
}
ok(`${runs} made-up runs: the stick rule holds on every stick, no part is lost or doubled, saws only for plain parts from tails the Dragon can't use, and the same inputs give the same plan`, !broken, broken);
const t0 = Date.now(); const big = []; for (let k = 0; k < 30; k++) big.push({ id: "q" + k, length: 8 + k * 2.3125, owed: 40, plain: k % 3 === 0 });
N.plan({ parts: big, cutoffs: [100, 130, 77.5, 201], full: { length: 288 } });
ok(`A big run (30 different parts, 1,200 pieces) is planned in a few seconds (${Date.now() - t0} ms)`, Date.now() - t0 < 8000);

console.log(`\n${pass} PASS, ${fail} FAIL`);
process.exit(fail ? 1 : 0);
