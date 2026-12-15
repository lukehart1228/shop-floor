/* sf-nest.js — Dragon nests written by the app (14 Dec 2026; design: the Metal nesting tab).
   Used by machine.html's Nest tab on the Bend-Tech (Dragon) computer, and by the kit's tests in Node.

   What it does, in ordinary code with no libraries:
     reads a Dragon part file (.btdp)            readPart()
     plans which parts go on which stick         plan()        cutoffs first, least waste, the same answer every time
     writes Dragon's nest file (.btnp)           nest(), buildFiles()
     reads a nest back and checks it             readNest(), verifyNest()

   It is a port of the Production Processor project's dragon_nest_ref.py v1.0 (DRAGON_NESTING_HANDOFF.md, 14 Dec),
   which rebuilds the nests Dragon itself saved. The kit's test_nest_port.js runs that reference's own self-test
   against this file and compares what the two write, byte for byte. Learned on Dragon CAM 1.17.21.0: after a
   Dragon update, run the test against a fresh Dragon save before trusting it.

   A part file is never changed: its cut list is copied into the nest as it is, slid along the stick. */
var SFNest = (function () {
  "use strict";
  const NEST_VERSION = "2026-12-14.1";
  const DRAGON_VERSION = "1.17.21.0";
  const FIRST = 0.155;      // Dragon trims this off the front of every stick before the first part (seen in every nest)
  const WEB = 0.5;          // Dragon's WebSize: lost between one part and the next (seen in every nest, written in the header)
  // The office's settings (metal_nest.sql keeps them; these are the starting values, Luke 14 Dec)
  const RULES = { dead: 10.5, trim: 1, keep: 28, kerf: 0.125, maxMb: 8 };
  const rulesOf = (r) => Object.assign({}, RULES, r || {});
  const EPS = 1e-9;

  // ------------------------------------------------------------------ numbers
  // Every number in both file types is written {text}: the decimal text, each character moved up the character
  // table, then the whole string reversed. Character i of n moves up 1, plus 1 if it is one of the first two,
  // plus 1 if it is one of the last two.
  const shifts = (n) => { const k = []; for (let i = 0; i < n; i++) k.push(1 + (i < 2 ? 1 : 0) + (i >= n - 2 ? 1 : 0)); return k; };
  function enc(text) {
    const k = shifts(text.length); let out = "";
    for (let i = text.length - 1; i >= 0; i--) out += String.fromCharCode(text.charCodeAt(i) + k[i]);
    return out;
  }
  function dec(code) {
    const n = code.length, k = shifts(n); let out = "";
    for (let i = 0; i < n; i++) out += String.fromCharCode(code.charCodeAt(n - 1 - i) - k[i]);
    return out;
  }
  /** A number as Python's format(v, ".17g") writes it: 17 significant digits, enough to give the exact value back.
      Worked from the value's exact decimal expansion and rounded half to even, so it matches the reference digit for digit. */
  function g17(v) {
    if (!isFinite(v)) throw new Error("not a number: " + v);
    const neg = v < 0 || Object.is(v, -0), a = Math.abs(v);
    if (a === 0) return neg ? "-0" : "0";
    const m = /^(\d)(?:\.(\d+))?e([+-]\d+)$/.exec(a.toExponential(100));
    const digits = m[1] + (m[2] || ""); let e = parseInt(m[3], 10);
    let head = digits.slice(0, 17).padEnd(17, "0"); const rest = digits.slice(17).replace(/0+$/, "");
    let up = false;
    if (rest.length) up = rest[0] > "5" || (rest[0] === "5" && (rest.length > 1 || (head.charCodeAt(16) - 48) % 2 === 1));
    if (up) {
      const d = head.split("").map(Number); let i = 16;
      while (i >= 0 && d[i] === 9) { d[i] = 0; i--; }
      if (i >= 0) d[i]++; else { d.unshift(1); d.pop(); e++; }
      head = d.join("");
    }
    let s;
    if (e < -4 || e >= 17) s = (head[0] + "." + head.slice(1)).replace(/0+$/, "").replace(/\.$/, "") + "e" + (e < 0 ? "-" : "+") + String(Math.abs(e)).padStart(2, "0");
    else if (e >= 0) { const fp = head.slice(e + 1).replace(/0+$/, ""); s = head.slice(0, e + 1) + (fp ? "." + fp : ""); }
    else s = "0." + ("0".repeat(-e - 1) + head).replace(/0+$/, "");
    return (neg ? "-" : "") + s;
  }
  /** A length or count as the files hold it: whole numbers bare, the rest with 17 significant digits. */
  function num(v) {
    v = Number(v);
    const s = Number.isInteger(v) && Math.abs(v) < 1e15 ? String(v === 0 ? 0 : v) : g17(v).replace("e", "E");
    return "{" + enc(s) + "}";
  }
  /** The decoded text inside {...} on a line. IDs are 18-digit whole numbers: keep them as text, never as a number. */
  function val(line) {
    const m = /\{(.*)\}/.exec(line);
    if (!m) throw new Error("no {number} on this line: " + String(line).slice(0, 60));
    return dec(m[1]);
  }
  /** New IDs: any 18-digit whole number not used elsewhere in the file. Dragon counts up from a clock value; so does this. */
  function idMaker(startMs) {
    let tick = BigInt(Math.floor(startMs == null ? Date.now() : startMs)) * 10000n + 621355968000000000n;
    return () => "{" + enc(String(tick++)) + "}";
  }

  // ------------------------------------------------------------------ the stick rule (handoff §5)
  /** What Dragon is given for a stick: the length entered, less the trim, in whole inches rounded down. */
  const given = (entered, rules) => Math.floor(Number(entered) - rulesOf(rules).trim + EPS);
  /** Stick used from the front edge to the end of the last part. */
  function used(lengths) { let s = 0; for (const l of lengths) s += l; return FIRST + s + WEB * Math.max(lengths.length - 1, 0); }
  /** stick = the length given to Dragon. Nothing may be cut in the dead zone at the chuck. */
  const fits = (lengths, stick, dead) => used(lengths) + (dead == null ? RULES.dead : dead) <= stick + EPS;
  const tail = (lengths, stick) => stick - used(lengths);
  /** The least a leftover must be to go back through the Dragon for a piece worth keeping (39.655" to start). */
  const stockMin = (rules) => { const R = rulesOf(rules); return R.keep + FIRST + R.dead + R.trim; };
  /** 'stock': back on the rack, the Dragon can still cut a keeper from it · 'hand': too short for the Dragon, long
      enough to saw a plain part from · 'waste': shorter than anything worth keeping. */
  function tailClass(t, rules) {
    const R = rulesOf(rules);
    if (t >= stockMin(R) - EPS) return "stock";
    return t >= R.keep - EPS ? "hand" : "waste";
  }

  // ------------------------------------------------------------------ reading a part
  const MATERIAL_KEYS = ["MaterialName", "MaterialWidth", "MaterialHeight", "MaterialHeight2", "MaterialCorner", "MaterialWallThick", "MaterialType"];
  const PART_FIRST = "Bend-Tech Dragon Part", NEST_FIRST = "Bend-Tech Dragon Nesting";

  /** A file's text: UTF-8 with or without its byte-order mark, Windows line ends made plain. */
  function textOf(bytesOrText) {
    if (typeof bytesOrText === "string") return bytesOrText.replace(/^﻿/, "").replace(/\r\n/g, "\n");
    return new TextDecoder("utf-8", { fatal: true }).decode(bytesOrText).replace(/^﻿/, "").replace(/\r\n/g, "\n");
  }
  /** Top-level blocks that start with `head;`: the first line and every indented line after it. */
  function blocks(lines, head) {
    const out = []; let i = 0;
    while (i < lines.length) {
      if (lines[i].startsWith(head + ";")) { let j = i + 1; while (j < lines.length && lines[j].startsWith(" ")) j++; out.push(lines.slice(i, j)); i = j; }
      else i++;
    }
    return out;
  }
  function field(lines, key, indent) {
    const p = " ".repeat(indent == null ? 1 : indent) + key + ":";
    const l = lines.find((x) => x.startsWith(p));
    if (l == null) throw new Error(`the file has no ${key} line`);
    return l.slice(p.length + 1);
  }
  function desc(action) {
    const l = action.find((x) => x.trim().startsWith("Description:"));
    if (l == null) throw new Error("an action in the file has no Description");
    return l.trim().slice("Description: ".length);
  }
  const isLabel = (action) => desc(action).startsWith("Part ID Text:");
  /** X of every path point of an action (the points under PathItem > Start / End). */
  function pathXs(action) {
    const xs = []; let inpath = false;
    for (let k = 0; k < action.length; k++) {
      const s = action[k].trim();
      if (s.startsWith("PathItem;")) inpath = true;
      else if (s.startsWith("LeadIn;") || s.startsWith("LeadOut;") || s.startsWith("BackupItem;")) inpath = false;
      else if (inpath && (s === "Start;" || s === "End;")) xs.push(parseFloat(val(action[k + 1])));
    }
    return xs;
  }
  /** A .btdp as the nest needs it. `actions` are the part's UserAction blocks, untouched, in cutting order: Cut Start,
      then holes, marks and label strokes in file order, then Cut End (the order Dragon nests them in). */
  function readPart(bytesOrText, key) {
    const L = textOf(bytesOrText).split("\n");
    if (!L[0].startsWith(PART_FIRST)) throw new Error("not a Dragon part file");
    const acts = blocks(L, "UserAction");
    const start = acts.filter((a) => desc(a) === "Cut Start"), end = acts.filter((a) => desc(a) === "Cut End");
    const mid = acts.filter((a) => desc(a) !== "Cut Start" && desc(a) !== "Cut End");
    if (start.length !== 1 || end.length !== 1) throw new Error("a part needs exactly one Cut Start and one Cut End");
    const flat = (xs) => xs.length > 0 && Math.max(...xs) - Math.min(...xs) < 0.001;
    const square = flat(pathXs(start[0])) && flat(pathXs(end[0]));
    const name = field(L, "Name");
    const lenLine = L.find((l) => l.startsWith(" ModelLength:")), qtyLine = L.find((l) => l.startsWith("Quantity:")), machLine = L.find((l) => l.startsWith("Machine:"));
    if (lenLine == null) throw new Error("the file has no ModelLength line");
    if (qtyLine == null) throw new Error("the file has no Quantity line");
    const material = {}; for (const k of MATERIAL_KEYS) material[k] = field(L, k);      // kept exactly as written
    const length = parseFloat(val(lenLine)), qty = Math.trunc(parseFloat(val(qtyLine)));
    if (!(length > 0)) throw new Error("the part's length isn't a number above zero");
    if (!(qty >= 0)) throw new Error("the part's quantity isn't a number");
    const idLine = L.find((l) => l.startsWith(" PartID:"));
    return { key: key || name, name, version: (L[2] || "").split(": ")[1] || "", length, qty,
      machine: machLine == null ? "" : machLine.slice("Machine: ".length), material,
      actions: start.concat(mid, end),
      labelled: mid.some(isLabel),
      plain: square && mid.every(isLabel),                // square ends, nothing between them but a label
      labelText: idLine == null ? "" : idLine.slice(" PartID: ".length) };
  }
  const withoutLabels = (part) => Object.assign({}, part, { actions: part.actions.filter((a) => !isLabel(a)), labelled: false });
  /** Why two parts can't share a nest, or null: a nest is one Dragon Library material, written the same way in both files. */
  function materialClash(a, b) {
    for (const k of MATERIAL_KEYS) {
      const x = a.material[k], y = b.material[k];
      if (x === y) continue;
      // Dragon writes one value with more or fewer digits from file to file (1 and 1.0000000000000000): only the value matters
      let same = false; try { same = /^\{.*\}$/.test(x) && /^\{.*\}$/.test(y) && Math.abs(parseFloat(val(x)) - parseFloat(val(y))) < 1e-9; } catch (e) { same = false; }
      if (!same) return k;
    }
    return null;
  }

  // ------------------------------------------------------------------ writing a nest
  const COLORS = [-16776961, -16744448, -23296, -65536, -16711681, -14774017];      // Dragon's own, in order

  /** The 35 header lines. The material lines are copied from a part file (the wall is MaterialWallThick in a part
      and MaterialThick in a nest). ColorIndex is the number of different parts in the nest. */
  function header(name, date, part, nMasters, web, feed) {
    const m = part.material;
    return ["Bend-Tech Dragon Nesting: DocType:BTF", "Interface: Project Nesting", `Version: ${part.version}`,
      "Comma Format: False", `Name: ${name}`, `Date: ${date}`, "Revision: ", "Notes: ", `LastModified: ${date}`,
      `MaterialName: ${m.MaterialName}`, `MaterialWidth: ${m.MaterialWidth}`,
      `MaterialThick: ${m.MaterialWallThick}`, `MaterialHeight: ${m.MaterialHeight}`,
      `MaterialHeight2: ${m.MaterialHeight2}`, `MaterialCorner: ${m.MaterialCorner}`,
      `MaterialCorner2: ${num(0)}`, `MaterialType: ${m.MaterialType}`, "Units: 0", `StockLength: ${num(0)}`,
      `WebSize: ${num(web == null ? WEB : web)}`, `CutFeedrate: ${num(feed == null ? 60 : feed)}`, "OverrideFeedrate: False", "IgnoreFirstCut: False",
      "PartialRun: False", "DisableOKtoMove: False", "RepositionPause: False", "QuickRepeat: False",
      `ColorIndex: ${num(nMasters)}`, `MachineName: ${part.machine}`, "UseBridges: False", "ProjectManager: ",
      `SuperID: ${num(0)}`, "FrontLoad: False", "AllowFlips: False", "PauseEveryCut: False"];
  }
  /** A part's `UserAction; [n]` block as an `Action` / `StockAction` block, pushed in `indent` spaces. */
  function asBlock(block, head, indent) {
    const pad = " ".repeat(indent), out = [pad + head + block[0].slice("UserAction".length)];
    for (let i = 1; i < block.length; i++) out.push(pad + block[i]);
    return out;
  }
  const X_LINE = /^(\s*)X: \{(.*)\}$/;
  /** Add dx to every X in the block: path points, lead-ins and the Before / Center / Perp points alike. */
  function slide(block, dx) {
    return block.map((l) => { const m = X_LINE.exec(l); return m ? `${m[1]}X: ${num(parseFloat(dec(m[2])) + dx)}` : l; });
  }
  const stickName = (length) => `Stick #${String(Number(length))}-1`;
  const dragonDate = (d) => `${d.getMonth() + 1}/${d.getDate()}/${d.getFullYear()}`;      // M/D/YYYY, no leading zeros

  /** sticks: [[stickLength, [part, part, ...]], ...]: parts from readPart(), in cutting order from the front of the
      stick; stickLength is what Dragon is given (already less the trim). One material per nest.
      o.marks === false leaves every label stroke out (the Mark switch). Returns the file's text; save toBytes(text). */
  function nest(name, date, sticks, o) {
    o = o || {};
    const first = o.first == null ? FIRST : o.first, web = o.web == null ? WEB : o.web, dead = o.dead == null ? RULES.dead : o.dead;
    const ids = o.ids || idMaker();
    if (o.marks === false) sticks = sticks.map(([s, ps]) => [s, ps.map(withoutLabels)]);
    const parts = []; for (const [, ps] of sticks) for (const p of ps) parts.push(p);
    if (!parts.length) throw new Error("a nest needs at least one part");
    const mats = [...new Set(parts.map((p) => p.material.MaterialName))].sort();
    if (mats.length !== 1) throw new Error("a nest is one material; got " + mats.join(", "));
    for (const p of parts) { const k = materialClash(parts[0], p); if (k) throw new Error(`${p.name} and ${parts[0].name} are both ${mats[0]}, but their files disagree on ${k}`); }
    const out = header(name, date, parts[0], new Set(parts.map((p) => p.key)).size, web, o.feed);
    const master = new Map();
    for (const p of parts) {                                  // one MasterPart per different part, first-seen order
      if (master.has(p.key)) continue;
      const mid = ids(); master.set(p.key, mid);
      const b = [` ID: ${mid}`, ` ParentID: ${num(1)}`, ` Name: ${p.name}`, ` StartX: ${num(0)}`,
        ` Length: ${num(p.length)}`, ` DrawColor: ${COLORS[(master.size - 1) % COLORS.length]}`,
        ` NumBends: ${num(0)}`, " Ordering: 0", " *DesignBackup: "];
      for (const a of p.actions) for (const l of asBlock(a, "Action", 1)) b.push(l);
      out.push(`MasterPart; [${b.length}]`); for (const l of b) out.push(l);
    }
    for (const [length, ps] of sticks) {                      // one StockPiece per stick, even for equal sticks
      if (first + ps.reduce((s, p) => s + p.length, 0) + web * Math.max(ps.length - 1, 0) + dead > length + EPS)
        throw new Error(`parts do not fit the ${length}" stick with ${dead}" left at the chuck`);
      const b = [` ID: ${ids()}`, ` Name: ${stickName(length)}`, ` TotalLength: ${num(length)}`, ` Quantity: ${num(1)}`];
      let x = first;
      for (const p of ps) {
        const sb = [`  ID: ${ids()}`, `  ParentID: ${master.get(p.key)}`, `  Name: ${p.name}`, `  StartX: ${num(x)}`,
          `  Length: ${num(p.length)}`, "  IsCutBridged: False", `  RotateAmount: ${num(0)}`];
        for (const a of p.actions) for (const l of slide(asBlock(a, "StockAction", 2), x)) sb.push(l);
        b.push(` StockPart; [${sb.length}]`); for (const l of sb) b.push(l);
        x += p.length + web;
      }
      out.push(`StockPiece; [${b.length}]`); for (const l of b) out.push(l);
    }
    return out.join("\r\n") + "\r\n";
  }
  /** As every file Dragon saves: UTF-8 with a byte-order mark, Windows line ends. (Never tried without.) */
  function toBytes(text) {
    const body = new TextEncoder().encode(text), out = new Uint8Array(body.length + 3);
    out[0] = 0xEF; out[1] = 0xBB; out[2] = 0xBF; out.set(body, 3);
    return out;
  }

  // ------------------------------------------------------------------ reading a nest back
  function sub(block, head) {
    const out = [], ind = head.length - head.trimStart().length; let i = 1;
    while (i < block.length) {
      if (block[i].startsWith(head)) { let j = i + 1; while (j < block.length && block[j].length - block[j].trimStart().length > ind) j++; out.push(block.slice(i, j)); i = j; }
      else i++;
    }
    return out;
  }
  function readNest(bytesOrText) {
    const L = textOf(bytesOrText).split("\n");
    if (!L[0].startsWith(NEST_FIRST)) throw new Error("not a Dragon nest file");
    const i = L.findIndex((l) => l.startsWith("MasterPart;"));
    const head = L.slice(0, i < 0 ? L.length : i), masters = new Map(), sticks = [];
    for (const b of blocks(L, "MasterPart")) {
      const acts = sub(b, " Action;").map((a) => ["UserAction" + a[0].slice(" Action".length)].concat(a.slice(1).map((l) => l.slice(1))));
      masters.set(val(b[1]), { key: val(b[1]), name: field(b, "Name"), length: parseFloat(val(b[5])), actions: acts, color: parseInt(field(b, "DrawColor"), 10) });
    }
    for (const b of blocks(L, "StockPiece")) {
      const ps = sub(b, " StockPart;").map((sp) => ({ master: val(sp[2]), name: field(sp, "Name", 2), x: parseFloat(val(sp[4])), length: parseFloat(val(sp[5])),
        actions: sub(sp, "  StockAction;").map((a) => ["UserAction" + a[0].slice("  StockAction".length)].concat(a.slice(1).map((l) => l.slice(2)))) }));
      sticks.push({ name: field(b, "Name"), length: parseFloat(val(b[3])), qty: val(b[4]), parts: ps });
    }
    return { head, masters, sticks };
  }
  /** Before a nest is trusted (handoff §9): every block holds as many lines as it says, every placed part names a
      MasterPart in the file, every part starts where the layout rule puts it, and nothing reaches the dead zone.
      Returns what's wrong, in words; an empty list means the file is as it should be. */
  function verifyNest(bytesOrText, rules) {
    const R = rulesOf(rules), bad = [];
    let text;
    if (typeof bytesOrText !== "string") {
      const b = bytesOrText;
      if (!(b[0] === 0xEF && b[1] === 0xBB && b[2] === 0xBF)) bad.push("the file doesn't start with the byte-order mark Dragon writes");
      text = new TextDecoder("utf-8").decode(b).replace(/^﻿/, "");
    } else text = bytesOrText.replace(/^﻿/, "");
    if (/[^\r]\n/.test(text) || !/\r\n$/.test(text)) bad.push("a line doesn't end the way Dragon's do (CR LF)");
    const L = text.replace(/\r\n/g, "\n").split("\n"); if (L[L.length - 1] === "") L.pop();
    if (!L[0].startsWith(NEST_FIRST)) return ["the first line doesn't say it is a Dragon nest"];
    if (L.length < 36 || !L[35].startsWith("MasterPart;")) bad.push("the header isn't 35 lines followed by a part");
    const indent = (l) => l.length - l.trimStart().length, counted = /^\s*(MasterPart|StockPiece|StockPart|Action|StockAction); \[(\d+)\]$/;
    for (let i = 0; i < L.length; i++) {
      const m = counted.exec(L[i]); if (!m) continue;
      const ind = indent(L[i]); let j = i + 1; while (j < L.length && indent(L[j]) > ind) j++;
      if (j - i - 1 !== parseInt(m[2], 10)) { bad.push(`line ${i + 1}: ${m[1]} says ${m[2]} lines and holds ${j - i - 1}`); if (bad.length > 8) return bad; }
    }
    let n;
    try { n = readNest(text); } catch (e) { bad.push("it couldn't be read back: " + (e.message || e)); return bad; }
    if (!n.masters.size) bad.push("it holds no parts");
    if (!n.sticks.length) bad.push("it holds no sticks");
    n.sticks.forEach((s, k) => {
      let x = FIRST; const lens = [];
      for (const p of s.parts) {
        const m = n.masters.get(p.master);
        if (!m) { bad.push(`stick ${k + 1}: ${p.name} names a part that isn't in the file`); continue; }
        if (Math.abs(p.x - x) > 1e-6) bad.push(`stick ${k + 1}: ${p.name} starts at ${p.x}, and the layout puts it at ${x}`);
        if (Math.abs(m.length - p.length) > 1e-9) bad.push(`stick ${k + 1}: ${p.name} is ${p.length} long, and its part says ${m.length}`);
        if (p.actions.length !== m.actions.length) bad.push(`stick ${k + 1}: ${p.name} has ${p.actions.length} cuts and marks, and its part has ${m.actions.length}`);
        x += p.length + WEB; lens.push(p.length);
      }
      if (!s.parts.length) bad.push(`stick ${k + 1} holds no parts`);
      else if (!fits(lens, s.length, R.dead)) bad.push(`stick ${k + 1}: the parts reach into the last ${R.dead}" at the chuck`);
      if (!Number.isInteger(s.length)) bad.push(`stick ${k + 1}: its length (${s.length}) isn't whole inches`);
    });
    return bad;
  }

  // ------------------------------------------------------------------ the planner (handoff §6)
  /* One-dimensional cutting stock with mixed stick lengths. Luke's rules: pool every job's parts in one material;
     use what he has (the cutoffs he entered, then full sticks); every entered length loses the trim; nothing in the
     dead zone; never flip a part; least waste, and one long usable leftover rather than several short ones; a plain
     part still owed may be sawn by hand from a tail the Dragon can't use.
     Runs are small, so six ways of laying it out are tried and the best kept: fill each stick as full as it will go,
     first-fit and best-fit with the longest parts first, each with the cutoffs shortest first and longest first.
     Scored by parts left off, then waste, then the longest leftover that goes back on the rack, then fewest sticks.
     When sticks are filled one by one, what a tail gives by saw comes off what's owed before the next stick is filled.
     Nothing random: the same inputs always give the same plan. */
  const cmpId = (a, b) => (a < b ? -1 : a > b ? 1 : 0);

  /** The fullest a stick can be made from what's left: how many of each type (longest first), by a bounded search. */
  function bestFill(types, left, cap) {
    const n = types.length, step = types.map((t) => t.length + WEB);
    const suffix = new Array(n + 1).fill(0);
    for (let i = n - 1; i >= 0; i--) suffix[i] = suffix[i + 1] + step[i] * left[i];
    let best = 0, bestCounts = new Array(n).fill(0), nodes = 0;
    const cur = new Array(n).fill(0);
    (function go(i, sum) {
      if (sum > best + EPS) { best = sum; bestCounts = cur.slice(); }
      if (i >= n || cap - best < 1e-6 || ++nodes > 250000) return;
      if (sum + Math.min(suffix[i], cap - sum) <= best + EPS) return;          // can't beat what's found
      const most = Math.min(left[i], Math.floor((cap - sum + EPS) / step[i]));
      for (let k = most; k >= 0; k--) {
        cur[i] = k; go(i + 1, sum + k * step[i]);
        if (cap - best < 1e-6 || nodes > 250000) break;
      }
      cur[i] = 0;
    })(0, 0);
    return bestCounts;
  }

  function plan(input) {
    const R = rulesOf(input.rules), sMin = stockMin(R);
    const types = (input.parts || []).filter((p) => p.owed > 0 && p.length > 0)
      .map((p) => ({ id: String(p.id), length: Number(p.length), n: Math.floor(p.owed), plain: !!p.plain }))
      .sort((a, b) => b.length - a.length || cmpId(a.id, b.id));
    const cutoffs = (input.cutoffs || []).map((e, i) => ({ kind: "cutoff", entered: Number(e), given: given(e, R), i }));
    const full = input.full && input.full.length > 0 ? { length: Number(input.full.length), given: given(input.full.length, R),
      count: input.full.count == null || input.full.count === "" ? 400 : Math.max(0, Math.floor(input.full.count)) } : null;
    const capOf = (g) => g - FIRST - R.dead + WEB;              // each part takes its length and one web

    // plain parts still owed, sawn by hand from a tail the Dragon can't use: longest first, the saw's kerf after each
    function sawFrom(s, left) {
      const t = s.given - used(s.parts.map((k) => types[k].length));
      s.saw = []; s.room = t;
      if (tailClass(t, R) === "stock") return;
      for (let k = 0; k < types.length; k++) {
        if (!types[k].plain) continue;
        let c = 0;
        while (left[k] > 0 && s.room + EPS >= types[k].length) { s.room -= types[k].length + R.kerf; left[k]--; c++; }
        if (c) s.saw.push({ k, n: c });
      }
    }
    function finish(sticks, left, unusedCutoffs) {
      let waste = 0, bestStock = 0, sawn = 0;
      for (const s of sticks) {
        if (!s.saw) sawFrom(s, left);
        s.used = used(s.parts.map((k) => types[k].length)); s.tail = s.given - s.used; s.cls = tailClass(s.tail, R);
        s.left = Math.max(0, s.saw.length ? s.room : s.tail);     // what remains once the sawn pieces are off
        s.leftCls = s.cls === "stock" ? "stock" : s.left >= R.keep - EPS ? "hand" : "waste";
        s.scrap = s.cls === "stock" ? 0 : s.tail - s.saw.reduce((t, x) => t + x.n * types[x.k].length, 0);
        for (const x of s.saw) sawn += x.n;
        waste += s.scrap; if (s.cls === "stock") bestStock = Math.max(bestStock, s.tail);
      }
      const unplaced = left.reduce((a, b) => a + b, 0);
      return { sticks, left, unusedCutoffs, sawn, unplaced, waste, bestStock };
    }
    const order = (dir) => cutoffs.slice().sort((a, b) => (dir === "asc" ? a.given - b.given : b.given - a.given) || a.i - b.i);
    const partsInOrder = (counts) => { const out = []; counts.forEach((c, k) => { for (let j = 0; j < c; j++) out.push(k); }); return out; };

    function byFill(dir) {
      const left = types.map((t) => t.n), sticks = [], unusedCutoffs = [];
      const any = () => left.some((x) => x > 0);
      const fillOne = (src) => {
        const counts = bestFill(types, left, capOf(src.given));
        if (!counts.some((c) => c > 0)) return null;
        counts.forEach((c, k) => { left[k] -= c; });
        return { kind: src.kind, entered: src.entered, given: src.given, i: src.i, parts: partsInOrder(counts) };
      };
      for (const c of order(dir)) { const s = any() ? fillOne(c) : null; if (s) { sticks.push(s); sawFrom(s, left); } else unusedCutoffs.push(c); }
      if (full) for (let k = 0; k < full.count && any(); k++) { const s = fillOne({ kind: "full", entered: full.length, given: full.given }); if (!s) break; sticks.push(s); sawFrom(s, left); }
      return finish(sticks, left, unusedCutoffs);
    }
    function byFit(dir, bestFit) {
      const left = types.map((t) => t.n), open = [], waiting = order(dir), unusedCutoffs = [];
      let fullUsed = 0;
      for (let k = 0; k < types.length; k++) {
        const step = types[k].length + WEB;
        while (left[k] > 0) {
          let pick = null;
          for (const s of open) if (s.room + EPS >= step && (!pick || (bestFit && s.room < pick.room - EPS))) { pick = s; if (!bestFit) break; }
          if (!pick) {
            const ci = waiting.findIndex((c) => capOf(c.given) + EPS >= step);
            if (ci >= 0) { const c = waiting.splice(ci, 1)[0]; pick = { kind: "cutoff", entered: c.entered, given: c.given, i: c.i, parts: [], room: capOf(c.given) }; open.push(pick); }
            else if (full && fullUsed < full.count && capOf(full.given) + EPS >= step) { fullUsed++; pick = { kind: "full", entered: full.length, given: full.given, parts: [], room: capOf(full.given) }; open.push(pick); }
            else break;                                           // nothing left that this part fits
          }
          pick.parts.push(k); pick.room -= step; left[k]--;
        }
      }
      for (const c of waiting) unusedCutoffs.push(c);
      return finish(open, left, unusedCutoffs);
    }
    const better = (a, b) => {
      if (a.unplaced !== b.unplaced) return a.unplaced < b.unplaced;
      if (Math.abs(a.waste - b.waste) > 1e-6) return a.waste < b.waste;
      if (Math.abs(a.bestStock - b.bestStock) > 1e-6) return a.bestStock > b.bestStock;
      return a.sticks.length < b.sticks.length;
    };
    let best = null, how = "";
    if (types.length) for (const [name, make] of [["fill, short cutoffs first", () => byFill("asc")], ["fill, long cutoffs first", () => byFill("desc")],
      ["first fit, short cutoffs first", () => byFit("asc", false)], ["first fit, long cutoffs first", () => byFit("desc", false)],
      ["best fit, short cutoffs first", () => byFit("asc", true)], ["best fit, long cutoffs first", () => byFit("desc", true)]]) {
      const p = make(); if (!best || better(p, best)) { best = p; how = name; }
    }
    if (!best) best = finish([], [], cutoffs.slice());
    // cutoffs in the order he entered them, then full sticks: the order the nest file lists them in
    const sticks = best.sticks.slice().sort((a, b) => (a.kind === b.kind ? (a.kind === "cutoff" ? a.i - b.i : 0) : a.kind === "cutoff" ? -1 : 1));
    const out = sticks.map((s) => ({ kind: s.kind, entered: s.entered, given: s.given,
      parts: s.parts.slice().sort((a, b) => a - b).map((k) => types[k].id),          // longest first from the front of the stick
      saw: s.saw.map((x) => ({ id: types[x.k].id, n: x.n })),
      used: s.used, tail: s.tail, cls: s.cls, left: s.left, leftCls: s.leftCls, scrap: s.scrap }));
    const placed = new Map(), sawn = new Map();
    for (const s of out) { for (const id of s.parts) placed.set(id, (placed.get(id) || 0) + 1); for (const x of s.saw) sawn.set(x.id, (sawn.get(x.id) || 0) + x.n); }
    return { sticks: out, how,
      notUsed: best.unusedCutoffs.map((c) => ({ entered: c.entered, given: c.given, i: c.i })).sort((a, b) => a.i - b.i),
      left: types.map((t, k) => ({ id: t.id, n: best.left[k] })).filter((x) => x.n > 0),
      placed: Object.fromEntries(placed), sawn: Object.fromEntries(sawn),
      totals: { sticks: out.length, cutoffs: out.filter((s) => s.kind === "cutoff").length, full: out.filter((s) => s.kind === "full").length,
        parts: out.reduce((t, s) => t + s.parts.length, 0), sawn: best.sawn, unplaced: best.unplaced,
        tube: out.reduce((t, s) => t + s.entered, 0), scrap: best.waste,
        back: out.filter((s) => s.cls === "stock").reduce((t, s) => t + s.tail, 0) } };
  }

  // ------------------------------------------------------------------ a plan as nest files
  const actionChars = (p) => p.actions.reduce((t, a) => t + a.reduce((u, l) => u + l.length + 8, 0), 0);      // a line, its indent and line end, and the longer X a slid point gets
  /** A run as one nest file, or several by stick when it would pass the size the office allows (each labelled part
      placed adds about 165 KB; how Dragon copes with very large nests isn't known).
      sticks: [{ given, parts: [part, ...] }] · returns [{ name, text, sticks: [index, ...] }]. */
  function buildFiles(o) {
    const maxChars = Math.max(0.5, Number(o.maxMb || RULES.maxMb)) * 1048576;
    const use = (p) => (o.marks === false ? withoutLabels(p) : p);
    const groups = [[]]; let size = 0, seen = new Set();
    o.sticks.forEach((s, i) => {
      let add = 0; const fresh = new Set();
      for (const p of s.parts) { const q = use(p), c = actionChars(q); add += c; if (!seen.has(p.key) && !fresh.has(p.key)) { fresh.add(p.key); add += c; } }
      if (groups[groups.length - 1].length && size + add > maxChars) { groups.push([]); size = 0; seen = new Set(); add = 0;
        for (const p of s.parts) { const c = actionChars(use(p)); add += c; if (!seen.has(p.key)) { seen.add(p.key); add += c; } } }
      else for (const k of fresh) seen.add(k);
      groups[groups.length - 1].push(i); size += add;
    });
    const ids = o.ids || idMaker();
    return groups.map((g, n) => {
      const name = groups.length > 1 ? `${o.name} (${n + 1} of ${groups.length})` : o.name;
      const text = nest(name, o.date, g.map((i) => [o.sticks[i].given, o.sticks[i].parts]), { marks: o.marks, dead: rulesOf(o.rules).dead, ids });
      return { name, text, sticks: g };
    });
  }

  return { NEST_VERSION, DRAGON_VERSION, FIRST, WEB, RULES, enc, dec, g17, num, val, idMaker, given, used, fits, tail, stockMin, tailClass,
    MATERIAL_KEYS, textOf, readPart, withoutLabels, isLabel, desc, materialClash, header, nest, toBytes, readNest, verifyNest, slide,
    stickName, dragonDate, plan, bestFill, buildFiles };
})();
if (typeof module !== "undefined") module.exports = SFNest;
