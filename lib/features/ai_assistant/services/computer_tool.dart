import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../../companion/hands/hands_client.dart';
import 'package:brainiac_plus/core/platform/user_home.dart';

/// Runs a program and gives back exit code and output; injectable for tests.
typedef ComputerProcessRunner =
    Future<({int code, String out})> Function(
      String executable,
      List<String> args, {
      String? workingDirectory,
      required Duration timeout,
    });

/// The chat agent's `computer` tool (spec 2026-12-16-core-companion-design):
/// the Core's hands on the desktop, **without the sandbox and without
/// asking** — the person's choice of 2026-12-14, behind the «Controllo del
/// PC» switch, off until they turn it on.
///
/// - `look`: the windows, and the elements inside the active one (AT-SPI,
///   read by a helper process), each with a ref;
/// - `focus` (`w:<id>`), `open` (an app by name);
/// - `click` (`e…` presses the element, `@x,y` a point of the screen),
///   `type`, `key` (`ctrl+s`), `scroll`;
/// - `shell`: one `bash -lc` command directly on the system.
///
/// What it answers goes to the model through `scrubOutgoing` (the
/// executor does it): free hands, but secrets still do not leave.
class ComputerToolHost {
  ComputerToolHost({
    required this.hands,
    required this.atspiHelper,
    ComputerProcessRunner? run,
    String? home,
  }) : _run = run ?? _runProcess,
       home = home ?? (userHomeDir() ?? '/');

  final Hands hands;

  /// `brainiac_atspi.py` of the bundle; null when it is not there.
  final String? atspiHelper;
  final ComputerProcessRunner _run;
  final String home;

  static const actions = {
    'look',
    'focus',
    'open',
    'click',
    'type',
    'key',
    'scroll',
    'shell',
  };

  static const shellTimeout = Duration(seconds: 120);
  static const helperTimeout = Duration(seconds: 10);
  static const maxOutput = 12000;

  /// The helper's path in a bundle: `<exe dir>/data/hands/brainiac_atspi.py`.
  static String? bundledHelper({String? executable}) {
    final path = p.join(
      p.dirname(executable ?? Platform.resolvedExecutable),
      'data',
      'hands',
      'brainiac_atspi.py',
    );
    return File(path).existsSync() ? path : null;
  }

  Future<({bool ok, String text})> run({
    required String action,
    String? ref,
    String? text,
  }) async {
    final a = action.trim().toLowerCase();
    if (!actions.contains(a)) {
      return (
        ok: false,
        text:
            'Unknown computer action «$action». Use one of: '
            '${actions.join(', ')}.',
      );
    }
    try {
      return switch (a) {
        'look' => await _look(),
        'focus' => await _focus(ref ?? text ?? ''),
        'open' => await _open(text ?? ref ?? ''),
        'click' => await _click(ref ?? '', text),
        'type' => await _type(ref, text ?? ''),
        'key' => await _key(text ?? ''),
        'scroll' => await _scroll(ref, text),
        _ => await _shell(text ?? ''),
      };
    } on HandsError catch (e) {
      return (ok: false, text: e.message);
    }
  }

  // ── reading ──────────────────────────────────────────────────────────

  Future<List<Map<String, Object?>>> _windows() async {
    final answer = await hands.call('windows');
    final list = answer['windows'];
    if (list is! List) return const [];
    return [
      for (final w in list)
        if (w is Map) w.cast<String, Object?>(),
    ];
  }

  Map<String, Object?>? _focused(List<Map<String, Object?>> windows) {
    for (final w in windows) {
      if (w['focused'] == true) return w;
    }
    return null;
  }

  Future<({bool ok, String text})> _look() async {
    final windows = await _windows();
    final b = StringBuffer('WINDOWS (w:<id> for focus):\n');
    for (final w in windows) {
      final f = w['frame'];
      final box = f is Map
          ? ' at ${f['x']},${f['y']} ${f['width']}×${f['height']}'
          : '';
      b.writeln(
        '  w:${w['id']}${w['focused'] == true ? ' [focused]' : ''}'
        '${w['minimized'] == true ? ' [minimized]' : ''} '
        '${w['app']} — ${w['title']}$box',
      );
    }
    if (windows.isEmpty) b.writeln('  (none)');
    final focused = _focused(windows);
    if (focused == null) {
      b.writeln('No window has the focus: focus one, then look again.');
      return (ok: true, text: b.toString());
    }
    final tree = await _helper('tree', focused);
    final nodes = tree['nodes'];
    if (tree['error'] != null || nodes is! List) {
      b.writeln(
        'Inside «${focused['title']}»: ${tree['error'] ?? 'nothing readable'}'
        ' — use @x,y clicks and key.',
      );
      return (ok: true, text: b.toString());
    }
    b.writeln(
      'INSIDE «${focused['title']}» (e… refs; box is relative to the '
      'window):',
    );
    for (final n in nodes) {
      if (n is! Map) continue;
      final box = n['box'];
      final where = box is Map
          ? ' (${box['x']},${box['y']} ${box['width']}×${box['height']})'
          : '';
      final states = n['states'] is List
          ? ' [${(n['states'] as List).join(', ')}]'
          : '';
      final acts = n['actions'] is List && (n['actions'] as List).isNotEmpty
          ? ' {${(n['actions'] as List).join(', ')}}'
          : '';
      final value = n['text'] is String ? ' = «${n['text']}»' : '';
      b.writeln(
        '  ${n['ref']} ${n['role']} «${n['name']}»$value$states$acts$where',
      );
    }
    return (ok: true, text: _cut(b.toString()));
  }

  Future<Map<String, Object?>> _helper(
    String command,
    Map<String, Object?> window, {
    List<String> extra = const [],
  }) async {
    final helper = atspiHelper;
    if (helper == null) {
      return {'error': 'the accessibility helper is not in this build'};
    }
    final r = await _run('/usr/bin/python3', [
      '-I',
      helper,
      command,
      '--pid',
      '${window['pid']}',
      '--title',
      '${window['title'] ?? ''}',
      ...extra,
    ], timeout: helperTimeout);
    if (r.code == -9) return {'error': 'the window did not answer in time'};
    try {
      final decoded = jsonDecode(r.out.trim().split('\n').last);
      if (decoded is Map) return decoded.cast<String, Object?>();
    } on FormatException {
      // below
    }
    return {'error': 'unreadable answer from the accessibility helper'};
  }

  // ── acting ───────────────────────────────────────────────────────────

  Future<({bool ok, String text})> _focus(String ref) async {
    final id = int.tryParse(ref.trim().replaceFirst('w:', ''));
    if (id == null) return (ok: false, text: 'focus needs ref "w:<id>".');
    final r = await hands.call('focus', {'id': id});
    return (ok: true, text: 'Focused «${r['title']}».');
  }

  Future<({bool ok, String text})> _open(String name) async {
    if (name.trim().isEmpty) {
      return (ok: false, text: 'open needs the app name in "text".');
    }
    final r = await hands.call('open', {'name': name.trim()});
    return (ok: true, text: 'Opened ${r['app']}. Look again in a moment.');
  }

  static ({int x, int y})? _point(String ref) {
    final m = RegExp(r'^@\s*(-?\d+)\s*,\s*(-?\d+)$').firstMatch(ref.trim());
    if (m == null) return null;
    return (x: int.parse(m.group(1)!), y: int.parse(m.group(2)!));
  }

  Future<({bool ok, String text})> _click(String ref, String? how) async {
    final mode = (how ?? '').trim().toLowerCase();
    final button = mode == 'right' ? 'right' : 'left';
    final count = mode == 'double' ? 2 : 1;
    final point = _point(ref);
    if (point != null) {
      await hands.call('click', {
        'x': point.x,
        'y': point.y,
        'button': button,
        'count': count,
      });
      return (ok: true, text: 'Clicked at ${point.x},${point.y}.');
    }
    if (!ref.trim().startsWith('e')) {
      return (
        ok: false,
        text: 'click needs ref "e…" (from look) or "@x,y" (screen pixels).',
      );
    }
    final windows = await _windows();
    final focused = _focused(windows);
    if (focused == null) {
      return (ok: false, text: 'No focused window: look again.');
    }
    if (button == 'left' && count == 1) {
      final r = await _helper('act', focused, extra: ['--ref', ref.trim()]);
      if (r['ok'] == true) return (ok: true, text: 'Pressed $ref.');
    }
    // No action to press (or a right/double click): its position.
    final e = await _helper('extents', focused, extra: ['--ref', ref.trim()]);
    final box = e['box'];
    final origin = focused['buffer'] ?? focused['frame'];
    if (box is! Map || origin is! Map) {
      return (ok: false, text: '${e['error'] ?? 'No position for $ref.'}');
    }
    final x =
        (origin['x'] as num) + (box['x'] as num) + (box['width'] as num) / 2;
    final y =
        (origin['y'] as num) + (box['y'] as num) + (box['height'] as num) / 2;
    await hands.call('click', {
      'x': x.round(),
      'y': y.round(),
      'button': button,
      'count': count,
    });
    return (ok: true, text: 'Clicked $ref at ${x.round()},${y.round()}.');
  }

  Future<({bool ok, String text})> _type(String? ref, String text) async {
    if (text.isEmpty) return (ok: false, text: 'type needs "text".');
    final r = ref?.trim() ?? '';
    if (r.startsWith('e')) {
      final focused = _focused(await _windows());
      if (focused != null) {
        final set = await _helper(
          'set-text',
          focused,
          extra: ['--ref', r, '--text', text],
        );
        if (set['ok'] == true) return (ok: true, text: 'Filled $r.');
      }
    }
    final t = await hands.call('type', {'text': text});
    return (ok: true, text: 'Typed ${t['typed']} characters.');
  }

  Future<({bool ok, String text})> _key(String combo) async {
    if (combo.trim().isEmpty) {
      return (ok: false, text: 'key needs "text", like "ctrl+s".');
    }
    await hands.call('key', {'combo': combo.trim()});
    return (ok: true, text: 'Pressed ${combo.trim()}.');
  }

  Future<({bool ok, String text})> _scroll(String? ref, String? text) async {
    final words = (text ?? 'down').trim().toLowerCase().split(RegExp(r'\s+'));
    final point = ref == null ? null : _point(ref);
    await hands.call('scroll', {
      'direction': words.first,
      if (words.length > 1) 'amount': int.tryParse(words[1]) ?? 3,
      if (point != null) 'x': point.x,
      if (point != null) 'y': point.y,
    });
    return (ok: true, text: 'Scrolled ${words.first}.');
  }

  Future<({bool ok, String text})> _shell(String command) async {
    if (command.trim().isEmpty) {
      return (ok: false, text: 'shell needs the command in "text".');
    }
    if (hands.paused) {
      return (
        ok: false,
        text: 'Stopped by the user (Super+Esc): do not retry; tell the user.',
      );
    }
    final r = await _run(
      '/bin/bash',
      ['-lc', command],
      workingDirectory: home,
      timeout: shellTimeout,
    );
    final head = r.code == -9
        ? 'Timed out after ${shellTimeout.inSeconds} s (killed).'
        : 'Exit code ${r.code}.';
    return (ok: r.code == 0, text: _cut('$head\n${r.out}'));
  }

  static String _cut(String s) => s.length <= maxOutput
      ? s
      : '${s.substring(0, maxOutput)}\n… (${s.length - maxOutput} more '
            'characters cut)';
}

Future<({int code, String out})> _runProcess(
  String executable,
  List<String> args, {
  String? workingDirectory,
  required Duration timeout,
}) async {
  final process = await Process.start(
    executable,
    args,
    workingDirectory: workingDirectory,
  );
  final out = StringBuffer();
  final done = Completer<void>();
  var pending = 2;
  void finished() {
    if (--pending == 0) done.complete();
  }

  process.stdout
      .transform(const Utf8Decoder(allowMalformed: true))
      .listen(out.write, onDone: finished);
  process.stderr
      .transform(const Utf8Decoder(allowMalformed: true))
      .listen(out.write, onDone: finished);
  final code = await process.exitCode.timeout(
    timeout,
    onTimeout: () {
      process.kill(ProcessSignal.sigkill);
      return -9;
    },
  );
  await done.future.timeout(const Duration(seconds: 2), onTimeout: () {});
  return (code: code, out: out.toString());
}
