/* SoundSplit icon directions: one geometry library, four art directions.
 * Plain script (no modules) so the same source is inlined into directions.html
 * and evaluated by scripts/gen-directions.mjs to write the .svg files.
 * Grid: 48 x 48 units. Light comes from the top left in every dimensional style.
 * Every animatable part is a <g data-part="..."> so MOTION.md events can drive it.
 */
var SS = (function () {
  'use strict';
  var f = function (n) { return +(+n).toFixed(2); };
  var V = function (name, fb) { return 'var(--' + name + ',' + fb + ')'; };
  var rad = function (d) { return d * Math.PI / 180; };

  /* ---------- geometry primitives ---------- */

  // Continuous-corner rounded rect (squircle-ish): corners start 1.3r from the
  // vertex and pull tight, so the curvature ramps instead of snapping like an arc.
  function sq(x, y, w, h, r) {
    var a = Math.min(r * 1.3, w / 2, h / 2), c = r * 0.22;
    var X = x + w, Y = y + h;
    return 'M' + f(x + a) + ' ' + f(y) + 'H' + f(X - a) +
      'C' + f(X - c) + ' ' + f(y) + ' ' + f(X) + ' ' + f(y + c) + ' ' + f(X) + ' ' + f(y + a) +
      'V' + f(Y - a) +
      'C' + f(X) + ' ' + f(Y - c) + ' ' + f(X - c) + ' ' + f(Y) + ' ' + f(X - a) + ' ' + f(Y) +
      'H' + f(x + a) +
      'C' + f(x + c) + ' ' + f(Y) + ' ' + f(x) + ' ' + f(Y - c) + ' ' + f(x) + ' ' + f(Y - a) +
      'V' + f(y + a) +
      'C' + f(x) + ' ' + f(y + c) + ' ' + f(x + c) + ' ' + f(y) + ' ' + f(x + a) + ' ' + f(y) + 'Z';
  }
  function circ(cx, cy, r) {
    return 'M' + f(cx - r) + ' ' + f(cy) + 'a' + f(r) + ' ' + f(r) + ' 0 1 0 ' + f(2 * r) + ' 0a' + f(r) + ' ' + f(r) + ' 0 1 0 ' + f(-2 * r) + ' 0Z';
  }
  // Keyhole as one outline (round head + flared slot) so it can be an evenodd knockout.
  function keyhole(cx, cy, r, bottom, hw) {
    var a = rad(58), lx = cx - r * Math.cos(a), rx = cx + r * Math.cos(a), yy = cy + r * Math.sin(a);
    return 'M' + f(lx) + ' ' + f(yy) + 'A' + r + ' ' + r + ' 0 1 1 ' + f(rx) + ' ' + f(yy) + 'L' + f(cx + hw) + ' ' + f(bottom) + 'H' + f(cx - hw) + 'Z';
  }
  function pt(cx, cy, r, deg) { return [cx + r * Math.cos(rad(deg)), cy + r * Math.sin(rad(deg))]; }
  function arc(cx, cy, r, a0, a1) {
    var p0 = pt(cx, cy, r, a0), p1 = pt(cx, cy, r, a1);
    var large = Math.abs(a1 - a0) > 180 ? 1 : 0, sweep = a1 > a0 ? 1 : 0;
    return 'M' + f(p0[0]) + ' ' + f(p0[1]) + 'A' + f(r) + ' ' + f(r) + ' 0 ' + large + ' ' + sweep + ' ' + f(p1[0]) + ' ' + f(p1[1]);
  }
  // Arc as cubic segments (for the brush engine).
  function arcSegs(cx, cy, r, a0, a1) {
    var n = Math.max(1, Math.ceil(Math.abs(a1 - a0) / 90)), segs = [], step = (a1 - a0) / n;
    for (var i = 0; i < n; i++) {
      var s = rad(a0 + i * step), e = rad(a0 + (i + 1) * step), k = 4 / 3 * Math.tan((e - s) / 4);
      var p0 = [cx + r * Math.cos(s), cy + r * Math.sin(s)], p3 = [cx + r * Math.cos(e), cy + r * Math.sin(e)];
      segs.push([p0[0], p0[1], p0[0] - k * r * Math.sin(s), p0[1] + k * r * Math.cos(s),
        p3[0] + k * r * Math.sin(e), p3[1] - k * r * Math.cos(e), p3[0], p3[1]]);
    }
    return segs;
  }
  function line(x0, y0, x1, y1) { return [x0, y0, x0 + (x1 - x0) / 3, y0 + (y1 - y0) / 3, x0 + 2 * (x1 - x0) / 3, y0 + 2 * (y1 - y0) / 3, x1, y1]; }

  /* ---------- brush engine (direction C) ----------
   * A broad-nib pen: width depends on stroke direction relative to a fixed nib
   * angle, so every glyph is "written by the same hand". An optional envelope
   * multiplies the width along the stroke (attack -> sustain -> decay).          */
  function sample(segs, per) {
    var pts = [];
    segs.forEach(function (s, si) {
      for (var i = (si ? 1 : 0); i <= per; i++) {
        var t = i / per, u = 1 - t;
        var x = u * u * u * s[0] + 3 * u * u * t * s[2] + 3 * u * t * t * s[4] + t * t * t * s[6];
        var y = u * u * u * s[1] + 3 * u * u * t * s[3] + 3 * u * t * t * s[5] + t * t * t * s[7];
        var dx = 3 * u * u * (s[2] - s[0]) + 6 * u * t * (s[4] - s[2]) + 3 * t * t * (s[6] - s[4]);
        var dy = 3 * u * u * (s[3] - s[1]) + 6 * u * t * (s[5] - s[3]) + 3 * t * t * (s[7] - s[5]);
        if (Math.abs(dx) + Math.abs(dy) < 1e-6) { dx = s[6] - s[0]; dy = s[7] - s[1]; }
        pts.push({ x: x, y: y, a: Math.atan2(dy, dx) });
      }
    });
    var L = 0; pts[0].s = 0;
    for (var i = 1; i < pts.length; i++) { L += Math.hypot(pts[i].x - pts[i - 1].x, pts[i].y - pts[i - 1].y); pts[i].s = L; }
    pts.forEach(function (p) { p.u = L ? p.s / L : 0; p.L = L; });
    return pts;
  }
  function brush(segs, o) {
    o = o || {};
    var nib = rad(o.nib == null ? 24 : o.nib), wMin = o.wMin == null ? 1.3 : o.wMin, wMax = o.wMax == null ? 5.2 : o.wMax;
    var pts = sample(segs, o.per || 28);
    var W = pts.map(function (p) {
      var w = wMin + (wMax - wMin) * Math.abs(Math.sin(p.a - nib));
      if (o.width) w = o.width(p, w);
      return Math.max(0.05, w);
    });
    var Lp = [], Rp = [];
    pts.forEach(function (p, i) {
      var h = W[i] / 2, nx = -Math.sin(p.a), ny = Math.cos(p.a);
      Lp.push([p.x + nx * h, p.y + ny * h]); Rp.push([p.x - nx * h, p.y - ny * h]);
    });
    var cap = function (p, w, from, to) {
      var out = [], n = 8;
      for (var k = 1; k < n; k++) { var t = from + (to - from) * k / n; out.push([p.x + Math.cos(t) * w / 2, p.y + Math.sin(t) * w / 2]); }
      return out;
    };
    var e = pts[pts.length - 1], s0 = pts[0];
    var ring = Lp.concat(cap(e, W[W.length - 1], e.a + Math.PI / 2, e.a - Math.PI / 2))
      .concat(Rp.slice().reverse()).concat(cap(s0, W[0], s0.a - Math.PI / 2, s0.a - 3 * Math.PI / 2));
    return 'M' + ring.map(function (q) { return f(q[0]) + ' ' + f(q[1]); }).join('L') + 'Z';
  }
  function smooth(e0, e1, x) { var t = Math.min(1, Math.max(0, (x - e0) / (e1 - e0))); return t * t * (3 - 2 * t); }
  // Sound envelope as a width multiplier: full at attack, holds, decays to `floor`.
  function envelope(decayFrom, floor) {
    return function (p, w) { return w * (1 - (1 - floor) * Math.pow(smooth(decayFrom, 1, p.u), 0.85)); };
  }

  /* ---------- shared shells ---------- */
  function svg(inner, o) {
    o = o || {};
    var t = o.title ? '<title>' + o.title + '</title>' : '';
    return '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 48 48" width="' + (o.size || 48) + '" height="' + (o.size || 48) + '"' +
      (o.cls ? ' class="' + o.cls + '"' : '') + ' role="img" aria-label="' + (o.title || '') + '">' + t + inner + '</svg>';
  }
  var G = function (part, inner, extra) { return '<g data-part="' + part + '"' + (extra || '') + '>' + inner + '</g>'; };

  // Mono template glyphs shared by A (and reused as menu-bar fallback). currentColor only.
  var TPL = {
    headphones: function () {
      return G('band', '<path d="' + arc(24, 25, 13, 180, 360) + '" fill="none" stroke="currentColor" stroke-width="4.5" stroke-linecap="round"/>') +
        G('cup-l', '<path d="' + sq(5, 23, 12, 19, 5.5) + '" fill="currentColor"/>') +
        G('cup-r', '<path d="' + sq(31, 23, 12, 19, 5.5) + '" fill="currentColor"/>');
    }
  };

  /* =====================================================================
   * A. GLASS CHIME — tiny rendered glass objects with a coloured caustic.
   * ===================================================================== */
  var A = (function () {
    var tones = {
      ind: { hi: ['A-ind-hi', 'rgba(214,217,255,.95)'], lo: ['A-ind-lo', 'rgba(92,96,236,.86)'], deep: ['A-ind-deep', '#312E81'], ca: ['A-ind-ca', '#8B93FF'] },
      clr: { hi: ['A-clr-hi', 'rgba(255,255,255,.96)'], lo: ['A-clr-lo', 'rgba(170,180,200,.72)'], deep: ['A-clr-deep', '#4B5568'], ca: ['A-clr-ca', '#9DBBFF'] },
      grn: { hi: ['A-grn-hi', 'rgba(214,250,226,.96)'], lo: ['A-grn-lo', 'rgba(36,178,92,.9)'], deep: ['A-grn-deep', '#0E5A2A'], ca: ['A-grn-ca', '#5BE08C'] },
      tea: { hi: ['A-tea-hi', 'rgba(205,247,240,.96)'], lo: ['A-tea-lo', 'rgba(18,160,146,.88)'], deep: ['A-tea-deep', '#0B524B'], ca: ['A-tea-ca', '#3FD9C6'] },
      amb: { hi: ['A-amb-hi', '#FFE7A8'], lo: ['A-amb-lo', '#D97706'], deep: ['A-amb-deep', '#7C2D12'], ca: ['A-amb-ca', '#FBBF24'] }
    };
    var c = function (tone, k) { var t = tones[tone][k]; return V(t[0], t[1]); };
    var SPEC = V('A-spec', 'rgba(255,255,255,.95)'), SHADOW = V('A-shadow', 'rgba(20,24,48,.26)');

    function defs(P, list) {
      var d = '<defs>';
      list.forEach(function (tn) {
        d += '<linearGradient id="' + P + tn + 'B" x1="0" y1="0" x2=".55" y2="1">' +
          '<stop offset="0" style="stop-color:' + c(tn, 'hi') + '"/><stop offset="1" style="stop-color:' + c(tn, 'lo') + '"/></linearGradient>' +
          '<linearGradient id="' + P + tn + 'R" x1="0" y1="0" x2="0" y2="1">' +
          '<stop offset="0" style="stop-color:' + SPEC + '"/><stop offset=".42" style="stop-color:' + SPEC + ';stop-opacity:0"/>' +
          '<stop offset=".7" style="stop-color:' + c(tn, 'deep') + ';stop-opacity:0"/><stop offset="1" style="stop-color:' + c(tn, 'deep') + ';stop-opacity:.75"/></linearGradient>';
      });
      d += '<linearGradient id="' + P + 'S" x1="0" y1="0" x2="0" y2="1"><stop offset="0" style="stop-color:' + SPEC + ';stop-opacity:.75"/><stop offset=".5" style="stop-color:' + SPEC + ';stop-opacity:0"/></linearGradient>' +
        '<filter id="' + P + 'blur" x="-50%" y="-50%" width="200%" height="200%"><feGaussianBlur stdDeviation="1.5"/></filter>' +
        '<filter id="' + P + 'soft" x="-20%" y="-20%" width="140%" height="140%"><feGaussianBlur stdDeviation=".35"/></filter>';
      return d + '</defs>';
    }
    // A glass slab: body gradient, top sheen, rim light that turns into a refracted deep edge at the bottom.
    function slab(P, d, tn) {
      return '<path d="' + d + '" fill="url(#' + P + tn + 'B)"/>' +
        '<path d="' + d + '" fill="url(#' + P + 'S)"/>' +
        '<path d="' + d + '" fill="none" stroke="url(#' + P + tn + 'R)" stroke-width="1.1"/>';
    }
    // A glass tube along any path: body, darker underside, specular streak offset toward the light.
    function tube(P, d, tn, w, gid, y0, y1) {
      return '<linearGradient id="' + P + gid + '" gradientUnits="userSpaceOnUse" x1="0" y1="' + f(y0) + '" x2="0" y2="' + f(y1) + '">' +
        '<stop offset="0" style="stop-color:' + c(tn, 'hi') + '"/><stop offset=".55" style="stop-color:' + c(tn, 'lo') + '"/><stop offset="1" style="stop-color:' + c(tn, 'deep') + '"/></linearGradient>' +
        '<path d="' + d + '" fill="none" stroke="url(#' + P + gid + ')" stroke-width="' + w + '" stroke-linecap="round" stroke-linejoin="round"/>' +
        '<path d="' + d + '" fill="none" style="stroke:' + SPEC + '" stroke-opacity=".8" stroke-width="' + f(w * 0.26) + '" stroke-linecap="round" transform="translate(-.35 ' + f(-w * 0.22) + ')" filter="url(#' + P + 'soft)"/>';
    }
    // The signature: a soft contact shadow with a coloured caustic pooled inside it.
    function caustic(P, cx, cy, rx, tn) {
      return G('caustic',
        '<ellipse cx="' + f(cx + 1) + '" cy="' + f(cy) + '" rx="' + f(rx) + '" ry="2.1" style="fill:' + SHADOW + '" filter="url(#' + P + 'blur)"/>' +
        '<ellipse cx="' + f(cx + 2.5) + '" cy="' + f(cy - 0.2) + '" rx="' + f(rx * 0.55) + '" ry="1.15" style="fill:' + c(tn, 'ca') + '" opacity=".85" filter="url(#' + P + 'blur)"/>');
    }
    function spec(cx, cy, rx, ry, rot) {
      return '<ellipse cx="' + cx + '" cy="' + cy + '" rx="' + rx + '" ry="' + ry + '" transform="rotate(' + (rot || -30) + ' ' + cx + ' ' + cy + ')" style="fill:' + SPEC + '" opacity=".9"/>';
    }

    var icons = {
      headphones: function (P) {
        var cup = function (x, side) {
          var pad = side === 'l' ? sq(x + 8.5, 25.5, 6, 14, 2.6) : sq(x - 2.5, 25.5, 6, 14, 2.6);
          return '<path d="' + pad + '" fill="url(#' + P + 'indB)" opacity=".9"/><path d="' + pad + '" style="fill:' + c('ind', 'deep') + '" opacity=".35"/>' +
            slab(P, sq(x, 22, 12, 20, 5.6), 'ind') + spec(x + 3.6, 26, 1.7, 0.9);
        };
        return defs(P, ['ind']) + caustic(P, 24, 43.6, 19, 'ind') +
          G('band', tube(P, arc(24, 25, 13, 180, 360), 'ind', 4.4, 'bt', 9.5, 16)) +
          G('cup-l', cup(5, 'l')) + G('cup-r', cup(31, 'r'));
      },
      laptop: function (P) {
        var screen = sq(9, 10, 30, 22, 3.4), disp = sq(11.6, 12.6, 24.8, 16.8, 1.6);
        var base = 'M7 33.6H41C42.6 33.6 44.6 35 45 36.6C45.2 37.6 44.6 38.4 43.4 38.4H4.6C3.4 38.4 2.8 37.6 3 36.6C3.4 35 5.4 33.6 7 33.6Z';
        return defs(P, ['clr']) +
          '<clipPath id="' + P + 'dc"><path d="' + disp + '"/></clipPath>' +
          caustic(P, 24, 40.6, 21, 'clr') +
          G('screen', slab(P, screen, 'clr') +
            '<path d="' + disp + '" style="fill:' + c('clr', 'deep') + '" opacity=".72"/>' +
            '<g clip-path="url(#' + P + 'dc)"><path d="M14 30L27 12h6L20 30Z" style="fill:' + SPEC + '" opacity=".22"/><path d="M22.5 30L35.5 12h2L24.5 30Z" style="fill:' + SPEC + '" opacity=".14"/></g>') +
          G('base', slab(P, base, 'clr') + '<path d="M20.5 33.8h7c-.4 1-1.1 1.4-2 1.4h-3c-.9 0-1.6-.4-2-1.4Z" style="fill:' + c('clr', 'deep') + '" opacity=".5"/>');
      },
      live: function (P, o) {
        o = o || {};
        var cx = 12.5, cy = 24, R = [10.5, 17.5, 24.5], W = [3.8, 3.5, 3.2];
        var waves = R.map(function (r, i) {
          return G('wave-' + (i + 1), tube(P, arc(cx, cy, r, -41, 41), 'grn', W[i], 'w' + i, cy - r * 0.66, cy + r * 0.66));
        }).join('');
        return defs(P, ['grn']) +
          '<radialGradient id="' + P + 'bead" cx=".36" cy=".32" r=".75"><stop offset="0" style="stop-color:' + SPEC + '"/><stop offset=".35" style="stop-color:' + c('grn', 'hi') + '"/><stop offset=".8" style="stop-color:' + c('grn', 'lo') + '"/><stop offset="1" style="stop-color:' + c('grn', 'deep') + '"/></radialGradient>' +
          G('waves', waves, ' data-cx="' + cx + '" data-cy="' + cy + '"') +
          G('source', '<circle cx="' + cx + '" cy="' + cy + '" r="4.8" fill="url(#' + P + 'bead)"/>' + spec(cx - 1.6, cy - 1.9, 1.3, 0.75));
      },
      lock: function (P, o) {
        o = o || {};
        var y = 30;
        return defs(P, ['clr', 'amb']) +
          '<linearGradient id="' + P + 'pt" gradientUnits="userSpaceOnUse" x1="0" y1="' + (y - 1.8) + '" x2="0" y2="' + (y + 1.8) + '"><stop offset="0" style="stop-color:' + c('clr', 'hi') + '"/><stop offset=".55" style="stop-color:' + c('clr', 'lo') + '"/><stop offset="1" style="stop-color:' + c('clr', 'deep') + '"/></linearGradient>' +
          G('path-in', A.pathHalf(P, 'in', 3, 14)) + G('path-out', A.pathHalf(P, 'out', 34, 45)) +
          G('lock', caustic(P, 24, 41.4, 12, 'amb') +
            G('shackle', tube(P, 'M18.6 24V16.4A5.4 5.4 0 0 1 29.4 16.4V24', 'clr', 3.4, 'sk', 10, 22), ' data-pivot="18.6 24"') +
            G('body', slab(P, sq(13.5, 21.5, 21, 17, 4.6), 'clr') + spec(17.5, 24.4, 2.2, 0.8, -12) +
              G('keyhole', '<path d="' + keyhole(24, 28.4, 2.3, 34.2, 1.7) + '" style="fill:' + c('amb', 'lo') + '"/><path d="' + circ(23.4, 28, 0.8) + '" style="fill:' + c('amb', 'hi') + '" opacity=".9"/>')),
            ' data-cx="24" data-cy="30"');
      },
      mark: function (P) {
        var wave = 'M4 24C6 24 7 12.5 10.5 12.5S14.6 35.5 18 35.5C20.3 35.5 21 24 23.6 24';
        var up = 'M23.6 24C29.2 24 29 12.6 35 12.6H44', dn = 'M23.6 24C29.2 24 29 35.4 35 35.4H44';
        return defs(P, ['clr', 'ind', 'tea']) + caustic(P, 25, 43.6, 19, 'ind') +
          G('path-lower', tube(P, dn, 'tea', 4.4, 'd', 24, 37.6)) +
          G('path-upper', tube(P, up, 'ind', 4.4, 'u', 10.4, 26)) +
          G('wave', tube(P, wave, 'clr', 4.6, 'wv', 10.3, 37.7));
      }
    };
    return {
      key: 'glass', name: 'Glass Chime',
      thesis: 'Every icon is a small piece of glass you could pick up: layered translucent bodies, a rim of light along the top, a refracted deep edge at the bottom. It is the visual twin of the Glass sound palette, so the click you hear when access is granted is the material you see. Sound is light passing through an object, and an app about where sound lands should show that landing physically.',
      signature: 'The caustic. Every object throws a soft contact shadow with a pool of coloured light inside it, in the device\'s own accent, the way real glass focuses light onto a table. Sound itself (the waves) is never an object, so it never casts one.',
      ghost: 0.16,
      pathY: 30,
      pathHalf: function (P, side, xa, xb) {
        var y = 30, d = 'M' + f(xa) + ' ' + y + 'H' + f(xb);
        return '<path d="' + d + '" fill="none" stroke="url(#' + P + 'pt)" stroke-width="3.4" stroke-linecap="round"/>' +
          '<path d="M' + f(xa) + ' ' + (y - 0.75) + 'H' + f(xb) + '" fill="none" style="stroke:' + SPEC + '" stroke-opacity=".75" stroke-width=".9" stroke-linecap="round"/>';
      },
      pathSpan: [3, 45],
      icons: icons,
      template: {
        headphones: TPL.headphones,
        laptop: function () {
          return G('screen', '<path d="' + sq(9, 10, 30, 22, 3.4) + sq(12.6, 13.6, 22.8, 14.8, 1.2).replace(/^M/, 'M') + '" fill="currentColor" fill-rule="evenodd"/>') +
            G('base', '<path d="' + sq(3, 34, 42, 4.6, 2.2) + '" fill="currentColor"/>');
        },
        live: function () {
          var cx = 12.5, cy = 24;
          return G('waves', [10.5, 17.5, 24.5].map(function (r, i) {
            return G('wave-' + (i + 1), '<path d="' + arc(cx, cy, r, -41, 41) + '" fill="none" stroke="currentColor" stroke-width="3.8" stroke-linecap="round"/>');
          }).join(''), ' data-cx="' + cx + '" data-cy="' + cy + '"') + G('source', '<circle cx="' + cx + '" cy="' + cy + '" r="4.6" fill="currentColor"/>');
        },
        lock: function () {
          return G('path-in', '<path d="M3 30H12" stroke="currentColor" stroke-width="3.6" stroke-linecap="round"/>') +
            G('path-out', '<path d="M36 30H45" stroke="currentColor" stroke-width="3.6" stroke-linecap="round"/>') +
            G('lock', G('shackle', '<path d="M18.6 22V16.4A5.4 5.4 0 0 1 29.4 16.4V22" fill="none" stroke="currentColor" stroke-width="3.6" stroke-linecap="round"/>') +
              G('body', '<path d="' + sq(13.5, 21.5, 21, 17, 4.6) + keyhole(24, 28.4, 2.5, 34.4, 2) + '" fill="currentColor" fill-rule="evenodd"/>'));
        },
        mark: function () {
          return '<path d="M4 24C6 24 7 12.5 10.5 12.5S14.6 35.5 18 35.5C20.3 35.5 21 24 23.6 24C29.2 24 29 12.6 35 12.6H44M23.6 24C29.2 24 29 35.4 35 35.4H44" fill="none" stroke="currentColor" stroke-width="4.4" stroke-linecap="round" stroke-linejoin="round"/>';
        }
      }
    };
  })();

  /* =====================================================================
   * B. PUTTY — duotone toy objects; orange always marks where sound is.
   * ===================================================================== */
  var B = (function () {
    var BODY = V('B-body', '#E3DFD6'), BODY2 = V('B-body2', '#D3CEC2'), INK = V('B-ink', '#1E1D1B'), SIG = V('B-sig', '#FF5A1F'), SIGS = V('B-sig-soft', '#FFB592');
    var ink = function (d, w) { return '<path d="' + d + '" fill="none" style="stroke:' + INK + '" stroke-width="' + (w || 2.4) + '" stroke-linecap="round" stroke-linejoin="round"/>'; };
    var body = function (d, alt) { return '<path d="' + d + '" style="fill:' + (alt ? BODY2 : BODY) + '"/>'; };
    var dot = function (cx, cy, r) { return '<circle cx="' + cx + '" cy="' + cy + '" r="' + r + '" style="fill:' + SIG + '"/>'; };
    var icons = {
      headphones: function () {
        var cup = function (x, side) {
          var seam = side === 'l' ? 'M' + (x + 11) + ' 28.5V37.5' : 'M' + (x + 3) + ' 28.5V37.5';
          return body(sq(x, 23, 14, 20.5, 6.6)) + ink(seam) + (side === 'r' ? dot(x + 8.3, 33, 2.5) : '');
        };
        return G('band', '<path d="' + arc(24, 26, 13.6, 180, 360) + '" fill="none" style="stroke:' + BODY2 + '" stroke-width="7" stroke-linecap="round"/>' + ink(arc(24, 26, 10.4, 208, 332))) +
          G('cup-l', cup(3.4, 'l')) + G('cup-r', cup(30.6, 'r'));
      },
      laptop: function () {
        return G('screen', body(sq(8, 8.5, 32, 24, 5.4)) + ink(sq(12.2, 12.7, 23.6, 15.6, 2.2))) +
          G('base', body(sq(3, 33.8, 42, 8, 3.8), true) + ink('M19.5 37.8H28.5') + dot(39.6, 37.8, 1.9));
      },
      live: function () {
        var cx = 11.5, cy = 24;
        return G('waves', [11.5, 18.5, 25.5].map(function (r, i) {
          return G('wave-' + (i + 1), '<path d="' + arc(cx, cy, r, -40, 40) + '" fill="none" style="stroke:' + SIGS + '" stroke-width="5.4" stroke-linecap="round"/>');
        }).join(''), ' data-cx="' + cx + '" data-cy="' + cy + '"') + G('source', dot(cx, cy, 5.4));
      },
      lock: function () {
        return G('path-in', B.pathHalf(null, 'in', 4.5, 13)) + G('path-out', B.pathHalf(null, 'out', 35, 44.5)) +
          G('source', dot(5, 30.5, 3.4)) +
          G('lock', G('shackle', ink('M18 23V16.4A6 6 0 0 1 30 16.4V23', 3.6), ' data-pivot="18 23"') +
            G('body', body(sq(12, 21.5, 24, 19, 6)) + G('keyhole', '<path d="' + keyhole(24, 29.2, 2.6, 35, 1.8) + '" style="fill:' + INK + '"/>')),
            ' data-cx="24" data-cy="31"');
      },
      mark: function () {
        var d = 'M10.4 24C12 24 12.4 13.5 15.2 13.5S18.4 34.5 21 34.5C22.6 34.5 23.2 24 25.2 24C30 24 29.8 13 35 13H43.5M25.2 24C30 24 29.8 35 35 35H43.5';
        return G('wave', '<path d="' + d + '" fill="none" style="stroke:' + BODY2 + '" stroke-width="6.6" stroke-linecap="round" stroke-linejoin="round"/>' + ink('M30 13.4C31.2 13.1 32.5 13 35 13H38M30 34.6C31.2 34.9 32.5 35 35 35H38', 2)) +
          G('source', dot(5.6, 24, 4.2));
      }
    };
    return {
      key: 'putty', name: 'Putty',
      thesis: 'Chunky, soft-cornered objects in a warm putty tone with a crisp ink layer that only draws the mechanism: a seam, a bezel, a hinge, a shackle. It reads like a well-made desk toy, which suits a utility that sits next to you all day and should feel friendly to someone who has never heard the word "output". The fill carries the shape, the ink carries how it works.',
      signature: 'The orange dot. Orange appears in exactly one place per icon and it always means "the sound is here": the status light on the cup that is receiving, the speaker on the laptop base, the source of the waves, and on the lock, the sound waiting at the gate. Nothing else is ever orange.',
      ghost: 0.22,
      pathY: 30.5,
      pathSpan: [4.5, 44.5],
      pathHalf: function (P, side, xa, xb) {
        return '<path d="M' + f(xa) + ' 30.5H' + f(xb) + '" fill="none" style="stroke:' + INK + '" stroke-width="3" stroke-linecap="round"/>';
      },
      icons: icons,
      template: {
        // Duotone collapses to one colour: the body becomes solid, the ink layer becomes a knockout.
        headphones: function (P) {
          return '<defs><mask id="' + P + 'm"><rect width="48" height="48" fill="#fff"/><path d="M14.4 28.5V37.5M33.6 28.5V37.5" stroke="#000" stroke-width="2.4" stroke-linecap="round"/><circle cx="38.9" cy="33" r="3.6" fill="#000"/></mask></defs>' +
            '<g mask="url(#' + P + 'm)">' + G('band', '<path d="' + arc(24, 26, 13.6, 180, 360) + '" fill="none" stroke="currentColor" stroke-width="6" stroke-linecap="round"/>') +
            G('cup-l', '<path d="' + sq(3.4, 23, 14, 20.5, 6.6) + '" fill="currentColor"/>') + G('cup-r', '<path d="' + sq(30.6, 23, 14, 20.5, 6.6) + '" fill="currentColor"/>') + '</g>' +
            '<circle cx="38.9" cy="33" r="2" fill="currentColor"/>';
        },
        laptop: function (P) {
          return '<defs><mask id="' + P + 'm"><rect width="48" height="48" fill="#fff"/><path d="' + sq(12.2, 12.7, 23.6, 15.6, 2.2) + '" fill="none" stroke="#000" stroke-width="2.6"/><path d="M19.5 37.8H28.5" stroke="#000" stroke-width="2.4" stroke-linecap="round"/></mask></defs>' +
            '<g mask="url(#' + P + 'm)"><path d="' + sq(8, 8.5, 32, 24, 5.4) + sq(3, 33.8, 42, 8, 3.8) + '" fill="currentColor"/></g>';
        },
        live: function () {
          var cx = 11.5, cy = 24;
          return G('waves', [11.5, 18.5, 25.5].map(function (r, i) {
            return G('wave-' + (i + 1), '<path d="' + arc(cx, cy, r, -40, 40) + '" fill="none" stroke="currentColor" stroke-width="5" stroke-linecap="round"/>');
          }).join(''), ' data-cx="' + cx + '" data-cy="' + cy + '"') + G('source', '<circle cx="' + cx + '" cy="' + cy + '" r="5.2" fill="currentColor"/>');
        },
        lock: function (P) {
          return '<defs><mask id="' + P + 'm"><rect width="48" height="48" fill="#fff"/><path d="' + keyhole(24, 29.2, 2.8, 35.2, 2) + '"/></mask></defs>' +
            '<circle cx="5" cy="30.5" r="3.4" fill="currentColor"/><path d="M11 30.5H12M36 30.5H44.5" stroke="currentColor" stroke-width="3.2" stroke-linecap="round"/>' +
            '<path d="M18 23V16.4A6 6 0 0 1 30 16.4V23" fill="none" stroke="currentColor" stroke-width="3.8" stroke-linecap="round"/>' +
            '<path d="' + sq(12, 21.5, 24, 19, 6) + '" fill="currentColor" mask="url(#' + P + 'm)"/>';
        },
        mark: function () {
          return '<path d="M10.4 24C12 24 12.4 13.5 15.2 13.5S18.4 34.5 21 34.5C22.6 34.5 23.2 24 25.2 24C30 24 29.8 13 35 13H43.5M25.2 24C30 24 29.8 35 35 35H43.5" fill="none" stroke="currentColor" stroke-width="5.2" stroke-linecap="round" stroke-linejoin="round"/><circle cx="5.6" cy="24" r="4.2" fill="currentColor"/>';
        }
      }
    };
  })();

  /* =====================================================================
   * C. ENVELOPE — broad-nib ink; every main stroke is a sound envelope.
   * ===================================================================== */
  var C = (function () {
    var INK = V('C-ink', '#17171A');
    var fill = function (d, rule) { return '<path d="' + d + '" style="fill:' + INK + '"' + (rule ? ' fill-rule="evenodd"' : '') + '/>'; };
    // Optical sizes: at 16-24 px hairlines would vanish, so the small cut raises the nib minimum.
    var nibs = function (o) { return o && o.small ? { wMin: 2.6, wMax: 5.4 } : { wMin: 1.15, wMax: 5.4 }; };
    function drop(cx, cy, r) { return fill(circ(cx, cy, r)); }
    var icons = {
      headphones: function (P, o) {
        var n = nibs(o);
        // Band: attack at the left cup, long decay into the right cup. Written left to right, like the flow.
        var band = brush(arcSegs(24, 26.5, 13.4, 180, 360), { nib: 24, wMin: n.wMin, wMax: n.wMax + 0.6, per: 30, width: envelope(0.35, o && o.small ? 0.5 : 0.22) });
        var cup = function (x) {
          // A heavy ink drop with a hairline counter: the cushion catches light.
          var body = sq(x, 24, 11.4, 19.4, 5.7);
          var cx = x + 5.7, slit = 'M' + f(cx - 2.6) + ' 29.5C' + f(cx - 3.3) + ' 33 ' + f(cx - 3.1) + ' 36.4 ' + f(cx - 2.2) + ' 38.4C' + f(cx - 2.8) + ' 36 ' + f(cx - 2.9) + ' 32.6 ' + f(cx - 2.6) + ' 29.5Z';
          return fill(body + (o && o.small ? '' : slit), true);
        };
        return G('band', fill(band)) + G('cup-l', cup(5)) + G('cup-r', cup(31.6));
      },
      laptop: function (P, o) {
        var n = nibs(o);
        var r = 4, x0 = 9.5, y0 = 9.5, x1 = 38.5, y1 = 31;
        // Screen: one closed broad-nib loop, verticals heavy, horizontals light.
        var segs = [line(x0, y1 - r, x0, y0 + r)].concat(arcSegs(x0 + r, y0 + r, r, 180, 270), [line(x0 + r, y0, x1 - r, y0)],
          arcSegs(x1 - r, y0 + r, r, 270, 360), [line(x1, y0 + r, x1, y1 - r)], arcSegs(x1 - r, y1 - r, r, 0, 90), [line(x1 - r, y1, x0 + r, y1)], arcSegs(x0 + r, y1 - r, r, 90, 180));
        var screen = brush(segs, { nib: 18, wMin: n.wMin, wMax: n.wMax, per: 14 });
        // Base: the envelope stroke. Ink drop (attack) at the leading end, decays to a hairline.
        var base = brush([line(5.4, 36.8, 44.6, 36.8)], { nib: 18, wMin: 3.8, wMax: 3.8, per: 40, width: envelope(0.18, o && o.small ? 0.4 : 0.12) });
        return G('screen', fill(screen)) + G('base', fill(base) + drop(5.4, 36.8, 2.9));
      },
      live: function (P, o) {
        var n = nibs(o), cx = 11, cy = 24;
        // Each wave is a swell (thin-thick-thin); each one further out is lighter: sound decays with distance.
        var gain = [1, 0.8, 0.62];
        var waves = [10.5, 17.5, 24.5].map(function (r, i) {
          var d = brush(arcSegs(cx, cy, r, -42, 42), { nib: 24, wMin: n.wMin, wMax: n.wMax, per: 22, width: function (p, w) {
            var s = Math.sin(Math.PI * p.u); return Math.max(o && o.small ? 1.4 : 0.5, (n.wMax + 0.4) * gain[i] * Math.pow(s, 0.7));
          } });
          return G('wave-' + (i + 1), fill(d));
        }).join('');
        return G('waves', waves, ' data-cx="' + cx + '" data-cy="' + cy + '"') + G('source', drop(cx, cy, 4.6));
      },
      lock: function (P, o) {
        var n = nibs(o);
        var shackle = brush([line(18.4, 23.5, 18.4, 16.5)].concat(arcSegs(24, 16.5, 5.6, 180, 360), [line(29.6, 16.5, 29.6, 23.5)]), { nib: 24, wMin: n.wMin, wMax: n.wMax - 0.6, per: 16 });
        var bodyD = sq(13.4, 21.6, 21.2, 17.4, 4.2) + keyhole(24, 28.6, 2.5, 34.6, 1.8);
        return G('path-in', C.pathHalf(P, 'in', 3.8, 13.5, o)) + G('path-out', C.pathHalf(P, 'out', 34.5, 45, o)) +
          G('source', drop(3.8, 30.2, 2.7)) +
          G('lock', G('shackle', fill(shackle), ' data-pivot="18.4 23.5"') +
            G('body', fill(bodyD, true) + G('keyhole', '<path d="' + circ(24, 28.8, 1.15) + '" style="fill:' + V('C-key', '#C2410C') + '"/>')),
            ' data-cx="24" data-cy="30.2"');
      },
      mark: function (P, o) {
        var n = nibs(o);
        var waveSegs = [[6.2, 24, 8.2, 24, 9, 12.6, 12.4, 12.6], [12.4, 12.6, 15.8, 12.6, 16.2, 35.4, 19.6, 35.4], [19.6, 35.4, 21.9, 35.4, 22.4, 24, 24.6, 24]];
        var wave = brush(waveSegs, { nib: 24, wMin: n.wMin + 0.6, wMax: n.wMax + 0.6, per: 22 });
        var branch = function (dy) {
          return brush([[24.6, 24, 30, 24, 29.8, 24 + dy, 35.4, 24 + dy], line(35.4, 24 + dy, 45, 24 + dy)], { nib: 24, wMin: n.wMin, wMax: n.wMax, per: 22, width: envelope(0.05, o && o.small ? 0.45 : 0.12) });
        };
        return G('path-upper', fill(branch(-11.4))) + G('path-lower', fill(branch(11.4))) + G('wave', fill(wave)) + G('source', drop(5.4, 24, 3.4));
      }
    };
    return {
      key: 'envelope', name: 'Envelope',
      thesis: 'Drawn with one broad-nib pen held at a fixed 24° angle, so thick and thin are a consequence of direction, not decoration, and every glyph looks written by the same hand. Each main stroke is shaped like a sound: a hard attack, a sustain, a long decay. It gives SoundSplit an editorial, human voice in a category of hairline system glyphs, and it literally draws sound leaving one place and fading toward another.',
      signature: 'The attack-and-decay stroke. Every icon has one stroke that begins in a round ink drop (the source dot, where the pen lands) and thins out in the direction sound travels. Waves get lighter the further they are from the source. Device glyphs carry the envelope in their structure (band, base), never as waves, so they don\'t falsely claim sound.',
      ghost: 0.12,
      pathY: 30.2,
      pathSpan: [3.8, 45],
      pathHalf: function (P, side, xa, xb, o) {
        // One envelope over the full span, cut into halves, so the joined path is seamless.
        var small = o && o.small, X0 = 3.8, X1 = 45;
        var w = function (x) { var u = (x - X0) / (X1 - X0); return 3.6 * (1 - (1 - (small ? 0.45 : 0.14)) * Math.pow(smooth(0.2, 1, u), 0.85)); };
        if (xb - xa < 0.2) return '';
        var segs = [line(xa, 30.2, xb, 30.2)];
        return fill(brush(segs, { nib: 24, wMin: 1, wMax: 1, per: 24, width: function (p) { return w(xa + (xb - xa) * p.u); } }));
      },
      icons: icons,
      template: null // the ink set is already monochrome; the template is the small optical cut in currentColor
    };
  })();

  /* =====================================================================
   * D. GRILLE — solid hardware, perforated where sound passes; sound is samples.
   * ===================================================================== */
  var D = (function () {
    var INK = V('D-ink', '#1C1C1E'), LIT = V('D-lit', 'transparent');
    // Holes are real knockouts (evenodd); a lit layer behind them can fill them with the device colour.
    var holes = function (list, r) { return list.map(function (p) { return circ(p[0], p[1], r); }).join(''); };
    var solid = function (d) { return '<path d="' + d + '" style="fill:' + INK + '" fill-rule="evenodd"/>'; };
    var icons = {
      headphones: function (P, o) {
        var small = o && o.small;
        var cup = function (x) {
          var cx = x + 6, hs = small ? [[cx, 30], [cx, 36]] : [[cx - 2.2, 28.4], [cx + 2.2, 28.4], [cx - 2.2, 32.8], [cx + 2.2, 32.8], [cx - 2.2, 37.2], [cx + 2.2, 37.2]];
          var b = sq(x, 22.5, 12, 20, 5.8);
          return '<path d="' + b + '" style="fill:' + LIT + '"/>' + solid(b + holes(hs, small ? 1.9 : 1.25));
        };
        return G('band', '<path d="' + arc(24, 25, 13, 180, 360) + '" fill="none" style="stroke:' + INK + '" stroke-width="5" stroke-linecap="round"/>') +
          G('cup-l', cup(5)) + G('cup-r', cup(31));
      },
      laptop: function (P, o) {
        var small = o && o.small, hs = [];
        var n = small ? 5 : 9, x0 = small ? 11 : 9.6, step = small ? 6.5 : 3.6;
        for (var i = 0; i < n; i++) hs.push([x0 + i * step, 36.9]);
        // keep the trackpad zone solid in the big cut
        if (!small) hs = hs.filter(function (p) { return Math.abs(p[0] - 24) > 3; }).concat([[6.2, 36.9], [41.8, 36.9]]).filter(function (p) { return p[0] < 43; });
        var screen = sq(9, 9, 30, 23, 3.6) + sq(12.4, 12.4, 23.2, 16.2, 1.4);
        var base = sq(3, 33.6, 42, 6.6, 2.8);
        return G('screen', solid(screen)) + G('base', '<path d="' + base + '" style="fill:' + LIT + '"/>' + solid(base + holes(hs, small ? 1.6 : 1.15)));
      },
      live: function (P, o) {
        var small = o && o.small, cx = 11, cy = 24;
        var specs = small ? [[11, 2, 2.3], [18, 3, 2.2], [25, 3, 2.1]] : [[11, 3, 2.3], [18, 5, 2.05], [25, 7, 1.8]];
        var waves = specs.map(function (s, i) {
          var r = s[0], n = s[1], dots = '';
          for (var k = 0; k < n; k++) { var a = n === 1 ? 0 : -38 + 76 * k / (n - 1); var p = pt(cx, cy, r, a); dots += circ(p[0], p[1], s[2]); }
          return G('wave-' + (i + 1), solid(dots));
        }).join('');
        return G('waves', waves, ' data-cx="' + cx + '" data-cy="' + cy + '"') + G('source', solid(circ(cx, cy, 4.8)));
      },
      lock: function (P, o) {
        return G('path-in', D.pathHalf(P, 'in', 3, 12.5, o)) + G('path-out', D.pathHalf(P, 'out', 35.5, 45, o)) +
          G('lock', G('shackle', '<path d="M18.4 23V16.6A5.6 5.6 0 0 1 29.6 16.6V23" fill="none" style="stroke:' + INK + '" stroke-width="4.6" stroke-linecap="butt"/>', ' data-pivot="18.4 23"') +
            G('body', solid(sq(12.8, 21.4, 22.4, 18, 4) + keyhole(24, 28.4, 2.8, 35, 2)) +
              G('keyhole', '<path d="' + circ(24, 28.6, 1.5) + '" style="fill:' + V('D-key', '#FF9F0A') + '"/>')),
            ' data-cx="24" data-cy="30.4"');
      },
      mark: function (P, o) {
        var small = o && o.small;
        // A sampled waveform: dots on a sine, then the samples divide into two lanes.
        var dots = '', step = small ? 5.4 : 3.4, r0 = small ? 2.5 : 1.95;
        var waveY = function (x) { var t = (x - 4) / 19.6; return 24 - 11.5 * Math.sin(t * Math.PI * 2) * Math.pow(1 - t, 0.25) * (t < 0.04 ? t / 0.04 : 1); };
        for (var x = 4; x <= 22.5; x += step) dots += circ(x, waveY(x), r0);
        var lanes = '', i = 0;
        for (var x2 = 25.4 + (small ? 1.6 : 0); x2 <= 44.5; x2 += step, i++) {
          var k = Math.min(1, (x2 - 24.6) / 11), e = k * k * (3 - 2 * k), rr = r0 * (1 - 0.3 * (x2 - 25) / 20);
          lanes += circ(x2, 24 - 11.4 * e, rr) + circ(x2, 24 + 11.4 * e, rr);
        }
        return G('wave', solid(dots)) + G('lanes', solid(lanes));
      }
    };
    return {
      key: 'grille', name: 'Grille',
      thesis: 'Solid, graphite hardware in the Braun tradition, perforated only where sound actually comes out: the cups, the speaker row along the laptop base. Sound itself is drawn as samples, dots, the way digital audio really is. It gives SoundSplit the identity of a well-built audio instrument rather than a settings panel, and makes "where does the sound come out" visible on every device.',
      signature: 'The perforation. A hole means "sound passes here", and nothing else in the set has one except the keyhole. When a device receives sound its grille fills with the device colour from behind; the waves and the app mark are the same dots set free.',
      ghost: 0.14,
      pathY: 30.4,
      pathSpan: [3, 45],
      pathHalf: function (P, side, xa, xb, o) {
        // Path as a row of samples on a fixed 3.75u lattice, so halves rejoin into one evenly spaced row.
        var d = '';
        for (var x = 3; x <= 45.01; x += 3.5) if (x >= xa - 0.01 && x <= xb + 0.01) d += circ(x, 30.4, 1.45);
        return d ? solid(d) : '';
      },
      icons: icons,
      template: null
    };
  })();

  /* =====================================================================
   * GLASS — the chosen direction, as a material system with three variants.
   * Material is the motion vocabulary:
   *   frost  = blocked / paused       (milk veil + blur of whatever is behind)
   *   tint   = sound present          (accent fills from the source side)
   *   glint  = arrival                (a specular sweep from the side sound came from)
   * One fixed light, top-left. Highlights move only because something moved.
   * Animatable layers carry data-role: tint, milk, blur, sweep, glint, shadow, sblur, ca, spec, fillA, fillB.
   * ===================================================================== */
  var GLASS = (function () {
    var TONE = {
      ind: { hi: ['g-ind-hi', '#AEB3FF'], lo: ['g-ind-lo', '#5A5EF0'], deep: ['g-ind-deep', '#26238A'], ca: ['g-ind-ca', '#7C83FF'] },
      grn: { hi: ['g-grn-hi', '#9AF2B8'], lo: ['g-grn-lo', '#1FAE55'], deep: ['g-grn-deep', '#0B5328'], ca: ['g-grn-ca', '#3FDB7C'] },
      tea: { hi: ['g-tea-hi', '#8CEDE0'], lo: ['g-tea-lo', '#109E8F'], deep: ['g-tea-deep', '#074C45'], ca: ['g-tea-ca', '#2FD3C0'] },
      sil: { hi: ['g-sil-hi', '#DCE3EE'], lo: ['g-sil-lo', '#8592A8'], deep: ['g-sil-deep', '#3A4456'], ca: ['g-sil-ca', '#A9C2EE'] },
      amb: { hi: ['g-amb-hi', '#FFE29A'], lo: ['g-amb-lo', '#E08A00'], deep: ['g-amb-deep', '#7A3A06'], ca: ['g-amb-ca', '#FFC14D'] }
    };
    var tc = function (t, k) { var x = TONE[t][k]; return V(x[0], x[1]); };
    var SPEC = V('g-spec', 'rgba(255,255,255,.96)'), LINE = V('g-line', 'rgba(16,20,40,.16)'), SHADE = V('g-shade', '#0E1426');
    var SHADOW = V('g-shadow', 'rgba(16,20,44,.30)'), MILK = V('g-milk', '#F4F6FA'), DISP = V('g-disp', '#2C3241');

    var VARIANTS = {
      clear: {
        key: 'glass-clear', name: 'Clear',
        body: [V('g-cl-0', 'rgba(255,255,255,.58)'), V('g-cl-1', 'rgba(255,255,255,.10)')],
        tube: [V('g-cl-t0', 'rgba(255,255,255,.75)'), V('g-cl-t1', 'rgba(205,212,228,.35)'), V('g-cl-t2', 'rgba(70,80,104,.45)')],
        tintRest: 0, tintLive: 0.82, shade: 0.26, milkMax: 0.82, blurMax: 2.2, lensBlur: 0.35, caustic: 0.7, rimW: 2,
        thesis: 'Liquid glass with no colour of its own. At rest every object is clear, so the only colour in the menu is sound: the device that is receiving fills with its accent, everything else stays water-clear. It matches macOS 26 most closely and is the purest expression of "colour is earned by sound".',
        signature: 'Lensing. You can see what is behind the glass, displaced by its thickness: the headband through the cups, the path through the lock. Frost hides it; clearing the glass reveals it.'
      },
      frost: {
        key: 'glass-frost', name: 'Frosted',
        body: [V('g-fr-0', 'rgba(255,255,255,.88)'), V('g-fr-1', 'rgba(236,239,246,.66)')],
        tube: [V('g-fr-t0', 'rgba(255,255,255,.95)'), V('g-fr-t1', 'rgba(226,230,240,.8)'), V('g-fr-t2', 'rgba(150,160,182,.7)')],
        tintRest: 0.3, tintLive: 0.86, shade: 0.12, milkMax: 0.9, blurMax: 3, lensBlur: 1.2, caustic: 0.5, rimW: 1.4,
        thesis: 'The chosen direction. Satin, sand-blasted glass with a pastel of each device\'s identity colour. Frost is the resting material, and its density is the state: blocked or paused, the frost densifies and the colour drains to a cool grey; open and flowing, the frost thins and the colour glows through from behind, like light through frosted glass, as bright as the sound is loud.',
        signature: 'The backlight. Colour never sits on the surface; it shines through the frost from behind, so "sound is here" reads as light, and "blocked" reads as a cold, dense pane.'
      },
      jewel: {
        key: 'glass-jewel', name: 'Jewel',
        body: null, // dense coloured glass: the tone itself
        tube: null,
        tintRest: 0.45, tintLive: 1, shade: 0.4, milkMax: 0.75, blurMax: 2.4, lensBlur: 0.6, caustic: 1, rimW: 2,
        thesis: 'Dense, saturated, cast glass, like a boiled sweet or a glass paperweight. Light enters at the top-left and exits through the bottom-right as a bright inner glow, then lands on the table as a coloured pool. The most collectible, most "ours" of the three, and the one with the most presence in the Dock and onboarding.',
        signature: 'The luminous caustic. Light passes through the body and pools on the surface in the object\'s colour; when sound is present the glass glows from inside and the pool brightens with the level.'
      }
    };

    /* ---------- defs ---------- */
    function defs(P, v, tones, extra) {
      var d = '<defs>';
      tones.forEach(function (t) {
        var b0 = v.body ? v.body[0] : tc(t, 'lo'), b1 = v.body ? v.body[1] : tc(t, 'deep');
        d += '<linearGradient id="' + P + 'B' + t + '" x1="0" y1="0" x2=".7" y2="1"><stop offset="0" style="stop-color:' + b0 + '"/><stop offset="1" style="stop-color:' + b1 + '"/></linearGradient>' +
          '<linearGradient id="' + P + 'T' + t + '" x1="0" y1="0" x2=".6" y2="1"><stop offset="0" style="stop-color:' + tc(t, 'hi') + '"/><stop offset="1" style="stop-color:' + tc(t, 'lo') + '"/></linearGradient>';
      });
      d += '<linearGradient id="' + P + 'rim" x1="0" y1="0" x2="1" y2="1">' +
        '<stop offset="0" style="stop-color:' + SPEC + '"/><stop offset=".34" style="stop-color:' + SPEC + ';stop-opacity:0"/>' +
        '<stop offset=".78" style="stop-color:' + SPEC + ';stop-opacity:0"/><stop offset="1" style="stop-color:' + SPEC + ';stop-opacity:.6"/></linearGradient>' +
        '<linearGradient id="' + P + 'shade" x1="0" y1="0" x2="0" y2="1"><stop offset=".55" style="stop-color:' + SHADE + ';stop-opacity:0"/><stop offset="1" style="stop-color:' + SHADE + ';stop-opacity:' + v.shade + '"/></linearGradient>' +
        // Fill-from-source mask: white up to fillA, black from fillB. Static icons are fully filled.
        '<linearGradient id="' + P + 'fg" gradientUnits="userSpaceOnUse" x1="2" y1="0" x2="46" y2="0"><stop data-role="fillA" offset="1" stop-color="#fff"/><stop data-role="fillB" offset="1" stop-color="#000"/></linearGradient>' +
        '<mask id="' + P + 'fill" maskUnits="userSpaceOnUse" x="-4" y="-4" width="56" height="56"><rect x="-4" y="-4" width="56" height="56" fill="url(#' + P + 'fg)"/></mask>' +
        '<linearGradient id="' + P + 'sw" x1="0" y1="0" x2="1" y2="0"><stop offset="0" style="stop-color:' + SPEC + ';stop-opacity:0"/><stop offset=".5" style="stop-color:' + SPEC + ';stop-opacity:.9"/><stop offset="1" style="stop-color:' + SPEC + ';stop-opacity:0"/></linearGradient>' +
        '<filter id="' + P + 'soft" x="-30%" y="-30%" width="160%" height="160%"><feGaussianBlur stdDeviation=".3"/></filter>';
      return d + (extra || '') + '</defs>';
    }

    /* A glass slab. o: { tint, frost, behind (seen-through content, gets frost blur), inner (crisp content under the glass surface), sweep } */
    function slab(P, id, d, t, v, o, box) {
      o = o || {};
      var cid = P + id + 'c', fid = P + id + 'f', frost = o.frost || 0;
      var rect = function (role, fill, op, extra) {
        return '<rect data-role="' + role + '" x="' + box[0] + '" y="' + box[1] + '" width="' + box[2] + '" height="' + box[3] + '" ' + fill + ' opacity="' + op + '"' + (extra || '') + '/>';
      };
      var s = '<clipPath id="' + cid + '"><path d="' + d + '"/></clipPath>';
      if (o.behind) s += '<filter id="' + fid + '" filterUnits="userSpaceOnUse" x="0" y="0" width="48" height="48"><feGaussianBlur data-role="blur" data-max="' + v.blurMax + '" data-min="' + v.lensBlur + '" stdDeviation="' + f(v.lensBlur + frost * (v.blurMax - v.lensBlur)) + '"/></filter>';
      s += '<g data-mat="' + id + '">' + '<path d="' + d + '" fill="url(#' + P + 'B' + t + ')"/>' + '<g clip-path="url(#' + cid + ')">';
      if (o.inner) s += o.inner;
      if (o.behind) s += '<g filter="url(#' + fid + ')" transform="translate(.5 .8)">' + o.behind + '</g>';
      s += rect('milk', 'style="fill:' + MILK + '"', f(frost * v.milkMax), ' data-max="' + v.milkMax + '"');
      s += rect('tint', 'fill="url(#' + P + 'T' + t + ')"', o.tint == null ? v.tintRest : o.tint, ' mask="url(#' + P + 'fill)"');
      if (o.sweep) s += '<rect data-role="sweep" x="' + (box[0] - 8) + '" y="' + (box[1] - 4) + '" width="9" height="' + (box[3] + 8) + '" fill="url(#' + P + 'sw)" opacity="0" transform="skewX(-18)"/>';
      s += '<path d="' + d + '" fill="none" stroke="url(#' + P + 'shade)" stroke-width="3.2"/>' +
        '<path data-role="spec" d="' + d + '" fill="none" stroke="url(#' + P + 'rim)" stroke-width="' + v.rimW + '"/>';
      s += '</g><path d="' + d + '" fill="none" style="stroke:' + LINE + '" stroke-width=".5"/></g>';
      return s;
    }
    /* A glass tube along a path; userSpace gradient across y0..y1 gives the light from above. */
    function tube(P, id, d, t, w, v, o, y0, y1) {
      o = o || {};
      var c0 = v.tube ? v.tube[0] : tc(t, 'hi'), c1 = v.tube ? v.tube[1] : tc(t, 'lo'), c2 = v.tube ? v.tube[2] : tc(t, 'deep');
      var stroke = function (extra, wd, style) { return '<path d="' + d + '" fill="none" ' + style + ' stroke-width="' + f(wd) + '" stroke-linecap="round" stroke-linejoin="round"' + (extra || '') + '/>'; };
      return '<linearGradient id="' + P + id + 'g" gradientUnits="userSpaceOnUse" x1="0" y1="' + f(y0) + '" x2="0" y2="' + f(y1) + '">' +
        '<stop offset="0" style="stop-color:' + c0 + '"/><stop offset=".55" style="stop-color:' + c1 + '"/><stop offset="1" style="stop-color:' + c2 + '"/></linearGradient>' +
        '<linearGradient id="' + P + id + 'tg" gradientUnits="userSpaceOnUse" x1="0" y1="' + f(y0) + '" x2="0" y2="' + f(y1) + '">' +
        '<stop offset="0" style="stop-color:' + tc(t, 'hi') + '"/><stop offset="1" style="stop-color:' + tc(t, 'lo') + '"/></linearGradient>' +
        '<g data-mat="' + id + '">' +
        stroke('', w + 0.6, 'style="stroke:' + LINE + '"') +
        stroke('', w, 'stroke="url(#' + P + id + 'g)"') +
        stroke(' data-role="tint" opacity="' + (o.tint == null ? v.tintRest : o.tint) + '" mask="url(#' + P + 'fill)"', w, 'stroke="url(#' + P + id + 'tg)"') +
        stroke(' transform="translate(.3 ' + f(w * 0.24) + ')" opacity="' + v.shade + '"', w * 0.3, 'style="stroke:' + SHADE + '"') +
        stroke(' data-role="spec" transform="translate(-.3 ' + f(-w * 0.24) + ')" opacity=".9" filter="url(#' + P + 'soft)"', w * 0.26, 'style="stroke:' + SPEC + '"') +
        '</g>';
    }
    /* Contact shadow + coloured caustic. The caustic is light that passed through the glass. */
    function caustic(P, cx, cy, rx, t, v, level) {
      return '<filter id="' + P + 'cb" x="-50%" y="-200%" width="200%" height="500%"><feGaussianBlur data-role="sblur" stdDeviation="1.5"/></filter>' +
        G('caustic',
          '<ellipse data-role="shadow" cx="' + f(cx + 1) + '" cy="' + f(cy) + '" rx="' + f(rx) + '" ry="2" style="fill:' + SHADOW + '" filter="url(#' + P + 'cb)"/>' +
          '<ellipse data-role="ca" cx="' + f(cx + 2.5) + '" cy="' + f(cy - 0.2) + '" rx="' + f(rx * 0.58) + '" ry="1.1" style="fill:' + tc(t, 'ca') + '" opacity="' + f(v.caustic * (level == null ? 1 : level)) + '" filter="url(#' + P + 'cb)"/>',
          ' data-cx="' + f(cx) + '" data-cy="' + f(cy) + '"');
    }
    // A tight catch-light on a corner: a short arc hugging the edge, never a blob.
    function catchLight(x, y, r) {
      return '<path d="M' + f(x) + ' ' + f(y + r) + 'Q' + f(x) + ' ' + f(y) + ' ' + f(x + r) + ' ' + f(y) + '" fill="none" style="stroke:' + SPEC + '" stroke-width=".9" stroke-linecap="round" opacity=".95"/>';
    }

    function make(vk) {
      var v = VARIANTS[vk];
      var icons = {
        headphones: function (P, o) {
          o = o || {};
          var tint = o.tint, band = arc(24, 25, 13, 180, 360);
          var seen = '<path d="' + band + '" fill="none" style="stroke:' + SHADE + '" stroke-opacity=".28" stroke-width="4.4" stroke-linecap="round"/>';
          var cup = function (x, side) {
            var pad = side === 'l' ? [x + 8.4, 25.5, 6.2, 14] : [x - 2.6, 25.5, 6.2, 14];
            return slab(P, 'pad' + side, sq(pad[0], pad[1], pad[2], pad[3], 2.6), 'ind', v, { tint: tint == null ? null : tint }, [pad[0], pad[1], pad[2], pad[3]]) +
              slab(P, 'cup' + side, sq(x, 22, 12, 20, 5.6), 'ind', v, { tint: tint, behind: seen }, [x, 22, 12, 20]) + catchLight(x + 1.9, 23.9, 2.6);
          };
          var glint = '<linearGradient id="' + P + 'gl" gradientUnits="userSpaceOnUse" x1="-14" y1="0" x2="-4" y2="0"><stop offset="0" style="stop-color:' + SPEC + ';stop-opacity:0"/><stop offset=".5" style="stop-color:' + SPEC + '"/><stop offset="1" style="stop-color:' + SPEC + ';stop-opacity:0"/></linearGradient>';
          return defs(P, v, ['ind']) + caustic(P, 24, 43.6, 19, 'ind', v, tint == null ? (v.tintRest ? 1 : 0.6) : 0.4 + tint) +
            G('band', tube(P, 'bt', band, 'ind', 4.4, v, { tint: tint }, 9.5, 16) + glint +
              '<path data-role="glint" d="' + band + '" fill="none" stroke="url(#' + P + 'gl)" stroke-width="2.2" stroke-linecap="round" opacity="0" transform="translate(-.3 -.9)"/>') +
            G('cup-l', cup(5, 'l')) + G('cup-r', cup(31, 'r'));
        },
        laptop: function (P, o) {
          o = o || {};
          var screen = sq(9, 10, 30, 22, 3.4), disp = sq(11.8, 12.8, 24.4, 16.4, 1.5);
          var base = 'M7 33.6H41C42.6 33.6 44.6 35 45 36.6C45.2 37.6 44.6 38.4 43.4 38.4H4.6C3.4 38.4 2.8 37.6 3 36.6C3.4 35 5.4 33.6 7 33.6Z';
          var display = '<path d="' + disp + '" style="fill:' + DISP + '"/><path d="M14 29.2L26.4 12.8h5.4L19.4 29.2Z" style="fill:' + SPEC + '" opacity=".16"/>';
          return defs(P, v, ['sil']) + caustic(P, 24, 40.6, 21, 'sil', v, o.tint == null ? 0.6 : 0.4 + o.tint) +
            G('screen', slab(P, 'scr', screen, 'sil', v, { tint: o.tint, inner: display }, [9, 10, 30, 22]) + catchLight(10.4, 11.4, 2.4)) +
            G('base', slab(P, 'base', base, 'sil', v, { tint: o.tint }, [3, 33.6, 42, 4.8]) +
              '<path d="M20.5 33.8h7c-.4 1-1.1 1.4-2 1.4h-3c-.9 0-1.6-.4-2-1.4Z" style="fill:' + SHADE + '" opacity=".22"/>');
        },
        live: function (P, o) {
          o = o || {};
          var cx = 12.5, cy = 24, R = [10.5, 17.5, 24.5], W = [3.8, 3.5, 3.2], tint = o.tint == null ? v.tintLive : o.tint;
          var waves = R.map(function (r, i) {
            return G('wave-' + (i + 1), tube(P, 'w' + i, arc(cx, cy, r, -41, 41), 'grn', W[i], v, { tint: tint }, cy - r * 0.66, cy + r * 0.66));
          }).join('');
          return defs(P, v, ['grn']) + caustic(P, 24, 43.4, 13, 'grn', v, o.level == null ? 1 : o.level) +
            G('waves', waves, ' data-cx="' + cx + '" data-cy="' + cy + '"') +
            G('source', slab(P, 'bead', circ(cx, cy, 4.9), 'grn', v, { tint: tint }, [cx - 5, cy - 5, 10, 10]) +
              '<path d="' + arc(cx, cy, 3.5, 200, 255) + '" fill="none" style="stroke:' + SPEC + '" stroke-width="1" stroke-linecap="round"/>');
        },
        lock: function (P, o) {
          o = o || {};
          var y = 30, frost = o.frost == null ? 1 : o.frost;
          var pathD = 'M3 ' + y + 'H45';
          var seen = '<path d="M10 ' + y + 'H38" fill="none" style="stroke:' + SHADE + '" stroke-opacity=".55" stroke-width="3.4" stroke-linecap="round"/>';
          return defs(P, v, ['sil', 'amb', 'ind']) +
            G('path', tube(P, 'pt', pathD, 'sil', 3.4, v, { tint: 0 }, y - 1.8, y + 1.8)) +
            G('lock',
              caustic(P, 24, 41.4, 12, 'amb', v, 0.7) +
              G('shackle', tube(P, 'sk', 'M18.6 24V16.4A5.4 5.4 0 0 1 29.4 16.4V24', 'sil', 3.4, v, { tint: 0 }, 10, 22), ' data-pivot="18.6 24"') +
              G('body', slab(P, 'body', sq(13.5, 21.5, 21, 17, 4.6), 'ind', v, { tint: 0, frost: frost, behind: seen, sweep: true }, [13.5, 21.5, 21, 17]) + catchLight(15.2, 23.2, 2.8) +
                G('keyhole', '<path d="' + keyhole(24, 28.4, 2.3, 34.2, 1.7) + '" style="fill:' + tc('amb', 'lo') + '"/><path d="' + arc(24, 28.4, 1.5, 200, 260) + '" fill="none" style="stroke:' + tc('amb', 'hi') + '" stroke-width=".7" stroke-linecap="round"/>')),
              ' data-cx="24" data-cy="30"');
        },
        mark: function (P) {
          var wave = 'M4 24C6 24 7 12.5 10.5 12.5S14.6 35.5 18 35.5C20.3 35.5 21 24 23.6 24';
          var up = 'M23.6 24C29.2 24 29 12.6 35 12.6H44', dn = 'M23.6 24C29.2 24 29 35.4 35 35.4H44';
          return defs(P, v, ['sil', 'ind', 'tea']) + caustic(P, 25, 43.6, 19, 'ind', v, 1) +
            G('path-lower', tube(P, 'd', dn, 'tea', 4.4, v, { tint: 1 }, 24, 37.6)) +
            G('path-upper', tube(P, 'u', up, 'ind', 4.4, v, { tint: 1 }, 10.4, 26)) +
            G('wave', tube(P, 'wv', wave, 'sil', 4.6, v, { tint: vk === 'jewel' ? 0.5 : 0 }, 10.3, 37.7));
        }
      };
      return {
        key: v.key, variant: vk, name: v.name, thesis: v.thesis, signature: v.signature,
        tintRest: v.tintRest, tintLive: v.tintLive, caustic: v.caustic, ghost: 0.22,
        icons: icons, template: A.template
      };
    }
    return { clear: make('clear'), frost: make('frost'), jewel: make('jewel') };
  })();

  var DIRS = [B, C, D]; // parked explorations
  var GLASSES = [GLASS.frost, GLASS.clear, GLASS.jewel]; // owner's pick first
  var ICONS = [
    { key: 'headphones', title: 'Headphones', file: 'device-headphones' },
    { key: 'laptop', title: 'Built-in speakers', file: 'device-builtin' },
    { key: 'live', title: 'Sound is playing', file: 'status-live' },
    { key: 'lock', title: 'Blocked by macOS', file: 'lock' },
    { key: 'mark', title: 'SoundSplit', file: 'app-mark' }
  ];

  function render(dir, icon, o) {
    o = o || {};
    var P = (o.P || dir.key + '-' + icon) + '-';
    var t = ICONS.filter(function (i) { return i.key === icon; })[0];
    var inner;
    if (o.template) {
      if (dir.template) inner = dir.template[icon](P, { small: true });
      else inner = '<g style="--C-ink:currentColor;--D-ink:currentColor;--C-key:currentColor;--D-key:transparent;--D-lit:transparent">' + dir.icons[icon](P, { small: true }) + '</g>';
    } else inner = dir.icons[icon](P, o);
    return svg(inner, { title: t.title, size: o.size, cls: o.cls });
  }

  return { geo: { sq: sq, arc: arc, circ: circ, keyhole: keyhole, f: f }, DIRS: DIRS, GLASSES: GLASSES, ICONS: ICONS, render: render, brush: brush, f: f };
})();
if (typeof module !== 'undefined') module.exports = SS;
