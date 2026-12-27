// Stands in for BrainiacPlus on the session bus, to try the extension
// without the app: the same name and the same four actions as
// linux/runner/shell_panel.cc, the status read from a fixture.
//
//   gjs -m fake_app.js ../fixtures/status-busy.json [core.json]
//
// With a second file the Core on the screen is there too, with the frame
// that file holds; writing the file again changes it at once.
// It prints what the extension asks for.

import Gio from 'gi://Gio';
import GLib from 'gi://GLib';
import System from 'system';

const [path, corePath] = System.programArgs;
if (!path) {
    printerr('usage: gjs -m fake_app.js <status.json> [core.json]');
    System.exit(2);
}
const [, bytes] = GLib.file_get_contents(path);
const status = JSON.stringify(JSON.parse(new TextDecoder().decode(bytes)));

const app = new Gio.Application({application_id: 'com.cm999club.brainiac_plus'});
app.connect('startup', () => {
    app.add_action(Gio.SimpleAction.new_stateful(
        'panel-status', null, GLib.Variant.new_string(status)));
    const act = Gio.SimpleAction.new('panel-action', GLib.VariantType.new('s'));
    act.connect('activate', (_a, p) => print(`panel-action ${p.get_string()[0]}`));
    app.add_action(act);
    const show = Gio.SimpleAction.new('panel-show', null);
    show.connect('activate', () => print('panel-show'));
    app.add_action(show);
    // The Core on the screen: off until a frame says otherwise.
    const core = Gio.SimpleAction.new_stateful(
        'core-state', null, GLib.Variant.new_string('{"v":1,"on":false}'));
    app.add_action(core);
    if (corePath) {
        const read = () => {
            const [, frame] = GLib.file_get_contents(corePath);
            if (frame.length > 0)
                core.set_state(GLib.Variant.new_string(
                    new TextDecoder().decode(frame)));
        };
        read();
        app.monitor = Gio.File.new_for_path(corePath)
            .monitor_file(Gio.FileMonitorFlags.NONE, null);
        app.monitor.connect('changed', read);
    }
    Gio.bus_watch_name(
        Gio.BusType.SESSION, 'com.cm999club.brainiac_plus.Panel',
        Gio.BusNameWatcherFlags.NONE,
        () => print('panel: here'), () => print('panel: gone'));
    app.hold();
});
app.connect('activate', () => {});
app.run([]);
