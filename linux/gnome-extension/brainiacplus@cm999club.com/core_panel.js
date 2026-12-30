// The panel beside the open Core and the notice that pops up beside the
// closed one (spec docs/superpowers/specs/2026-12-29-one-core-design.md).
//
// Two views: the notices, what waits for the person first, and the last
// words exchanged with the Core. Under both, a field to write to it. Every
// word shown is the app's: this file lays out what the frame carries
// (lib/features/companion/companion_frame.dart) and hands back what is
// asked through `send`. A question may be answered here, and so may the
// approvals the frame carries whole (`approve`): the answer to one of those
// goes through `decide`, never as an action on the session bus, where any
// program can speak (core.js). The others have only the button that opens
// them in the app.

import Clutter from 'gi://Clutter';
import GLib from 'gi://GLib';
import Pango from 'gi://Pango';
import St from 'gi://St';

import {accentOf, paintGlyph} from './core_paint.js';

export const PANEL_WIDTH = 360;
export const POP_WIDTH = 300;
const PANEL_HEIGHT = 440;
// The tallest the text to approve gets before it scrolls.
const APPROVE_HEIGHT = 150;
// Under a card that has just come, a click meant for something else must not
// decide.
const ARM_US = 800 * 1000;

const WHITE = [0.957, 0.949, 0.984, 0.94];
const GLYPHS = {ask: 'hand', failed: 'warning', done: 'tick', update: 'down'};
const TONES = {ask: 'ask', failed: 'failed', done: 'done', update: 'thinking'};

const text = value => (typeof value === 'string' ? value : '');
const list = value => (Array.isArray(value) ? value : []);

export const wordsOf = frame =>
    frame?.menu && typeof frame.menu === 'object' ? frame.menu : {};

/** The notices of a frame that can be drawn. */
export const noticesOf = frame => list(frame?.notices).filter(n =>
    n && typeof n === 'object' && text(n.id).length > 0);

function label(words, style, wrap = true) {
    const l = new St.Label({text: words, style_class: style, x_expand: true});
    l.clutter_text.line_wrap = wrap;
    l.clutter_text.line_wrap_mode = Pango.WrapMode.WORD_CHAR;
    l.clutter_text.ellipsize = wrap
        ? Pango.EllipsizeMode.NONE : Pango.EllipsizeMode.END;
    return l;
}

function glyphOf(name, colour = WHITE) {
    const area = new St.DrawingArea({
        width: 16, height: 16,
        x_align: Clutter.ActorAlign.CENTER,
        y_align: Clutter.ActorAlign.CENTER,
    });
    area.connect('repaint', a => {
        const cr = a.get_context();
        paintGlyph(cr, area.glyph ?? name, colour);
        cr.$dispose();
    });
    return area;
}

function iconButton(name, run, style = 'bp-core-button') {
    const button = new St.Button({
        style_class: style, can_focus: true, track_hover: true,
        y_align: Clutter.ActorAlign.CENTER,
    });
    button.set_child(glyphOf(name));
    button.connect('clicked', run);
    return button;
}

function setGlyph(button, name) {
    button.child.glyph = name;
    button.child.queue_repaint();
}

function wordButton(words, run, style = 'bp-core-choice') {
    const button = new St.Button({
        style_class: style, can_focus: true, track_hover: true,
        accessible_name: words,
    });
    const inside = new St.Label({
        text: words, x_align: Clutter.ActorAlign.CENTER,
    });
    inside.clutter_text.ellipsize = Pango.EllipsizeMode.END;
    button.set_child(inside);
    button.connect('clicked', run);
    return button;
}

// Buttons side by side, on a new line when their words would not fit: the
// shell's flow layout asks for the height of one line only.
function buttonRows(buttons) {
    const rows = new St.BoxLayout({style_class: 'bp-core-actions'});
    rows.layout_manager.orientation = Clutter.Orientation.VERTICAL;
    let row = null;
    let room = 0;
    for (const [words, run, style] of buttons) {
        const width = [...words].length * 7.5 + 32;
        if (!row || width > room) {
            row = new St.BoxLayout({style_class: 'bp-core-choices'});
            rows.add_child(row);
            room = POP_WIDTH - 76;
        }
        room -= width;
        row.add_child(wordButton(words, run, style));
    }
    return rows;
}

/** What the frame lets this notice decide here, or null. */
export function approveOf(notice) {
    const a = notice?.approve;
    if (!a || typeof a !== 'object')
        return null;
    return ['request', 'title', 'text', 'yes', 'no']
        .every(k => text(a[k]).length > 0) ? a : null;
}

// What leaves, whole: long, it scrolls in its box.
function approveBox(approve) {
    const words = label(approve.text, 'bp-core-approve-text');
    const box = new St.BoxLayout({x_expand: true});
    box.layout_manager.orientation = Clutter.Orientation.VERTICAL;
    box.add_child(words);
    const scroll = new St.ScrollView({
        style_class: 'bp-core-approve', x_expand: true,
        hscrollbar_policy: St.PolicyType.NEVER,
        overlay_scrollbars: false,
    });
    scroll.set_child(box);
    // A view that scrolls asks for no height of its own.
    const width = POP_WIDTH - 104;
    scroll.connect('notify::mapped', () => {
        if (!scroll.mapped)
            return;
        const [, tall] = words.get_preferred_height(width);
        scroll.height = Math.min(APPROVE_HEIGHT, Math.ceil(tall) + 18);
    });
    return scroll;
}

// One notice: its sign, what it is, and what can be done about it.
function noticeRow(notice, words, send, decide) {
    const born = GLib.get_monotonic_time();
    const approve = approveOf(notice);
    const kind = GLYPHS[notice.kind] ? notice.kind : 'done';
    const accent = accentOf(TONES[kind]);
    const row = new St.BoxLayout({style_class: 'bp-core-notice', x_expand: true});
    const sign = new St.Bin({
        style_class: 'bp-core-sign',
        style: `border-color: ${accent};`,
        y_align: Clutter.ActorAlign.START,
        child: glyphOf(GLYPHS[kind], [...rgb(accent), 1]),
    });
    row.add_child(sign);
    const body = new St.BoxLayout({x_expand: true, style_class: 'bp-core-notice-body'});
    body.layout_manager.orientation = Clutter.Orientation.VERTICAL;
    row.add_child(body);
    body.add_child(label(text(notice.head), 'bp-core-head', false));
    body.add_child(label(text(notice.title), 'bp-core-title'));
    if (approve) {
        body.add_child(approveBox(approve));
        if (text(approve.note).length > 0)
            body.add_child(label(approve.note, 'bp-core-note'));
    }
    if (text(notice.detail).length > 0)
        body.add_child(label(text(notice.detail), 'bp-core-detail'));

    const buttons = [];
    const request = text(notice.request);
    const options = request.length > 0
        ? list(notice.options).filter(o => text(o).length > 0) : [];
    if (approve) {
        for (const [word, yes, style] of [
            [approve.yes, true, 'bp-core-choice bp-core-first'],
            [approve.no, false, 'bp-core-choice'],
        ]) {
            buttons.push([word, () => {
                if (GLib.get_monotonic_time() - born >= ARM_US)
                    decide(approve, yes);
            }, style]);
        }
    }
    for (const option of options) {
        buttons.push([option, () => send('coreAnswer', {request, option}),
            'bp-core-choice']);
    }
    if (text(notice.act).length > 0) {
        buttons.push([notice.act,
            () => send('coreOpenNotice', {id: notice.id}),
            !approve && options.length === 0 && notice.kind === 'ask'
                ? 'bp-core-choice bp-core-first' : 'bp-core-choice']);
    }
    body.add_child(buttonRows(buttons));
    if (notice.kind !== 'ask') {
        const read = iconButton('tick', () => send('coreRead', {id: notice.id}),
            'bp-core-small');
        read.y_align = Clutter.ActorAlign.START;
        read.accessible_name = text(words.read);
        row.add_child(read);
    }
    return row;
}

function rgb(hex) {
    const n = parseInt(hex.slice(1), 16);
    return [((n >> 16) & 255) / 255, ((n >> 8) & 255) / 255, (n & 255) / 255];
}

export class CorePanel {
    // `quiet` and `setQuiet`: whether new notices pop up, remembered by the
    // Core with its place.
    constructor({send, decide, quiet, setQuiet}) {
        this._send = send;
        this._decide = decide;
        this._quiet = quiet;
        this._setQuiet = setQuiet;
        this._view = 'notices';
        this._frame = null;

        this.actor = new St.BoxLayout({
            style_class: 'bp-core-panel', visible: false, reactive: true,
            width: PANEL_WIDTH,
        });
        this.actor.layout_manager.orientation = Clutter.Orientation.VERTICAL;

        const head = new St.BoxLayout({style_class: 'bp-core-row'});
        this._title = label('', 'bp-core-heading', false);
        this._title.y_align = Clutter.ActorAlign.CENTER;
        head.add_child(this._title);
        this._readAll = iconButton('tick', () => this._send('coreRead'));
        this._bell = iconButton('bell', () => {
            this._setQuiet(!this._quiet());
            this._fill();
        });
        this._switch = iconButton('chat', () =>
            this.show(this._view === 'notices' ? 'talk' : 'notices'));
        for (const b of [this._readAll, this._bell, this._switch])
            head.add_child(b);
        this.actor.add_child(head);

        this._scroll = new St.ScrollView({
            x_expand: true, y_expand: true,
            hscrollbar_policy: St.PolicyType.NEVER,
            overlay_scrollbars: true,
        });
        this._body = new St.BoxLayout({x_expand: true, style_class: 'bp-core-list'});
        this._body.layout_manager.orientation = Clutter.Orientation.VERTICAL;
        this._scroll.set_child(this._body);
        this.actor.add_child(this._scroll);

        this._said = label('', 'bp-core-said');
        this.actor.add_child(this._said);

        this._make = new St.BoxLayout({style_class: 'bp-core-row'});
        this._makers = {
            project: () => this._send('coreNewProject'),
            newChat: () => this._send('coreNewChat'),
            work: () => this._send('openRoute', {route: '/agent-runs', show: true}),
        };
        this._makeButtons = {};
        for (const [id, run] of Object.entries(this._makers)) {
            const b = wordButton('', run, 'bp-core-choice bp-core-make');
            b.x_expand = true;
            this._make.add_child(b);
            this._makeButtons[id] = b;
        }
        this.actor.add_child(this._make);

        const field = new St.BoxLayout({style_class: 'bp-core-field'});
        this._mic = iconButton('talk', () => {
            this.show('talk');
            this._send('coreTalk');
        });
        this.entry = new St.Entry({
            style_class: 'bp-core-entry', x_expand: true, can_focus: true,
            y_align: Clutter.ActorAlign.CENTER,
        });
        // The runner takes 16 KB for one action.
        this.entry.clutter_text.max_length = 4000;
        this.entry.clutter_text.connect('activate', () => this._write());
        // In the shell a click alone gives the field no keyboard.
        this.entry.clutter_text.connect('button-press-event', () => {
            this.entry.grab_key_focus();
            return Clutter.EVENT_PROPAGATE;
        });
        this.entry.clutter_text.connect('key-press-event', (_a, event) => {
            if (event.get_key_symbol() !== Clutter.KEY_Escape)
                return Clutter.EVENT_PROPAGATE;
            this.letGo();
            return Clutter.EVENT_STOP;
        });
        this._go = iconButton('send', () => {
            if (this._busy)
                this._send('coreStop');
            else
                this._write();
        }, 'bp-core-button bp-core-go');
        for (const w of [this._mic, this.entry, this._go])
            field.add_child(w);
        this.actor.add_child(field);
    }

    get height() {
        return PANEL_HEIGHT;
    }

    /** Give the keyboard back to the windows. */
    letGo() {
        if (this.actor.contains(global.stage.get_key_focus()))
            global.stage.set_key_focus(null);
    }

    show(view) {
        this._view = view;
        this._key = null;
        this._fill();
    }

    focus() {
        this.entry.grab_key_focus();
    }

    setFrame(frame) {
        this._frame = frame;
        if (frame)
            this._fill();
    }

    _write() {
        const words = this.entry.text.trim();
        if (words.length === 0)
            return;
        this._send('coreSay', {text: words});
        this.entry.text = '';
        this.show('talk');
    }

    _fill() {
        const frame = this._frame;
        if (!frame)
            return;
        const words = wordsOf(frame);
        const talk = this._view === 'talk';
        const notices = noticesOf(frame);
        this._busy = ['thinking', 'speaking', 'listening'].includes(frame.mood);
        setGlyph(this._go, this._busy ? 'stop' : 'send');
        this._go.accessible_name = text(this._busy ? words.stop : words.send);
        this._mic.accessible_name = text(words.talk);
        this.entry.hint_text = this._busy ? text(frame.label) : text(words.hint);
        this._title.text = text(talk ? words.with : words.notices);
        setGlyph(this._switch, talk ? 'list' : 'chat');
        this._switch.accessible_name = text(talk ? words.notices : words.with);
        setGlyph(this._bell, this._quiet() ? 'bellOff' : 'bell');
        this._bell.accessible_name =
            text(this._quiet() ? words.unmute : words.mute);
        this._bell.visible = !talk;
        this._readAll.visible = !talk && notices.some(n => n.kind !== 'ask');
        this._readAll.accessible_name = text(words.readAll);
        this._make.visible = !talk;
        for (const [id, b] of Object.entries(this._makeButtons))
            b.child.text = b.accessible_name = text(words[id]);

        const lines = list(frame.talk).filter(l => text(l?.text).length > 0);
        const caption = text(frame.caption);
        // Said, and not already in the conversation above.
        this._said.text = caption;
        this._said.visible = caption.length > 0 &&
            !(talk && lines.some(l => l.text.startsWith(caption.slice(0, 40))));

        const key = JSON.stringify(talk ? ['t', lines] : ['n', notices, words]);
        if (key === this._key)
            return;
        this._key = key;
        // A button about to go away must not keep the keyboard.
        if (this._body.contains(global.stage.get_key_focus()))
            this.letGo();
        this._body.destroy_all_children();
        if (talk)
            this._fillTalk(lines, words);
        else
            this._fillNotices(notices, words);
    }

    _fillNotices(notices, words) {
        if (notices.length === 0) {
            this._body.add_child(label(text(words.none), 'bp-core-none'));
            return;
        }
        for (const [heading, some] of [
            [words.waiting, notices.filter(n => n.kind === 'ask')],
            [words.news, notices.filter(n => n.kind !== 'ask')],
        ]) {
            if (some.length === 0)
                continue;
            this._body.add_child(label(text(heading), 'bp-core-section', false));
            for (const n of some)
                this._body.add_child(noticeRow(n, words, this._send, this._decide));
        }
    }

    _fillTalk(lines, words) {
        if (lines.length === 0) {
            this._body.add_child(label(text(words.silence), 'bp-core-none'));
            return;
        }
        for (const line of lines) {
            const bubble = label(line.text,
                line.you ? 'bp-core-line bp-core-you' : 'bp-core-line bp-core-it');
            bubble.x_expand = false;
            const row = new St.Bin({
                x_expand: true, child: bubble,
                x_align: line.you ? Clutter.ActorAlign.END : Clutter.ActorAlign.START,
                style_class: line.you ? 'bp-core-from-you' : 'bp-core-from-it',
            });
            this._body.add_child(row);
        }
        // The last words are the ones to read.
        const bar = this._scroll.vadjustment;
        const id = bar.connect('changed', () => {
            bar.disconnect(id);
            bar.value = Math.max(0, bar.upper - bar.page_size);
        });
    }

    destroy() {
        this.letGo();
        this.actor.destroy();
    }
}

/** The card of one new notice, beside the closed Core. */
export function popCard(notice, frame, {send, decide, later}) {
    const card = new St.Bin({
        style_class: 'bp-core-panel bp-core-pop', reactive: true,
        width: POP_WIDTH,
    });
    const words = wordsOf(frame);
    const row = noticeRow(notice, words, send, decide);
    // One that waits for a yes stays until it is answered: this puts it
    // aside, in the panel.
    if (approveOf(notice)) {
        const aside = iconButton('close', later, 'bp-core-small');
        aside.y_align = Clutter.ActorAlign.START;
        aside.accessible_name = text(words.later);
        row.add_child(aside);
    }
    card.set_child(row);
    return card;
}
