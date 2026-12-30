// BrainiacPlus in the top bar of GNOME Shell.
//
// One icon; a click opens the «Centro di controllo» under it, drawn as the
// app draws its own: the three gauges with their traces, the disk, the
// agents at work, the projects, the quick actions.
//
// This file draws and nothing else. Every word, the tone of every bar and
// what every button sends back come from the app, already decided
// (lib/features/dashboard/control_center/control_center_status.dart): the
// drop-down cannot say something the app does not.
//
// It reaches the app over the session bus, through the actions the app's
// GtkApplication exports (linux/runner/shell_panel.cc):
//
//   panel-status   the status, as JSON text in the action's state;
//   panel-action   «do this» ({"name": …} as JSON text);
//   panel-show     present the app's window.
//
// While it is enabled it owns PANEL_NAME on the bus: the app sees the name,
// hides its own tray icon and keeps the status current. Without the app on
// the bus there is no icon at all.
//
// The names below are the runner's too: test/linux/runner_shell_panel_test.dart
// keeps them together.

import Cairo from 'gi://cairo';
import Clutter from 'gi://Clutter';
import Gio from 'gi://Gio';
import GLib from 'gi://GLib';
import GObject from 'gi://GObject';
import St from 'gi://St';

import {Extension} from 'resource:///org/gnome/shell/extensions/extension.js';
import * as Main from 'resource:///org/gnome/shell/ui/main.js';
import * as PanelMenu from 'resource:///org/gnome/shell/ui/panelMenu.js';
import * as PopupMenu from 'resource:///org/gnome/shell/ui/popupMenu.js';

import {CoreCompanion} from './core.js';
import {CoreHands} from './hands.js';

const APP_NAME = 'com.cm999club.brainiac_plus';
const APP_PATH = '/com/cm999club/brainiac_plus';
const PANEL_NAME = 'com.cm999club.brainiac_plus.Panel';
const STATUS_ACTION = 'panel-status';
const ACTION_ACTION = 'panel-action';
const SHOW_ACTION = 'panel-show';

// The version of the status this file knows how to draw.
const STATUS_VERSION = 1;

const MENU_WIDTH = 432;
const GAUGE_SIZE = 104;
const TRACE_HEIGHT = 30;
const DISK_BAR_WIDTH = 120;

// One colour per tone, the app's own; the app chooses the tone.
const TONES = {
    calm: '#9d8cff',
    warm: '#f5a524',
    hot: '#f5584a',
    ok: '#4ade80',
    busy: '#e040fb',
    ask: '#f5a524',
    bad: '#f5584a',
    idle: '#8b879c',
};

const toneOf = tone => TONES[tone] ?? TONES.idle;
const text = value => (typeof value === 'string' ? value : '');
const list = value => (Array.isArray(value) ? value : []);

// '#rrggbb' as the three numbers Cairo wants.
function rgb(hex) {
    const n = parseInt(hex.slice(1), 16);
    return [((n >> 16) & 255) / 255, ((n >> 8) & 255) / 255, (n & 255) / 255];
}

// The same colour, see-through, for a style.
function tint(hex, alpha) {
    const [r, g, b] = rgb(hex).map(c => Math.round(c * 255));
    return `rgba(${r},${g},${b},${alpha})`;
}

// St.BoxLayout's `vertical` is deprecated from GNOME 48 and `orientation`
// does not exist before it: the layout manager has had it all along.
function box(vertical, props = {}) {
    const actor = new St.BoxLayout(props);
    actor.layout_manager.orientation = vertical
        ? Clutter.Orientation.VERTICAL
        : Clutter.Orientation.HORIZONTAL;
    return actor;
}

function label(value, styleClass, props = {}) {
    const actor = new St.Label({
        text: text(value),
        style_class: styleClass,
        y_align: Clutter.ActorAlign.CENTER,
        ...props,
    });
    actor.clutter_text.ellipsize = 3; // Pango.EllipsizeMode.END
    return actor;
}

function wrapped(actor) {
    actor.clutter_text.line_wrap = true;
    actor.clutter_text.ellipsize = 0;
    actor.clutter_text.line_alignment = 1; // Pango.Alignment.CENTER
    return actor;
}

function icon(name, size, color) {
    return new St.Icon({
        icon_name: name,
        icon_size: size,
        style: color ? `color: ${color};` : '',
        y_align: Clutter.ActorAlign.CENTER,
    });
}

function roundedPath(cr, w, h, r) {
    cr.newSubPath();
    cr.arc(w - r, r, r, -Math.PI / 2, 0);
    cr.arc(w - r, h - r, r, 0, Math.PI / 2);
    cr.arc(r, h - r, r, Math.PI / 2, Math.PI);
    cr.arc(r, r, r, Math.PI, 1.5 * Math.PI);
    cr.closePath();
}

// The night the app's panel is drawn on: deep violet, two glows, stars.
// The stars are always the same ones: a fixed seed, no clock.
function paintNight(area) {
    const cr = area.get_context();
    const [w, h] = area.get_surface_size();
    roundedPath(cr, w, h, 24);
    cr.clip();

    const ground = new Cairo.LinearGradient(0, 0, w * 0.4, h);
    ground.addColorStopRGBA(0, 0.11, 0.07, 0.24, 1);
    ground.addColorStopRGBA(0.55, 0.06, 0.04, 0.13, 1);
    ground.addColorStopRGBA(1, 0.04, 0.03, 0.08, 1);
    cr.setSource(ground);
    cr.paint();

    const glow = (x, y, radius, r, g, b, a) => {
        const p = new Cairo.RadialGradient(x, y, 0, x, y, radius);
        p.addColorStopRGBA(0, r, g, b, a);
        p.addColorStopRGBA(1, r, g, b, 0);
        cr.setSource(p);
        cr.paint();
    };
    glow(w * 0.72, h * 0.22, w * 0.75, 0.49, 0.25, 0.93, 0.34);
    glow(w * 0.30, h * 0.80, w * 0.70, 0.96, 0.45, 0.20, 0.15);

    let seed = 999;
    const next = () => {
        seed = (seed * 1103515245 + 12345) % 2147483648;
        return seed / 2147483648;
    };
    for (let i = 0; i < 70; i++) {
        const x = next() * w;
        const y = next() * h;
        const size = 0.5 + next() * 1.2;
        const warm = next() > 0.8;
        cr.setSourceRGBA(1, warm ? 0.78 : 0.92, warm ? 0.55 : 1,
            0.25 + next() * 0.5);
        cr.arc(x, y, size, 0, 2 * Math.PI);
        cr.fill();
    }
    cr.$dispose();
}

// A gauge as the app draws it: three quarters of a ring, open at the
// bottom, a bright knob where the value ends.
function paintGauge(area, percent, color) {
    const cr = area.get_context();
    const [w, h] = area.get_surface_size();
    const stroke = 8;
    const radius = Math.min(w, h) / 2 - stroke;
    const start = 0.75 * Math.PI;
    const sweep = 1.5 * Math.PI;
    cr.setLineWidth(stroke);
    cr.setLineCap(Cairo.LineCap.ROUND);
    cr.setSourceRGBA(1, 1, 1, 0.10);
    cr.arc(w / 2, h / 2, radius, start, start + sweep);
    cr.stroke();
    if (percent !== null) {
        const end = start + sweep * Math.max(0.01, percent / 100);
        const [r, g, b] = rgb(color);
        // A soft halo under the arc, then the arc.
        cr.setLineWidth(stroke + 6);
        cr.setSourceRGBA(r, g, b, 0.18);
        cr.arc(w / 2, h / 2, radius, start, end);
        cr.stroke();
        cr.setLineWidth(stroke);
        cr.setSourceRGBA(r, g, b, 1);
        cr.arc(w / 2, h / 2, radius, start, end);
        cr.stroke();
        cr.setSourceRGBA(1, 1, 1, 0.95);
        cr.arc(w / 2 + radius * Math.cos(end), h / 2 + radius * Math.sin(end),
            2.6, 0, 2 * Math.PI);
        cr.fill();
    }
    cr.$dispose();
}

// The last minute of a part: a line, and under it the level it stands at.
function paintTrace(area, series, color) {
    const cr = area.get_context();
    const [w, h] = area.get_surface_size();
    const points = list(series).filter(p => typeof p === 'number');
    if (points.length >= 2) {
        const [r, g, b] = rgb(color);
        const step = w / (points.length - 1);
        const y = p => h - 2 - (h - 4) * Math.min(100, Math.max(0, p)) / 100;
        cr.moveTo(0, y(points[0]));
        points.forEach((p, i) => cr.lineTo(i * step, y(p)));
        const line = cr.copyPath();
        cr.lineTo(w, h);
        cr.lineTo(0, h);
        cr.closePath();
        const fill = new Cairo.LinearGradient(0, 0, 0, h);
        fill.addColorStopRGBA(0, r, g, b, 0.34);
        fill.addColorStopRGBA(1, r, g, b, 0.04);
        cr.setSource(fill);
        cr.fill();
        cr.appendPath(line);
        cr.setLineWidth(1.6);
        cr.setLineJoin(Cairo.LineJoin.ROUND);
        cr.setSourceRGBA(r, g, b, 1);
        cr.stroke();
    }
    cr.$dispose();
}

const BrainiacButton = GObject.registerClass(
class BrainiacButton extends PanelMenu.Button {
    _init(extension) {
        super._init(0.5, 'BrainiacPlus', false);
        this._extension = extension;
        this._status = null;
        this._group = null;
        this._groupIds = [];
        // What each section was last built from: a section is rebuilt only
        // when its part of the status changes.
        this._built = {};
        this._quitArmed = false;
        this._gauges = {};

        const iconFile = extension.dir.get_child('icon.png');
        this._gicon = iconFile.query_exists(null)
            ? new Gio.FileIcon({file: iconFile})
            : new Gio.ThemedIcon({name: 'utilities-system-monitor-symbolic'});

        const face = box(false, {style_class: 'bp-face'});
        face.add_child(new St.Icon({
            gicon: this._gicon,
            icon_size: 18,
            y_align: Clutter.ActorAlign.CENTER,
        }));
        this._badge = label('', 'bp-badge');
        this._badge.visible = false;
        face.add_child(this._badge);
        this.add_child(face);

        // The card replaces the menu's own look: no frame of the theme
        // around it, the night under everything.
        this.menu.box.style = `width: ${MENU_WIDTH}px; padding: 0;`;
        const item = new PopupMenu.PopupBaseMenuItem({
            reactive: false,
            can_focus: false,
            style_class: 'bp-root',
        });
        const card = new St.Widget({
            style_class: 'bp-card',
            x_expand: true,
            layout_manager: new Clutter.BinLayout(),
        });
        const night = new St.DrawingArea({x_expand: true, y_expand: true});
        night.connect('repaint', paintNight);
        card.add_child(night);
        this._content = box(true, {style_class: 'bp-content', x_expand: true});
        card.add_child(this._content);
        item.add_child(card);
        this.menu.addMenuItem(item);

        this._header = box(false, {style_class: 'bp-header', x_expand: true});
        this._machine = box(true, {style_class: 'bp-machine', x_expand: true});
        this._work = box(true, {style_class: 'bp-section', x_expand: true});
        this._projects = box(true, {style_class: 'bp-section', x_expand: true});
        this._recent = box(true, {style_class: 'bp-section', x_expand: true});
        this._linked = box(true, {style_class: 'bp-section', x_expand: true});
        this._actions = box(false, {style_class: 'bp-actions', x_expand: true});

        // The header, the machine and the actions stay put; the lists
        // between them scroll when they are taller than the screen.
        const lists = box(true, {style_class: 'bp-lists', x_expand: true});
        for (const section of [
            this._work, this._projects, this._recent, this._linked,
        ])
            lists.add_child(section);
        this._scroll = new St.ScrollView({
            x_expand: true,
            hscrollbar_policy: St.PolicyType.NEVER,
            vscrollbar_policy: St.PolicyType.AUTOMATIC,
            overlay_scrollbars: true,
        });
        this._scroll.set_child(lists);
        this._content.add_child(this._header);
        this._content.add_child(this._machine);
        this._content.add_child(this._scroll);
        this._content.add_child(new St.Widget({
            style_class: 'bp-rule',
            x_expand: true,
        }));
        this._content.add_child(this._actions);

        this.menu.connect('open-state-changed', (_menu, open) => {
            if (!open) {
                this._quitArmed = false;
                delete this._built.actions;
                return;
            }
            const monitor = Main.layoutManager.primaryMonitor;
            const room = monitor ? monitor.height - 560 : 320;
            this._scroll.style = `max-height: ${Math.max(150, room)}px;`;
            this._draw();
        });

        this.visible = false;
        this._watchId = Gio.bus_watch_name(
            Gio.BusType.SESSION, APP_NAME, Gio.BusNameWatcherFlags.NONE,
            connection => this._attach(connection),
            () => this._detach());
    }

    // ── the app ──────────────────────────────────────────────────────────

    _attach(connection) {
        this._detach();
        this._group = Gio.DBusActionGroup.get(connection, APP_NAME, APP_PATH);
        this._groupIds = [
            this._group.connect('action-added', (_g, name) => {
                if (name === STATUS_ACTION)
                    this._read();
            }),
            this._group.connect('action-state-changed', (_g, name) => {
                if (name === STATUS_ACTION)
                    this._read();
            }),
            this._group.connect('action-removed', (_g, name) => {
                if (name === STATUS_ACTION)
                    this._setStatus(null);
            }),
        ];
        // The first call asks the app for its actions; they arrive with
        // `action-added`.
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
        this._setStatus(null);
    }

    _read() {
        let status = null;
        try {
            const state = this._group?.get_action_state(STATUS_ACTION);
            const json = state?.is_of_type(GLib.VariantType.new('s'))
                ? state.get_string()[0] : '';
            if (json.length > 0) {
                const parsed = JSON.parse(json);
                // A status of another version is not drawn at all.
                if (parsed && typeof parsed === 'object' &&
                    parsed.v === STATUS_VERSION)
                    status = parsed;
            }
        } catch (_e) {
            status = null;
        }
        this._setStatus(status);
    }

    _setStatus(status) {
        this._status = status;
        this.visible = status !== null;
        if (status === null) {
            this.menu.close();
            return;
        }
        const badge = Number.isInteger(status.badge) ? status.badge : 0;
        this._badge.text = `${badge}`;
        this._badge.visible = badge > 0;
        if (this.menu.isOpen)
            this._draw();
    }

    _send(name, args = {}) {
        if (!this._group)
            return;
        this._group.activate_action(
            ACTION_ACTION,
            GLib.Variant.new_string(JSON.stringify({name, ...args})));
    }

    // Presents the app's window. The app asks for it; the shell, which
    // owns the focus, gives it (on its own a window that presents itself
    // gets a «is ready» notification instead).
    _showApp() {
        if (!this._group)
            return;
        this._group.activate_action(SHOW_ACTION, null);
        this._dropWindowWait();
        const raise = () => {
            const found = global.get_window_actors()
                .map(actor => actor.meta_window)
                .find(w => !w.skip_taskbar &&
                    (w.get_wm_class() === APP_NAME ||
                     w.get_gtk_application_id() === APP_NAME));
            if (found)
                Main.activateWindow(found);
            return !!found;
        };
        if (raise())
            return;
        // Hidden in the tray the window does not exist for the shell until
        // the app maps it again: try a few more times.
        let tries = 0;
        this._windowWait = GLib.timeout_add(GLib.PRIORITY_DEFAULT, 150, () => {
            tries += 1;
            if (raise() || tries >= 10) {
                this._windowWait = 0;
                return GLib.SOURCE_REMOVE;
            }
            return GLib.SOURCE_CONTINUE;
        });
    }

    _dropWindowWait() {
        if (this._windowWait)
            GLib.source_remove(this._windowWait);
        this._windowWait = 0;
    }

    // ── drawing ──────────────────────────────────────────────────────────

    _draw() {
        const s = this._status;
        if (!s)
            return;
        const sections = s.sections ?? {};
        this._section('header', this._header,
            [s.title, s.state, s.engine, s.speed],
            () => this._drawHeader(s));
        this._drawMachine(s);
        this._section('work', this._work,
            [sections.work, s.tasks, s.work, s.empty],
            () => this._drawWork(s, text(sections.work)));
        this._section('projects', this._projects,
            [sections.projects, s.projects],
            () => this._drawProjects(s, text(sections.projects)));
        this._section('recent', this._recent, [sections.recent, s.recent],
            () => this._drawRecent(s, text(sections.recent)));
        this._section('linked', this._linked, [sections.linked, s.linked],
            () => this._drawLinked(s, text(sections.linked)));
        this._section('actions', this._actions, [s.actions],
            () => this._drawActions(s.actions ?? {}));
    }

    // Rebuilds a section only when what it shows has changed: a button
    // under the pointer is not replaced every two seconds.
    _section(key, actor, data, build) {
        const print = JSON.stringify(data);
        if (this._built[key] === print)
            return false;
        this._built[key] = print;
        actor.destroy_all_children();
        build();
        // An empty section takes no room, not even its gap.
        actor.visible = actor.get_n_children() > 0;
        return true;
    }

    _drawHeader(s) {
        this._header.add_child(new St.Icon({
            gicon: this._gicon,
            icon_size: 44,
            y_align: Clutter.ActorAlign.CENTER,
        }));
        const words = box(true, {
            style_class: 'bp-header-words',
            x_expand: true,
            y_align: Clutter.ActorAlign.CENTER,
        });
        const first = box(false, {style_class: 'bp-header-line'});
        first.add_child(label(s.title, 'bp-title'));
        const color = toneOf(s.state?.tone);
        const pill = box(false, {
            style_class: 'bp-pill',
            style: `background-color: ${tint(color, 0.16)}; ` +
                `border-color: ${tint(color, 0.55)}; color: ${color};`,
            y_align: Clutter.ActorAlign.CENTER,
        });
        pill.add_child(new St.Widget({
            style_class: 'bp-dot',
            style: `background-color: ${color};`,
            y_align: Clutter.ActorAlign.CENTER,
        }));
        pill.add_child(label(s.state?.word, 'bp-pill-word'));
        first.add_child(pill);
        words.add_child(first);

        const second = box(false, {style_class: 'bp-header-line'});
        if (text(s.engine).length > 0)
            second.add_child(label(s.engine, 'bp-engine'));
        if (text(s.speed).length > 0) {
            second.add_child(label(s.speed, 'bp-speed'));
        }
        words.add_child(second);
        this._header.add_child(words);
    }

    // A glass card that is a button.
    _glass(styleClass, name, child, onClick) {
        const button = new St.Button({
            style_class: `bp-glass ${styleClass}`,
            can_focus: true,
            x_expand: true,
            reactive: !!onClick,
            accessible_name: text(name),
        });
        button.set_child(child);
        if (onClick)
            button.connect('clicked', onClick);
        return button;
    }

    _openRoute(route) {
        if (text(route).length > 0)
            this._send('openRoute', {route});
        this._showApp();
        this.menu.close();
    }

    // The machine changes every two seconds: its cards are kept and only
    // their numbers, rings and traces move. The parts with a trace are the
    // gauges; one without (the disk) is a row under them.
    _drawMachine(s) {
        const vitals = list(s.vitals);
        const isGauge = v => list(v.series).length > 0 || !v.fills;
        const shape = vitals.map(
            v => [v.part, v.label, v.route, v.open, isGauge(v)]);
        this._section('machine', this._machine, shape, () => {
            this._gauges = {};
            const gauges = box(false, {style_class: 'bp-gauges', x_expand: true});
            for (const v of vitals.filter(isGauge))
                gauges.add_child(this._gaugeCard(v));
            if (gauges.get_n_children() > 0)
                this._machine.add_child(gauges);
            else
                gauges.destroy();
            for (const v of vitals.filter(x => !isGauge(x)))
                this._machine.add_child(this._barRow(v));
        });
        for (const v of vitals) {
            const g = this._gauges[v.part];
            if (!g)
                continue;
            g.percent = typeof v.percent === 'number'
                ? Math.min(100, Math.max(0, v.percent)) : null;
            g.color = toneOf(v.tone);
            g.series = list(v.series);
            if (g.ring) {
                g.ring.queue_repaint();
                g.trace.queue_repaint();
                g.number.text = g.percent === null
                    ? '—' : `${Math.round(g.percent)}`;
                g.unit.visible = g.percent !== null;
                g.word.text = text(v.word);
                g.word.style = `color: ${g.color};`;
                g.word.visible = g.word.text.length > 0;
            } else {
                g.bar.visible = g.percent !== null;
                g.bar.width = g.percent === null ? 0
                    : Math.max(6, Math.round(DISK_BAR_WIDTH * g.percent / 100));
                g.bar.style = `background-color: ${g.color};`;
            }
            g.note.text = text(v.note);
            g.note.visible = g.note.text.length > 0;
        }
    }

    _gaugeCard(v) {
        const g = {percent: null, color: TONES.idle, series: []};
        const column = box(true, {style_class: 'bp-gauge', x_expand: true});

        const dial = new St.Widget({
            width: GAUGE_SIZE,
            height: GAUGE_SIZE,
            x_align: Clutter.ActorAlign.CENTER,
            layout_manager: new Clutter.BinLayout(),
        });
        g.ring = new St.DrawingArea({x_expand: true, y_expand: true});
        g.ring.connect('repaint', a => paintGauge(a, g.percent, g.color));
        dial.add_child(g.ring);
        const figure = box(false, {
            x_expand: true,
            y_expand: true,
            x_align: Clutter.ActorAlign.CENTER,
            y_align: Clutter.ActorAlign.CENTER,
        });
        g.number = label('', 'bp-gauge-number');
        g.unit = label('%', 'bp-gauge-unit', {y_align: Clutter.ActorAlign.END});
        figure.add_child(g.number);
        figure.add_child(g.unit);
        dial.add_child(figure);
        column.add_child(dial);

        column.add_child(wrapped(label(v.label, 'bp-gauge-label',
            {x_expand: true})));
        g.word = wrapped(label('', 'bp-gauge-word', {x_expand: true}));
        column.add_child(g.word);
        g.trace = new St.DrawingArea({height: TRACE_HEIGHT, x_expand: true});
        g.trace.connect('repaint', a => paintTrace(a, g.series, g.color));
        column.add_child(g.trace);
        g.note = wrapped(label('', 'bp-gauge-note', {x_expand: true}));
        column.add_child(g.note);

        this._gauges[v.part] = g;
        return this._glass('bp-gauge-card', text(v.open) || text(v.label),
            column, () => this._openRoute(v.route));
    }

    _barRow(v) {
        const g = {percent: null, color: TONES.idle, series: []};
        const row = box(false, {style_class: 'bp-row-box', x_expand: true});
        row.add_child(icon('drive-harddisk-symbolic', 16,
            'rgba(255,255,255,0.75)'));
        row.add_child(label(v.label, 'bp-bar-label'));
        const track = new St.Widget({
            style_class: 'bp-bar-track',
            width: DISK_BAR_WIDTH,
            y_align: Clutter.ActorAlign.CENTER,
            layout_manager: new Clutter.BinLayout(),
        });
        g.bar = new St.Widget({
            style_class: 'bp-bar',
            x_expand: true,
            x_align: Clutter.ActorAlign.START,
        });
        track.add_child(g.bar);
        row.add_child(track);
        g.note = label('', 'bp-bar-note', {x_expand: true});
        row.add_child(g.note);
        this._gauges[v.part] = g;
        return this._glass('bp-bar-row', text(v.open) || text(v.label), row,
            () => this._openRoute(v.route));
    }

    // «AL LAVORO  4»: a section's name, small and spaced, and how many.
    _heading(parent, title, count) {
        const row = box(false, {style_class: 'bp-heading', x_expand: true});
        row.add_child(label(title, 'bp-heading-title', {x_expand: true}));
        if (count)
            row.add_child(label(`${count}`, 'bp-chip'));
        parent.add_child(row);
    }

    // A row in a glass card: a mark of its tone, a title, smaller lines.
    _item({title, lines = [], accent = '', tone, mark, trailing, onClick, hint}) {
        const color = toneOf(tone);
        const row = box(false, {style_class: 'bp-row-box', x_expand: true});
        if (mark) {
            row.add_child(icon(mark, 16, color));
        } else if (tone) {
            row.add_child(new St.Widget({
                style_class: 'bp-dot',
                style: `background-color: ${color};`,
                y_align: Clutter.ActorAlign.CENTER,
            }));
        }
        const words = box(true, {style_class: 'bp-row-text', x_expand: true});
        words.add_child(label(title, 'bp-row-title'));
        const sub = lines.map(text).filter(t => t.length > 0).join(' · ');
        if (sub.length > 0)
            words.add_child(label(sub, 'bp-row-sub'));
        if (text(accent).length > 0)
            words.add_child(label(accent, 'bp-row-accent'));
        row.add_child(words);
        if (trailing)
            row.add_child(trailing);
        const card = this._glass('bp-item', text(hint) || text(title), row,
            onClick);
        // Who waits for you stands out: the card takes the colour too.
        if (tone === 'ask') {
            card.style = `background-color: ${tint(color, 0.10)}; ` +
                `border-color: ${tint(color, 0.40)};`;
        }
        return card;
    }

    _drawWork(s, title) {
        const tasks = list(s.tasks);
        const work = list(s.work);
        const count = tasks.length + work.length;
        this._heading(this._work, title, count);
        const agents = s.actions?.agentsRoute;
        for (const t of tasks) {
            let stop = null;
            if (text(t.stop).length > 0 && text(t.id).length > 0) {
                stop = new St.Button({
                    style_class: 'bp-stop',
                    can_focus: true,
                    y_align: Clutter.ActorAlign.CENTER,
                    accessible_name: t.stop,
                });
                stop.set_child(icon('media-playback-stop-symbolic', 14));
                stop.connect('clicked',
                    () => this._send('cancelTask', {id: t.id}));
            }
            this._work.add_child(this._item({
                title: t.title,
                lines: [t.project, t.state],
                accent: t.detail,
                tone: t.tone,
                mark: t.tone === 'ask' ? 'dialog-question-symbolic' : null,
                trailing: stop,
                onClick: () => this._openRoute(agents),
            }));
        }
        for (const w of work) {
            this._work.add_child(this._item({
                title: w.label,
                tone: 'busy',
                trailing: label(w.state, 'bp-row-sub'),
            }));
        }
        if (count === 0 && s.empty) {
            const empty = box(true, {style_class: 'bp-empty', x_expand: true});
            empty.add_child(label(s.empty.title, 'bp-row-title',
                {x_align: Clutter.ActorAlign.CENTER}));
            empty.add_child(wrapped(label(s.empty.hint, 'bp-row-sub')));
            this._work.add_child(this._glass('bp-item', s.empty.title, empty));
        }
    }

    _drawProjects(s, title) {
        const projects = list(s.projects);
        if (projects.length === 0)
            return;
        this._heading(this._projects, title, projects.length);
        for (const p of projects) {
            this._projects.add_child(this._item({
                title: p.name,
                mark: 'folder-symbolic',
                tone: 'calm',
                trailing: label(p.count, 'bp-row-sub'),
                hint: p.open,
                onClick: () => {
                    this._send('openProject', {path: p.path});
                    this._showApp();
                    this.menu.close();
                },
            }));
        }
    }

    _drawRecent(s, title) {
        const recent = list(s.recent);
        if (recent.length === 0)
            return;
        this._heading(this._recent, title, recent.length);
        for (const r of recent) {
            this._recent.add_child(this._item({
                title: r.title,
                lines: [r.project, r.state],
                tone: r.tone,
                mark: r.tone === 'bad'
                    ? 'dialog-warning-symbolic' : 'object-select-symbolic',
            }));
        }
    }

    _drawLinked(s, title) {
        const linked = list(s.linked).filter(x => text(x).length > 0);
        if (linked.length === 0)
            return;
        this._heading(this._linked, title, linked.length);
        const chips = box(false, {style_class: 'bp-linked', x_expand: true});
        for (const name of linked) {
            const chip = box(false, {style_class: 'bp-linked-chip'});
            chip.add_child(new St.Widget({
                style_class: 'bp-dot',
                style: `background-color: ${TONES.ok};`,
                y_align: Clutter.ActorAlign.CENTER,
            }));
            chip.add_child(label(name, 'bp-row-sub'));
            chips.add_child(chip);
        }
        this._linked.add_child(chips);
    }

    _action(words, iconName, styleClass, expand, onClick) {
        const button = new St.Button({
            style_class: `bp-action ${styleClass}`,
            can_focus: true,
            x_expand: expand,
            accessible_name: text(words),
        });
        const row = box(false, {
            style_class: 'bp-action-box',
            x_align: Clutter.ActorAlign.CENTER,
        });
        row.add_child(icon(iconName, 16));
        const words_ = label(words, 'bp-action-label');
        row.add_child(words_);
        button.set_child(row);
        button.connect('clicked', onClick);
        return {button, words: words_};
    }

    _drawActions(a) {
        this._actions.add_child(this._action(a.open, 'go-jump-symbolic',
            'bp-action-main', true, () => {
                this._showApp();
                this.menu.close();
            }).button);
        let agents = null;
        if (text(a.agents).length > 0) {
            agents = this._action(a.agents, 'system-users-symbolic', '', false,
                () => this._openRoute(a.agentsRoute)).button;
            this._actions.add_child(agents);
        }
        // With work in progress the first click says what would stop, the
        // second quits.
        const warn = text(a.quitWarn);
        const quit = this._action(a.quit, 'system-shutdown-symbolic',
            'bp-action-quit', false, () => {
                if (warn.length > 0 && !this._quitArmed) {
                    this._quitArmed = true;
                    quit.words.text = warn;
                    quit.button.add_style_class_name('bp-action-armed');
                    quit.button.x_expand = true;
                    for (const other of this._actions.get_children()) {
                        if (other !== quit.button)
                            other.visible = false;
                    }
                    return;
                }
                this._send('quit');
                this.menu.close();
            });
        this._actions.add_child(quit.button);
    }

    destroy() {
        this._dropWindowWait();
        if (this._watchId)
            Gio.bus_unwatch_name(this._watchId);
        this._watchId = 0;
        if (this._group) {
            for (const id of this._groupIds)
                this._group.disconnect(id);
        }
        this._group = null;
        this._groupIds = [];
        super.destroy();
    }
});

export default class BrainiacPlusExtension extends Extension {
    enable() {
        this._button = new BrainiacButton(this);
        Main.panel.addToStatusArea('brainiacplus', this._button, 0, 'right');
        // The name tells the app the icon is here: it hides its own.
        this._nameId = Gio.bus_own_name(
            Gio.BusType.SESSION, PANEL_NAME, Gio.BusNameOwnerFlags.NONE,
            null, null, null);
        // The Core on the screen and its hands (core.js, hands.js): drawn
        // and moved here, decided by the app.
        this._hands = new CoreHands();
        this._core = new CoreCompanion(
            () => this._hands?.pause(), this.path,
            verdict => this._hands?.record(verdict) ?? false);
    }

    disable() {
        this._core?.destroy();
        this._core = null;
        this._hands?.destroy();
        this._hands = null;
        if (this._nameId)
            Gio.bus_unown_name(this._nameId);
        this._nameId = 0;
        this._button?.destroy();
        this._button = null;
    }
}
