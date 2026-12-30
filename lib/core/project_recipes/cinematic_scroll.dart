/// The «cinematic scroll» of the sites BrainiacPlus creates: the skill, its
/// engine and the starting page of `site.scroll` (spec 2026-12-30).
///
/// The method (ten moves, one subject, words that wait their turn) is
/// adapted from «Cinematic Scroll Websites» by MotionSites, MIT: its notice
/// is in THIRD_PARTY_NOTICES.md and in the skill itself. The engine and the
/// page are ours, with no dependencies: the original's ask for libraries,
/// fonts and films from the web, and a created project works offline.
library;

import 'app_type.dart';
import 'recipe.dart';

/// The skill's name: `.brainiac/skills/<this>.md`, and `/<this>` in chat.
const cinematicScrollSkillName = 'cinematic-scroll';

/// What a project needs for the skill, by path inside it. The engine sits
/// beside the skill (only `.md` files are read as skills): the agent copies
/// it where the page is, instead of writing one.
const cinematicScrollSkillFiles = <String, String>{
  '.brainiac/skills/$cinematicScrollSkillName.md': _skill,
  '.brainiac/skills/$cinematicScrollSkillName.js': _engine,
};

/// The types that are made of pages: every project of these starts with the
/// skill (the user's choice, 2026-12-30).
bool hasCinematicScroll(AppType type) => switch (type) {
  AppType.site || AppType.web || AppType.fullstack => true,
  _ => false,
};

/// The page `site.scroll` starts from: a story that already works, to be
/// replaced scene by scene.
Map<String, String> cinematicSiteFiles(RecipeContext c) {
  String esc(String v) => v
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;');
  final words = {
    '__NAME__': esc(c.name),
    '__ABOUT__': esc(c.description.isEmpty ? c.name : c.description),
  };
  return {
    'index.html': _page.replaceAllMapped(
      RegExp('__(NAME|ABOUT)__'),
      (m) => words[m[0]]!,
    ),
    'style.css': _style,
    'scroll.js': _engine,
    'tools/check_scroll.py': _check,
  };
}

/// Under the 6000 characters the skill tool returns, for small local models.
const _skill = r'''
---
description: Siti e pagine che si animano scorrendo: il prodotto si apre, la camera entra, le parole arrivano al momento giusto. Funziona senza rete.
when: un sito, una landing o una pagina di presentazione animata, uno scroll cinematografico, una storia da scorrere
---
# Cinematic scroll

Scrolling is the play button: a scene moves while the visitor scrolls, the words arrive at the right moment, and scrolling back plays it all in reverse. Use it on pages that present something. Not on forms, dashboards or lists.

## 1. Choose
Settle the subject, its name and the one thing a visitor should do at the end. Pick ONE move and say why in a line:

| Move | What the scroll does | Good for |
|---|---|---|
| Apart | the product opens into labelled layers, then closes | food, objects made of parts |
| Strands | lines of light change shape scene after scene (canvas) | software, energy, data |
| Dive | the camera goes into the product and out at the range | drinks, beauty, textures |
| Steps | how it is made, one step per scene, then the shop | crafts, kitchens |
| Journey | one object crosses a world that is the product | fashion, toys, travel |
| Turn | the product turns, moves down and lands among its versions | packaged goods |
| Job | a job done from start to end, then the services slide by | trades, repair, transport |
| Orbit | the camera circles one hero and pulls back | fashion, one product |
| Land | fly into a landscape, stop where the facts are | nature, places, property |
| Pull back | every picture is inside a bigger one | culture, studios, history |

Write the scenes first, one line each: 4 to 6, about 1.3 screens of scroll per scene.

## 2. Engine
Do not write one and add no library. `scroll.js` is ready: if the site has none, copy `.brainiac/skills/cinematic-scroll.js` to `scroll.js` beside the page (`public/scroll.js` with Vite, Next or Astro). Load it in `<head>`, without defer.

```html
<script src="scroll.js"></script>
<section data-cine data-screens="6">
  <div class="cine-stage">
    <img class="lid" src="assets/lid.webp" alt=""
      data-move="0: y=0; .3: y=-26 r=-6; .6: y=-26 r=-6; .8: y=0 r=0"
      data-move-phone="0: y=0; .3: y=-16; .6: y=-16; .8: y=0">
    <h1 data-show="-1 0 .10 .16">First line</h1>
    <p data-show=".30 .36 .54 .60">Second line</p>
    <a data-show=".86 .92" href="#book">Book a table</a>
  </div>
</section>
```

- Numbers before a colon are progress: 0 the section starts, 1 it ends.
- `data-move`: x y (% of the stage), s scale, r rx ry degrees, o opacity, cut (% hidden from the right), draw (0-1, SVG line).
- `data-show`: in from, in to, out from, out to. Two numbers = it stays.
- Film: `<canvas class="cine-fill" data-frames="assets/film/{n}.webp" data-count="96" data-time="0: 0; .3: .5; .5: .5; 1: 1" data-focus="0: .5">`. Keep `data-time` flat while people read. Frames from a clip: `ffmpeg -i clip.mp4 -vf "fps=24,scale=1280:-2" -c:v libwebp -quality 72 assets/film/%04d.webp`. 60 to 140 frames, 8 MB in all.
- Your own drawing: `CinematicScroll.on('#story', (p, stage) => { … })`.
- React or Vue: load it with `data-manual`, call `const stop = CinematicScroll.start(root)` once mounted and `stop()` when leaving.

## 3. Pictures
Use the person's own first (`inbox/`, `assets/`). Else draw in SVG, CSS or canvas: layers cut out of one drawing move better than one flat photo. Never a grey box. No links to pictures, fonts or scripts on other sites: the page must work offline. Never bake words into a picture. If a film would be better, say which clip to make.

## 4. Make it good
- One idea per scene: one big line, at most a short one under it.
- Words and subject never in the same place. Dark on light or light on dark, checked on the scene behind.
- Something holds still while people read; movement goes between one line and the next.
- Two or three colours taken from the subject, one accent, one display font with character (local file, or a system stack).
- The last scene is something to do: book, call, buy. Then a short normal section with the practical facts.
- No invented reviews, numbers, prices or partner logos. List what you made up at the end.

## 5. Phones and calm
- Check at 390 px wide: use `-phone` attributes, text at top or bottom, buttons 44 px high, no sideways scroll. Heights in `svh`.
- Animate only through `data-move` and `data-show`: no `top`, `width` or `filter` tied to scroll.
- «Reduce motion» is handled by the engine: one still per scene. Do not add moving things that ignore it.

## 6. Check
Look at the top, the middle of every scene and the end, at 1280 and 390 px, then scroll back up. No empty screen, no text over the subject, nothing cut, console clean. If the project has `tools/check_scroll.py`, run it.

---
Adapted from «Cinematic Scroll Websites» by MotionSites, MIT licence, https://github.com/Motionsites-AI/cinematic-scroll (its ten designs have long prompts to read online). The engine is BrainiacPlus's own.
''';

/// Scrolling plays the page; the same file in the project and beside the skill.
const _engine = r'''
/* eslint-disable */
/* BrainiacPlus «Cinematic scroll»: scrolling plays the page. No dependencies,
 * no network, works from a folder opened by hand. Load it in <head> WITHOUT
 * defer: it adds its own CSS before the first paint.
 *
 *  <section data-cine data-screens="6">
 *    <div class="cine-stage">
 *      <canvas class="cine-fill" data-frames="film/{n}.webp" data-count="96"></canvas>
 *      <div data-move="0: y=0 s=1; .5: y=-20 s=1.2">…</div>
 *      <div data-show=".10 .16 .30 .36">…</div>
 *    </div>
 *  </section>
 *
 * Every number before a colon, and every number of data-show, is the progress
 * of the section: 0 = it starts, 1 = it ends.
 *
 *  data-move   x (% of the stage width), y (% of its height), s (scale),
 *              r rx ry (degrees), o (opacity), cut (% hidden from the right),
 *              draw (0-1, for an SVG line)
 *  data-show   fade in from, in to, out from, out to
 *  data-frames numbered pictures; data-count, data-pad (4), data-start (1),
 *              data-time "0: 0; .3: .5; 1: 1" (progress: part of the film),
 *              data-focus (0-1, what stays in view on a narrow screen),
 *              data-fit ("cover" or "contain")
 *  …-phone     the same attribute for a narrow or upright screen
 *
 * CinematicScroll.on(section, (p, stage) => …) → off()   draw it yourself
 * CinematicScroll.start(root) → stop()          for React, Vue, Astro
 */
(function () {
  'use strict';
  if (typeof window === 'undefined' || window.CinematicScroll) return;

  var css = document.createElement('style');
  css.textContent =
    '[data-cine]{position:relative;height:calc(var(--screens,5)*100vh);height:calc(var(--screens,5)*100svh)}' +
    '[data-cine]>.cine-stage{position:sticky;top:0;height:100vh;height:100svh;overflow:hidden;contain:paint}' +
    '.cine-fill{position:absolute;inset:0;width:100%;height:100%;display:block}' +
    '[data-cine] [data-show]{opacity:0}';
  document.head.appendChild(css);

  var calm = matchMedia('(prefers-reduced-motion: reduce)');
  var narrow = matchMedia('(max-width: 820px), (max-aspect-ratio: 1/1)');
  var REST = { x: 0, y: 0, s: 1, r: 0, rx: 0, ry: 0, o: 1, cut: 0, draw: 1, v: 0 };

  function clamp(v) { return v < 0 ? 0 : v > 1 ? 1 : v; }
  function ease(v) { v = clamp(v); return v * v * (3 - 2 * v); }
  function warn(el, why) { console.warn('[cinematic-scroll] ' + why, el); }

  /* "0: y=0 s=1; .5: y=-20" → {y: [[0,0],[.5,-20]], s: [[0,1]]} */
  function tracks(el, text, only) {
    var out = {};
    text.split(';').forEach(function (part) {
      if (!part.trim()) return;
      var cut = part.indexOf(':'), at = parseFloat(part.slice(0, cut));
      if (cut < 0 || isNaN(at)) return warn(el, 'cannot read "' + part.trim() + '"');
      part.slice(cut + 1).trim().split(/[\s,]+/).forEach(function (pair) {
        var kv = only ? [only, pair] : pair.split('='), v = parseFloat(kv[1]);
        if (!(kv[0] in REST) || isNaN(v)) return warn(el, 'cannot read "' + pair + '"');
        (out[kv[0]] = out[kv[0]] || []).push([at, v]);
      });
    });
    for (var k in out) out[k].sort(function (a, b) { return a[0] - b[0]; });
    return out;
  }

  /* The value of a track at p: held before the first key and after the last. */
  function at(keys, p, straight) {
    var n = keys.length;
    if (p <= keys[0][0]) return keys[0][1];
    for (var i = 1; i < n; i++) {
      if (p > keys[i][0]) continue;
      var a = keys[i - 1], b = keys[i], t = (p - a[0]) / (b[0] - a[0] || 1);
      return a[1] + (b[1] - a[1]) * (straight ? t : ease(t));
    }
    return keys[n - 1][1];
  }

  function pick(el, name) {
    return (narrow.matches && el.getAttribute(name + '-phone')) || el.getAttribute(name);
  }

  function mover(el, stage) {
    var t = tracks(el, pick(el, 'data-move'));
    var last = '';
    return function (p) {
      var v = {}, k;
      for (k in t) v[k] = at(t[k], p);
      var key = stage.clientWidth + 'x' + stage.clientHeight + JSON.stringify(v);
      if (key === last) return;
      last = key;
      var g = function (n) { return n in v ? v[n] : REST[n]; };
      if (t.x || t.y || t.s || t.r || t.rx || t.ry) {
        var move = 'translate3d(' + (g('x') / 100 * stage.clientWidth).toFixed(2) + 'px,' +
          (g('y') / 100 * stage.clientHeight).toFixed(2) + 'px,0)';
        if (t.rx || t.ry) move = 'perspective(1200px) ' + move + ' rotateX(' + g('rx') + 'deg) rotateY(' + g('ry') + 'deg)';
        el.style.transform = move + ' rotate(' + g('r') + 'deg) scale(' + g('s') + ')';
      }
      if (t.o) el.style.opacity = g('o');
      if (t.cut) el.style.clipPath = 'inset(0 ' + g('cut') + '% 0 0)';
      if (t.draw) {
        el.setAttribute('pathLength', '1');
        el.style.strokeDasharray = '1';
        el.style.strokeDashoffset = 1 - g('draw');
      }
    };
  }

  /* Text. Invisible text stays readable to a screen reader; only the pointer
   * skips it, and a link that takes the keyboard's focus scrolls into view. */
  function shower(el) {
    var w = pick(el, 'data-show').trim().split(/[\s,]+/).map(parseFloat);
    if (w.length === 2) w = w.concat([2, 3]);
    if (w.length !== 4 || w.some(isNaN) || w[0] > w[1] || w[1] > w[2] || w[2] > w[3]) {
      warn(el, 'data-show wants four growing numbers: in from, in to, out from, out to');
      w = [-1, 0, 2, 3];
    }
    var show = function (p) {
      var into = w[1] > w[0] ? ease((p - w[0]) / (w[1] - w[0])) : p >= w[0] ? 1 : 0;
      var out = w[3] > w[2] ? ease((p - w[2]) / (w[3] - w[2])) : p >= w[3] ? 1 : 0;
      var o = into * (1 - out);
      el.style.opacity = o.toFixed(3);
      el.style.pointerEvents = o > 0.5 ? '' : 'none';
      if (!el.hasAttribute('data-move') && !calm.matches) {
        el.style.transform = 'translate3d(0,' + ((1 - into) * 28 - out * 28).toFixed(1) + 'px,0)';
      }
    };
    show.mid = (Math.max(0, w[1]) + Math.min(1, w[2])) / 2;
    return show;
  }

  /* A film as numbered pictures: every 16th first, then the ones between, so
   * something close to the right frame is there almost at once. */
  function film(canvas, redraw) {
    var cx = canvas.getContext('2d'), name = pick(canvas, 'data-frames');
    var count = parseInt(pick(canvas, 'data-count'), 10) || 1;
    var pad = parseInt(canvas.getAttribute('data-pad') || '4', 10);
    var first = parseInt(canvas.getAttribute('data-start') || '1', 10);
    var fit = canvas.getAttribute('data-fit') || 'cover';
    var time = tracks(canvas, pick(canvas, 'data-time') || '0: 0; 1: 1', 'v').v || [[0, 0], [1, 1]];
    var focus = tracks(canvas, pick(canvas, 'data-focus') || '0: .5', 'v').v || [[0, .5]];
    var pics = [], queue = [], seen = {}, going = false, drawn = '', step, i, dead = false;
    if (name.indexOf('{n}') < 0) warn(canvas, 'data-frames wants {n} where the number goes');
    for (step = 16; step >= 1; step /= 2)
      for (i = 0; i < count; i += step) if (!seen[i]) { seen[i] = 1; queue.push(i); }
    function next() {
      if (dead || !queue.length) return;
      var n = queue.shift(), im = new Image();
      im.decoding = 'async';
      im.onload = function () { pics[n] = im; drawn = ''; redraw(); next(); };
      im.onerror = function () { warn(canvas, 'missing picture ' + im.src); next(); };
      im.src = name.replace('{n}', String(first + n).padStart(pad, '0'));
    }
    function nearest(n) {
      for (var d = 0; d < count; d++) {
        if (pics[n - d]) return n - d;
        if (pics[n + d]) return n + d;
      }
      return -1;
    }
    function put(im, f) {
      var W = canvas.width, H = canvas.height, iw = im.naturalWidth, ih = im.naturalHeight;
      var k = fit === 'contain' ? Math.min(W / iw, H / ih) : Math.max(W / iw, H / ih);
      var w = iw * k, h = ih * k;
      var x = w <= W ? (W - w) / 2 : Math.min(0, Math.max(W - w, W / 2 - f * w));
      cx.drawImage(im, x, (H - h) / 2, w, h);
    }
    var draw = function (p) {
      if (!going) { going = true; for (var q = 0; q < 6; q++) next(); }
      var dpr = Math.min(window.devicePixelRatio || 1, narrow.matches ? 1.5 : 2);
      var W = Math.round(canvas.clientWidth * dpr), H = Math.round(canvas.clientHeight * dpr);
      var a = Math.round(clamp(at(time, p)) * (count - 1)), f = at(focus, p);
      var key = [W, H, a, f.toFixed(3)].join();
      if (key === drawn || !W) return;
      var have = nearest(a);
      if (have < 0) return;
      if (canvas.width !== W || canvas.height !== H) { canvas.width = W; canvas.height = H; }
      if (fit === 'contain') cx.clearRect(0, 0, W, H);
      /* One frame, never two mixed: a stopped page would show a double edge. */
      put(pics[have], f);
      drawn = key;
    };
    draw.stop = function () { dead = true; };
    return draw;
  }

  var listeners = [], runs = [];

  function section(el, wake) {
    var stage = el.querySelector('.cine-stage');
    if (!stage) { warn(el, 'a data-cine section needs a .cine-stage inside'); return null; }
    el.style.setProperty('--screens', pick(el, 'data-screens') || '5');
    var parts = [], rests = [0, 1], me = { shown: -1, near: false };
    var all = function (sel, fn) { stage.querySelectorAll(sel).forEach(fn); };
    all('[data-move]', function (n) { parts.push(mover(n, stage)); });
    all('[data-show]', function (n) {
      var s = shower(n);
      n.__cineMid = s.mid;
      parts.push(s);
      rests.push(s.mid);
    });
    all('canvas[data-frames]', function (n) {
      parts.push(film(n, function () { me.shown = -1; wake(); }));
    });
    var said = el.getAttribute('data-rest');
    if (said) rests = said.trim().split(/[\s,]+/).map(parseFloat);
    var length = function () { return Math.max(1, el.offsetHeight - stage.clientHeight); };
    me.goal = function () { return clamp(-el.getBoundingClientRect().top / length()); };
    me.check = function () {
      var r = el.getBoundingClientRect();
      me.near = r.top < innerHeight * 2 && r.bottom > -innerHeight;
      return me.near;
    };
    /* Moves towards the scroll; true while it still has a way to go. */
    me.step = function (dt) {
      if (!me.check()) return false;
      var goal = me.goal(), p;
      if (calm.matches) {
        /* «Reduce motion»: no movement at all, one still per scene. */
        p = rests.reduce(function (a, b) { return Math.abs(b - goal) < Math.abs(a - goal) ? b : a; });
      } else {
        p = me.shown < 0 ? goal : me.shown + (goal - me.shown) * (1 - Math.exp(-dt / 110));
        if (Math.abs(goal - p) < .0002) p = goal;
      }
      if (p === me.shown) return false;
      me.shown = p;
      el.style.setProperty('--p', p.toFixed(4));
      parts.forEach(function (f) { f(p); });
      listeners.forEach(function (l) { if (l.el === el) l.fn(p, stage); });
      return p !== goal && !calm.matches;
    };
    me.focus = function (e) {
      var t = e.target.closest('[data-show]');
      if (!t || parseFloat(t.style.opacity) > .9) return;
      stage.scrollTop = 0;
      scrollTo(0, el.getBoundingClientRect().top + scrollY + t.__cineMid * length());
    };
    el.addEventListener('focusin', me.focus);
    me.stop = function () {
      el.removeEventListener('focusin', me.focus);
      parts.forEach(function (f) { if (f.stop) f.stop(); });
    };
    return me;
  }

  function start(root) {
    root = root || document;
    var live = [], frame = 0, before = 0;
    function tick(now) {
      var dt = before ? Math.min(100, now - before) : 16, more = false;
      frame = 0;
      before = now;
      live.forEach(function (s) { more = s.step(dt) || more; });
      if (more) frame = requestAnimationFrame(tick); else before = 0;
    }
    /* Nothing runs while nobody scrolls. */
    function wake() { if (!frame) frame = requestAnimationFrame(tick); }
    function build() {
      live.forEach(function (s) { s.stop(); });
      live = [];
      root.querySelectorAll('[data-cine]').forEach(function (el) {
        var s = section(el, wake);
        if (s) live.push(s);
      });
      wake();
    }
    function resized() { live.forEach(function (s) { s.shown = -1; }); wake(); }
    build();
    runs.push(resized);
    addEventListener('scroll', wake, { passive: true });
    addEventListener('resize', resized);
    narrow.addEventListener('change', build);
    calm.addEventListener('change', build);
    return function () {
      cancelAnimationFrame(frame);
      runs.splice(runs.indexOf(resized), 1);
      removeEventListener('scroll', wake);
      removeEventListener('resize', resized);
      narrow.removeEventListener('change', build);
      calm.removeEventListener('change', build);
      live.forEach(function (s) { s.stop(); });
      live = [];
    };
  }

  window.CinematicScroll = {
    start: start,
    on: function (el, fn) {
      if (typeof el === 'string') el = document.querySelector(el);
      if (!el) return function () {};
      var one = { el: el, fn: fn };
      listeners.push(one);
      runs.forEach(function (again) { again(); });
      return function () { listeners.splice(listeners.indexOf(one), 1); };
    },
    ease: ease
  };

  if (document.currentScript && document.currentScript.hasAttribute('data-manual')) return;
  if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', function () { start(); });
  else start();
})();
''';

/// A landscape from day to night, drawn in SVG: no picture to download.
const _page = r'''
<!doctype html>
<html lang="it">
<head>
  <meta charset="utf-8">
  <meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">
  <title>__NAME__</title>
  <link rel="stylesheet" href="style.css">
  <script src="scroll.js"></script>
</head>
<body>
  <!-- La storia: scorrere la fa andare avanti, tornare su la riporta indietro.
       I numeri prima dei due punti sono il punto della storia: 0 l'inizio,
       1 la fine. Le regole sono in cima a scroll.js. -->
  <section id="storia" data-cine data-screens="6">
    <div class="cine-stage">
      <div class="cine-fill cielo giorno"></div>
      <div class="cine-fill cielo tramonto" data-move=".15: o=0; .45: o=1"></div>
      <div class="cine-fill cielo notte" data-move=".5: o=0; .75: o=1"></div>
      <div class="cine-fill stelle" data-move=".58: o=0; .8: o=1"></div>
      <div class="sole" data-move="0: y=0 s=1; .62: y=62 s=1.5"></div>
      <div class="luna" data-move=".6: y=30 o=0; .82: y=0 o=1"></div>

      <svg class="cine-fill piano" viewBox="0 0 1600 900" preserveAspectRatio="xMidYMax slice" aria-hidden="true" data-move="0: s=1 y=0; 1: s=1.12 y=3">
        <path fill="#8d86b5" d="M0 610 190 470l120 80 210-190 170 150 150-110 230 180 170-130 180 120 180-90v420H0z"/>
      </svg>
      <svg class="cine-fill piano" viewBox="0 0 1600 900" preserveAspectRatio="xMidYMax slice" aria-hidden="true" data-move="0: s=1 y=0; 1: s=1.32 y=7">
        <path fill="#5d5a92" d="M0 690c160-90 260-110 400-40s230 20 370-50 250-40 400 30 260 30 430-50v320H0z"/>
      </svg>
      <div class="cine-fill buio" data-move=".45: o=0; .78: o=1"></div>
      <svg class="cine-fill piano" viewBox="0 0 1600 900" preserveAspectRatio="xMidYMax slice" aria-hidden="true" data-move="0: s=1 y=0; 1: s=1.75 y=12">
        <g transform="translate(770 716)">
          <path fill="#23244b" d="M0 60V18L38-12 76 18v42z"/>
          <path fill="#ffe2a0" data-move=".6: o=0; .72: o=1" d="M28 10h20v20H28z"/>
        </g>
        <path fill="#37386b" d="M0 770c210-80 380-50 560-20s330 40 520-20 340-60 520-10v180H0z"/>
        <path fill="#1a1b40" data-move=".45: o=0; .75: o=1" d="M0 770c210-80 380-50 560-20s330 40 520-20 340-60 520-10v180H0z"/>
      </svg>
      <svg class="cine-fill piano" viewBox="0 0 1600 900" preserveAspectRatio="xMidYMax slice" aria-hidden="true" data-move="0: s=1 y=0; .8: s=2.6 y=46">
        <path fill="#191a38" d="M0 900V760l40-90 40 90 34-120 44 130 40-80 46 90 60 20h260l70-14 36-70 40 74 40-120 46 120 30-50 34 60 190 10 60-30 40-90 44 100 34-150 50 160 36-70 40 80 44-110 52 130 74-60v264z"/>
      </svg>

      <header class="testo alto" data-show="-1 0 .12 .2">
        <h1>__NAME__</h1>
        <p>__ABOUT__</p>
      </header>
      <h2 class="testo alto" data-show=".3 .37 .5 .57">Una cosa sola, detta bene.</h2>
      <h2 class="testo alto" data-show=".64 .71 .82 .87">E una luce che resta accesa.</h2>
      <div class="testo alto" data-show=".9 .96">
        <h2>Vieni a vedere.</h2>
        <a class="tasto" href="#dettagli">Scopri di più</a>
      </div>
    </div>
  </section>

  <main id="dettagli">
    <h2>In pratica</h2>
    <p>Qui vanno le cose che servono: cosa fai, dove sei, come ti si contatta.</p>
  </main>
</body>
</html>
''';

/// Its colours, and the words that stay readable on a phone.
const _style = r'''
/* Tre colori presi dalla scena e un accento. */
:root {
  --notte: #191a38;
  --carta: #fdf3e3;
  --accento: #ffce73;
  --titoli: "Iowan Old Style", "Palatino Linotype", Palatino, Georgia, serif;
}

* { box-sizing: border-box; }

body {
  margin: 0;
  font-family: system-ui, sans-serif;
  line-height: 1.5;
  color: var(--carta);
  background: var(--notte);
}

.cielo.giorno { background: linear-gradient(#5f7fc4, #f3c9a5 75%); }
.cielo.tramonto { background: linear-gradient(#4a3f86, #e8795a 60%, #ffc983 85%); }
.cielo.notte { background: linear-gradient(#0d0e26, #2b2c63 80%); }
.stelle {
  background-image:
    radial-gradient(1.5px 1.5px at 20% 30%, #fff, transparent),
    radial-gradient(1px 1px at 70% 60%, #fff, transparent),
    radial-gradient(1.5px 1.5px at 85% 15%, #fff, transparent),
    radial-gradient(1px 1px at 40% 80%, #fff, transparent);
  background-size: 260px 220px, 190px 170px, 310px 260px, 150px 210px;
  -webkit-mask-image: linear-gradient(#000, transparent 65%);
  mask-image: linear-gradient(#000, transparent 65%);
}

.sole, .luna { position: absolute; border-radius: 50%; aspect-ratio: 1; }
.sole {
  width: min(24vw, 190px);
  left: 66%;
  top: 22%;
  background: #fff1cf;
  box-shadow: 0 0 120px 40px rgb(255 226 160 / .6);
}
.luna {
  width: min(13vw, 84px);
  left: 76%;
  top: 12%;
  background: #f4ecd6;
  box-shadow: 0 0 60px 8px rgb(244 236 214 / .3);
}
.piano { transform-origin: 52% 78%; }
.buio { background: linear-gradient(transparent 30%, rgb(16 17 46 / .55) 75%); }

.testo {
  position: absolute;
  left: clamp(22px, 7vw, 110px);
  right: 22px;
  max-width: 9em;
  margin: 0;
}
.alto { top: 13vh; top: 13svh; }
h1, h2 {
  margin: 0;
  font-family: var(--titoli);
  font-weight: 500;
  font-size: clamp(40px, 6.4vw, 96px);
  line-height: 1.04;
  letter-spacing: -.02em;
  text-wrap: balance;
  overflow-wrap: break-word;
}
div.testo, header.testo { max-width: none; font-size: clamp(16px, 1.5vw, 21px); }
.testo h1, .testo h2 { max-width: 10em; }
.testo p { max-width: 30em; margin: 18px 0 0; }

.tasto {
  display: inline-flex;
  align-items: center;
  min-height: 48px;
  margin-top: 26px;
  padding: 0 26px;
  border-radius: 999px;
  color: var(--notte);
  background: var(--accento);
  font-weight: 650;
  text-decoration: none;
}
.tasto:focus-visible { outline: 3px solid var(--carta); outline-offset: 3px; }

#dettagli {
  padding: clamp(64px, 12vw, 160px) clamp(22px, 7vw, 110px);
  background: var(--notte);
}
#dettagli h2 { font-size: clamp(32px, 4vw, 58px); }
#dettagli p { max-width: 38em; }

/* Sul telefono il sole sta sotto le parole. */
@media (max-width: 760px), (orientation: portrait) {
  .sole { left: 60%; top: 36%; width: 26vw; }
}
''';

/// Says in words what the engine would skip in silence.
const _check = r'''
"""The scroll story can be read by scroll.js, and works without a network.

Checks data-move, data-show and data-frames, the pictures of a film, that
scroll.js is loaded, and that nothing comes from another site.
"""
import re
import sys
from html.parser import HTMLParser
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
MOVES = {"x", "y", "s", "r", "rx", "ry", "o", "cut", "draw"}
LOADED = {"script": "src", "img": "src", "source": "src", "video": "src", "link": "href"}
problems = []


def numbers(text):
    try:
        return [float(n) for n in re.split(r"[\s,]+", text.strip())]
    except ValueError:
        return None


class Story(HTMLParser):
    def __init__(self, page):
        super().__init__()
        self.page = page
        self.cine = False
        self.stage = False
        self.engine = False

    def bad(self, why):
        problems.append(f"{self.page.relative_to(ROOT)}:{self.getpos()[0]}: {why}")

    def handle_starttag(self, tag, attrs):
        a = {k: v or "" for k, v in attrs}
        self.cine |= "data-cine" in a
        self.stage |= "cine-stage" in a.get("class", "").split()
        self.engine |= tag == "script" and a.get("src", "").endswith("scroll.js")
        loaded = a.get(LOADED.get(tag, ""), "")
        if re.match(r"(https?:)?//", loaded) and a.get("rel", "") != "canonical":
            self.bad(f"{loaded} viene da un altro sito: copialo nel progetto")
        for name in ("data-move", "data-move-phone"):
            for part in a.get(name, "").split(";"):
                if part.strip():
                    self.move(name, part)
        for name in ("data-show", "data-show-phone"):
            if name in a:
                n = numbers(a[name])
                if n is None or len(n) not in (2, 4) or n != sorted(n):
                    self.bad(f'{name}="{a[name]}": servono 2 o 4 numeri crescenti')
        if "data-frames" in a:
            self.film(a)

    def move(self, name, part):
        at, _, values = part.partition(":")
        if numbers(at) is None or not values.strip():
            self.bad(f'{name}: "{part.strip()}" non è «punto: valori»')
            return
        for pair in re.split(r"[\s,]+", values.strip()):
            key, _, value = pair.partition("=")
            if key not in MOVES or not numbers(value or "?"):
                self.bad(f'{name}: "{pair}" non è fra {", ".join(sorted(MOVES))}')

    def film(self, a):
        for end in ("", "-phone"):
            name = a.get("data-frames" + end)
            if not name:
                continue
            count = a.get("data-count" + end) or a.get("data-count", "")
            if "{n}" not in name or not count.isdigit():
                self.bad("data-frames vuole {n} nel nome e data-count")
                continue
            first = int(a.get("data-start", "1"))
            pad = int(a.get("data-pad", "4"))
            base = ROOT if name.startswith("/") else self.page.parent
            missing = [
                n
                for n in range(first, first + int(count))
                if not (base / name.lstrip("/").replace("{n}", str(n).zfill(pad))).exists()
            ]
            if missing:
                self.bad(f"mancano {len(missing)} immagini di {name}, la prima è la {missing[0]}")


for page in ROOT.rglob("*.html"):
    if "node_modules" in page.parts:
        continue
    story = Story(page)
    story.feed(page.read_text(encoding="utf-8"))
    if story.cine and not (story.stage and story.engine):
        problems.append(f"{page.relative_to(ROOT)}: manca .cine-stage o scroll.js")
for style in ROOT.rglob("*.css"):
    if re.search(r"(url\(\s*['\"]?|@import\s+['\"])(https?:)?//", style.read_text(encoding="utf-8")):
        problems.append(f"{style.relative_to(ROOT)}: prende qualcosa da un altro sito")

if problems:
    print("Da sistemare:")
    print("\n".join(problems))
    sys.exit(1)
print("Animazione a posto.")
''';
