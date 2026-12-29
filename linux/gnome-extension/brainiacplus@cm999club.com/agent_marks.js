// The agent's pointer over the window of another program: rounded boxes on
// what it has just changed, an arrow that visits them one by one and a pill
// that says what it did (spec
// docs/superpowers/specs/2026-12-28-agents-in-other-programs-design.md).
//
// The app sends the places, read from the program itself, in the points of
// that window. The drawing is a child of the window's own actor: it moves
// with it, goes under whatever covers it, disappears with it, and takes no
// click. When the window has not the size the program said, nothing is
// drawn: a box in the wrong place would be a lie.

import Cairo from 'gi://cairo';
import GLib from 'gi://GLib';
import Pango from 'gi://Pango';
import PangoCairo from 'gi://PangoCairo';
import St from 'gi://St';

const VIOLET = [0.66, 0.33, 1];
const PINK = [0.96, 0.35, 0.86];
const WHITE = [1, 1, 1];
const BLACK = [0, 0, 0];
const NIGHT = [0.07, 0.04, 0.14];

// One stop of the pointer in seconds: the way there, then the press.
const TRAVEL = 0.55;
const STAY = 0.35;
const REST = 4;
const FADE = 0.4;
const MAX_STOPS = 8;
// Room for a title bar the shell draws around the window, in points.
const TITLE_BAR = 64;

const clamp = (x, a, b) => Math.min(Math.max(x, a), b);
const ease = t => 1 - (1 - clamp(t, 0, 1)) ** 3;
const middle = s => [s.x + s.width / 2, s.y + s.height / 2];

function rounded(cr, x, y, w, h, radius) {
    const r = Math.min(radius, w / 2, h / 2);
    cr.newSubPath();
    cr.arc(x + w - r, y + r, r, -Math.PI / 2, 0);
    cr.arc(x + w - r, y + h - r, r, 0, Math.PI / 2);
    cr.arc(x + r, y + h - r, r, Math.PI / 2, Math.PI);
    cr.arc(x + r, y + r, r, Math.PI, Math.PI * 1.5);
    cr.closePath();
}

function stroke(cr, color, alpha, width, keep = false) {
    cr.setSourceRGBA(...color, alpha);
    cr.setLineWidth(width);
    if (keep)
        cr.strokePreserve();
    else
        cr.stroke();
}

function layoutOf(cr, text, size, room) {
    const layout = PangoCairo.create_layout(cr);
    const font = Pango.FontDescription.from_string('Inter, Cantarell, Sans');
    font.set_weight(Pango.Weight.SEMIBOLD);
    font.set_absolute_size(size * Pango.SCALE);
    layout.set_font_description(font);
    layout.set_text(text, -1);
    layout.set_width(Math.max(40, room) * Pango.SCALE);
    layout.set_ellipsize(Pango.EllipsizeMode.END);
    layout.set_single_paragraph_mode(true);
    const [, box] = layout.get_pixel_extents();
    return {layout, width: box.width, height: box.height};
}

// A pill with its left top corner in x, y; `dot` adds the pink light.
function pill(cr, x, y, text, back, size, room, dot = false) {
    const lead = dot ? 16 : 0;
    const {layout, width, height} = layoutOf(cr, text, size, room);
    const w = width + 22 + lead;
    const h = height + 10;
    rounded(cr, x, y + 2, w, h, 11);
    stroke(cr, BLACK, 0.10, 8, true);
    stroke(cr, BLACK, 0.14, 4);
    rounded(cr, x, y, w, h, 10);
    cr.setSourceRGBA(...back, 0.95);
    cr.fillPreserve();
    stroke(cr, WHITE, 0.24, 1.2);
    if (dot) {
        cr.arc(x + 15, y + h / 2, 3.6, 0, Math.PI * 2);
        cr.setSourceRGBA(...PINK, 1);
        cr.fill();
    }
    cr.setSourceRGBA(1, 1, 1, 1);
    cr.moveTo(x + 11 + lead, y + 5);
    PangoCairo.show_layout(cr, layout);
    return {width: w, height: h};
}

// A mouse arrow with soft corners, its tip in x, y.
function arrow(cr, x, y, scale) {
    cr.save();
    cr.translate(x, y);
    cr.scale(scale, scale);
    cr.setLineJoin(Cairo.LineJoin.ROUND);
    const shape = () => {
        cr.moveTo(1.5, 1.5);
        cr.lineTo(6, 20.4);
        cr.lineTo(10, 12.6);
        cr.lineTo(18.6, 10);
        cr.closePath();
    };
    for (const [width, alpha] of [[11, 0.07], [8, 0.10], [6, 0.12]]) {
        cr.translate(0, 1);
        shape();
        stroke(cr, BLACK, alpha, width);
    }
    cr.translate(0, -3);
    shape();
    stroke(cr, WHITE, 1, 6.4);
    shape();
    cr.setSourceRGBA(...VIOLET, 1);
    cr.fillPreserve();
    // The same colour as its body, to round the corners.
    stroke(cr, VIOLET, 1, 2.4);
    cr.restore();
}

function paint(cr, width, height, marks, t) {
    const {stops, label} = marks;
    const step = TRAVEL + STAY;
    const last = stops.length - 1;
    const at = clamp(Math.floor(t / step), 0, last);
    stops.forEach((s, i) => {
        const shown = ease((t - i * step - TRAVEL * 0.7) / 0.25);
        if (shown <= 0)
            return;
        const here = i === at;
        const pad = 5;
        rounded(cr, s.x - pad, s.y - pad,
            s.width + pad * 2, s.height + pad * 2, 12);
        if (here) {
            cr.setSourceRGBA(...VIOLET, 0.10 * shown);
            cr.fillPreserve();
            stroke(cr, VIOLET, 0.18 * shown, 9, true);
        }
        stroke(cr, VIOLET, (here ? 1 : 0.6) * shown, 2.4);
        if (s.name && shown > 0.5) {
            const above = s.y - pad - 31;
            pill(cr, Math.max(4, s.x - pad), above < 4 ? s.y + 4 : above,
                s.name, VIOLET, 12, 220);
        }
    });

    const goal = middle(stops[at]);
    const from = at > 0 ? middle(stops[at - 1]) : [width / 2, height - 90];
    const k = ease((t - at * step) / TRAVEL);
    const x = from[0] + (goal[0] - from[0]) * k;
    const y = from[1] + (goal[1] - from[1]) * k;
    const after = t - at * step - TRAVEL;
    if (after > 0 && after < 0.6) {
        cr.newSubPath();
        cr.arc(goal[0], goal[1], 8 + 34 * ease(after / 0.6), 0, Math.PI * 2);
        stroke(cr, PINK, 1 - after / 0.6, 3);
    }
    const press = Math.sin(clamp(after / STAY, 0, 1) * Math.PI);
    arrow(cr, x, y, 1.25 * (1 - 0.12 * press));
    pill(cr, clamp(x + 22, 4, width - 120), clamp(y + 24, 4, height - 34),
        'BrainiacPlus', VIOLET, 12, 120);

    if (label) {
        const room = Math.min(560, width - 80);
        const w = layoutOf(cr, label, 13, room).width + 38;
        pill(cr, (width - w) / 2, height - 48, label, NIGHT, 13, room, true);
    }
}

// Where the window's own points are on its actor, or null when its size is
// not the one the program said.
function mapping(window, [width, height]) {
    const frame = window.get_frame_rect();
    const buffer = window.get_buffer_rect();
    const scale = frame.width / width;
    const bar = frame.height - height * scale;
    if (!(scale >= 0.5 && scale <= 4) || bar < -2 || bar > TITLE_BAR * scale)
        return null;
    return {
        x: frame.x - buffer.x,
        y: frame.y - buffer.y + Math.max(0, bar),
        scale,
    };
}

function readStops(list) {
    return (Array.isArray(list) ? list : []).slice(0, MAX_STOPS)
        .map(s => ({
            x: Number(s?.x), y: Number(s?.y),
            width: Number(s?.width), height: Number(s?.height),
            name: `${s?.name ?? ''}`.slice(0, 40),
        }))
        .filter(s => [s.x, s.y, s.width, s.height].every(Number.isFinite));
}

export class AgentMarks {
    // The answer of the hands' op «mark».
    show(req) {
        const classes = (Array.isArray(req.classes) ? req.classes : [])
            .map(c => `${c}`.toLowerCase());
        const size = [Number(req.window?.[0]), Number(req.window?.[1])];
        const stops = readStops(req.stops);
        if (stops.length === 0 || !size.every(n => n > 0))
            return {error: 'Nothing to show.'};
        const found = global.get_window_actors()
            .filter(a => a.meta_window && !a.meta_window.minimized &&
                [a.meta_window.get_wm_class(),
                    a.meta_window.get_wm_class_instance(),
                    a.meta_window.get_gtk_application_id()]
                    .some(c => c && classes.includes(c.toLowerCase())))
            .sort((a, b) => b.meta_window.get_user_time() -
                a.meta_window.get_user_time())
            .map(actor => ({actor, map: mapping(actor.meta_window, size)}))
            .find(w => w.map);
        if (!found)
            return {error: 'No open window of that size.'};
        this.hide();
        this._draw(found, size, {
            stops, label: `${req.label ?? ''}`.slice(0, 160),
        });
        return {ok: true};
    }

    _draw({actor, map}, [width, height], marks) {
        const {scale} = map;
        const area = new St.DrawingArea({
            reactive: false,
            x: map.x, y: map.y,
            width: width * scale, height: height * scale,
        });
        const still = !St.Settings.get().enable_animations;
        const visits = marks.stops.length * (TRAVEL + STAY);
        const began = GLib.get_monotonic_time();
        const now = () => {
            const t = (GLib.get_monotonic_time() - began) / 1e6;
            return still ? visits + t : t;
        };
        area.connect('repaint', () => {
            const cr = area.get_context();
            cr.scale(scale, scale);
            paint(cr, width, height, marks, now());
            cr.$dispose();
        });
        this._area = area;
        this._window = actor.meta_window;
        // Another size, another place for everything.
        this._sizeId = this._window.connect('size-changed', () => this.hide());
        area.connect('destroy', () => this._forget(area));
        actor.add_child(area);
        this._timer = GLib.timeout_add(GLib.PRIORITY_DEFAULT, 25, () => {
            const t = now();
            if (t > visits + REST + FADE) {
                this._timer = 0;
                this.hide();
                return GLib.SOURCE_REMOVE;
            }
            if (t > visits + REST)
                area.opacity = 255 * (1 - (t - visits - REST) / FADE);
            else if (t < visits + 0.7)
                area.queue_repaint();
            return GLib.SOURCE_CONTINUE;
        });
    }

    // The window took the drawing with it, or hide() did.
    _forget(area) {
        if (this._area !== area)
            return;
        if (this._timer)
            GLib.source_remove(this._timer);
        this._timer = 0;
        if (this._sizeId)
            this._window.disconnect(this._sizeId);
        this._sizeId = 0;
        this._window = null;
        this._area = null;
    }

    hide() {
        this._area?.destroy();
    }
}
