// The project history drawn to PNG, to compare with the approved mockups
// in docs/superpowers/specs/assets/2026-11-10-project-history/.
//
//   mkdir -p /abs/folder && HISTORY_PNG=/abs/folder \
//     flutter test test/features/dashboard/history/history_png_test.dart
//
// Without HISTORY_PNG the group is skipped. Files: card.png, history.png,
// diff.png, trial.png.

import 'dart:io';
import 'dart:ui' as ui;

import 'package:brainiac_plus/core/git_history/diff_model.dart';
import 'package:brainiac_plus/core/git_history/history_reader.dart';
import 'package:brainiac_plus/core/git_history/time_travel_state.dart';
import 'package:brainiac_plus/core/theme/app_theme.dart';
import 'package:brainiac_plus/features/dashboard/history/project_history_screen.dart';
import 'package:brainiac_plus/features/dashboard/history/widgets/compact_git_card.dart';
import 'package:brainiac_plus/features/dashboard/history/widgets/diff_view.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/hud_panel.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/hud_theme.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../dashboard_png.dart' show loadDashboardPngFonts;
import 'history_fakes.dart';

final _now = DateTime.now();
String _sha(String s) => s.padRight(40, '0');

FakeReader _reader() => FakeReader(
  commits: [
    commit(
      'a3f9c21',
      'Menu: prezzi aggiornati',
      parents: ['b1'],
      agent: true,
      when: _now.subtract(const Duration(hours: 2)),
      refs: ['HEAD', 'main'],
    ),
    commit(
      'b1',
      'Sistemato il footer',
      parents: ['m1'],
      when: _now.subtract(const Duration(hours: 3)),
    ),
    commit(
      'm1',
      'Merge prova-menu',
      parents: ['d1', 'p1'],
      when: _now.subtract(const Duration(days: 1, hours: 1)),
    ),
    commit(
      'p1',
      'Nuova pagina menu',
      parents: ['d1'],
      agent: true,
      when: _now.subtract(const Duration(days: 1, hours: 3)),
      refs: ['prova-menu'],
    ),
    commit(
      'd1',
      'Logo e colori del Kit',
      parents: ['e1'],
      agent: true,
      when: _now.subtract(const Duration(days: 3)),
      refs: ['tag: v0.1'],
    ),
    commit('e1', 'Primo commit', when: _now.subtract(const Duration(days: 9))),
  ],
  changes: const [
    WorkingChange(
      path: 'lib/menu.dart',
      code: ' M',
      untracked: false,
      secret: false,
    ),
    WorkingChange(
      path: 'prezzi.json',
      code: ' M',
      untracked: false,
      secret: false,
    ),
  ],
  ahead: const AheadBehind(ahead: 2, behind: 0, upstream: 'origin/main'),
  stats: {
    _sha('a3f9c21'): const [
      FileStat(path: 'lib/menu.dart', added: 14, removed: 3),
      FileStat(path: 'prezzi.json', added: 22, removed: 0),
    ],
  },
  diffs: {
    '${_sha('a3f9c21')}:lib/menu.dart': parseUnifiedDiff(
      'diff --git a/lib/menu.dart b/lib/menu.dart\n--- a/lib/menu.dart\n'
      '+++ b/lib/menu.dart\n@@ -1,22 +1,22 @@ class Menu {\n'
      " import 'package:flutter/material.dart';\n"
      "-const prezzi = {'pizza': 8, 'birra': 5};\n"
      "+final prezzi = leggiPrezzi('prezzi.json');\n"
      '${List.generate(16, (i) => '   // riga uguale $i').join('\n')}\n'
      ' Widget build(BuildContext context) {\n'
      "-  return Text('Menu');\n"
      "+  return Text('Menu del giorno');\n"
      ' }\n',
    ).single,
  },
);

Future<void> _draw(
  WidgetTester t,
  String dir,
  String name,
  Size size,
  HistoryFakes f,
  Widget child,
) async {
  const frame = ValueKey('history.png');
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(
    ProviderScope(
      overrides: f.overrides,
      child: RepaintBoundary(
        key: frame,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: _theme(),
          darkTheme: _theme(),
          themeMode: ThemeMode.dark,
          home: child,
        ),
      ),
    ),
  );
  await t.pumpAndSettle();
  expect(t.takeException(), isNull);
  await t.runAsync(() async {
    final boundary = t.renderObject<RenderRepaintBoundary>(find.byKey(frame));
    final image = await boundary.toImage();
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    File('$dir/$name.png').writeAsBytesSync(bytes!.buffer.asUint8List());
  });
}

/// The app's dark theme with a glyph fallback: Linux's fontconfig gives
/// the real app ✦ ↑ ↓ ●, the test engine has no fallback of its own.
ThemeData _theme() {
  final t = AppTheme.darkTheme;
  return t.copyWith(
    textTheme: t.textTheme.apply(fontFamilyFallback: const ['GlyphFallback']),
  );
}

Future<void> _loadFallback() async {
  final loader = FontLoader('GlyphFallback');
  for (final f in const [
    '/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf',
    '/usr/share/fonts/truetype/noto/NotoSansSymbols2-Regular.ttf',
  ]) {
    if (File(f).existsSync()) {
      loader.addFont(
        Future.value(ByteData.sublistView(File(f).readAsBytesSync())),
      );
    }
  }
  await loader.load();
}

void main() {
  final dir = Platform.environment['HISTORY_PNG'];

  group('history PNG', () {
    setUpAll(() async {
      await loadDashboardPngFonts();
      await _loadFallback();
    });

    testWidgets('history', (t) async {
      await _draw(
        t,
        dir!,
        'history',
        const Size(1400, 860),
        HistoryFakes(reader: _reader()),
        const ProjectHistoryScreen(
          projectPath: kRoot,
          projectName: 'ferrostudio_roma',
        ),
      );
    });

    testWidgets('trial', (t) async {
      final f = HistoryFakes(reader: _reader())
        ..trial = TimeTravelState(
          branch: 'main',
          headSha: _sha('a3f9c21'),
          trialSha: _sha('d1'),
          at: _now,
        );
      await _draw(
        t,
        dir!,
        'trial',
        const Size(1400, 860),
        f,
        const ProjectHistoryScreen(
          projectPath: kRoot,
          projectName: 'ferrostudio_roma',
        ),
      );
    });

    testWidgets('diff', (t) async {
      await _draw(
        t,
        dir!,
        'diff',
        const Size(1400, 860),
        HistoryFakes(
          reader: _reader(),
          answer: 'Il prezzo non è più scritto nel codice.',
        ),
        DiffScreen(
          projectPath: kRoot,
          title: 'Menu: prezzi aggiornati',
          from: _sha('b1'),
          to: _sha('a3f9c21'),
          files: const [
            FileStat(path: 'lib/menu.dart', added: 14, removed: 3),
            FileStat(path: 'prezzi.json', added: 22, removed: 0),
          ],
          sha7: 'a3f9c21',
        ),
      );
    });

    testWidgets('card', (t) async {
      await _draw(
        t,
        dir!,
        'card',
        const Size(420, 620),
        HistoryFakes(reader: _reader()),
        Scaffold(
          backgroundColor: HudTheme.background,
          body: Padding(
            padding: const EdgeInsets.all(12),
            child: HudPanel(
              title: 'GIT',
              icon: Icons.commit,
              child: CompactGitCard(
                projectPath: kRoot,
                projectName: 'ferrostudio_roma',
                isRepo: true,
                onInit: () {},
              ),
            ),
          ),
        ),
      );
    });
  }, skip: dir == null ? 'set HISTORY_PNG=<folder> to draw them' : null);
}
