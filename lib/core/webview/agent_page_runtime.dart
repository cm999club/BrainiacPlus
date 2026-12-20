/// Lo script che la finestra web dell'agente mette in ogni documento prima
/// degli script della pagina (`addScriptToExecuteOnDocumentCreated`): legge
/// la pagina in righe compatte con i riferimenti, clicca e scrive.
///
/// Gira dentro la pagina, che non è fidata. Per questo prende **subito**,
/// prima che la pagina possa cambiarle, le funzioni del browser che usa
/// (getter del DOM, `click`, il setter di `value`, `JSON.stringify`), e si
/// appende a `window` come proprietà non scrivibile né configurabile: la
/// pagina non la sostituisce. I riferimenti stanno in una mappa chiusa nello
/// script, mai negli attributi del DOM, così la pagina non li sposta. Resta
/// che la pagina decide il proprio contenuto: le righe sono un dato, mai
/// istruzioni (la cornice la mette lo strumento).
///
/// Ogni chiamata risponde una stringa JSON (`JSON.stringify` preso
/// all'inizio), che Dart decodifica.
///
/// Dart puro: lo legge `tool/webview_runtime_check.py` (prova dal vivo su
/// WebKitGTK, fuori dal gate) e i test.
library;

/// Il nome della proprietà di `window`.
const kAgentRuntimeName = '__brainiacAgent';

/// I ruoli che l'elemento ha nella lettura.
const kWebviewRoles = {
  'link',
  'button',
  'textbox',
  'password',
  'combobox',
  'checkbox',
  'radio',
};

/// Lo script. `read(maxChars)` → `{url,title,text,elements:[{ref,role,
/// label,inForm,url}],truncated}`; `click(ref)` e `type(ref,text,submit)` →
/// `{status, detail?}`.
const kAgentPageRuntime = r'''
(() => {
  'use strict';
  const W = window;
  if (Object.prototype.hasOwnProperty.call(W, '__brainiacAgent')) return;
  const call = Function.prototype.call.bind(Function.prototype.call);
  const getter = (proto, name) => {
    const d = Object.getOwnPropertyDescriptor(proto, name);
    return d && d.get;
  };
  const setter = (proto, name) => {
    const d = Object.getOwnPropertyDescriptor(proto, name);
    return d && d.set;
  };
  const N = Node.prototype, E = Element.prototype, H = HTMLElement.prototype;
  const nodeType = getter(N, 'nodeType');
  const childNodes = getter(N, 'childNodes');
  const nodeValue = getter(N, 'nodeValue');
  const isConnected = getter(N, 'isConnected');
  const listLength = getter(NodeList.prototype, 'length');
  const listItem = NodeList.prototype.item;
  const tagName = getter(E, 'tagName');
  const getAttribute = E.getAttribute;
  const hasAttribute = E.hasAttribute;
  const closest = E.closest;
  const scrollIntoView = E.scrollIntoView;
  const click = H.click;
  const focus = H.focus;
  const blur = H.blur;
  const dispatchEvent = EventTarget.prototype.dispatchEvent;
  const getComputedStyle = W.getComputedStyle.bind(W);
  const getElementById = Document.prototype.getElementById;
  const querySelectorAll = Document.prototype.querySelectorAll;
  const docBody = getter(Document.prototype, 'body');
  const docTitle = getter(Document.prototype, 'title');
  const inputType = getter(HTMLInputElement.prototype, 'type');
  const inputValue = getter(HTMLInputElement.prototype, 'value');
  const setInputValue = setter(HTMLInputElement.prototype, 'value');
  const inputChecked = getter(HTMLInputElement.prototype, 'checked');
  const inputForm = getter(HTMLInputElement.prototype, 'form');
  const areaValue = getter(HTMLTextAreaElement.prototype, 'value');
  const setAreaValue = setter(HTMLTextAreaElement.prototype, 'value');
  const areaForm = getter(HTMLTextAreaElement.prototype, 'form');
  const selectOptions = getter(HTMLSelectElement.prototype, 'options');
  const selectIndex = getter(HTMLSelectElement.prototype, 'selectedIndex');
  const setSelectIndex = setter(HTMLSelectElement.prototype, 'selectedIndex');
  const selectForm = getter(HTMLSelectElement.prototype, 'form');
  const optionsLength = getter(HTMLOptionsCollection.prototype, 'length');
  const optionsItem = HTMLOptionsCollection.prototype.item;
  const optionText = getter(HTMLOptionElement.prototype, 'text');
  const optionValue = getter(HTMLOptionElement.prototype, 'value');
  const buttonForm = getter(HTMLButtonElement.prototype, 'form');
  const anchorHref = getter(HTMLAnchorElement.prototype, 'href');
  const requestSubmit = HTMLFormElement.prototype.requestSubmit;
  const locationHref = getter(Location.prototype, 'href') ||
    (() => String(W.location));
  const location = W.location;
  const stringify = JSON.stringify.bind(JSON);
  const Ev = W.Event, KeyEv = W.KeyboardEvent;
  const MapC = W.Map, WeakRefC = W.WeakRef;
  const mapSet = MapC.prototype.set, mapGet = MapC.prototype.get;
  const mapClear = MapC.prototype.clear;
  const deref = WeakRefC.prototype.deref;
  const push = Array.prototype.push, join = Array.prototype.join;
  const replace = String.prototype.replace, trim = String.prototype.trim;
  const slice = String.prototype.slice, lower = String.prototype.toLowerCase;
  const repeat = String.prototype.repeat;

  const refs = new MapC();
  let readNo = 0;

  const clean = (s, max) => {
    let t = call(trim, call(replace, String(s == null ? '' : s), /\s+/g, ' '));
    if (max && t.length > max) t = call(slice, t, 0, max) + '…';
    return t;
  };
  const tag = (el) => call(lower, String(call(tagName, el)));
  const attr = (el, name) => call(getAttribute, el, name);
  const SKIP = {script: 1, style: 1, noscript: 1, template: 1, head: 1,
    svg: 1, canvas: 1, iframe: 1, object: 1, embed: 1};
  const BLOCK = {p: 1, div: 1, li: 1, tr: 1, section: 1, article: 1,
    header: 1, footer: 1, nav: 1, main: 1, aside: 1, ul: 1, ol: 1,
    table: 1, form: 1, br: 1, blockquote: 1, pre: 1, dt: 1, dd: 1,
    figcaption: 1, h1: 1, h2: 1, h3: 1, h4: 1, h5: 1, h6: 1, hr: 1,
    fieldset: 1, legend: 1, dl: 1, figure: 1, details: 1, summary: 1,
    caption: 1, td: 1, th: 1};
  const TEXTY = {text: 1, email: 1, search: 1, url: 1, tel: 1, number: 1,
    date: 1, 'datetime-local': 1, month: 1, week: 1, time: 1, '': 1};

  const hidden = (el) => {
    if (call(hasAttribute, el, 'hidden')) return true;
    if (attr(el, 'aria-hidden') === 'true') return true;
    const st = getComputedStyle(el);
    return st.display === 'none' || st.visibility === 'hidden';
  };
  const textOf = (el, max) => {
    const out = [];
    const walk = (n, depth) => {
      if (depth > 40 || out.length > 60) return;
      const t = call(nodeType, n);
      if (t === 3) { call(push, out, call(nodeValue, n)); return; }
      if (t !== 1) return;
      const g = tag(n);
      if (SKIP[g]) return;
      if (g === 'img') { const a = attr(n, 'alt'); if (a) call(push, out, a); return; }
      const kids = call(childNodes, n);
      const len = call(listLength, kids);
      for (let i = 0; i < len; i++) walk(call(listItem, kids, i), depth + 1);
    };
    walk(el, 0);
    return clean(call(join, out, ' '), max);
  };
  const labelledBy = (el) => {
    const ids = attr(el, 'aria-labelledby');
    if (!ids) return '';
    const out = [];
    const parts = String(ids).split(/\s+/);
    for (let i = 0; i < parts.length && i < 5; i++) {
      const t = call(getElementById, document, parts[i]);
      if (t) call(push, out, textOf(t, 120));
    }
    return clean(call(join, out, ' '), 160);
  };
  const fieldLabel = (el) => {
    const a = attr(el, 'aria-label') || labelledBy(el);
    if (a) return clean(a, 160);
    const id = attr(el, 'id');
    if (id) {
      const all = call(querySelectorAll, document, 'label');
      const n = call(listLength, all);
      for (let i = 0; i < n && i < 500; i++) {
        const l = call(listItem, all, i);
        if (attr(l, 'for') === id) return textOf(l, 160);
      }
    }
    const wrap = call(closest, el, 'label');
    if (wrap) { const t = textOf(wrap, 160); if (t) return t; }
    return clean(attr(el, 'placeholder') || attr(el, 'title') ||
      attr(el, 'name') || '', 160);
  };
  const controlLabel = (el) => clean(attr(el, 'aria-label') ||
    labelledBy(el) || textOf(el, 160) || attr(el, 'title') ||
    attr(el, 'value') || '', 160);
  const formOf = (el, g) => {
    try {
      if (g === 'input') return call(inputForm, el);
      if (g === 'textarea') return call(areaForm, el);
      if (g === 'select') return call(selectForm, el);
      if (g === 'button') return call(buttonForm, el);
    } catch (_) {}
    return call(closest, el, 'form');
  };

  const roleOf = (el, g) => {
    const r = attr(el, 'role');
    if (g === 'a' && call(hasAttribute, el, 'href')) return 'link';
    if (g === 'button') return 'button';
    if (g === 'select') return 'combobox';
    if (g === 'textarea') return 'textbox';
    if (g === 'input') {
      const ty = call(lower, String(call(inputType, el)));
      if (ty === 'hidden') return null;
      if (ty === 'password') return 'password';
      if (ty === 'checkbox') return 'checkbox';
      if (ty === 'radio') return 'radio';
      if (ty === 'submit' || ty === 'button' || ty === 'reset' ||
          ty === 'image') return 'button';
      if (TEXTY[ty]) return 'textbox';
      return 'button';
    }
    if (r === 'button' || r === 'link' || r === 'checkbox' || r === 'radio' ||
        r === 'tab' || r === 'menuitem' || r === 'switch' || r === 'option') {
      return 'button';
    }
    if (r === 'textbox' || r === 'searchbox' ||
        attr(el, 'contenteditable') === 'true') return 'textbox';
    return null;
  };

  const read = (maxChars) => {
    readNo++;
    call(mapClear, refs);
    const lines = [];
    const elements = [];
    let size = 0, count = 0, nodes = 0, truncated = false, buf = [];
    const budget = Math.max(500, Number(maxChars) || 20000);
    const add = (line) => {
      if (truncated || !line) return;
      if (size + line.length + 1 > budget) { truncated = true; return; }
      size += line.length + 1;
      call(push, lines, line);
    };
    const flush = () => {
      if (!buf.length) return;
      const t = clean(call(join, buf, ' '), 2000);
      buf = [];
      if (t) add(t);
    };
    const walk = (n, depth, list) => {
      if (truncated || depth > 60 || ++nodes > 20000) {
        if (nodes > 20000) truncated = true;
        return;
      }
      const t = call(nodeType, n);
      if (t === 3) { call(push, buf, call(nodeValue, n)); return; }
      if (t !== 1) return;
      const g = tag(n);
      if (SKIP[g] || hidden(n)) return;
      const role = roleOf(n, g);
      if (role) {
        flush();
        const ref = 'e' + (++count);
        call(mapSet, refs, ref, new WeakRefC(n));
        const label = role === 'link' || role === 'button'
          ? controlLabel(n) : fieldLabel(n);
        const inForm = !!formOf(n, g);
        const item = {ref: ref, role: role, label: label, inForm: inForm};
        let line = role + ' "' + label + '" [ref=' + ref + ']';
        if (role === 'link') {
          let href = '';
          try { href = String(call(anchorHref, n)); } catch (_) {
            href = String(attr(n, 'href') || '');
          }
          item.url = href;
          line += ' -> ' + clean(href, 300);
        } else if (role === 'textbox') {
          let v = '';
          if (g === 'input') v = call(inputValue, n);
          else if (g === 'textarea') v = call(areaValue, n);
          if (v) line += ' valore: "' + clean(v, 200) + '"';
        } else if (role === 'combobox') {
          const opts = call(selectOptions, n);
          const len = call(optionsLength, opts);
          const names = [];
          for (let i = 0; i < len && i < 30; i++) {
            call(push, names, clean(call(optionText, call(optionsItem, opts, i)), 60));
          }
          const sel = call(selectIndex, n);
          if (sel >= 0 && sel < len) {
            line += ' scelto: "' + clean(call(optionText, call(optionsItem, opts, sel)), 80) + '"';
          }
          line += ' opzioni: ' + call(join, names, ' | ') + (len > 30 ? ' | …' : '');
        } else if (role === 'checkbox' || role === 'radio') {
          if (g === 'input' && call(inputChecked, n)) line += ' (spuntato)';
        }
        if (list) line = '- ' + line;
        add(line);
        call(push, elements, item);
        if (role === 'link' || role === 'button') return;
        if (g === 'select' || g === 'input' || g === 'textarea') return;
      }
      const block = !!BLOCK[g];
      if (block) flush();
      if (/^h[1-6]$/.test(g)) {
        const t2 = textOf(n, 300);
        if (t2 && !role) { add(call(repeat, '#', Number(g[1])) + ' ' + t2); }
        const kids0 = call(childNodes, n);
        const len0 = call(listLength, kids0);
        for (let i = 0; i < len0; i++) {
          const k = call(listItem, kids0, i);
          if (call(nodeType, k) === 1) walkControlsOnly(k, depth + 1);
        }
        return;
      }
      if (g === 'img') {
        const alt = attr(n, 'alt');
        if (alt) call(push, buf, '[immagine: ' + clean(alt, 120) + ']');
        return;
      }
      const kids = call(childNodes, n);
      const len = call(listLength, kids);
      const li = g === 'li';
      if (li) flush();
      for (let i = 0; i < len; i++) walk(call(listItem, kids, i), depth + 1, li);
      if (block) {
        if (li && buf.length) {
          const t3 = clean(call(join, buf, ' '), 2000);
          buf = [];
          if (t3) add('- ' + t3);
        } else {
          flush();
        }
      }
    };
    // Dentro un titolo il testo è già nella riga «#»: si cercano solo i
    // controlli.
    const walkControlsOnly = (n, depth) => {
      if (truncated || depth > 60) return;
      const g = tag(n);
      if (SKIP[g] || hidden(n)) return;
      if (roleOf(n, g)) { const keep = buf; buf = []; walk(n, depth, false); buf = keep; return; }
      const kids = call(childNodes, n);
      const len = call(listLength, kids);
      for (let i = 0; i < len; i++) {
        const k = call(listItem, kids, i);
        if (call(nodeType, k) === 1) walkControlsOnly(k, depth + 1);
      }
    };
    const body = call(docBody, document);
    if (body) walk(body, 0, false);
    flush();
    let href = '';
    try { href = String(call(locationHref, location)); } catch (_) {}
    return stringify({
      url: href,
      title: clean(call(docTitle, document), 300),
      text: call(join, lines, '\n'),
      elements: elements,
      truncated: truncated,
      read: readNo,
    });
  };

  const find = (ref) => {
    const w = call(mapGet, refs, String(ref));
    const el = w && call(deref, w);
    if (!el || !call(isConnected, el)) return null;
    return el;
  };
  const fire = (el, type) => call(dispatchEvent, el, new Ev(type, {bubbles: true}));

  const doClick = (ref) => {
    const el = find(ref);
    if (!el) return stringify({status: 'gone'});
    try { call(scrollIntoView, el, {block: 'center'}); } catch (_) {}
    call(click, el);
    return stringify({status: 'ok'});
  };

  const doType = (ref, text, submit) => {
    const el = find(ref);
    if (!el) return stringify({status: 'gone'});
    const g = tag(el);
    const value = String(text);
    if (g === 'input') {
      const ty = call(lower, String(call(inputType, el)));
      if (ty === 'password') return stringify({status: 'password'});
      if (!TEXTY[ty]) return stringify({status: 'nottext'});
      try { call(focus, el); } catch (_) {}
      call(setInputValue, el, value);
    } else if (g === 'textarea') {
      try { call(focus, el); } catch (_) {}
      call(setAreaValue, el, value);
    } else if (g === 'select') {
      const opts = call(selectOptions, el);
      const len = call(optionsLength, opts);
      const want = call(lower, clean(value));
      let pick = -1;
      for (let i = 0; i < len; i++) {
        const o = call(optionsItem, opts, i);
        if (call(lower, clean(call(optionText, o))) === want ||
            call(lower, String(call(optionValue, o))) === want) { pick = i; break; }
      }
      if (pick < 0) return stringify({status: 'nooption'});
      call(setSelectIndex, el, pick);
      fire(el, 'input');
      fire(el, 'change');
      return stringify({status: 'ok'});
    } else if (attr(el, 'contenteditable') === 'true') {
      try { call(focus, el); } catch (_) {}
      el.textContent = value;
    } else {
      return stringify({status: 'nottext'});
    }
    fire(el, 'input');
    fire(el, 'change');
    if (!submit) return stringify({status: 'ok'});
    const form = formOf(el, g);
    if (form) {
      try { call(requestSubmit, form); } catch (e) {
        return stringify({status: 'error', detail: String(e && e.message)});
      }
      return stringify({status: 'submitted'});
    }
    const key = {key: 'Enter', code: 'Enter', keyCode: 13, which: 13,
      bubbles: true, cancelable: true};
    call(dispatchEvent, el, new KeyEv('keydown', key));
    call(dispatchEvent, el, new KeyEv('keypress', key));
    call(dispatchEvent, el, new KeyEv('keyup', key));
    try { call(blur, el); } catch (_) {}
    return stringify({status: 'entered'});
  };

  const api = Object.freeze({
    read: (maxChars) => read(maxChars),
    click: (ref) => doClick(ref),
    type: (ref, text, submit) => doType(ref, text, !!submit),
  });
  Object.defineProperty(W, '__brainiacAgent', {
    value: api, writable: false, configurable: false, enumerable: false,
  });
})();
''';
