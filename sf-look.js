/* Production: the icons and small helpers every page shares (26 Dec 2026), beside sf-look.css. One undated copy: the offline
   helper (sw.js) fetches it fresh whenever there's a connection. A page must still work without it, so every page asks through
   its own one-line  ic(name)  , which draws nothing when this file didn't load. */
var SFLook = (function () {
  var P = {
    work: '<rect x="5" y="4.5" width="14" height="16.5" rx="2"/><path d="M9 4.5V3h6v1.5M9 10.5h6M9 15h6"/>',
    issue: '<path d="M12 4l9 16H3z"/><path d="M12 10v4.5M12 17.2v.3"/>',
    task: '<rect x="4" y="4" width="16" height="16" rx="2"/><path d="M8.2 12.2l2.6 2.6 5-5.4"/>',
    box: '<path d="M12 3l8 4.5v9L12 21l-8-4.5v-9z"/><path d="M4 7.5l8 4.5 8-4.5M12 12v9"/>',
    note: '<path d="M4 5h16v11H9.5L5 20v-4H4z"/>',
    count: '<rect x="4" y="4" width="16" height="16" rx="2"/><path d="M4 9.3h16M9.3 4v16M13 13h4M13 16.4h4"/>',
    truck: '<path d="M3 6h11v10.5H3zM14 10h4l3 3v3.5h-7"/><circle cx="7.3" cy="17.5" r="1.9"/><circle cx="17.3" cy="17.5" r="1.9"/>',
    spray: '<path d="M3 11h13M12 6.5l5 4.5-5 4.5"/><path d="M20.5 5v12"/>',
    files: '<path d="M13 3H6v18h12V8z"/><path d="M13 3v5h5"/>',
    nest: '<rect x="3.5" y="6" width="17" height="12" rx="1.5"/><path d="M9 6v12M14.5 6v12M3.5 12H9"/>',
    wood: '<path d="M4 5h16v4H4zM4 10h16v4H4zM4 15h11v4H4z"/>',
    metal: '<path d="M12 3l7.8 4.5v9L12 21l-7.8-4.5v-9z"/><circle cx="12" cy="12" r="3.2"/>',
    grid: '<rect x="4" y="4" width="6.6" height="6.6" rx="1.2"/><rect x="13.4" y="4" width="6.6" height="6.6" rx="1.2"/><rect x="4" y="13.4" width="6.6" height="6.6" rx="1.2"/><rect x="13.4" y="13.4" width="6.6" height="6.6" rx="1.2"/>',
    list: '<path d="M8.5 6.5H20M8.5 12H20M8.5 17.5H20"/><path d="M4.2 6.5h.1M4.2 12h.1M4.2 17.5h.1" stroke-width="2.8"/>',
    cart: '<path d="M3 5h2.5l2.3 10h9.6l2.1-7H6.2"/><circle cx="9" cy="19" r="1.4"/><circle cx="16.5" cy="19" r="1.4"/>',
    bars: '<path d="M5 20v-8M12 20V4M19 20v-6"/>',
    inbox: '<path d="M12 3v11M8 10.5l4 4 4-4M4 15v5h16v-5"/>',
    cloud: '<path d="M7 18.5a4.3 4.3 0 0 1-.4-8.6 5.6 5.6 0 0 1 10.8 1.3 3.7 3.7 0 0 1 .3 7.3z"/>',
    gear: '<path d="M5 8h8M17.5 8H19M5 16h1.5M11 16h8"/><circle cx="15.2" cy="8" r="2.2"/><circle cx="8.8" cy="16" r="2.2"/>',
    tablet: '<rect x="4" y="3.5" width="16" height="17" rx="2"/><path d="M10.5 17.5h3"/>',
    lock: '<rect x="5" y="10.5" width="14" height="10" rx="2"/><path d="M8 10.5V8a4 4 0 0 1 8 0v2.5"/>',
    out: '<path d="M10 4H5v16h5M14.5 8l4 4-4 4M18 12H9.5"/>',
    menu: '<path d="M4 6.5h16M4 12h16M4 17.5h16"/>',
    more: '<path d="M5 12h.1M12 12h.1M19 12h.1" stroke-width="3"/>',
    left: '<path d="M15 5l-7 7 7 7"/>',
    right: '<path d="M9 5l7 7-7 7"/>',
    down: '<path d="M5 9l7 7 7-7"/>',
    up: '<path d="M5 15l7-7 7 7"/>',
    open: '<path d="M14 4h6v6M20 4l-9 9M18 14v6H4V6h6"/>',
    flag: '<path d="M6 21V4h12l-3 4.5L18 13H6"/>',
    stop: '<path d="M8.3 3h7.4L21 8.3v7.4L15.7 21H8.3L3 15.7V8.3z"/><path d="M8.5 12h7"/>',
    check: '<path d="M5 12.5l4.5 4.5L19 7.5"/>',
    x: '<path d="M6 6l12 12M18 6L6 18"/>',
    plus: '<path d="M12 5v14M5 12h14"/>',
    minus: '<path d="M5 12h14"/>',
    search: '<circle cx="10.5" cy="10.5" r="6.2"/><path d="M15.2 15.2L20.5 20.5"/>',
    clock: '<circle cx="12" cy="12" r="8.5"/><path d="M12 7v5.2l3.4 2"/>',
    day: '<rect x="4" y="5" width="16" height="15.5" rx="2"/><path d="M4 10h16M8.5 3v4M15.5 3v4"/>',
    print: '<path d="M7 9V3.5h10V9M7 17.5H4V9h16v8.5h-3"/><path d="M7 14h10v6.5H7z"/>',
    cube: '<path d="M12 3l8 4.5v9L12 21l-8-4.5v-9z"/><path d="M4.4 7.7L12 12l7.6-4.3M12 12v8.6"/>',
    camera: '<path d="M4 7.5h4L9.5 5h5L16 7.5h4V19H4z"/><circle cx="12" cy="13" r="3.4"/>',
    zoom: '<circle cx="10.5" cy="10.5" r="6.2"/><path d="M15.2 15.2L20.5 20.5M8 10.5h5M10.5 8v5"/>',
    undo: '<path d="M8.5 5L4 9.5 8.5 14"/><path d="M4 9.5h10a5.5 5.5 0 0 1 0 11h-3"/>',
    back: '<path d="M20 5H9L3 12l6 7h11z"/><path d="M12 9.5l5 5M17 9.5l-5 5"/>',
    save: '<path d="M7 18.5a4.3 4.3 0 0 1-.4-8.6 5.6 5.6 0 0 1 10.8 1.3 3.7 3.7 0 0 1 .3 7.3z"/><path d="M9.3 13.6l2 2 3.6-3.9"/>',
    offline: '<path d="M7 18.5a4.3 4.3 0 0 1-.4-8.6M10 6.6a5.6 5.6 0 0 1 7.4 4.6 3.7 3.7 0 0 1 2 6.4M4 4l16 16M13 18.5H7"/>',
    phone: '<rect x="7" y="2.8" width="10" height="18.4" rx="2"/><path d="M10.8 18h2.4"/>',
    pin: '<path d="M12 21s-6.5-6-6.5-11a6.5 6.5 0 0 1 13 0c0 5-6.5 11-6.5 11z"/><circle cx="12" cy="10" r="2.4"/>',
    pencil: '<path d="M4 20l1-4.5L16.5 4 20 7.5 8.5 19z"/><path d="M14 6.5l3.5 3.5"/>',
    people: '<circle cx="9" cy="8.5" r="3.2"/><path d="M3 19.5c.4-3.6 2.8-5.5 6-5.5s5.6 1.9 6 5.5M15.5 5.6a3.2 3.2 0 0 1 0 5.9M17.5 14.3c2 .7 3.2 2.5 3.5 5.2"/>'
  };
  /** One drawing, sized by the text around it. name: a key above; an unknown one draws nothing. */
  function icon(name) { return P[name] ? '<svg class="ic" viewBox="0 0 24 24" aria-hidden="true">' + P[name] + "</svg>" : ""; }

  // ---- one way to write a date, on every page: Dec 29 · Tue Dec 29. The year is there only when it could be mistaken:
  //      a day in another year and more than six months off (in December, Jan 20 is next month's) ----
  var MON = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"], DOW = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"];
  function toDate(v) {
    if (v instanceof Date) return v;
    var m = /^(\d{4})-(\d\d)-(\d\d)$/.exec(String(v || ""));                 // a plain day is that day here, never the evening before
    return m ? new Date(Number(m[1]), Number(m[2]) - 1, Number(m[3])) : new Date(v);
  }
  function day(v, withDow) {
    if (!v) return "";
    var d = toDate(v); if (isNaN(d)) return "";
    var now = new Date(), far = d.getFullYear() !== now.getFullYear() && Math.abs(d - now) > 183 * 864e5;
    return (withDow ? DOW[d.getDay()] + " " : "") + MON[d.getMonth()] + " " + d.getDate() + (far ? ", " + d.getFullYear() : "");
  }
  function time(v) {
    var d = toDate(v); if (isNaN(d)) return "";
    var h = d.getHours(), m = d.getMinutes();
    return (h % 12 || 12) + ":" + (m < 10 ? "0" : "") + m + (h < 12 ? " am" : " pm");
  }

  /** Draw html into host, changing only what's different: what someone is typing, what has the keyboard, how far a list is
   *  scrolled and a picture already on screen all stay put, and a bar can move instead of jumping. A thing whose data-…
   *  marks differ is always a new thing (so a tap that is still being handled keeps the marks it was tapped with).
   *  data-fresh: always drawn new (pads, frames, places another script fills). data-of="…": left alone while it's of the same thing. */
  function draw(host, html) {
    var t = document.createElement("template"); t.innerHTML = html;
    kids(host, t.content);
  }
  function marks(el) { var o = "", a = el.attributes; for (var i = 0; i < a.length; i++) if (a[i].name.slice(0, 5) === "data-") o += a[i].name + "=" + a[i].value + "\n"; return o; }
  function sameThing(a, b) {
    if (a.nodeType !== b.nodeType || a.nodeName !== b.nodeName) return false;
    if (a.nodeType !== 1) return true;
    if (a.hasAttribute("data-fresh") || a.nodeName === "CANVAS" || a.nodeName === "IFRAME" || (a.id || "") !== (b.id || "")) return false;
    return marks(a) === marks(b);
  }
  function kids(from, to) {
    var a = from.firstChild, b = to.firstChild, an, bn;
    while (b) {
      bn = b.nextSibling;
      if (!a) from.appendChild(b);
      else {
        an = a.nextSibling;
        if (sameThing(a, b)) one(a, b); else from.replaceChild(b, a);
        a = an;
      }
      b = bn;
    }
    while (a) { an = a.nextSibling; from.removeChild(a); a = an; }
  }
  function fold(a, n) { return n === "open" && a.nodeName === "DETAILS"; }       // once drawn, a fold is opened and closed by whoever is looking, never by a redraw
  function one(a, b) {
    if (a.nodeType !== 1) { if (a.nodeValue !== b.nodeValue) a.nodeValue = b.nodeValue; return; }
    if (a.hasAttribute("data-of")) return;
    var i, n, old = a.attributes, now = b.attributes;
    for (i = old.length - 1; i >= 0; i--) { n = old[i].name; if (!b.hasAttribute(n) && !(n === "src" && a.nodeName === "IMG") && !fold(a, n)) a.removeAttribute(n); }
    for (i = 0; i < now.length; i++) if (a.getAttribute(now[i].name) !== now[i].value && !fold(a, now[i].name)) a.setAttribute(now[i].name, now[i].value);
    if (a.nodeName === "TEXTAREA") { if (a.textContent !== b.textContent) a.textContent = b.textContent; if (a.value !== b.textContent) a.value = b.textContent; return; }
    kids(a, b);
    if (a.nodeName === "INPUT") {
      if (a.type === "checkbox" || a.type === "radio") a.checked = b.hasAttribute("checked");
      else if (a.type !== "file" && a.value !== (b.getAttribute("value") || "")) a.value = b.getAttribute("value") || "";
    } else if (a.nodeName === "SELECT") { for (i = 0; i < a.options.length; i++) if (b.options[i] && b.options[i].hasAttribute("selected")) a.selectedIndex = i; }
  }

  /** Ask before something happens, in the app's own box (it was the browser's grey one, headed with the web address).
   *  ask("Clear this flag? It stays in the history.", { yes: "Clear it" })  gives true or false. The question is the title, the rest goes under it.
   *  type: "Why? (optional)"  adds a line to write on, with those words above it: gives what was typed ("" for nothing), or null for No.
   *  must: true  waits for some words before Yes. no: "Keep it" when Cancel would be the wrong word. */
  function ask(text, o) {
    o = o || {};
    return new Promise(function (done) {
      var m = /^([\s\S]*?\?)\s*([\s\S]*)$/.exec(text) || [text, text, ""], was = document.activeElement, box = document.createElement("div"), typed = !!o.type;
      box.className = "ovl askbox";
      box.innerHTML = '<div class="mdl" role="alertdialog" aria-modal="true" aria-labelledby="askH" aria-describedby="askP"><h3 id="askH"></h3><p class="sub" id="askP"></p>'
        + (typed ? '<label class="lbl" for="askIn"></label><input id="askIn" maxlength="200" autocomplete="off">' : "")
        + '<div class="mdl-btns">' + (o.only ? "" : '<button type="button" class="btn" data-askno="1"></button>') + '<button type="button" class="go" data-askyes="1"' + (o.only ? ' data-askonly="1"' : "") + "></button></div></div>";
      var $ = function (q) { return box.querySelector(q); }, yes = $("[data-askyes]"), no = $("[data-askno]"), field = $("#askIn");
      $("#askH").textContent = m[1]; if (m[2]) $("#askP").textContent = m[2]; else $("#askP").remove();
      yes.textContent = o.yes || "Yes"; if (no) no.textContent = o.no || "Cancel"; if (typed) $("label").textContent = o.type;
      function end(v) { box.remove(); if (was && was.focus && document.contains(was)) was.focus(); done(v); }
      function ready() { yes.disabled = !!(typed && o.must && !field.value.trim()); }
      yes.onclick = function () { end(typed ? field.value.trim() : true); };
      if (no) no.onclick = function () { end(typed ? null : false); };
      if (typed) { field.oninput = ready; field.onkeydown = function (e) { if (e.key === "Enter" && !yes.disabled) { e.preventDefault(); yes.click(); } }; }
      box.addEventListener("keydown", function (e) {                          // the keyboard stays in the box
        if (e.key !== "Tab") return;
        var all = [].filter.call(box.querySelectorAll("input,button"), function (x) { return !x.disabled; }), i = all.indexOf(document.activeElement);
        e.preventDefault(); all[(i + (e.shiftKey ? all.length - 1 : 1)) % all.length].focus();
      });
      ready(); document.body.appendChild(box); (field || yes).focus();
    });
  }
  /** Say something that needs seeing, with one button. */
  function tell(text) { return ask(text, { yes: "OK", only: true }); }

  // ---- a table's small picture (the lists, the Arrow tab, a trip, the lumber page), cut from its own work order page ----
  // The generator draws the whole table in the same place on every sheet. These are shares of the page, so any resolution
  // works. If that place ever moves, change the numbers here and the 2 in snipAt(): no tablet keeps a picture from the old place.
  var SNIP = { x: 483 / 792, y: 136 / 612, w: 268 / 792, h: 195 / 612 };                 // letter pages and the KI pallet sheets (measured on PROJ-00099, 22 Oct)
  var SNIP_WIDE = { x: 12.72 / 17, y: 2.193 / 11, w: 3.72 / 17, h: 2.707 / 11 };         // 11 x 17 pages (27 Dec, from the Production Processor): the same 268 to 195 shape
  /** The window on a page of w by h pixels, in whole pixels, kept inside the page. */
  function snipRect(w, h) {
    var P = w / h > 1.42 ? SNIP_WIDE : SNIP;                                              // letter is 1.29 wide to high, 11 x 17 is 1.55
    var x = Math.round(P.x * w), y = Math.round(P.y * h);
    return { x: x, y: y, w: Math.max(1, Math.min(w - x, Math.round(P.w * w))), h: Math.max(1, Math.min(h - y, Math.round(P.h * h))) };
  }
  /** Where a tablet keeps the picture it cut. The tablet app and the lumber page share them, so both ask here. */
  function snipAt(path) { return "/__sheet-snips-2__/" + encodeURIComponent(path); }

  if (typeof document !== "undefined") {
    var root = document.documentElement, framed = /[?&]embed=1\b/.test(location.search);
    if (framed) root.classList.add("framed");                                 // a page inside the office's or the tablet's frame draws no header of its own
    else if (/\/shop-floor-test\/[^/]*$/.test(location.pathname)) root.classList.add("is-test");      // the test bar takes the top 26px
    // Esc closes the box on top, on every page that has one: a box's own close button does the work
    document.addEventListener("keydown", function (e) {
      if (e.key !== "Escape" || e.defaultPrevented) return;
      var all = document.querySelectorAll(".ovl"), top = all[all.length - 1];
      var b = top && top.querySelector("[data-close]:not(.ovl), [data-d3close], [data-closeviewer]:not(.ovl), [data-flagform='0'], [data-askno], [data-askonly]"); if (b) b.click();
    });
  }
  return { icon: icon, day: day, time: time, draw: draw, ask: ask, tell: tell, snipRect: snipRect, snipAt: snipAt, names: Object.keys(P) };
})();
