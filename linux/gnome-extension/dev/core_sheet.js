// Draws every state of the Core of the screen, closed and open, on a PNG:
// the look without a desktop.
//
//   gjs -m core_sheet.js <out.png>

import Cairo from 'gi://cairo';
import GLib from 'gi://GLib';
import System from 'system';

import {CANVAS, MOODS, Sprites, paintCore} from
    '../brainiacplus@cm999club.com/core_paint.js';

const [out] = System.programArgs;
if (!out) {
    printerr('usage: gjs -m core_sheet.js <out.png>');
    System.exit(2);
}
const here = GLib.path_get_dirname(GLib.filename_from_uri(import.meta.url)[0]);
const sprites = new Sprites(`${here}/../brainiacplus@cm999club.com`);
const DENSITY = 2;
const moods = Object.keys(MOODS);
const rows = [0, 0.5, 1];
const W = CANVAS.width * moods.length * DENSITY;
const H = CANVAS.height * rows.length * DENSITY;
const surface = new Cairo.ImageSurface(Cairo.Format.ARGB32, W, H);
const cr = new Cairo.Context(surface);
cr.setSourceRGB(0.11, 0.10, 0.17);
cr.paint();
rows.forEach((openness, row) => moods.forEach((mood, col) => {
    cr.save();
    cr.scale(DENSITY, DENSITY);
    cr.translate(col * CANVAS.width, row * CANVAS.height);
    const state = {
        mood, before: mood, mix: 1, openness, wake: 1, phase: 2.3,
        spin: 0.13, level: 0.6, agents: 3, hands: mood === 'ask', hover: false,
    };
    paintCore(cr, state, sprites, DENSITY);
    cr.restore();
}));
cr.$dispose();
surface.writeToPNG(out);
