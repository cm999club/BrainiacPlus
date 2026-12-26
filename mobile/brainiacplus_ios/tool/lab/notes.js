(() => {
  const say = (kind, ...words) =>
    NOTE(kind + ': ' + words.map(String).join(' '));
  for (const kind of ['log', 'info', 'warn', 'error']) {
    const usual = console[kind];
    console[kind] = (...words) => { say(kind, ...words); usual.apply(console, words); };
  }
  addEventListener('error', (e) => say('broken', e.message ?? e.target?.src ?? e.target?.href), true);
  addEventListener('unhandledrejection', (e) => say('rejected', e.reason));
  const adapter = navigator.gpu?.requestAdapter;
  if (adapter) {
    GPU.prototype.requestAdapter = async function (...rest) {
      const found = await adapter.apply(this, rest);
      say('adapter', found, found?.info?.vendor, found?.info?.architecture);
      return found;
    };
  }
  const open = HTMLCanvasElement.prototype.getContext;
  HTMLCanvasElement.prototype.getContext = function (kind, ...rest) {
    const context = open.call(this, kind, ...rest);
    say('context', kind, context);
    if (context?.getParameter) {
      for (const name of ['RENDERER', 'VERSION', 'MAX_TEXTURE_SIZE', 'MAX_SAMPLES', 'MAX_ARRAY_TEXTURE_LAYERS']) {
        say('graphics', name, context.getParameter(context[name]));
      }
      say('graphics', context.getSupportedExtensions());
    }
    return context;
  };
  // Quale comando della grafica fallisce: dopo ognuno si chiede
  // l'errore, che poi la pagina ritrova quando lo chiede lei.
  const quiet = false;
  const graphics = WebGL2RenderingContext.prototype;
  const error = graphics.getError;
  let kept = 0;
  let told = 0;
  const brief = (value) => ArrayBuffer.isView(value) ? value.constructor.name + value.length : String(value);
  const raw = { read: graphics.readPixels, bind: graphics.bindFramebuffer, get: graphics.getParameter, status: graphics.checkFramebufferStatus };
let shot = null;
const at = (type, x, y, buttons) => {
  if (type === 'pointermove') {
    document.querySelector('canvas').dispatchEvent(new MouseEvent('mousemove', {
      bubbles: true, cancelable: true, clientX: x, clientY: y, buttons }));
  }
  document.querySelector('canvas').dispatchEvent(new PointerEvent(type, {
  bubbles: true, cancelable: true, clientX: x, clientY: y, button: type === 'pointermove' ? -1 : 0, buttons,
  pointerId: 1, pointerType: 'mouse', isPrimary: true, pressure: buttons ? 0.5 : 0 }));
};
const pause = (ms) => new Promise((done) => setTimeout(done, ms));
const press = async (x, y) => {
  at('pointermove', x, y, 0); await pause(300);
  at('pointerdown', x, y, 1); await pause(150);
  at('pointerup', x, y, 0); await pause(1500);
};
const keep = async (name) => { shot = name; for (let i = 0; i < 12 && shot; i += 1) { at('pointermove', 50 + (i % 6) * 42, 16, 0); await pause(500); } say('kept', name, shot ? 'NO' : 'yes'); };
setTimeout(async () => {
  await keep('1-home');
  await press(120, 106);
  await keep('2-new');
  await press(884, 540);
  await pause(2000);
  await keep('3-document');
  await press(20, 363);
  at('pointermove', 350, 250, 0); await pause(300);
  at('pointerdown', 350, 250, 1); await pause(100);
  for (let i = 1; i <= 14; i += 1) { at("pointermove", 350 + i * 15, 250 + Math.sin(i / 2) * 60, 1); await pause(40); }
  at('pointerup', 560, 250, 0); await pause(1500);
  await keep('4-stroke');
}, 12000);
const counts = {};
let steps = 0;
let looks = 0;
const colours = (g, w, h) => {
  const bytes = new Uint8Array(w * h * 4);
  raw.read.call(g, 0, 0, w, h, g.RGBA, g.UNSIGNED_BYTE, bytes);
  const failed = error.call(g);
  const seen = new Map();
  for (let i = 0; i < bytes.length; i += 4 * 7) {
    const c = [bytes[i], bytes[i + 1], bytes[i + 2], bytes[i + 3]].join();
    seen.set(c, (seen.get(c) ?? 0) + 1);
  }
  const top = [...seen].sort((a, b) => b[1] - a[1]).slice(0, 3).map(([c, n]) => c + 'x' + n).join(' ');
  return `colours ${seen.size} (${top}) error ${failed}`;
};
const look = (g, name) => {
  if (!/^(draw|blit|clear$|clearBuffer)/.test(name)) { return; }
  const target = raw.get.call(g, g.DRAW_FRAMEBUFFER_BINDING);
  steps += 1;
  if (steps <= 60) { say('step', steps, name, target ? 'inside 0x' + raw.status.call(g, g.DRAW_FRAMEBUFFER).toString(16) : 'SCREEN'); }
  if (!target && shot) {
    const label = shot;
    shot = null;
    const w = g.drawingBufferWidth, h = g.drawingBufferHeight;
    const from = raw.get.call(g, g.READ_FRAMEBUFFER_BINDING);
    raw.bind.call(g, g.READ_FRAMEBUFFER, null);
    const bytes = new Uint8Array(w * h * 4);
    raw.read.call(g, 0, 0, w, h, g.RGBA, g.UNSIGNED_BYTE, bytes);
    raw.bind.call(g, g.READ_FRAMEBUFFER, from);
    const paper = Object.assign(document.createElement('canvas'), { width: w, height: h });
    const image = new ImageData(w, h);
    for (let y = 0; y < h; y += 1) { image.data.set(bytes.subarray(y * w * 4, (y + 1) * w * 4), (h - 1 - y) * w * 4); }
    paper.getContext('2d').putImageData(image, 0, 0);
    paper.toBlob((blob) => fetch('/shot?' + label, { method: 'POST', body: blob }));
  }
  if (target || looks >= 12) { return; }
  looks += 1;
  const from = raw.get.call(g, g.READ_FRAMEBUFFER_BINDING);
  const w = g.drawingBufferWidth, h = g.drawingBufferHeight;
  if (from) { say('source', w, h, colours(g, w, h)); }
  raw.bind.call(g, g.READ_FRAMEBUFFER, null);
  say('screen', w, h, colours(g, w, h));
  raw.bind.call(g, g.READ_FRAMEBUFFER, from);
};
setInterval(() => say('counts', JSON.stringify(counts)), 10000);
for (const name of Object.getOwnPropertyNames(graphics)) {
    const usual = Object.getOwnPropertyDescriptor(graphics, name).value;
    if (typeof usual !== 'function' || name === 'getError' || name === 'constructor') { continue; }
    graphics[name] = function (...rest) {
      const answer = usual.apply(this, rest);
      const wrong = error.call(this);
      if (/^(draw|blit|clear$|clearBuffer|linkProgram|flush|fenceSync|texSub|bufferSub)/.test(name)) { counts[name] = (counts[name] ?? 0) + 1; }
    look(this, name);
    if (wrong) {
        kept ||= wrong;
        told += 1;
        if (told <= 40) { say('gl', '0x' + wrong.toString(16), name, rest.map(brief).join(',')); }
      }
      return answer;
    };
  }
  graphics.getError = function () {
    const wrong = kept;
    kept = 0;
    return quiet ? 0 : wrong;
  };
  let frames = 0;
  const count = () => { frames += 1; requestAnimationFrame(count); };
  count();
  setInterval(() => {
    const canvas = document.querySelector('canvas');
    say('state', navigator.gpu ? 'webgpu' : 'no webgpu', 'frames', frames, 'canvas',
      canvas?.width, canvas?.height, canvas?.clientWidth, canvas?.clientHeight,
      document.querySelector('[id$=_loading]') ? 'loading' : 'started');
  }, 5000);
})();
