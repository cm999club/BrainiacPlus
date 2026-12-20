// The Core of BrainiacPlus on the screen, outside the app's window (spec
// docs/superpowers/specs/2026-12-16-core-companion-design.md).
//
// A sphere above every window and on every workspace: on Wayland only the
// shell can keep something there. It breathes, its rings open with the
// voice it hears, it changes colour with what it is doing, and a bubble
// shows what was said. A click talks to it, the right button opens its
// menu, a drag moves it; Super+Esc stops everything.
//
// Like the rest of the extension it draws and nothing else: the mood, how
// loud the voice is, the words in the bubble and in the menu arrive from
// the app (lib/features/companion/companion_frame.dart) as the state of the
// `core-state` action of its GtkApplication. What the person asks for goes
// back through `panel-action`.

import Cairo from 'gi://cairo';
import Clutter from 'gi://Clutter';
import Gio from 'gi://Gio';
import GLib from 'gi://GLib';
import Meta from 'gi://Meta';
import Shell from 'gi://Shell';
import St from 'gi://St';

import * as Main from 'resource:///org/gnome/shell/ui/main.js';
import * as PopupMenu from 'resource:///org/gnome/shell/ui/popupMenu.js';

const APP_NAME = 'com.cm999club.brainiac_plus';
const APP_PATH = '/com/cm999club/brainiac_plus';
const CORE_ACTION = 'core-state';
const ACTION_ACTION = 'panel-action';

// The version of the frame this file knows how to draw.
const CORE_VERSION = 1;

const SIZE = 112;
const BUBBLE_WIDTH = 300;
const STOP_KEY = '<Super>Escape';

// Below this a press that moved is still a click.
const DRAG_SLOP = 5;

// One colour per mood, the app's own: indigo at rest, coral is the voice.
const MOODS = {
    idle: '#6c63ff',
    listening: '#ff7a59',
    speaking: '#ff5f8f',
    thinking: '#9d8cff',
    working: '#e040fb',
    ask: '#f5a524',
};
const HANDS = '#22d3ee';

function rgb(hex) {
    const n = parseInt(hex.slice(1), 16);
    return [((n >> 16) & 255) / 255, ((n >> 8) & 255) / 255, (n & 255) / 255];
}

const text = value => (typeof value === 'string' ? value : '');

function configFile() {
    return Gio.File.new_for_path(GLib.build_filenamev([
        GLib.get_user_config_dir(), 'brainiacplus', 'core.json']));
}

export class CoreCompanion {
    constructor(onStop) {
        this._onStop = onStop;
        this._frame = null;
        this._group = null;
        this._groupIds = [];
        this._phase = 0;
        this._shown = 0;
        this._level = 0;
        this._tick = 0;
        this._press = null;

        this._actor = new St.Widget({
            reactive: true,
            track_hover: true,
            width: SIZE,
            height: SIZE,
            visible: false,
        });
        this._sphere = new St.DrawingArea({width: SIZE, height: SIZE});
        this._sphere.connect('repaint', area => this._paint(area));
        this._actor.add_child(this._sphere);

        this._bubble = new St.Label({
            style_class: 'bp-core-bubble',
            visible: false,
        });
        this._bubble.clutter_text.line_wrap = true;
        this._bubble.clutter_text.ellipsize = 0;
        this._bubble.set_width(BUBBLE_WIDTH);

        Main.layoutManager.addTopChrome(this._actor);
        Main.layoutManager.addTopChrome(this._bubble);

        this._actor.connect('button-press-event', (_a, event) =>
            this._pressed(event));
        this._actor.connect('motion-event', (_a, event) => this._moved(event));
        this._actor.connect('button-release-event', (_a, event) =>
            this._released(event));

        this._menu = new PopupMenu.PopupMenu(this._actor, 0.5, St.Side.TOP);
        Main.uiGroup.add_child(this._menu.actor);
        this._menu.actor.hide();
        this._menuManager = new PopupMenu.PopupMenuManager(this._actor);
        this._menuManager.addMenu(this._menu);

        this._place(this._load());
        this._grabStopKey();

        this._watchId = Gio.bus_watch_name(
            Gio.BusType.SESSION, APP_NAME, Gio.BusNameWatcherFlags.NONE,
            connection => this._attach(connection),
            () => this._detach());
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

    _send(name) {
        if (!this._group)
            return;
        this._group.activate_action(
            ACTION_ACTION, GLib.Variant.new_string(JSON.stringify({name})));
    }

    // ── what it shows ────────────────────────────────────────────────────

    _setFrame(frame) {
        this._frame = frame;
        const on = frame !== null;
        this._actor.visible = on;
        if (!on) {
            this._bubble.visible = false;
            this._menu.close();
            this._stopTick();
            return;
        }
        const level = Number(frame.level);
        this._level = Number.isFinite(level) ? Math.min(1, Math.max(0, level)) : 0;

        const caption = text(frame.caption);
        this._bubble.text = caption;
        this._bubble.style = frame.from === 'you'
            ? 'border-color: rgba(255,255,255,0.35);'
            : `border-color: ${MOODS[frame.mood] ?? MOODS.idle};`;
        this._bubble.visible = caption.length > 0;
        this._placeBubble();
        this._buildMenu(frame.menu);
        this._startTick();
        this._sphere.queue_repaint();
    }

    _buildMenu(menu) {
        const labels = menu && typeof menu === 'object' ? menu : {};
        const key = JSON.stringify(labels);
        if (key === this._menuKey)
            return;
        this._menuKey = key;
        this._menu.removeAll();
        for (const [id, name] of [
            ['talk', 'coreTalk'], ['chat', 'coreOpenChat'], ['stop', 'coreStop'],
        ]) {
            const label = text(labels[id]);
            if (label.length === 0)
                continue;
            this._menu.addAction(label, () => {
                if (name === 'coreStop')
                    this._onStop();
                this._send(name);
            });
        }
    }

    // A quiet Core breathes slowly; one that listens or talks moves at the
    // speed of a voice. Nothing runs while it is hidden.
    _startTick() {
        const mood = this._frame?.mood ?? 'idle';
        const fps = mood === 'idle' ? 12 : 30;
        if (this._tick && this._fps === fps)
            return;
        this._stopTick();
        this._fps = fps;
        this._tick = GLib.timeout_add(GLib.PRIORITY_DEFAULT, 1000 / fps, () => {
            this._phase += 1 / this._fps;
            // The rings follow the voice and fall back slowly.
            this._shown += (this._level - this._shown) * 0.35;
            this._sphere.queue_repaint();
            return GLib.SOURCE_CONTINUE;
        });
    }

    _stopTick() {
        if (this._tick)
            GLib.source_remove(this._tick);
        this._tick = 0;
    }

    _paint(area) {
        const cr = area.get_context();
        const [w, h] = area.get_surface_size();
        const cx = w / 2;
        const cy = h / 2;
        const mood = this._frame?.mood ?? 'idle';
        const [r, g, b] = rgb(MOODS[mood] ?? MOODS.idle);
        const breath = 0.5 + 0.5 * Math.sin(this._phase * (mood === 'idle' ? 1.2 : 3.2));
        const core = w * 0.26 * (1 + 0.04 * breath + 0.12 * this._shown);

        // The glow.
        const glow = new Cairo.RadialGradient(cx, cy, core * 0.6, cx, cy, w / 2);
        glow.addColorStopRGBA(0, r, g, b, 0.45 + 0.25 * this._shown);
        glow.addColorStopRGBA(1, r, g, b, 0);
        cr.setSource(glow);
        cr.arc(cx, cy, w / 2, 0, 2 * Math.PI);
        cr.fill();

        // The rings: they leave the sphere and fade, wider with the voice.
        if (mood !== 'idle') {
            for (let i = 0; i < 3; i++) {
                const t = (this._phase * 0.6 + i / 3) % 1;
                const radius = core * (1 + t * (0.5 + 0.9 * this._shown));
                cr.setSourceRGBA(r, g, b, (1 - t) * 0.55);
                cr.setLineWidth(2);
                cr.arc(cx, cy, Math.min(radius, w / 2 - 2), 0, 2 * Math.PI);
                cr.stroke();
            }
        }

        // The sphere: a small sun at dusk, lit from above.
        const body = new Cairo.RadialGradient(
            cx - core * 0.35, cy - core * 0.4, core * 0.1, cx, cy, core);
        body.addColorStopRGBA(0, 1, 1, 1, 0.95);
        body.addColorStopRGBA(0.35, r, g, b, 1);
        body.addColorStopRGBA(1, r * 0.25, g * 0.2, b * 0.45, 1);
        cr.setSource(body);
        cr.arc(cx, cy, core, 0, 2 * Math.PI);
        cr.fill();

        // Free hands: a thin turning ring of their own colour.
        if (this._frame?.hands === true) {
            const [hr, hg, hb] = rgb(HANDS);
            cr.setSourceRGBA(hr, hg, hb, 0.85);
            cr.setLineWidth(1.6);
            const start = this._phase * 0.8;
            for (let i = 0; i < 6; i++) {
                const a = start + i * Math.PI / 3;
                cr.arc(cx, cy, core + 7, a, a + Math.PI / 6);
                cr.stroke();
            }
        }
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

    _save() {
        try {
            const file = configFile();
            const dir = file.get_parent();
            if (!dir.query_exists(null))
                dir.make_directory_with_parents(null);
            const [x, y] = this._actor.get_position();
            file.replace_contents(
                new TextEncoder().encode(JSON.stringify({x, y})),
                null, false, Gio.FileCreateFlags.REPLACE_DESTINATION, null);
        } catch (_e) {
            // A Core that cannot remember its place still works.
        }
    }

    _place(saved) {
        const monitor = Main.layoutManager.primaryMonitor;
        if (!monitor)
            return;
        let x = monitor.x + monitor.width - SIZE - 32;
        let y = monitor.y + monitor.height - SIZE - 72;
        if (saved) {
            x = saved.x;
            y = saved.y;
        }
        // Never off every screen: a monitor unplugged leaves it in reach.
        const inside = Main.layoutManager.monitors.some(m =>
            x >= m.x && y >= m.y && x + SIZE <= m.x + m.width &&
            y + SIZE <= m.y + m.height);
        if (!inside) {
            x = monitor.x + monitor.width - SIZE - 32;
            y = monitor.y + monitor.height - SIZE - 72;
        }
        this._actor.set_position(Math.round(x), Math.round(y));
        this._placeBubble();
    }

    // Above the sphere, or below it near the top of the screen.
    _placeBubble() {
        const [x, y] = this._actor.get_position();
        const [, height] = this._bubble.get_preferred_height(BUBBLE_WIDTH);
        const monitor = Main.layoutManager.findMonitorForActor(this._actor) ??
            Main.layoutManager.primaryMonitor;
        let bx = x + SIZE / 2 - BUBBLE_WIDTH / 2;
        if (monitor) {
            bx = Math.max(monitor.x + 8,
                Math.min(bx, monitor.x + monitor.width - BUBBLE_WIDTH - 8));
        }
        let by = y - height - 6;
        if (monitor && by < monitor.y + 8)
            by = y + SIZE + 6;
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
        const [ax, ay] = this._actor.get_position();
        this._press = {px, py, ax, ay, dragging: false};
        this._grab = global.stage.grab(this._actor);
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
        this._actor.set_position(
            Math.round(this._press.ax + dx), Math.round(this._press.ay + dy));
        this._placeBubble();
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
            this._send('coreTalk');
        return Clutter.EVENT_STOP;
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
        Main.layoutManager.removeChrome(this._actor);
        this._bubble.destroy();
        this._actor.destroy();
    }
}
