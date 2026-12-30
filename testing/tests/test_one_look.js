// 26 Dec (the new look): every page draws from one sheet, sf-look.css, and brings only its own layout. No database.
// A page fails when it
//   1. doesn't load sf-look.css and sf-look.js, or isn't marked <html class="floor"> or "office">
//   2. sets colours, sizes or corners of its own: a :root block, a colour written out (#ED5E0F, rgb(…)), a font, a text size
//      that isn't one of the sheet's (--t0 to --t7), a corner that isn't --r1 to --r4
//   3. draws a part again that the sheet already has (.btn, .card, .tag, .list …): the same name meaning two things is how a
//      count came out grey and a row lost its padding. A page may place a part (margin, width, grid), never redraw it.
//   4. has rules for things that aren't on it any more
//   5. writes a colour or a text size into the markup itself
// Paper is left alone: what's inside @media print, and the POs and records the pages print or make into PDFs.
//   OUT=<folder with every page>  node test_one_look.js
const fs = require("fs"), path = require("path");
const OUT = process.env.OUT || "/home/claude/sf/out";
let pass = 0, fail = 0; const ok = (n, c, x = "") => { c ? pass++ : fail++; console.log(`${c ? "PASS" : "FAIL"}  ${n}${x ? "  — " + x : ""}`); };
const PAGES = ["index", "office", "purchasing", "inventory", "pace", "metal", "delivery", "drop", "machine", "lumber", "status", "testing"];      // tv.html keeps its own: a floor TV's old browser
const FLOOR = ["index", "machine", "lumber", "testing"];
const sheet = fs.readFileSync(path.join(OUT, "sf-look.css"), "utf8");

/** The rules of a stylesheet: [{ sel, body, media }], comments and @font-face out. */
function rules(css) {
  css = css.replace(/\/\*[\s\S]*?\*\//g, ""); const out = [];
  (function walk(s, media) { let i = 0; while (i < s.length) { const o = s.indexOf("{", i); if (o < 0) break; const head = s.slice(i, o).trim(); let d = 1, j = o + 1; while (j < s.length && d) { if (s[j] === "{") d++; else if (s[j] === "}") d--; j++; }
      const body = s.slice(o + 1, j - 1); if (/^@(media|supports)/.test(head)) walk(body, head); else if (!/^@/.test(head)) out.push({ sel: head.replace(/^[^{}]*;/, "").trim(), body, media }); i = j; } })(css, "");
  return out;
}
const split = (sel) => { const o = []; let d = 0, c = ""; for (const ch of sel) { if (ch === "(") d++; if (ch === ")") d--; if (ch === "," && !d) { o.push(c.trim()); c = ""; } else c += ch; } o.push(c.trim()); return o; };
const own = (sel) => { if (/:has\(/.test(sel)) return null; const m = /^(?:html(?:\.\w+)?\s+)?\.([a-z][\w-]*)((?::[a-z-]+(?:\([^)]*\))?)*)$/i.exec(sel); return m ? m[1] : null; };          // ".btn" or ".btn:hover": the part itself, not a part somewhere (".row .btn") nor a kind of it (".btn.big")
const shared = new Set(rules(sheet).filter(r => !/print/.test(r.media)).flatMap(r => split(r.sel)).map(own).filter(Boolean));
ok(`The sheet names its parts (${shared.size})`, shared.size > 60);
// what placing a part may set; anything else is drawing it
const PLACE = /^(margin|padding|width|max-width|min-width|height|max-height|min-height|display|grid|flex|align|justify|place|gap|order|position|top|right|bottom|left|inset|z-index|overflow|text-align|white-space|column-gap|row-gap|float|vertical-align|scroll|list-style|cursor)/;
const twice = []; { const seen = {}; for (const r of rules(sheet)) if (!r.media) for (const s of split(r.sel)) if (own(s) && !/:/.test(s) && !/^html/.test(s)) (seen[own(s)] = seen[own(s)] || []).push(r.body); for (const k in seen) if (seen[k].length > 4) twice.push(k); }
ok("The sheet doesn't draw the same part over and over", !twice.length, twice.join(", "));

for (const p of PAGES) {      // (.po is the Arrow PO, shown on screen as it prints: paper)
  const html = fs.readFileSync(path.join(OUT, p + ".html"), "utf8"), css = (html.match(/<style>([\s\S]*?)<\/style>/) || ["", ""])[1], rest = html.replace(/<style>[\s\S]*?<\/style>/, "").replace(/<!--[\s\S]*?-->/g, "");
  const list = rules(css).filter(r => !/print/.test(r.media) && !/^\.po\b/.test(r.sel)), bad = { colour: [], size: [], corner: [], font: [], redraw: [], dead: [] };
  ok(`${p}: loads the sheet and the drawings, and says which size it is`, /<link rel="stylesheet" href="sf-look\.css"/.test(html) && /<script src="sf-look\.js"><\/script>/.test(html) && new RegExp(`<html lang="en" class="${FLOOR.includes(p) ? "floor" : "office"}`).test(html) && !/fonts\.googleapis/.test(html));
  for (const r of list) {
    if (/:root/.test(r.sel)) bad.colour.push(":root");
    for (const d of r.body.split(";")) { const i = d.indexOf(":"); if (i < 0) continue; const k = d.slice(0, i).trim(), v = d.slice(i + 1).trim();
      if (p === "office" && r.sel === ".cell.late" && /^--late(-bg)?$/.test(k)) continue;      // 30 Dec (Luke): the one red, on Operations' next 90 days, seen only by managers
      const raw = v.replace(/var\(--[\w-]+\)/g, "").replace(/rgba\((24,\s*29,\s*46|255,\s*255,\s*255),\s*[\d.]+\)/g, "").match(/#[0-9a-f]{3,8}\b|\brgba?\([^)]*\)|\b(?:white|black|red|gr[ae]y|orange|teal)\b/i); if (raw && !/url\(/.test(v)) bad.colour.push(`${r.sel.slice(0, 40)} ${raw[0]}`);
      if (k === "font-family" && !/var\(--font\)|inherit/.test(v)) bad.font.push(r.sel.slice(0, 40));
      if (k === "font-size" && !/var\(--t\d\)|inherit|^0$|em$/.test(v)) bad.size.push(`${r.sel.slice(0, 36)} ${v}`);
      if (/^border(-\w+)*-radius$/.test(k) && !v.split(/\s+/).every(x => /^(var\(--r\d\)|0|50%)$/.test(x))) bad.corner.push(`${r.sel.slice(0, 36)} ${v}`);
      for (const s of split(r.sel)) { const n = own(s); if (n && shared.has(n) && !PLACE.test(k)) bad.redraw.push(`.${n} ${k}`); } }
    for (const s of split(r.sel)) for (const m of s.replace(/:has\([^)]*\)|\[[^\]]*\]/g, "").matchAll(/\.([a-z][\w-]*)/gi)) { const n = m[1];
      if (!new RegExp(`(^|[^\\w-])${n.replace(/-/g, "\\-")}(?![\\w-])`).test(rest) && !["framed", "is-test", "sf-embedded", "in-floor", "in-office", "floor", "office"].includes(n)) bad.dead.push("." + n); }
  }
  const made = (/made in code:([^*(]*)/.exec(css) || ["", ""])[1].trim().split(/\s+/).filter(Boolean).map(n => "." + n); bad.dead = bad.dead.filter(n => !made.includes(n));      // "made in code: j0 j1": names the script puts together
  const uniq = (a) => [...new Set(a)];
  ok(`${p}: no colour, font, text size or corner of its own`, !(bad.colour.length + bad.font.length + bad.size.length + bad.corner.length), uniq([...bad.colour, ...bad.font, ...bad.size, ...bad.corner]).slice(0, 24).join(" · "));
  ok(`${p}: draws no part the sheet already has`, !bad.redraw.length, uniq(bad.redraw).slice(0, 24).join(" · "));
  ok(`${p}: no rules left over for things no longer on it`, !bad.dead.length, uniq(bad.dead).slice(0, 24).join(" "));
  const inline = uniq([...rest.matchAll(/style="([^"]*)"/g)].map(m => m[1]).filter(s => /(^|[;\s])(color|background|background-color|border(-\w+)?-color):\s*(#|rgb|var\(--(orange|teal)\))/i.test(s) || /font-size:\s*\d/.test(s) || /border-radius:\s*\d/.test(s)));
  ok(`${p}: no colour or text size written into the markup`, !inline.length, inline.slice(0, 8).join(" · "));
}
console.log(`\n${pass} PASS, ${fail} FAIL`); process.exit(fail ? 1 : 0);
