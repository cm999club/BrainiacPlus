// The Core's hands: the pointer, the keyboard and the windows of the
// desktop (spec docs/superpowers/specs/2026-12-16-core-companion-design.md).
//
// On Wayland an application cannot move the pointer or press keys for
// another one; the shell can. This file creates a virtual pointer and a
// virtual keyboard inside the shell and exports one method on the session
// bus, on the extension's own name:
//
//   com.cm999club.BrainiacPlus.Hands.Do(s request) → s answer
//
// Request and answer are JSON text: {"op": …, …} in, {…} or {"error": …}
// out. It answers ONLY the process that owns the app's bus name
// (com.cm999club.brainiac_plus): another program of the same user that
// calls it is refused. The app reaches it through its runner
// (linux/runner/shell_panel.cc), with its own bus connection.
//
// Reading what is inside a window (the accessibility tree) is not done
// here: a call to a frozen application would freeze the whole desktop.
// The app does it in a helper of its own (linux/hands/brainiac_atspi.py).

import Clutter from 'gi://Clutter';
import Gio from 'gi://Gio';
import GLib from 'gi://GLib';
import Shell from 'gi://Shell';

import * as Main from 'resource:///org/gnome/shell/ui/main.js';

import {AgentMarks} from './agent_marks.js';

const APP_NAME = 'com.cm999club.brainiac_plus';
const HANDS_PATH = '/com/cm999club/brainiac_plus/Hands';

const HANDS_XML = `
<node>
  <interface name="com.cm999club.BrainiacPlus.Hands">
    <method name="Do">
      <arg type="s" direction="in" name="request"/>
      <arg type="s" direction="out" name="answer"/>
    </method>
  </interface>
</node>`;

// After Super+Esc the hands refuse this long, whatever the app asks.
const PAUSE_US = 10 * 1000 * 1000;
const MAX_TYPE = 4000;

// A button pressed on the Core this soon after the hands moved something was
// pressed by them, not by the person: an agent does not approve itself.
const OWN_TOUCH_US = 1500 * 1000;
// A verdict nobody comes to ask for is forgotten.
const VERDICT_US = 30 * 1000 * 1000;

const MODIFIERS = {
    ctrl: Clutter.KEY_Control_L,
    control: Clutter.KEY_Control_L,
    shift: Clutter.KEY_Shift_L,
    alt: Clutter.KEY_Alt_L,
    super: Clutter.KEY_Super_L,
    meta: Clutter.KEY_Super_L,
};

const NAMED = {
    enter: 'Return',
    return: 'Return',
    esc: 'Escape',
    escape: 'Escape',
    tab: 'Tab',
    backspace: 'BackSpace',
    delete: 'Delete',
    del: 'Delete',
    space: 'space',
    up: 'Up',
    down: 'Down',
    left: 'Left',
    right: 'Right',
    home: 'Home',
    end: 'End',
    pageup: 'Page_Up',
    pagedown: 'Page_Down',
    insert: 'Insert',
    menu: 'Menu',
    print: 'Print',
};

const now = () => GLib.get_monotonic_time();

function keyvalOf(name) {
    const lower = name.toLowerCase();
    if (/^f([1-9]|1[0-2])$/.test(lower))
        return Clutter[`KEY_F${lower.slice(1)}`];
    const named = NAMED[lower];
    if (named)
        return Clutter[`KEY_${named}`];
    if ([...name].length === 1)
        return Clutter.unicode_to_keysym(name.codePointAt(0));
    return Clutter[`KEY_${name}`] ?? 0;
}

function rect(r) {
    return {x: r.x, y: r.y, width: r.width, height: r.height};
}

export class CoreHands {
    constructor() {
        this._owner = null;
        this._pausedUntil = 0;
        this._touchedAt = -OWN_TOUCH_US;
        this._verdicts = new Map();
        this._marks = new AgentMarks();
        const seat = Clutter.get_default_backend().get_default_seat();
        this._pointer = seat.create_virtual_device(
            Clutter.InputDeviceType.POINTER_DEVICE);
        this._keyboard = seat.create_virtual_device(
            Clutter.InputDeviceType.KEYBOARD_DEVICE);

        this._watchId = Gio.bus_watch_name(
            Gio.BusType.SESSION, APP_NAME, Gio.BusNameWatcherFlags.NONE,
            (_c, _name, owner) => {
                this._owner = owner;
            },
            () => {
                this._owner = null;
            });

        this._impl = Gio.DBusExportedObject.wrapJSObject(HANDS_XML, this);
        this._impl.export(Gio.DBus.session, HANDS_PATH);
    }

    // Super+Esc or «Ferma» on the Core.
    pause() {
        this._pausedUntil = now() + PAUSE_US;
        this._marks.hide();
    }

    // Which button of an approval was pressed on the Core. It waits here for
    // the app to ask: an action on the bus could come from anybody, an
    // answer of this method only from the shell.
    record(verdict) {
        if (now() - this._touchedAt < OWN_TOUCH_US)
            return false;
        this._verdicts.set(verdict.request, {...verdict, at: now()});
        return true;
    }

    _verdict(request) {
        const verdict = this._verdicts.get(request);
        this._verdicts.delete(request);
        if (!verdict || now() - verdict.at > VERDICT_US)
            return {error: 'Nothing was pressed.'};
        const {at: _at, ...said} = verdict;
        return said;
    }

    DoAsync([request], invocation) {
        if (!this._owner || invocation.get_sender() !== this._owner) {
            invocation.return_dbus_error(
                'org.freedesktop.DBus.Error.AccessDenied',
                'Only BrainiacPlus may use these hands.');
            return;
        }
        let answer;
        try {
            const req = JSON.parse(request);
            answer = this._do(req && typeof req === 'object' ? req : {});
        } catch (e) {
            answer = {error: `${e.message ?? e}`};
        }
        invocation.return_value(
            new GLib.Variant('(s)', [JSON.stringify(answer)]));
    }

    _do(req) {
        const op = `${req.op ?? ''}`;
        if (op === 'release') {
            this.pause();
            return {ok: true};
        }
        // Asked also while the hands are stopped: it moves nothing.
        if (op === 'verdict')
            return this._verdict(`${req.request ?? ''}`);
        if (now() < this._pausedUntil)
            return {error: 'Stopped by the user (Super+Esc): wait and ask again.'};
        if (['move', 'click', 'type', 'key', 'scroll'].includes(op))
            this._touchedAt = now();
        switch (op) {
        case 'screen':
            return this._screen();
        case 'windows':
            return {windows: this._windows()};
        case 'focus':
            return this._focus(Number(req.id));
        case 'open':
            return this._open(`${req.name ?? ''}`);
        case 'move':
            return this._move(Number(req.x), Number(req.y));
        case 'click':
            return this._click(req);
        case 'type':
            return this._type(`${req.text ?? ''}`);
        case 'key':
            return this._key(`${req.combo ?? ''}`);
        case 'scroll':
            return this._scroll(req);
        case 'mark':
            return this._marks.show(req);
        default:
            return {error: `Unknown op «${op}».`};
        }
    }

    _screen() {
        return {
            monitors: Main.layoutManager.monitors.map(m => ({
                x: m.x, y: m.y, width: m.width, height: m.height,
                scale: m.geometry_scale,
                primary: m.index === Main.layoutManager.primaryIndex,
            })),
            pointer: global.get_pointer().slice(0, 2),
        };
    }

    _windows() {
        const tracker = Shell.WindowTracker.get_default();
        const focus = global.display.focus_window;
        return global.get_window_actors()
            .map(actor => actor.meta_window)
            .filter(w => w && !w.is_skip_taskbar())
            .map(w => ({
                id: w.get_id(),
                title: w.get_title() ?? '',
                app: tracker.get_window_app(w)?.get_name() ?? w.get_wm_class() ?? '',
                pid: w.get_pid(),
                focused: w === focus,
                minimized: w.minimized,
                workspace: w.get_workspace()?.index() ?? -1,
                frame: rect(w.get_frame_rect()),
                buffer: rect(w.get_buffer_rect()),
            }));
    }

    _window(id) {
        return global.get_window_actors()
            .map(actor => actor.meta_window)
            .find(w => w && w.get_id() === id) ?? null;
    }

    _focus(id) {
        const w = this._window(id);
        if (!w)
            return {error: `No window ${id}.`};
        Main.activateWindow(w);
        return {ok: true, title: w.get_title() ?? ''};
    }

    _open(name) {
        const system = Shell.AppSystem.get_default();
        let app = system.lookup_app(name.endsWith('.desktop') ? name : `${name}.desktop`);
        if (!app) {
            const found = Shell.AppSystem.search(name);
            const first = found.length > 0 && found[0].length > 0 ? found[0][0] : null;
            app = first ? system.lookup_app(first) : null;
        }
        if (!app)
            return {error: `No application called «${name}».`};
        app.activate();
        return {ok: true, app: app.get_name()};
    }

    _move(x, y) {
        if (!Number.isFinite(x) || !Number.isFinite(y))
            return {error: 'x and y are needed.'};
        this._pointer.notify_absolute_motion(now(), x, y);
        return {ok: true};
    }

    _click(req) {
        const x = Number(req.x);
        const y = Number(req.y);
        if (Number.isFinite(x) && Number.isFinite(y))
            this._pointer.notify_absolute_motion(now(), x, y);
        const button = {
            left: Clutter.BUTTON_PRIMARY,
            middle: Clutter.BUTTON_MIDDLE,
            right: Clutter.BUTTON_SECONDARY,
        }[`${req.button ?? 'left'}`] ?? Clutter.BUTTON_PRIMARY;
        const count = Math.min(3, Math.max(1, Number(req.count) || 1));
        for (let i = 0; i < count; i++) {
            this._pointer.notify_button(now(), button, Clutter.ButtonState.PRESSED);
            this._pointer.notify_button(now(), button, Clutter.ButtonState.RELEASED);
        }
        return {ok: true};
    }

    _tap(keyval) {
        this._keyboard.notify_keyval(now(), keyval, Clutter.KeyState.PRESSED);
        this._keyboard.notify_keyval(now(), keyval, Clutter.KeyState.RELEASED);
    }

    _type(value) {
        const chars = [...value].slice(0, MAX_TYPE);
        for (const ch of chars) {
            if (ch === '\n')
                this._tap(Clutter.KEY_Return);
            else if (ch === '\t')
                this._tap(Clutter.KEY_Tab);
            else
                this._tap(Clutter.unicode_to_keysym(ch.codePointAt(0)));
        }
        return {ok: true, typed: chars.length};
    }

    _key(combo) {
        const parts = combo.split('+').map(p => p.trim()).filter(p => p.length > 0);
        if (parts.length === 0)
            return {error: 'Which key?'};
        const mods = [];
        for (const part of parts.slice(0, -1)) {
            const mod = MODIFIERS[part.toLowerCase()];
            if (!mod)
                return {error: `Unknown modifier «${part}».`};
            mods.push(mod);
        }
        const key = keyvalOf(parts[parts.length - 1]);
        if (!key)
            return {error: `Unknown key «${parts[parts.length - 1]}».`};
        for (const mod of mods)
            this._keyboard.notify_keyval(now(), mod, Clutter.KeyState.PRESSED);
        this._tap(key);
        for (const mod of mods.reverse())
            this._keyboard.notify_keyval(now(), mod, Clutter.KeyState.RELEASED);
        return {ok: true};
    }

    _scroll(req) {
        const x = Number(req.x);
        const y = Number(req.y);
        if (Number.isFinite(x) && Number.isFinite(y))
            this._pointer.notify_absolute_motion(now(), x, y);
        const direction = {
            up: Clutter.ScrollDirection.UP,
            down: Clutter.ScrollDirection.DOWN,
            left: Clutter.ScrollDirection.LEFT,
            right: Clutter.ScrollDirection.RIGHT,
        }[`${req.direction ?? 'down'}`];
        if (direction === undefined)
            return {error: 'direction is up, down, left or right.'};
        const amount = Math.min(20, Math.max(1, Number(req.amount) || 3));
        for (let i = 0; i < amount; i++) {
            this._pointer.notify_discrete_scroll(
                now(), direction, Clutter.ScrollSource.WHEEL);
        }
        return {ok: true};
    }

    destroy() {
        this._marks.hide();
        this._impl?.unexport();
        this._impl = null;
        if (this._watchId)
            Gio.bus_unwatch_name(this._watchId);
        this._watchId = 0;
        this._pointer = null;
        this._keyboard = null;
    }
}
