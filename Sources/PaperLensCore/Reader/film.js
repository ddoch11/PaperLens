/* PaperLens summary videos: draws a storyboard (Storyboard.swift) as a 1920 x 1080 picture for any moment.
   `Film.open` builds every scene once; `Film.seek(t)` only sets places, sizes and opacities from `t`, so the frames
   can be made in any order and by several pages at once (FilmRenderer.swift). The storyboard comes from an agent that
   read a text from the web: words are set as text, formulas go through KaTeX, curves through a small parser. */
(function () {
  'use strict';

  const W = 1920, H = 1080;
  const TOP = 190, BOTTOM = 812;                       // where a scene stands: under its heading, over the caption
  const INK = '#23262d', GREY = '#b4b7bd';
  const COLORS = { blue: '#1f4f7d', green: '#1d7a4e', gold: '#96620a', red: '#b8432b', purple: '#66408f', teal: '#0e7169' };
  const NAMES = Object.keys(COLORS);
  const INKS = {};                                     // \blue{...} in a formula (without the "#", which would name an argument)
  NAMES.forEach(function (n) { INKS['\\' + n] = '\\textcolor{' + COLORS[n].slice(1) + '}{#1}'; });
  const $ = function (id) { return document.getElementById(id); };
  const film = $('film');

  let scenes = [];
  let duration = 0;
  let zoom = 1;                                        // points of the web view per pixel of the picture
  let figures = {};                                    // id -> { label, plate(), width, height }
  let shown = null;
  let watcher = null;                                  // tells whether a moment looks different from the last one
  let problems = [];
  let building = null;                                 // number of the scene that is being built

  /* ---------- small tools ---------- */

  function el(tag, cls, parent) {
    const e = document.createElement(tag);
    if (cls) e.className = cls;
    if (parent) parent.appendChild(e);
    return e;
  }
  function svg(tag, attrs, parent) {
    const e = document.createElementNS('http://www.w3.org/2000/svg', tag);
    Object.keys(attrs || {}).forEach(function (k) { e.setAttribute(k, attrs[k]); });
    if (parent) parent.appendChild(e);
    return e;
  }
  /// Something that cannot be drawn as it is: the scene is written again or left out (Storyboard.Problem).
  function complain(text) {
    if (!problems.some(function (p) { return p.text === text && p.scene === building; })) problems.push({ scene: building, text: building == null ? text : '장면 ' + (building + 1) + ': ' + text, drops: true });
  }
  const clamp = function (x) { return x < 0 ? 0 : x > 1 ? 1 : x; };
  const out = function (p) { return 1 - Math.pow(1 - p, 3); };
  const both = function (p) { return p < 0.5 ? 4 * p * p * p : 1 - Math.pow(-2 * p + 2, 3) / 2; };
  const span = function (t, from, length, ease) { return (ease || out)(clamp((t - from) / length)); };
  const mix = function (a, b, p) { return a + (b - a) * p; };
  function mixColor(a, b, p) {
    const n = function (c) { return [1, 3, 5].map(function (i) { return parseInt(c.substr(i, 2), 16); }); };
    const x = n(a), y = n(b);
    return 'rgb(' + x.map(function (v, i) { return Math.round(mix(v, y[i], p)); }).join(',') + ')';
  }
  const color = function (name, i) { return COLORS[name] || COLORS[NAMES[(i || 0) % NAMES.length]]; };
  /// Place of an element in the picture's own pixels.
  function box(e) {
    const r = e.getBoundingClientRect(), f = film.getBoundingClientRect();
    return { x: (r.left - f.left) / zoom, y: (r.top - f.top) / zoom, w: r.width / zoom, h: r.height / zoom };
  }

  /* ---------- words and formulas ---------- */

  function math(tex, into, display) {
    const options = {
      displayMode: !!display, strict: false, throwOnError: true, maxExpand: 500, output: 'html',
      // \part{1}{...}: a piece of the formula that can be pointed at.
      macros: Object.assign({ '\\part': '\\htmlClass{pt pt#1}{#2}' }, INKS),
      trust: function (c) { return c.command === '\\htmlClass'; },
    };
    try { window.katex.render(tex, into, options); } catch (e) {
      complain('수식을 그릴 수 없다: ' + tex + ' (' + String(e.message).slice(0, 120) + ')');
      into.textContent = tex;
    }
    return into;
  }
  /// "[blue:입력]은 $x$다": coloured words and formulas in a line of text. The colour of a mark that has no end is left out, never its words.
  function rich(into, text) {
    const re = /\[(blue|green|gold|red|purple|teal):|\$([^$]+)\$/g;
    let last = 0, m;
    text = String(text == null ? '' : text);
    while ((m = re.exec(text))) {
      plain(into, text.slice(last, m.index));
      last = re.lastIndex;
      if (m[2]) { math(m[2], el('span', 'm', into)); continue; }
      const end = closing(text, last);
      if (!end) continue;
      rich(el('span', m[1], into), text.slice(last, end[0]));
      last = re.lastIndex = end[1];
    }
    plain(into, text.slice(last));
    return into;
  }
  /// Where the words of a mark end that begin at `from`, and where the text goes on. There may be brackets among them: "[blue:[0, 1, 0]]",
  /// "[blue:[0, 1)]", "[blue:$x_{[1]}$]".
  function closing(text, from) {
    const open = [];
    for (let i = from; i < text.length; i++) {
      const c = text[i];
      if (c === '$') { const end = text.indexOf('$', i + 1); if (end > 0) i = end; }
      else if (c === '[' || c === '(') open.push(c);
      else if (c === ')') open.pop();
      else if (c === ']') { if (!open.length) return [i, i + 1]; open.pop(); }
    }
    // One bracket too few: "[blue:[0, 1, 0]에".
    const first = text.indexOf(']', from);
    if (first < 0) return null;
    return text.slice(from, first).indexOf('[') < 0 ? [first, first + 1] : [first + 1, first + 1];
  }
  /// Letters that a font has only as tiny signs ("λₜ") are set as an index.
  function plain(into, text) {
    text.split(/([\u00b2\u00b3\u00b9\u02b0-\u02b8\u02e1-\u02e3\u2070-\u207f\u1d2c-\u1d61]+|[\u2080-\u209c\u1d62-\u1d6a\u2c7c]+)/).forEach(function (part, i) {
      if (!part) return;
      if (i % 2) el(/^[\u2080-\u209c\u1d62-\u1d6a\u2c7c]/.test(part) ? 'sub' : 'sup', '', into).textContent = part.normalize('NFKC');
      else into.appendChild(document.createTextNode(part));
    });
  }

  /// A caption: one line, or two that break where the voice takes a breath.
  function caption(text) {
    const probe = rich(el('div', '', $('caption')), text);
    probe.style.whiteSpace = 'nowrap';
    const wide = probe.offsetWidth, room = $('caption').clientWidth;
    probe.style.whiteSpace = '';
    if (wide <= room) { probe.remove(); return probe; }
    // Places after a comma or a full stop, outside of colours and formulas.
    const stops = [-1, text.length];
    for (let i = 0; i < text.length; i++) if (/[,.?!]/.test(text[i]) && text[i + 1] === ' ') stops.push(i);
    const roomy = function (i) { return stops.every(function (s) { return s === i || Math.abs(s - i) > 7; }); };
    let depth = 0, inMath = false, best = null;
    for (let i = 0; i < text.length - 2; i++) {
      const c = text[i];
      if (c === '$') inMath = !inMath;
      else if (!inMath && c === '[') depth++;
      else if (!inMath && c === ']') depth--;
      if (inMath || depth || !/[,.?!]/.test(c) || text[i + 1] !== ' ' || (c === ',' && !roomy(i))) continue;
      const share = (i + 1) / text.length, off = Math.abs(share - 0.5) - (c === ',' ? 0 : 0.06);
      if (share > 0.24 && share < 0.76 && (!best || off < best.off)) best = { at: i + 1, off: off };
    }
    if (best) {
      probe.replaceChildren();
      [text.slice(0, best.at), text.slice(best.at + 1)].forEach(function (half) { rich(el('div', '', probe), half); });
    }
    probe.remove();
    return probe;
  }

  /// Functions of x for curves: numbers, x, + - * / ^, brackets and the functions below. Nothing is evaluated as code.
  const FUNCTIONS = {
    exp: Math.exp, log: Math.log, log2: Math.log2, log10: Math.log10, sqrt: Math.sqrt, abs: Math.abs, sin: Math.sin, cos: Math.cos, tan: Math.tan,
    tanh: Math.tanh, sigmoid: function (x) { return 1 / (1 + Math.exp(-x)); }, relu: function (x) { return Math.max(0, x); },
    min: Math.min, max: Math.max, pow: Math.pow,
  };
  function formula(source) {
    const s = String(source).replace(/\s+/g, '').replace(/\*\*/g, '^');
    let i = 0;
    const fail = function () { throw new Error('"' + s.slice(i, i + 12) + '"'); };
    const eat = function (c) { if (s[i] === c) { i++; return true; } return false; };
    function sum() {
      let a = product();
      for (;;) {
        if (eat('+')) { const l = a, r = product(); a = function (x) { return l(x) + r(x); }; }
        else if (eat('-')) { const l = a, r = product(); a = function (x) { return l(x) - r(x); }; }
        else return a;
      }
    }
    function product() {
      let a = sign();
      for (;;) {
        if (eat('*')) { const l = a, r = sign(); a = function (x) { return l(x) * r(x); }; }
        else if (eat('/')) { const l = a, r = sign(); a = function (x) { return l(x) / r(x); }; }
        else return a;
      }
    }
    function sign() { if (eat('-')) { const a = sign(); return function (x) { return -a(x); }; } return power(); }
    function power() { const a = atom(); if (!eat('^')) return a; const b = sign(); return function (x) { return Math.pow(a(x), b(x)); }; }
    function atom() {
      let m;
      if (eat('(')) { const a = sum(); if (!eat(')')) fail(); return a; }
      if ((m = /^\d*\.?\d+(e[-+]?\d+)?/i.exec(s.slice(i)))) { i += m[0].length; const v = parseFloat(m[0]); return function () { return v; }; }
      if ((m = /^[a-z]\w*/i.exec(s.slice(i)))) {
        i += m[0].length;
        const name = m[0].toLowerCase();
        if (eat('(')) {
          const f = Object.prototype.hasOwnProperty.call(FUNCTIONS, name) ? FUNCTIONS[name] : fail(), args = [sum()];
          while (eat(',')) args.push(sum());
          if (!eat(')')) fail();
          return function (x) { return f.apply(null, args.map(function (a) { return a(x); })); };
        }
        if (name === 'x') return function (x) { return x; };
        if (name === 'pi') return function () { return Math.PI; };
        if (name === 'e') return function () { return Math.E; };
      }
      return fail();
    }
    const f = sum();
    if (i < s.length) fail();
    return f;
  }

  /* ---------- a scene ---------- */

  /// `spec`: the scene of the storyboard. `time`: when it and each of its beats start and end.
  function Scene(spec, time) {
    const me = this;
    this.spec = spec;
    this.time = time;
    this.root = el('div', 'scene', $('scenes'));
    this.tracks = [];
    this.starts = time.beats.map(function (b) { return b.start; });
    this.focus = spec.beats.map(function (b) { return (b.focus || []).map(String); });
    if (spec.heading) {
      const h = rich(el('h1', '', this.root), spec.heading);
      this.move(h, time.start + 0.05);
    }
    this.when = {};
    spec.beats.forEach(function (b, i) { (b.show || []).forEach(function (k) { k = String(k); if (!(k in me.when)) me.when[k] = i; }); });
  }
  /// The beat an element appears with. One that no beat names comes with the first, or after the one before it.
  Scene.prototype.order = function (keys) {
    const me = this;
    let last = 0;
    const beat = keys.map(function (k) { last = k in me.when ? me.when[k] : last; return last; }), count = {};
    // The screen is never empty while someone speaks.
    if (beat.length && Math.min.apply(null, beat) > 0) beat[beat.indexOf(Math.min.apply(null, beat))] = 0;
    const at = {};
    keys.forEach(function (k, i) {
      const n = count[beat[i]] = (count[beat[i]] || 0) + 1;
      at[k] = me.starts[beat[i]] + 0.15 + (n - 1) * 0.22;
    });
    return at;
  };
  /// 1 while an element is in focus (or nothing is), `low` while another one is; glides at the start of each beat.
  Scene.prototype.level = function (key, t, low) {
    let v = 1;
    for (let i = 0; i < this.starts.length && t >= this.starts[i]; i++) {
      const f = this.focus[i], target = !f.length || f.indexOf(key) >= 0 ? 1 : low;
      v = mix(v, target, span(t, this.starts[i], 0.45, both));
    }
    return v;
  };
  Scene.prototype.has = function (key, t) {
    let on = 0;
    for (let i = 0; i < this.starts.length && t >= this.starts[i]; i++) on = mix(on, this.focus[i].indexOf(key) >= 0 ? 1 : 0, span(t, this.starts[i], 0.45, both));
    return on;
  };
  Scene.prototype.beatAt = function (t) {
    let i = 0;
    while (i + 1 < this.starts.length && t >= this.starts[i + 1]) i++;
    return i;
  };
  /// Fades in and rises a little at `from`; `dim(t)`: how strong it is after that; `scale(t)`: how large.
  Scene.prototype.move = function (node, from, dim, scale, base) {
    this.tracks.push(function (t) {
      const p = span(t, from, 0.62), s = scale ? scale(t) : 1;
      node.style.opacity = (p * (dim ? dim(t) : 1)).toFixed(4);
      node.style.transform = (base || '') + (p < 1 ? ' translateY(' + ((1 - p) * 24).toFixed(2) + 'px)' : '') + (s !== 1 ? ' scale(' + s.toFixed(4) + ')' : '');
    });
  };
  /// Shrinks a block until it fits between the heading and the caption, and puts it in the middle.
  Scene.prototype.center = function (block, top, bottom) {
    const h = block.offsetHeight, w = block.offsetWidth, room = bottom - top;
    const s = Math.min(1, room / h, 1700 / w);
    if (s < 0.62) complain('글이 너무 많아 화면에 다 들어가지 않는다');
    block.style.transform = 'translate(-50%, 0) scale(' + s + ')';
    block.style.top = (top + (room - h) / 2) + 'px';
  };

  /* ---------- the kinds of scene ---------- */

  const kinds = {};

  kinds.title = function (scene, spec, paper) {
    const o = el('div', 'opening', scene.root), t0 = scene.time.start;
    const ko = rich(el('div', 'ko', o), spec.heading || paper.title);
    const rule = el('div', 'rule', o), en = el('div', 'en', o), by = el('div', 'by', o);
    en.textContent = paper.title;
    if (!paper.title) en.remove();
    by.textContent = paper.by;
    scene.root.querySelector('h1') && scene.root.querySelector('h1').remove();
    scene.tracks = [];
    o.style.top = Math.max(120, (BOTTOM + 60 - o.offsetHeight) / 2) + 'px';
    scene.move(ko, t0 + 0.1);
    scene.tracks.push(function (t) { rule.style.transform = 'scaleX(' + span(t, t0 + 0.5, 0.7, both).toFixed(4) + ')'; });
    scene.move(en, t0 + 0.75);
    scene.move(by, t0 + 0.95);
  };

  kinds.statement = function (scene, spec) {
    const block = el('div', 'middle say', scene.root), keys = (spec.lines || []).map(function (_, i) { return String(i); }), at = scene.order(keys);
    const ps = spec.lines.map(function (l) { return rich(el('p', '', block), l); });
    scene.center(block, spec.heading ? TOP : 120, BOTTOM);
    ps.forEach(function (p, i) { scene.move(p, at[i], function (t) { return scene.level(keys[i], t, 0.3); }); });
  };

  kinds.figure = function (scene, spec, paper) {
    const f = figures[spec.figure], t0 = scene.time.start;
    if (!f) { complain('그림 "' + spec.figure + '"이 없다'); return; }
    const top = spec.heading ? TOP : 118, w = 1620, h = BOTTOM - 44 - top;
    const stage = el('div', 'stage white', scene.root);
    stage.style.top = top + 'px'; stage.style.height = h + 'px';
    const camera = el('div', 'camera', stage), plate = f.shared();
    camera.appendChild(plate);
    const veil = el('div', 'veil', camera), sides = ['left', 'right', 'top', 'bottom'].map(function (n) { return el('div', 'fade ' + n, stage); }), ring = el('div', 'around', stage);
    const under = el('div', 'under', scene.root);
    under.style.top = (BOTTOM - 28) + 'px';
    under.textContent = paper.of + ' ' + (f.label || '그림');
    const fit = Math.min((w - 60) / f.width, (h - 44) / f.height);
    // Views of the camera: the whole figure, or one part of it with some air.
    const whole = { x: f.width / 2, y: f.height / 2, s: fit, on: 0, box: [0, 0, f.width, f.height] };
    const views = spec.beats.map(function (b) {
      const z = b.zoom;
      if (!z || z.length !== 4) return whole;
      // The sides stand where they cut nothing (FigureFrame.swift).
      const x0 = Math.min(z[0], z[2]) * f.width, x1 = Math.max(z[0], z[2]) * f.width, y0 = Math.min(z[1], z[3]) * f.height, y1 = Math.max(z[1], z[3]) * f.height;
      const bw = Math.max(20, x1 - x0), bh = Math.max(20, y1 - y0);
      const s = Math.max(fit, Math.min(w * 0.8 / bw, h * 0.8 / bh, fit * 2.8, f.sharp || 99));
      // Keeps the paper under the window, with room for the frame when the part lies at an edge.
      const keep = function (c, size, room) { const half = room / s / 2, air = 0.01 * size + 14 / s; return (size + 2 * air) * s <= room ? size / 2 : Math.min(size + air - half, Math.max(half - air, c)); };
      return { x: keep((x0 + x1) / 2, f.width, w), y: keep((y0 + y1) / 2, f.height, h), s: s, on: 1, box: [x0, y0, bw, bh] };
    });
    scene.move(stage, t0 + 0.12);
    scene.move(under, t0 + 0.4);
    scene.tracks.push(function (t) {
      if (plate.parentNode !== camera) camera.insertBefore(plate, camera.firstChild);
      let a = whole, b = whole, p = 1;
      const i = scene.beatAt(t);
      b = views[i]; a = i ? views[i - 1] : whole;
      p = span(t, scene.starts[i] + (i ? 0 : 0.7), 1.1, both);
      const s = mix(a.s, b.s, p), x = mix(a.x, b.x, p), y = mix(a.y, b.y, p);
      camera.style.transform = 'translate(' + (w / 2 - x * s).toFixed(3) + 'px,' + (h / 2 - y * s).toFixed(3) + 'px) scale(' + s.toFixed(5) + ')';
      const on = mix(a.on, b.on, p), from = a.on ? a : b, to = b.on ? b : a;
      veil.style.opacity = ring.style.opacity = on.toFixed(4);
      if (on > 0) {
        const r = from.box.map(function (v, k) { return mix(v, to.box[k], a.on && b.on ? p : 1); }), left = w / 2 + (r[0] - x) * s, up = h / 2 + (r[1] - y) * s;
        veil.style.left = r[0] + 'px'; veil.style.top = r[1] + 'px'; veil.style.width = r[2] + 'px'; veil.style.height = r[3] + 'px';
        ring.style.left = left + 'px'; ring.style.top = up + 'px'; ring.style.width = (r[2] * s) + 'px'; ring.style.height = (r[3] * s) + 'px';
        // What the window cuts off fades out, except where the frame itself comes close to its side.
        const near = clamp((s / fit - 1) / 0.2) * on, gaps = [left, w - left - r[2] * s, up, h - up - r[3] * s];
        sides.forEach(function (e, k) { e.style.opacity = (near * clamp((gaps[k] - 24) / 40)).toFixed(3); });
      } else sides.forEach(function (e) { e.style.opacity = 0; });
    });
  };

  kinds.equation = function (scene, spec) {
    const parts = spec.parts || [], t0 = scene.time.start;
    const holder = el('div', 'formula middle', scene.root);
    math(spec.tex || '', holder, true);
    const w = holder.offsetWidth, h = holder.offsetHeight, noted = parts.some(function (p) { return p.note; });
    const s = Math.min(1, 1560 / w, 330 / h), low = noted ? 585 : BOTTOM;
    if (s < 0.4) complain('수식이 너무 길다: ' + spec.tex);
    holder.style.transform = 'translate(-50%, 0) scale(' + s + ')';
    holder.style.top = (TOP - 10 + (low - TOP - h) / 2) + 'px';
    const keys = parts.map(function (p) { return String(p.id); }), at = scene.order(keys);
    const pieces = parts.map(function (p, i) {
      const spans = Array.from(holder.querySelectorAll('.pt' + CSS.escape(String(p.id))));
      if (!spans.length) complain('수식에 \\part{' + p.id + '}가 없다: ' + spec.tex);
      return { key: keys[i], color: color(p.color, i), at: at[keys[i]], spans: spans };
    });
    const glows = [];
    pieces.forEach(function (p) {
      p.spans.forEach(function (e) {
        const r = box(e), g = el('div', 'glow');
        scene.root.insertBefore(g, holder);
        g.style.left = (r.x - 10) + 'px'; g.style.top = (r.y - 5) + 'px'; g.style.width = (r.w + 20) + 'px'; g.style.height = (r.h + 10) + 'px';
        g.style.background = p.color;
        glows.push({ node: g, part: p });
      });
    });
    const all = Array.from(holder.querySelectorAll('.katex-html'));
    scene.move(holder, t0 + 0.15, null, null, holder.style.transform);
    scene.tracks.push(function (t) {
      const someone = Math.max.apply(null, [0].concat(pieces.map(function (p) { return scene.has(p.key, t); })));
      all.forEach(function (e) { e.style.color = mixColor(INK, GREY, someone * 0.85); });
      pieces.forEach(function (p) {
        const met = span(t, p.at, 0.5), on = scene.has(p.key, t);
        const c = mixColor(mixColor(INK, p.color, met).replace(/rgb\((\d+),(\d+),(\d+)\)/, hex), GREY, someone * (1 - on) * 0.75);
        p.spans.forEach(function (e) { e.style.color = c; });
      });
      glows.forEach(function (g) { g.node.style.opacity = (0.13 * scene.has(g.part.key, t)).toFixed(4); });
    });
    if (!noted) return;
    const row = el('div', 'keys', scene.root);
    parts.forEach(function (p, i) {
      if (!p.note) return;
      const k = el('div', 'key white', row), c = color(p.color, i), b = el('b', '', k);
      k.style.borderTopColor = c; b.style.color = c;
      const own = piece(spec.tex, p.id);
      if (own) math(own, b); else b.remove();
      rich(el('div', 'note', k), p.note);
      scene.move(k, at[keys[i]], function (t) { return scene.level(keys[i], t, 0.4); });
    });
    // Notes that need more lines than there is room for.
    const over = row.offsetHeight / (BOTTOM + 16 - 610);
    if (over > 1) { row.style.transformOrigin = '50% 0'; row.style.transform = 'scale(' + (1 / over) + ')'; if (over > 1.5) complain('수식 설명이 너무 길다: ' + spec.tex); }
  };
  function hex(_, r, g, b) { return '#' + [r, g, b].map(function (v) { return (+v).toString(16).padStart(2, '0'); }).join(''); }
  /// The TeX inside \part{id}{...}.
  function piece(tex, id) {
    const start = String(tex).indexOf('\\part{' + id + '}{');
    if (start < 0) return null;
    let i = start + ('\\part{' + id + '}{').length, depth = 1;
    const from = i;
    for (; i < tex.length && depth; i++) { if (tex[i] === '\\') i++; else if (tex[i] === '{') depth++; else if (tex[i] === '}') depth--; }
    return tex.slice(from, i - 1).replace(/\\part\{\w+\}/g, '');
  }

  kinds.flow = function (scene, spec) {
    const nodes = spec.nodes || [], edges = spec.edges || [];
    const cols = 1 + Math.max.apply(null, nodes.map(function (n) { return n.at[0]; })), rows = 1 + Math.max.apply(null, nodes.map(function (n) { return n.at[1]; }));
    const top = spec.heading ? TOP + 10 : 130, left = 120, cw = (W - 2 * left) / cols, rh = (BOTTOM - top) / rows;
    const keys = nodes.map(function (n) { return String(n.id); }), at = scene.order(keys), byKey = {};
    const layer = svg('svg', { class: 'wires', width: W, height: H }, scene.root);
    // Few boxes stand large.
    const size = cols <= 3 && rows <= 2 ? 1.3 : cols <= 4 && rows <= 3 ? 1.14 : 1;
    nodes.forEach(function (n, i) {
      const e = el('div', 'node', scene.root), c = color(n.color, i);
      e.style.fontSize = (34 * size) + 'px'; e.style.padding = (20 * size) + 'px ' + (26 * size) + 'px';
      rich(el('b', '', e), n.text);
      if (n.note) rich(el('small', '', e), n.note);
      e.style.maxWidth = Math.min(540, cw - 84) + 'px';
      e.style.minWidth = Math.min(220 * size, cw - 84) + 'px';
      const w = Math.ceil(e.offsetWidth) + 1, h = Math.max(104 * size, e.offsetHeight), x = left + (n.at[0] + 0.5) * cw, y = top + (n.at[1] + 0.5) * rh;
      if (h > rh - 26) complain('흐름도 칸 "' + n.text + '"의 글이 너무 길다');
      e.style.width = w + 'px'; e.style.height = h + 'px'; e.style.left = (x - w / 2) + 'px'; e.style.top = (y - h / 2) + 'px';
      byKey[keys[i]] = { x: x, y: y, w: w, h: h, at: at[keys[i]], color: c, col: n.at[0], row: n.at[1] };
      const key = keys[i];
      scene.move(e, at[key], function (t) { return scene.level(key, t, 0.38); }, function (t) { return 1 + 0.035 * scene.has(key, t); });
      scene.tracks.push(function (t) {
        const on = scene.has(key, t);
        e.style.boxShadow = '0 0 0 ' + (2 + 2.5 * on).toFixed(2) + 'px ' + c + ', 0 ' + (3 + 7 * on).toFixed(1) + 'px ' + (10 + 22 * on).toFixed(1) + 'px rgba(30,33,40,' + (0.06 + 0.08 * on).toFixed(3) + ')';
      });
    });
    edges.forEach(function (g) {
      const a = byKey[String(g.from)], b = byKey[String(g.to)];
      if (!a || !b) return;
      const from = Math.max(a.at, b.at) + 0.28, line = route(a, b, keys.map(function (k) { return byKey[k]; }), layer);
      const path = svg('path', { d: line.d, fill: 'none', stroke: '#8b9099', 'stroke-width': 4, 'stroke-linecap': 'round' }, layer), length = path.getTotalLength();
      const end = path.getPointAtLength(length), near = path.getPointAtLength(Math.max(0, length - 12)), turn = Math.atan2(end.y - near.y, end.x - near.x) * 180 / Math.PI;
      const head = svg('path', { d: 'M-19 -10.5 L0 0 L-19 10.5 Z', fill: '#8b9099', transform: 'translate(' + end.x + ' ' + end.y + ') rotate(' + turn + ')' }, layer);
      const dot = svg('circle', { r: 9, fill: a.color }, layer);
      path.style.strokeDasharray = length + ' ' + length;
      let words = null;
      if (g.text) {
        const mid = path.getPointAtLength(length / 2);
        words = el('div', 'wire-text', scene.root);
        rich(el('span', '', words), g.text);
        words.style.left = mid.x + 'px'; words.style.top = (mid.y - (line.flat ? 30 : 0)) + 'px';
        // On a short way down there is no room for them on the line.
        if (Math.abs(a.x - b.x) < 2 && Math.abs(end.x - mid.x) < 2 && length < words.offsetHeight + 60) { words.style.left = (mid.x + 16) + 'px'; words.style.transform = 'translate(0, -50%)'; }
        if (line.flat) {
          // Between the boxes when it fits there, else over them.
          words.style.padding = '2px 4px';
          const fits = (length - 6) / words.offsetWidth;
          if (fits < 0.82) words.style.top = (mid.y - Math.max(a.h, b.h) / 2 - 26) + 'px';
          else if (fits < 1) words.style.fontSize = (25 * fits) + 'px';
        }
      }
      const ka = String(g.from), kb = String(g.to);
      scene.tracks.push(function (t) {
        const p = span(t, from, 0.55, both), dim = Math.min(1, Math.max(scene.level(kb, t, 0.35), scene.level(ka, t, 0.35)));
        path.style.strokeDashoffset = (length * (1 - p)).toFixed(2);
        path.style.opacity = p > 0 ? dim : 0;
        head.style.opacity = (clamp((p - 0.8) / 0.2) * dim).toFixed(3);
        // Only the words grow pale: the line must not show through behind them.
        if (words) { words.style.opacity = span(t, from + 0.2, 0.5).toFixed(3); words.firstChild.style.opacity = dim.toFixed(3); }
        // Something travels along the arrow while the place it leads to is spoken of.
        // Twice is enough: what never stops draws the eye away.
        const on = scene.has(kb, t) * p, since = (t - Math.max(from + 0.6, scene.starts[scene.beatAt(t)] + 0.3)) / 1.5, u = since % 1, runs = on > 0.5 && since > 0 && since < 2;
        dot.style.opacity = runs ? (Math.sin(Math.PI * u) * on).toFixed(3) : 0;
        if (runs) { const q = path.getPointAtLength(length * both(clamp(u))); dot.setAttribute('cx', q.x.toFixed(2)); dot.setAttribute('cy', q.y.toFixed(2)); }
      });
    });
  };
  /// An arrow from one box to another: straight in a row or a column, else a soft bend. Of the ways to get there
  /// the first that crosses no other box is taken, or the one that crosses the least.
  function route(a, b, all, layer) {
    const gap = 12, others = all.filter(function (n) { return n !== a && n !== b; });
    const between = others.some(function (n) { return n.row === a.row && (n.x - a.x) * (n.x - b.x) < 0; });
    if (a.row === b.row) {
      const d = b.x > a.x ? 1 : -1, x0 = a.x + d * (a.w / 2 + gap), x1 = b.x - d * (b.w / 2 + gap);
      if (!between) return { d: 'M' + x0 + ' ' + a.y + ' L' + x1 + ' ' + b.y, flat: true };
      // Around the boxes that stand between: over them, or under when something is above.
      const above = all.some(function (n) { return n.row < a.row && n.row > a.row - 1.5 && (n.x - a.x) * (n.x - b.x) <= 0; }), v = above ? 1 : -1;
      const y = a.y + v * (Math.max(a.h, b.h) / 2 + gap), up = y + v * 74, s = a.x + d * 40, e = b.x - d * 40;
      return { d: 'M' + s + ' ' + y + ' C' + s + ' ' + up + ' ' + e + ' ' + up + ' ' + e + ' ' + y };
    }
    const crossed = function (d) {
      const probe = svg('path', { d: d }, layer), length = probe.getTotalLength();
      let hits = 0;
      for (let at = 0; at <= length; at += 6) {
        const q = probe.getPointAtLength(at);
        if (others.some(function (n) { return Math.abs(q.x - n.x) < n.w / 2 + 4 && Math.abs(q.y - n.y) < n.h / 2 + 4; })) hits++;
      }
      probe.remove();
      return hits;
    };
    const best = function (ways) {
      let pick = null;
      for (let i = 0; i < ways.length; i++) {
        const hits = crossed(ways[i]);
        if (!pick || hits < pick.hits) pick = { d: ways[i], hits: hits };
        if (!hits) break;
      }
      return { d: pick.d };
    };
    if (Math.abs(a.x - b.x) < 2) {
      const v = b.y > a.y ? 1 : -1, ways = ['M' + a.x + ' ' + (a.y + v * (a.h / 2 + gap)) + ' L' + b.x + ' ' + (b.y - v * (b.h / 2 + gap))];
      // Past a box that stands between: out to one side and back.
      const wide = Math.max.apply(null, all.filter(function (n) { return n.col === a.col; }).map(function (n) { return n.w; })) / 2 + gap;
      [1, -1].forEach(function (side) { const x = a.x + side * (wide + 90); ways.push('M' + (a.x + side * (a.w / 2 + gap)) + ' ' + a.y + ' C' + x + ' ' + a.y + ' ' + x + ' ' + b.y + ' ' + (b.x + side * (b.w / 2 + gap)) + ' ' + b.y); });
      return best(ways);
    }
    const d = b.x > a.x ? 1 : -1, v = b.y > a.y ? 1 : -1, x0 = a.x + d * (a.w / 2 + gap), x1 = b.x - d * (b.w / 2 + gap);
    // The last bit is straight: the arrow has to point at the box, however steep the bend is.
    const turned = x1 - d * Math.min(22, Math.max(0, d * (x1 - x0) / 3)), m = (x0 + turned) / 2;
    const bend = 'M' + x0 + ' ' + a.y + ' C' + m + ' ' + a.y + ' ' + m + ' ' + b.y + ' ' + turned + ' ' + b.y + ' L' + x1 + ' ' + b.y;
    // Out of the top or bottom and then along the other row, or along this row and then into the top or bottom.
    const turnFirst = 'M' + a.x + ' ' + (a.y + v * (a.h / 2 + gap)) + ' C' + a.x + ' ' + b.y + ' ' + (a.x + d * 40) + ' ' + b.y + ' ' + (a.x + d * 150) + ' ' + b.y + ' L' + x1 + ' ' + b.y;
    const turn = d * Math.max(d * x0, d * (b.x - d * 150));
    const turnLast = 'M' + x0 + ' ' + a.y + ' L' + turn + ' ' + a.y + ' C' + (b.x - d * 40) + ' ' + a.y + ' ' + b.x + ' ' + a.y + ' ' + b.x + ' ' + (b.y - v * (b.h / 2 + gap));
    return best(Math.abs(a.col - b.col) > 1.5 ? [turnFirst, turnLast, bend] : [bend, turnFirst, turnLast]);
  }

  kinds.bars = function (scene, spec, paper) {
    const items = spec.bars || [], keys = items.map(function (_, i) { return String(i); }), at = scene.order(keys);
    const top = TOP + 24, room = BOTTOM - 50 - top, step = Math.min(118, room / items.length), h = Math.min(66, step * 0.62), start = top + (room - step * items.length) / 2;
    const most = Math.max.apply(null, items.map(function (b) { return b.value; })) || 1, full = 860;
    const zero = el('div', 'zero', scene.root), names = items.map(function (b) { const n = el('div', 'name', el('div', 'bar-row', scene.root)); rich(el('span', '', n), b.label); if (b.hi) n.style.fontWeight = 700; return n; });
    const left = (W - full - 190 + Math.max.apply(null, names.map(function (n) { return n.offsetWidth; }))) / 2;
    zero.style.left = (left - 3) + 'px';
    zero.style.top = (start - 6) + 'px'; zero.style.height = (step * items.length - (step - h) + 12) + 'px';
    scene.move(zero, scene.time.start + 0.1);
    items.forEach(function (b, i) {
      const name = names[i], row = name.parentNode, c = b.hi ? color(b.color || 'blue') : '#a9b0ba', bar = el('div', 'bar', row), value = el('div', 'value', row);
      name.style.right = (W - left + 30) + 'px';
      bar.style.left = left + 'px';
      row.style.top = (start + i * step) + 'px'; row.style.height = h + 'px';
      const wide = Math.max(3, full * b.value / most);
      bar.style.width = wide + 'px'; bar.style.background = c;
      rich(el('span', '', value), (b.text || (b.value >= 1000 ? b.value.toLocaleString('en-US', { maximumFractionDigits: 6 }) : String(b.value))) + (spec.unit && !b.text ? (/^[%°]/.test(spec.unit) ? '' : ' ') + spec.unit : ''));
      value.style.color = b.hi ? c : 'var(--text)';
      scene.move(name, at[keys[i]], function (t) { return scene.level(keys[i], t, 0.4); });
      scene.tracks.push(function (t) {
        const p = span(t, at[keys[i]] + 0.1, 0.95, both), dim = scene.level(keys[i], t, 0.4);
        bar.style.transform = 'scaleX(' + p.toFixed(5) + ')'; bar.style.opacity = dim;
        value.style.left = (left + wide * p + 20) + 'px'; value.style.opacity = (span(t, at[keys[i]] + 0.65, 0.4) * dim).toFixed(3);
      });
    });
    const under = el('div', 'under', scene.root), way = { high: '높을수록 좋다', low: '낮을수록 좋다' }[spec.better];
    rich(under, [spec.source ? paper.of + ' ' + spec.source : '', way].filter(Boolean).join(' · '));
    under.style.top = (BOTTOM - 28) + 'px';
    scene.move(under, scene.time.start + 0.4);
  };

  kinds.compare = function (scene, spec) {
    const cards = spec.cards || [], keys = cards.map(function (_, i) { return String(i); }), at = scene.order(keys), row = el('div', 'cards', scene.root);
    const nodes = cards.map(function (c, i) {
      const e = el('div', 'side white', row), ink = color(c.color, i), h = rich(el('h2', '', e), c.title);
      e.style.borderTopColor = ink; h.style.color = ink;
      (c.lines || []).forEach(function (l) { rich(el('p', '', e), l); });
      return e;
    });
    const room = BOTTOM - TOP - 10, h = row.offsetHeight, s = Math.min(1, room / h);
    if (s < 0.68) complain('카드의 글이 너무 많다');
    row.style.transform = 'scale(' + s + ')'; row.style.transformOrigin = '50% 0';
    row.style.top = (TOP + 10 + (room - h * s) / 2) + 'px';
    nodes.forEach(function (e, i) { scene.move(e, at[keys[i]], function (t) { return scene.level(keys[i], t, 0.38); }); });
  };

  kinds.list = function (scene, spec) {
    const items = spec.items || [], keys = items.map(function (_, i) { return String(i); }), at = scene.order(keys), block = el('div', 'middle rows', scene.root);
    const rows = items.map(function (text, i) {
      const r = el('div', 'row white', block), no = el('div', 'no', r);
      no.textContent = i + 1;
      rich(el('div', 'what', r), text);
      return r;
    });
    scene.center(block, spec.heading ? TOP + 6 : 120, BOTTOM);
    rows.forEach(function (r, i) { scene.move(r, at[keys[i]], function (t) { return scene.level(keys[i], t, 0.42); }); });
  };

  kinds.plot = function (scene, spec, paper) {
    const x0 = 330, x1 = 1500, y0 = BOTTOM - 74, y1 = TOP + 40, curves = spec.curves || [], keys = curves.map(function (_, i) { return String(i); }), at = scene.order(keys), t0 = scene.time.start;
    const xa = spec.x || {}, lo = +xa.min || 0, hi = xa.max == null ? 1 : +xa.max, layer = svg('svg', { class: 'plot', width: W, height: H }, scene.root);
    const measured = curves.some(function (c) { return c.points; }), log = xa.log === true;
    const lines = curves.map(function (c) {
      let f;
      if (c.points) { if (c.points.length < 2) complain('points가 모자란다'); return c.points; }
      try { f = formula(c.fn); } catch (e) { complain('곡선 식을 읽을 수 없다: ' + c.fn + ' ' + e.message); return []; }
      const pts = [];
      for (let i = 0; i <= 400; i++) { const x = lo + (hi - lo) * i / 400, y = f(x); if (isFinite(y)) pts.push([x, y]); }
      if (pts.length < 2) complain('곡선에 그릴 값이 없다: ' + c.fn);
      return pts;
    });
    const ys = [].concat.apply([], lines).map(function (p) { return p[1]; }), xs = [].concat.apply([], lines).map(function (p) { return p[0]; }), ya = spec.y || {};
    const spread = Math.max.apply(null, ys) - Math.min.apply(null, ys) || 1;
    const bottom = ya.min != null ? +ya.min : measured ? Math.min.apply(null, ys) - spread * 0.25 : Math.min.apply(null, [0].concat(ys)), top = ya.max != null ? +ya.max : Math.max.apply(null, ys.concat([bottom + 1e-9]));
    const from0 = measured ? Math.min.apply(null, xs) : lo, to0 = measured ? Math.max.apply(null, xs) : hi, inset = measured ? 70 : 0;
    const place = function (x) { return log ? Math.log(x) : x; };
    const X = function (x) { return x0 + inset + (place(x) - place(from0)) / (place(to0) - place(from0) || 1) * (x1 - x0 - 2 * inset); }, Y = function (y) { return y0 - (Math.min(top, Math.max(bottom, y)) - bottom) / (top - bottom || 1) * (y0 - y1 - 30); };
    const axes = svg('g', { stroke: '#8b9099', 'stroke-width': 3, fill: '#8b9099' }, layer);
    // A curve that goes below zero crosses the axis there. (Measured values have numbers at the side.)
    const zero = !measured && bottom < 0 && top >= 0 ? Y(0) : y0;
    svg('path', { d: 'M' + x0 + ' ' + (y1 - 14) + ' V' + y0 + ' M' + x0 + ' ' + zero + ' H' + (x1 + 30), fill: 'none' }, axes);
    svg('path', { d: 'M' + (x0 - 9) + ' ' + (y1 - 10) + ' L' + x0 + ' ' + (y1 - 30) + ' L' + (x0 + 9) + ' ' + (y1 - 10) + ' Z', stroke: 'none' }, axes);
    svg('path', { d: 'M' + (x1 + 26) + ' ' + (zero - 9) + ' L' + (x1 + 46) + ' ' + zero + ' L' + (x1 + 26) + ' ' + (zero + 9) + ' Z', stroke: 'none' }, axes);
    scene.tracks.push(function (t) { axes.style.opacity = span(t, t0 + 0.1, 0.5); });
    const label = function (text, x, y, anchor, ink) {
      const e = rich(el('div', 'plot-text', scene.root), text);
      e.style.top = y + 'px'; e.style.left = x + 'px'; if (ink) e.style.color = ink;
      return { node: e, base: anchor === 'mid' ? 'translateX(-50%)' : anchor === 'end' ? 'translateX(-100%)' : '' };
    };
    if (zero < y0) { const l = label('0', x0 - 18, zero - 22, 'end'); scene.move(l.node, t0 + 0.3, null, null, l.base); }
    const taken = [];                                  // where names stand already
    if (measured) {
      const tick = function (text, x, y, base) { const e = el('div', 'tick', scene.root); e.textContent = text; e.style.left = x + 'px'; e.style.top = y + 'px'; scene.move(e, t0 + 0.3, null, null, base); };
      Array.from(new Set(xs)).slice(0, 12).forEach(function (x) { tick(String(x), X(x), y0 + 12, 'translateX(-50%)'); });
      const nice = [1, 2, 2.5, 5, 10].map(function (k) { return k * Math.pow(10, Math.floor(Math.log10((top - bottom) / 4))); }).filter(function (k) { return (top - bottom) / k <= 5.5; })[0] || (top - bottom) / 4;
      for (let v = Math.ceil(bottom / nice) * nice; v <= top + 1e-9; v += nice) {
        const y = Y(v);
        svg('path', { d: 'M' + x0 + ' ' + y + ' H' + x1, stroke: 'rgba(30,33,40,.09)', 'stroke-width': 2, fill: 'none' }, axes);
        tick(String(+v.toFixed(6)), x0 - 18, y - 19, 'translateX(-100%)');
      }
      if (spec.source) { const under = el('div', 'under', scene.root); rich(under, paper.of + ' ' + spec.source); under.style.top = (BOTTOM - 14) + 'px'; scene.move(under, t0 + 0.4); }
    }
    if (xa.label) {
      // Beside the arrow. A name too long for the margin takes more lines instead of running off the picture.
      const l = label(xa.label, x1 + 60, zero - 24), room = W - 24 - (x1 + 60);
      if (l.node.offsetWidth > room) {
        l.node.style.width = room + 'px';
        l.node.style.whiteSpace = 'normal';
        l.node.style.wordBreak = 'keep-all';
        l.node.style.overflowWrap = 'anywhere';
        l.node.style.top = (zero - l.node.offsetHeight / 2) + 'px';
        if (l.node.offsetHeight > 150) complain('x축 이름이 너무 길다: ' + xa.label);
      }
      taken.push({ x: x1 + 60, y: zero - l.node.offsetHeight / 2 - 10, w: l.node.offsetWidth, h: l.node.offsetHeight + 10 });
      scene.move(l.node, t0 + 0.3, null, null, l.base);
    }
    if (ya.label) { const l = label(ya.label, x0 + 22, y1 - 44); scene.move(l.node, t0 + 0.3, null, null, l.base); }
    (spec.marks || []).forEach(function (m) {
      const x = X(+m.x);
      if (!(x >= x0 && x <= x1)) return;
      const g = svg('path', { d: 'M' + x + ' ' + y0 + ' V' + (y1 + 10), stroke: '#8b9099', 'stroke-width': 2.5, 'stroke-dasharray': '4 9', fill: 'none' }, layer), l = label(m.text, x, y0 + 12, 'mid');
      const from = Math.max(t0, at[keys[0]] || t0) + 0.9;
      scene.tracks.push(function (t) { g.style.opacity = span(t, from, 0.5); });
      scene.move(l.node, from, null, null, l.base);
    });
    const ends = lines.map(function (pts, i) { return { i: i, y: pts.length ? Y(pts[pts.length - 1][1]) : 0 }; }).filter(function (e) { return curves[e.i].text; }).sort(function (a, b) { return a.y - b.y; });
    ends.forEach(function (e, n) { e.at = n ? Math.max(e.y, ends[n - 1].at + 46) : e.y; });
    const down = ends.length ? Math.max(0, ends[ends.length - 1].at - (y0 - 58)) : 0, named = {};
    ends.forEach(function (e) { named[e.i] = e.at - down; });
    // A name stands right of where its curve ends. One that would lie on a curve there, or run off the picture,
    // moves to the nearest free side of that end: a series may stop halfway, where the next one goes on.
    const inked = [];
    if (zero < y0) for (let x = x0; x < x1; x += 8) inked.push([x, zero]);
    lines.forEach(function (pts) {
      for (let i = 1; i < pts.length; i++) {
        const ax = X(pts[i - 1][0]), ay = Y(pts[i - 1][1]), bx = X(pts[i][0]), by = Y(pts[i][1]), n = Math.ceil(Math.hypot(bx - ax, by - ay) / 8) || 1;
        for (let k = 0; k <= n; k++) inked.push([ax + (bx - ax) * k / n, ay + (by - ay) * k / n]);
      }
    });
    const free = function (b) {
      return b.x >= x0 + 8 && b.x + b.w <= W - 24 && b.y >= y1 - 50 && b.y + b.h <= y0 - 4
        && !taken.some(function (o) { return b.x < o.x + o.w && o.x < b.x + b.w && b.y < o.y + o.h - 6 && o.y < b.y + b.h - 6; })
        && !inked.some(function (p) { return p[0] > b.x - 6 && p[0] < b.x + b.w + 6 && p[1] > b.y + 4 && p[1] < b.y + b.h - 4; });
    };
    const settle = function (node, end, y) {
      const w = node.offsetWidth, h = node.offsetHeight, px = X(end[0]), py = Y(end[1]);
      const spots = [[px + 24, y], [px - w, py - h - 18], [px - w / 2, py - h - 18], [px - w / 2, py + 18], [px - w, py + 18]];
      const spot = spots.filter(function (s) { return free({ x: s[0], y: s[1], w: w, h: h }); })[0] || [Math.min(px + 24, W - 24 - w), y];
      node.style.left = spot[0] + 'px'; node.style.top = spot[1] + 'px';
      taken.push({ x: spot[0], y: spot[1], w: w, h: h });
    };
    lines.forEach(function (pts, i) {
      if (pts.length < 2) return;
      const c = color(curves[i].color, i), d = 'M' + pts.map(function (p) { return X(p[0]).toFixed(2) + ' ' + Y(p[1]).toFixed(2); }).join(' L');
      const path = svg('path', { d: d, fill: 'none', stroke: c, 'stroke-width': 6, 'stroke-linecap': 'round', 'stroke-linejoin': 'round' }, layer), length = path.getTotalLength(), dot = svg('circle', { r: 11, fill: c }, layer);
      path.style.strokeDasharray = length + ' ' + length;
      if (curves[i].points) pts.forEach(function (p, k) { const d = svg('circle', { cx: X(p[0]), cy: Y(p[1]), r: 9, fill: '#fff', stroke: c, 'stroke-width': 5 }, layer), on = at[keys[i]] + 0.25 + 1.7 * k / pts.length; scene.tracks.push(function (t) { d.style.opacity = (span(t, on, 0.3) * scene.level(keys[i], t, 0.3)).toFixed(3); }); });
      const last = pts[pts.length - 1], name = curves[i].text ? label(curves[i].text, X(last[0]) + 24, named[i] - 24, '', c) : null, from = at[keys[i]] + 0.25;
      if (name) { name.node.style.fontWeight = 700; settle(name.node, last, named[i] - 24); scene.move(name.node, from + 1.5, function (t) { return scene.level(keys[i], t, 0.35); }); }
      scene.tracks.push(function (t) {
        const p = span(t, from, 1.7, both), q = path.getPointAtLength(length * p), dim = scene.level(keys[i], t, 0.3);
        path.style.strokeDashoffset = (length * (1 - p)).toFixed(2); path.style.opacity = p > 0 ? dim : 0;
        dot.setAttribute('cx', q.x.toFixed(2)); dot.setAttribute('cy', q.y.toFixed(2)); dot.style.opacity = p > 0 ? dim : 0;
      });
    });
  };

  /* A formula worked out line by line: the new line is bright, the earlier ones stay to look back at. */
  kinds.derive = function (scene, spec) {
    const steps = spec.steps || [], keys = steps.map(function (_, i) { return String(i); }), at = scene.order(keys);
    const noted = steps.some(function (x) { return x.note; }), block = el('div', 'middle steps' + (noted ? '' : ' bare'), scene.root), formulas = [];
    const rows = steps.map(function (x) {
      const r = el('div', 'step', block);
      formulas.push(math(x.tex, el('span', '', el('div', 'f', r)), false));
      if (noted) rich(el('div', 'n', r), x.note || '');
      return r;
    });
    // The same two columns in every line (the numbers are the widths of .steps and .step). A long formula takes room from the notes first,
    // and gets smaller only after that.
    const room = 1640 - 2 * 34 - (noted ? 56 : 0), widths = formulas.map(function (f) { return f.offsetWidth; }), widest = Math.max.apply(null, widths);
    const beside = noted ? Math.min(560, Math.max(370, room - widest)) : 0, k = Math.min(1, (room - beside) / widest);
    if (k < 0.5) complain('식이 너무 길다. 줄을 나눈다: ' + steps[widths.indexOf(widest)].tex);
    if (noted) rows.forEach(function (r) { r.style.gridTemplateColumns = (room - beside) + 'px ' + beside + 'px'; });
    if (k < 1) formulas.forEach(function (f) { f.style.fontSize = (50 * k) + 'px'; });
    scene.center(block, TOP - 10, BOTTOM + 20);
    rows.forEach(function (row, i) {
      const next = i + 1 < keys.length ? at[keys[i + 1]] : 1e9;
      scene.move(row, at[keys[i]], function (t) {
        const asked = scene.focus[scene.beatAt(t)];
        return asked.length ? scene.level(keys[i], t, 0.4) : mix(1, 0.5, span(t, next, 0.5, both));
      });
      scene.tracks.push(function (t) {
        const asked = scene.focus[scene.beatAt(t)], on = asked.length ? scene.has(keys[i], t) : span(t, at[keys[i]], 0.4) * (1 - span(t, next, 0.5, both));
        row.style.background = 'rgba(255,255,255,' + on.toFixed(3) + ')';
        row.style.boxShadow = '0 0 0 1px rgba(30,33,40,' + (0.11 * on).toFixed(3) + '), 0 3px 10px rgba(30,33,40,' + (0.06 * on).toFixed(3) + ')';
      });
    });
  };

  /* A small table of numbers that goes through the steps of a method. The storyboard gives the first numbers and names
     the steps; every later number is worked out here. */
  const OPS = {
    divide: function (m, s) { return each(m, function (v) { return v / s.by; }); },
    multiply: function (m, s) { return each(m, function (v) { return v * s.by; }); },
    add: function (m, s) { return each(m, function (v) { return v + s.by; }); },
    square: function (m) { return each(m, function (v) { return v * v; }); },
    exp: function (m) { return each(m, Math.exp); },
    relu: function (m) { return each(m, function (v) { return Math.max(0, v); }); },
    sigmoid: function (m) { return each(m, FUNCTIONS.sigmoid); },
    softmax: function (m) { return m.map(function (r) { const top = Math.max.apply(null, r), e = r.map(function (v) { return Math.exp(v - top); }), sum = total(e); return e.map(function (v) { return v / sum; }); }); },
    normalize: function (m) { return m.map(function (r) { const sum = total(r) || 1; return r.map(function (v) { return v / sum; }); }); },
    mask_future: function (m) { return m.map(function (r, i) { return r.map(function (v, k) { return k > i ? -Infinity : v; }); }); },
    top: function (m, s) { return m.map(function (r) { const keep = r.slice().sort(function (a, b) { return b - a; }).slice(0, s.by || 1); return r.map(function (v) { return keep.indexOf(v) >= 0 ? v : 0; }); }); },
    times: function (m, s) { return m.map(function (r) { return s.values[0].map(function (_, c) { return r.reduce(function (a, v, k) { return a + v * s.values[k][c]; }, 0); }); }); },
    transpose: function (m) { return m[0].map(function (_, c) { return m.map(function (r) { return r[c]; }); }); },
  };
  function each(m, f) { return m.map(function (r) { return r.map(f); }); }
  function total(r) { return r.reduce(function (a, b) { return a + b; }, 0); }
  const show2 = function (v) { return v === -Infinity ? '−∞' : (Math.abs(v - Math.round(v)) < 5e-7 ? String(Math.round(v)) : v.toFixed(2)).replace('-', '−'); };

  kinds.grid = function (scene, spec) {
    const ways = spec.ways || [], first = spec.values || [];
    if (!first.length || !first[0].length || first.some(function (r) { return r.length !== first[0].length || r.some(function (v) { return typeof v !== 'number'; }); })) { complain('grid의 values는 줄마다 길이가 같은 숫자 표여야 한다'); return; }
    // Every stage: its numbers and the names of its rows and columns.
    const stages = [{ m: first, rows: spec.rows || [], cols: spec.cols || [], title: spec.label || '' }];
    ways.forEach(function (w) {
      const last = stages[stages.length - 1], op = Object.prototype.hasOwnProperty.call(OPS, w.op) ? OPS[w.op] : null;
      if (!op) { complain('grid에 없는 계산이다: ' + w.op + '. 쓸 수 있는 것: ' + Object.keys(OPS).join(', ')); return; }
      if (/^(divide|multiply|add)$/.test(w.op) && !isFinite(w.by)) { complain(w.op + '에 by(숫자)가 없다'); return; }
      if (w.op === 'times' && (!w.values || w.values.length !== last.m[0].length)) { complain('times의 values는 줄이 ' + last.m[0].length + '개여야 한다'); return; }
      stages.push({ m: op(last.m, w), rows: w.op === 'transpose' ? last.cols : last.rows, cols: w.op === 'times' ? w.cols || [] : w.op === 'transpose' ? last.rows : last.cols, title: w.text });
    });
    // The numbers that are said have to be the numbers that come out.
    const known = [];
    stages.forEach(function (g) { g.m.forEach(function (r) { r.forEach(function (v) { if (isFinite(v)) known.push(v, v * 100); }); known.push(total(r)); }); });
    ways.forEach(function (w) { if (isFinite(w.by)) known.push(w.by); (w.values || []).forEach(function (r) { r.forEach(function (v) { known.push(v); }); }); });
    spec.beats.forEach(function (b) {
      (String(b.sub).replace(/\$[^$]*\$/g, ' ').match(/\d+(?:\.\d+)?/g) || []).forEach(function (n) {
        const places = (n.split('.')[1] || '').length, x = +n;
        if ((places === 0 && x <= 12) || known.some(function (v) { return Math.abs(Math.abs(v) - x) <= 0.5 * Math.pow(10, -places) + 1e-9; })) return;
        complain('자막의 숫자 ' + n + '이 계산과 다르다. 계산 결과는 ' + stages.map(function (g) { return '[' + g.m.map(function (r) { return r.map(show2).join(', '); }).join(' / ') + ']'; }).join(' → '));
      });
    });
    const most = stages.reduce(function (a, g) { return { r: Math.max(a.r, g.m.length), c: Math.max(a.c, g.m[0].length) }; }, { r: 0, c: 0 });
    if (most.r > 7 || most.c > 7) { complain('grid는 7줄 7칸까지다'); return; }
    const probe = el('div', 'cell-name', scene.root);
    let names = 0;
    stages.forEach(function (g) { g.rows.forEach(function (n) { probe.replaceChildren(); rich(probe, n); names = Math.max(names, probe.offsetWidth); }); });
    probe.remove();
    const top = TOP + 60, room = BOTTOM - top, listed = stages.length > 1, wide = (listed ? 960 : 1500) - names - 24;
    const size = Math.min(128, (room - 8) / most.r - 10, wide / most.c - 10), pitch = size + 10;
    const whole = names + 24 + most.c * pitch + (listed ? 90 + 600 : 0), left = (W - whole) / 2 + names + 24, y0 = top + (room - most.r * pitch) / 2;
    const steps = stages.map(function (_, i) { return String(i); }), at = scene.order(steps);
    const when = steps.map(function (k) { return at[k]; });
    when[0] = Math.min(when[0], scene.time.start + 0.2);
    const stageAt = function (t) { let i = 0; while (i + 1 < when.length && t >= when[i + 1]) i++; return i; };
    // Colours go from white to blue (and to red below zero), by the largest number of the stage.
    const tint = stages.map(function (g) { return Math.max.apply(null, [1e-9].concat([].concat.apply([], g.m).filter(isFinite).map(Math.abs))); });
    const ink = function (v, i) { const p = v === -Infinity ? 0 : Math.min(1, Math.abs(v) / tint[i]); return v === -Infinity ? '#e9e7e1' : mixColor('#ffffff', v < 0 ? '#d98b78' : '#6f9fcd', p); };
    stages.forEach(function (g, i) {
      const same = i > 0 && stages[i - 1].rows === g.rows && stages[i - 1].cols === g.cols;
      if (same) return;
      // Names stay while the shape stays.
      let end = i + 1;
      while (end < stages.length && stages[end].rows === g.rows && stages[end].cols === g.cols) end++;
      const from = when[i] + (i ? 0.25 : 0), to = end < stages.length ? when[end] : 1e9;
      g.rows.forEach(function (n, k) { const e = el('div', 'cell-name row', scene.root); rich(el('span', '', e), n); e.style.right = (W - left + 24) + 'px'; e.style.top = (y0 + k * pitch) + 'px'; e.style.height = size + 'px'; scene.tracks.push(function (t) { e.style.opacity = (span(t, from + 0.04 * k, 0.4) * (1 - span(t, to, 0.3))).toFixed(3); }); });
      g.cols.forEach(function (n, k) { const e = rich(el('div', 'cell-name col', scene.root), n); e.style.left = (left + k * pitch - 60) + 'px'; e.style.width = (size + 120) + 'px'; e.style.top = (y0 - 52) + 'px'; e.style.height = '44px'; fitName(e, pitch - 6); scene.tracks.push(function (t) { e.style.opacity = (span(t, from + 0.04 * k, 0.4) * (1 - span(t, to, 0.3))).toFixed(3); }); });
    });
    /// A long name gets smaller, and then a second line upwards.
    function fitName(e, room) {
      const inner = el('div', ''), wide = function () { return inner.offsetWidth; };
      while (e.firstChild) inner.appendChild(e.firstChild);
      e.appendChild(inner);
      if (wide() <= room) return;
      const k = Math.max(0.74, room / wide());
      inner.style.fontSize = (31 * k) + 'px';
      if (wide() <= room + 1) return;
      inner.style.cssText += ';white-space:normal;line-height:1.16;text-align:center;width:' + room + 'px';
      e.style.alignItems = 'flex-end';
    }
    for (let r = 0; r < most.r; r++) for (let c = 0; c < most.c; c++) (function (r, c) {
      const e = el('div', 'cell', scene.root), text = document.createTextNode('');
      e.appendChild(text);
      e.style.left = (left + c * pitch) + 'px'; e.style.top = (y0 + r * pitch) + 'px'; e.style.width = size + 'px'; e.style.height = size + 'px'; e.style.fontSize = Math.min(36, size * 0.31) + 'px';
      const v = stages.map(function (g) { return g.m[r] && g.m[r][c]; });
      scene.tracks.push(function (t) {
        const i = stageAt(t), b = v[i], a = i ? v[i - 1] : undefined, p = i ? span(t, when[i] + 0.12 * (r + c) / 4, 0.8, both) : 1;
        const seen = i === 0 ? span(t, when[0] + 0.05 * (r + c), 0.45) : 1;
        if (b === undefined) { e.style.opacity = a === undefined ? 0 : ((1 - p) * seen).toFixed(3); return; }
        const slide = a !== undefined && isFinite(a) && isFinite(b);
        text.data = show2(slide ? (p >= 1 ? b : mix(a, b, p)) : p > 0.5 || a === undefined ? b : a);
        e.style.background = a === undefined ? ink(b, i) : mixColor(rgb(ink(a, i - 1)), rgb(ink(b, i)), p);
        let dim = 1;
        const f = scene.focus[scene.beatAt(t)];
        if (f.length && !f.some(function (k) { return covers(k, r, c); })) dim = mix(1, 0.34, span(t, scene.starts[scene.beatAt(t)], 0.45, both));
        e.style.opacity = ((a === undefined && i ? p : 1) * seen * dim).toFixed(3);
      });
    })(r, c);
    // The ring around what is spoken of.
    const ring = el('div', 'ring', scene.root);
    scene.tracks.push(function (t) {
      const n = scene.beatAt(t), f = scene.focus[n].filter(function (k) { return /^(r\d+)?(c\d+)?$/.test(k) && k; })[0], g = stages[stageAt(t)].m;
      if (!f) { ring.style.opacity = 0; return; }
      const m = /^(?:r(\d+))?(?:c(\d+))?$/.exec(f), r0 = m[1] == null ? 0 : +m[1], c0 = m[2] == null ? 0 : +m[2], rn = m[1] == null ? g.length : 1, cn = m[2] == null ? g[0].length : 1;
      ring.style.left = (left + c0 * pitch - 9) + 'px'; ring.style.top = (y0 + r0 * pitch - 9) + 'px'; ring.style.width = (cn * pitch + 8) + 'px'; ring.style.height = (rn * pitch + 8) + 'px';
      ring.style.opacity = span(t, scene.starts[n] + 0.1, 0.4).toFixed(3);
    });
    if (!listed) return;
    const list = el('div', 'ways', scene.root);
    list.style.left = (left + most.c * pitch + 80) + 'px'; list.style.width = '600px';
    const rows = stages.map(function (g, i) { const w = el('div', 'way white', list), no = el('i', '', w); no.textContent = i + 1; rich(el('div', '', w), g.title || (i ? ways[i - 1].op : '처음 값')); return w; });
    const over = Math.min(1, (room + 20) / list.offsetHeight);
    list.style.transformOrigin = '0 0'; list.style.transform = 'scale(' + over + ')'; list.style.top = (top - 10 + (room - list.offsetHeight * over) / 2) + 'px';
    rows.forEach(function (w, i) { scene.move(w, when[i], function (t) { const k = stageAt(t); return k === i ? 1 : mix(1, 0.42, span(t, when[Math.min(when.length - 1, i + 1)], 0.5, both)); }); });
  };
  const covers = function (k, r, c) { const m = /^(?:r(\d+))?(?:c(\d+))?$/.exec(k); return !m || !k || ((m[1] == null || +m[1] === r) && (m[2] == null || +m[2] === c)); };
  function rgb(c) { return c[0] === '#' ? c : c.replace(/rgb\((\d+),(\d+),(\d+)\)/, hex); }

  /* Part of a table of the paper. */
  kinds.table = function (scene, spec, paper) {
    const cols = spec.columns || [], lines = spec.cells || [], keys = lines.map(function (_, i) { return 'r' + i; });
    lines.forEach(function (l, i) { if (l.length !== cols.length) complain('table의 ' + (i + 1) + '번째 줄은 ' + cols.length + '칸이어야 한다'); });
    // Rows may be named 0, 1, 2 as well as r0, r1, r2.
    Object.keys(scene.when).forEach(function (k) { if (/^\d+$/.test(k) && !('r' + k in scene.when)) scene.when['r' + k] = scene.when[k]; });
    const at = scene.order(keys), block = el('div', 'middle white', scene.root), table = el('table', 'sheet', block), head = el('tr', '', table);
    block.style.padding = '16px 26px';
    cols.forEach(function (c) { rich(el('th', '', head), c); });
    const rows = lines.map(function (l) { const r = el('tr', '', table); l.forEach(function (v) { rich(el('td', '', r), v); }); return r; });
    scene.center(block, TOP, BOTTOM - 46);
    scene.move(block, scene.time.start + 0.1, null, null, block.style.transform);
    rows.forEach(function (r, i) {
      Array.from(r.children).forEach(function (td, c) {
        scene.tracks.push(function (t) {
          const n = scene.beatAt(t), f = scene.focus[n].map(function (k) { return /^\d+$/.test(k) ? 'r' + k : k; }), hit = f.some(function (k) { return covers(k, i, c); });
          const p = span(t, scene.starts[n], 0.45, both), before = n ? scene.focus[n - 1].map(function (k) { return /^\d+$/.test(k) ? 'r' + k : k; }) : [], was = before.some(function (k) { return covers(k, i, c); });
          const now = !f.length ? 1 : hit ? 1 : 0.32, then = !before.length ? 1 : was ? 1 : 0.32;
          td.style.opacity = (span(t, at[keys[i]], 0.5) * mix(then, now, p)).toFixed(3);
          td.style.background = 'rgba(31,79,125,' + (0.12 * mix(before.length && was ? 1 : 0, f.length && hit ? 1 : 0, p)).toFixed(3) + ')';
        });
      });
    });
    if (spec.source) { const under = el('div', 'under', scene.root); rich(under, paper.of + ' ' + spec.source); under.style.top = (BOTTOM - 28) + 'px'; scene.move(under, scene.time.start + 0.4); }
  };

  /* ---------- the paper's figures ---------- */

  /// All pictures of a figure on one white plate, as the video shows them and as the agent gets them to look at.
  function loadFigures(paper, basePath) {
    const list = paper ? window.PaperLens.figures(paper, basePath) : [];
    return Promise.all(list.map(function (f) {
      return Promise.all(f.images.map(function (image) {
        if (image.svg) {
          const probe = el('div');
          let size, tight = null;
          try {
            size = image.svg(probe);
            probe.style.cssText = 'position:absolute;visibility:hidden;width:' + size.width + 'px;height:' + size.height + 'px';
            document.body.appendChild(probe);
            const s = probe.querySelector('svg'), b = s.getBBox(), v = s.viewBox.baseVal, pad = Math.max(b.width, b.height) * 0.025;
            // Only when the drawing lies inside its frame and leaves a good part of it empty.
            if (v && v.width && b.width > 0 && b.height > 0 && b.width * b.height < 0.8 * v.width * v.height) {
              tight = [Math.max(v.x, b.x - pad), Math.max(v.y, b.y - pad), 0, 0];
              tight[2] = Math.min(v.x + v.width, b.x + b.width + pad) - tight[0]; tight[3] = Math.min(v.y + v.height, b.y + b.height + pad) - tight[1];
              if (tight[2] > 0 && tight[3] > 0) size = { width: tight[2], height: tight[3] }; else tight = null;
            }
          } catch (e) { probe.remove(); return null; }
          probe.remove();
          return size && size.width > 0 && size.height > 0 ? { w: size.width, h: size.height, vector: true, make: function () { const d = el('div', 'pl-drawing'); image.svg(d); const s = d.querySelector('svg'); s.setAttribute('width', '100%'); s.setAttribute('height', '100%'); if (tight) s.setAttribute('viewBox', tight.join(' ')); return d; } } : null;
        }
        return new Promise(function (done) {
          const i = new Image();
          i.onload = function () {
            const w = i.naturalWidth, h = i.naturalHeight, vector = /\.(svg|pdf)(\?|$)/i.test(image.url);
            if (!(w > 0 && h > 0)) { done(null); return; }
            done({ w: w, h: h, vector: vector, make: function (wide) {
              if (!vector) { const n = new Image(); n.src = image.url; return n; }
              // A drawing may have thousands of lines: it is drawn once, large enough for the camera to go near.
              const k = Math.min(wide * 2.8 / w, 4200 / w, 3400 / h), c = el('canvas');
              c.width = Math.round(w * k); c.height = Math.round(h * k);
              const x = c.getContext('2d');
              x.fillStyle = '#fff'; x.fillRect(0, 0, c.width, c.height);
              x.drawImage(i, 0, 0, c.width, c.height);
              return c;
            } });
          };
          i.onerror = function () { done(null); };
          i.src = image.url;
        });
      })).then(function (all) {
        const pics = all.filter(Boolean);
        if (!pics.length) return;
        figures[f.id] = arrange(f, pics);
      });
    }));
  }
  /// The columns that come closest to the shape of the stage. Pictures of one figure keep one scale when their sizes say so.
  function arrange(f, pics) {
    const gap = 26, n = pics.length;
    let best = null;
    for (let cols = 1; cols <= n; cols++) {
      const rows = Math.ceil(n / cols), cw = Math.max.apply(null, pics.map(function (p) { return p.w; })), ch = Math.max.apply(null, pics.map(function (p) { return p.h; }));
      const w = cols * cw + (cols - 1) * gap, h = rows * ch + (rows - 1) * gap, off = Math.abs(Math.log(w / h / 2.4));
      if (!best || off < best.off - 1e-6) best = { off: off, cols: cols, cw: cw, ch: ch, w: w, h: h };
    }
    // Every plate gets a comfortable size in points; `sharp`: how far it may be enlarged before dots show.
    const k = Math.min(1500 / best.w, 1100 / best.h);
    const vector = pics.every(function (p) { return p.vector; });
    let kept = null;
    return {
      /// The same one every time: only one scene is on the screen.
      shared: function () { return kept || (kept = this.plate()); },
      id: f.id, label: f.label, width: best.w * k, height: best.h * k, count: n, sharp: vector ? 99 : 1.6 / k,
      plate: function () {
        const plate = el('div', 'plate');
        plate.style.width = best.w * k + 'px'; plate.style.height = best.h * k + 'px';
        pics.forEach(function (p, i) {
          const c = i % best.cols, r = Math.floor(i / best.cols), one = el('div', 'one', plate), s = Math.min(best.cw / p.w, best.ch / p.h);
          const w = p.w * s, h = p.h * s;
          one.style.left = (c * (best.cw + gap) + (best.cw - w) / 2) * k + 'px'; one.style.top = (r * (best.ch + gap) + (best.ch - h) / 2) * k + 'px';
          one.style.width = w * k + 'px'; one.style.height = h * k + 'px';
          one.appendChild(p.make(w * k));
        });
        return plate;
      },
    };
  }

  /* ---------- the whole ---------- */

  const Film = {
    /// input: { storyboard, timing, paper (figures only), basePath, about: { title, by, of }, width }
    open: async function (input) {
      problems = []; scenes = []; figures = {}; shown = null; building = null;
      $('scenes').replaceChildren();
      Film.size(input.width || window.innerWidth);
      await loadFigures(input.paper, input.basePath);
      // Everything is measured once: the letters of the formulas have to be there by then.
      await Promise.all(Array.from(document.fonts).map(function (f) { return f.load().catch(function () {}); }));
      const board = input.storyboard, timing = input.timing;
      duration = timing ? timing.duration : 0;
      if (!board) return { problems: problems, duration: 0 };
      board.scenes.forEach(function (spec, i) {
        building = i;
        const scene = new Scene(spec, timing.scenes[i]);
        scene.captions = spec.beats.map(function (b) { return caption(b.sub); });
        try { kinds[spec.kind](scene, spec, input.about); } catch (e) { complain(spec.kind + ' 화면을 그릴 수 없다: ' + e.message); }
        scene.root.style.display = 'none';
        scenes.push(scene);
      });
      let number = 0, name = null;
      scenes.forEach(function (s) {
        if (s.spec.chapter && s.spec.chapter !== name) { name = s.spec.chapter; number++; }
        s.label = name ? String(number).padStart(2, '0') + ' · ' + name : '';
      });
      const images = Array.from(film.querySelectorAll('img'));
      await Promise.all(images.map(function (i) { return i.decode().catch(function () {}); }));
      Film.seek(0);
      watcher = new MutationObserver(function () {});
      watcher.observe(film, { subtree: true, childList: true, characterData: true, attributes: true });
      return { problems: problems, duration: duration };
    },

    size: function (width) { zoom = width / W; film.style.transform = 'scale(' + zoom + ')'; },

    /// Shows a moment. false: it looks like the one before, so nobody has to take its picture.
    seek: function (t) {
      let i = 0;
      while (i + 1 < scenes.length && t >= scenes[i].time.end) i++;
      const s = scenes[i];
      if (!s) return false;
      if (shown !== s) {
        if (shown) shown.root.style.display = 'none';
        s.root.style.display = '';
        $('chapter').replaceChildren(rich(el('span'), s.label));
        $('chapter').style.display = s.label && s.spec.kind !== 'title' ? '' : 'none';
        // What is drawn here and not taken from the text says so.
        $('tag').textContent = { flow: '개념도', grid: '예시 숫자로 계산', plot: (s.spec.curves || []).some(function (c) { return c.points; }) ? '' : '식으로 그린 그래프' }[s.spec.kind] || '';
        shown = s;
      }
      const last = i === scenes.length - 1, leave = last ? 1 : 1 - span(t, s.time.end - 0.32, 0.32, both);
      s.root.style.opacity = leave.toFixed(4);
      s.tracks.forEach(function (f) { f(t); });
      const b = s.beatAt(t), caption = $('caption');
      if (caption.firstChild !== s.captions[b]) caption.replaceChildren(s.captions[b]);
      caption.style.opacity = (span(t, s.starts[b], 0.22) * leave).toFixed(4);
      // In steps: a line that creeps on would make every moment a new one.
      $('line').style.transform = 'scaleX(' + clamp(Math.floor(t * 5) / 5 / duration).toFixed(6) + ')';
      return watcher ? watcher.takeRecords().length > 0 : true;
    },

    /// For the agent: the figures it may use, and one of them alone on the page (answers its size in points).
    figures: function () { return Object.keys(figures).map(function (id) { const f = figures[id]; return { id: id, label: f.label, count: f.count, width: f.width, height: f.height }; }); },
    show: async function (id, width) {
      const f = figures[id], s = width / f.width, holder = el('div');
      holder.style.cssText = 'position:absolute;left:0;top:0;background:#fff;transform-origin:0 0;transform:scale(' + s + ')';
      const plate = f.plate();
      holder.appendChild(plate);
      document.body.replaceChildren(holder);
      await Promise.all(Array.from(plate.querySelectorAll('img')).map(function (i) { return i.decode().catch(function () {}); }));
      return [f.width * s, f.height * s];
    },
  };

  window.Film = Film;
})();
