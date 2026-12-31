// PaperLens web page mode. Injected into the ORIGINAL page (live site).
// extract(): finds translatable text units and returns their source text ("key") with inline
//            elements replaced by ⟦mN⟧ placeholders (atoms: one token, formatted spans: open/close pair).
// apply():   swaps each unit's text for the translation IN PLACE, reusing the original inline
//            elements, so layout, styles, links and the site's own scripts/hover keep working.
(function () {
  if (window.__paperlens) return;

  const SKIP_TAGS = new Set(['SCRIPT', 'STYLE', 'NOSCRIPT', 'TEMPLATE', 'TEXTAREA', 'INPUT', 'SELECT', 'OPTION',
    'PRE', 'SVG', 'MATH', 'CANVAS', 'VIDEO', 'AUDIO', 'IFRAME', 'OBJECT', 'EMBED', 'HEAD']);
  const ATOM_TAGS = new Set(['CODE', 'KBD', 'SAMP', 'VAR', 'SUP', 'SUB', 'IMG', 'SVG', 'BR', 'PICTURE', 'MATH', 'INPUT',
    'SELECT', 'TEXTAREA', 'CANVAS', 'VIDEO', 'AUDIO', 'IFRAME', 'WBR', 'SCRIPT', 'STYLE', 'NOSCRIPT', 'TEMPLATE']);
  const ATOM_SELECTOR = '.katex, .katex-display, .MathJax, .MathJax_CHTML, .MathJax_SVG, .mjpage, .mjx-chtml, mjx-container, .notranslate, [translate="no"]';
  const INLINE_TAGS = new Set(['A', 'ABBR', 'B', 'BDI', 'BDO', 'CITE', 'DFN', 'EM', 'FONT', 'I', 'MARK', 'Q', 'S', 'SMALL',
    'SPAN', 'STRONG', 'TIME', 'U', 'LABEL', 'INS', 'DEL']);
  const LABEL_TAGS = new Set(['H1', 'H2', 'H3', 'H4', 'H5', 'H6', 'TH', 'DT', 'BUTTON', 'SUMMARY', 'LABEL', 'FIGCAPTION',
    'CAPTION', 'A', 'LEGEND']);
  // What is in one of these is not part of the line around it, also where they stand side by side.
  const BOX_TAGS = new Set(['ADDRESS', 'ARTICLE', 'ASIDE', 'BLOCKQUOTE', 'DD', 'DETAILS', 'DIV', 'DL', 'DT', 'FIGCAPTION', 'FIGURE',
    'FOOTER', 'FORM', 'H1', 'H2', 'H3', 'H4', 'H5', 'H6', 'HEADER', 'LI', 'MAIN', 'NAV', 'OL', 'P', 'SECTION', 'TABLE', 'TBODY',
    'TD', 'TH', 'THEAD', 'TR', 'UL']);
  // These only give words a look.
  const LOOK_TAGS = new Set(['B', 'BDI', 'BDO', 'DEL', 'EM', 'FONT', 'I', 'INS', 'MARK', 'S', 'SMALL', 'SPAN', 'STRONG', 'U']);
  const REFERENCES = /^(references|bibliography|works cited|reference list)$/i;
  const MAX_PLACEHOLDERS = 60;
  const TOKEN = /⟦m(\d+)⟧/g;

  const T = window.PLText;          // words.js
  const Marks = window.__plMarks;   // marks.js, put before this file by WebPageScript.source()

  const state = {
    translations: {},          // key -> {id, s: [{ko, src, sids}]}
    linked: false,             // side-by-side: report hover/scroll to the app, no tooltip
    lang: 'ko',                // of the text put into the page
    side: 'ko',                // 'src' in the pane with the original text
    suppressUntil: 0,          // ignore our own programmatic scrolls until then
    applied: new Map(),        // element -> record
    mode: 'translation',
    observer: null,
    busy: false,
    timer: null,
  };

  function tagOf(el) { return el.tagName.toUpperCase(); }

  /// Shows something else than the words in it: a formula of a Distill article holds its LaTeX.
  function isDrawn(el) { return !!el.shadowRoot && !el.shadowRoot.querySelector('slot'); }

  function isAtom(el) {
    return ATOM_TAGS.has(tagOf(el)) || el.matches(ATOM_SELECTOR) || el.isContentEditable || isDrawn(el);
  }

  function isBox(el) {
    const tag = tagOf(el);
    return tag === 'LI' || (BOX_TAGS.has(tag) && getComputedStyle(el).display !== 'inline');
  }

  function isInline(el) {
    if (isAtom(el)) return true;
    if (isBox(el)) return false;
    const display = getComputedStyle(el).display;
    if (display === 'none' || display === '') return INLINE_TAGS.has(tagOf(el));
    return display.startsWith('inline') || display === 'ruby';
  }

  function hasText(node) {
    return /\S/.test(node.textContent || '');
  }

  // ---- what stands in a line without being part of it -------------------------------------------

  /// Words that are hidden by themselves, not by something around them. (What has no words keeps its token: whether a line break
  /// shows depends on the width of the window, and the key must not.)
  function isShut(el) {
    if (isAtom(el) || !hasText(el)) return false;
    const style = getComputedStyle(el);
    if (style.display === 'none') return true;
    if (!/absolute|fixed/.test(style.position)) return false;
    // A tip that opens over the text, or words for screen readers in a box of one pixel.
    return style.opacity === '0' || parseFloat(style.width) <= 1 || parseFloat(style.height) <= 1 ||
      (style.visibility === 'hidden' && getComputedStyle(el.parentElement).visibility !== 'hidden');
  }

  /// A note that shows only its number here: a footnote of a Distill article keeps its words in a closed box.
  function isNote(el) {
    if (tagOf(el) === 'D-FOOTNOTE') return true;
    const slots = el.shadowRoot ? [...el.shadowRoot.querySelectorAll('slot')] : [];
    const closed = n => !!n && (getComputedStyle(n).display === 'none' || closed(n.parentElement));
    return slots.length > 0 && slots.every(closed);
  }

  function isApart(el) { return isNote(el) || isShut(el); }

  /// Whether `el` or something between it and `top` is a note or hidden.
  function inAside(el, top) { return !!el && el !== top && (isApart(el) || inAside(el.parentElement, top)); }

  function inNote(el) { return !!el && (isNote(el) || inNote(el.parentElement)); }

  /// Sentences, and not the labels and patterns ("{count} people") that a page keeps for its scripts.
  function isProse(el) {
    const text = el.textContent.replace(/\s+/g, ' ').trim();
    return !SKIP_TAGS.has(tagOf(el)) && /[.!?…]["'”’)\]]*$/.test(text) && text.split(' ').length > 4 && !/\{\w*\}/.test(text);
  }

  /// The notes and hidden sentences among `nodes` and in their lines. They are translated on their own.
  function asides(nodes) {
    const out = [];
    for (const n of nodes) {
      if (n.nodeType !== 1) continue;
      if (isApart(n)) { if (isNote(n) || isProse(n)) out.push(n); }
      else if (!isAtom(n)) out.push(...asides(n.children));
    }
    return out;
  }

  /// A box breaks the line it stands in.
  function holdsBox(el) {
    return [...el.children].some(c => {
      if (isAtom(c) || SKIP_TAGS.has(tagOf(c)) || !hasText(c) || isApart(c)) return false;
      return isBox(c) ? !/absolute|fixed/.test(getComputedStyle(c).position) && getComputedStyle(c).float === 'none' : holdsBox(c);
    });
  }

  // ---- unit discovery -------------------------------------------------------------------------

  function pickRoot() {
    const total = (document.body.textContent || '').length || 1;
    let best = null, bestLen = 0;
    for (const el of document.querySelectorAll('article, main, [role="main"]')) {
      const len = (el.textContent || '').length;
      if (len > bestLen) { best = el; bestLen = len; }
    }
    return best && bestLen / total >= 0.5 ? best : document.body;
  }

  function referenceRanges(root) {
    const headings = [...root.querySelectorAll('h1, h2, h3, h4, h5, h6')];
    const ranges = [];
    headings.forEach((h, i) => {
      if (!REFERENCES.test((h.textContent || '').trim())) return;
      const level = +h.tagName[1];
      const next = headings.slice(i + 1).find(x => +x.tagName[1] <= level) || null;
      ranges.push([h, next]);
    });
    return ranges;
  }

  function inRanges(el, ranges) {
    for (const [start, end] of ranges) {
      const after = start.compareDocumentPosition(el) & Node.DOCUMENT_POSITION_FOLLOWING;
      const before = !end || (end.compareDocumentPosition(el) & Node.DOCUMENT_POSITION_PRECEDING);
      if (after && before && !start.contains(el)) return true;
    }
    return false;
  }

  function skipElement(el, bodyRoot) {
    const tag = tagOf(el);
    if (SKIP_TAGS.has(tag) || isAtom(el)) return true;
    if (el.id === 'paperlens-tip' || el.hasAttribute('data-pl')) return true;
    if (bodyRoot && (tag === 'NAV' || tag === 'FOOTER')) return true;
    return false;
  }

  /// Walks the tree and returns units: {el} (a whole element) or {el, run:[nodes]} (an inline run
  /// between block children of `el`). The notes and hidden sentences in a unit come after it, as units of their own.
  function findUnits(root) {
    const bodyRoot = root === document.body;
    const units = [];
    const breaks = n => hasText(n) && !isNote(n) && (!isInline(n) || (!isShut(n) && holdsBox(n)));
    (function walk(el) {
      if (el.hasAttribute('data-pl')) { asides(el.children).forEach(walk); return; }   // translated already, a note in it perhaps not
      if (skipElement(el, bodyRoot)) return;
      const children = [...el.childNodes];
      if (!children.some(n => n.nodeType === 1 && breaks(n))) {
        if (!hasText(el)) return;
        if (![...el.querySelectorAll('[data-pl]')].some(n => !inAside(n, el))) {
          // A wrapper holding exactly one formatted element: take the inner element as the unit.
          let unit = el;
          for (;;) {
            const meaningful = [...unit.childNodes].filter(n => n.nodeType === 1 || (n.nodeType === 3 && /\S/.test(n.data)));
            if (meaningful.length === 1 && meaningful[0].nodeType === 1 && !isAtom(meaningful[0]) && !isApart(meaningful[0]) &&
                !SKIP_TAGS.has(tagOf(meaningful[0])) && !meaningful[0].hasAttribute('data-pl')) unit = meaningful[0];
            else break;
          }
          if (!unit.hasAttribute('data-pl')) units.push({ el: unit });
        }
        asides(el.children).forEach(walk);
        return;
      }
      let run = [];
      const flush = () => {
        const own = asides(run);
        if (run.some(n => (n.nodeType === 3 && /\S/.test(n.data)) || (n.nodeType === 1 && !isAtom(n) && hasText(n)))) {
          while (run.length && run[0].nodeType === 3 && !/\S/.test(run[0].data)) run.shift();
          while (run.length && run[run.length - 1].nodeType === 3 && !/\S/.test(run[run.length - 1].data)) run.pop();
          units.push({ el, run });
        }
        run = [];
        own.forEach(walk);
      };
      for (const n of children) {
        if (n.nodeType === 3) run.push(n);
        else if (n.nodeType === 1) {
          if (isNote(n) || (isInline(n) && isShut(n))) run.push(n);   // also with its translation in it
          else if (n.hasAttribute('data-pl') || breaks(n)) { flush(); walk(n); }
          else if (!SKIP_TAGS.has(tagOf(n)) || isAtom(n)) run.push(n);
        }
      }
      flush();
    })(root);
    return units;
  }

  // ---- serialization --------------------------------------------------------------------------

  /// Source text of a unit (`key`). slots[n] = {type:'atom'|'open'|'close', node}
  /// A note has one token. What is hidden has none and stays beside what it follows: in `next` of that slot, or in `start` or
  /// `end` of what it is in. `stay` = all that must not get lost, whatever the model does with the tokens.
  /// `whole`: with the words of notes and hidden elements in the text, as 0.0.8 and the versions before it read pages.
  function serialize(unit, whole) {
    const slots = {}, inner = new Map(), stay = [], top = { start: [], end: [] };
    let counter = 0, words = false, special = false;
    function slot(type, node) { return slots[++counter] = { type, node, next: [], start: [], end: [] }; }
    function line(nodes, box) {
      let text = '', last = null;
      for (const n of nodes) {
        if (!whole && n.nodeType === 1 && isShut(n)) {
          (last ? last.next : /\S/.test(text) ? box.end : box.start).push(n);
          stay.push({ node: n, first: !words });
          special = true;
          continue;
        }
        const before = counter, t = ser(n);
        text += t;
        if (counter > before) last = slots[counter]; else if (/\S/.test(t)) last = null;
      }
      return text;
    }
    function ser(node) {
      if (node.nodeType === 3) { words = words || /\S/.test(node.data); return node.data.replace(/\s+/g, ' '); }
      if (node.nodeType !== 1) return '';
      const note = isNote(node), drawn = isDrawn(node) && hasText(node);
      special = special || note || drawn;
      if (whole ? isAtom(node) && !drawn : note || isAtom(node)) return atom(node, note);
      if (SKIP_TAGS.has(tagOf(node)) || !hasText(node)) {
        // Invisible leftovers (empty spans) carry nothing for the translator.
        return node.childNodes.length || node.attributes.length ? atom(node) : '';
      }
      const open = slot('open', node), n = counter;
      inner.set(node, [...node.childNodes]);
      const text = line(node.childNodes, open);
      slot('close', node).open = n;
      open.close = counter;
      return '⟦m' + n + '⟧' + text + '⟦m' + counter + '⟧';
    }
    function atom(node, note) {
      slot('atom', node);
      if (note || isPicture(node)) stay.push({ node, first: !words });
      return tagOf(node) === 'BR' ? ' ⟦m' + counter + '⟧ ' : '⟦m' + counter + '⟧';
    }
    const key = line(unit.run || unit.el.childNodes, top).replace(/\s+/g, ' ').trim();
    return { key, slots, inner, stay, special, start: top.start, end: top.end };
  }

  function plain(text) { return text.replace(TOKEN, ' ').replace(/\s+/g, ' ').trim(); }

  /// Verbatim text (code, data samples): `white-space: pre` keeps every space and never wraps.
  function codeLike(el) {
    const cs = getComputedStyle(el);
    return cs.whiteSpace === 'pre' || (/^pre/.test(cs.whiteSpace) && /mono|courier|consolas|menlo/i.test(cs.fontFamily));
  }

  function translatable(unit, text) {
    const p = plain(text);
    if (p.length < 2) return false;
    const letters = (p.match(/\p{L}/gu) || []).length;
    const latin = (p.match(/[A-Za-z]/g) || []).length;
    if (letters === 0 || latin / letters < 0.6) return false;
    const words = p.match(/[A-Za-z][A-Za-z'’-]+/g) || [];
    const labelish = !unit.run && LABEL_TAGS.has(tagOf(unit.el));
    if (labelish) { if (!words.some(w => w.length >= 3)) return false; }
    else if (words.length < 2) return false;
    if (codeLike(unit.el)) return false;
    return true;
  }

  function visible(el) {
    return !!(el.offsetParent || el.getClientRects().length);
  }

  /// Letters on both sides of tokens: in 0.0.8 and before, all formatting of a paragraph went when this was anywhere in it.
  const TOUCH = /\p{L}(⟦m\d+⟧)+\p{L}/u;
  /// The same inside a word. (In Chinese and Japanese every sign is a word.)
  const CUT = /(\p{Script=Latin})((?:⟦m\d+⟧)+)(?=(\p{Script=Latin}))/gu;

  /// Takes out the tokens of formatting that cuts words ("<b>S</b>parse", a span around every letter), because the pieces cannot
  /// be translated one by one, and those of all formatting where there is too much of it. False: the text stays as it is.
  function lighten(unit) {
    const { key, slots } = unit, drop = new Set();
    const first = n => slots[n].type === 'close' ? slots[n].open : +n;
    const look = n => slots[n].type !== 'atom' && LOOK_TAGS.has(tagOf(slots[n].node));
    const short = n => /^\p{L}{1,2}$/u.test(key.split('⟦m' + n + '⟧')[1].split('⟦m' + slots[n].close + '⟧')[0].replace(TOKEN, ''));
    let pieces = false;
    unit.special = unit.special || TOUCH.test(key) || Object.keys(slots).length > MAX_PLACEHOLDERS;
    for (const [, left, tokens, right] of key.matchAll(CUT)) {
      const at = [...tokens.matchAll(TOKEN)].map(t => +t[1]).filter(look);
      const meet = at.some(n => slots[n].type === 'close') && at.some(n => slots[n].type === 'open');
      if (meet && /\p{Ll}/u.test(left) && /\p{Lu}/u.test(right)) continue;   // two words that only stand close
      pieces = pieces || meet;
      for (const n of at) if (meet || short(first(n))) drop.add(first(n));
    }
    // Pieces of words in different colours are a picture made of words: how strongly a model reacts to each token.
    if (pieces && Object.values(slots).some(x => x.type === 'open' && !/^(transparent|rgba\(.*, 0\))$/.test(getComputedStyle(x.node).backgroundColor))) return false;
    let rest = Object.keys(slots).filter(n => slots[n].type === 'atom' || !drop.has(first(n)));
    if (rest.length > MAX_PLACEHOLDERS) {
      // Only what gives words a look or makes them a link can go: buttons and cells of a table made of spans can not.
      if (!rest.every(n => (look(n) || tagOf(slots[n].node) === 'A') && getComputedStyle(slots[n].node).display === 'inline')) return false;
      rest = [];
    }
    unit.key = tidy(key, n => rest.includes(n));
    unit.slots = Object.fromEntries(rest.map(n => [n, slots[n]]));
    unit.lighter = rest.length < Object.keys(slots).length;
    return true;
  }

  /// A text with only the tokens that `keep` wants.
  function tidy(text, keep) { return text.replace(TOKEN, (token, n) => keep(n) ? token : '').replace(/\s+/g, ' ').trim(); }

  /// Units that qualify for translation, each with its key and slots.
  function collect() {
    const root = pickRoot();
    const refs = referenceRanges(root);
    const out = [];
    for (const unit of findUnits(root)) {
      if (inRanges(unit.el, refs)) continue;
      Object.assign(unit, serialize(unit));
      if (lighten(unit) && translatable(unit, unit.key)) out.push(unit);
    }
    return out;
  }

  function extract() {
    const seen = new Set();
    const shown = [], hidden = [];
    for (const unit of collect()) {
      if (seen.has(unit.key)) continue;
      seen.add(unit.key);
      const item = { key: unit.key, tag: unit.run ? '#run' : tagOf(unit.el) };
      (visible(unit.el) ? shown : hidden).push(item);
    }
    hidden.forEach(u => { u.hidden = true; });
    return JSON.stringify({
      url: location.href, title: document.title, lang: document.documentElement.lang || '',
      units: shown.concat(hidden),
    });
  }

  // ---- applying translations ------------------------------------------------------------------

  /// The form of a unit that has a translation: the unit itself, or the way an older version read it. That had the words of notes
  /// and hidden elements in the text, and when anything in a paragraph touched letters on both sides, it dropped the tokens of
  /// all formatting (0.0.8), or of pictures and formulas, too (0.0.7).
  function known(unit) {
    if (state.translations[unit.key]) return unit;
    if (!unit.special) return null;
    const old = serialize(unit, true), all = Object.keys(old.slots), forms = [old];
    if (all.length > MAX_PLACEHOLDERS || TOUCH.test(old.key)) {
      const atoms = all.filter(n => old.slots[n].type === 'atom');
      // What is in a note or hidden stays there.
      const free = atoms.filter(n => !unit.stay.some(s => s.node !== old.slots[n].node && s.node.contains(old.slots[n].node)));
      forms[0] = Object.assign({}, old, { key: tidy(old.key, n => atoms.includes(n)), slots: Object.fromEntries(free.map(n => [n, old.slots[n]])) });
      forms.push(Object.assign({}, old, { key: tidy(old.key, () => false), slots: {} }));
    }
    return forms.find(f => state.translations[f.key]) || null;
  }

  /// A picture in the text, also one inside a link.
  function isPicture(el) {
    return ['IMG', 'PICTURE', 'SVG', 'CANVAS', 'VIDEO', 'IFRAME'].includes(tagOf(el)) ||
      (!isAtom(el) && !!el.querySelector('img, picture, svg, canvas, video, iframe'));
  }

  /// Parses "…⟦m3⟧…" into a token list and checks that pairs nest properly and every slot is used once.
  function tokenize(sentences, slots) {
    const tokens = [];
    const used = new Set();
    const stack = [];
    let ok = true;
    sentences.forEach((s, i) => {
      let last = 0;
      // Mangled tokens ("⟦ m2⟧") can never be placed: take them out instead of showing them.
      const text = s.ko.replace(/⟦(?!m\d+⟧)[^⟦⟧]{0,12}⟧/g, '');
      TOKEN.lastIndex = 0;
      let m;
      while ((m = TOKEN.exec(text))) {
        if (m.index > last) tokens.push({ t: 'text', text: text.slice(last, m.index), i });
        last = m.index + m[0].length;
        const n = +m[1], slot = slots[n];
        if (!slot || used.has(n)) { ok = false; continue; }
        used.add(n);
        if (slot.type === 'open') stack.push(n);
        else if (slot.type === 'close') { if (stack.pop() !== slot.open) ok = false; }
        tokens.push({ t: slot.type, n, i });
      }
      if (last < text.length) tokens.push({ t: 'text', text: text.slice(last), i });
      tokens.push({ t: 'gap', i });
    });
    if (stack.length || used.size !== Object.keys(slots).length) ok = false;
    return { tokens, ok };
  }

  function sentenceSpan(text, i) {
    const span = document.createElement('span');
    span.className = 'pl-s';
    span.dataset.i = String(i);
    span.textContent = text;
    return span;
  }

  /// What stands between two sentences in the language on screen.
  function gap() { return /^(ja|zh)/.test(state.lang) ? '' : ' '; }

  function build(unit, form, sentences) {
    const slots = form.slots, { tokens, ok } = tokenize(sentences, slots);
    const fragment = document.createDocumentFragment();
    fragment.append(...form.start);
    let cursor = fragment;
    const parents = [];
    for (const tok of tokens) {
      if (tok.t === 'text') {
        if (tok.text) cursor.appendChild(sentenceSpan(tok.text, tok.i));
      } else if (tok.t === 'gap') {
        if (gap()) cursor.appendChild(document.createTextNode(' '));
      } else if (tok.t === 'atom') {
        cursor.append(slots[tok.n].node, ...slots[tok.n].next);
      } else if (ok && tok.t === 'open') {
        const node = slots[tok.n].node;
        node.replaceChildren(...slots[tok.n].start);
        cursor.appendChild(node);
        parents.push(cursor); cursor = node;
      } else if (ok && tok.t === 'close') {
        cursor.append(...slots[slots[tok.n].open].end);
        cursor = parents.pop() || fragment;
        cursor.append(...slots[tok.n].next);
      }
      // Broken nesting: formatted spans are dropped (their text stays), atoms are still placed.
    }
    if (gap() && fragment.lastChild && fragment.lastChild.nodeType === 3) fragment.removeChild(fragment.lastChild);
    fragment.append(...form.end);
    // Whatever the model did with its token, a picture stays: before the text where it was the first thing, else after it.
    const lost = unit.stay.filter(s => !fragment.contains(s.node));
    fragment.prepend(...lost.filter(s => s.first).map(s => s.node));
    fragment.append(...lost.filter(s => !s.first).map(s => s.node));
    return fragment;
  }

  function sourceDisplay(text, slots) {
    return text.replace(TOKEN, (_, n) => {
      const slot = slots[+n];
      if (!slot || slot.type !== 'atom') return '';
      const node = slot.node;
      if (isNote(node)) return '';
      const tex = node.querySelector && node.querySelector('annotation');
      if (tex) return tex.textContent;
      if (tagOf(node) === 'BR') return ' ';
      return (node.textContent || '').trim().slice(0, 40);
    }).replace(/\s+/g, ' ').trim();
  }

  function applyUnit(unit, form, entry) {
    const sentences = entry.s;
    const original = { nodes: unit.run ? unit.run.slice() : [...unit.el.childNodes], inner: new Map([...unit.inner, ...form.inner]) };
    const sources = sentences.map(s => sourceDisplay(s.src || form.key, form.slots));
    let host = unit.el, run = unit.run;
    if (run) {
      // Place the wrapper first: building the fragment moves the run's own elements out of the page.
      host = document.createElement('span');
      host.className = 'pl-run';
      unit.el.insertBefore(host, run[0]);
    }
    const fragment = build(unit, form, sentences), only = fragment.childNodes.length === 1 && fragment.firstChild;
    if (run && run.length === 1 && run[0] === only) {
      // An element alone needs none of ours around it: the site's own rules ("div > button", "ul + a") go on for it.
      host.replaceWith(only);
      host = only;
      original.nodes = original.inner.get(only);
      run = null;
    } else {
      if (run) for (const n of run) if (n.parentNode === unit.el) unit.el.removeChild(n);
      if (getComputedStyle(host).display.startsWith('inline')) {   // the space between these words and what stands beside them
        if (/^\s/.test(original.nodes[0].data)) fragment.prepend(' ');
        if (/\s$/.test(original.nodes[original.nodes.length - 1].data)) fragment.append(' ');
      }
      host.replaceChildren(fragment);
    }
    host.setAttribute('data-pl', '1');
    // The right letters for Chinese and Japanese; a page in Korean stays as it always was.
    const lang = host.getAttribute('lang');
    if (state.lang !== 'ko' && state.lang !== 'en') host.setAttribute('lang', state.lang);
    if (entry.id) host.setAttribute('data-pl-id', entry.id);
    const translated = [...host.childNodes];
    state.applied.set(host, { original, translated, sources, run: !!run, sids: sentences.map(x => x.sids || []), lang });
  }

  function apply() {
    if (state.mode !== 'translation' || state.busy) return 0;
    state.busy = true;
    let count = 0;
    try {
      for (const unit of collect()) {
        const form = known(unit), entry = form && state.translations[form.key];
        if (!entry || !entry.s || !entry.s.length) continue;
        // Names stay as they are, with the formatting that would go ("<b>G</b>eorgios").
        if (unit.lighter && state.side === 'ko' && entry.s.map(s => s.ko).join(' ') === form.key) continue;
        try { applyUnit(unit, form, entry); count += 1; } catch (e) { console.warn('paperlens apply', e); }
      }
    } finally {
      if (count) paintMarks();
      if (count) placesChanged(); else follow();
      state.busy = false;
      if (state.observer) state.observer.takeRecords();
    }
    return count;
  }

  function restoreAll() {
    state.busy = true;
    try {
      for (const [host, rec] of state.applied) {
        if (!host.isConnected) continue;
        for (const [node, kids] of rec.original.inner) node.replaceChildren(...kids);
        if (rec.run) host.replaceWith(...rec.original.nodes);
        else { host.replaceChildren(...rec.original.nodes); host.removeAttribute('data-pl'); host.removeAttribute('data-pl-id'); if (rec.lang == null) host.removeAttribute('lang'); else host.setAttribute('lang', rec.lang); }
      }
      state.applied.clear();
      placesChanged();
    } finally {
      state.busy = false;
      if (state.observer) state.observer.takeRecords();
    }
  }

  function setMode(mode) {
    if (mode === state.mode) return;
    state.mode = mode;
    hideTip();
    if (mode === 'original') restoreAll(); else apply();
  }

  function setTranslations(map) {
    Object.assign(state.translations, map);
    return apply();
  }

  // ---- hover: highlight the sentence, show its source ---------------------------------------------

  let tip = null, tipTimer = null, current = null;

  function ensureChrome() {
    if (state.chrome) return;
    state.chrome = true;
    const css =
      // See-through colours, because the page may be light or dark. The same tones as in reader.css.
      '.pl-s{border-radius:4px;-webkit-box-decoration-break:clone;box-decoration-break:clone}' +
      'html:not(.pl-picking) .pl-s.pl-hl,html:not(.pl-picking) .pl-s.pl-hl2,.pl-s.pl-found{background:rgba(72,112,240,.18)}' +
      '#paperlens-tip{position:fixed;z-index:2147483647;max-width:min(560px,70vw);padding:8px 11px;border-radius:8px;' +
      'background:rgba(28,28,30,.96);color:#f2f2f7;font:13px/1.5 -apple-system,BlinkMacSystemFont,sans-serif;' +
      'box-shadow:0 6px 24px rgba(0,0,0,.28);pointer-events:none;white-space:normal;text-align:left;' +
      'letter-spacing:normal;text-transform:none;opacity:0;transition:opacity .12s}' +
      '#paperlens-tip.on{opacity:1}' +
      '[data-pl-zoom]{cursor:zoom-in}' +
      // A highlighter over the words of a memo (apricot) and of a question (lavender); on the same words the memo has
      // the upper half. It is the background of the words, because a drawing behind them (reader.css) would be hidden here.
      '[data-pl-mk]{cursor:pointer;--pl-m:rgba(255,140,60,.3);--pl-q:rgba(165,138,228,.3)}' +
      '[data-pl-mk].pl-on-memo{--pl-m:rgba(255,140,60,.54)}[data-pl-mk].pl-on-ask{--pl-q:rgba(165,138,228,.56)}' +
      '[data-pl-mk="memo"]{background:var(--pl-m)}[data-pl-mk="ask"]{background:var(--pl-q)}' +
      '[data-pl-mk="memo ask"]{background:linear-gradient(var(--pl-m) 50%,var(--pl-q) 50%)}' +
      '.pl-mk.pl-mk-a{padding-left:2px;margin-left:-2px}.pl-mk.pl-mk-z{padding-right:2px;margin-right:-2px}' +
      '.pl-far{--pl-f:#e07b39;--pl-g:rgba(255,140,60,.3);text-decoration:underline dotted var(--pl-f) 1.5px;text-underline-offset:.26em;cursor:pointer}' +
      '.pl-far:not([data-far*="memo:"]){--pl-f:#8573b5;--pl-g:rgba(165,138,228,.3)}' +
      '.pl-far.pl-far-on{background:var(--pl-g)}' +
      // What is being selected has a pencil line under it (marks.js, pencil), whatever colour the page gives a selection.
      'html:not(.pl-native) :not(input,textarea)::selection{background:transparent!important;color:inherit!important;-webkit-text-fill-color:inherit!important}' +
      '.paperlens-pencil{all:initial;position:absolute;left:0;top:0;width:1px;height:1px;overflow:visible;pointer-events:none;z-index:2147482000;fill:#5878a8;mix-blend-mode:multiply}' +
      '.paperlens-pencil.pl-dark{fill:#93b1e0;mix-blend-mode:lighten}' +
      '#paperlens-menu{position:absolute;z-index:2147483646;display:none;width:max-content;gap:2px;padding:3px;margin:0;' +
      'background:#fff;border:1px solid rgba(0,0,0,.14);border-radius:9px;box-shadow:0 6px 22px rgba(0,0,0,.2);' +
      'font:13px/1.3 -apple-system,BlinkMacSystemFont,sans-serif;letter-spacing:normal;text-transform:none}' +
      '#paperlens-menu button{all:unset;box-sizing:border-box;padding:5px 11px;border-radius:6px;cursor:pointer;' +
      'color:#1d1d1f;font:13px/1.3 -apple-system,BlinkMacSystemFont,sans-serif;white-space:nowrap}' +
      '#paperlens-menu button:hover{background:#f0f0ee}' +
      '#paperlens-menu button::before{content:"";display:inline-block;width:8px;height:8px;border-radius:2px;margin-right:6px;background:#e07b39}' +
      '#paperlens-menu button[data-a="ask"]::before,#paperlens-menu button[data-a="follow"]::before{background:#8573b5}' +
      '#paperlens-menu button[data-a="follow"],#paperlens-menu.pl-more button[data-a="ask"]::before{display:none}' +
      '#paperlens-menu.pl-more button[data-a="follow"]{display:block;background:rgba(165,138,228,.24)}' +
      '#paperlens-menu.pl-more button[data-a="follow"]:hover{background:rgba(165,138,228,.4)}' +
      // Above the page's own fade-in animations.
      '[data-pl-read]{opacity:.62!important}' +
      '[data-pl-room]{padding-bottom:var(--pl-room)!important;transition:none!important}' +
      '#paperlens-line,#paperlens-ghost{all:initial;position:absolute;z-index:2147483000;display:none;align-items:center;gap:8px;height:22px;box-sizing:border-box;' +
      'font:600 11.5px/22px -apple-system,BlinkMacSystemFont,"Apple SD Gothic Neo",sans-serif;white-space:nowrap;color:var(--pl-red);--pl-red:#d9402f;--pl-gray:#6b6b70;--pl-paper:#fff;' +
      '-webkit-user-select:none;user-select:none}' +
      '#paperlens-line.pl-dark,#paperlens-ghost.pl-dark{--pl-red:#f0604f;--pl-gray:#a0a0a6;--pl-paper:#1c1c1e}' +
      '#paperlens-line{cursor:pointer}' +
      '#paperlens-line i{font:inherit;font-weight:400;color:var(--pl-gray)}' +
      '#paperlens-line::before,#paperlens-line::after{content:"";height:1.5px;background:var(--pl-red);flex:1}' +
      '#paperlens-line::before{flex:0 0 18px}' +
      '#paperlens-ghost{pointer-events:none;opacity:.85}' +
      '#paperlens-ghost::before{content:"";flex:1;border-top:1px dashed var(--pl-red)}' +
      '#paperlens-ghost b{padding:0 9px;font-size:11px;font-weight:500;line-height:19px;border-radius:99px;border:1px solid var(--pl-red);background:var(--pl-paper)}' +
      'html.pl-at-gap,html.pl-at-gap body *{cursor:pointer!important}' +
      // Side by side the panes scroll together: the bar of the right one does for both.
      'html[data-pl-bare]{scrollbar-width:none!important}' +
      'html[data-pl-bare]::-webkit-scrollbar,html[data-pl-bare] body::-webkit-scrollbar{display:none!important}';
    // Pages with a strict Content-Security-Policy drop an injected <style>; a constructed sheet is not subject to it.
    try {
      const sheet = new CSSStyleSheet();
      sheet.replaceSync(css);
      document.adoptedStyleSheets = [...document.adoptedStyleSheets, sheet];
      return;
    } catch (e) { /* older WebKit: fall through */ }
    const style = document.createElement('style');
    style.id = 'paperlens-style';
    style.textContent = css;
    (document.head || document.documentElement).appendChild(style);
  }

  function hostOf(el) { return el.closest('[data-pl]'); }

  function group(span) {
    const host = hostOf(span);
    return host ? [...host.querySelectorAll('.pl-s')].filter(s => s.dataset.i === span.dataset.i && hostOf(s) === host) : [span];
  }

  function post(message) {
    const h = window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.paperlens;
    if (h) h.postMessage(message);
  }

  function sentenceRef(span) {
    const host = hostOf(span);
    const rec = host && state.applied.get(host);
    if (!rec || !host.dataset.plId) return null;
    return { id: host.dataset.plId, n: sameId(host.dataset.plId).indexOf(host), sids: rec.sids[+span.dataset.i] || [] };
  }

  function hideTip() {
    clearTimeout(tipTimer);
    if (current) {
      group(current).forEach(s => s.classList.remove('pl-hl'));
      current = null;
      if (state.linked) post({ type: 'leave' });
    }
    if (tip) tip.classList.remove('on');
  }

  function showTip(span, x, y) {
    const host = hostOf(span);
    const rec = host && state.applied.get(host);
    const text = rec && rec.sources[+span.dataset.i];
    if (!text) return;
    if (!tip) {
      tip = document.createElement('div');
      tip.id = 'paperlens-tip';
      document.documentElement.appendChild(tip);
    }
    tip.textContent = text;
    tip.classList.add('on');
    const r = tip.getBoundingClientRect();
    let left = Math.min(Math.max(8, x - r.width / 2), innerWidth - r.width - 8);
    let top = y + 22;
    if (top + r.height > innerHeight - 8) top = Math.max(8, y - r.height - 14);
    tip.style.left = left + 'px';
    tip.style.top = top + 'px';
  }

  function onOver(e) {
    const span = e.target.closest && e.target.closest('.pl-s');
    if (span === current) return;
    hideTip();
    if (!span) return;
    current = span;
    // Its pair is in the other pane; alone on the screen a sentence is not coloured, only the original is shown after a while.
    if (state.linked) {
      group(span).forEach(s => s.classList.add('pl-hl'));
      const ref = sentenceRef(span);
      if (ref) post(Object.assign({ type: 'hover' }, ref));
      return;
    }
    const x = e.clientX, y = e.clientY;
    tipTimer = setTimeout(() => { if (current === span) showTip(span, x, y); }, 450);
  }

  // ---- side by side: the other pane's sentence, and scrolling together ----------------------------

  function sameId(id) {
    return [...document.querySelectorAll('[data-pl-id="' + CSS.escape(id) + '"]')];
  }

  function clearRemote() {
    document.querySelectorAll('.pl-hl2').forEach(s => s.classList.remove('pl-hl2'));
  }

  /// Spans of the sentence the other pane points at (same paragraph id, overlapping source sentences).
  function remoteSpans(msg) {
    const hosts = sameId(msg.id);
    const host = hosts[msg.n] || hosts[0];
    const rec = host && state.applied.get(host);
    if (!rec) return [];
    const want = msg.sids || [];
    return [...host.querySelectorAll('.pl-s')].filter(s => {
      if (hostOf(s) !== host) return false;
      const mine = rec.sids[+s.dataset.i] || [];
      return !want.length || !mine.length || mine.some(x => want.indexOf(x) >= 0);
    });
  }

  /// The paragraph at a fixed line of the viewport: {id, n, f (fraction of its height above the line), y}.
  function anchor() {
    const y0 = Math.min(innerHeight * 0.3, 260);
    for (let y = y0; y < innerHeight - 8; y += 48) {
      for (const fx of [0.5, 0.35, 0.65, 0.2, 0.8]) {
        const el = document.elementFromPoint(innerWidth * fx, y);
        const host = el && el.closest && el.closest('[data-pl-id]');
        if (!host) continue;
        const r = host.getBoundingClientRect();
        if (r.height < 1) continue;
        return { id: host.dataset.plId, n: sameId(host.dataset.plId).indexOf(host), f: (y - r.top) / r.height, y };
      }
    }
    return null;
  }

  function scrollInstant(top) {
    state.suppressUntil = Date.now() + 250;
    window.scrollTo({ top: Math.max(0, top), behavior: 'instant' });
  }

  /// Puts the same paragraph at the same line as in the other pane.
  function followScroll(msg) {
    const a = msg.a;
    if (a) {
      const hosts = sameId(a.id);
      const host = hosts[a.n] || hosts[0];
      const r = host && host.getBoundingClientRect();
      if (r && r.height >= 1) { scrollInstant(window.scrollY + r.top + a.f * r.height - a.y); return true; }
    }
    const max = document.documentElement.scrollHeight - innerHeight;
    scrollInstant((msg.p || 0) * max);
    return false;
  }

  function receive(msg) {
    if (!msg) return;
    if (msg.type === 'scroll') { followScroll(msg); return; }
    clearRemote();
    if (msg.type !== 'hover' && msg.type !== 'click') return;
    const spans = remoteSpans(msg);
    spans.forEach(s => s.classList.add('pl-hl2'));
    if (msg.type === 'click' && spans.length) {
      const r = spans[0].getBoundingClientRect();
      if (r.top < 80 || r.bottom > innerHeight - 40) scrollInstant(window.scrollY + r.top - innerHeight * 0.3);
    }
  }

  let scrollQueued = false;
  // The place being read: when the pane gets narrower or wider (a panel opens) the lines break anew, and what was
  // in front of the eyes stays there: the words clicked last, or the paragraph at a third of the pane.
  let place = null, settling = 0, placeTimer = 0;

  function keepPlace(node) {
    place = Object.assign(node ? { node, top: node.getBoundingClientRect().top } : { a: anchor() }, { width: innerWidth });
  }

  function onResize() {
    if (place && place.width !== innerWidth && window.scrollY > 0) {
      if (place.node && place.node.isConnected) scrollInstant(window.scrollY + place.node.getBoundingClientRect().top - place.top);
      else if (place.a) followScroll({ a: place.a });
    }
    // The steps of one change all go by the place from before it. The clicked pane then takes the other one along.
    clearTimeout(settling);
    settling = setTimeout(() => {
      settling = 0;
      if (state.linked && place && place.node) reportPlace();
      keepPlace();
    }, 400);
    follow();
  }

  function here(type) {
    const max = document.documentElement.scrollHeight - innerHeight;
    return { type, a: anchor(), p: max > 0 ? window.scrollY / max : 0 };
  }

  function reportPlace() { post(here('scroll')); }

  function onScroll() {
    clearTimeout(placeTimer);
    placeTimer = setTimeout(() => {
      if (!settling) keepPlace();
      // For the next time the page is opened.
      if (state.side === 'ko') post(here('place'));
    }, 150);
    if (!state.linked || scrollQueued || Date.now() < state.suppressUntil) return;
    scrollQueued = true;
    requestAnimationFrame(() => {
      scrollQueued = false;
      if (Date.now() >= state.suppressUntil) reportPlace();
    });
  }

  // ---- memos and questions: marks and the selection menu ---------------------------------------

  /// The text of a unit for marks.js: what is not text of its own (formulas, code) counts as one piece.
  function flat(host) {
    return Marks.flatten(host, isAtom, n => n.hasAttribute('data-pl') || isApart(n) || ['SCRIPT', 'STYLE', 'NOSCRIPT', 'TEMPLATE'].includes(tagOf(n)));
  }

  // marks: [{ id, kind: "memo"|"ask", paragraphID, indexes: [0-based source sentence numbers],
  //           pieces: [{ paragraphID, side, text, before }] }]
  // Only the selected words are coloured. Where they are in the language that is not on screen, or gone,
  // their sentence gets a dotted line.
  function paintMarks() {
    Marks.clear(document);
    document.querySelectorAll('.pl-far').forEach(s => { s.classList.remove('pl-far'); delete s.dataset.far; });
    // Everything is looked up first and painted then: painting cuts the text into pieces.
    const flats = new Map(), items = new Map();
    const flatOf = host => { if (!flats.has(host)) flats.set(host, flat(host)); return flats.get(host); };
    const put = (host, at, m) => {
      if (at) items.set(host, (items.get(host) || []).concat({ at, kind: m.kind, token: m.kind + ':' + m.id }));
      return !!at;
    };
    for (const m of state.marks || []) {
      const token = m.kind + ':' + m.id;
      if (!m.pieces || !m.pieces.length) {
        for (const span of markSpans(m.paragraphID, m.indexes)) put(hostOf(span), Marks.within(flatOf(hostOf(span)), span), m);
        continue;
      }
      for (const piece of m.pieces) {
        let found = false;
        if (!piece.side || piece.side === state.side) {
          for (const host of sameId(piece.paragraphID)) if (state.applied.has(host) && put(host, Marks.find(flatOf(host), piece), m)) found = true;
        }
        // Side by side the other pane shows the words.
        if (found || (state.linked && piece.side !== state.side)) continue;
        for (const span of markSpans(piece.paragraphID, piece.paragraphID === m.paragraphID ? m.indexes : [])) {
          span.classList.add('pl-far');
          span.dataset.far = (span.dataset.far ? span.dataset.far + ' ' : '') + token;
        }
      }
    }
    items.forEach((list, host) => Marks.paint(flatOf(host), list));
    if (state.active) showActive();
  }

  function markSpans(paragraphID, indexes) {
    const out = [];
    for (const host of sameId(paragraphID)) {
      const rec = state.applied.get(host);
      if (!rec) continue;
      for (const span of host.querySelectorAll('.pl-s')) {
        if (hostOf(span) !== host) continue;
        const mine = rec.sids[+span.dataset.i] || [];
        if (!indexes || !indexes.length || mine.some(i => indexes.includes(i))) out.push(span);
      }
    }
    return out;
  }

  /// Our own changes to the page do not start a new round of translation.
  function quietly(change) {
    const busy = state.busy;
    state.busy = true;
    try { change(); } finally { state.busy = busy; if (state.observer) state.observer.takeRecords(); }
  }

  function setMarks(marks) {
    state.marks = typeof marks === 'string' ? JSON.parse(marks) : (marks || []);
    quietly(paintMarks);
  }

  const has = (list, token) => !!list && list.split(' ').includes(token);

  /// The memo that is open: its words are coloured stronger until the next click in the page.
  function showActive() {
    document.querySelectorAll('[data-pl-mk]').forEach(n => {
      const on = has(n.dataset.marks, state.active), memo = !!state.active && state.active.startsWith('memo:');
      n.classList.toggle('pl-mk-on', on);
      n.classList.toggle('pl-on-memo', on && memo);
      n.classList.toggle('pl-on-ask', on && !memo);
    });
    document.querySelectorAll('.pl-far').forEach(n => n.classList.toggle('pl-far-on', has(n.dataset.far, state.active)));
  }

  function clearActive() {
    state.last = state.active;
    state.active = null;
    document.querySelectorAll('.pl-mk-on,.pl-far-on,.pl-found').forEach(n => n.classList.remove('pl-mk-on', 'pl-on-memo', 'pl-on-ask', 'pl-far-on', 'pl-found'));
  }

  /// `token` ("memo:<id>"): to the words of that memo or question; without it to the sentences themselves.
  function scrollToMark(paragraphID, indexes, token) {
    clearActive();
    const spans = markSpans(paragraphID, indexes);
    const own = token ? [...document.querySelectorAll('[data-pl-mk],.pl-far')].filter(n => has(n.dataset.marks, token) || has(n.dataset.far, token)) : [];
    const target = own.find(n => n.dataset.marks) || own[0] || spans[0];
    if (!target) return false;
    const r = target.getBoundingClientRect();
    window.scrollTo({ top: Math.max(0, window.scrollY + r.top - innerHeight * 0.3), behavior: 'smooth' });
    if (token) { state.active = token; showActive(); } else spans.forEach(s => s.classList.add('pl-found'));
    return true;
  }

  let menu = null, pick = null;
  let followUp = false;   // a conversation is open in the panel: what is selected can be added to it

  function labelMenu() {
    if (!menu) return;
    menu.classList.toggle('pl-more', followUp);
    menu.querySelector('[data-a="ask"]').textContent = followUp ? T('New question') : T('Ask');
  }

  function setFollowUp(on) { followUp = !!on; labelMenu(); }

  function hideMenu() { if (menu) menu.style.display = 'none'; pick = null; }

  function onSelectionEnd() {
    const sel = window.getSelection();
    if (!sel || sel.isCollapsed || !sel.rangeCount) { hideMenu(); return; }
    const range = sel.getRangeAt(0);
    // The words of every paragraph the selection touches.
    const pieces = [], idx = [];
    let first = null;
    for (const host of document.querySelectorAll('[data-pl-id]')) {
      const rec = range.intersectsNode(host) && state.applied.get(host);
      const piece = rec && Marks.pick(flat(host), range);
      if (!piece) continue;
      pieces.push({ paragraphID: host.dataset.plId, side: state.side, text: piece.text.slice(0, 2000), before: piece.before });
      if (first || pieces.length > 40) continue;
      first = host;
      for (const span of host.querySelectorAll('.pl-s')) {
        if (hostOf(span) !== host || !range.intersectsNode(span) || !Marks.pick(Marks.flatten(span, () => false), range)) continue;
        for (const i of rec.sids[+span.dataset.i] || []) if (!idx.includes(i)) idx.push(i);
      }
    }
    if (!first) { hideMenu(); return; }
    if (!menu) {
      menu = document.createElement('div');
      menu.id = 'paperlens-menu';
      menu.setAttribute('data-pl', 'ui');
      for (const [action, label] of [['memo', T('Note')], ['follow', T('Follow up')], ['ask', T('Ask')]]) {
        const b = document.createElement('button');
        b.type = 'button';
        b.dataset.a = action;
        b.textContent = label;
        b.addEventListener('mousedown', e => { e.preventDefault(); e.stopPropagation(); });
        b.addEventListener('click', e => {
          e.preventDefault(); e.stopPropagation();
          if (pick) post({ type: 'annotate', action, id: pick.id, idx: pick.idx, quote: pick.quote, pieces: pick.pieces });
          hideMenu();
          const s = window.getSelection();
          if (s) s.removeAllRanges();
        });
        menu.appendChild(b);
      }
      // Outside <body>: the page's own scripts and the translation observer do not see it.
      document.documentElement.appendChild(menu);
      labelMenu();
    }
    pick = { id: first.dataset.plId, idx: idx.sort((a, b) => a - b), quote: pieces.map(p => p.text).join(' ').slice(0, 2000), pieces: pieces.slice(0, 40) };
    const rects = range.getClientRects();
    const last = rects.length ? rects[rects.length - 1] : range.getBoundingClientRect();
    menu.style.display = 'flex';
    const w = menu.offsetWidth || 120;
    const x = Math.min(Math.max(8, last.right - w / 2), document.documentElement.clientWidth - w - 8);
    menu.style.left = (x + window.scrollX) + 'px';
    menu.style.top = (last.bottom + window.scrollY + 8) + 'px';
  }

  // ---- the bookmark: a line "Read up to here" under the last paragraph read -------------------------------
  // The line lies over the page (outside <body>) and follows its paragraph; nothing is put into the page's own
  // tree. Where two paragraphs stand too close, the upper one gets some room below it.

  const ROOM = 26;
  let room = null;   // {box, added}: the paragraph that was given room, and by how much that made it taller
  let line = null, ghost = null, ghostFor = null, ghostTimer = null, spots = null, spotsAt = 0, stopAim = () => {}, showWhenSet = false;

  /// Paragraphs of the page in reading order, each text once: {id, el}. In the original view, too.
  function places() {
    // Looked up again now and then: pages fold parts of themselves open.
    if (spots && (state.mode !== 'translation' || Date.now() - spotsAt < 1500) && spots.every(p => p.el.isConnected)) return spots;
    spotsAt = Date.now();
    const seen = new Set();
    const found = state.mode === 'translation'
      ? [...document.querySelectorAll('[data-pl-id]')].map(el => ({ id: el.dataset.plId, el }))
      : collect().map(u => ({ form: !u.run && known(u), el: u.el })).filter(u => u.form).map(u => ({ id: state.translations[u.form.key].id, el: u.el }));
    spots = found.filter(p => {
      if (!p.id || seen.has(p.id) || !visible(p.el) || p.el.closest('nav, footer, table, button, summary, label') || inNote(p.el)) return false;
      if (p.el.closest('a[href]') && !p.el.closest('h1, h2, h3, h4, h5, h6')) return false;   // a list of contents
      seen.add(p.id);
      return true;
    });
    return spots;
  }

  function placesChanged() { spots = null; if (state.bookmark || line) paintBookmark(); }

  /// The block a paragraph fills. Words standing loose between other blocks have none and stay on their own.
  function boxOf(el) {
    const words = el.textContent.trim().length;
    let up = el;
    while (up.parentElement && up.parentElement !== document.body && getComputedStyle(up).display.startsWith('inline')) {
      up = up.parentElement;
      if (up.textContent.trim().length > words + 12) return el;   // 12: a number or a mark beside the words
    }
    return up;
  }

  function giveRoom(box) {
    const style = getComputedStyle(box);
    if (style.display.startsWith('inline')) return;
    const before = box.getBoundingClientRect().height;
    document.documentElement.style.setProperty('--pl-room', (parseFloat(style.paddingBottom) || 0) + ROOM + 'px');
    box.setAttribute('data-pl-room', '');
    room = { box, added: box.getBoundingClientRect().height - before };
  }

  function takeRoom() {
    if (room) room.box.removeAttribute('data-pl-room');
    room = null;
  }

  /// Where an element ended before it was given room.
  function bottomOf(el) { return el.getBoundingClientRect().bottom - (room && room.box === el ? room.added : 0); }

  /// Bottom of a paragraph and the free height under it, in the window.
  function below(el) {
    const box = boxOf(el), r = box.getBoundingClientRect();
    const bottom = bottomOf(box);
    let n = box, top = Infinity;
    while (n && n !== document.body && top === Infinity) {
      for (let s = n.nextElementSibling; s; s = s.nextElementSibling) {
        const q = s.getBoundingClientRect();
        if (q.width > 1 && q.height > 1 && q.top >= bottom - 2 && q.left < r.right && q.right > r.left) { top = q.top; break; }
      }
      n = n.parentElement;
    }
    return { box, left: r.left, right: r.right, bottom, free: top - bottom };
  }

  function onDark() {
    for (const el of [document.body, document.documentElement]) {
      const c = (getComputedStyle(el).backgroundColor.match(/[\d.]+/g) || []).map(Number);
      if (c.length >= 3 && c[3] !== 0) return c[0] * 0.3 + c[1] * 0.59 + c[2] * 0.11 < 110;
    }
    return false;
  }

  function lineBox(id, when) {
    const box = document.createElement('div');
    box.id = id;
    box.setAttribute('data-pl', 'ui');
    const label = document.createElement('b');
    label.style.fontWeight = 'inherit';
    label.textContent = T('Read up to here');
    box.appendChild(label);
    if (when) {
      const time = document.createElement('i');
      time.textContent = when;
      box.appendChild(time);
    }
    if (onDark()) box.className = 'pl-dark';
    document.documentElement.appendChild(box);
    return box;
  }

  function put(box, el, before) {
    const u = below(el), wide = document.documentElement.clientWidth;
    const left = Math.max(2, u.left - before), right = Math.min(wide - 2, u.right + before);
    box.style.display = 'flex';
    box.style.left = (left + window.scrollX) + 'px';
    box.style.width = Math.max(150, right - left) + 'px';
    box.style.top = (u.bottom + Math.min(u.free, 48) / 2 - 11 + window.scrollY) + 'px';
  }

  function paintBookmark() {
    document.querySelectorAll('[data-pl-read]').forEach(el => el.removeAttribute('data-pl-read'));
    takeRoom();
    if (line) line.remove();
    line = null;
    hideGhost();
    if (!state.bookmark) return;
    const all = places(), at = all.findIndex(p => p.id === state.bookmark.id);
    if (at < 0) return;
    for (const p of all.slice(0, at + 1)) if (!p.el.closest('h1')) p.el.setAttribute('data-pl-read', '');
    const u = below(all[at].el);
    if (u.free < 20) giveRoom(u.box);
    line = lineBox('paperlens-line', state.bookmark.when);
    line.title = T('Click to remove');
    line.addEventListener('click', e => { e.stopPropagation(); post({ type: 'bookmark', id: null }); });
    line.under = all[at].el;
    follow();
  }

  /// Pictures come in and windows change: the line stays under its paragraph.
  function follow() {
    if (!line) return;
    if (!line.under.isConnected) { placesChanged(); return; }
    put(line, line.under, 26);
  }

  function setBookmark(b, go) {
    state.bookmark = b || null;
    paintBookmark();
    if (!line) return false;
    const y = line.getBoundingClientRect().top;
    if (go || (showWhenSet && (y < 0 || y > innerHeight - 24))) aimAtLine(go);
    showWhenSet = false;
    return true;
  }

  /// Brings the line to the upper third.
  function aimAtLine(opened) {
    const place = behavior => {
      follow();
      if (line) window.scrollTo({ top: Math.max(0, window.scrollY + line.getBoundingClientRect().top - innerHeight * 0.3), behavior });
    };
    if (opened) { hold(() => place('instant')); return; }
    stopAim();
    place('smooth');
  }

  /// Goes to a place of a page that was just opened, and stays there while the page still grows above it, until the reader moves.
  function hold(place) {
    stopAim();
    place();
    const watch = new ResizeObserver(place);
    watch.observe(document.body);
    const ends = ['wheel', 'mousedown', 'keydown', 'touchstart'];
    const timer = setTimeout(() => stopAim(), 6000);
    stopAim = () => {
      watch.disconnect();
      clearTimeout(timer);
      ends.forEach(n => window.removeEventListener(n, stopAim, true));
      stopAim = () => {};
    };
    ends.forEach(n => window.addEventListener(n, stopAim, { capture: true, passive: true }));
  }

  /// The paragraph above the space at a point of the window, or null when something else is there.
  function gapAt(x, y, target) {
    if (!target.closest || target.closest('a[href], button, input, select, textarea, label, summary, img, svg, video, canvas, iframe, nav, footer, table, [role="button"], [data-pl="ui"]')) return null;
    let best = null;
    for (const p of places()) {
      const r = p.el.getBoundingClientRect();
      if (x < r.left - 12 || x > r.right + 12 || r.height < 1) continue;
      const bottom = bottomOf(p.el);
      if (y > r.top + 3 && y < bottom - 3) return null;
      if (bottom <= y + 3 && (!best || bottom > best.bottom)) best = { p, bottom };
    }
    if (!best || y - best.bottom > 40) return null;
    const free = below(best.p.el).free;
    return y <= best.bottom + free + 3 ? best.p : null;
  }

  function hideGhost() {
    clearTimeout(ghostTimer);
    ghostFor = null;
    if (ghost) ghost.style.display = 'none';
    document.documentElement.classList.remove('pl-at-gap');
  }

  let moved = null;
  function onMove(e) {
    if (moved) { moved = e; return; }
    moved = e;
    requestAnimationFrame(() => {
      const at = moved;
      moved = null;
      const p = at.buttons ? null : gapAt(at.clientX, at.clientY, at.target);
      if (p && ghostFor && p.id === ghostFor.id) return;
      hideGhost();
      if (!p || (state.bookmark && p.id === state.bookmark.id)) return;
      ghostFor = p;
      // Not while the pointer only passes.
      ghostTimer = setTimeout(() => {
        if (!ghost) ghost = lineBox('paperlens-ghost');
        put(ghost, p.el, 0);
        document.documentElement.classList.add('pl-at-gap');
      }, 110);
    });
  }

  function chosen(p) {
    if (state.bookmark && state.bookmark.id === p.id) { post({ type: 'bookmark', id: null }); return; }
    // The heading above that place, as its paragraph or, when the site has changed it since, in its words.
    const above = [...pickRoot().querySelectorAll('h2, h3, h4, h5, h6')].filter(h => visible(h) && !h.closest('nav, footer')
      && (h.contains(p.el) || p.el.compareDocumentPosition(h) & Node.DOCUMENT_POSITION_PRECEDING)).pop();
    const known = above && places().find(q => above.contains(q.el));
    let words = '';
    if (above && !known) {
      const walk = document.createTreeWalker(above, NodeFilter.SHOW_TEXT);
      while (walk.nextNode()) words += ' ' + walk.currentNode.data;
    }
    post({ type: 'bookmark', id: p.id, heading: known ? known.id : '', words: words.replace(/\s+/g, ' ').trim().slice(0, 200) });
  }

  function onGapClick(e) {
    const sel = window.getSelection();
    if (e.button !== 0 || e.detail > 1 || (sel && !sel.isCollapsed)) return;
    const p = gapAt(e.clientX, e.clientY, e.target);
    if (p) chosen(p);
  }

  /// The line goes where the middle of the window is, or away when it is there already.
  function bookmarkHere() {
    const want = innerHeight * 0.45, middle = document.documentElement.clientWidth / 2;
    let best = null, off = Infinity, above = null;
    for (const p of places()) {
      const u = below(p.el);
      if (u.right - u.left < 120 || Math.abs((u.left + u.right) / 2 - middle) > middle * 0.7) continue;   // side notes
      if (p.el.getBoundingClientRect().top <= want) above = p;
      if (u.bottom > 8 && u.bottom < innerHeight - 24 && Math.abs(u.bottom - want) < off) { best = p; off = Math.abs(u.bottom - want); }
    }
    if (!best && !above) return;
    showWhenSet = true;
    chosen(best || above);
  }

  // ---- pictures: shown large by the app ---------------------------------------------------------

  const CAPTION = 'figcaption, .caption, .figure-caption';
  const CONTROL = 'a[href], button, input, select, textarea, label, summary, [role="button"], [onclick]';

  function large(el, width) { const r = el.getBoundingClientRect(); return r.width >= width && r.height >= 60; }

  function figureOf(el) {
    let f = el.closest('figure'), up;
    while (f && (up = f.parentElement && f.parentElement.closest('figure'))) f = up;
    return f;
  }

  /// The pictures of the page in reading order. A figure made of picture files is those files; any other figure
  /// (drawn in the page, or put together from several pieces) is one picture: the figure without its caption.
  /// `all`: for a video, where nobody clicks. A figure that is a link counts, too, and so does a large drawing without a figure
  /// around it; a small picture outside a figure (a face) does not.
  function pictures(all) {
    const out = [], known = new Map();
    for (const el of document.querySelectorAll('img, svg, canvas')) {
      const figure = figureOf(el);
      if ((el.parentElement && el.parentElement.closest('svg')) || !large(el, all && !figure ? 240 : 120)) continue;
      if (el.closest('nav, footer, #paperlens-menu') || (!(all && figure) && el.closest('a[href], button'))) continue;
      if (!figure && tagOf(el) !== 'IMG' && !(all && large(el, 400))) continue;   // a drawing outside a figure is decoration
      const at = known.get(figure || el);
      if (at) { at.els.push(el); continue; }
      const p = { node: figure || el, figure, els: [el] };
      known.set(p.node, p);
      out.push(p);
    }
    for (const p of out) p.files = p.els.every(e => tagOf(e) === 'IMG');
    return out;
  }

  /// The largest version a picture offers.
  function bestSource(img) {
    let src = img.currentSrc || img.src || '', best = 0;
    for (const part of (img.getAttribute('srcset') || '').split(/,\s+/)) {
      const [url, size] = part.trim().split(/\s+/);
      if (url && size && parseFloat(size) > best) { best = parseFloat(size); src = new URL(url, document.baseURI).href; }
    }
    return src;
  }

  /// Text of a caption, formulas as "⟦w1⟧" with their LaTeX in `math`. Without its notes and what is hidden in it.
  function captionPlain(node, math) {
    const copy = node.cloneNode(true), there = node.querySelectorAll('*');
    // (A formula has its LaTeX in a hidden part.)
    [...copy.querySelectorAll('*')].forEach((n, i) => { if (!n.querySelector('annotation') && !n.closest('.katex, math') && isApart(there[i])) n.remove(); });
    copy.querySelectorAll('script, style, button').forEach(n => n.remove());
    copy.querySelectorAll('.katex, math').forEach(n => {
      const tex = n.querySelector('annotation');
      if (!tex || !copy.contains(n)) return;
      const id = 'w' + (Object.keys(math).length + 1);
      math[id] = tex.textContent.trim();
      n.replaceWith('⟦' + id + '⟧');
    });
    return copy.textContent.replace(/\s+/g, ' ').trim();
  }

  function captionOf(p) {
    const node = p.figure && p.figure.querySelector(CAPTION), math = {};
    if (!node) return { shown: '', source: '', math };
    const shown = captionPlain(node, math);
    const hosts = [...node.querySelectorAll('[data-pl]')].filter(h => !inAside(h, node));
    if (node.matches('[data-pl]')) hosts.unshift(node);
    const source = hosts.map(h => state.applied.get(h)).filter(Boolean).map(r => r.sources.join(' ')).join(' ');
    return { shown, source, math };
  }

  /// What stands right before a picture tells what it is about when it has no caption.
  function textBefore(p, units) {
    let text = '';
    for (const u of units) {
      if (!p.node.contains(u.el) && u.el.compareDocumentPosition(p.node) & Node.DOCUMENT_POSITION_FOLLOWING) text = u.key;
    }
    text = text.replace(TOKEN, ' ').replace(/\s+/g, ' ').trim();
    return text.length > 200 ? '...' + text.slice(-200).replace(/^\S*/, '') : text;
  }

  /// The words in a drawing. A number there is as good as one in the text, and small letters are hard to read off a picture.
  function wordsIn(p) {
    const caption = p.figure && p.figure.querySelector(CAPTION), words = p.els.map(e => e.getAttribute('alt') || '');
    const walk = document.createTreeWalker(p.node, NodeFilter.SHOW_TEXT);
    while (walk.nextNode()) {
      const n = walk.currentNode, on = n.parentElement;
      // Not the lists of a closed menu.
      if (!(caption && caption.contains(n)) && !on.closest('script, style, option, desc') && on.checkVisibility({ visibilityProperty: true, opacityProperty: true })) words.push(n.data);
    }
    return words.join(' ').replace(/\s+/g, ' ').trim().slice(0, 3000);
  }

  let listed = [];
  function describePictures(all) {
    listed = pictures(all);
    const units = all ? collect() : [];
    return listed.map(p => Object.assign(captionOf(p), {
      after: all ? textBefore(p, units) : undefined,
      words: all ? wordsIn(p) : undefined,
      files: p.files ? p.els.map(e => { const src = bestSource(e); return src.startsWith('data:') ? src.slice(0, 40) : src; }) : [],
    }));
  }

  function pictureAt(target) {
    const el = target.closest && target.closest('img, svg, canvas, figure');
    if (!el || target.closest(CAPTION)) return null;
    let top = el;
    while (top.parentElement && top.parentElement.closest('svg')) top = top.parentElement.closest('svg');
    const all = pictures(), figure = figureOf(top);
    const at = all.findIndex(p => p.node === figure || p.els.includes(top));
    return at < 0 ? null : { at, file: all[at].files ? Math.max(0, all[at].els.indexOf(top)) : 0, el: top, figure };
  }

  /// Where a figure is on the page, without its caption. What floats over the page is out of the way until `pictureDone`.
  let hidden = [];
  function pictureRect(i) {
    const p = listed[i];
    if (!p || !p.node.isConnected) return null;
    pictureDone();
    hideTip();
    hideGhost();
    if (line) line.style.visibility = 'hidden';
    // The mouse is still on the figure: whatever the page shows for it goes, too.
    if (under && p.node.contains(under)) {
      const left = (el, type, bubbles) => el.dispatchEvent(type.startsWith('pointer')
        ? new PointerEvent(type, { bubbles, relatedTarget: document.body, pointerType: 'mouse' }) : new MouseEvent(type, { bubbles, relatedTarget: document.body }));
      for (const type of ['pointerout', 'mouseout']) left(under, type, true);
      for (let el = under; el && p.node.contains(el); el = el.parentElement) {
        for (const type of ['pointerleave', 'mouseleave']) left(el, type, false);
      }
    }
    for (const el of document.querySelectorAll('body *')) {
      const place = getComputedStyle(el).position;
      const over = (place === 'fixed' || place === 'sticky') && !p.node.contains(el);
      const note = place !== 'static' && (el.getAttribute('role') === 'tooltip' || /(^|[\s_-])(tooltip|tip)([\s_-]|$)/i.test(el.getAttribute('class') || ''));
      if (el.contains(p.node) || !(over || note)) continue;
      hidden.push([el, el.style.getPropertyValue('visibility'), el.style.getPropertyPriority('visibility')]);
      el.style.setProperty('visibility', 'hidden', 'important');
    }
    const caption = p.figure && p.figure.querySelector(CAPTION);
    let l = Infinity, t = Infinity, r = -Infinity, b = -Infinity;
    const add = q => { if (q.width > 1 && q.height > 1) { l = Math.min(l, q.left); t = Math.min(t, q.top); r = Math.max(r, q.right); b = Math.max(b, q.bottom); } };
    (function walk(el) {
      if (el === caption) return;
      if (caption && el.contains(caption)) { [...el.children].forEach(walk); return; }
      add(el.getBoundingClientRect());
    })(p.node);
    if (r <= l) return null;
    // A little of the page around it, but not the caption.
    const c = caption && caption.getBoundingClientRect(), room = 12;
    const above = c && c.bottom <= t + 1 ? Math.min(room, t - c.bottom) : room, below = c && c.top >= b - 1 ? Math.min(room, c.top - b) : room;
    const left = Math.min(room, l + window.scrollX), top = Math.max(0, Math.min(above, t + window.scrollY)), right = Math.min(room, document.documentElement.scrollWidth - window.scrollX - r);
    return [l + window.scrollX - left, t + window.scrollY - top, r - l + left + Math.max(0, right), b - t + top + Math.max(0, below)];
  }
  function pictureDone() {
    if (line) line.style.visibility = '';
    for (const [el, value, priority] of hidden) {
      if (value) el.style.setProperty('visibility', value, priority); else el.style.removeProperty('visibility');
    }
    hidden = [];
  }

  let under = null;
  const looked = new WeakSet();
  function onPictureOver(e) {
    const el = e.target.closest && e.target.closest('img, svg');
    under = e.target;
    if (!el || looked.has(el) || !/^(auto|default)$/.test(getComputedStyle(e.target).cursor) || e.target.closest(CONTROL)) return;
    looked.add(el);
    const p = pictureAt(e.target);
    if (p) p.el.setAttribute('data-pl-zoom', '');
  }

  /// A click on a picture opens it large, unless the page does something with the click itself.
  function onPictureClick(e) {
    if (e.button !== 0 || e.detail > 1 || !e.target.closest || !e.target.closest('img, svg') || e.target.closest(CONTROL)) return;
    const p = pictureAt(e.target), cursor = getComputedStyle(e.target).cursor;
    if (!p || !(/^(auto|default)$/.test(cursor) || (cursor === 'zoom-in' && p.el.hasAttribute('data-pl-zoom')))) return;
    let answered = false;
    const mine = n => { const x = n.nodeType === 1 ? n : n.parentElement; return !!x && !!x.closest('[data-pl], .pl-s, #paperlens-tip, #paperlens-menu'); };
    const watch = new MutationObserver(list => { if (list.some(m => m.attributeName !== 'data-pl-zoom' && !mine(m.target))) answered = true; });
    watch.observe(p.figure || p.el, { attributes: true, childList: true, characterData: true, subtree: true });
    watch.observe(document.body, { childList: true });
    setTimeout(() => {
      watch.disconnect();
      const sel = window.getSelection();
      if (answered || e.defaultPrevented || (sel && !sel.isCollapsed)) return;
      post({ type: 'picture', at: p.at, file: p.file });
    }, 90);
  }

  function onClick(e) {
    const far = e.target.closest && e.target.closest('.pl-far');
    const marks = Marks.tokensAt(e.target).concat(far ? far.dataset.far.split(' ') : []);
    const sel = window.getSelection();
    if (marks.length && (!sel || sel.isCollapsed) && !e.target.closest('a')) {
      keepPlace(e.target);
      state.active = Marks.next(marks, state.last);
      showActive();
      post({ type: 'markClick', marks: [state.active] });
    }
    if (!state.linked) return;
    const span = e.target.closest && e.target.closest('.pl-s');
    const ref = span && sentenceRef(span);
    if (ref) post(Object.assign({ type: 'click' }, ref));
  }

  function setOptions(o) {
    if (o && (o.side === 'ko' || o.side === 'src')) state.side = o.side;
    if (o && o.lang) state.lang = o.lang;
    if (o && typeof o.linked === 'boolean') {
      state.linked = o.linked;
      document.documentElement.toggleAttribute('data-pl-bare', o.linked && state.side === 'ko');
      hideTip();
      if (!o.linked) clearRemote();
    }
    if (state.marks) quietly(paintMarks);
  }

  // ---- lifecycle ------------------------------------------------------------------------------

  function start() {
    ensureChrome();
    state.pencil = Marks.pencil();
    document.addEventListener('mouseover', onOver, { passive: true, capture: true });
    // Not when the page only keeps its place in a new width: the pair of a clicked sentence stays coloured.
    document.addEventListener('scroll', () => { if (!settling) hideTip(); }, { passive: true, capture: true });
    document.addEventListener('wheel', hideTip, { passive: true, capture: true });
    document.addEventListener('mouseleave', hideTip, { passive: true });
    window.addEventListener('scroll', onScroll, { passive: true });
    document.addEventListener('scroll', () => { hideGhost(); follow(); }, { passive: true, capture: true });
    window.addEventListener('resize', onResize, { passive: true });
    new ResizeObserver(follow).observe(document.body);
    document.addEventListener('mousemove', onMove, { passive: true, capture: true });
    document.addEventListener('mouseleave', hideGhost, { passive: true });
    document.addEventListener('click', onGapClick, { passive: true, capture: true });
    document.addEventListener('click', onClick, { passive: true, capture: true });
    document.addEventListener('click', onPictureClick, { passive: true, capture: true });
    document.addEventListener('mouseover', onPictureOver, { passive: true, capture: true });
    // Tells the app before its menu opens whether a picture is under the pointer.
    document.addEventListener('contextmenu', e => {
      const p = pictureAt(e.target);
      post({ type: 'pictureMenu', at: p ? p.at : -1, file: p ? p.file : 0 });
    }, { passive: true, capture: true });
    document.addEventListener('mouseup', e => { if (!(menu && menu.contains(e.target))) setTimeout(onSelectionEnd, 0); }, { passive: true, capture: true });
    document.addEventListener('mousedown', e => { clearActive(); if (!(menu && menu.contains(e.target))) hideMenu(); }, { passive: true, capture: true });
    // Sites that re-render (or load more content) get the translation applied again.
    state.observer = new MutationObserver(() => {
      if (state.busy || state.mode !== 'translation') return;
      clearTimeout(state.timer);
      state.timer = setTimeout(apply, 400);
    });
    state.observer.observe(document.body, { childList: true, subtree: true, characterData: true });
  }

  window.__paperlens = {
    extract, apply, setTranslations, setMode, setOptions, receive, anchor, setMarks, setFollowUp, scrollToMark,
    searching: () => state.pencil.found(),
    setBookmark, bookmarkHere, showBookmark: () => { if (line) aimAtLine(false); },
    // The other pane comes along.
    returnTo: place => { if (place && place.p > 0) hold(() => { followScroll(place); state.suppressUntil = 0; }); },
    report: reportPlace,
    pictures: all => JSON.stringify(describePictures(all)), pictureRect, pictureDone,
    pictureData: (i, k) => { const e = listed[i] && listed[i].els[k]; return e ? bestSource(e) : null; },
    sidsOf: (span) => { const r = sentenceRef(span); return JSON.stringify(r ? r.sids : []); },
    stats: () => JSON.stringify({ applied: state.applied.size, known: Object.keys(state.translations).length, mode: state.mode }),
  };
  start();
})();
