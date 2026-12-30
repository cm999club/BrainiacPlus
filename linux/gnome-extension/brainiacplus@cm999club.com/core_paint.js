// How the Core of the screen looks: Cairo and nothing of the shell, so the
// same strokes can be drawn on a PNG and looked at without a desktop
// (dev/core_sheet.js).
//
// Closed, it is the brain of the logo with its orbit. Open, she rises from
// that brain: the brain becomes her hair, the orbit comes down to her
// waist. Colours, poses and paces are those of the app's own figure
// (lib/core/widgets/brainiac/brainiac_figure.dart); every state but the
// calm one also has a mark of its own next to the head, so that no state
// is told by its colour alone.

import Cairo from 'gi://cairo';

// The canvas, and where things are in it. The closed Core is centred on
// HEAD, the point that never moves while she opens.
export const CANVAS = {width: 260, height: 312};
export const HEAD = {x: 130, y: 92};
export const FIGURE_HEIGHT = 250;
const FIGURE_WIDTH = FIGURE_HEIGHT * 237 / 560;
const FIGURE_TOP = 50;
const WAIST = FIGURE_TOP + FIGURE_HEIGHT * 0.43;
const FACE = {x: HEAD.x - FIGURE_WIDTH * 0.005, y: FIGURE_TOP + FIGURE_HEIGHT * 0.2};

// The side of the logo's square when closed, and the logo's ellipse in it
// (fitted on the logo: centre, half axes, tilt).
const LOGO = 112;
const RING = {
    x: HEAD.x - 0.005 * LOGO, y: HEAD.y - 0.043 * LOGO,
    rx: 0.502 * LOGO, ry: 0.182 * LOGO, tilt: -0.3686,
};
const WAIST_RING = {
    x: HEAD.x, y: WAIST,
    rx: FIGURE_WIDTH * 0.62, ry: FIGURE_WIDTH * 0.13, tilt: 0,
};

const FIRE = '#fa680a';
const RASPBERRY = '#c23379';
const ORBIT = '#f7924a';
const PLANET = '#f0654f';
const MAGENTA = '#ea1cf0';
const AMBER = '#ffb020';
const RED = '#f5584a';
const GREEN = '#3ddc97';
const HANDS = '#22d3ee';
const NIGHT = '#140e28';

// halo, its rim, the orbit, the planets, how bright, turns a second, her
// pose and the mark beside her head.
export const MOODS = {
    idle: {
        halo: FIRE, rim: RASPBERRY, orbit: ORBIT, planet: PLANET,
        glow: 0.34, turns: 0.10, pose: 'idle', mark: null,
    },
    listening: {
        halo: FIRE, rim: RASPBERRY, orbit: ORBIT, planet: PLANET,
        glow: 0.42, turns: 0.12, pose: 'idle', mark: 'ear',
    },
    thinking: {
        halo: MAGENTA, rim: RASPBERRY, orbit: ORBIT, planet: MAGENTA,
        glow: 0.40, turns: 0.32, pose: 'think', mark: 'dots',
    },
    speaking: {
        halo: '#ff5f8f', rim: FIRE, orbit: ORBIT, planet: PLANET,
        glow: 0.50, turns: 0.16, pose: 'idle', mark: 'voice',
    },
    working: {
        halo: MAGENTA, rim: RASPBERRY, orbit: ORBIT, planet: MAGENTA,
        glow: 0.50, turns: 0.50, pose: 'think', mark: 'count', trail: true,
    },
    ask: {
        halo: AMBER, rim: FIRE, orbit: AMBER, planet: PLANET,
        glow: 0.52, turns: 0.20, pose: 'greet', mark: 'question', pulse: true,
    },
    done: {
        halo: '#ffd27a', rim: FIRE, orbit: ORBIT, planet: PLANET,
        glow: 0.60, turns: 0.25, pose: 'divine', mark: 'tick',
    },
    failed: {
        halo: RED, rim: RASPBERRY, orbit: RED, planet: RED,
        glow: 0.50, turns: 0.06, pose: 'greet', mark: 'bang', pulse: true,
    },
};

export const moodOf = name => MOODS[name] ?? MOODS.idle;

// The colour that stands for a mood outside the drawing: the bubble's
// border, the dot beside its name.
export function accentOf(name) {
    switch (name) {
    case 'ask': return AMBER;
    case 'failed': return RED;
    case 'done': return GREEN;
    default: return moodOf(name).halo;
    }
}

export const SPRITES = {
    brain: 'core-brain.png',
    idle: 'core-idle.png',
    greet: 'core-greet.png',
    think: 'core-think.png',
    divine: 'core-divine.png',
};

function rgb(hex) {
    const n = parseInt(hex.slice(1), 16);
    return [((n >> 16) & 255) / 255, ((n >> 8) & 255) / 255, (n & 255) / 255];
}

const lerp = (a, b, t) => a + (b - a) * t;
const clamp01 = v => Math.min(1, Math.max(0, v));

function smooth(from, to, v) {
    const t = clamp01((v - from) / (to - from));
    return t * t * (3 - 2 * t);
}

// Her images, read once and kept at the size they are drawn: scaling the
// full picture at every frame would cost the shell far more than the rest.
export class Sprites {
    constructor(dir) {
        this._dir = dir;
        this._full = new Map();
        this._sized = new Map();
    }

    _load(name) {
        if (!this._full.has(name)) {
            let surface = null;
            try {
                surface = Cairo.ImageSurface.createFromPNG(
                    `${this._dir}/${SPRITES[name]}`);
                if (surface.getWidth() <= 0)
                    surface = null;
            } catch (_e) {
                // A missing image leaves the halo, the orbit and the mark.
            }
            this._full.set(name, surface);
        }
        return this._full.get(name);
    }

    // The image [width] wide on a screen of [density] pixels a point.
    get(name, width, density) {
        const key = `${name} ${density}`;
        if (!this._sized.has(key)) {
            const full = this._load(name);
            let entry = null;
            if (full) {
                const scale = width * density / full.getWidth();
                const w = Math.ceil(full.getWidth() * scale);
                const h = Math.ceil(full.getHeight() * scale);
                const surface = new Cairo.ImageSurface(
                    Cairo.Format.ARGB32, w, h);
                const cr = new Cairo.Context(surface);
                cr.scale(scale, scale);
                cr.setSourceSurface(full, 0, 0);
                cr.paint();
                cr.$dispose();
                entry = {surface, width: w / density, height: h / density};
            }
            this._sized.set(key, entry);
        }
        return this._sized.get(key);
    }
}

function drawSprite(cr, sprite, density, x, y, scale, alpha) {
    if (!sprite || alpha <= 0.004)
        return;
    cr.save();
    cr.translate(x, y);
    cr.scale(scale / density, scale / density);
    cr.setSourceSurface(sprite.surface, 0, 0);
    cr.paintWithAlpha(alpha);
    cr.restore();
}

function halo(cr, x, y, rx, ry, inner, outer, alpha) {
    if (alpha <= 0.004)
        return;
    const [r, g, b] = rgb(inner);
    const [r2, g2, b2] = rgb(outer);
    cr.save();
    cr.translate(x, y);
    cr.scale(rx, ry);
    const glow = new Cairo.RadialGradient(0, 0, 0, 0, 0, 1);
    glow.addColorStopRGBA(0, r, g, b, alpha);
    glow.addColorStopRGBA(0.45, r2, g2, b2, alpha * 0.4);
    glow.addColorStopRGBA(1, r2, g2, b2, 0);
    cr.setSource(glow);
    cr.arc(0, 0, 1, 0, 2 * Math.PI);
    cr.fill();
    cr.restore();
}

// A piece of the ellipse, stroked with the same width all along.
function ringArc(cr, ring, from, to, width) {
    cr.save();
    cr.translate(ring.x, ring.y);
    cr.rotate(ring.tilt);
    cr.scale(ring.rx, ring.ry);
    cr.newSubPath();
    cr.arc(0, 0, 1, from, to);
    cr.restore();
    cr.setLineWidth(width);
    cr.stroke();
}

function onRing(ring, a) {
    const x = ring.rx * Math.cos(a);
    const y = ring.ry * Math.sin(a);
    return [
        ring.x + x * Math.cos(ring.tilt) - y * Math.sin(ring.tilt),
        ring.y + x * Math.sin(ring.tilt) + y * Math.cos(ring.tilt),
    ];
}

// One half of the orbit: the far one goes behind her, the near one in
// front. The planets run on the line itself.
function drawOrbit(cr, ring, look, state, near, alpha) {
    const [r, g, b] = rgb(look.orbit);
    const from = near ? 0 : Math.PI;
    const width = lerp(2.6, 1.9, state.openness);
    cr.setSourceRGBA(r, g, b, (near ? 0.95 : 0.55) * alpha);
    ringArc(cr, ring, from, from + Math.PI, width);

    // Free hands: cyan beads that run along the orbit.
    if (state.hands) {
        const [hr, hg, hb] = rgb(HANDS);
        cr.setSourceRGBA(hr, hg, hb, (near ? 1 : 0.6) * alpha);
        for (let i = 0; i < 10; i++) {
            const a = (state.spin * 0.6 + i / 10) * 2 * Math.PI;
            const turn = ((a % (2 * Math.PI)) + 2 * Math.PI) % (2 * Math.PI);
            if ((turn < Math.PI) === near)
                ringArc(cr, ring, turn, turn + 0.13, width);
        }
    }

    const size = lerp(6.4, 4.6, state.openness);
    const [pr, pg, pb] = rgb(look.planet);
    for (const offset of [0, 0.5]) {
        const a = (((state.spin + offset) % 1) + 1) % 1 * 2 * Math.PI;
        if (look.trail) {
            // At work the planets leave the magenta trail of the logo.
            for (let i = 1; i <= 9; i++) {
                const t = a - i * 0.12;
                const turn = ((t % (2 * Math.PI)) + 2 * Math.PI) % (2 * Math.PI);
                if ((turn < Math.PI) !== near)
                    continue;
                cr.setSourceRGBA(pr, pg, pb, (1 - i / 10) * 0.9 * alpha);
                ringArc(cr, ring, turn, turn + 0.125, width + 2.4 * (1 - i / 10));
            }
        }
        if ((a < Math.PI) !== near)
            continue;
        const [x, y] = onRing(ring, a);
        const ball = new Cairo.RadialGradient(
            x - size * 0.35, y - size * 0.4, size * 0.1, x, y, size);
        ball.addColorStopRGBA(0, 1, 0.93, 0.88, alpha);
        ball.addColorStopRGBA(0.4, pr, pg, pb, alpha);
        ball.addColorStopRGBA(1, pr * 0.72, pg * 0.6, pb * 0.72, alpha);
        cr.setSource(ball);
        cr.arc(x, y, size, 0, 2 * Math.PI);
        cr.fill();
    }
}

function roundedRect(cr, x, y, w, h, r) {
    cr.newSubPath();
    cr.arc(x + w - r, y + r, r, -Math.PI / 2, 0);
    cr.arc(x + w - r, y + h - r, r, 0, Math.PI / 2);
    cr.arc(x + r, y + h - r, r, Math.PI / 2, Math.PI);
    cr.arc(x + r, y + r, r, Math.PI, 1.5 * Math.PI);
    cr.closePath();
}

// The mark of the state: a small pill beside the head, always in the same
// place, with a sign that reads without its colour.
function drawMark(cr, name, state, alpha) {
    const look = moodOf(name);
    if (!look.mark || alpha <= 0.004)
        return;
    const accent = rgb(accentOf(name));
    const solid = ['question', 'bang', 'tick'].includes(look.mark);
    const wide = ['dots', 'voice', 'ear'].includes(look.mark);
    if (look.mark === 'count' && !(state.agents > 0))
        return;
    const h = 24;
    const w = wide ? 34 : h;
    const x = HEAD.x + lerp(46, 48, state.openness) - h / 2;
    const y = HEAD.y - lerp(52, 50, state.openness) - h / 2 + 6;

    cr.save();
    roundedRect(cr, x, y, w, h, h / 2);
    if (solid)
        cr.setSourceRGBA(...accent, alpha);
    else
        cr.setSourceRGBA(...rgb(NIGHT), 0.92 * alpha);
    cr.fillPreserve();
    cr.setLineWidth(1.6);
    if (solid)
        cr.setSourceRGBA(1, 1, 1, 0.85 * alpha);
    else
        cr.setSourceRGBA(...accent, alpha);
    cr.stroke();

    const cx = x + w / 2;
    const cy = y + h / 2;
    cr.setLineCap(Cairo.LineCap.ROUND);
    cr.setLineJoin(Cairo.LineJoin.ROUND);
    if (solid)
        cr.setSourceRGBA(...rgb(NIGHT), alpha);
    else
        cr.setSourceRGBA(1, 1, 1, 0.95 * alpha);
    switch (look.mark) {
    case 'tick':
        cr.setLineWidth(2.8);
        cr.moveTo(cx - 5, cy + 0.5);
        cr.lineTo(cx - 1.5, cy + 4);
        cr.lineTo(cx + 5.5, cy - 4);
        cr.stroke();
        break;
    case 'bang':
        cr.setLineWidth(3);
        cr.moveTo(cx, cy - 6);
        cr.lineTo(cx, cy + 1);
        cr.stroke();
        cr.arc(cx, cy + 6, 1.9, 0, 2 * Math.PI);
        cr.fill();
        break;
    case 'question':
        cr.setLineWidth(2.7);
        cr.arc(cx, cy - 2.6, 3.9, Math.PI * 1.02, Math.PI * 2.30);
        cr.curveTo(cx + 1, cy + 1.3, cx, cy + 1.2, cx, cy + 2.8);
        cr.stroke();
        cr.arc(cx, cy + 7, 1.8, 0, 2 * Math.PI);
        cr.fill();
        break;
    case 'count': {
        const label = state.agents > 9 ? '9+' : `${state.agents}`;
        cr.selectFontFace('Sans', Cairo.FontSlant.NORMAL, Cairo.FontWeight.BOLD);
        cr.setFontSize(label.length > 1 ? 11 : 14);
        const box = cr.textExtents(label);
        cr.moveTo(cx - box.width / 2 - box.xBearing,
            cy - box.height / 2 - box.yBearing);
        cr.showText(label);
        break;
    }
    case 'dots':
        for (let i = 0; i < 3; i++) {
            const up = Math.max(0, Math.sin(state.phase * 5 - i * 0.9));
            cr.arc(cx + (i - 1) * 7.5, cy - 2.6 * up, 2.3 + 0.5 * up,
                0, 2 * Math.PI);
            cr.fill();
        }
        break;
    case 'ear':
    case 'voice':
        // Bars: what it hears follows the voice, what it says moves by itself.
        cr.setLineWidth(2.8);
        for (let i = 0; i < 5; i++) {
            const wave = 0.5 + 0.5 * Math.sin(state.phase * 9 + i * 1.7);
            const force = look.mark === 'voice'
                ? 0.35 + 0.65 * wave
                : 0.12 + state.level * (0.55 + 0.45 * wave);
            const half = 1 + 6 * clamp01(force);
            cr.moveTo(cx + (i - 2) * 5, cy - half);
            cr.lineTo(cx + (i - 2) * 5, cy + half);
            cr.stroke();
        }
        break;
    }
    cr.restore();
}

// The state drawn: {mood, before, mix, openness, wake, phase, spin, level,
// agents, hands, hover}. [before] fades into [mood] as [mix] goes 0 → 1;
// [openness] 0 is the brain alone, 1 is she; [wake] 0 → 1 when it appears.
export function paintCore(cr, state, sprites, density = 1) {
    const look = moodOf(state.mood);
    const old = moodOf(state.before);
    const o = state.openness;
    const mix = state.mix;
    const wake = 0.25 + 0.75 * state.wake;
    const breath = Math.sin(state.phase * 1.05);
    const pulse = 0.5 + 0.5 * Math.sin(state.phase * (look.pulse ? 6 : 2.1));
    const hear = state.mood === 'listening' ? state.level : 0;

    // The halo: around the brain, or as tall as she is.
    const centreY = lerp(HEAD.y, FIGURE_TOP + FIGURE_HEIGHT * 0.46, o);
    const rx = lerp(72, FIGURE_HEIGHT * 0.36, o) * (1 + 0.16 * hear);
    const ry = lerp(66, FIGURE_HEIGHT * 0.52, o) * (1 + 0.16 * hear);
    const strength = look.glow + (look.pulse ? 0.22 : 0.08) * pulse +
        0.25 * hear + (state.hover ? 0.12 : 0);
    if (mix < 1)
        halo(cr, HEAD.x, centreY, rx, ry, old.halo, old.rim,
            old.glow * (1 - mix) * wake);
    halo(cr, HEAD.x, centreY, rx, ry, look.halo, look.rim,
        strength * mix * wake);

    // Listening: rings leave the head, wider with the voice.
    if (state.mood === 'listening') {
        const [r, g, b] = rgb(ORBIT);
        const start = lerp(46, 30, o);
        for (let i = 0; i < 3; i++) {
            const t = (state.phase * 0.55 + i / 3) % 1;
            cr.setSourceRGBA(r, g, b, (1 - t) * 0.7 * mix * wake);
            cr.setLineWidth(1.8);
            cr.arc(HEAD.x, HEAD.y - 4 * o, start + t * (18 + 22 * state.level),
                0, 2 * Math.PI);
            cr.stroke();
        }
    }

    const ring = {};
    const down = smooth(0.1, 0.95, o);
    for (const k of ['x', 'y', 'rx', 'ry', 'tilt'])
        ring[k] = lerp(RING[k], WAIST_RING[k], down);
    const floating = breath * lerp(1.2, 3, o);
    ring.y += floating;
    drawOrbit(cr, ring, look, state, false, wake);

    // The brain: whole when closed, it shrinks into her hair.
    const brainAlpha = 1 - smooth(0.3, 0.75, o);
    const brainScale = lerp(1, 0.55, smooth(0, 0.8, o)) *
        (1 + 0.018 * breath + (state.hover ? 0.05 : 0));
    drawSprite(cr, sprites.get('brain', LOGO, density), density,
        HEAD.x - LOGO / 2 * brainScale,
        HEAD.y + floating - LOGO / 2 * brainScale,
        brainScale, brainAlpha * wake);

    // She: she grows out of that point, her pose fades into the next.
    const herAlpha = smooth(0.25, 0.8, o) * wake;
    if (herAlpha > 0.004) {
        const grow = lerp(0.45, 1, smooth(0.15, 1, o)) * (1 + 0.006 * breath);
        const x = HEAD.x - FIGURE_WIDTH / 2 * grow;
        const y = lerp(HEAD.y, FIGURE_TOP, grow) + floating;
        const same = old.pose === look.pose;
        if (!same && mix < 1)
            drawSprite(cr, sprites.get(old.pose, FIGURE_WIDTH, density),
                density, x, y, grow, herAlpha * (1 - smooth(0.4, 1, mix)));
        drawSprite(cr, sprites.get(look.pose, FIGURE_WIDTH, density),
            density, x, y, grow, herAlpha * (same ? 1 : smooth(0, 0.6, mix)));
        // Speaking, a soft glint over her eyes.
        if (state.mood === 'speaking') {
            halo(cr, FACE.x, FACE.y + floating, 13, 9, '#ffffff', '#ffffff',
                (0.2 + 0.16 * pulse) * herAlpha * mix);
        }
    }

    drawOrbit(cr, ring, look, state, true, wake);
    if (mix < 1)
        drawMark(cr, state.before, state, (1 - mix) * wake);
    drawMark(cr, state.mood, state, mix * wake);
    drawUnread(cr, state.unread ?? 0, brainAlpha * wake);
}

// Closed: how many notices are there to read, on the side her marks are not.
function drawUnread(cr, count, alpha) {
    if (count < 1 || alpha < 0.02)
        return;
    const words = count > 9 ? '9+' : `${count}`;
    const x = HEAD.x - 36;
    const y = HEAD.y - 34;
    cr.arc(x, y, 12, 0, 2 * Math.PI);
    cr.setSourceRGBA(...rgb('#c8461a'), alpha);
    cr.fillPreserve();
    cr.setLineWidth(1.5);
    cr.setSourceRGBA(1, 1, 1, 0.9 * alpha);
    cr.stroke();
    cr.selectFontFace('sans-serif', Cairo.FontSlant.NORMAL, Cairo.FontWeight.BOLD);
    cr.setFontSize(13);
    const box = cr.textExtents(words);
    cr.moveTo(x - box.width / 2 - box.xBearing, y - box.height / 2 - box.yBearing);
    cr.showText(words);
}

// The signs of the bar's buttons, 16 × 16, in one stroke weight.
export function paintGlyph(cr, name, colour) {
    cr.setSourceRGBA(...colour);
    cr.setLineWidth(1.6);
    cr.setLineCap(Cairo.LineCap.ROUND);
    cr.setLineJoin(Cairo.LineJoin.ROUND);
    switch (name) {
    case 'talk':
        roundedRect(cr, 5.6, 1.4, 4.8, 8.2, 2.4);
        cr.stroke();
        cr.arc(8, 7.4, 4.8, 0, Math.PI);
        cr.stroke();
        cr.moveTo(8, 12.2);
        cr.lineTo(8, 14.6);
        cr.stroke();
        break;
    case 'chat':
        roundedRect(cr, 1.6, 2.4, 12.8, 9, 2.6);
        cr.stroke();
        cr.moveTo(5, 11.4);
        cr.lineTo(5, 14.4);
        cr.lineTo(8.4, 11.4);
        cr.stroke();
        break;
    case 'stop':
        roundedRect(cr, 3.4, 3.4, 9.2, 9.2, 2);
        cr.fill();
        break;
    case 'agents':
        for (const y of [3.6, 8, 12.4]) {
            cr.arc(2.8, y, 1.1, 0, 2 * Math.PI);
            cr.fill();
            cr.moveTo(6.2, y);
            cr.lineTo(14, y);
            cr.stroke();
        }
        break;
    case 'send':
        cr.moveTo(8, 13.4);
        cr.lineTo(8, 2.8);
        cr.moveTo(3.6, 7.2);
        cr.lineTo(8, 2.8);
        cr.lineTo(12.4, 7.2);
        cr.stroke();
        break;
    case 'tick':
        cr.moveTo(2.8, 8.4);
        cr.lineTo(6.4, 12);
        cr.lineTo(13.2, 4.6);
        cr.stroke();
        break;
    case 'down':
        cr.moveTo(8, 2.4);
        cr.lineTo(8, 10);
        cr.moveTo(4.4, 6.6);
        cr.lineTo(8, 10.2);
        cr.lineTo(11.6, 6.6);
        cr.moveTo(3, 13.6);
        cr.lineTo(13, 13.6);
        cr.stroke();
        break;
    case 'warning':
        cr.moveTo(8, 2.2);
        cr.lineTo(14.4, 13.4);
        cr.lineTo(1.6, 13.4);
        cr.closePath();
        cr.moveTo(8, 6.4);
        cr.lineTo(8, 9.4);
        cr.moveTo(8, 11.5);
        cr.lineTo(8, 11.6);
        cr.stroke();
        break;
    // «Waits for you»: a question mark, as beside her head.
    case 'hand':
        cr.arc(8, 5.6, 3.2, Math.PI, Math.PI * 2.35);
        cr.curveTo(8.6, 9, 8, 9, 8, 10.6);
        cr.moveTo(8, 13.6);
        cr.lineTo(8, 13.7);
        cr.stroke();
        break;
    case 'list':
    case 'bell':
    case 'bellOff':
        cr.moveTo(3, 11.4);
        cr.curveTo(4.4, 10, 4.2, 8, 4.4, 6.4);
        cr.curveTo(4.8, 1.4, 11.2, 1.4, 11.6, 6.4);
        cr.curveTo(11.8, 8, 11.6, 10, 13, 11.4);
        cr.closePath();
        cr.moveTo(6.6, 14);
        cr.lineTo(9.4, 14);
        if (name === 'bellOff') {
            cr.moveTo(2, 2);
            cr.lineTo(14, 14);
        }
        cr.stroke();
        break;
    case 'close':
        cr.moveTo(3.4, 6);
        cr.lineTo(8, 10.4);
        cr.lineTo(12.6, 6);
        cr.stroke();
        break;
    }
}
