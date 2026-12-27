// The Core of BrainiacPlus on the screen, outside the app's window (spec
// docs/superpowers/specs/2026-12-16-core-companion-design.md, look and
// states: 2026-12-26-core-screen-look-design.md).
//
// It stays above every window and on every workspace: on Wayland only the
// shell can keep something there. Closed it is the brain of the logo; a
// click opens it and she stands there, with the name of what she is doing
// and her buttons. A click on her talks to her, the right button opens the
// menu, a drag moves her; Super+Esc stops everything. When she is spoken to
// or speaks she opens by herself, and closes again when the words are gone.
//
// There is one of her at a time: while the app's window can be seen she is
// in there, and this one fades away (core_sight.js). It goes on reading the
// app, so when it comes back it is already in the right state.
//
// Like the rest of the extension it draws and nothing else: the mood, its
// name, how loud the voice is, the words in the bubble and in the menu
// arrive from the app (lib/features/companion/companion_frame.dart) as the
// state of the `core-state` action of its GtkApplication. What the person
// asks for goes back through `panel-action`. How each state is painted is
// in core_paint.js.

import Clutter from 'gi://Clutter';
import Gio from 'gi://Gio';
import GLib from 'gi://GLib';
import Meta from 'gi://Meta';
import Shell from 'gi://Shell';
import St from 'gi://St';

import * as Main from 'resource:///org/gnome/shell/ui/main.js';
import * as PopupMenu from 'resource:///org/gnome/shell/ui/popupMenu.js';

import {
    CANVAS, HEAD, Sprites, accentOf, moodOf, paintCore, paintGlyph,
} from './core_paint.js';
import {AppSight} from './core_sight.js';

const APP_NAME = 'com.cm999club.brainiac_plus';
const APP_PATH = '/com/cm999club/brainiac_plus';
const CORE_ACTION = 'core-state';
const ACTION_ACTION = 'panel-action';
const SHOW_ACTION = 'panel-show';

// The version of the frame this file knows how to draw.
const CORE_VERSION = 1;

// The closed Core: the square that answers the pointer, centred on HEAD.
const SIZE = 112;
// The open one: the strip around her that does. The rest of the canvas is
// only light, and a click there goes to the window below.
const BODY = {x: 74, y: 40, width: 112, height: 262};
// The bar is as wide as its words, within these.
const BAR_MIN = 200;
const BAR_MAX = 320;
const BUBBLE_WIDTH = 300;
const EDGE = 8;
const STOP_KEY = '<Super>Escape';

// Below this a press that moved is still a click.
const DRAG_SLOP = 5;

const OPENING_S = 0.45;
const FADE_S = 0.4;
const WAKING_S = 1.2;
// Between her place in the app and the one on the screen.
const SWAP_S = 0.35;
// Opened by a voice, she closes this long after the bubble is gone.
const LINGER_MS = 4000;

// Moods in which there is something for «stop» to stop.
const STOPPABLE = ['listening', 'thinking', 'speaking'];

const text = value => (typeof value === 'string' ? value : '');

const monitorAt = (x, y) => Main.layoutManager.monitors.find(m =>
    x >= m.x && y >= m.y && x < m.x + m.width && y < m.y + m.height);

function configFile() {
    return Gio.File.new_for_path(GLib.build_filenamev([
        GLib.get_user_config_dir(), 'brainiacplus', 'core.json']));
}

export class CoreCompanion {
    constructor(onStop, dir) {
        this._onStop = onStop;
        this._sprites = new Sprites(dir);
        this._frame = null;
        this._group = null;
        this._groupIds = [];
        this._tick = 0;
        this._linger = 0;
        this._press = null;
        this._look = {
            mood: 'idle', before: 'idle', mix: 1, openness: 0, wake: 0,
            phase: 0, spin: 0, level: 0, agents: 0, hands: false, hover: false,
        };
        this._level = 0;
        // 0 while she is in the app's window, 1 out here.
        this._presence = 0;
        this._caption = '';

        // The canvas holds the light and never answers the pointer.
        this._actor = new St.Widget({
            reactive: false,
            width: CANVAS.width,
            height: CANVAS.height,
            visible: false,
        });
        this._canvas = new St.DrawingArea({
            width: CANVAS.width, height: CANVAS.height,
        });
        this._canvas.connect('repaint', area => this._paint(area));
        this._actor.add_child(this._canvas);
        // A plain widget, not a button: its press may become a drag, and the
        // button's own gesture would compete for it.
        this._body = new St.Widget({
            reactive: true,
            can_focus: true,
            track_hover: true,
            style_class: 'bp-core-body',
        });
        this._actor.add_child(this._body);
        this._bar = this._buildBar();

        this._bubble = new St.Label({
            style_class: 'bp-core-bubble',
            visible: false,
        });
        this._bubble.clutter_text.line_wrap = true;
        this._bubble.clutter_text.ellipsize = 0;
        this._bubble.set_width(BUBBLE_WIDTH);

        // Straight into the shell's group: only the body, the bar and the
        // bubble are chrome, so the rest of the canvas lets clicks through.
        // `affectsInputRegion` said the same, but GNOME 50 refuses it.
        Main.uiGroup.add_child(this._actor);
        Main.layoutManager.trackChrome(this._body);
        Main.layoutManager.addTopChrome(this._bar);
        Main.layoutManager.addTopChrome(this._bubble);

        this._body.connect('button-press-event', (_a, event) =>
            this._pressed(event));
        this._body.connect('motion-event', (_a, event) => this._moved(event));
        this._body.connect('button-release-event', (_a, event) =>
            this._released(event));
        this._body.connect('key-press-event', (_a, event) => {
            const key = event.get_key_symbol();
            if (key !== Clutter.KEY_Return && key !== Clutter.KEY_KP_Enter &&
                key !== Clutter.KEY_space)
                return Clutter.EVENT_PROPAGATE;
            this._clicked();
            return Clutter.EVENT_STOP;
        });
        this._body.connect('notify::hover', () => {
            this._look.hover = this._body.hover;
            this._canvas.queue_repaint();
        });

        this._menu = new PopupMenu.PopupMenu(this._body, 0.5, St.Side.TOP);
        Main.uiGroup.add_child(this._menu.actor);
        this._menu.actor.hide();
        this._menuManager = new PopupMenu.PopupMenuManager(this._body);
        this._menuManager.addMenu(this._menu);

        const saved = this._load();
        // What the person chose, and whether a voice opened her for now.
        this._open = saved?.open === true;
        this._byVoice = false;
        this._look.openness = this._open ? 1 : 0;
        this._place(saved);
        this._grabStopKey();

        this._sight = new AppSight(APP_NAME, () => this._swap());
        this._watchId = Gio.bus_watch_name(
            Gio.BusType.SESSION, APP_NAME, Gio.BusNameWatcherFlags.NONE,
            connection => this._attach(connection),
            () => this._detach());
    }

    // The glass under her feet: the state in words, then the buttons.
    _buildBar() {
        const bar = new St.BoxLayout({
            style_class: 'bp-core-bar',
            visible: false,
            reactive: true,
        });
        this._dot = new St.Widget({
            style_class: 'bp-dot',
            y_align: Clutter.ActorAlign.CENTER,
        });
        this._state = new St.Label({
            style_class: 'bp-core-state',
            x_expand: true,
            y_align: Clutter.ActorAlign.CENTER,
        });
        bar.add_child(this._dot);
        bar.add_child(this._state);
        this._buttons = {};
        for (const [id, run] of [
            ['talk', () => this._send('coreTalk')],
            ['stop', () => this._stop()],
            ['agents', () => this._show()],
            ['chat', () => this._send('coreOpenChat')],
            ['close', () => this._setOpen(false)],
        ]) {
            const button = new St.Button({
                style_class: 'bp-core-button',
                can_focus: true,
                track_hover: true,
                y_align: Clutter.ActorAlign.CENTER,
            });
            const glyph = new St.DrawingArea({width: 16, height: 16});
            glyph.connect('repaint', area => {
                const cr = area.get_context();
                paintGlyph(cr, id, [0.957, 0.949, 0.984, 0.92]);
                cr.$dispose();
            });
            button.set_child(glyph);
            button.connect('clicked', run);
            bar.add_child(button);
            this._buttons[id] = button;
        }
        return bar;
    }

    // ── the app ──────────────────────────────────────────────────────────

    _attach(connection) {
        this._detach();
        this._group = Gio.DBusActionGroup.get(connection, APP_NAME, APP_PATH);
        const read = (_g, name) => {
            if (name === CORE_ACTION)
                this._read();
        };
        this._groupIds = [
            this._group.connect('action-added', read),
            this._group.connect('action-state-changed', read),
            this._group.connect('action-removed', (_g, name) => {
                if (name === CORE_ACTION)
                    this._setFrame(null);
            }),
        ];
        this._group.list_actions();
        this._read();
    }

    _detach() {
        if (this._group) {
            for (const id of this._groupIds)
                this._group.disconnect(id);
        }
        this._group = null;
        this._groupIds = [];
        this._setFrame(null);
    }

    _read() {
        let frame = null;
        try {
            const state = this._group?.get_action_state(CORE_ACTION);
            const json = state?.is_of_type(GLib.VariantType.new('s'))
                ? state.get_string()[0] : '';
            if (json.length > 0) {
                const parsed = JSON.parse(json);
                if (parsed && typeof parsed === 'object' &&
                    parsed.v === CORE_VERSION && parsed.on === true)
                    frame = parsed;
            }
        } catch (_e) {
            frame = null;
        }
        this._setFrame(frame);
    }

    _send(name, args = {}) {
        if (!this._group)
            return;
        this._group.activate_action(ACTION_ACTION,
            GLib.Variant.new_string(JSON.stringify({name, ...args})));
    }

    _stop() {
        this._onStop();
        this._send('coreStop');
    }

    // Where the answer she waits for, or the work she tells of, is.
    _show() {
        const route = text(this._frame?.route);
        if (route.length === 0)
            return;
        this._send('openRoute', {route});
        this._group?.activate_action(SHOW_ACTION, null);
    }

    // ── what it shows ────────────────────────────────────────────────────

    _setFrame(frame) {
        const appearing = this._frame === null && frame !== null;
        this._frame = frame;
        if (frame === null) {
            this._actor.visible = false;
            this._bar.visible = false;
            this._bubble.visible = false;
            this._menu.close();
            this._byVoice = false;
            this._presence = 0;
            this._stopLinger();
            this._stopTick();
            return;
        }
        const look = this._look;
        if (appearing) {
            // The window may have come with the frame: no flash of a second
            // Core before the first look.
            this._sight?.look();
            look.wake = 0;
            this._last = 0;
        }
        const level = Number(frame.level);
        this._level = Number.isFinite(level) ? Math.min(1, Math.max(0, level)) : 0;
        look.agents = Number.isInteger(frame.agents) ? frame.agents : 0;
        look.hands = frame.hands === true;
        const mood = text(frame.mood);
        if (mood !== look.mood) {
            look.before = look.mood;
            look.mood = mood;
            look.mix = 0;
        }

        const caption = text(frame.caption);
        if (caption.length > 0) {
            this._stopLinger();
            // Only new words open her: closed while she speaks, she stays so.
            if (!this._isOpen() && caption !== this._caption)
                this._byVoice = true;
        } else if (this._byVoice && !this._linger) {
            this._linger = GLib.timeout_add(
                GLib.PRIORITY_DEFAULT, LINGER_MS, () => {
                    this._linger = 0;
                    this._byVoice = false;
                    this._buildMenu(this._frame?.menu);
                    this._startTick();
                    return GLib.SOURCE_REMOVE;
                });
        }
        this._caption = caption;
        this._bubble.text = caption;
        this._bubble.style = frame.from === 'you'
            ? 'border-color: rgba(255,255,255,0.35);'
            : `border-color: ${accentOf(mood)};`;
        this._fillBar(frame, mood);
        this._buildMenu(frame.menu);
        this._layout();
        this._startTick();
    }

    _fillBar(frame, mood) {
        const words = frame.menu && typeof frame.menu === 'object' ? frame.menu : {};
        const label = text(frame.label);
        this._state.text = label;
        this._dot.style = `background-color: ${accentOf(mood)};`;
        this._body.accessible_name = label;
        const stoppable = STOPPABLE.includes(mood);
        const shown = {
            talk: !stoppable,
            stop: stoppable,
            agents: text(frame.route).length > 0,
            chat: text(frame.route).length === 0,
            close: true,
        };
        for (const [id, button] of Object.entries(this._buttons)) {
            button.visible = shown[id];
            button.accessible_name = text(words[id]);
        }
    }

    _buildMenu(menu) {
        const labels = menu && typeof menu === 'object' ? menu : {};
        const key = JSON.stringify([labels, this._isOpen()]);
        if (key === this._menuKey)
            return;
        this._menuKey = key;
        this._menu.removeAll();
        for (const [id, run] of [
            ['talk', () => this._send('coreTalk')],
            ['chat', () => this._send('coreOpenChat')],
            [this._isOpen() ? 'close' : 'open',
                () => this._setOpen(!this._isOpen())],
            ['stop', () => this._stop()],
        ]) {
            const label = text(labels[id]);
            if (label.length > 0)
                this._menu.addAction(label, run);
        }
    }

    // ── here or in the app ───────────────────────────────────────────────

    _isHere() {
        return this._frame !== null && !this._sight?.seen;
    }

    _swap() {
        if (!this._frame)
            return;
        if (!this._isHere()) {
            this._menu.close();
            // A drag ends where it got to.
            this._press = null;
            this._grab?.dismiss();
            this._grab = null;
        }
        this._layout();
        this._startTick();
    }

    // ── open and closed ──────────────────────────────────────────────────

    _isOpen() {
        return this._open || this._byVoice;
    }

    // The person's choice: it is remembered, and it ends a voice's.
    _setOpen(open) {
        this._open = open;
        this._byVoice = false;
        this._stopLinger();
        this._save();
        this._buildMenu(this._frame?.menu);
        this._startTick();
    }

    _stopLinger() {
        if (this._linger)
            GLib.source_remove(this._linger);
        this._linger = 0;
    }

    // ── time ─────────────────────────────────────────────────────────────

    // A quiet Core moves slowly; one that listens, talks or opens moves at
    // the speed of a hand. Nothing runs while it is hidden, and with the
    // desktop's animations off it is drawn only when something changes.
    _startTick() {
        if (!this._frame)
            return;
        if (!St.Settings.get().enable_animations) {
            this._stopTick();
            const look = this._look;
            look.openness = this._isOpen() ? 1 : 0;
            look.mix = 1;
            look.wake = 1;
            look.level = this._level;
            this._presence = this._isHere() ? 1 : 0;
            this._layout();
            this._canvas.queue_repaint();
            return;
        }
        // Away in the app: nothing to draw, and it is ready for the return.
        if (!this._isHere() && this._presence === 0) {
            this._stopTick();
            this._look.openness = this._isOpen() ? 1 : 0;
            this._look.mix = 1;
            this._layout();
            return;
        }
        const fps = this._settling() ? 60 : this._look.mood === 'idle' ? 15 : 30;
        if (this._tick && this._fps === fps)
            return;
        this._stopTick();
        this._fps = fps;
        this._tick = GLib.timeout_add(GLib.PRIORITY_DEFAULT, 1000 / fps, () => {
            const settling = this._settling();
            this._advance();
            if (settling)
                this._layout();
            this._canvas.queue_repaint();
            if (this._settling() === settling)
                return GLib.SOURCE_CONTINUE;
            // Another pace from here: this timer ends and a new one starts.
            this._tick = 0;
            this._startTick();
            return GLib.SOURCE_REMOVE;
        });
    }

    _stopTick() {
        if (this._tick)
            GLib.source_remove(this._tick);
        this._tick = 0;
        this._last = 0;
    }

    _settling() {
        const target = this._isOpen() ? 1 : 0;
        return this._look.openness !== target || this._look.mix < 1 ||
            this._presence !== (this._isHere() ? 1 : 0);
    }

    _advance() {
        const now = GLib.get_monotonic_time();
        // A shell that was busy for a second does not make her jump.
        const dt = this._last ? Math.min(0.1, (now - this._last) / 1e6) : 1 / 60;
        this._last = now;
        const look = this._look;
        look.phase += dt;
        look.spin = (look.spin + dt * moodOf(look.mood).turns) % 1000;
        look.wake = Math.min(1, look.wake + dt / WAKING_S);
        look.mix = Math.min(1, look.mix + dt / FADE_S);
        this._presence = this._isHere()
            ? Math.min(1, this._presence + dt / SWAP_S)
            : Math.max(0, this._presence - dt / SWAP_S);
        const step = dt / OPENING_S;
        look.openness = this._isOpen()
            ? Math.min(1, look.openness + step)
            : Math.max(0, look.openness - step);
        // The rings follow the voice and fall back slowly.
        look.level += (this._level - look.level) * Math.min(1, dt * 10);
    }

    _paint(area) {
        const cr = area.get_context();
        const [w] = area.get_surface_size();
        const o = this._look.openness;
        const eased = o * o * (3 - 2 * o);
        cr.scale(w / CANVAS.width, w / CANVAS.width);
        paintCore(cr, {...this._look, openness: eased}, this._sprites,
            area.get_resource_scale() * w / CANVAS.width);
        cr.$dispose();
    }

    // ── where it is ──────────────────────────────────────────────────────

    _load() {
        try {
            const [ok, bytes] = configFile().load_contents(null);
            if (ok) {
                const saved = JSON.parse(new TextDecoder().decode(bytes));
                if (Number.isFinite(saved.x) && Number.isFinite(saved.y))
                    return saved;
            }
        } catch (_e) {
            // No file yet, or not ours: the default corner.
        }
        return null;
    }

    // The corner of the closed Core, as it always was in this file, and
    // whether the person keeps it open.
    _save() {
        try {
            const file = configFile();
            const dir = file.get_parent();
            if (!dir.query_exists(null))
                dir.make_directory_with_parents(null);
            const {x, y} = this._home;
            file.replace_contents(
                new TextEncoder().encode(
                    JSON.stringify({x, y, open: this._open})),
                null, false, Gio.FileCreateFlags.REPLACE_DESTINATION, null);
        } catch (_e) {
            // A Core that cannot remember its place still works.
        }
    }

    _place(saved) {
        const monitor = Main.layoutManager.primaryMonitor;
        if (!monitor) {
            this._home = {x: 0, y: 0};
            return;
        }
        let x = monitor.x + monitor.width - SIZE - 32;
        let y = monitor.y + monitor.height - SIZE - 72;
        // Never off every screen: a monitor unplugged leaves it in reach.
        if (saved && this._reachable(saved.x, saved.y))
            ({x, y} = saved);
        this._home = {x: Math.round(x), y: Math.round(y)};
        this._layout();
    }

    _monitor() {
        return monitorAt(this._home.x + SIZE / 2, this._home.y + SIZE / 2) ??
            Main.layoutManager.primaryMonitor;
    }

    // Everything follows the closed Core's place (`_home`). Open she is
    // taller: near an edge she steps inside, and goes back when she closes.
    _layout() {
        const index = this._monitor()?.index;
        if (index === undefined)
            return;
        // Open, she and her words keep off the top bar and the dock.
        const area = Main.layoutManager.getWorkAreaForMonitor(index);
        const o = this._look.openness;
        const ease = o * o * (3 - 2 * o);
        const closedX = this._home.x + SIZE / 2 - HEAD.x;
        const closedY = this._home.y + SIZE / 2 - HEAD.y;
        const here = this._frame !== null &&
            (this._presence > 0 || this._isHere());
        this._actor.visible = here;
        this._body.visible = here;
        this._actor.opacity = Math.round(255 * this._presence);
        this._bubble.visible = here && this._caption.length > 0;
        this._bubble.opacity = this._actor.opacity;
        // Shown before it is measured: hidden, its words have no style yet.
        this._bar.visible = here && ease > 0.5;
        this._bar.set_size(-1, -1);
        const [, natural] = this._bar.get_preferred_width(-1);
        const barWidth = Math.ceil(
            Math.max(BAR_MIN, Math.min(natural, BAR_MAX)));
        const [, barHeight] = this._bar.get_preferred_height(barWidth);
        const clamp = (v, from, to) => Math.max(from, Math.min(v, to));
        const side = Math.round((CANVAS.width - barWidth) / 2);
        const openX = clamp(closedX, area.x + EDGE - side,
            area.x + area.width - EDGE - CANVAS.width + side);
        const openY = clamp(closedY, area.y + EDGE,
            area.y + area.height - EDGE - CANVAS.height - barHeight);
        const x = Math.round(closedX + (openX - closedX) * ease);
        const y = Math.round(closedY + (openY - closedY) * ease);
        this._actor.set_position(x, y);

        const open = this._isOpen();
        const body = open ? BODY : {
            x: HEAD.x - SIZE / 2, y: HEAD.y - SIZE / 2,
            width: SIZE, height: SIZE,
        };
        this._body.set_position(body.x, body.y);
        this._body.set_size(body.width, body.height);

        this._bar.opacity = Math.round(
            255 * Math.max(0, ease * 2 - 1) * this._presence);
        this._bar.set_position(x + side, y + CANVAS.height);
        this._bar.set_size(barWidth, barHeight);
        this._placeBubble(area, x, y, ease);
    }

    // Above the head; without room there, below the brain or beside her.
    _placeBubble(area, x, y, ease) {
        const [, height] = this._bubble.get_preferred_height(BUBBLE_WIDTH);
        const right = area.x + area.width - BUBBLE_WIDTH - EDGE;
        const centre = x + HEAD.x;
        let bx = Math.max(area.x + EDGE,
            Math.min(centre - BUBBLE_WIDTH / 2, right));
        let by = y + HEAD.y - 66 - height;
        if (by < area.y + EDGE) {
            if (ease < 0.5) {
                by = y + HEAD.y + SIZE / 2 + 6;
            } else {
                bx = centre - 84 - BUBBLE_WIDTH;
                if (bx < area.x + EDGE)
                    bx = centre + 84;
                by = area.y + EDGE;
            }
        }
        this._bubble.set_position(Math.round(bx), Math.round(by));
    }

    // ── the person ───────────────────────────────────────────────────────

    _pressed(event) {
        const button = event.get_button();
        if (button === Clutter.BUTTON_SECONDARY) {
            this._menu.toggle();
            return Clutter.EVENT_STOP;
        }
        if (button !== Clutter.BUTTON_PRIMARY)
            return Clutter.EVENT_PROPAGATE;
        const [px, py] = event.get_coords();
        const {x, y} = this._home;
        this._press = {px, py, x, y, dragging: false};
        this._grab = global.stage.grab(this._body);
        return Clutter.EVENT_STOP;
    }

    _moved(event) {
        if (!this._press)
            return Clutter.EVENT_PROPAGATE;
        const [px, py] = event.get_coords();
        const dx = px - this._press.px;
        const dy = py - this._press.py;
        if (!this._press.dragging && Math.hypot(dx, dy) < DRAG_SLOP)
            return Clutter.EVENT_STOP;
        this._press.dragging = true;
        const x = Math.round(this._press.x + dx);
        const y = Math.round(this._press.y + dy);
        if (this._reachable(x, y)) {
            this._home = {x, y};
            this._layout();
        }
        return Clutter.EVENT_STOP;
    }

    _released(event) {
        if (!this._press || event.get_button() !== Clutter.BUTTON_PRIMARY)
            return Clutter.EVENT_PROPAGATE;
        const dragged = this._press.dragging;
        this._press = null;
        this._grab?.dismiss();
        this._grab = null;
        if (dragged)
            this._save();
        else
            this._clicked();
        return Clutter.EVENT_STOP;
    }

    // Its centre always stays on a screen, however far it is dragged.
    _reachable(x, y) {
        return monitorAt(x + SIZE / 2, y + SIZE / 2) !== undefined;
    }

    // Closed, a click opens it. Open, it talks to her; when she waits for
    // an answer or something broke, it goes where that is.
    _clicked() {
        const mood = this._look.mood;
        if (!this._isOpen())
            this._setOpen(true);
        else if ((mood === 'ask' || mood === 'failed') &&
            text(this._frame?.route).length > 0)
            this._show();
        else
            this._send('coreTalk');
    }

    // Super+Esc, everywhere: the hands let go at once and the app stops.
    _grabStopKey() {
        this._stopAction = global.display.grab_accelerator(
            STOP_KEY, Meta.KeyBindingFlags.NONE);
        if (this._stopAction === Meta.KeyBindingAction.NONE) {
            this._stopAction = 0;
            return;
        }
        Main.wm.allowKeybinding(
            Meta.external_binding_name_for_action(this._stopAction),
            Shell.ActionMode.ALL);
        this._acceleratorId = global.display.connect(
            'accelerator-activated', (_display, action) => {
                if (action !== this._stopAction)
                    return;
                this._onStop();
                this._send('coreStop');
            });
    }

    destroy() {
        this._sight.destroy();
        this._stopLinger();
        this._stopTick();
        if (this._acceleratorId)
            global.display.disconnect(this._acceleratorId);
        if (this._stopAction)
            global.display.ungrab_accelerator(this._stopAction);
        if (this._watchId)
            Gio.bus_unwatch_name(this._watchId);
        this._watchId = 0;
        this._detach();
        this._grab?.dismiss();
        this._menuManager?.removeMenu(this._menu);
        this._menu?.destroy();
        Main.layoutManager.removeChrome(this._bubble);
        Main.layoutManager.removeChrome(this._bar);
        Main.layoutManager.untrackChrome(this._body);
        this._bubble.destroy();
        this._bar.destroy();
        this._actor.destroy();
    }
}
