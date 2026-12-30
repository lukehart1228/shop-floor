// 28 Dec (sf-3d-viewer.js 2026-12-28.1): what a finger that lands a little off takes, in Measure › Distance (Luke: it grabs the
// wrong corner or edge, and it needs middles and hole centres). In real Chromium with real WebGL and three.js, on a table
// drawn here (a top, four legs, an apron) and the STEP engine's 18-part sample (plates with bolt holes), from three views:
// hundreds of taps aimed at corners in plain sight, each a few pixels off as a finger is, and how many took the corner meant,
// on this file and on LIVEFILE (the viewer before). Then the middles: of a straight edge, of a flat face, a hole's centre; what
// the note says; Not that one going round the nearest ones; a point along an edge still to be had; straight across to an edge
// still square; nothing behind a part ever taken.
//   OUT=<folder with sf-3d-viewer.js> LIVEFILE=<the viewer before> PLAYWRIGHT_BROWSERS_PATH=/opt/pw-browsers node test_viewer_snapping.js
// No database. Needs the libraries and samples test_design_viewer_chromium.js fetches (it fetches them itself if they're missing).
const fs = require("fs"), http = require("http"), path = require("path"), { execSync } = require("child_process");
const { chromium } = require("/home/claude/.npm-global/lib/node_modules/playwright");
const OUT = process.env.OUT || "/home/claude/sf/out", LIVEFILE = process.env.LIVEFILE || "/home/claude/sf/repo/sf-3d-viewer.js", LIBS = "/home/claude/sf/steplibs", SHOTS = process.env.SHOTS || "";
let pass = 0, fail = 0;
const ok = (n, c, x = "") => { c ? pass++ : fail++; console.log(`${c ? "PASS" : "FAIL"}  ${n}${x ? "  — " + x : ""}`); };
const sleep = (ms) => new Promise(r => setTimeout(r, ms));
if (!fs.existsSync(`${LIBS}/node_modules/three/build/three.min.js`)) { fs.mkdirSync(LIBS, { recursive: true }); execSync(`npm install --prefix ${LIBS} --no-audit --no-fund occt-import-js@0.0.23 three@0.147.0`, { stdio: "ignore" }); }
if (!fs.existsSync(`${LIBS}/samples/as1-oc-214.stp`)) { fs.mkdirSync(`${LIBS}/samples`, { recursive: true });
  execSync(`curl -sfL -o "${LIBS}/samples/as1-oc-214.stp" "https://raw.githubusercontent.com/kovacsv/occt-import-js/main/test/testfiles/cax-if/as1-oc-214.stp"`); }
const NM = `${LIBS}/node_modules`;
const FILES = { "/three.js": `${NM}/three/build/three.min.js`, "/orbit.js": `${NM}/three/examples/js/controls/OrbitControls.js`, "/occt.js": `${NM}/occt-import-js/dist/occt-import-js.js`,
                "/occt.wasm": `${NM}/occt-import-js/dist/occt-import-js.wasm`, "/as1.stp": `${LIBS}/samples/as1-oc-214.stp`, "/new.js": path.join(OUT, "sf-3d-viewer.js"), "/old.js": LIVEFILE };
const server = http.createServer((req, res) => { const u = req.url.split("?")[0], which = /which=old/.test(req.url) ? "old" : "new";
  if (FILES[u]) { res.writeHead(200, { "Content-Type": u.endsWith(".wasm") ? "application/wasm" : "application/javascript" }); return res.end(fs.readFileSync(FILES[u])); }
  if (u !== "/") { res.writeHead(404); return res.end(); }
  res.writeHead(200, { "Content-Type": "text/html" });
  res.end(`<!doctype html><meta charset="utf-8"><body style="margin:0"><div id="host" style="width:1000px"></div><script src="/three.js"></script><script src="/orbit.js"></script><script src="/occt.js"></script><script>window.sfName=x=>x</script><script src="/${which}.js"></script>`); });
/** the shapes, and the aim: what's in plain sight and a shaky finger (the same taps for both viewers) */
const SETUP = async () => {
  const box = (name, x0, y0, z0, x1, y1, z1) => {
    const faces = [[[x0,y0,z1],[x1,y0,z1],[x1,y1,z1],[x0,y1,z1]], [[x1,y0,z0],[x0,y0,z0],[x0,y1,z0],[x1,y1,z0]], [[x1,y0,z1],[x1,y0,z0],[x1,y1,z0],[x1,y1,z1]],
                   [[x0,y0,z0],[x0,y0,z1],[x0,y1,z1],[x0,y1,z0]], [[x0,y1,z1],[x1,y1,z1],[x1,y1,z0],[x0,y1,z0]], [[x0,y0,z0],[x1,y0,z0],[x1,y0,z1],[x0,y0,z1]]];
    const pos = [], idx = [], brep_faces = [];
    faces.forEach((f, i) => { const b = pos.length / 3; f.forEach(q => pos.push(...q)); idx.push(b, b + 1, b + 2, b, b + 2, b + 3); brep_faces.push({ first: i * 2, last: i * 2 + 1 }); });
    return { name, attributes: { position: { array: pos } }, index: { array: idx }, brep_faces };
  };
  const meta = (name, up) => ({ name, file: name + ".step", bytes: 1, detail: "fine", convert_ms: 1, up, made_at: "" });
  window.table = () => SF3D.readView(SF3D.buildView({ meshes: [box("Top", 0, 28.5, 0, 72, 30, 36), box("Leg 1", 2, 0, 2, 5, 28.5, 5), box("Leg 2", 67, 0, 2, 70, 28.5, 5), box("Leg 3", 2, 0, 31, 5, 28.5, 34),
    box("Leg 4", 67, 0, 31, 70, 28.5, 34), box("Apron", 5, 24.5, 32, 67, 28.5, 33)] }, meta("table", "y")));
  const occt = await occtimportjs({ locateFile: () => "/occt.wasm" });
  const r = occt.ReadStepFile(new Uint8Array(await (await fetch("/as1.stp")).arrayBuffer()), { linearUnit: "inch", linearDeflectionType: "absolute_value", linearDeflection: 0.002, angularDeflection: 0.1 });
  window.plates = () => SF3D.readView(SF3D.buildView(r, meta("plates", "z")));
  const V = SF3D.viewer(); V.attach(document.getElementById("host"));
  let seed = 1; const rnd = () => { seed = (seed * 16807) % 2147483647; return seed / 2147483647; };
  const gauss = () => Math.sqrt(-2 * Math.log(rnd() || 1e-9)) * Math.cos(2 * Math.PI * rnd());
  /** is it in plain sight, worked out here, not by the viewer: the first thing the eye meets on the way is at the point */
  window.seen = (p) => { const T = THREE, cam = V.cam(), w = new T.Vector3(...p).applyMatrix4(V.state.model.matrixWorld), d = w.distanceTo(cam.position), R = new T.Raycaster(cam.position.clone(), w.clone().sub(cam.position).normalize());
    const h = R.intersectObjects(V.state.parts.map(q => q.mesh), false)[0]; return !h || h.distance > d - V.state.radius * 0.003; };
  /** true corners: where outline edges end or turn sharply (this file's own reading, so both viewers are asked the same) */
  window.corners = () => { const out = [], seenKey = new Set(); for (const part of V.state.parts) { const g = part.segs, at = new Map(), k = (i) => [0, 1, 2].map(j => Math.round(g[i + j] * 1e4)).join(",");
      for (let i = 0; i < g.length; i += 6) for (const [a, b] of [[i, i + 3], [i + 3, i]]) { const d = [0, 1, 2].map(j => g[b + j] - g[a + j]), l = Math.hypot(...d) || 1, key = k(a), u = d.map(v => v / l); const e = at.get(key) || { p: [g[a], g[a + 1], g[a + 2]], dirs: [] };
        if (!e.dirs.some(q => q[0] * u[0] + q[1] * u[1] + q[2] * u[2] > 0.99999)) e.dirs.push(u); at.set(key, e); }
      for (const [key, e] of at) if ((e.dirs.length > 2 || (e.dirs.length === 2 && e.dirs[0].reduce((a, v, j) => a + v * e.dirs[1][j], 0) > -0.8)) && !seenKey.has(key)) { seenKey.add(key); out.push(e.p); } } return out; };
  /** the camera brought close to a corner, looking the view's way, as someone zooming in to measure would have it */
  window.close = (p, dir, dist) => { const T = THREE, w = new T.Vector3(...p).applyMatrix4(V.state.model.matrixWorld); V.controls.target.copy(w); V.cam().position.copy(w).addScaledVector(new T.Vector3(...dir).normalize(), dist); V.controls.update(); V.draw(); };
  window.aim = (dir, zoom, per, sd, all) => { seed = 42; let right = 0, wrong = 0, none = 0, n = 0, used = 0; const st = V.state, W = [];
    for (const p of all) { close(p, dir, st.R * zoom); if (!seen(p)) continue; const s = V.screenOf(p);
      if (all.some(q => { const z = V.screenOf(q); return q !== p && Math.hypot(z.x - s.x, z.y - s.y) < 24; })) continue;     // another right beside it could be the one meant as well
      used++;
      for (let i = 0; i < per; i++) { st.pts = []; n++; V.tap(s.x + gauss() * sd, s.y + gauss() * sd);
        const q = st.pts[0]; if (!q || q.kind === "surface") none++; else if (Math.hypot(...[0, 1, 2].map(j => q.p[j] - p[j])) < 2e-3) right++; else { wrong++; if (W.length < 5) W.push([p, q.kind, q.p]); } } }
    document.querySelector('[data-d3t="clear"]').click(); return { used, n, right: right / n, wrong: wrong / n, none: none / n, W }; };
};
(async () => {
  await new Promise(r => server.listen(0, "127.0.0.1", r)); const base = `http://127.0.0.1:${server.address().port}/`;
  const browser = await chromium.launch({ args: ["--use-gl=angle", "--use-angle=swiftshader", "--enable-unsafe-swiftshader", "--ignore-gpu-blocklist"] });
  const open = async (which) => { const p = await browser.newPage({ viewport: { width: 1000, height: 800 } }); const errs = []; p.on("pageerror", e => errs.push(e.message)); await p.goto(base + "?which=" + which); await p.evaluate(SETUP); return { p, errs }; };
  const N = await open("new"), O = await open("old"); const p = N.p;
  const scoreOf = (pg, shape, dir, sd, list) => pg.evaluate(([shape, dir, sd, list]) => { const V = SF3D.viewer(); V.show(window[shape]()); if (!V.state.measuring) document.querySelector('[data-d3t="measure"]').click();
    return aim(dir, 0.9, 12, sd, list); }, [shape, dir, sd, list]);
  const DIRS = { "the usual view": [1, 0.8, 1.4], "nearly the front": [0.25, 0.2, 1], "nearly the top": [0.2, 1, 0.3] };
  const pc = (x) => (100 * x).toFixed(0) + "%"; let nr = 0, or = 0, k = 0, worst = 1;
  for (const shape of ["table", "plates"]) { const list = await p.evaluate((shape) => { const V = SF3D.viewer(); V.show(window[shape]());      // the same corners asked of both; where a round side's seam meets its rim isn't one
      const H = V.state.parts.flatMap((q, i) => V.features(i).holes); return corners().filter(c => !H.some(h => { const d = [0, 1, 2].map(j => c[j] - h.c[j]); return Math.abs(Math.hypot(...d) - h.r) < 1e-3 && Math.abs(d[0] * h.n[0] + d[1] * h.n[1] + d[2] * h.n[2]) < 1e-3; })); }, shape);
   for (const view of Object.keys(DIRS)) {
    const a = await scoreOf(p, shape, DIRS[view], 7, list), b = await scoreOf(O.p, shape, DIRS[view], 7, list); if (!a.n) continue;
    console.log(`      ${shape} from ${view}, ${a.used} corners, ${a.n} taps a finger’s wobble off (7 px): ${pc(a.right)} right now, ${pc(b.right)} before; wrong ${pc(a.wrong)} now, ${pc(b.wrong)} before${process.env.SHOW ? " " + JSON.stringify(a.W) : ""}`); nr += a.right; or += b.right; k++; worst = Math.min(worst, a.right);
  } }
  ok("Aimed at a corner, a finger a few pixels off takes that corner at least 9 times in 10, on every shape and view", worst >= 0.9, `${pc(nr / k)} on average, ${pc(worst)} at worst`);
  const same = fs.readFileSync(FILES["/new.js"]).equals(fs.readFileSync(FILES["/old.js"]));
  if (same) console.log("SKIP  …more often than the viewer before: the live viewer is this one (28 Dec: see the Changelog)");
  else ok("…more often than the viewer before", nr > or, `${pc(nr / k)} now, ${pc(or / k)} before`);

  // ---------- the middles, on the table ----------
  const reset = (shape = "table", view = "iso") => p.evaluate(([s, v]) => { const V = SF3D.viewer(); V.show(window[s]()); document.querySelector('[data-d3t="measure"]').click(); V.frame(v); V.draw(); }, [shape, view]);
  const at = async (q, dx = 0, dy = 0) => { const s = await p.evaluate((q) => SF3D.viewer().screenOf(q), q); await p.mouse.click(s.x + dx, s.y + dy); await sleep(60); };
  const pts = () => p.evaluate(() => SF3D.viewer().state.pts.map(x => ({ p: x.p.map(v => +v.toFixed(3)), kind: x.kind, square: x.square })));
  const note = () => p.innerText(".d3-note").catch(() => ""), res = async () => (await p.innerText(".d3-meas")).replace(/\s+/g, " ");
  const is = (a, q) => !!a && a.p.every((v, j) => Math.abs(v - q[j]) < 2e-3);
  await reset();
  await at([36, 30, 36], 3, 3); let P = await pts();
  ok("The middle of the top's front edge, tapped a few pixels off: taken exactly, and the note says Middle of an edge", P.length === 1 && is(P[0], [36, 30, 36]) && P[0].kind === "mid" && /^Middle of an edge\. Now tap the second point\./.test(await note()), JSON.stringify(P) + await note());
  if (SHOTS) { fs.mkdirSync(SHOTS, { recursive: true }); await p.screenshot({ path: SHOTS + "/middle.png" }); }
  await at([72, 30, 36], 2, -3); P = await pts();
  ok("…to the corner: 36.000 in, and the result says middle of an edge to corner", P.length === 2 && is(P[1], [72, 30, 36]) && /^36\.000 in/.test(await res()) && /Middle of an edge to corner/i.test(await res()), await res());
  await p.click('[data-d3t="clear"]'); await at([36, 30, 18], 5, -4); P = await pts();
  ok("The middle of the top itself: taken exactly, and it says so", P.length === 1 && is(P[0], [36, 30, 18]) && P[0].kind === "face" && /^Middle of a face\./.test(await note()), JSON.stringify(P) + await note());
  await p.click('[data-d3t="clear"]'); await at([20, 30, 36], 2, 1); P = await pts();
  ok("A point along the edge, away from its corners and middle, is still to be had", P.length === 1 && P[0].kind === "edge" && Math.abs(P[0].p[0] - 20) < 1 && Math.abs(P[0].p[2] - 36) < 2e-3, JSON.stringify(P));
  await at([50, 30, 0], 1, 1); P = await pts();
  ok("…and straight across to the back edge: 36.000 in, square, as before", P.length === 2 && P[1].square && /^36\.000 in/.test(await res()) && /square across/.test(await res()), await res());
  await p.click('[data-d3t="clear"]'); await at([20, 30, 36]); await at([36, 30, 0], 1, 1);
  ok("Measuring from an edge, a tap by the far edge's middle still measures straight across, not to its middle", (await pts())[1].square && /^36\.000 in/.test(await res()), await res());
  await p.click('[data-d3t="clear"]'); await p.evaluate(() => close([50, 30, 18], [1, 0.8, 1.4], SF3D.viewer().state.R * 0.9)); await at([54, 30, 14]); P = await pts();
  ok("The open middle of a face, nothing near: the point on the surface, approximate, as before", P.length === 1 && P[0].kind === "surface", JSON.stringify(P));

  // ---------- Not that one ----------
  await reset("table", "iso"); await p.evaluate(() => close([72, 30, 36], [1, 0.8, 1.4], SF3D.viewer().state.R * 0.9)); await at([72, 30, 36], -2, 6); P = await pts();
  const start = P[0]; const seenKinds = [start.kind]; let steps = 0;
  ok("By a corner: the corner, with Not that one beside it", start.kind === "corner" && is(start, [72, 30, 36]) && !!(await p.$("[data-d3next]")), JSON.stringify(P));
  while (steps < 8 && await p.$("[data-d3next]")) { await p.click("[data-d3next]"); await sleep(40); steps++; const q = (await pts())[0]; if (is(q, start.p)) break; seenKinds.push(q.kind); }
  ok("Not that one takes the next nearest (an edge there), one point at a time, and comes back round to the corner", seenKinds.length > 1 && seenKinds.includes("edge") && (await pts()).length === 1 && is((await pts())[0], start.p), seenKinds.join(" → "));
  await at([72, 28.5, 36], 1, 1); const second = (await pts())[1]; await p.click("[data-d3next]"); await sleep(50); P = await pts();
  ok("…on the second point too: the first stays", is(second, [72, 28.5, 36]) && P.length === 2 && is(P[0], [72, 30, 36]) && !is(P[1], [72, 28.5, 36]), JSON.stringify(P));

  // ---------- holes, on the plates ----------
  await reset("plates", "iso");
  const holes = await p.evaluate(() => { const V = SF3D.viewer(), out = []; V.state.parts.forEach((q, i) => V.features(i).holes.forEach(h => out.push({ c: h.c, r: h.r, n: h.n, part: q.name }))); return out; });
  ok("The sample's round edges are found, with their centres", holes.length >= 12 && holes.every(h => h.r > 0.05), `${holes.length} full circles`);
  // what a STEP engine says a hole is, Holes mode reads from its rim (known sizes in test_design_viewer): the same centre here
  let tried = 0, hit = 0; const bad = [];
  for (const view of ["top", "iso", "front"]) { await p.evaluate((v) => { const V = SF3D.viewer(); V.frame(v); V.draw(); }, view);
    for (const h of holes) { const vis = await p.evaluate((h) => { const V = SF3D.viewer(), s = V.screenOf(h.c), T = THREE, n = new T.Vector3(...h.n), u = new T.Vector3(Math.abs(n.x) < 0.9 ? 1 : 0, Math.abs(n.x) < 0.9 ? 0 : 1, 0).cross(n).normalize(), w = n.clone().cross(u), at = (d) => V.screenOf([0, 1, 2].map(j => h.c[j] + h.r * d.getComponent(j))), e = at(u), f = at(w);
        return seen(h.c) && Math.min(Math.hypot(s.x - e.x, s.y - e.y), Math.hypot(s.x - f.x, s.y - f.y)) > 6; }, h); if (!vis || tried > 40) continue;      // facing us, not edge-on
      await p.click('[data-d3t="clear"]'); await at(h.c, 2, -2); const q = (await pts())[0]; tried++; if (q && Math.hypot(...[0, 1, 2].map(j => q.p[j] - h.c[j])) < 2e-3) hit++; else bad.push([view, h.part, h.r.toFixed(3), q && q.kind]); } }
  ok("A tap in a hole, or on a round end, a little off its middle takes its centre", tried > 5 && hit / tried >= 0.9, `${hit} of ${tried}${bad.length ? " · " + JSON.stringify(bad.slice(0, 4)) : ""}`);
  if (SHOTS) await p.screenshot({ path: SHOTS + "/hole.png" });

  // ---------- never through something ----------
  let through = 0, taps = 0; for (const [shape, view] of [["table", "iso"], ["plates", "iso"], ["plates", "front"]]) { await reset(shape, view);
    const r = await p.evaluate(() => { const V = SF3D.viewer(), c = document.querySelector(".d3-stage canvas").getBoundingClientRect(); let n = 0, bad = 0; for (let x = 60; x < c.width - 60; x += 23) for (let y = 60; y < c.height - 60; y += 23) { V.state.pts = []; V.tap(c.left + x, c.top + y); const q = V.state.pts[0]; if (!q) continue; n++; if (!seen(q.p)) bad++; } return { n, bad }; }); through += r.bad; taps += r.n; }
  ok("Taps all over three views never take a point that's behind something", taps > 300 && through === 0, `${through} of ${taps}`);
  const slow = await p.evaluate(() => { window.V0 = SF3D.viewer(); V0.show(plates()); document.querySelector('[data-d3t="measure"]').click(); const c = document.querySelector(".d3-stage canvas").getBoundingClientRect(), t0 = performance.now(); V0.tap(c.left + c.width / 2, c.top + c.height / 2); const a = performance.now() - t0, t1 = performance.now(); for (let i = 0; i < 10; i++) V0.tap(c.left + c.width / 2 + i, c.top + c.height / 2); return { first: a, then: (performance.now() - t1) / 10, tris: V0.state.view.parts.reduce((s, q) => s + q.triangles, 0) }; });
  console.log(`      the first tap on the 18-part sample (${slow.tris} triangles) took ${slow.first.toFixed(0)} ms here, the next ones ${slow.then.toFixed(0)} ms`);
  ok("The first tap (it reads the shape's middles once) takes under a second here", slow.first < 1000, `${slow.first.toFixed(0)} ms`);
  ok("No page errors", !N.errs.length, N.errs.join(" | "));
  await browser.close(); server.close(); console.log(`\n${pass} passed, ${fail} failed`); process.exit(fail ? 1 : 0);
})().catch(e => { console.log("FAIL  crashed: " + (e && e.stack || e)); process.exit(1); });
