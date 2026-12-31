/* PaperLens reader view. Vanilla ES2020, no dependencies except KaTeX (window.katex, optional). */
(function () {
  'use strict';

  const T = window.PLText;

  const PH_RE = /⟦([^⟧]+)⟧/g;
  const HAS_PH_RE = /⟦[^⟧]+⟧/;
  const MODES = ['translation', 'compare'];
  const THEMES = ['auto', 'light', 'dark'];

  const state = {
    doc: null,
    mode: 'translation',
    fontSize: 17,
    theme: 'auto',
    embedded: false,
    basePath: '',
    root: null,
    rows: new Map(),       // paragraphId -> { row, para, kind, prefix }
    rowList: [],           // paragraph rows in document order (for top paragraph lookup)
    open: new Set(),       // paragraph ids whose original is expanded (translation mode)
    mathCache: new Map(),
    active: null,
    hlGroup: null,
    hlEls: [],
    crumb: [],
    crumbEl: null,
    readySent: false,
    listenersBound: false,
    scrollTimer: null,
  };

  /* ---------- bridge ---------- */

  function post(type, extra) {
    const msg = Object.assign({ type: type }, extra || {});
    try {
      const h = window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.paperlens;
      if (h) h.postMessage(msg);
    } catch (e) { /* ignore */ }
    try { window.dispatchEvent(new CustomEvent('paperlens:' + type, { detail: msg })); } catch (e) { /* ignore */ }
  }

  /* ---------- small DOM helpers ---------- */

  function el(tag, cls, attrs) {
    const n = document.createElement(tag);
    if (cls) n.className = cls;
    if (attrs) for (const k in attrs) if (attrs[k] != null) n.setAttribute(k, attrs[k]);
    return n;
  }

  function translations() {
    const t = state.doc && state.doc.translation;
    return (t && t.paragraphs) || {};
  }

  function resolvePath(p) {
    if (!p) return p;
    if (/^[a-z][a-z0-9+.-]*:/i.test(p) || p.startsWith('/')) return p;
    const enc = p.split('/').map(function (seg) {
      try { return encodeURIComponent(decodeURIComponent(seg)); } catch (e) { return encodeURIComponent(seg); }
    }).join('/');
    return state.basePath + enc;
  }

  /* ---------- math ---------- */

  function katexHTML(tex, display) {
    if (!window.katex) return null;
    try {
      return window.katex.renderToString(tex, { displayMode: display, throwOnError: false, strict: 'ignore', output: 'htmlAndMathml' });
    } catch (e) {
      return null;
    }
  }

  function mathSpan(id) {
    const span = el('span', 'pl-math');
    const map = (state.doc && state.doc.paper && state.doc.paper.inlineMath) || {};
    const tex = map[id];
    if (tex == null) {
      span.textContent = '⟦' + id + '⟧';
      span.classList.add('pl-math-missing');
      return span;
    }
    let html = state.mathCache.get(id);
    if (html === undefined) {
      html = katexHTML(tex, false);
      state.mathCache.set(id, html);
    }
    if (html) span.innerHTML = html;
    else { span.textContent = tex; span.classList.add('pl-math-raw'); }
    return span;
  }

  function appendRich(parent, text) {
    text = text == null ? '' : String(text);
    let last = 0;
    PH_RE.lastIndex = 0;
    let m;
    while ((m = PH_RE.exec(text))) {
      if (m.index > last) parent.appendChild(document.createTextNode(text.slice(last, m.index)));
      parent.appendChild(mathSpan(m[1]));
      last = PH_RE.lastIndex;
    }
    if (last < text.length) parent.appendChild(document.createTextNode(text.slice(last)));
  }

  /* ---------- sentence groups ---------- */

  // Returns { src: Map(sourceSentenceId -> group), ko: [group per translated sentence] | null }
  function computeGroups(para, tp) {
    const pid = para.id;
    const sids = (para.sentences || []).map(function (s) { return s.id; });
    const src = new Map();
    const usable = tp && tp.status === 'done' && Array.isArray(tp.sentences) && tp.sentences.length > 0;
    if (!usable) {
      sids.forEach(function (sid, i) { src.set(sid, pid + ':u' + i); });
      return { src: src, ko: null };
    }
    if (tp.alignment === 'paragraph') {
      const g = pid + ':*';
      sids.forEach(function (sid) { src.set(sid, g); });
      return { src: src, ko: tp.sentences.map(function () { return g; }) };
    }
    // Union-find over translated sentence indices; components sharing a source sentence merge.
    const n = tp.sentences.length;
    const parent = Array.from({ length: n }, function (_, i) { return i; });
    function find(i) { while (parent[i] !== i) { parent[i] = parent[parent[i]]; i = parent[i]; } return i; }
    function union(a, b) { a = find(a); b = find(b); if (a !== b) { if (a < b) parent[b] = a; else parent[a] = b; } }
    const bySid = new Map();
    tp.sentences.forEach(function (s, k) {
      (Array.isArray(s.src) ? s.src : []).forEach(function (sid) {
        if (!bySid.has(sid)) bySid.set(sid, []);
        bySid.get(sid).push(k);
      });
    });
    bySid.forEach(function (ks) { for (let i = 1; i < ks.length; i++) union(ks[0], ks[i]); });
    const ko = tp.sentences.map(function (_, k) { return pid + ':' + find(k); });
    sids.forEach(function (sid, i) {
      const ks = bySid.get(sid);
      src.set(sid, ks && ks.length ? pid + ':' + find(ks[0]) : pid + ':u' + i);
    });
    return { src: src, ko: ko };
  }

  /* ---------- paragraph rows ---------- */

  const KIND_TAG = { title: 'h1', h1: 'h2', h2: 'h3', h3: 'h4', h4: 'h5' };

  function makePrefix(prefix) {
    if (!prefix) return null;
    const s = el('span', prefix.cls);
    s.textContent = prefix.text;
    return s;
  }

  function paraRow(para, kind, prefix) {
    const tag = KIND_TAG[kind] || 'div';
    const row = el('div', 'pl-row pl-k-' + kind);
    row.dataset.pid = para.id;
    row.id = 'pl-' + para.id;
    if (kind === 'li') row.setAttribute('role', 'listitem');
    const srcCell = el(tag, 'pl-cell pl-src', { lang: 'en' });
    const koCell = el(tag, 'pl-cell pl-ko', { lang: lang() });
    row.appendChild(srcCell);
    row.appendChild(koCell);
    const entry = { row: row, para: para, kind: kind, prefix: prefix, src: srcCell, ko: koCell };
    state.rows.set(para.id, entry);
    fillRow(entry);
    return row;
  }

  /** The language of the translation, and what it puts between two sentences. */
  function lang() { return (state.doc && state.doc.translation && state.doc.translation.targetLanguage) || 'ko'; }
  function gap() { return /^(ja|zh)/.test(lang()) ? '' : ' '; }
  const ABSTRACT = { ko: '초록', ja: '概要', 'zh-Hans': '摘要', 'zh-Hant': '摘要', es: 'Resumen', fr: 'Résumé', de: 'Zusammenfassung' };

  function appendSentences(cell, sentences, groupOf, withSid) {
    sentences.forEach(function (s, i) {
      if (i > 0 && (s.text != null || gap())) cell.appendChild(document.createTextNode(' '));
      const span = el('span', 'pl-s');
      if (withSid && s.id) span.dataset.sid = s.id;
      const g = groupOf(s, i);
      if (g) span.dataset.group = g;
      appendRich(span, s.text != null ? s.text : s.ko);
      cell.appendChild(span);
    });
  }

  function badge(text, cls) {
    const b = el('span', 'pl-badge ' + cls);
    b.textContent = text;
    return b;
  }

  function fillRow(entry) {
    const para = entry.para;
    const tp = translations()[para.id];
    const groups = computeGroups(para, tp);
    const sents = para.sentences || [];
    const row = entry.row;

    entry.src.textContent = '';
    entry.ko.textContent = '';

    // original side
    const p1 = makePrefix(entry.prefix);
    if (p1) entry.src.appendChild(p1);
    const srcText = el('span', 'pl-text');
    appendSentences(srcText, sents, function (s) { return groups.src.get(s.id); }, true);
    entry.src.appendChild(srcText);

    // translation side
    const p2 = makePrefix(entry.prefix);
    if (p2) entry.ko.appendChild(p2);
    const koText = el('span', 'pl-text');
    let st;
    if (!tp) st = 'pending';
    else if (tp.status === 'failed') st = 'failed';
    else if (groups.ko) st = 'done';
    else st = 'failed';

    if (st === 'done') {
      appendSentences(koText, tp.sentences, function (_, k) { return groups.ko[k]; }, false);
      Array.prototype.forEach.call(koText.children, function (span, k) {
        const src = tp.sentences[k] && Array.isArray(tp.sentences[k].src) ? tp.sentences[k].src : [];
        if (src.length) span.dataset.src = src.join(' ');
      });
      entry.ko.appendChild(koText);
    } else {
      koText.classList.add('pl-fallback');
      koText.setAttribute('lang', 'en');
      appendSentences(koText, sents, function () { return null; }, false);
      entry.ko.appendChild(koText);
      const status = el('span', 'pl-status');
      if (st === 'pending') {
        status.appendChild(badge(T('Translating'), 'pl-badge-pending'));
      } else {
        status.appendChild(badge(T('Failed'), 'pl-badge-failed'));
        const btn = el('button', 'pl-retry', { type: 'button' });
        btn.dataset.retry = para.id;
        btn.textContent = T('Try again');
        status.appendChild(btn);
        if (tp && (tp.errorDetail || tp.error)) {
          const why = el('span', 'pl-reason');
          why.textContent = String(tp.errorDetail || tp.error);
          status.appendChild(why);
        }
      }
      entry.ko.appendChild(status);
    }

    row.classList.remove('pl-st-pending', 'pl-st-failed', 'pl-st-done', 'pl-align-paragraph');
    row.classList.add('pl-st-' + st);
    if (st === 'done' && tp.alignment === 'paragraph') row.classList.add('pl-align-paragraph');
    row.classList.toggle('pl-open', state.open.has(para.id));
    paintMarks(entry);
  }

  /* ---------- memos and questions: marks and the selection menu ---------- */

  function spanSids(span) {
    if (span.dataset.sid) return [span.dataset.sid];
    return span.dataset.src ? span.dataset.src.split(' ') : [];
  }

  const Marks = window.__plMarks;

  // What a cell shows: 'src' also for a paragraph that has no translation yet.
  function sideOf(entry, cell) { return cell === entry.ko && entry.row.classList.contains('pl-st-done') ? 'ko' : 'src'; }

  function flat(cell) {
    return Marks.flatten(cell.querySelector('.pl-text'), function (n) { return n.classList.contains('pl-math'); });
  }

  const bandWatch = new ResizeObserver(function (list) { list.forEach(function (e) { drawBands(e.target); }); });

  function drawBands(cell) {
    const text = cell.querySelector('.pl-text');
    if (text && text.querySelector('[data-pl-mk]')) Marks.bands(text, state.active);
  }

  function drawAllBands() { state.root.querySelectorAll('.pl-bands').forEach(function (n) { Marks.bands(n.parentElement, state.active); }); }

  // Colours the words a memo or a question was made on. The same place in the other language is not coloured;
  // it gets a dotted line where the words themselves are not on screen (pl-far) or are gone (pl-lost).
  function paintMarks(entry) {
    const row = entry.row, pid = entry.para.id;
    Marks.clear(row);
    row.querySelectorAll('.pl-far').forEach(function (n) { n.classList.remove('pl-far', 'pl-lost'); delete n.dataset.far; });
    // Everything is looked up first and painted then: painting cuts the text into pieces.
    const flats = new Map(), items = new Map();
    const flatOf = function (cell) {
      if (!flats.has(cell)) flats.set(cell, flat(cell));
      return flats.get(cell);
    };
    const put = function (cell, at, m) {
      if (!at) return;
      if (!items.has(cell)) items.set(cell, []);
      items.get(cell).push({ at: at, kind: m.kind, token: m.kind + ':' + m.id });
    };
    (state.marks || []).forEach(function (m) {
      const token = m.kind + ':' + m.id;
      const pieces = m.pieces || [], here = pieces.filter(function (p) { return p.paragraphID === pid; });
      if (!here.length && (pieces.length || m.paragraphID !== pid)) return;
      const cells = [entry.ko, entry.src];
      const point = function (cell, cls) {
        sentencesIn(cell, m.paragraphID === pid ? m.sentenceIDs || [] : []).forEach(function (n) {
          n.classList.add('pl-far');
          if (cls) n.classList.add(cls);
          n.dataset.far = (n.dataset.far ? n.dataset.far + ' ' : '') + token;
        });
      };
      if (!here.length) {
        // Made without a selection: the whole sentences.
        cells.forEach(function (cell) {
          sentencesIn(cell, m.sentenceIDs || []).forEach(function (n) { put(cell, Marks.within(flatOf(cell), n), m); });
        });
        return;
      }
      here.forEach(function (piece) {
        let found = null;
        cells.forEach(function (cell) {
          const side = sideOf(entry, cell);
          if (piece.side ? piece.side !== side : found && found !== side) return;
          const at = Marks.find(flatOf(cell), piece);
          if (!at) return;
          put(cell, at, m);
          found = side;
        });
        cells.forEach(function (cell) { if (!found) point(cell, 'pl-lost'); else if (sideOf(entry, cell) !== found) point(cell); });
      });
    });
    [entry.ko, entry.src].forEach(function (cell) {
      if (!items.has(cell)) { bandWatch.unobserve(cell); return; }
      Marks.paint(flats.get(cell), items.get(cell));
      drawBands(cell);
      bandWatch.observe(cell);
    });
    if (state.active) showActive(row);
  }

  // Spans of those source sentences in a cell; all of them for an empty list.
  function sentencesIn(cell, sids) {
    const fallback = cell.querySelector('.pl-fallback');
    const own = fallback ? (state.rows.get(cell.parentElement.dataset.pid).para.sentences || []) : null;
    return Array.prototype.filter.call(cell.querySelectorAll('.pl-s'), function (n, i) {
      const ids = own ? (own[i] ? [own[i].id] : []) : spanSids(n);
      return !sids.length || ids.some(function (id) { return sids.indexOf(id) >= 0; });
    });
  }

  function paintAllMarks() { state.rows.forEach(paintMarks); }

  function onScreen(n) { return n.getClientRects().length > 0; }

  // Marks at a click: the coloured words, or the dotted sentence that stands for them.
  function marksAt(t) {
    const tokens = Marks.tokensAt(t);
    if (tokens.length) return tokens;
    const far = t.closest('.pl-far');
    const plain = far && !far.classList.contains('pl-lost') && (state.mode === 'compare' || far.closest('.pl-row').classList.contains('pl-open'));
    return far && !plain ? far.dataset.far.split(' ') : [];
  }

  // The memo that is open: its words are coloured stronger until the next click in the text.
  function showActive(root) {
    const mine = function (list) { return list && list.split(' ').indexOf(state.active) >= 0; };
    root.querySelectorAll('[data-pl-mk]').forEach(function (n) { n.classList.toggle('pl-mk-on', !!mine(n.dataset.marks)); });
    root.querySelectorAll('.pl-bands path').forEach(function (n) { n.classList.toggle('pl-on', !!mine(n.dataset.of)); });
    root.querySelectorAll('.pl-far').forEach(function (n) { n.classList.toggle('pl-far-on', !!mine(n.dataset.far)); });
  }

  function clearActive() {
    state.last = state.active;
    state.active = null;
    document.querySelectorAll('.pl-mk-on, .pl-far-on, .pl-found, .pl-on').forEach(function (n) { n.classList.remove('pl-mk-on', 'pl-far-on', 'pl-found', 'pl-on'); });
  }

  /* ---------- the bookmark: a line "Read up to here" between two paragraphs ---------- */

  let lineEl = null, ghostEl = null, ghostAt = -1, ghostTimer = null, showWhenSet = false;

  // The outermost block that begins with the paragraph after row i (a figure, a list, a whole section);
  // null after the last one. Equations, tables and code after a paragraph belong to it.
  function blockAfter(i) {
    const row = state.rowList[i];
    let n = state.rowList[i + 1];
    if (!n) return null;
    while (n.parentElement && !n.parentElement.contains(row)) n = n.parentElement;
    return n;
  }

  // The space between paragraph i and what follows it, in the window.
  function gapAfter(i) {
    const n = blockAfter(i);
    let prev = n ? n.previousElementSibling : state.root.lastElementChild;
    if (prev && prev === lineEl) prev = prev.previousElementSibling;
    const top = (prev || state.rowList[i]).getBoundingClientRect().bottom;
    return { top: top, bottom: n ? n.getBoundingClientRect().top : top + 40 };
  }

  // The paragraph above the space at that height, -1 when there is text. Lines are spaced widely, so a few
  // pixels of a paragraph's box still are space. The title is not a place to stop at.
  function gapAt(y) {
    const list = state.rowList;
    let lo = 0, hi = list.length - 1, at = -1;
    while (lo <= hi) {
      const mid = (lo + hi) >> 1;
      if (list[mid].getBoundingClientRect().top <= y) { at = mid; lo = mid + 1; } else hi = mid - 1;
    }
    for (const i of [at, at - 1]) {
      if (i < 1) continue;
      const g = gapAfter(i);
      if (y >= g.top - 4 && y <= g.bottom + 4) return i;
    }
    return -1;
  }

  function bookmarkIndex() {
    const entry = state.bookmark && state.rows.get(state.bookmark.id);
    return entry ? state.rowList.indexOf(entry.row) : -1;
  }

  function lineBox(cls, when) {
    const line = el('div', cls);
    const label = el('b');
    label.textContent = T('Read up to here');
    line.appendChild(label);
    if (when) {
      const time = el('span');
      time.textContent = when;
      line.appendChild(time);
    }
    return line;
  }

  function paintBookmark() {
    if (lineEl) lineEl.remove();
    lineEl = null;
    hideGhost();
    const i = bookmarkIndex();
    const next = i < 0 ? null : blockAfter(i);
    if (i >= 0) {
      lineEl = lineBox('pl-line', state.bookmark.when);
      lineEl.title = T('Click to remove');
      if (next) next.parentElement.insertBefore(lineEl, next); else state.root.appendChild(lineEl);
    }
    // What lies before the line is fainter; the title stays.
    state.root.querySelectorAll('.pl-row').forEach(function (row) {
      const read = !!lineEl && !row.closest('.pl-header') && !!(lineEl.compareDocumentPosition(row) & Node.DOCUMENT_POSITION_PRECEDING);
      row.classList.toggle('pl-read', read);
    });
    fitLine();
  }

  // The line runs over the whole sheet, wider than the text column.
  function fitLine() { document.documentElement.style.setProperty('--pl-sheet', document.documentElement.clientWidth + 'px'); }

  function hideGhost() {
    clearTimeout(ghostTimer);
    ghostAt = -1;
    if (ghostEl) ghostEl.style.display = 'none';
    if (state.root) state.root.classList.remove('pl-at-gap');
  }

  function onMove(e) {
    const t = e.target;
    const i = e.buttons || !t.closest || t.closest('a, button, .pl-line') ? -1 : gapAt(e.clientY);
    if (i === ghostAt) return;
    hideGhost();
    if (i < 0 || i === bookmarkIndex()) return;
    ghostAt = i;
    // Not while the pointer only passes.
    ghostTimer = setTimeout(function () {
      if (!ghostEl) { ghostEl = lineBox('pl-ghost'); document.body.appendChild(ghostEl); }
      const g = gapAfter(i), box = state.root.getBoundingClientRect();
      const cell = state.rowList[i].querySelector('.pl-ko'), side = state.mode === 'compare' ? parseFloat(getComputedStyle(cell).paddingLeft) || 24 : 24;
      ghostEl.style.display = 'flex';
      ghostEl.style.left = (box.left + window.scrollX + side) + 'px';
      ghostEl.style.width = (box.width - 2 * side) + 'px';
      ghostEl.style.top = ((g.top + Math.min(g.bottom, g.top + 40)) / 2 + window.scrollY - 11) + 'px';
      state.root.classList.add('pl-at-gap');
    }, 90);
  }

  // True when the click was for the bookmark.
  function clickedGap(e) {
    const t = e.target;
    if (dragState.moved || t.closest('a, button')) return false;
    const i = t.closest('.pl-line') ? bookmarkIndex() : gapAt(e.clientY);
    if (i < 0) return false;
    post('bookmark', { id: i === bookmarkIndex() ? null : state.rowList[i].dataset.pid });
    return true;
  }

  let menuEl = null;
  let menuPick = null;
  let followUp = false;              // a conversation is open in the panel: what is selected can be added to it

  function labelMenu() {
    if (!menuEl) return;
    menuEl.classList.toggle('pl-menu-more', followUp);
    menuEl.querySelector('.pl-menu-ask').textContent = followUp ? T('New question') : T('Ask');
  }

  function hideMenu() { if (menuEl) menuEl.style.display = 'none'; menuPick = null; }

  // A drag stays in the language it began in: the other column is not selected along with it.
  function holdSide(e) {
    const cell = e.target.closest ? e.target.closest('.pl-cell') : null;
    state.root.classList.toggle('pl-pick-ko', !!cell && cell.classList.contains('pl-ko'));
    state.root.classList.toggle('pl-pick-src', !!cell && cell.classList.contains('pl-src'));
  }

  function onSelectionEnd() {
    const sel = window.getSelection();
    if (!sel || sel.isCollapsed || !sel.rangeCount) { hideMenu(); return; }
    const range = sel.getRangeAt(0);
    const startEl = range.startContainer.nodeType === 1 ? range.startContainer : range.startContainer.parentElement;
    const startCell = startEl && startEl.closest ? startEl.closest('.pl-row[data-pid] > .pl-cell') : null;
    if (!startCell) { hideMenu(); return; }
    // The words of every paragraph the selection touches, in one language.
    const name = startCell.classList.contains('pl-src') ? 'src' : 'ko';
    const pieces = [], sids = [];
    let first = null;
    for (let i = state.rowList.indexOf(startCell.parentElement); i >= 0 && i < state.rowList.length && range.intersectsNode(state.rowList[i]); i++) {
      const entry = state.rows.get(state.rowList[i].dataset.pid), cell = entry[name];
      if (!onScreen(cell)) continue;
      const piece = Marks.pick(flat(cell), range);
      if (!piece) continue;
      pieces.push({ paragraphID: entry.para.id, side: sideOf(entry, cell), text: piece.text.slice(0, 2000), before: piece.before });
      if (first) continue;
      first = entry;
      const own = cell.querySelector('.pl-fallback') ? entry.para.sentences || [] : null;
      cell.querySelectorAll('.pl-s').forEach(function (n, k) {
        if (!range.intersectsNode(n) || !Marks.pick(Marks.flatten(n, function (x) { return x.classList.contains('pl-math'); }), range)) return;
        (own ? (own[k] ? [own[k].id] : []) : spanSids(n)).forEach(function (id) { if (sids.indexOf(id) < 0) sids.push(id); });
      });
    }
    if (!first) { hideMenu(); return; }
    const text = pieces.map(function (p) { return p.text; }).join(' ');
    if (!menuEl) {
      menuEl = el('div', 'pl-menu');
      [['memo', T('Note')], ['follow', T('Follow up')], ['ask', T('Ask')]].forEach(function (item) {
        const b = el('button', 'pl-menu-btn pl-menu-' + item[0], { type: 'button' });
        b.textContent = item[1];
        b.addEventListener('mousedown', function (e) { e.preventDefault(); });
        b.addEventListener('click', function (e) {
          e.stopPropagation();
          if (menuPick) post('annotate', { action: item[0], id: menuPick.pid, sids: menuPick.sids, quote: menuPick.quote, pieces: menuPick.pieces });
          hideMenu();
          const s = window.getSelection();
          if (s) s.removeAllRanges();
        });
        menuEl.appendChild(b);
      });
      document.body.appendChild(menuEl);
      labelMenu();
    }
    menuPick = { pid: first.para.id, sids: sids, quote: text.slice(0, 2000), pieces: pieces };
    const rects = range.getClientRects();
    const last = rects.length ? rects[rects.length - 1] : range.getBoundingClientRect();
    menuEl.style.display = 'flex';
    const w = menuEl.offsetWidth || 110;
    const x = Math.min(Math.max(8, last.right - w / 2), document.documentElement.clientWidth - w - 8);
    menuEl.style.left = (x + window.scrollX) + 'px';
    menuEl.style.top = (last.bottom + window.scrollY + 8) + 'px';
  }

  // Non-paragraph label row (e.g. "Abstract" / "초록"); both cells, no paragraph id.
  function labelRow(cls, en, ko) {
    const row = el('div', 'pl-row pl-label-row ' + cls);
    const a = el('div', 'pl-cell pl-src', { lang: 'en' });
    a.textContent = en;
    const b = el('div', 'pl-cell pl-ko', { lang: lang() });
    b.textContent = ko;
    row.appendChild(a);
    row.appendChild(b);
    return row;
  }

  /* ---------- non-translatable blocks ---------- */

  // A block that both languages share. Side by side it stands in both panes; the copy is made when it is first needed.
  function paired(block) {
    const pair = el('div', 'pl-pair'), one = el('div', 'pl-one');
    one.appendChild(block);
    pair.appendChild(one);
    return pair;
  }

  function fillPairs() {
    state.root.querySelectorAll('.pl-pair').forEach(function (pair) {
      if (pair.children.length > 1) return;
      const two = el('div', 'pl-two', { 'aria-hidden': 'true' });
      Array.from(pair.firstChild.children).forEach(function (n) {
        const copy = n.cloneNode(true);
        copy.removeAttribute('id');
        two.appendChild(copy);
      });
      two.querySelectorAll('img').forEach(watchImage);
      pair.appendChild(two);
    });
    fitPairs();
  }

  // What is wider than a pane: a formula is drawn smaller, down to 70 %, and then stands across both panes
  // like a table that does not fit.
  function fitPairs() {
    const root = state.root;
    root.querySelectorAll('.pl-pair.pl-wide').forEach(function (p) { p.classList.remove('pl-wide'); });
    root.querySelectorAll('.pl-eq-math[style]').forEach(function (m) { m.removeAttribute('style'); });
    if (state.mode !== 'compare' || !window.matchMedia('(min-width: 760px)').matches) return;
    const tooWide = Array.from(root.querySelectorAll('.pl-one .pl-table-scroll, .pl-one .pl-eq-math, .pl-one .pl-code'))
      .map(function (box) { return { box: box, part: box.clientWidth / box.scrollWidth }; })
      .filter(function (x) { return x.box.scrollWidth > x.box.clientWidth + 1; });
    tooWide.forEach(function (x) {
      const pair = x.box.closest('.pl-pair');
      if (!x.box.classList.contains('pl-eq-math')) { if (!x.box.classList.contains('pl-code')) pair.classList.add('pl-wide'); return; }
      if (x.part < 0.7) { pair.classList.add('pl-wide'); return; }
      pair.querySelectorAll('.pl-eq-math').forEach(function (m) { m.style.fontSize = (x.part * 0.985).toFixed(3) + 'em'; });
    });
  }

  function equationBlock(b) {
    const wrap = el('div', 'pl-row pl-span pl-eq' + (b.number ? '' : ' pl-eq-plain'), { id: b.id || null });
    const gutter = el('span', 'pl-eq-gutter', { 'aria-hidden': 'true' });
    const math = el('div', 'pl-eq-math');
    const html = katexHTML(b.latex || '', true);
    if (html) math.innerHTML = html;
    else { math.textContent = b.latex || ''; math.classList.add('pl-math-raw'); }
    const num = el('span', 'pl-eq-num');
    num.textContent = b.number || '';
    wrap.appendChild(gutter);
    wrap.appendChild(math);
    wrap.appendChild(num);
    return wrap;
  }

  function codeBlock(b) {
    const wrap = el('div', 'pl-row pl-span pl-codeblock', { id: b.id || null });
    const pre = el('pre', 'pl-code', { lang: 'en' });
    const code = el('code');
    code.textContent = b.text || '';
    pre.appendChild(code);
    wrap.appendChild(pre);
    return wrap;
  }

  /// The picture of a button, or a word about it when its file is not there.
  function showImage(btn, label, again) {
    const img = el('img', null, { src: resolvePath(btn.dataset.path) + (again ? '?again=' + again : ''), alt: label, decoding: 'async', draggable: 'false' });
    watchImage(img);
    btn.classList.remove('pl-img-missing');
    btn.replaceChildren(img);
  }

  function watchImage(img) {
    img.addEventListener('error', function () {
      const btn = img.closest('.pl-img-btn');
      if (!btn) return;
      btn.classList.add('pl-img-missing');
      btn.dataset.label = img.alt;
      missingText(btn);
    }, { once: true });
  }

  function missingText(btn) {
    if (state.imagesComing) { btn.textContent = T('Downloading the figures...'); return; }
    const again = el('span', 'pl-img-again');
    again.textContent = T('Download again');
    btn.replaceChildren(T("Couldn't download the figures. "), again);
  }

  function figureBlock(b) {
    const fig = el('figure', 'pl-figure', { id: b.id || null });
    const imgs = el('div', 'pl-row pl-span pl-fig-imgs');
    (b.images || []).forEach(function (path, i) {
      const btn = el('button', 'pl-img-btn', { type: 'button', 'aria-label': T('View figure %1 larger', (b.label || 'Figure') + (b.images.length > 1 ? ' (' + (i + 1) + ')' : '')) });
      btn.dataset.path = path;
      btn.dataset.figure = b.id || '';
      if (b.svg && b.svg[path]) {
        // TikZ pictures: inline markup so foreignObject text and fonts render.
        const holder = el('div', 'pl-inline-svg pl-drawing');
        sanitizeInto(holder, b.svg[path]);
        btn.appendChild(holder);
        imgs.appendChild(btn);
        return;
      }
      showImage(btn, b.label || '');
      imgs.appendChild(btn);
    });
    fig.appendChild(paired(imgs));
    fig.appendChild(captionRow(b));
    return fig;
  }

  function captionRow(b) {
    const prefix = b.label ? { cls: 'pl-label', text: b.label } : null;
    if (b.caption) return paraRow(b.caption, 'caption', prefix);
    const row = el('div', 'pl-row pl-span pl-k-caption');
    if (b.label) row.appendChild(makePrefix(prefix));
    return row;
  }

  function sanitizeInto(container, html) {
    const t = document.createElement('template');
    t.innerHTML = html || '';
    const frag = t.content;
    frag.querySelectorAll('script,style,iframe,object,embed,link,meta,form,input,textarea,select,button,frame,frameset,base').forEach(function (n) { n.remove(); });
    frag.querySelectorAll('*').forEach(function (n) {
      Array.from(n.attributes).forEach(function (a) {
        const nm = a.name.toLowerCase();
        if (nm.startsWith('on')) n.removeAttribute(a.name);
        else if ((nm === 'href' || nm === 'src' || nm === 'xlink:href' || nm === 'action') && /^\s*javascript:/i.test(a.value)) n.removeAttribute(a.name);
        else if (nm === 'id') n.removeAttribute(a.name); // avoid id collisions with reader ids
      });
      if (n.tagName === 'IMG' && n.getAttribute('src')) n.setAttribute('src', resolvePath(n.getAttribute('src')));
    });
    // inline math placeholders inside table text (if any)
    const walker = document.createTreeWalker(frag, NodeFilter.SHOW_TEXT);
    const hits = [];
    while (walker.nextNode()) if (HAS_PH_RE.test(walker.currentNode.nodeValue)) hits.push(walker.currentNode);
    hits.forEach(function (tn) {
      const span = document.createElement('span');
      appendRich(span, tn.nodeValue);
      tn.parentNode.replaceChild(span, tn);
    });
    container.appendChild(frag);
  }

  function tableBlock(b) {
    const wrap = el('div', 'pl-tableblock', { id: b.id || null });
    wrap.appendChild(captionRow(b));
    const row = el('div', 'pl-row pl-span pl-table-row');
    const scroll = el('div', 'pl-table-scroll', { tabindex: '0', role: 'region', 'aria-label': b.label || 'Table', lang: 'en' });
    sanitizeInto(scroll, b.html);
    row.appendChild(scroll);
    wrap.appendChild(paired(row));
    return wrap;
  }

  function listBlock(b) {
    const wrap = el('div', 'pl-list' + (b.ordered ? ' pl-ol' : ' pl-ul'), { id: b.id || null, role: 'list' });
    (b.items || []).forEach(function (item, i) {
      const prefix = { cls: 'pl-marker', text: b.ordered ? (i + 1) + '.' : '•' };
      wrap.appendChild(paraRow(item, 'li', prefix));
    });
    return wrap;
  }

  function renderBlock(b) {
    switch (b && b.type) {
      case 'paragraph': return paraRow(b, 'p', null);
      case 'equation': return paired(equationBlock(b));
      case 'figure': return figureBlock(b);
      case 'table': return tableBlock(b);
      case 'list': return listBlock(b);
      case 'code': return paired(codeBlock(b));
      default: return null;
    }
  }

  /* ---------- document ---------- */

  function formatDate(s) {
    if (!s || typeof s !== 'string') return null;
    const m = /^(\d{4}-\d{2}-\d{2})/.exec(s);
    return m ? m[1] : null;
  }

  function paintCrumb() {
    if (!state.crumbEl) return;
    state.crumbEl.textContent = state.crumb.join('  /  ');
    state.crumbEl.hidden = !state.crumb.length;
  }

  function build() {
    const root = state.root;
    const paper = state.doc.paper || {};
    state.rows.clear();
    state.hlGroup = null;
    state.hlEls = [];
    root.textContent = '';

    const header = el('header', 'pl-header');
    // Where the paper is filed (app only): "folder / kind".
    state.crumbEl = el('p', 'pl-crumb');
    header.appendChild(state.crumbEl);
    paintCrumb();
    if (paper.title) header.appendChild(paraRow(paper.title, 'title', null));
    const metaRow = el('div', 'pl-row pl-span pl-meta');
    if (Array.isArray(paper.authors) && paper.authors.length) {
      const a = el('p', 'pl-authors', { lang: 'en' });
      a.textContent = paper.authors.join(', ');
      metaRow.appendChild(a);
    }
    const bits = [];
    if (paper.arxivId) bits.push('arXiv:' + paper.arxivId);
    const pub = formatDate(paper.meta && paper.meta.published);
    if (pub) bits.push(pub);
    if (bits.length) {
      const m = el('p', 'pl-pubinfo', { lang: 'en' });
      m.textContent = bits.join('  ·  ');
      metaRow.appendChild(m);
    }
    if (metaRow.childNodes.length) header.appendChild(metaRow);
    root.appendChild(header);

    if (paper.abstract) {
      const abs = el('section', 'pl-abstract', { id: 'abstract' });
      abs.appendChild(labelRow('pl-abstract-label', 'Abstract', ABSTRACT[lang()] || 'Abstract'));
      abs.appendChild(paraRow(paper.abstract, 'p', null));
      root.appendChild(abs);
    }

    (paper.sections || []).forEach(function (sec) {
      const lvl = Math.min(4, Math.max(1, sec.level | 0 || 1));
      const s = el('section', 'pl-section pl-l' + lvl, { id: sec.id || null });
      const prefix = sec.number ? { cls: 'pl-num', text: sec.number } : null;
      if (sec.heading) {
        s.appendChild(paraRow(sec.heading, 'h' + lvl, prefix));
      } else if (sec.number) {
        const r = el('div', 'pl-row pl-span pl-k-h' + lvl);
        r.appendChild(makePrefix(prefix));
        s.appendChild(r);
      }
      (sec.blocks || []).forEach(function (b) {
        const n = renderBlock(b);
        if (n) s.appendChild(n);
      });
      root.appendChild(s);
    });

    state.rowList = Array.from(root.querySelectorAll('.pl-row[data-pid]'));
  }

  /* ---------- hover ---------- */

  function clearHighlight() {
    state.hlEls.forEach(function (n) { n.classList.remove('hl'); });
    state.hlEls = [];
    state.hlGroup = null;
  }

  function setHighlight(g) {
    if (g === state.hlGroup) return;
    clearHighlight();
    if (!g) return;
    state.hlGroup = g;
    const sel = '[data-group="' + (window.CSS && CSS.escape ? CSS.escape(g) : g.replace(/"/g, '\\"')) + '"]';
    state.hlEls = Array.from(state.root.querySelectorAll(sel));
    state.hlEls.forEach(function (n) { n.classList.add('hl'); });
  }

  function onOver(e) {
    const t = e.target && e.target.closest ? e.target.closest('[data-group]') : null;
    // Colour shows which sentences belong together: only where both languages are on screen.
    const both = t && (state.mode === 'compare' || t.closest('.pl-row.pl-open'));
    setHighlight(both ? t.dataset.group : null);
  }

  /* ---------- clicks ---------- */

  const dragState = { x: 0, y: 0, moved: false };

  function onClick(e) {
    const t = e.target;
    if (!t || !t.closest) return;
    const retry = t.closest('button.pl-retry');
    if (retry) {
      const id = retry.dataset.retry;
      retry.disabled = true;
      retry.textContent = T('Requested');
      post('retry', { id: id });
      return;
    }
    const imgBtn = t.closest('.pl-img-btn');
    if (imgBtn) {
      if (imgBtn.classList.contains('pl-img-missing')) {
        if (!state.imagesComing) post('fetchImages', {});
        return;
      }
      post('openImage', { figure: imgBtn.dataset.figure, path: imgBtn.dataset.path });
      return;
    }
    if (t.closest('a, button, .pl-table-scroll')) return;
    if (clickedGap(e)) return;
    const row = t.closest('.pl-row[data-pid]');
    if (!row) return;
    // Ignore clicks that end a drag-selection (copying text); a double-click's word selection is fine.
    if (dragState.moved) return;
    const id = row.dataset.pid;
    const marked = marksAt(t);
    if (marked.length) {
      keepPlace(t);
      state.active = Marks.next(marked, state.last);
      showActive(state.root);
      post('markClick', { marks: [state.active] });
      return;
    }
    const groupEl = t.closest('[data-group]');
    post('paragraphClick', { id: id, group: groupEl ? groupEl.dataset.group : null, sid: groupEl && groupEl.dataset.sid ? groupEl.dataset.sid : null });
    if (state.mode === 'translation') api.toggleOriginal(id);
  }

  /* ---------- scroll position ---------- */

  const TOP_OFFSET = 12;

  function topRow() { return rowAt(TOP_OFFSET); }

  // The first paragraph that reaches below a line of the window.
  function rowAt(edge) {
    const list = state.rowList;
    let lo = 0, hi = list.length - 1, ans = -1;
    while (lo <= hi) {
      const mid = (lo + hi) >> 1;
      const r = list[mid].getBoundingClientRect();
      if (r.bottom > edge) { ans = mid; hi = mid - 1; } else lo = mid + 1;
    }
    return ans >= 0 ? list[ans] : null;
  }

  function scrolled() {
    state.scrollTimer = null;
    tellPlace();
    if (!settling) keepPlace();
  }

  // The line of the window that is read at.
  function eyes() { return Math.max(80, window.innerHeight * 0.3); }

  // Where the paper is left, for the next time it is opened: the paragraph at that line and how much of it is above.
  function tellPlace() {
    const y = eyes(), row = rowAt(y) || state.rowList[state.rowList.length - 1];
    if (!row) return;
    const r = row.getBoundingClientRect(), rest = document.documentElement.scrollHeight - window.innerHeight;
    post('place', { paper: state.doc.paper.id, a: { id: row.dataset.pid, f: r.height ? (y - r.top) / r.height : 0, y: y }, p: rest > 0 ? window.scrollY / rest : 0 });
  }

  function returnTo(place) {
    const entry = place && place.a && state.rows.get(place.a.id);
    if (place && place.p > 0 && entry) aimAt(entry.row, place.a.f);
    else window.scrollTo(0, place ? place.p * (document.documentElement.scrollHeight - window.innerHeight) : 0);
  }

  function onScroll() {
    hideGhost();
    if (state.scrollTimer) return;
    state.scrollTimer = setTimeout(scrolled, 150);
  }

  // The place being read: when the window gets narrower or wider (a panel opens) the lines break anew, and what
  // was in front of the eyes has to stay there. The sentence at a third of the window, or the words clicked last.
  let place = null, settling = 0;

  function keepPlace(node) {
    if (!node) {
      const want = window.innerHeight * 0.3;
      let row = topRow();
      while (row && row.nextElementSibling && row.getBoundingClientRect().bottom < want) row = row.nextElementSibling;
      if (!row) { place = null; return; }
      node = Array.from(row.querySelectorAll('.pl-ko .pl-s')).find(function (s) { return onScreen(s) && s.getBoundingClientRect().bottom > want; }) || row;
    }
    place = { node: node, top: node.getBoundingClientRect().top, width: window.innerWidth };
  }

  function onResize() {
    fitLine();
    fitPairs();
    if (place && place.node.isConnected && place.width !== window.innerWidth && window.scrollY > 0 && !aiming) {
      window.scrollBy({ top: place.node.getBoundingClientRect().top - place.top, behavior: 'instant' });
    }
    // The steps of one change all go by the place from before it.
    clearTimeout(settling);
    settling = setTimeout(function () { settling = 0; keepPlace(); }, 400);
    onScroll();
  }

  // Run fn() while keeping the top-most visible paragraph at the same viewport offset.
  function preserveAnchor(fn) {
    const anchor = topRow();
    const before = anchor ? anchor.getBoundingClientRect().top : 0;
    fn();
    if (anchor && anchor.isConnected && window.scrollY > 0) {
      const after = anchor.getBoundingClientRect().top;
      if (Math.abs(after - before) > 0.5) window.scrollBy(0, after - before);
    }
  }

  // Brings a node (or the point after a share of its height) to the upper third of the window and keeps it there while
  // the pictures of a paper that was just opened come in above it. Ends as soon as the reader does anything.
  let stopAim = function () {}, aiming = false;

  function aimAt(node, part) {
    stopAim();
    aiming = true;
    const place = function (behavior) {
      const r = node.getBoundingClientRect(), y = r.top + (part || 0) * r.height + window.scrollY - eyes();
      window.scrollTo({ top: Math.max(0, y), behavior: behavior });
    };
    const opened = performance.now() - state.loadedAt < 2000;
    place(opened ? 'instant' : 'smooth');
    let height = document.body.scrollHeight;
    const watch = new ResizeObserver(function () {
      if (document.body.scrollHeight === height) return;
      height = document.body.scrollHeight;
      if (node.isConnected) place('instant'); else stopAim();
    });
    watch.observe(document.body);
    const ends = ['wheel', 'mousedown', 'keydown', 'touchstart'];
    const timer = setTimeout(function () { stopAim(); }, 6000);
    stopAim = function () {
      aiming = false;
      watch.disconnect();
      clearTimeout(timer);
      ends.forEach(function (e) { window.removeEventListener(e, stopAim, true); });
      stopAim = function () {};
    };
    ends.forEach(function (e) { window.addEventListener(e, stopAim, { capture: true, passive: true }); });
  }

  /* ---------- API ---------- */

  function applyMode(mode) {
    const html = document.documentElement;
    MODES.forEach(function (m) { html.classList.toggle('pl-mode-' + m, m === mode); });
    state.mode = mode;
    clearHighlight();
    if (mode === 'compare') fillPairs();
  }

  function applyTheme(theme) {
    const html = document.documentElement;
    if (theme === 'light' || theme === 'dark') html.setAttribute('data-theme', theme);
    else html.removeAttribute('data-theme');
    state.theme = theme;
  }

  function applyFont(font) {
    document.documentElement.toggleAttribute('data-sans', font === 'sans');
  }

  function applyFontSize(px) {
    const n = Math.max(11, Math.min(32, Number(px) || 17));
    document.documentElement.style.setProperty('--pl-fs', n + 'px');
    state.fontSize = n;
  }

  function ensureRoot() {
    let root = document.getElementById('pl-doc');
    if (!root) {
      root = el('main', 'pl-doc', { id: 'pl-doc' });
      document.body.appendChild(root);
    }
    // The edge between the two panes; while the panes open and close also the ground of the left one.
    if (!document.querySelector('.pl-sheet')) document.body.appendChild(el('div', 'pl-sheet', { 'aria-hidden': 'true' }));
    state.root = root;
    if (!state.listenersBound) {
      root.addEventListener('mouseover', onOver);
      root.addEventListener('mouseleave', function () { clearHighlight(); hideGhost(); });
      root.addEventListener('mousedown', function (e) { dragState.x = e.clientX; dragState.y = e.clientY; dragState.moved = false; });
      root.addEventListener('mousemove', function (e) {
        if (e.buttons === 1 && (Math.abs(e.clientX - dragState.x) > 4 || Math.abs(e.clientY - dragState.y) > 4)) dragState.moved = true;
      });
      root.addEventListener('mousemove', onMove);
      root.addEventListener('click', onClick);
      document.addEventListener('mouseup', function (e) {
        if (menuEl && menuEl.contains(e.target)) return;
        setTimeout(onSelectionEnd, 0);
      });
      document.addEventListener('mousedown', function (e) {
        clearActive();
        if (menuEl && menuEl.contains(e.target)) return;
        hideMenu();
        holdSide(e);
      });
      window.addEventListener('scroll', onScroll, { passive: true });
      window.addEventListener('resize', onResize, { passive: true });
      state.pencil = Marks.pencil();
      if (document.fonts) document.fonts.addEventListener('loadingdone', drawAllBands);
      state.listenersBound = true;
    }
    return root;
  }

  const api = {
    version: '2.0.0',

    load: function (doc, options) {
      if (typeof doc === 'string') doc = JSON.parse(doc);
      if (!doc || !doc.paper) throw new Error('PaperLens.load: document.paper is required');
      const o = options || {};
      ensureRoot();
      stopAim();
      state.loadedAt = performance.now();
      const another = !state.doc || state.doc.paper.id !== doc.paper.id;
      state.doc = doc;
      if (!state.doc.translation) state.doc.translation = { targetLanguage: 'ko', paragraphs: {} };
      if (!state.doc.translation.paragraphs) state.doc.translation.paragraphs = {};
      let bp = o.basePath != null ? String(o.basePath) : '';
      if (bp && !bp.endsWith('/')) bp += '/';
      state.basePath = bp;
      state.embedded = !!o.embedded;
      state.crumb = Array.isArray(o.crumb) ? o.crumb : [];
      document.documentElement.classList.toggle('pl-embedded', state.embedded);
      state.mathCache.clear();
      state.open = new Set();
      if (doc.paper.title && doc.paper.title.id) state.open.add(doc.paper.title.id);
      state.root.textContent = '';
      applyMode(MODES.indexOf(o.mode) >= 0 ? o.mode : state.mode);
      if (o.fontSize != null) applyFontSize(o.fontSize); else applyFontSize(state.fontSize);
      applyTheme(THEMES.indexOf(o.theme) >= 0 ? o.theme : state.theme);
      if (o.font != null) applyFont(o.font);
      const title = doc.paper.title && doc.paper.title.sentences ? doc.paper.title.sentences.map(function (s) { return s.text; }).join(' ') : '';
      document.title = title ? title.replace(PH_RE, '') : 'PaperLens';
      state.bookmark = null;
      lineEl = null;
      build();
      if (state.mode === 'compare') fillPairs();
      if (another) returnTo(o.place);
      scrolled();
      if (!state.readySent) {
        state.readySent = true;
        post('ready');
      }
    },

    updateParagraphs: function (map) {
      if (!state.doc || !map) return;
      if (typeof map === 'string') map = JSON.parse(map);
      const paras = state.doc.translation.paragraphs;
      const hovered = state.hlGroup;
      clearHighlight();
      preserveAnchor(function () {
        Object.keys(map).forEach(function (pid) {
          const tp = map[pid];
          if (tp == null) delete paras[pid]; else paras[pid] = tp;
          const entry = state.rows.get(pid);
          if (entry) fillRow(entry);
        });
      });
      if (hovered && !(hovered.slice(0, hovered.lastIndexOf(":")) in map)) setHighlight(hovered);
    },

    setMode: function (mode) {
      if (MODES.indexOf(mode) < 0 || mode === state.mode) return;
      const anchor = topRow();
      // Where the translation column sits now, to animate from there (see pl-shift in reader.css).
      const pick = function (row) { return row && !row.classList.contains('pl-span') && !row.classList.contains('pl-k-title') ? row : null; };
      const ref = pick(anchor) || state.root.querySelector('.pl-row[data-pid]:not(.pl-span):not(.pl-k-title)');
      const ko = ref && ref.querySelector(':scope > .pl-ko');
      const before = ko ? ko.getBoundingClientRect().left : null;
      applyMode(mode);
      if (anchor) api.scrollToParagraph(anchor.dataset.pid, { flash: false, behavior: 'auto' });
      const html = document.documentElement;
      clearTimeout(state.shiftTimer);
      html.classList.remove('pl-shift');
      if (before === null) return;
      const after = ko.getBoundingClientRect().left;
      html.style.setProperty('--pl-ko-dx', (before - after) + 'px');
      void html.offsetWidth; // restart the animation when modes are toggled quickly
      html.classList.add('pl-shift');
      state.shiftTimer = setTimeout(function () { html.classList.remove('pl-shift'); }, 650);
    },

    /* marks: [{ id, kind: "memo"|"ask", paragraphID, sentenceIDs, pieces: [{ paragraphID, side, text, before }] }] */
    setMarks: function (marks) {
      state.marks = typeof marks === 'string' ? JSON.parse(marks) : (marks || []);
      paintAllMarks();
    },

    /* on: a conversation is open. The menu at a selection then offers to add it there. */
    setFollowUp: function (on) { followUp = !!on; labelMenu(); },

    /* b: { id: paragraph above the line, when: "yesterday 23:10" } or null; go: scroll there. */
    setBookmark: function (b, go) {
      state.bookmark = b || null;
      preserveAnchor(paintBookmark);
      if (!lineEl) return;
      const y = lineEl.getBoundingClientRect().top;
      if (go || (showWhenSet && (y < 0 || y > window.innerHeight - 24))) aimAt(lineEl);
      showWhenSet = false;
    },

    // The line goes where the middle of the window is, or away when it is there already.
    bookmarkHere: function () {
      const want = window.innerHeight * 0.45, edge = 8;
      let best = -1, off = Infinity, above = 1;
      for (let i = Math.max(1, state.rowList.indexOf(topRow()) - 1); i < state.rowList.length; i++) {
        if (state.rowList[i].getBoundingClientRect().top <= want) above = i;
        const y = gapAfter(i).top;
        if (y > window.innerHeight - 24) break;
        if (y >= edge && Math.abs(y - want) < off) { best = i; off = Math.abs(y - want); }
      }
      // One paragraph fills the window: the line goes under it.
      const i = best < 0 ? above : best;
      if (!state.rowList[i]) return;
      showWhenSet = true;
      post('bookmark', { id: i === bookmarkIndex() ? null : state.rowList[i].dataset.pid });
    },

    showBookmark: function () { if (lineEl) aimAt(lineEl); },

    /* token ("memo:<id>"): the words of that memo or question; without it the sentences themselves. */
    scrollToSentence: function (pid, sids, token) {
      const entry = state.rows.get(pid);
      if (!entry) return;
      clearActive();
      if (token) {
        const mine = function (list) { return list && list.split(' ').indexOf(token) >= 0; };
        const all = Array.from(state.root.querySelectorAll('[data-marks], .pl-far')).filter(function (n) { return onScreen(n) && (mine(n.dataset.marks) || mine(n.dataset.far)); });
        const target = all.find(function (n) { return mine(n.dataset.marks); }) || all[0];
        if (target) {
          state.active = token;
          showActive(state.root);
          aimAt(target);
          return;
        }
      }
      const cells = state.mode === 'compare' || entry.row.classList.contains('pl-open') ? [entry.ko, entry.src] : [entry.ko];
      const hits = [];
      cells.forEach(function (cell) { sentencesIn(cell, sids || []).forEach(function (n) { hits.push(n); }); });
      aimAt(hits[0] || entry.row);
      hits.forEach(function (n) { n.classList.add('pl-found'); });
    },

    setCrumb: function (parts) {
      state.crumb = Array.isArray(parts) ? parts : [];
      paintCrumb();
    },

    setFontSize: function (px) {
      preserveAnchor(function () { applyFontSize(px); fitPairs(); drawAllBands(); state.pencil.again(); });
    },

    /* 'serif' or 'sans' */
    setFont: function (font) { preserveAnchor(function () { applyFont(font); fitPairs(); drawAllBands(); state.pencil.again(); }); },

    setTheme: function (theme) {
      if (THEMES.indexOf(theme) >= 0) applyTheme(theme);
    },

    scrollToParagraph: function (id, opts) {
      const o = opts || {};
      const entry = state.rows.get(id);
      const target = entry ? entry.row : document.getElementById(id);
      if (!target) return false;
      stopAim();
      const top = target.getBoundingClientRect().top + window.scrollY - (o.flash === false ? TOP_OFFSET : 24);
      window.scrollTo({ top: Math.max(0, top), behavior: o.behavior || 'auto' });
      if (o.flash !== false) {
        target.classList.remove('pl-flash');
        void target.offsetWidth;
        target.classList.add('pl-flash');
        setTimeout(function () { target.classList.remove('pl-flash'); }, 1400);
      }
      return true;
    },

    toggleOriginal: function (paragraphId, force) {
      const entry = state.rows.get(paragraphId);
      if (!entry) return false;
      const on = typeof force === 'boolean' ? force : !state.open.has(paragraphId);
      if (on) state.open.add(paragraphId); else { state.open.delete(paragraphId); if (state.mode !== 'compare') clearHighlight(); }
      entry.row.classList.toggle('pl-open', on);
      return on;
    },

    /// Missing pictures are being downloaded (true), or that is over (false): looks for their files again.
    setImagesComing: function (on) {
      state.imagesComing = !!on;
      document.querySelectorAll('.pl-img-missing').forEach(function (btn) {
        if (on) missingText(btn); else showImage(btn, btn.dataset.label || '', Date.now());
      });
    },

    /* ---------- for viewer.js, on its own page: figures without drawing the paper ---------- */

    /// Figures with their pictures ({ path, url } of a file, or { path, svg(holder) } for an inline drawing, which
    /// answers its size) and a caption() that makes new nodes for the translation (null when there is none) and the original.
    figures: function (doc, basePath) {
      state.doc = doc;
      state.basePath = basePath && !basePath.endsWith('/') ? basePath + '/' : basePath || '';
      state.mathCache.clear();
      // The label stands before the caption by itself; captions from PDFs and web pages begin with it, too.
      const NAME = /^\s*(figure|fig\.?|그림|図|图|圖|figura|abbildung|abb\.?|table|표|表|tabla|tableau|tabelle)\s*(\d+|[a-z]\.?\d*)\s*([.:|：．]\s*|$)/i;
      const words = function (sentences, label) {
        const span = el('span', null, { lang: sentences[0] && sentences[0].text == null ? lang() : 'en' });
        const texts = sentences.map(function (s) { return s.text != null ? s.text : s.ko; });
        if (label && texts.length) texts[0] = texts[0].replace(NAME, '');
        texts.filter(function (t) { return t.trim(); }).forEach(function (t, i) {
          if (i && (sentences[0].text != null || gap())) span.appendChild(document.createTextNode(' '));
          appendRich(span, t);
        });
        return span;
      };
      const out = [];
      (doc.paper.sections || []).forEach(function (sec) {
        (sec.blocks || []).forEach(function (b) {
          if (b.type !== 'figure' || !(b.images || []).length) return;
          out.push({
            id: b.id,
            label: b.label || '',
            images: b.images.map(function (path) {
              const markup = b.svg && b.svg[path];
              if (!markup) return { path: path, url: resolvePath(path) };
              return { path: path, svg: function (holder) {
                sanitizeInto(holder, markup);
                const svg = holder.querySelector('svg'), box = svg.viewBox.baseVal;
                return { width: (box && box.width) || svg.width.baseVal.value, height: (box && box.height) || svg.height.baseVal.value };
              } };
            }),
            caption: function () {
              if (!b.caption) return { ko: null, en: null };
              const t = translations()[b.caption.id];
              return { ko: t && t.status === 'done' && (t.sentences || []).length ? words(t.sentences, b.label) : null, en: words(b.caption.sentences || [], b.label) };
            },
          });
        });
      });
      return out;
    },

    /// Takes over new translations; false when none of them belongs to a caption here.
    addTranslations: function (map) {
      const ids = new Set();
      state.doc.paper.sections.forEach(function (sec) { sec.blocks.forEach(function (b) { if (b.caption) ids.add(b.caption.id); }); });
      const mine = Object.keys(map).filter(function (id) { return ids.has(id); });
      mine.forEach(function (id) { translations()[id] = map[id]; });
      return mine.length > 0;
    },

    /* The next selection is a word that was searched for. */
    searching: function () { if (state.pencil) state.pencil.found(); },

    getState: function () {
      const r = topRow();
      return { mode: state.mode, topParagraphId: r ? r.dataset.pid : null, fontSize: state.fontSize, theme: state.theme };
    },
  };

  window.PaperLens = api;

  // Optional boot payload for standalone exports: window.__PAPERLENS_BOOT__ = { document, options }.
  function boot() {
    const b = window.__PAPERLENS_BOOT__;
    if (b && b.document && !state.doc) api.load(b.document, b.options || {});
  }
  if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', boot);
  else boot();
})();
