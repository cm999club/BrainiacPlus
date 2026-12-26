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
  for (const name of Object.getOwnPropertyNames(graphics)) {
    const usual = Object.getOwnPropertyDescriptor(graphics, name).value;
    if (typeof usual !== 'function' || name === 'getError' || name === 'constructor') { continue; }
    graphics[name] = function (...rest) {
      const answer = usual.apply(this, rest);
      const wrong = error.call(this);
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
