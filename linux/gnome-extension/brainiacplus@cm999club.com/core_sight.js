// Whether the app's own window is in front of the person's eyes.
//
// She lives in the app too: while its window can be seen she is there, and
// the Core of the screen steps aside, so that there is never a second one
// (the user's rule, 2026-12-27). Only the shell can know this: on Wayland an
// app is not told that it is covered or on another workspace.

import GLib from 'gi://GLib';
import Meta from 'gi://Meta';

import * as Main from 'resource:///org/gnome/shell/ui/main.js';

// How much of the window must be uncovered to count as seen, and under how
// much it no longer does. Two numbers: a window dragged along the edge of
// the app does not make her come and go.
const SEEN_FROM = 0.5;
const LOST_UNDER = 0.35;
// The points of the window looked at, across and down.
const COLUMNS = 16;
const ROWS = 12;
// A change is looked at this long after it happened: a switch of window
// passes through states nobody sees.
const SETTLE_MS = 250;

const COVERING = [
    Meta.WindowType.NORMAL,
    Meta.WindowType.DIALOG,
    Meta.WindowType.MODAL_DIALOG,
    Meta.WindowType.UTILITY,
];

const holds = (r, x, y) =>
    x >= r.x && y >= r.y && x < r.x + r.width && y < r.y + r.height;

// The share of `rect` that is on a screen and under none of `covers`.
export function visibleShare(rect, covers, screens) {
    let free = 0;
    for (let row = 0; row < ROWS; row++) {
        for (let column = 0; column < COLUMNS; column++) {
            const x = rect.x + rect.width * (column + 0.5) / COLUMNS;
            const y = rect.y + rect.height * (row + 0.5) / ROWS;
            if (screens.some(s => holds(s, x, y)) &&
                !covers.some(c => holds(c, x, y)))
                free++;
        }
    }
    return free / (COLUMNS * ROWS);
}

export class AppSight {
    constructor(appId, onChange) {
        this._appId = appId;
        this._onChange = onChange;
        this._timer = 0;
        this.seen = false;
        const later = () => this._later();
        this._ids = [
            [global.display, 'restacked'],
            [global.display, 'in-fullscreen-changed'],
            [global.workspace_manager, 'active-workspace-changed'],
            [Main.layoutManager, 'monitors-changed'],
        ].map(([from, signal]) => [from, from.connect(signal, later)]);
        this._ids.push([global.display, global.display.connect(
            'window-created', (_d, window) => this._follow(window, later))]);
        this._followed = new Map();
        for (const actor of global.get_window_actors())
            this._follow(actor.meta_window, later);
        this.look();
    }

    // Any window can cover the app, or uncover it, by moving.
    _follow(window, later) {
        if (!window || this._followed.has(window))
            return;
        this._followed.set(window, [
            'position-changed', 'size-changed', 'workspace-changed',
            'notify::minimized', 'shown',
        ].map(signal => window.connect(signal, later)).concat(
            window.connect('unmanaged', () => {
                this._unfollow(window);
                later();
            })));
    }

    _unfollow(window) {
        for (const id of this._followed.get(window) ?? [])
            window.disconnect(id);
        this._followed.delete(window);
    }

    _later() {
        if (this._timer)
            return;
        this._timer = GLib.timeout_add(GLib.PRIORITY_DEFAULT, SETTLE_MS, () => {
            this._timer = 0;
            this.look();
            return GLib.SOURCE_REMOVE;
        });
    }

    // Looks now.
    look() {
        const seen = this._share() >= (this.seen ? LOST_UNDER : SEEN_FROM);
        if (seen === this.seen)
            return;
        this.seen = seen;
        this._onChange();
    }

    // The app's main window is the only one it opens as a
    // GtkApplicationWindow (linux/runner/my_application.cc), and only those
    // have a path on the bus: a detached panel or a web page has none, and
    // she is not in there.
    _isMain(window) {
        return window.get_gtk_application_id() === this._appId &&
            window.get_gtk_window_object_path() !== null;
    }

    _share() {
        const here = global.workspace_manager.get_active_workspace();
        const windows = global.display.sort_windows_by_stacking(
            global.get_window_actors()
                .map(actor => actor.meta_window)
                .filter(w => w && !w.minimized &&
                    w.located_on_workspace(here) &&
                    w.showing_on_its_workspace()));
        const at = windows.findIndex(w => this._isMain(w));
        if (at < 0)
            return 0;
        const main = windows[at];
        const covers = windows.slice(at + 1)
            // Its own dialogs are the app too.
            .filter(w => COVERING.includes(w.get_window_type()) &&
                w.find_root_ancestor() !== main)
            .map(w => w.get_frame_rect());
        return visibleShare(
            main.get_frame_rect(), covers, Main.layoutManager.monitors);
    }

    destroy() {
        if (this._timer)
            GLib.source_remove(this._timer);
        this._timer = 0;
        for (const [from, id] of this._ids)
            from.disconnect(id);
        this._ids = [];
        for (const window of [...this._followed.keys()])
            this._unfollow(window);
    }
}
