/* sf-lumber.js — the lumber cut-list planner, shared by lumber.html and purchasing.html (Lumber pulls tab, 12 Dec 2026).
   No page state and no database here: a page gives it what lumber_data() returned and asks for a plan.
   The planner is the design prototype's (src/plan.js in lumber-pulls-build-kit.zip), unchanged but for living in a closure
   instead of page globals, so the page's numbers match the ones checked against the best possible cut (within 0.2% on average).
   Kit tests: testing/tests/test_lumber_planner.js (the nine check cases, the benchmark batches, the data shapes). */
(function (root) {
  "use strict";
  const SF_LUMBER_VERSION = "2026-12-14.1";   // 14 Dec: the allowance starts at 13% (13 Dec, build 3: extra tops, the fit rule, extraFit, extrasFor, extra_trim)

  // Nominal thickness of each stock, and which stock makes each top thickness. 1" tops fall back on 6/4 planed
  // down (5/4 is bought only for big 1" jobs); 1.5" tops come from 7/4 or 8/4, 7/4 first on a tie (it costs less here).
  const NOM = { "4/4": 1, "5/4": 1.25, "6/4": 1.5, "7/4": 1.75, "8/4": 2 };
  const GROUP_OWN = { '1"': ["5/4"], '1.18–1.25"': ["6/4"], '1.5"': ["7/4", "8/4"] };
  const GROUP_ALSO = { '1"': ["6/4"] };
  const groupOf = th => th <= 1 ? '1"' : th >= 1.5 ? '1.5"' : '1.18–1.25"';
  const GROUP_WORDS = { '1"': '1"', '1.18–1.25"': '1¼"', '1.5"': '1½"' };

  // The rules as the database keeps them (lumber_rules) → the planner's names
  function rulesFrom(db) {
    const r = db || {}, n = (k, d) => (r[k] === undefined || r[k] === null ? d : Number(r[k]));
    return {
      allow: n("allowance", 0.13), trim: n("trim", 4), short: n("short_share", 0.22), keepWeeks: n("keep_weeks", 6),
      keepQueue: n("keep_queue", 0.9), keep: n("keep", 0.75), rackPrice: n("rack_price", 0.5), minLine: n("min_line", 4),
      smallMax: n("small_max", 44), longPiece: n("long_piece", 140), extraTrim: n("extra_trim", 0.5),
      prem: { 11: n("prem_11", 0.05), 12: n("prem_12", 0.05), 13: n("prem_13", 0.12), 14: n("prem_14", 0.12), 15: n("prem_15", 0.2), 16: n("prem_16", 0.2) }
    };
  }
  // lumber_ranges rows → { "11/12'": [12, 11], "8'": [8, 8] } (longer first, as the prototype has them); 13'+ is long stock
  function bundlesFrom(ranges) {
    const b = {}, longs = [];
    for (const r of ranges || []) { b[r.key] = [r.long_ft, r.short_ft]; if (r.short_ft >= 13) longs.push(r.key); }
    return { BUNDLES: b, LONGS: longs };
  }
  const keyOf = (sp, stock) => `${sp}|${stock}`;
  // items and on_hand → { "maple|6/4": { min, r: { "11/12'": bf } } }; a delivery with no range yet can't be planned with
  function stockFrom(items, onHand) {
    const byId = {}, st = {};
    for (const it of items || []) {
      byId[it.id] = it;
      if (NOM[it.stock]) st[keyOf(it.sp, it.stock)] = { min: Number(it.min_bf) || 0, r: {}, item_id: it.id, name: it.name };
    }
    for (const o of onHand || []) {
      const it = byId[o.item_id]; if (!it || !o.range_key || !NOM[it.stock]) continue;
      const k = keyOf(it.sp, it.stock), bf = Number(o.board_feet);
      if (bf > 0) st[k].r[o.range_key] = (st[k].r[o.range_key] || 0) + bf;
    }
    return st;
  }
  // the rack's lots: one per wood and length
  function rackFrom(rack) {
    return (rack || []).map(l => ({ id: `${l.item_id}|${Number(l.len_in)}`, item_id: l.item_id, key: keyOf(l.sp, l.stock), len: Number(l.len_in), width: Number(l.width_in), homeName: l.home || null }));
  }
  function homesFrom(homes) {
    return (homes || []).filter(h => h.sp && GROUP_OWN[h.g]).map(h => ({ sp: h.sp, g: h.g, C: Number(h.C), weekly: Number(h.weekly), avgW: Number(h.avgW), name: h.name, one: h.one, small: !!h.small, jobs: h.jobs }));
  }
  // A sheet's tops → the pieces to cut: start length = length after splits + 2", width needed = width × qty plus the allowance.
  // A top that isn't lumber (left out), or whose size can't be read, comes back in skipped with the reason.
  function piecesFor(sheet, rules, factor) {
    const out = [], skipped = [], mult = (factor === undefined ? 1 : factor) * (1 + rules.allow);
    for (const t of sheet.tops || []) {
      const th = Number(t.thickness), w = Number(t.width), l = Number(t.length), q = Number(t.qty) || 0;
      if (t.leave_out) { skipped.push({ top: t, why: "not lumber" }); continue; }
      if (!t.sp) { skipped.push({ top: t, why: `the species ${t.species || "(blank)"} isn't matched to Inventory's lumber` }); continue; }
      if (!(th > 0 && w > 0 && l > 0 && q > 0)) { skipped.push({ top: t, why: t.problem || "its size can't be read" }); continue; }
      out.push({ sp: t.sp, g: groupOf(th), start: Math.round((l + 2) * 8) / 8, need: w * q * mult, avgW: w, thickness: th, width: w, length: l, qty: q, shape: t.shape, n: t.n });
    }
    return { pieces: out, skipped };
  }
  // the queue the planner plans around: every waiting sheet but the ones in hand, as {sp, g, start, need, avgW, sheet, due}
  function queueFrom(queue, inHand, rules) {
    const skip = new Set((inHand || []).map(s => `${s.job_id}|${s.sheet_number}`)), out = [];
    for (const s of queue || []) {
      if (skip.has(`${s.job_id}|${s.sheet_number}`)) continue;
      for (const p of piecesFor(s, rules).pieces)
        out.push({ sp: p.sp, g: p.g, start: p.start, need: p.need, avgW: p.avgW, sheet: `${s.project_id || ""} ${s.item_code || ""}`.trim(), due: s.finish_by || "",
                   proj: s.project_id || "", code: s.item_code || "", job_id: s.job_id, sheet_number: s.sheet_number });
    }
    return out;
  }

  /* makePlanner(d): d = { RULES, BUNDLES, LONGS, STOCK, RACK, HOMES, QUEUE }. Returns the planner's functions bound to it. */
  function makePlanner(d) {
    const RULES = d.RULES, BUNDLES = d.BUNDLES, LONGS = d.LONGS, STOCK = d.STOCK, HOMES = d.HOMES || [];
    let RACK = d.RACK || [];
    /* ---------- the prototype's planner (src/plan.js), as it was checked ---------- */
    const homeId = h => `${h.sp}|${h.g}|${h.C}`;
    const capOf = h => h.weekly * RULES.keepWeeks;                       // rack target for a size, inches of width
    const ownTop = g => Math.max(...GROUP_OWN[g].map(l => NOM[l]));
    // Can an offcut of this wood feed this home, and how much survives the planer?
    function feedFactor(key, h) {
      const [sp, lum] = key.split('|');
      if (sp !== h.sp || !(lum in NOM)) return 0;
      if (GROUP_OWN[h.g].includes(lum)) return 1;
      return NOM[lum] > ownTop(h.g) && h.small ? ownTop(h.g) / NOM[lum] : 0;
    }
    // Sheets waiting in production other than the one being planned: {sp, g, start, need, avgW, sheet, due}. Set by the page.
    let QUEUE = [], _homes = null;
    function setQueue(q) { QUEUE = q; _homes = null; }
    // Every size an end could be saved for: the sizes the shop makes often (history) and the sizes waiting sheets need (queue).
    function allHomes() {
      if (_homes) return _homes;
      const out = HOMES.map(h => ({ ...h, q: 0, waiting: [] })), by = Object.fromEntries(out.map(h => [homeId(h), h]));
      for (const x of QUEUE) {
        const id = `${x.sp}|${x.g}|${x.start}`;
        let h = by[id];
        if (!h) { h = by[id] = { sp: x.sp, g: x.g, C: x.start, weekly: 0, avgW: x.avgW, name: `${x.start - 2}" tops at ${x.g.replace('1.18–', '')}`, one: `${x.start - 2}" top`, small: x.start <= RULES.smallMax, jobs: 0, q: 0, waiting: [] }; out.push(h); }
        h.q += x.need; h.waiting.push(x);
      }
      for (const h of out) h.waiting.sort((a, b) => (a.due || '') < (b.due || '') ? -1 : 1);
      return _homes = out;
    }
    const isHome = h => h.q > 0 || capOf(h) >= h.avgW;                  // made less than once in the keep window and no job waiting: not a home
    // What one more inch of this size on the rack counts for, and how much more the rack will take at that rate.
    // First what waiting jobs need (near certain), then the history target: full value to half way, tapering to nothing at the target.
    function homeRoom(h, level) {
      if (level < h.q - 1e-6) return { keep: RULES.keepQueue, room: h.q - level, queue: true };
      const cap = capOf(h), lv = level - h.q;
      if (cap < h.avgW || lv >= cap) return null;
      return { keep: RULES.keep * Math.max(0, Math.min(1, 2 * (1 - lv / cap))), room: cap - lv, queue: false };
    }
    // The best use of an offcut of this length, ignoring how full the rack is (used to file offcuts already on the rack).
    function bestHome(key, len) {
      let best = null;
      for (const h of allHomes()) {
        const f = feedFactor(key, h); if (!f || h.C > len || !isHome(h)) continue;
        const n = Math.floor(len / h.C), v = n * h.C * f - 2 * (n - 1) + (h.q > 0 ? 1 : 0);   // each extra cut loses a little; a waiting job breaks a tie
        if (!best || v > best.v + 1e-9 || (Math.abs(v - best.v) < 1e-9 && h.C > best.h.C)) best = { h, n, v, f };
      }
      return best;
    }
    // How much of each size the rack holds, in inches of width of that piece.
    function rackLevels() {
      const lv = {}, by = Object.fromEntries(allHomes().map(h => [homeId(h), h]));
      for (const lot of RACK) {
        if (lot.width <= 0) continue;
        const b = lot.home && by[lot.home] && isHome(by[lot.home]) ? { h: by[lot.home], n: lot.n } : bestHome(lot.key, lot.len);
        if (b && b.h) lv[homeId(b.h)] = (lv[homeId(b.h)] || 0) + lot.width * b.n;
      }
      return lv;
    }
    // What a new offcut of this length is worth right now, and how much width may claim it before that rate runs out.
    function offcutCredit(key, len, levels, planned) {
      let best = null;
      for (const h of allHomes()) {
        const f = feedFactor(key, h); if (!f || h.C > len) continue;
        const id = homeId(h), r = homeRoom(h, (levels[id] || 0) + (planned[id] || 0)); if (!r || r.keep <= 0) continue;
        const n = Math.floor(len / h.C), v = n * h.C * f * r.keep;
        if (!best || v > best.value) best = { h, id, n, value: v, roomW: r.room / n, keep: r.keep, f, queue: r.queue };
      }
      return best;
    }
    function heldNow(st) { const long = LONGS.reduce((a, id) => a + (st.r[id] || 0), 0); return { long, held: st.min > 0 && long <= st.min }; }

    // Everything a group of pieces may be cut from: each length in each bundle, and each lot on the offcut rack.
    function suppliesFor(sp, g, ctx) {
      const out = [], stocks = [...GROUP_OWN[g], ...(GROUP_ALSO[g] || [])], top = Math.max(...stocks.map(l => NOM[l]));
      for (const lum of stocks) {
        const key = `${sp}|${lum}`, st = STOCK[key]; if (!st) continue;
        const nom = NOM[lum], held = heldNow(st).held && !ctx.overrideHold;
        for (const [id, bf0] of Object.entries(st.r)) {
          const bf = bf0 - (ctx.reserve?.[`${key}|${id}`] || 0); if (bf <= 0.5) continue;
          const [lo, sh] = BUNDLES[id];
          for (const [ft, share] of lo === sh ? [[lo, 1]] : [[lo, 1 - RULES.short], [sh, RULES.short]]) {
            const sid = `${key}|${id}|${ft}`; if (ctx.excluded?.has(sid)) continue;
            const w = bf * share * 12 / (nom * ft) - (ctx.reserveW?.[sid] || 0); if (w <= 0.05) continue;
            out.push({ sid, kind: 'bundle', key, lum, nom, id, ft, len: ft * 12, usable: ft * 12 - RULES.trim, w,
              held: held && LONGS.includes(id), planed: !GROUP_OWN[g].includes(lum) });
          }
        }
      }
      if (!ctx.noRack) for (const lot of RACK) {
        if (lot.width <= 0.25) continue;
        const [lsp, lum] = lot.key.split('|'); if (lsp !== sp) continue;
        const own = stocks.includes(lum), thicker = NOM[lum] > top; if (!own && !thicker) continue;
        const sid = `rack|${lot.id}`; if (ctx.excluded?.has(sid)) continue;
        const w = lot.width - (ctx.reserveW?.[sid] || 0); if (w <= 0.05) continue;
        out.push({ sid, kind: 'rack', lot, key: lot.key, lum, nom: NOM[lum], len: lot.len, usable: lot.len, w, smallOnly: !own, planed: !GROUP_OWN[g].includes(lum) });
      }
      return out;
    }
    // Every way to fill a board with the pieces still needed (sizes longest first), up to maxPieces.
    function patternsFor(starts, cap, single, maxPieces = 8, limit = 4000) {
      const out = [], cur = new Array(starts.length).fill(0);
      const go = (i, room, used) => {
        if (out.length >= limit) return;
        for (let k = i; k < starts.length; k++) {
          if (starts[k] > room || used >= maxPieces) continue;
          if (single && used && cur[k] === 0) continue;
          cur[k]++; out.push(cur.slice()); go(k, room - starts[k], used + 1); cur[k]--;
        }
      };
      go(0, cap, 0);
      return out;
    }

    /* items: [{ key, start, need }] with need in inches of width (allowance included).
       ctx: { excluded:Set, overrideHold, reserve, planned (shared across groups), single, noCredit, noRack } */
    function planOnce(sp, g, items, ctx = {}) {
      const EPS = 0.05, levels = rackLevels(), planned = ctx.planned || {}, nomRef = Math.min(...GROUP_OWN[g].map(l => NOM[l]));
      const sups = suppliesFor(sp, g, ctx).map(s => ({ ...s }));
      const need = items.map(it => ({ ...it })).sort((a, b) => b.start - a.start);
      const lines = [];
      for (let guard = 0; guard < 80; guard++) {
        const open = need.filter(it => it.need > EPS); if (!open.length) break;
        // Which piece must the next line include? 'long': the longest open piece; 'big': the one needing the most board; none: any.
        const focus = ctx.focus === 'long' ? open[0] : ctx.focus === 'big' ? open.reduce((a, b) => b.need * b.start > a.need * a.start ? b : a) : null;
        let best = null;
        for (const s of sups) {
          if (s.w <= EPS) continue;
          const fit = open.filter(it => it.start <= s.usable && (!s.smallOnly || it.start <= RULES.smallMax));
          if (!fit.length) continue;
          const fi = focus ? fit.indexOf(focus) : -1; if (focus && fi < 0) continue;
          const starts = fit.map(it => it.start);
          for (const pat of patternsFor(starts, s.usable, ctx.single)) {
            let T = 0, needW = Infinity, long = false, kinds = 0;
            for (let i = 0; i < pat.length; i++) if (pat[i]) { T += pat[i] * starts[i]; needW = Math.min(needW, fit[i].need / pat[i]); kinds++; if (starts[i] > (RULES.longPiece || 140)) long = true; }
            if (s.held && !long) continue;
            if (focus && !pat[fi]) continue;
            const R = s.usable - T, wBase = Math.min(s.w, needW);
            // A rack offcut is cheap for the part that gets used and full price for the part wasted, so a good fit goes first and a poor one waits.
            const price = s.kind === 'rack' ? RULES.rackPrice * T + R : s.len * (1 + (RULES.prem[s.ft] || 0));
            const cr = !ctx.noCredit && s.kind === 'bundle' ? offcutCredit(s.key, R, levels, planned) : null;
            for (const credit of cr ? [cr, null] : [null]) {
              let w = credit ? Math.min(wBase, credit.roomW) : wBase;
              if (credit && wBase - w < RULES.minLine) w = wBase;              // don't leave a sliver of a line just to stop at the rack's target
              if (w < RULES.minLine && w < needW - 1e-6) continue;           // too thin to be a line, unless it finishes a size
              const score = (price - (credit ? credit.value : 0)) * s.nom / nomRef / T;
              if (!best || score < best.score - 1e-9 || (Math.abs(score - best.score) < 1e-9 && (kinds < best.kinds || (kinds === best.kinds && w > best.w)))) best = { s, fit, pat, T, R, w, credit, score, kinds };
            }
          }
        }
        if (!best) break;
        const { s, fit, pat, w } = best, cut = [];
        for (let i = 0; i < pat.length; i++) if (pat[i]) { fit[i].need -= pat[i] * w; cut.push({ key: fit[i].key, start: fit[i].start, n: pat[i] }); }
        s.w -= w;
        if (best.credit) planned[best.credit.id] = (planned[best.credit.id] || 0) + w * best.credit.n;
        const same = lines.find(l => l.sid === s.sid && JSON.stringify(l.cut) === JSON.stringify(cut) && (l.credit?.id || '') === (best.credit?.id || ''));
        if (same) { same.w += w; same.bf += s.nom * w * s.len / 144; }
        else lines.push({ sid: s.sid, kind: s.kind, key: s.key, lum: s.lum, nom: s.nom, id: s.id, ft: s.ft, len: s.len, usable: s.usable, lot: s.lot, planed: s.planed, held: s.held,
          cut, T: best.T, R: best.R, w, bf: s.nom * w * s.len / 144, credit: best.credit && { queue: best.credit.queue, id: best.credit.id, n: best.credit.n, C: best.credit.h.C, one: best.credit.h.one, name: best.credit.h.name, keep: best.credit.keep, f: best.credit.f } });
      }
      const unmet = need.filter(it => it.need > EPS).map(it => ({ ...it, fits: suppliesFor(sp, g, { ...ctx, excluded: null, reserve: null, overrideHold: true }).some(s => s.kind === 'bundle' && s.usable >= it.start) }));
      // What the plan costs by the planner's own prices (long stock dearer, rack cheaper, credited offcuts off), for comparing plans.
      const cost = lines.reduce((a, l) => a + l.w * ((l.kind === 'rack' ? RULES.rackPrice * l.T + l.R : l.len * (1 + (RULES.prem[l.ft] || 0))) - (l.credit ? l.credit.n * l.credit.C * l.credit.f * l.credit.keep : 0)) * l.nom / nomRef, 0)
        + need.reduce((a, it) => a + (it.need > EPS ? it.need * it.start * 5 : 0), 0);
      const order = l => (l.kind === 'rack' ? 0 : 1000) + l.len + (l.nom || 0);
      lines.sort((a, b) => order(a) - order(b));
      const bundle = lines.filter(l => l.kind === 'bundle');
      return { lines, unmet, cost, planned, bf: bundle.reduce((a, l) => a + l.bf, 0), rackBf: lines.filter(l => l.kind === 'rack').reduce((a, l) => a + l.bf, 0),
        boardIn: bundle.reduce((a, l) => a + l.w * l.len, 0), pieceIn: bundle.reduce((a, l) => a + l.w * l.T, 0), keptIn: bundle.reduce((a, l) => a + (l.credit ? l.w * l.R : 0), 0) };
    }

    // Try three orders (best line first, longest piece first, biggest job first) and keep the cheapest plan.
    function planGroup(sp, g, items, ctx = {}) {
      let best = null;
      for (const focus of [null, 'long', 'big']) {
        const p = planOnce(sp, g, items, { ...ctx, focus, planned: { ...(ctx.planned || {}) } });
        if (!best || p.unmet.length < best.unmet.length || (p.unmet.length === best.unmet.length && p.cost < best.cost - 1e-6)) best = p;
      }
      if (ctx.planned) Object.assign(ctx.planned, best.planned);
      return best;
    }

    // What the rest of the queue needs from each kind of board, from one plan of everything waiting in this wood.
    // The sheet in hand takes its share first (rack, then the shortest boards); what that plan gives wholly to other sheets is kept back.
    function queueGuard(sp, g, items, ctx = {}) {
      const others = QUEUE.filter(x => x.sp === sp && x.g === g);
      if (!others.length) return { reserveW: {}, kept: [] };
      const all = {};
      for (const it of items) { const a = (all[it.start] ||= { key: 'S' + it.start, start: it.start, need: 0, cur: 0 }); a.need += it.need; a.cur += it.need; }
      for (const x of others) (all[x.start] ||= { key: 'S' + x.start, start: x.start, need: 0, cur: 0 }).need += x.need;
      const joint = planGroup(sp, g, Object.values(all).map(a => ({ key: a.key, start: a.start, need: a.need })), { ...ctx, reserveW: null, noCredit: true, planned: {} });
      const left = Object.fromEntries(Object.values(all).map(a => [a.key, a.cur])), reserveW = {}, kept = [];
      for (const l of joint.lines) {
        let share = 0;
        for (const c of l.cut) { const take = Math.min(left[c.key], c.n * l.w); left[c.key] -= take; share = Math.max(share, take / (c.n * l.w)); }
        if (share < 1 - 1e-6) { reserveW[l.sid] = (reserveW[l.sid] || 0) + l.w * (1 - share); kept.push({ l, w: l.w * (1 - share) }); }
      }
      return { reserveW, kept };
    }
    /* ---------- end of the prototype's planner ---------- */
    setQueue(d.QUEUE || []);
    return { planGroup, planOnce, queueGuard, setQueue, setRack: r => { RACK = r; _homes = null; }, getQueue: () => QUEUE,
             suppliesFor, patternsFor, offcutCredit, rackLevels, bestHome, allHomes, heldNow, homeId, capOf, isHome, homeRoom, feedFactor };
  }

  // The pieces of the sheets in hand, merged by wood, thickness group and start length (the prototype's linesOf + groupItems)
  function groupPieces(pieces) {
    const groups = {};
    for (const p of pieces) {
      const gk = `${p.sp}|${p.g}`, G = (groups[gk] ||= { gk, sp: p.sp, g: p.g, items: {} });
      const key = String(p.start), it = (G.items[key] ||= { key, start: p.start, need: 0, tops: 0, width: 0 });
      it.need += p.need; it.tops += p.qty; it.width += p.width * p.qty;
    }
    return Object.values(groups).map(G => ({ ...G, items: Object.values(G.items).sort((a, b) => b.start - a.start) }));
  }

  /* One wood's cut list for the table in hand (the prototype's replan): plan the whole queue once to see which boards the
     waiting jobs need and keep those back, then plan the table in hand; if that leaves it short, it goes first (tight).
     G = { sp, g, items: [{key, start, need}] }, ctx = { excluded: Set, overrideHold, planned }. */
  function planCutList(planner, G, ctx) {
    const EPSW = 0.05, open = G.items.filter(it => it.need > EPSW).map(it => ({ key: it.key, start: it.start, need: it.need }));
    const c = { excluded: ctx && ctx.excluded, overrideHold: !!(ctx && ctx.overrideHold) }, planned = (ctx && ctx.planned) || {};
    const none = { lines: [], unmet: [], bf: 0, rackBf: 0, boardIn: 0, pieceIn: 0, keptIn: 0, planned: {} };
    const guard = open.length ? planner.queueGuard(G.sp, G.g, open, c) : { reserveW: {}, kept: [] };
    const free = open.length ? planner.planGroup(G.sp, G.g, open, { ...c, planned: { ...planned } }) : none;
    const guarded = Object.keys(guard.reserveW).length > 0;
    let p = guarded ? planner.planGroup(G.sp, G.g, open, { ...c, reserveW: guard.reserveW, planned: { ...planned } }) : free, tight = false;
    if (guarded && p.unmet.length > free.unmet.length) { p = free; tight = true; }
    const one = open.length ? planner.planGroup(G.sp, G.g, open, { ...c, planned: {}, single: true, noCredit: true, noRack: true }) : { bf: 0, unmet: [] };
    const used = pl => { const u = {}; for (const l of pl.lines) u[l.sid] = (u[l.sid] || 0) + l.w; return u; }, uf = used(free), up = used(p), kept = [];
    if (guarded && !tight) for (const k of guard.kept) {
      const gave = Math.min((uf[k.l.sid] || 0) - (up[k.l.sid] || 0), guard.reserveW[k.l.sid] || 0); if (gave < 1 || kept.some(e => e.sid === k.l.sid)) continue;
      const who = planner.getQueue().filter(x => x.sp === G.sp && x.g === G.g && k.l.cut.some(cc => cc.start === x.start))
        .sort((a, b) => (a.due || "") < (b.due || "") ? -1 : 1)[0];
      kept.push({ sid: k.l.sid, w: gave, line: k.l, sheet: who ? who.sheet : null });
    }
    return { lines: p.lines, unmet: p.unmet, bf: p.bf, rackBf: p.rackBf, boardIn: p.boardIn, pieceIn: p.pieceIn, keptIn: p.keptIn, planned: p.planned,
             oneBf: one.unmet.length ? null : one.bf, tight, kept: kept.slice(0, 3) };
  }

  // Is this wood's 13'+ held for the table in hand? (at or below its minimum, and none of its pieces is long)
  function heldFor(planner, STOCK, G) {
    return [...GROUP_OWN[G.g]].some(lum => { const st = STOCK[`${G.sp}|${lum}`]; if (!st) return false; const h = planner.heldNow(st); return h.held && h.long > 0; });
  }

  /* ---------- the baseline per-size pick rule (handoff, 11 Dec): kept as the fallback and its nine check cases ---------- */
  const PICK = (function () {
    const STD = [8, 10, 12, 14];
    const USABLE = { 8: 92, 10: 116, 12: 140, 14: 164 };
    function usable(ft) { return USABLE[ft] ?? ft * 12 - 4; }
    const COMMON = {
      'Maple|1.18–1.25"': { 62: 48.7, 74: 11.8, 44: 6.9, 38: 5.7 },
      'Ash|1.18–1.25"': { 38: 27.9, 26: 12.0, 44: 11.6 }
    };
    function stockWork(ft, start, list, cross = []) {
      const u = usable(ft);
      const pieces = Math.floor(u / start);
      if (pieces < 1) return { ft, usable: u, pieces: 0, viable: false };
      const leftover = u - pieces * start;
      const startShare = list[start];
      let credit = 0, fitC = 0, fitN = 0, fitName = null;
      for (const k of Object.keys(list)) {
        const C = Number(k);
        if (C > leftover) continue;
        const w = startShare === undefined ? 1 : Math.min(1, list[k] / startShare);
        const n = Math.floor(leftover / C);
        const c = n * C * w;
        if (c > credit || (c === credit && c > 0 && C > fitC)) { credit = c; fitC = C; fitN = n; fitName = null; }
      }
      for (const x of cross) {
        if (x.C > leftover) continue;
        const n = Math.floor(leftover / x.C), c = n * x.C * x.w;
        if (c > credit || (c === credit && c > 0 && x.C > fitC)) { credit = c; fitC = x.C; fitN = n; fitName = x.name; }
      }
      return { ft, usable: u, pieces, viable: true, leftover, credit, fitC, fitN, fitName, scrap: (leftover - credit) / pieces };
    }
    const WORD = ["", "one", "two", "three", "four", "five", "six"];
    function num(n) { return String(Math.round(n * 1000) / 1000); }
    function pick(group, start, onHand, extra = [], cross = []) {
      const list = COMMON[group] || {};
      const lengths = [...new Set([...STD, ...extra])].sort((a, b) => a - b);
      const rows = lengths.map(ft => ({ ...stockWork(ft, start, list, cross), onHand: onHand.includes(ft) }));
      const rank = rs => rs.filter(r => r.viable).sort((a, b) => a.scrap - b.scrap || a.ft - b.ft);
      const ranked = rank(rows.filter(r => r.onHand));
      let line, picks = [];
      if (!rows.some(r => r.viable)) line = "No stock fits. Split or special order.";
      else if (!ranked.length) line = `None on hand. Best to buy: ${rank(rows)[0].ft}'`;
      else { picks = ranked.slice(0, 2); line = picks.map((r, i) => `${i ? "2nd" : "1st"}. ${r.ft}'`).join("  "); }
      const offcuts = picks.filter(r => r.credit > 0).map(r => `${r.ft}' offcut: save ${num(r.leftover)}" for ${WORD[r.fitN] || r.fitN} ${num(r.fitC)}"`);
      return { rows, picks, line, offcuts };
    }
    return { pick, usable, COMMON };
  })();

  /* ---------- extra tops (build 3, 13 Dec): failed or spare tops kept by number, offered before any lumber ---------- */
  const isRound = (t) => /round|circle/i.test(String((t && t.shape) || ""));
  // one way: the same size (to 1/16"), or as many pieces as fit with `trim` to spare each
  const fitWay = (x, t, trim) => Math.abs(x - t) <= 0.07 ? 1 : Math.max(0, Math.floor(x / (t + Math.max(0, trim || 0)) + 1e-9));
  /** How many of a top (tw × tl) one extra top (w × l) makes: lumber.sql's lumber_extra_fit(), the same rule (Luke, 13 Dec: use them
   *  quickly, not perfectly). Each way the same size or at least `trim` bigger per piece, with no upper limit, so a big top makes one
   *  smaller table or several; grain runs the length, so a rectangle is never turned; a round is counted across the piece. */
  function extraFit(w, l, tw, tl, round, trim) {
    if (!(w > 0 && l > 0 && tw > 0 && tl > 0)) return 0;
    const a = fitWay(w, tw, trim) * fitWay(l, tl, trim);
    return round ? Math.max(a, fitWay(w, tl, trim) * fitWay(l, tw, trim)) : a;
  }
  /** The extra tops that fit a sheet, least waste first (then the longest on the rack), one line per extra top:
   *  [{ x, top, key, n, round, waste }]. The same wood, at least as thick (any thicker), and not marked Won't work for this sheet.
   *  leftOf(key, top) says how many of that top are still to make (the page knows what has been pulled); n never goes past it. */
  function extrasFor(sheet, extras, rules, leftOf) {
    const out = [], k = `${sheet.job_id}|${sheet.sheet_number}`, trim = rules.extraTrim;
    for (const t of sheet.tops || []) {
      const th = Number(t.thickness), w = Number(t.width), l = Number(t.length), q = Number(t.qty) || 0;
      if (t.leave_out || !t.sp || !(th > 0 && w > 0 && l > 0 && q > 0)) continue;
      const key = `${t.sp}|${groupOf(th)}|${Math.round((l + 2) * 8) / 8}`, left = Math.max(0, Math.min(q, leftOf ? leftOf(key, t) : q));
      if (left < 1) continue;
      for (const x of extras || []) {
        if (x.sp !== t.sp || (x.no || []).includes(k) || Number(x.thickness_in) < th - 0.01) continue;
        const n = Math.min(extraFit(Number(x.width_in), Number(x.length_in), w, l, isRound(t), trim), left);
        if (n > 0) out.push({ x, top: t, key, n, round: isRound(t), waste: Number(x.width_in) * Number(x.length_in) - n * w * l });
      }
    }
    out.sort((a, b) => a.waste - b.waste || String(a.x.logged_at || "").localeCompare(String(b.x.logged_at || "")) || (a.x.number || 0) - (b.x.number || 0));
    const seen = new Set();
    return out.filter(m => !seen.has(m.x.id) && seen.add(m.x.id));
  }
  // the board feet a table made from an extra top reclaims, per board foot of top: the lumber its thickness comes from (lumber_extra_lumber_in())
  const lumberIn = (th) => th <= 1 ? 1.25 : th < 1.5 ? 1.5 : 1.75;

  /* Everything a page needs to plan from lumber_data(): the planner, built once per change of the data. */
  function fromData(data, inHand) {
    const RULES = rulesFrom(data.rules), b = bundlesFrom(data.ranges), STOCK = stockFrom(data.items, data.on_hand);
    const RACK = rackFrom(data.rack), HOMES = homesFrom(data.homes), QUEUE = queueFrom(data.queue, inHand, RULES);
    const planner = makePlanner({ RULES, BUNDLES: b.BUNDLES, LONGS: b.LONGS, STOCK, RACK, HOMES, QUEUE });
    return { RULES, BUNDLES: b.BUNDLES, LONGS: b.LONGS, STOCK, RACK, HOMES, QUEUE, planner };
  }

  const api = { SF_LUMBER_VERSION, NOM, GROUP_OWN, GROUP_ALSO, GROUP_WORDS, groupOf, rulesFrom, bundlesFrom, stockFrom, rackFrom, homesFrom,
                piecesFor, queueFrom, makePlanner, groupPieces, planCutList, heldFor, fromData, pick: PICK.pick, pickUsable: PICK.usable, PICK_COMMON: PICK.COMMON,
                extraFit, extrasFor, isRound, lumberIn };
  root.SFLumber = api;
  if (typeof module !== "undefined" && module.exports) module.exports = api;
})(typeof window !== "undefined" ? window : globalThis);
