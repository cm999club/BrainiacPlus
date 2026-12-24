// Renders the README graphics (docs/readme/img/*.png) from HTML with Playwright.
//
//   node docs/readme/source/render.mjs            # every image
//   node docs/readme/source/render.mjs hero icon  # only these
//
// Look: «Neon cosmico» sky (the app's CosmicBackdrop colours) with
// «Vetro morbido» glass cards on top. Font: Inter (system install).
// Icons: Lucide (ISC), paths copied in lucide.json.
import { createRequire } from 'node:module';
import { readFileSync, mkdirSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { tmpdir } from 'node:os';

// CommonJS require, so a global Playwright install works too (NODE_PATH).
const { chromium } = createRequire(import.meta.url)('playwright');

const here = dirname(fileURLToPath(import.meta.url));
const outDir = join(here, '..', 'img');
const logo = 'data:image/png;base64,' + readFileSync(join(here, 'logo.png')).toString('base64');
const lucide = JSON.parse(readFileSync(join(here, 'lucide.json'), 'utf8'));

// Official service logos: the app's own registry (assets/images/...) plus
// the two in ./logos (sources in logos/FONTI.md). Never recoloured.
const repo = join(here, '..', '..', '..');
const mime = { svg: 'image/svg+xml', png: 'image/png', webp: 'image/webp' };
const dataUri = (path) => `data:${mime[path.split('.').pop()]};base64,` + readFileSync(path).toString('base64');
const logoFiles = {
  ollama: 'assets/images/engine_logos/ollama.png', dwarfstar: 'assets/images/engine_logos/dwarfstar.svg',
  qwen: 'assets/images/model_logos/qwen.webp', comfyui: 'assets/images/engine_logos/comfyui.png',
  git: 'assets/images/engine_logos/git.svg', github: 'assets/images/engine_logos/github.svg',
  mcp: 'assets/images/engine_logos/mcp.svg', claude: 'assets/images/engine_logos/claude.png',
  artcraft: 'assets/images/engine_logos/artcraft.svg', blender: 'assets/images/engine_logos/blender.svg',
  chrome: 'assets/images/engine_logos/chrome.png', playwright: 'assets/images/engine_logos/playwright.svg',
  docker: 'assets/images/engine_logos/docker.png', openwa: 'assets/images/engine_logos/openwa.svg',
  n8n: 'docs/readme/source/logos/n8n.png', searxng: 'docs/readme/source/logos/searxng.svg',
};
const logos = Object.fromEntries(Object.entries(logoFiles).map(([k, f]) => [k, dataUri(join(repo, f))]));
// A logo on a light round badge, so dark marks (GitHub) read on the night sky.
// Logos that come as a filled square (their own background) fill the badge.
const fullBleed = new Set(['mcp', 'comfyui', 'docker', 'claude']);
const badge = (name, size = 50) => {
  const inner = fullBleed.has(name) ? size : Math.round(size * 0.64);
  return `<span style="width:${size}px;height:${size}px;border-radius:50%;overflow:hidden;background:#fbf9ff;display:inline-grid;place-items:center;flex:none;
  box-shadow:0 0 0 2px rgba(17,9,38,.9), 0 4px 14px rgba(5,2,15,.5)"><img src="${logos[name]}" style="width:${inner}px;height:${inner}px;object-fit:${fullBleed.has(name) ? 'cover' : 'contain'}"></span>`;
};

const C = {
  night: '#0B0717', deep: '#140A2E', violet: '#2A1258', purple: '#7D44F1',
  orange: '#FF7A1A', coral: '#F2604F', magenta: '#E040FB', blue: '#3B5BFF',
  lavender: '#C9B5FF', ice: '#9FB0FF', peach: '#FFC79A',
};

const icon = (name, size = 28, color = '#fff', width = 1.8) =>
  `<svg width="${size}" height="${size}" viewBox="0 0 24 24" fill="none" stroke="${color}" stroke-width="${width}" stroke-linecap="round" stroke-linejoin="round">${lucide[name]}</svg>`;

// Deterministic star field, so a re-render gives the same bytes.
function stars(w, h, n, seed = 7, keepOut = []) {
  let s = seed;
  const rnd = () => ((s = (s * 16807) % 2147483647) / 2147483647);
  let out = '';
  for (let i = 0; i < n; i++) {
    const x = rnd() * w, y = rnd() * h, r = rnd() < 0.08 ? 1.6 + rnd() : 0.5 + rnd() * 0.9;
    const o = 0.25 + rnd() * 0.65;
    if (keepOut.some(([x0, y0, x1, y1]) => x >= x0 && x <= x1 && y >= y0 && y <= y1)) continue;
    out += `<circle cx="${x.toFixed(1)}" cy="${y.toFixed(1)}" r="${r.toFixed(2)}" fill="#fff" opacity="${o.toFixed(2)}"/>`;
  }
  return `<svg class="stars" width="${w}" height="${h}">${out}</svg>`;
}

const baseCss = (w, h) => `
  *{box-sizing:border-box;margin:0;padding:0}
  html,body{width:${w}px;height:${h}px;overflow:hidden}
  body{font-family:'Inter',sans-serif;color:#fff;-webkit-font-smoothing:antialiased;
    background:
      radial-gradient(900px 520px at 18% 30%, ${C.purple}55, transparent 70%),
      radial-gradient(700px 480px at 88% 85%, ${C.magenta}30, transparent 70%),
      radial-gradient(600px 400px at 75% 5%, ${C.blue}35, transparent 70%),
      linear-gradient(160deg, ${C.deep} 0%, ${C.night} 55%, #07040f 100%);
    position:relative}
  .stars{position:absolute;inset:0;pointer-events:none}
  .glass{background:linear-gradient(155deg, rgba(255,255,255,.12), rgba(255,255,255,.035)), rgba(17,9,38,.72);
    border:1px solid rgba(255,255,255,.16);border-radius:22px;
    box-shadow:0 1px 0 rgba(255,255,255,.18) inset, 0 18px 50px rgba(5,2,15,.55);
    backdrop-filter:blur(18px)}
  .grad{background:linear-gradient(95deg, ${C.orange}, ${C.coral} 35%, ${C.magenta} 70%, ${C.lavender});
    -webkit-background-clip:text;background-clip:text;color:transparent}
  .eyebrow{font-size:15px;letter-spacing:.22em;text-transform:uppercase;color:${C.lavender};font-weight:600}
  .chip{display:inline-flex;align-items:center;gap:8px;padding:9px 16px;border-radius:999px;font-size:17px;font-weight:500;
    background:rgba(255,255,255,.07);border:1px solid rgba(255,255,255,.16);color:#efe9ff}
  .dot{width:8px;height:8px;border-radius:50%}
  .orb{border-radius:16px;display:grid;place-items:center;
    box-shadow:0 0 0 1px rgba(255,255,255,.22) inset, 0 8px 26px var(--glow)}
`;

const page = (w, h, body, extraCss = '', starCount = 260, keepOut = []) => `<!doctype html><html><head><meta charset="utf-8">
<style>${baseCss(w, h)}${extraCss}</style></head><body>${stars(w, h, starCount, 7, keepOut)}${body}</body></html>`;

const orbBg = (a, b) => `background:linear-gradient(145deg, ${a}, ${b});--glow:${a}66`;

// ---------------------------------------------------------------- scenes
const scenes = {};

// The cosmic tile: night sky, glow, stars. Shared by the repository icon and
// the app icons (Linux, macOS, Android, iPhone), so they stay one sign.
const tileSky = `radial-gradient(55% 48% at 40% 40%, ${C.purple}70, transparent 72%),
  radial-gradient(45% 45% at 85% 90%, ${C.magenta}40, transparent 70%),
  linear-gradient(160deg, ${C.violet}, ${C.night} 70%)`;
const square = (size, inner) => ({
  w: size, h: size, transparent: true,
  html: `<!doctype html><html><head><meta charset="utf-8"><style>
    *{margin:0;padding:0}html,body{width:${size}px;height:${size}px;background:transparent;overflow:hidden}
    svg.stars{position:absolute;inset:0;width:100%;height:100%}
  </style></head><body>${inner}</body></html>`,
});
const starsFit = (n, seed) => stars(480, 480, n, seed).replace('<svg class="stars" width="480" height="480">', '<svg class="stars" viewBox="0 0 480 480" preserveAspectRatio="none">');
// Logo of width pct% of the box, centred (its art sits a little high: +1%).
const logoIn = (pct) => `<img src="${logo}" style="position:absolute;width:${pct}%;left:${(100 - pct) / 2}%;top:${(100 - pct) / 2 + 1}%;
  filter:drop-shadow(0 ${pct / 8}px ${pct / 3}px rgba(10,0,30,.6))">`;

// Repository icon and Linux/macOS app icon: rounded tile with a margin.
scenes.icon = () => square(512, `<div style="position:absolute;inset:16px;border-radius:112px;overflow:hidden;background:${tileSky};
  box-shadow:0 0 0 2px rgba(255,255,255,.14) inset">${starsFit(90, 11)}${logoIn(86)}</div>`);
// iPhone: full-bleed and opaque (the system rounds it).
scenes['app-icon-ios'] = () => ({ ...square(512, `<div style="position:absolute;inset:0;background:${tileSky}">${starsFit(90, 11)}${logoIn(84)}</div>`), transparent: false });
// Android adaptive icon: background (sky) and foreground (logo in the 66% safe zone).
scenes['app-icon-android-bg'] = () => ({ ...square(432, `<div style="position:absolute;inset:0;background:${tileSky}">${starsFit(90, 11)}</div>`), transparent: false });
scenes['app-icon-android-fg'] = () => square(432, logoIn(58));
// Android before 8 (no adaptive icons): the rounded tile.
scenes['app-icon-android-legacy'] = () => square(192, `<div style="position:absolute;inset:8px;border-radius:40px;overflow:hidden;background:${tileSky}">${starsFit(60, 11)}${logoIn(86)}</div>`);

// Hero banner, also the 1280×640 social preview (keep 40px safe margin).
scenes.hero = () => ({
  w: 1280, h: 640,
  html: page(1280, 640, `
    <div style="position:absolute;left:40px;top:70px;width:520px;height:520px;border-radius:50%;
      background:radial-gradient(circle, ${C.purple}55, transparent 65%)"></div>
    <img src="${logo}" style="position:absolute;left:58px;top:92px;width:470px;filter:drop-shadow(0 18px 40px rgba(10,0,30,.7))">
    <div style="position:absolute;left:590px;top:128px;width:670px">
      <div class="eyebrow">Public beta</div>
      <div style="font-family:'Inter Display','Inter';font-weight:800;font-size:92px;letter-spacing:-.03em;line-height:1.02;margin-top:14px">
        Brainiac<span class="grad">Plus</span></div>
      <div style="font-size:30px;line-height:1.3;font-weight:500;margin-top:18px;color:#f3eeff">
        Your personal AI, on your own computer.<br>It doesn't just answer. <span class="grad" style="font-weight:700">It does the work.</span></div>
      <div style="display:flex;flex-wrap:wrap;gap:10px;margin-top:30px">
        <span class="chip"><span class="dot" style="background:${C.orange}"></span>Local AI</span>
        <span class="chip"><span class="dot" style="background:${C.magenta}"></span>Agents that act</span>
        <span class="chip"><span class="dot" style="background:${C.purple}"></span>Linux · Mac · Windows · iPhone</span>
      </div>
      <div style="margin-top:34px;font-size:18px;color:${C.lavender};font-style:italic;font-weight:500">Il cervello è tuo.</div>
    </div>`, '.chip{font-size:16px;padding:8px 14px;gap:7px}', 320, [[590, 110, 1250, 560]]),
});

// What it does: 16 glass cards; official logos where a service is behind it.
const features = [
  ['layout-dashboard', 'Dashboard', 'Widget board with live CPU, RAM, GPU and disk', C.orange, C.coral, []],
  ['folder-kanban', 'Projects', 'New-project wizard, kit, git history and branches', C.coral, C.magenta, ['git', 'github']],
  ['bot', 'Agent', 'Chat · Plan · Agent. It runs the task for you', C.purple, C.magenta, ['mcp']],
  ['file-text', 'Artefatti', 'Docs, code and pages open in a side panel', C.magenta, C.purple, []],
  ['cpu', 'Local AI', 'Engine presets with failover, models that fit your GPU', C.blue, C.purple, ['ollama', 'dwarfstar', 'qwen']],
  ['image', 'Images', 'Image engine: start, models, trials, free VRAM', C.orange, C.magenta, ['comfyui']],
  ['palette', 'ArtCraft apps', 'Creative apps per project, with their MCP tools', C.magenta, C.coral, ['artcraft', 'blender']],
  ['globe', 'Browser', 'The agent drives a real browser, clicks with your ok', C.blue, C.magenta, ['chrome', 'playwright']],
  ['messages-square', 'WhatsApp', 'Your own instance: read chats, send only on confirm', C.coral, C.orange, ['openwa']],
  ['calendar-clock', 'Automations', 'Scheduled runs with a clear gate, plus your workflows', C.orange, C.purple, ['n8n']],
  ['plug', 'Claude, over MCP', 'Claude Code and Claude Desktop work inside the app', C.purple, C.blue, ['claude', 'mcp']],
  ['server', 'Local services', 'Every loopback service in one place, pages in the app', C.blue, C.magenta, ['docker', 'searxng']],
  ['mic', 'Voice', 'Ctrl+M anywhere, local transcription, never approvals', C.coral, C.magenta, []],
  ['smartphone', 'Phones', 'Pinned TLS link with a QR: mic, chat, files', C.purple, C.magenta, []],
  ['box', 'Workspace V.3D', 'A 3D room with your subagents at their desks', C.purple, C.orange, []],
  ['sparkles', 'Control Center', 'Tray and GNOME top bar: machine, agents, engine', C.magenta, C.blue, []],
];
scenes.features = () => {
  const W = 1600, H = 1250;
  const cards = features.map(([ic, t, d, a, b, brands]) => `
    <div class="glass" style="padding:26px 26px 24px;height:226px;position:relative">
      <div style="display:flex;justify-content:space-between;align-items:flex-start">
        <div class="orb" style="width:58px;height:58px;${orbBg(a, b)}">${icon(ic, 30)}</div>
        <div style="display:flex;gap:8px">${brands.map((n) => badge(n, 52)).join('')}</div>
      </div>
      <div style="font-size:27px;font-weight:700;margin-top:20px;letter-spacing:-.01em">${t}</div>
      <div style="font-size:20px;line-height:1.38;color:#e2d9fa;margin-top:8px">${d}</div>
    </div>`).join('');
  return { w: W, h: H, html: page(W, H, `
    <div style="position:absolute;left:64px;top:56px">
      <div class="eyebrow">What it does</div>
      <div style="font-family:'Inter Display','Inter';font-size:52px;font-weight:800;letter-spacing:-.02em;margin-top:10px">
        One app. <span class="grad">Everything you need, on your machine.</span></div>
    </div>
    <div style="position:absolute;left:64px;right:64px;top:200px;display:grid;grid-template-columns:repeat(4,1fr);gap:20px">${cards}</div>`, '', 260, [[60, 40, 1250, 170]]) };
};

// Architecture: replaces the ASCII diagram.
scenes.architecture = () => {
  const W = 1600, H = 860;
  const node = (x, y, w, h, ic, a, b, title, sub, inner = '') => `
    <div class="glass" style="position:absolute;left:${x}px;top:${y}px;width:${w}px;height:${h}px;padding:24px 26px">
      <div style="display:flex;gap:16px;align-items:center">
        <div class="orb" style="width:54px;height:54px;flex:none;${orbBg(a, b)}">${icon(ic, 28)}</div>
        <div><div style="font-size:25px;font-weight:700">${title}</div>
        <div style="font-size:17px;color:#d9cff5;margin-top:4px">${sub}</div></div>
      </div>${inner}</div>`;
  const label = (x, y, t, color = C.lavender) => `<div style="position:absolute;left:${x}px;top:${y}px;transform:translate(-50%,-50%);z-index:3;
      font:600 15px 'JetBrains Mono',monospace;color:${color};background:${C.night};padding:6px 12px;border-radius:999px;
      border:1px solid ${color}66;white-space:nowrap">${t}</div>`;
  const small = (t) => `<span class="chip" style="font-size:15px;padding:6px 12px">${t}</span>`;
  const engines = [['ollama', 'Ollama', ':11434'], ['dwarfstar', 'DwarfStar', ':8000'], ['qwen', 'llama.cpp', ':8081'], ['comfyui', 'ComfyUI', 'images'],
    ['searxng', 'SearXNG', ':8888'], ['openwa', 'OpenWA', ':2790'], ['n8n', 'n8n', ':5678']]
    .map(([l, n, p]) => `<div class="chip" style="font-size:17px;padding:5px 14px 5px 5px;gap:9px">${badge(l, 34)}<b style="font-weight:600">${n}</b><span style="color:${C.lavender};font-family:'JetBrains Mono';font-size:14px">${p}</span></div>`).join('');
  return { w: W, h: H, html: page(W, H, `
    <div style="position:absolute;left:64px;top:52px">
      <div class="eyebrow">Architecture</div>
      <div style="font-family:'Inter Display','Inter';font-size:48px;font-weight:800;letter-spacing:-.02em;margin-top:10px">
        Everything talks <span class="grad">over loopback.</span></div>
    </div>
    <svg style="position:absolute;inset:0;z-index:2" width="${W}" height="${H}">
      <defs>
        <linearGradient id="g1" gradientUnits="userSpaceOnUse" x1="640" y1="0" x2="900" y2="0"><stop offset="0" stop-color="${C.orange}"/><stop offset="1" stop-color="${C.magenta}"/></linearGradient>
        <linearGradient id="g2" gradientUnits="userSpaceOnUse" x1="0" y1="410" x2="0" y2="600"><stop offset="0" stop-color="${C.purple}"/><stop offset="1" stop-color="${C.blue}"/></linearGradient>
        <linearGradient id="g3" x1="0" y1="0" x2="1" y2="1"><stop offset="0" stop-color="${C.magenta}"/><stop offset="1" stop-color="${C.orange}"/></linearGradient>
      </defs>
      <g fill="none" stroke-width="3" stroke-linecap="round">
        <path d="M640 315 H900" stroke="url(#g1)"/>
        <path d="M1240 315 H1320" stroke="${C.ice}" stroke-dasharray="2 9"/>
        <path d="M250 410 V600" stroke="url(#g2)"/>
        <path d="M520 410 C520 500 760 490 760 580" stroke="url(#g3)"/>
      </g>
    </svg>
    ${node(80, 220, 560, 190, 'layout-dashboard', C.purple, C.magenta, 'Flutter app', 'Dart core · Linux, Mac, Windows',
      `<div style="display:flex;gap:8px;margin-top:26px">${small('Agent')}${small('Sandbox')}${small('SafeGit')}${small('MCP server')}</div>`)}
    ${node(900, 240, 340, 150, 'network', C.blue, C.purple, 'Go gateway', '127.0.0.1:9466 · MCP', `<div style="position:absolute;right:22px;bottom:20px">${badge('mcp', 34)}</div>`)}
    <div class="glass" style="position:absolute;left:1320px;top:240px;width:220px;height:150px;padding:22px 24px">
      <div style="display:flex;justify-content:space-between;align-items:center"><div class="eyebrow" style="font-size:13px">MCP clients</div>${badge('claude', 34)}</div>
      <div style="font-size:19px;font-weight:600;margin-top:10px;line-height:1.5">Claude Code<br>Claude Desktop</div></div>
    ${node(80, 600, 340, 150, 'smartphone', C.purple, C.blue, 'Phones', 'iPhone · iPad · Android')}
    ${label(770, 315, 'stdio JSON-RPC')}
    ${label(250, 505, 'TLS :9465 · pinned', C.ice)}
    ${label(640, 500, 'loopback only', C.peach)}
    <div class="glass" style="position:absolute;left:560px;top:580px;width:980px;height:190px;padding:24px 28px">
      <div class="eyebrow" style="font-size:14px">Local engines and services</div>
      <div style="display:flex;flex-wrap:wrap;gap:10px;margin-top:18px">${engines}</div>
    </div>`, '', 260, [[60, 40, 900, 170]]) };
};

// Agent loop.
scenes['agent-loop'] = () => {
  const W = 1600, H = 760;
  const steps = [
    ['target', 'Goals', 'Your request becomes a short list of goals', C.orange, C.coral],
    ['cpu', 'Local model', 'Reads the conversation and the tool list', C.purple, C.magenta],
    ['wrench', 'Tools', 'Files, run in the sandbox, search, browser, MCP', C.magenta, C.coral],
    ['eye-off', 'Results', 'Scrubbed of secrets, sent back to the model', C.blue, C.purple],
    ['badge-check', 'Reviewer', 'A skeptical second call checks the goals', C.coral, C.orange],
  ];
  const x0 = 64, cw = 268, gap = 30;
  const cards = steps.map(([ic, t, d, a, b], i) => `
    <div class="glass" style="position:absolute;left:${x0 + i * (cw + gap)}px;top:300px;width:${cw}px;height:230px;padding:24px">
      <div style="display:flex;justify-content:space-between;align-items:flex-start">
        <div class="orb" style="width:56px;height:56px;${orbBg(a, b)}">${icon(ic, 28)}</div>
        <div style="font:700 15px 'JetBrains Mono';color:${C.lavender};opacity:.8">0${i + 1}</div></div>
      <div style="font-size:24px;font-weight:700;margin-top:18px">${t}</div>
      <div style="font-size:17px;line-height:1.42;color:#d9cff5;margin-top:8px">${d}</div>
    </div>`).join('');
  const arrows = steps.slice(0, -1).map((_, i) => {
    const x = x0 + (i + 1) * (cw + gap) - gap / 2;
    return `<path d="M${x - 9} 415 l9 0 m-5 -5 l5 5 l-5 5" />`;
  }).join('');
  const lx1 = x0 + 1 * (cw + gap) + cw / 2, lx2 = x0 + 3 * (cw + gap) + cw / 2;
  return { w: W, h: H, html: page(W, H, `
    <div style="position:absolute;left:64px;top:52px">
      <div class="eyebrow">How the agent works</div>
      <div style="font-family:'Inter Display','Inter';font-size:48px;font-weight:800;letter-spacing:-.02em;margin-top:10px">
        A loop, <span class="grad">not magic.</span></div>
      <div style="font-size:21px;color:#d9cff5;margin-top:12px;max-width:1100px">The model answers or asks for tools, the app runs them and sends back the results, until the reviewer agrees it's <b style="color:#fff">done</b>.</div>
    </div>
    <svg style="position:absolute;inset:0" width="${W}" height="${H}">
      <defs><linearGradient id="lg" x1="0" x2="1"><stop offset="0" stop-color="${C.magenta}"/><stop offset="1" stop-color="${C.purple}"/></linearGradient></defs>
      <g fill="none" stroke="${C.lavender}" stroke-width="2.5" stroke-linecap="round" stroke-linejoin="round">${arrows}</g>
      <path d="M${lx2} 530 C${lx2} 640 ${lx1} 640 ${lx1} 536" fill="none" stroke="url(#lg)" stroke-width="3" stroke-dasharray="3 9" stroke-linecap="round"/>
      <path d="M${lx1 - 7} 546 l7 -10 l7 10" fill="none" stroke="${C.magenta}" stroke-width="3" stroke-linecap="round" stroke-linejoin="round"/>
    </svg>
    ${cards}
    <div style="position:absolute;left:${(lx1 + lx2) / 2}px;top:612px;transform:translateX(-50%);font:600 16px 'JetBrains Mono';color:${C.lavender};background:${C.night}e0;padding:6px 14px;border-radius:999px;border:1px solid ${C.purple}88">repeat until done · step limit</div>
    <div style="position:absolute;left:64px;bottom:44px;display:flex;gap:12px">
      <span class="chip">${icon('messages-square', 18, C.peach)}Questions & confirmations as chat cards</span>
      <span class="chip">${icon('network', 18, C.peach)}Team of subagents, one inference at a time</span>
      <span class="chip">${icon('file-text', 18, C.peach)}Run ledger for long tasks</span>
    </div>`, '', 260, [[60, 40, 1250, 230]]) };
};

// Privacy / security pillars.
scenes.privacy = () => {
  const W = 1600, H = 640;
  const pillars = [
    ['lock', 'Loopback only', 'AI engines answer on 127.0.0.1. Cloud engines are opt-in, per project, with your own key and a monthly cap.', C.orange, C.coral],
    ['shield-check', 'Sandboxed commands', 'On Linux every agent run happens in bubblewrap: tokens, keys and session sockets are hidden.', C.purple, C.magenta],
    ['git-branch', 'SafeGit', 'Every git the app launches reads a private copy of the config. Hooks never run from the app.', C.magenta, C.coral],
    ['eye-off', 'Secrets scrubbed', 'Every text that leaves the core is filtered for tokens and .env values first.', C.blue, C.purple],
  ];
  const cards = pillars.map(([ic, t, d, a, b]) => `
    <div class="glass" style="padding:28px;height:300px">
      <div class="orb" style="width:60px;height:60px;${orbBg(a, b)}">${icon(ic, 30)}</div>
      <div style="font-size:26px;font-weight:700;margin-top:22px">${t}</div>
      <div style="font-size:18px;line-height:1.45;color:#d9cff5;margin-top:10px">${d}</div>
    </div>`).join('');
  return { w: W, h: H, html: page(W, H, `
    <div style="position:absolute;left:64px;top:52px">
      <div class="eyebrow">Privacy by design</div>
      <div style="font-family:'Inter Display','Inter';font-size:48px;font-weight:800;letter-spacing:-.02em;margin-top:10px">
        Your data stays <span class="grad">on your machine.</span></div>
    </div>
    <div style="position:absolute;left:64px;right:64px;top:240px;display:grid;grid-template-columns:repeat(4,1fr);gap:22px">${cards}</div>`, '', 260, [[60, 40, 900, 170]]) };
};

// ---------------------------------------------------------------- render
// App icon scenes go to APP_ICON_OUT (app_icons.sh places them); by default
// only the README images are rendered.
const appIconOut = process.env.APP_ICON_OUT || join(tmpdir(), 'brainiac-app-icons');
const want = process.argv.slice(2);
const names = want.length ? want : Object.keys(scenes).filter((n) => !n.startsWith('app-icon'));
mkdirSync(appIconOut, { recursive: true });
mkdirSync(outDir, { recursive: true });
const browser = await chromium.launch();
for (const name of names) {
  const { w, h, html, transparent } = scenes[name]();
  const pg = await browser.newPage({ viewport: { width: w, height: h }, deviceScaleFactor: 2 });
  await pg.setContent(html, { waitUntil: 'load' });
  await pg.evaluate(() => document.fonts.ready);
  const dir = name.startsWith('app-icon') ? appIconOut : outDir;
  await pg.screenshot({ path: join(dir, `${name}.png`), omitBackground: !!transparent });
  await pg.close();
  console.log('wrote', `${name}.png`);
}
await browser.close();
