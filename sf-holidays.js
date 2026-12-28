/* =====================================================================
   sf-holidays.js — the shop's truck, the table, and the eight holiday looks (25 Dec 2026)
   One file for the tablets (index.html), the floor TV (tv.html) and the office's preview (office.html). It only draws. Which holiday
   is on, and until when, comes from the database (holidays.sql); with no holiday it draws the everyday truck and table.
   Written for the floor TV's older browser too: plain old JavaScript, no arrow functions, no `const`. A page that can't load this
   file, or a browser that can't read it, shows its everyday self. No red anywhere: in the app red reads as something wrong.
     SFHolidays.look(h)              null when h isn't one of the eight; else { name, say, sky }
     SFHolidays.piece(g, h, i, r, onDark)   one piece of confetti, number i, about r across from its middle, at the canvas's 0,0
     SFHolidays.table(h), .truck(h, onDark) the drawings, as HTML
     SFHolidays.tv                   the floor TV: css, dress(), fall(), truck(), finished(), clear()
   ===================================================================== */
var SFHolidays = (function () {
    var rep = function (n, f) { var s = ''; for (var i = 0; i < n; i++)
        s += f(i); return s; };
    var ST = function (x, y, r, c, n) {
        if (n === void 0) { n = 5; }
        var d = '';
        for (var i = 0; i < n * 2; i++) {
            var a = Math.PI * i / n - Math.PI / 2, q = i % 2 ? r * .45 : r;
            d += (i ? 'L' : 'M') + (x + q * Math.cos(a)).toFixed(1) + ' ' + (y + q * Math.sin(a)).toFixed(1);
        }
        return "<path d=\"".concat(d, "z\" fill=\"").concat(c, "\"/>");
    };
    var HP = 'M0-7C-5-17-18-13-16-3-15 5-5 10 0 16 5 10 15 5 16-3 18-13 5-17 0-7z';
    /* each stands on 0,0 and is about 44 tall */
    var ICON = {
        tree: "<path d=\"M-3.5 0h7v-8h-7z\" fill=\"#8A5222\"/><path d=\"M0-46l11 15H-11zM0-37l15 17h-30zM0-26l19 20h-38z\" fill=\"#3C9470\"/><path d=\"M-9-20q9 5 18-2M-13-9q13 6 26-2\" stroke=\"#F0C987\" stroke-width=\"1.6\" fill=\"none\"/><circle cx=\"-6\" cy=\"-29\" r=\"2\" fill=\"#ED5E0F\"/><circle cx=\"5\" cy=\"-24\" r=\"2\" fill=\"#F0A721\"/><circle cx=\"-8\" cy=\"-14\" r=\"2.2\" fill=\"#F0A721\"/><circle cx=\"7\" cy=\"-12\" r=\"2.2\" fill=\"#ED5E0F\"/>".concat(ST(0, -47, 6, '#F0A721')),
        gift: "<path d=\"M-10 0h20v-15h-20z\" fill=\"#ED5E0F\"/><path d=\"M-12-15h24v-5h-24z\" fill=\"#F0A721\"/><path d=\"M-2 0h4v-20h-4z\" fill=\"#FFF4D5\"/><path d=\"M0-20c-9-9-11 0 0 0 11 0 9-9 0 0\" fill=\"none\" stroke=\"#FFF4D5\" stroke-width=\"2.2\"/>",
        party: "<path d=\"M-12 0L0-34 12 0z\" fill=\"#ED5E0F\"/><path d=\"M-9-9l16 4M-6-18l9 3\" stroke=\"#FFF4D5\" stroke-width=\"2.6\"/><circle cy=\"-36\" r=\"4.5\" fill=\"#F0A721\"/>",
        heart: "<g transform=\"translate(0-18)\"><path d=\"".concat(HP, "\" fill=\"#ED5E0F\"/><path d=\"M-10-5c0-4 3-6 6-5\" stroke=\"#FFD9BD\" stroke-width=\"2.4\" fill=\"none\" stroke-linecap=\"round\"/></g>"),
        hat: "<ellipse cy=\"-3\" rx=\"24\" ry=\"4.5\" fill=\"#2B7355\"/><path d=\"M-15-4l2-28h26l2 28z\" fill=\"#3C9470\"/><path d=\"M-14.6-9l.6-7h28l.6 7z\" fill=\"#22283A\"/><path d=\"M-5-17h10v9H-5z\" fill=\"none\" stroke=\"#F0A721\" stroke-width=\"2.6\"/>",
        ears: "<g stroke=\"#181D2E\" stroke-width=\"2\"><path d=\"M-3 0C-14-10-16-34-9-36-2-37 0-14 0 0z\" fill=\"#fff\"/><path d=\"M3 0C14-10 16-34 9-36 2-37 0-14 0 0z\" fill=\"#fff\"/></g><path d=\"M-4-5c-6-9-7-22-5-25 3-1 5 13 5 25zM4-5c6-9 7-22 5-25-3-1-5 13-5 25z\" fill=\"#F6C9A6\"/>",
        egg: "<path d=\"M0 0c-8 0-11-6-11-11 0-7 6-14 11-14s11 7 11 14c0 5-3 11-11 11z\" fill=\"#00B4B2\"/><path d=\"M-10.6-13l5 4 5-4 5 4 5.6-4\" stroke=\"#FFF4D5\" stroke-width=\"2.4\" fill=\"none\"/>",
        basket: "<path d=\"M-17-12a17 24 0 0 1 34 0\" fill=\"none\" stroke=\"#B9803F\" stroke-width=\"3\"/><g transform=\"translate(-9-9) scale(.72)\"><path d=\"M0 0c-8 0-11-6-11-11 0-7 6-14 11-14s11 7 11 14c0 5-3 11-11 11z\" fill=\"#F0A721\"/></g><g transform=\"translate(9-9) scale(.72)\"><path d=\"M0 0c-8 0-11-6-11-11 0-7 6-14 11-14s11 7 11 14c0 5-3 11-11 11z\" fill=\"#ED5E0F\"/></g><g transform=\"translate(0-10) scale(.78)\"><path d=\"M0 0c-8 0-11-6-11-11 0-7 6-14 11-14s11 7 11 14c0 5-3 11-11 11z\" fill=\"#00B4B2\"/></g><path d=\"M-21-14h42l-5 14h-32z\" fill=\"#D9A860\"/><path d=\"M-19-9h38M-17-4h34M-10-14l2 14M0-14v14M10-14l-2 14\" stroke=\"#9A6A30\" stroke-width=\"1.4\"/>",
        pumpkin: "<path d=\"M-2-25c0-5 3-8 7-8l1 3c-3 1-4 2-4 6z\" fill=\"#3C9470\"/><ellipse cx=\"-10\" cy=\"-12\" rx=\"10\" ry=\"12\" fill=\"#D9530B\"/><ellipse cx=\"10\" cy=\"-12\" rx=\"10\" ry=\"12\" fill=\"#D9530B\"/><ellipse cy=\"-12.5\" rx=\"10\" ry=\"13\" fill=\"#F07A2C\"/>",
        jack: "<path d=\"M-2-27c0-5 3-9 8-9l1 3c-3 1-5 3-5 7z\" fill=\"#3C9470\"/><ellipse cx=\"-13\" cy=\"-13\" rx=\"12\" ry=\"13\" fill=\"#D9530B\"/><ellipse cx=\"13\" cy=\"-13\" rx=\"12\" ry=\"13\" fill=\"#D9530B\"/><ellipse cy=\"-14\" rx=\"13\" ry=\"14.5\" fill=\"#F07A2C\"/><path d=\"M-12-16l4-6 4 6zM4-16l4-6 4 6zM-13-10q13 5 26 0-4 8-9 7l-2-3-3 3h-5l-2-3-2 2q-2-3-3-6z\" fill=\"#FFE08A\"/>",
        turkey: "".concat([-64, -42, -21, 0, 21, 42, 64].map(function (a, i) { return "<g transform=\"translate(0-12) rotate(".concat(a, ")\"><path d=\"M-5-8C-8-24-5-32 0-32s8 8 5 24z\" fill=\"").concat(['#ED5E0F', '#F0A721', '#8A5222'][i % 3], "\"/></g>"); }).join(''), "<ellipse cy=\"-11\" rx=\"13\" ry=\"11.5\" fill=\"#8A5222\"/><circle cy=\"-24\" r=\"6.6\" fill=\"#A5672F\"/><circle cx=\"-2.4\" cy=\"-25\" r=\"1.3\" fill=\"#181D2E\"/><circle cx=\"2.4\" cy=\"-25\" r=\"1.3\" fill=\"#181D2E\"/><path d=\"M-2.6-22h5.2L0-18z\" fill=\"#F0A721\"/><path d=\"M1-19c3 2 2 6 0 6s-2-3-1-6z\" fill=\"#ED5E0F\"/><path d=\"M-5 0v-3M5 0v-3\" stroke=\"#F0A721\" stroke-width=\"2.4\"/>"),
        spark: "<path d=\"M0 0v-24\" stroke=\"#C2BAA0\" stroke-width=\"2.2\"/>".concat([0, 30, 60, 90, 120, 150].map(function (a) { return "<path d=\"M0-41v26\" transform=\"rotate(".concat(a, " 0-28)\" stroke=\"").concat(a % 60 ? '#F0A721' : '#FFF4D5', "\" stroke-width=\"1.8\" stroke-linecap=\"round\"/>"); }).join('')),
        coins: "<g fill=\"#F0A721\" stroke=\"#B9750B\" stroke-width=\"1\"><ellipse cy=\"-3\" rx=\"9\" ry=\"3.4\"/><ellipse cy=\"-7\" rx=\"9\" ry=\"3.4\"/><ellipse cy=\"-11\" rx=\"9\" ry=\"3.4\"/></g>",
        star: ST(0, -19, 21, '#FFF4D5') + ST(0, -19, 13, '#F0A721')
    };
    var I = function (k, x, y, s) {
        if (s === void 0) { s = 1; }
        return "<g transform=\"translate(".concat(x, " ").concat(y, ") scale(").concat(s, ")\">").concat(ICON[k], "</g>");
    };
    var LIGHTS = function (x0, x1, y, n, dip, line) { var p = "M".concat(x0, " ").concat(y), o = ''; var w = (x1 - x0) / n; for (var i = 0; i < n; i++) {
        var a = x0 + i * w;
        p += "Q".concat(a + w / 2, " ").concat(y + dip * 2, " ").concat(a + w, " ").concat(y);
        o += "<circle cx=\"".concat((a + w / 2).toFixed(1), "\" cy=\"").concat(y + dip + 1.6, "\" r=\"2.7\" fill=\"").concat(['#ED5E0F', '#F0A721', '#00B4B2'][i % 3], "\"/>");
    } return "<path d=\"".concat(p, "\" fill=\"none\" stroke=\"").concat(line, "\" stroke-width=\"1.3\"/>").concat(o); };
    var FLAGS = function (x0, x1, y, n, c) { return rep(n, function (i) { var w = (x1 - x0) / n, a = x0 + i * w; return "<path d=\"M".concat(a.toFixed(1), " ").concat(y, "h").concat(w.toFixed(1), "l").concat((-w / 2).toFixed(1), " ").concat((w * .85).toFixed(1), "z\" fill=\"").concat(c[i % c.length], "\"/>"); }); };
    /* the year being rung in: from July on, the next one */
    var newYear = function () { var d = new Date(); return d.getFullYear() + (d.getMonth() > 5 ? 1 : 0); };
    var HOL = {
        xmas: { n: 'Christmas', s: 'Merry Christmas', bits: [['flake', '#8E9BBD'], ['star', '#F0A721'], ['tree', '#3C9470'], ['flake', '#5F9FB5'], ['dot', '#ED5E0F']], table: I('tree', 105, 34) + I('gift', 62, 35, .8) + I('gift', 146, 35, .9) + LIGHTS(10, 200, 43, 9, 4, '#F0C987'), truck: LIGHTS(6, 194, 9, 14, 3.4, '#22283A') + I('tree', 213, 32, .62) },
        newyear: { n: 'New Year’s', s: 'Happy New Year', bits: [['ribbon', '#F0A721'], ['paper', '#ED5E0F'], ['star', '#F0A721'], ['ribbon', '#00B4B2'], ['paper', '#C2BAA0']], table: function () { return "<text x=\"105\" y=\"32\" text-anchor=\"middle\" textLength=\"91\" lengthAdjust=\"spacingAndGlyphs\" font-family=\"'Barlow Condensed','Open Sans','Arial Narrow',sans-serif\" font-weight=\"700\" font-size=\"50\" letter-spacing=\"1\" fill=\"#F0A721\">".concat(newYear(), "</text>") + I('party', 40, 35, .86) + I('party', 170, 35, .86); }, truck: I('party', 214, 33, .74) + FLAGS(6, 194, 8, 15, ['#ED5E0F', '#F0A721', '#00B4B2']) },
        valentine: { n: 'Valentine’s Day', s: 'Happy Valentine’s Day', bits: [['heart', '#ED5E0F'], ['heart', '#F0A721'], ['heart', '#F29B6B']], table: I('heart', 105, 34, 1.25) + I('heart', 62, 34, .7) + I('heart', 148, 34, .7), truck: I('heart', 214, 34, .72) + "<g transform=\"translate(219 66) scale(.42)\"><path d=\"".concat(HP, "\" fill=\"#ED5E0F\"/></g>") },
        patrick: { n: 'St. Patrick’s Day', s: 'Happy St. Patrick’s Day', bits: [['clover', '#3C9470'], ['clover', '#57AE88'], ['dot', '#F0A721']], table: I('hat', 105, 35, 1.15) + I('coins', 58, 36) + I('coins', 152, 36), truck: I('hat', 215, 33, .68) },
        easter: { n: 'Easter', s: 'Happy Easter', bits: [['egg', '#00B4B2'], ['egg', '#F0A721'], ['egg', '#F29B6B'], ['egg', '#8E9BBD']], table: I('basket', 105, 35, 1.15) + I('egg', 60, 36, .72) + I('egg', 148, 36, .72), truck: I('ears', 214, 33, .84) },
        july: { n: 'Fourth of July', s: 'Happy Fourth of July', sky: 1, bits: [['star', '#F0A721'], ['line', '#ED5E0F'], ['star', '#8E9BBD'], ['line', '#F0A721'], ['line', '#00B4B2']], table: I('star', 105, 34, 1.1) + I('spark', 58, 35) + I('spark', 152, 35) + FLAGS(10, 200, 42, 13, ['#ED5E0F', '#FFF4D5', '#8E9BBD']), truck: FLAGS(6, 194, 8, 15, ['#ED5E0F', '#C2BAA0', '#5B6A96']) + I('star', 214, 33, .6) },
        halloween: { n: 'Halloween', s: 'Happy Halloween', bits: [['bat', '#22283A'], ['pump', '#ED5E0F'], ['bat', '#4A5270'], ['dot', '#F0A721']], table: I('jack', 105, 36, 1.1) + I('pumpkin', 58, 36, .7) + I('pumpkin', 152, 36, .7), truck: I('jack', 215, 33, .64) },
        thanks: { n: 'Thanksgiving', s: 'Happy Thanksgiving', bits: [['leaf', '#ED5E0F'], ['leaf', '#F0A721'], ['leaf', '#8A5222'], ['leaf', '#C98A2B']], table: I('turkey', 105, 36, 1.05) + I('pumpkin', 56, 36, .66) + I('pumpkin', 154, 36, .66), truck: I('turkey', 214, 33, .72) }
    };
    /* one piece of confetti, about r across from its middle */
    var SHAPE = {
        dot: function (g, r, c) { g.fillStyle = c; g.beginPath(); g.arc(0, 0, r * .5, 0, 7); g.fill(); },
        paper: function (g, r, c) { g.fillStyle = c; g.fillRect(-r * .6, -r * .35, r * 1.2, r * .7); },
        line: function (g, r, c) { g.strokeStyle = c; g.lineWidth = r * .34; g.lineCap = 'round'; g.beginPath(); g.moveTo(-r * .8, 0); g.lineTo(r * .8, 0); g.stroke(); },
        ribbon: function (g, r, c) { g.strokeStyle = c; g.lineWidth = r * .36; g.lineCap = 'round'; g.beginPath(); g.moveTo(-r * 1.5, 0); g.bezierCurveTo(-r * .8, -r * 1.2, -r * .4, r * 1.2, r * .2, 0); g.bezierCurveTo(r * .5, -r * .8, r * .9, -r * .5, r * 1.4, r * .2); g.stroke(); },
        star: function (g, r, c) { g.fillStyle = c; g.beginPath(); for (var i = 0; i < 10; i++) {
            var a = Math.PI * i / 5 - 1.57, q = i % 2 ? r * .45 : r;
            g.lineTo(q * Math.cos(a), q * Math.sin(a));
        } g.fill(); },
        flake: function (g, r, c) { g.strokeStyle = c; g.lineWidth = r * .2; g.lineCap = 'round'; g.beginPath(); for (var i = 0; i < 6; i++) {
            var a = i * Math.PI / 3, x = Math.cos(a), y = Math.sin(a);
            g.moveTo(0, 0);
            g.lineTo(x * r, y * r);
            for (var _i = 0, _a = [-.5, .5]; _i < _a.length; _i++) {
                var s = _a[_i];
                g.moveTo(x * r * .55, y * r * .55);
                g.lineTo(x * r * .55 + Math.cos(a + s) * r * .38, y * r * .55 + Math.sin(a + s) * r * .38);
            }
        } g.stroke(); },
        tree: function (g, r, c) { g.fillStyle = '#8A5222'; g.fillRect(-r * .14, r * .6, r * .28, r * .4); g.fillStyle = c; for (var _i = 0, _a = [[-1, .55], [-.55, .72], [-.05, .9]]; _i < _a.length; _i++) {
            var _b = _a[_i], y = _b[0], w = _b[1];
            g.beginPath();
            g.moveTo(0, y * r);
            g.lineTo(w * r, (y + .72) * r);
            g.lineTo(-w * r, (y + .72) * r);
            g.fill();
        } },
        heart: function (g, r, c) { g.fillStyle = c; g.beginPath(); g.moveTo(0, -r * .35); g.bezierCurveTo(-r * .3, -r, -r * 1.15, -r * .75, -r, -r * .1); g.bezierCurveTo(-r * .9, r * .4, -r * .3, r * .65, 0, r); g.bezierCurveTo(r * .3, r * .65, r * .9, r * .4, r, -r * .1); g.bezierCurveTo(r * 1.15, -r * .75, r * .3, -r, 0, -r * .35); g.fill(); },
        clover: function (g, r, c) { g.strokeStyle = c; g.lineWidth = r * .2; g.beginPath(); g.moveTo(0, 0); g.quadraticCurveTo(r * .1, r * .6, r * .4, r); g.stroke(); for (var _i = 0, _a = [0, 2.09, -2.09]; _i < _a.length; _i++) {
            var a = _a[_i];
            g.save();
            g.rotate(a);
            g.translate(0, -r * .52);
            g.scale(.56, -.56);
            g.rotate(Math.PI);
            SHAPE.heart(g, r, c);
            g.restore();
        } },
        egg: function (g, r, c) { g.fillStyle = c; g.beginPath(); g.moveTo(0, -r); g.bezierCurveTo(r * .65, -r, r * .85, 0, r * .75, r * .35); g.bezierCurveTo(r * .6, r, -r * .6, r, -r * .75, r * .35); g.bezierCurveTo(-r * .85, 0, -r * .65, -r, 0, -r); g.fill(); g.strokeStyle = '#FFF4D5'; g.lineWidth = r * .2; g.beginPath(); g.moveTo(-r * .72, r * .05); g.lineTo(-r * .24, r * .3); g.lineTo(r * .24, r * .05); g.lineTo(r * .72, r * .3); g.stroke(); },
        bat: function (g, r, c) { g.fillStyle = c; g.beginPath(); g.moveTo(0, -r * .3); g.lineTo(r * .18, -r * .55); g.lineTo(r * .28, -r * .2); g.quadraticCurveTo(r * .9, -r * .75, r * 1.5, -r * .3); g.quadraticCurveTo(r * 1.15, -r * .1, r * 1.05, r * .3); g.quadraticCurveTo(r * .7, r * .02, r * .45, r * .35); g.quadraticCurveTo(r * .2, r * .15, 0, r * .6); g.quadraticCurveTo(-r * .2, r * .15, -r * .45, r * .35); g.quadraticCurveTo(-r * .7, r * .02, -r * 1.05, r * .3); g.quadraticCurveTo(-r * 1.15, -r * .1, -r * 1.5, -r * .3); g.quadraticCurveTo(-r * .9, -r * .75, -r * .28, -r * .2); g.lineTo(-r * .18, -r * .55); g.fill(); },
        pump: function (g, r, c) { g.fillStyle = '#3C9470'; g.fillRect(-r * .12, -r * .95, r * .26, r * .4); g.fillStyle = c; for (var _i = 0, _a = [-.42, .42, 0]; _i < _a.length; _i++) {
            var x = _a[_i];
            g.save();
            g.scale(.7, 1);
            g.beginPath();
            g.arc(x * r / .7, 0, r * .66, 0, 7);
            g.fill();
            g.restore();
        } },
        leaf: function (g, r, c) { g.fillStyle = c; g.beginPath(); g.moveTo(0, -r); g.quadraticCurveTo(r * .85, -r * .35, r * .42, r * .35); g.quadraticCurveTo(r * .2, r * .62, 0, r * .68); g.quadraticCurveTo(-r * .2, r * .62, -r * .42, r * .35); g.quadraticCurveTo(-r * .85, -r * .35, 0, -r); g.fill(); g.strokeStyle = '#FFF4D5'; g.lineWidth = r * .12; g.beginPath(); g.moveTo(0, -r * .6); g.lineTo(0, r * 1.05); g.moveTo(0, 0); g.lineTo(r * .3, -r * .25); g.moveTo(0, r * .25); g.lineTo(-r * .3, 0); g.stroke(); }
    };
    var TABLE = "<svg viewBox=\"0 0 210 112\" aria-hidden=\"true\"><ellipse cx=\"105\" cy=\"106\" rx=\"84\" ry=\"5\" fill=\"#0B0D14\" opacity=\".55\"/><g data-p=\"leg\"><path d=\"M34 44h9l-3 60h-6zM167 44h9v60h-6zM62 44h7l-1 48h-5zM141 44h7l-1 48h-5z\" fill=\"#C2BAA0\"/></g><g data-p=\"top\"><path d=\"M30 24h150l22 16H8z\" fill=\"#C4803F\"/><path d=\"M46 28h110M38 34h128\" stroke=\"#9A5E28\" stroke-width=\"1.6\"/><path d=\"M8 40h194v9H8z\" fill=\"#8A5222\"/></g></svg>";
    var WH = function (x) { return "<g class=\"wh\"><circle cx=\"".concat(x, "\" cy=\"91\" r=\"12.5\" fill=\"#22283A\"/><circle cx=\"").concat(x, "\" cy=\"91\" r=\"8\" fill=\"#fff\"/><circle cx=\"").concat(x, "\" cy=\"91\" r=\"2.6\" fill=\"#C2BAA0\"/>").concat([0, 60, 120, 180, 240, 300].map(function (a) { return "<circle cx=\"".concat((x + 5.2 * Math.cos(a * Math.PI / 180)).toFixed(1), "\" cy=\"").concat((91 + 5.2 * Math.sin(a * Math.PI / 180)).toFixed(1), "\" r=\"1.1\" fill=\"#22283A\"/>"); }).join(''), "</g>"); };
    var TRUCK = "<div class=\"trk\"><svg viewBox=\"0 0 270 106\" aria-hidden=\"true\"><path d=\"M8 76h236v7H8z\" fill=\"#22283A\"/><path d=\"M20 83h22l-6 8H24zM112 83h44v9h-44z\" fill=\"#22283A\"/><rect x=\"4\" y=\"6\" width=\"192\" height=\"70\" rx=\"2\" fill=\"#fff\" stroke=\"#181D2E\" stroke-width=\"2.4\"/><path d=\"M36 8v60M68 8v60M100 8v60M132 8v60M164 8v60\" stroke=\"#EAE6DA\" stroke-width=\"1\"/><path d=\"M5.2 69h189.6v5.8H5.2z\" fill=\"#E4DFCF\"/><path d=\"M12 72h176\" stroke=\"#ED5E0F\" stroke-width=\"2.4\" stroke-dasharray=\"7 6\"/><path d=\"M12 5h5M184 5h5\" stroke=\"#F0A721\" stroke-width=\"3\" stroke-linecap=\"round\"/><path d=\"M200 37c0-3 2-5 5-5h16c4 0 6 2 8 6l7 16 18 4c6 1 9 4 9 9v15h-63z\" fill=\"#fff\" stroke=\"#181D2E\" stroke-width=\"2.4\" stroke-linejoin=\"round\"/><path d=\"M208 38h12c2 0 3 1 4 3l6 13h-22z\" fill=\"#AEB4C8\" stroke=\"#181D2E\" stroke-width=\"1.4\" stroke-linejoin=\"round\"/><path d=\"M205 57v22h26V56M209 62h6\" stroke=\"#181D2E\" stroke-width=\"1.4\" fill=\"none\" stroke-linecap=\"round\"/><rect x=\"229\" y=\"42\" width=\"4.5\" height=\"13\" rx=\"1.6\" fill=\"#22283A\"/><path d=\"M200 82h15v8h-15z\" fill=\"#8D93A8\"/><path d=\"M200 86h15\" stroke=\"#22283A\" stroke-width=\"1.2\"/><path d=\"M259 63h4v14h-4z\" fill=\"#22283A\"/><rect x=\"251\" y=\"64\" width=\"6\" height=\"6\" rx=\"1.6\" fill=\"#F0A721\"/><path d=\"M247 82h20v5h-14z\" fill=\"#C2BAA0\"/><path d=\"M218 86a15 15 0 0 1 30 0z\" fill=\"#22283A\"/>".concat(WH(70)).concat(WH(233), "</svg><i></i></div>");
    /* what only the TV has: its colours, the strip along the top (1920 x 130), the photo's corner (stands on 0,0), the bottom edge (1920 x 30) */
    var LEAF = 'M0-16Q14-6 7 6 3 10 0 11-3 10-7 6-14-6 0-16z', BAT = 'M0-5l3-4 2 6Q14-12 24-5 18-2 17 5 11 0 7 6 3 2 0 9-3 2-7 6-11 0-17 5-18-2-24-5-14-12-5-3l2-6z';
    var at = function (x, y, s, b) { return "<g transform=\"translate(".concat(x, " ").concat(y, ") scale(").concat(s, ")\">").concat(b, "</g>"); };
    var P = function (d, c) { return "<path d=\"".concat(d, "\" fill=\"").concat(c, "\"/>"); }, CLOV = function (c) { return [0, 120, 240].map(function (a) { return "<g transform=\"rotate(".concat(a, ") translate(0-9) scale(.62)\"><path d=\"M0 9C-5 2-14-2-12-10-10-16-3-15 0-9 3-15 10-16 12-10 14-2 5 2 0 9z\" fill=\"").concat(c, "\"/></g>"); }).join('') + "<path d=\"M0 0q1 9 6 14\" stroke=\"".concat(c, "\" stroke-width=\"3\" fill=\"none\"/>"); };
    var swag = function (n, y, dip, c, w) { var s = 1920 / n; return "<path d=\"M0 ".concat(y).concat(rep(n, function (i) { return "Q".concat((i + .5) * s, " ").concat(y + dip * 2, " ").concat((i + 1) * s, " ").concat(y); }), "\" fill=\"none\" stroke=\"").concat(c, "\" stroke-width=\"").concat(w, "\"/>"); };
    var on = function (n, k, y, dip, f) { return rep(n * k, function (i) { var s = 1920 / n, u = ((i % k) + .5) / k; return f((Math.floor(i / k) + u) * s, y + dip * 4 * u * (1 - u), i); }); };
    var C3 = ['#ED5E0F', '#F0A721', '#00B4B2'];
    var FAN = function (x, c) { return "<path d=\"M".concat(x - 60, " 0a60 44 0 0 0 120 0z\" fill=\"").concat(c[0], "\"/><path d=\"M").concat(x - 41, " 0a41 30 0 0 0 82 0z\" fill=\"").concat(c[1], "\"/><path d=\"M").concat(x - 21, " 0a21 15 0 0 0 42 0z\" fill=\"").concat(c[2], "\"/>").concat([-36, -12, 12, 36].map(function (a) { return "<path d=\"M".concat(x, " 0L").concat(x + a * 1.35, " ").concat(44 - Math.abs(a) * .42, "\" stroke=\"#0E1730\" stroke-width=\"1.6\" opacity=\".5\"/>"); }).join('')); };
    var DRIFT = function (c, a, b, n) { var s = 1920 / n; return "<path d=\"M0 30V".concat(a).concat(rep(n, function (i) { return "Q".concat((i + .5) * s, " ").concat(i % 2 ? b + 12 : b - 10, " ").concat((i + 1) * s, " ").concat(i % 2 ? a : a + 6); }), "V30z\" fill=\"").concat(c, "\"/>"); };
    var TV = {
        xmas: { bg: '#0F2620', p: '#183A30', l: '#2F5C4C', r: '#234A3D', a: '#F0C987', i: ['tree', 'gift'],
            top: swag(8, 2, 15, '#2B7A57', 13) + swag(8, 2, 15, '#3C9470', 6) + on(8, 7, 8, 15, function (x, y, i) { return "<circle cx=\"".concat(x, "\" cy=\"").concat(y + 7, "\" r=\"6\" fill=\"").concat(C3[i % 3], "\"/>"); }),
            cor: I('tree', -105, 0, 3.3) + I('gift', -38, 0, 1.7) + I('gift', -170, 0, 1.35), edge: DRIFT('#DCE6EE', 14, 6, 8) + DRIFT('#fff', 20, 14, 12), snow: 1 },
        newyear: { bg: '#15141C', p: '#24222D', l: '#45414F', r: '#34313E', a: '#F0A721', i: ['party', 'spark'],
            top: swag(6, 2, 13, '#8D7A4C', 2.5) + on(6, 9, 2, 13, function (x, y, i) { return P("M".concat(x - 14, " ").concat(y, "h28l-14 26z"), ['#F0A721', '#FFF4D5', '#ED5E0F', '#00B4B2'][i % 4]); }),
            cor: function () { return "<text x=\"-120\" y=\"-14\" text-anchor=\"middle\" font-family=\"'Barlow Condensed','Arial Narrow',sans-serif\" font-weight=\"700\" font-size=\"118\" fill=\"#F0A721\" stroke=\"#15141C\" stroke-width=\"10\" paint-order=\"stroke\">".concat(newYear(), "</text>") + I('party', -258, 0, 1.9); }, edge: rep(48, function (i) { return P("M".concat(i * 40 + 8, " ").concat(14 + (i % 3) * 4, "l13-5 3 7-13 5z"), ['#F0A721', '#ED5E0F', '#00B4B2', '#FFF4D5'][i % 4]); }) },
        valentine: { bg: '#2B1624', p: '#3D2236', l: '#64405A', r: '#4D2E45', a: '#F6B48A', i: ['heart', 'heart'],
            top: rep(24, function (i) { var x = 40 + i * 80, h = [10, 20, 14][i % 3]; return "<path d=\"M".concat(x, " 0v").concat(h, "\" stroke=\"#A9738F\" stroke-width=\"2\"/>") + at(x, h + 12, .72, P(HP, ['#ED5E0F', '#F0A721', '#F29B6B'][i % 3])); }),
            cor: I('heart', -100, -2, 3.4) + I('heart', -190, -2, 1.7) + I('heart', -34, -2, 1.4), edge: rep(32, function (i) { return at(30 + i * 60, 18, .5, P(HP, ['#ED5E0F', '#F29B6B', '#F0A721'][i % 3])); }) },
        patrick: { bg: '#0D2B1B', p: '#15412A', l: '#2C6244', r: '#1F4F36', a: '#8FD6A6', i: ['hat', 'coins'],
            top: swag(8, 2, 12, '#2F7D5B', 4) + on(8, 5, 6, 12, function (x, y, i) { return at(x, y + 8, 1, CLOV(i % 2 ? '#57AE88' : '#3C9470')); }),
            cor: I('hat', -112, 0, 3) + I('coins', -32, 0, 2) + I('coins', -196, 0, 1.6), edge: rep(48, function (i) { return at(20 + i * 40, 16, .8, CLOV(i % 2 ? '#2F7D5B' : '#3C9470')); }) },
        easter: { bg: '#272145', p: '#383061', l: '#584E8A', r: '#463D74', a: '#FFE3A3', i: ['egg', 'basket'],
            top: swag(8, 2, 10, '#8E84C4', 2.5) + on(8, 3, 2, 10, function (x, y, i) { return "<g transform=\"translate(".concat(x, " ").concat(y + 30, ")\"><g transform=\"scale(1.05)\">").concat(ICON.egg.replace('#00B4B2', ['#00B4B2', '#F0A721', '#F29B6B', '#9BB4E8'][i % 4]), "</g></g>"); }),
            cor: I('basket', -112, 0, 3.1) + I('egg', -206, 0, 1.7) + I('egg', -24, 0, 1.5), edge: rep(96, function (i) { return "<path d=\"M".concat(i * 20, " 30q3-").concat(14 + (i * 7) % 10, " ").concat(8 - (i % 3) * 7, "-").concat(20 + (i * 5) % 9, "q2 12 8 ").concat(20 + (i * 5) % 9, "z\" fill=\"").concat(i % 2 ? '#57AE88' : '#3C9470', "\"/>"); }) },
        july: { bg: '#101C40', p: '#1A2A58', l: '#354A8A', r: '#25376C', a: '#FFF4D5', i: ['star', 'spark'], sky: 1,
            top: rep(16, function (i) { return FAN(60 + i * 120, i % 2 ? ['#ED5E0F', '#FFF4D5', '#5C7BD0'] : ['#5C7BD0', '#FFF4D5', '#ED5E0F']); }),
            cor: I('spark', -190, 0, 3) + I('spark', -40, 0, 3) + I('star', -115, 0, 3), edge: rep(32, function (i) { return ST(30 + i * 60, 16, 12, i % 2 ? '#FFF4D5' : '#F0A721'); }) },
        halloween: { bg: '#1C1229', p: '#2C1E40', l: '#4F3A6B', r: '#3A2953', a: '#F58A3C', i: ['jack', 'pumpkin'],
            top: rep(14, function (i) { var x = 250 + i * 110, h = [8, 18, 12, 22][i % 4]; return "<path d=\"M".concat(x, " 0v").concat(h, "\" stroke=\"#7C68A0\" stroke-width=\"2\"/>") + at(x, h + 9, 1, i % 3 == 1 ? at(0, 16, .62, ICON.pumpkin) : P(BAT, '#8B74B8')); }) + [0, 1].map(function (k) { return "<g transform=\"".concat(k ? 'translate(1920) scale(-.62 .62)' : 'scale(.62)', "\" opacity=\".7\" stroke=\"#8D7AAE\" stroke-width=\"2\" fill=\"none\"><path d=\"M0 0L150 24M0 0L108 58M0 0L52 92M0 0L14 118\"/><path d=\"M52 8Q44 18 37 20 26 30 18 32 10 40 6 41M98 16Q84 32 70 38 50 52 34 60 18 72 9 80M140 22Q120 44 100 54 70 78 48 86 26 102 13 112\"/></g>"); }).join(''),
            cor: I('jack', -112, 0, 3.2) + I('pumpkin', -32, 0, 1.6) + I('pumpkin', -196, 0, 1.9), edge: rep(24, function (i) { return at(40 + i * 80, 30, .62, ICON.pumpkin); }) },
        thanks: { bg: '#2A1B11', p: '#3F2A1B', l: '#6A4A31', r: '#523824', a: '#F0A721', i: ['turkey', 'pumpkin'],
            top: swag(8, 2, 12, '#8A5222', 4) + on(8, 7, 4, 12, function (x, y, i) { return "<g transform=\"translate(".concat(x, " ").concat(y + 9, ") rotate(").concat((i * 47) % 90 - 45, ") scale(1.15)\">").concat(P(LEAF, ['#ED5E0F', '#F0A721', '#B9702C', '#8E9A3E'][i % 4]), "<path d=\"M0-9V14\" stroke=\"#FFF4D5\" stroke-width=\"1.4\"/></g>"); }),
            cor: I('turkey', -118, 0, 3) + I('pumpkin', -26, 0, 1.5) + I('pumpkin', -218, 0, 1.7), edge: rep(48, function (i) { return "<g transform=\"translate(".concat(20 + i * 40, " 20) rotate(").concat((i * 61) % 180, ") scale(1.05)\">").concat(P(LEAF, ['#B9702C', '#ED5E0F', '#F0A721', '#8A5222'][i % 4]), "</g>"); }) }
    };
    var get = function (x) { return typeof x === 'function' ? x() : x; };
    var look = function (h) { return h && HOL.hasOwnProperty(h) ? { name: HOL[h].n, say: HOL[h].s, sky: !!HOL[h].sky } : null; };
    /* on a dark screen the darkest pieces turn lighter */
    var LIGHT = { '#22283A': '#8B74B8', '#4A5270': '#6F5B96', '#8E9BBD': '#FFFFFF', '#5F9FB5': '#CFE3EC', '#8A5222': '#C98A4B' };
    function piece(g, h, i, r, onDark) { var b = HOL[h].bits[i % HOL[h].bits.length]; SHAPE[b[0]](g, r, onDark && LIGHT[b[1]] || b[1]); }
    var table = function (h) { return look(h) ? TABLE.replace('viewBox="0 0 210 112"', 'class="hs" viewBox="0 -26 210 138"').replace('</svg>', '<g data-p="dec">' + get(HOL[h].table) + '</g></svg>') : TABLE; };
    var truck = function (h, onDark) { var s = look(h) ? TRUCK.replace('</svg>', HOL[h].truck + '</svg>') : TRUCK; return onDark ? s.replace(/#22283A/g, '#7D85A3') : s; };
    /* ===== The floor TV. Behind the numbers: a layer with the strip, the bottom edge and what falls, under the page itself (#app), whose
       panels let a little of it through. On the page: the greeting by the clock, the photo's corner, snow on the panels' tops.
       Every size is in rem, the TV's own unit (1% of the screen's height). ===== */
    var tv = (function () {
        var app = null, back = null, now = null, run = 0, slow = false;
        var px = function (n) { return (n / 10.8).toFixed(2) + 'rem'; }, hex = function (c, a) { var n = parseInt(c.slice(1), 16); return 'rgba(' + (n >> 16) + ',' + (n >> 8 & 255) + ',' + (n & 255) + ',' + a + ')'; };
        var calm = function () { try {
            return !!(window.matchMedia && window.matchMedia('(prefers-reduced-motion: reduce)').matches);
        }
        catch (e) {
            return false;
        } };
        var css = '#hol-back{position:absolute;top:0;left:0;right:0;bottom:0;overflow:hidden;pointer-events:none}#hol-back svg,#hol-back canvas{position:absolute;left:0;width:100%;pointer-events:none}'
            + '.hol-say{flex:1 0 auto;display:flex;align-items:flex-end;justify-content:center;align-self:flex-end;height:' + px(78) + ';margin:0 ' + px(10) + ';white-space:nowrap}.hol-say span{font-weight:700;font-size:' + px(48) + ';line-height:1;margin:0 0 ' + px(10) + ' ' + px(16) + '}.hol-say svg{flex:none;width:' + px(66) + ';height:' + px(78) + ';overflow:visible}'
            + '.hol-cor{position:absolute;right:' + px(10) + ';bottom:0;width:' + px(290) + ';height:' + px(160) + ';overflow:visible;pointer-events:none}#app>.hol-cap{position:absolute;margin:0;height:' + px(26) + ';pointer-events:none}'
            + '#hol-show{position:absolute;top:0;left:0;right:0;bottom:0;overflow:hidden;pointer-events:none;color:#FFF4D5}'
            + '.hol-lane{position:absolute;left:0;right:0;bottom:0;height:' + px(330) + ';border-top:' + px(6) + ' solid;overflow:hidden}.hol-lane .trk{position:absolute;left:0;bottom:' + px(30) + ';width:' + px(690) + ';height:' + px(271) + '}.hol-lane .trk svg{display:block;width:100%;height:100%;overflow:visible}'
            + '@supports ((-webkit-mask-image:url(pd-logo.png)) or (mask-image:url(pd-logo.png))){.hol-lane .trk i{position:absolute;left:15.6%;top:20.8%;width:43%;height:32%;background:#ED5E0F;-webkit-mask:url(pd-logo.png) center/contain no-repeat;mask:url(pd-logo.png) center/contain no-repeat}}.hol-lane .wh{transform-box:fill-box;transform-origin:50% 50%}'
            + '.hol-ban{position:absolute;right:100%;margin-right:' + px(60) + ';top:' + px(52) + ';white-space:nowrap;background:#FFF4D5;color:#181D2E;border-radius:' + px(16) + ';padding:' + px(20) + ' ' + px(40) + ';font-weight:700;font-size:' + px(62) + ';line-height:1.15}.hol-ban:after{content:"";position:absolute;left:100%;top:50%;width:' + px(66) + ';height:' + px(6) + ';background:#FFF4D5}.hol-ban small{display:block;font-size:' + px(42) + ';font-weight:600;color:#575C6E;max-width:' + px(820) + ';overflow:hidden;text-overflow:ellipsis}'
            + '.hol-shade{position:absolute;top:0;left:0;right:0;bottom:0;background:#07080C;opacity:.72}.hol-win{position:absolute;left:25%;width:50%;border:' + px(6) + ' solid;border-radius:' + px(36) + ';padding:' + px(44) + ';text-align:center}.hol-win svg{display:block;width:' + px(500) + ';height:' + px(267) + ';margin:0 auto ' + px(22) + ';overflow:visible}.hol-win svg.hs{height:' + px(329) + '}.hol-win b{display:block;font-size:' + px(130) + ';line-height:1;font-weight:700}.hol-win span{display:block;font-size:' + px(54) + ';font-weight:600;margin-top:' + px(12) + '}.hol-win small{display:block;font-size:' + px(40) + ';color:#C2BAA0}.hol-win em{display:block;font-style:normal;font-weight:700;font-size:' + px(46) + ';margin-top:' + px(10) + '}#hol-show canvas{position:absolute;left:0;top:0;width:100%;height:100%}';
        function colours(h) { var t = TV[h]; return t ? 'html,body{background:' + t.bg + '}#app{background:none}.panel,.home .cap{background:' + hex(t.p, .8) + '}.panel.home,.home .cap{background:' + t.p + '}.home .pic,.track{background:' + t.r + '}.floor .bar{background:' + t.l + '}.coming .ch,.dh{border-color:' + t.l + '}.crow,.row{border-color:' + t.r + '}.hol-say span,.hol-win em{color:' + t.a + '}' : ''; }
        var tint = function () { return TV[now] || { bg: '#181D2E', a: '#ED5E0F' }; };
        function start(el) {
            app = el;
            var s = document.createElement('style');
            s.id = 'hol-css';
            s.appendChild(document.createTextNode(css));
            document.head.appendChild(s);
            var c = document.createElement('style');
            c.id = 'hol-colours';
            document.head.appendChild(c);
            back = document.createElement('div');
            back.id = 'hol-back';
            back.setAttribute('aria-hidden', 'true');
            app.parentNode.insertBefore(back, app);
        }
        /* which holiday; nothing is redrawn unless it changed */
        function set(el, h) {
            if (!app)
                start(el);
            h = look(h) ? h : null;
            if (h === now)
                return false;
            now = h;
            stopFall();
            var t = TV[h];
            document.getElementById('hol-colours').textContent = colours(h);
            back.innerHTML = t ? '<svg viewBox="0 0 1920 130" style="top:0">' + t.top + '</svg><svg viewBox="0 0 1920 30" style="bottom:0">' + t.edge + '</svg>' : '';
            return true;
        }
        /* after every redraw of the page: what sits on it */
        var cap = function (w) { var n = Math.max(2, Math.round(w / 95)), m = Math.max(3, Math.round(w / 48)), s = (w - 44) / (n - 1), q = (w - 16) / m; return '<path d="M8 14Q4 2 22 5' + rep(n - 1, function (i) { return 'Q' + ((i + .5) * s + 22).toFixed(1) + ' ' + (i % 2 ? -3 : 1) + ' ' + ((i + 1) * s + 22).toFixed(1) + ' 5'; }) + 'Q' + (w - 3) + ' 3 ' + (w - 8) + ' 14' + rep(m, function (i) { var x = w - 8 - (i + 1) * q; return 'Q' + (x + q / 2).toFixed(1) + ' ' + [24, 13, 19, 11][i % 4] + ' ' + x.toFixed(1) + ' 13'; }) + 'z" fill="#fff"/>'; };
        function dress() {
            var t = TV[now];
            if (!t || !app)
                return;
            var head = app.querySelector('.head'), clock = app.querySelector('.clock');
            if (head && clock) {
                var g = document.createElement('div'), k = t.i[0], s = (k === 'basket' || k === 'egg' || k === 'coins') ? 1.35 : 1;
                g.className = 'hol-say cond';
                g.innerHTML = '<svg viewBox="-28 -52 56 54" aria-hidden="true"><g transform="scale(' + s + ')">' + ICON[k] + '</g></svg><span>' + HOL[now].s + '</span>';
                head.style.whiteSpace = 'nowrap';
                head.insertBefore(g, clock);
                var sp = g.lastChild;
                var z = 48;
                while (z > 26 && head.scrollWidth > head.clientWidth + 1) {
                    z -= 2;
                    sp.style.fontSize = px(z);
                }
                if (head.scrollWidth > head.clientWidth + 1)
                    head.removeChild(g);
            }
            var pic = app.querySelector('.home .pic');
            if (pic)
                pic.insertAdjacentHTML('beforeend', '<svg class="hol-cor" viewBox="-290 -160 290 160" aria-hidden="true">' + get(t.cor) + '</svg>');
            if (t.snow) {
                var u = app.clientHeight / 1080 || 1, b = app.getBoundingClientRect(), ps = app.querySelectorAll('.panel');
                for (var i = 0; i < ps.length; i++) {
                    if (/floor/.test(ps[i].className))
                        continue;
                    var r = ps[i].getBoundingClientRect(), w = Math.round(r.width / u) + 6;
                    app.insertAdjacentHTML('beforeend', '<svg class="hol-cap" aria-hidden="true" viewBox="0 0 ' + w + ' 26" style="left:' + (r.left - b.left - 3 * u) + 'px;top:' + (r.top - b.top - 9 * u) + 'px;width:' + w * u + 'px">' + cap(w) + '</svg>');
                }
            }
        }
        /* ---- moving things. One canvas at half size; a TV that can't keep up is left still until the page is next opened ---- */
        var R = function (a, b) { return a + Math.random() * (b - a); };
        function canvas(box) { var c = document.createElement('canvas'), g = c.getContext && c.getContext('2d'); if (!g || !window.requestAnimationFrame)
            return null; c.width = 960; c.height = 540; box.appendChild(c); return { c: c, g: g }; }
        function play(box, ms, each, live) {
            var k = canvas(box);
            if (!k)
                return;
            var t0 = Date.now();
            var n = 0, bad = 0;
            (function f() {
                try {
                    var t = Date.now() - t0;
                    if (!live() || t > ms || !k.c.parentNode) {
                        if (k.c.parentNode)
                            k.c.parentNode.removeChild(k.c);
                        return;
                    }
                    if (++n === 30 && t > 3000) {
                        slow = true;
                        k.c.parentNode.removeChild(k.c);
                        return;
                    }
                    k.g.setTransform(.5, 0, 0, .5, 0, 0);
                    k.g.clearRect(0, 0, 1920, 1080);
                    each(k.g, t / 1000);
                    window.requestAnimationFrame(f);
                }
                catch (e) {
                    slow = true;
                    if (k.c.parentNode)
                        k.c.parentNode.removeChild(k.c);
                }
            })();
        }
        function burst(box, groups, ms, live) {
            var h = now, ps = [], PAPER = ['#ED5E0F', '#F0A721', '#00B4B2', '#FFF4D5'];
            groups.forEach(function (o) { for (var i = 0; i < o.n; i++) {
                var a = R(o.a - o.w, o.a + o.w) * Math.PI / 180, v = R(o.v * .45, o.v);
                ps.push({ x: o.x, y: o.y, vx: Math.cos(a) * v, vy: Math.sin(a) * v, r: R(0, 6.3), s: R(-7, 7), f: R(4, 10), w: R(7, 11) * o.z, i: i, d: o.d + R(0, .05), k: R(1.4, 2.2) });
            } });
            play(box, ms, function (g, t) {
                ps.forEach(function (p) {
                    var u = t - p.d;
                    if (u <= 0 || u > 2.6)
                        return;
                    var m = (1 - Math.exp(-p.k * u)) / p.k, y = p.y + p.vy * m + Math.min(420 * u * u, 560 * u);
                    if (y > 1100)
                        return;
                    g.globalAlpha = Math.max(0, Math.min(1, (2.6 - u) * 1.6, (ms / 1000 - t) * 2));
                    g.save();
                    g.translate(p.x + p.vx * m, y);
                    g.rotate(p.r + p.s * u);
                    if (h)
                        piece(g, h, p.i, p.w, 1);
                    else {
                        g.scale(1, Math.cos(u * p.f));
                        g.fillStyle = PAPER[p.i % 4];
                        g.fillRect(-p.w / 2, -p.w / 3, p.w, p.w / 1.5);
                    }
                    g.restore();
                });
            }, live);
        }
        function stopFall() { run++; if (back) {
            var c = back.querySelectorAll('canvas');
            for (var i = 0; i < c.length; i++)
                back.removeChild(c[i]);
        } }
        /* snow, leaves, fireworks… behind the words, now and then */
        function fall(ms) {
            if (!now || !back || slow || calm() || !(ms > 0) || document.hidden)
                return false;
            stopFall();
            var me = run, h = now, live = function () { return me === run; };
            if (HOL[h].sky) {
                var g = [];
                for (var i = 0; i < Math.max(1, Math.round(ms / 800)); i++)
                    g.push({ n: 34, x: R(180, 1740), y: R(120, 540), a: -90, w: 180, v: 760, d: i * .75, z: 2.1 });
                burst(back, g, ms + 1500, live);
                return true;
            }
            var ps = [], still = /leaf|flake|paper|ribbon|star/;
            for (var i = 0; i < 44; i++)
                ps.push({ x: R(0, 1920), d: R(0, ms / 1000 * .55), v: R(130, 230), s: R(11, 22), f: R(.5, 1.2), w: R(20, 60), r: R(0, 6), t: R(-.8, .8), i: i, b: HOL[h].bits[i % HOL[h].bits.length][0] });
            play(back, ms, function (g, e) { var al = Math.max(0, Math.min(1, (ms / 1000 - e) / 1.5)); ps.forEach(function (p) { var u = e - p.d, y = -30 + p.v * u; if (u < 0 || y > 1110)
                return; var spin = still.test(p.b); g.globalAlpha = al; g.save(); g.translate(p.x + Math.sin(u * p.f * 2) * p.w, y); g.rotate(p.b === 'bat' ? Math.sin(u * 3 + p.r) * .25 : p.r * (spin ? 1 : .06) + p.t * u * (spin ? 1 : .12)); piece(g, h, p.i, p.s, 1); g.restore(); }); }, live);
            return true;
        }
        /* ---- the two that come up over the page: one at a time, and gone by themselves ---- */
        var queue = [], busy = false;
        var E = function (s) { return String(s == null ? '' : s).replace(/[&<>"]/g, function (c) { return ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' }[c]); }); };
        var an = function (e, f, ms, o) { if (!e || calm() || typeof e.animate !== 'function')
            return; var x = { duration: ms, easing: 'ease-out', fill: 'backwards' }; for (var k in o || {})
            x[k] = o[k]; try {
            e.animate(f, x);
        }
        catch (z) { } };
        function next() {
            if (busy || !queue.length)
                return;
            busy = true;
            var q = queue.shift(), b = document.createElement('div');
            b.id = 'hol-show';
            b.setAttribute('aria-hidden', 'true');
            app.parentNode.insertBefore(b, app.nextSibling);
            var end = function () { if (b.parentNode)
                b.parentNode.removeChild(b); busy = false; setTimeout(next, 600); };
            try {
                q.show(b, q.ms);
            }
            catch (e) {
                end();
                return;
            }
            setTimeout(end, q.ms);
        }
        var up = function (el, ms, show) { if (!app)
            start(el); if (!(ms > 0) || queue.length > 4)
            return; queue.push({ ms: ms, show: show }); next(); };
        function rollOut(el, words, name, ms) {
            up(el, ms, function (b) {
                var c = tint();
                b.innerHTML = '<div class="hol-lane" style="background:' + c.bg + ';border-color:' + c.a + '">' + truck(now, 1) + '</div>';
                var l = b.firstChild, t = l.firstChild;
                t.insertAdjacentHTML('beforeend', '<div class="hol-ban">' + E(words) + '<small>' + E(name) + '</small></div>');
                var W = b.clientWidth, u = W / 1920, tw = t.offsetWidth, tail = t.lastChild.offsetWidth + 70 * u, x = W - tw - 110 * u;
                t.style.transform = 'translateX(' + x + 'px)';
                if (t.lastChild.offsetWidth + 60 * u > x)
                    t.lastChild.style.fontSize = px(44);
                an(l, [{ transform: 'translateY(102%)' }, { transform: 'none', offset: .05 }, { transform: 'none', offset: .95 }, { transform: 'translateY(102%)' }], ms, { easing: 'linear', fill: 'both' });
                an(t, [{ transform: 'translateX(' + (-tw - 30 * u) + 'px)', easing: 'cubic-bezier(.2,.7,.5,1)' }, { transform: 'translateX(' + (x - 50 * u) + 'px)', offset: .32, easing: 'linear' }, { transform: 'translateX(' + x + 'px)', offset: .7, easing: 'cubic-bezier(.5,0,.8,.5)' }, { transform: 'translateX(' + (W + tail + 20) + 'px)' }], ms, { easing: 'linear', fill: 'both' });
                var w = t.querySelectorAll('.wh');
                for (var i = 0; i < w.length; i++)
                    an(w[i], [{ transform: 'none' }, { transform: 'rotate(5400deg)' }], ms, { easing: 'ease-in-out' });
            });
        }
        function finished(el, id, name, ms) {
            up(el, ms, function (b) {
                var c = tint(), h = now;
                b.innerHTML = '<div class="hol-shade"></div><div class="hol-win" style="background:' + c.bg + ';border-color:' + c.a + '">' + table(h) + '<b class="cond">Finished</b><span>' + E(id) + ' · ' + E(name) + '</span><small>Every piece is through the shop</small>' + (h ? '<em>' + HOL[h].s + '</em>' : '') + '</div>';
                var w = b.lastChild, s = b.firstChild, q = function (k) { return w.querySelector('[data-p=' + k + ']'); }, drop = function (e, d) { return an(e, [{ transform: 'translateY(-90px)', opacity: 0 }, { transform: 'translateY(4px)', opacity: 1, offset: .72 }, { transform: 'none', opacity: 1 }], 440, { delay: d, easing: 'ease-in' }); };
                w.style.top = Math.max(0, (b.clientHeight - w.offsetHeight) / 2) + 'px';
                an(s, [{ opacity: 0 }, { opacity: .72, offset: .07 }, { opacity: .72, offset: .9 }, { opacity: 0 }], ms, { easing: 'linear', fill: 'both' });
                an(w, [{ transform: 'scale(.86)', opacity: 0 }, { transform: 'scale(1.03)', opacity: 1, offset: .07 }, { transform: 'none', opacity: 1, offset: .11 }, { transform: 'none', opacity: 1, offset: .9 }, { transform: 'translateY(-30px)', opacity: 0 }], ms, { fill: 'both' });
                var leg = q('leg');
                if (leg) {
                    leg.style.transformBox = 'fill-box';
                    leg.style.transformOrigin = '50% 100%';
                    an(leg, [{ transform: 'scaleY(0)' }, { transform: 'scaleY(1.06)', offset: .75 }, { transform: 'none' }], 440, { delay: 200 });
                }
                drop(q('top'), 540);
                drop(q('dec'), 960);
                if (slow || calm())
                    return;
                var box = document.createElement('div');
                b.insertBefore(box, w);
                burst(box, h && HOL[h].sky ? [[.2, .3, .8], [.82, .24, 1.2], [.12, .62, 1.6], [.9, .6, 2]].map(function (p) { return ({ n: 36, x: 1920 * p[0], y: 1080 * p[1], a: -90, w: 180, v: 800, d: p[2], z: 2.2 }); }) : [{ n: 70, x: -10, y: 900, a: -58, w: 20, v: 2500, d: .9, z: 2.4 }, { n: 70, x: 1930, y: 900, a: -122, w: 20, v: 2500, d: .9, z: 2.4 }], ms, function () { return !!b.parentNode; });
            });
        }
        return { set: set, dress: dress, fall: fall, truck: rollOut, finished: finished, clear: function () { queue = []; stopFall(); }, now: function () { return now; }, css: css };
    })();
    return { look: look, piece: piece, table: table, truck: truck, tv: tv, keys: ['newyear', 'valentine', 'patrick', 'easter', 'july', 'halloween', 'thanks', 'xmas'] };
})();
