import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:brainiac_plus/features/ai_assistant/knowledge/agent_run_info.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/knowledge_graph.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/knowledge_graph_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_activity.dart';
import 'package:brainiac_plus/features/ai_assistant/screens/agent_runs_screen.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/chat_view_prefs.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/neural_dashboard.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

// F7 spec §7 (commit 9): the run detail says how a run found its way
// («Ricognizione», under «Passi»), and the live activity counts its looks
// at the code map. With F7_PNG_DIR set, the tests also write PNGs of the
// real widgets there, with real fonts.

/// The spec's line, as the screen says it: what is in parentheses held
/// together by no-break spaces.
final _line = _held(
  'mappa ×2 · 5 letture (14 mila caratteri) · 3 ricerche · 6 risposte '
  'del modello (1 min 40 s)',
);

/// [s] with the spaces inside its parentheses made no-break.
String _held(String s) => s.replaceAllMapped(
  RegExp(r'\(([^)]*)\)'),
  (m) => '(${m[1]!.replaceAll(' ', '\u00A0')})',
);

const _sizes = [Size(800, 600), Size(1366, 768)];

/// Seeds the graph controller with a fixed graph and no persistence.
class _Seeded extends KnowledgeGraphController {
  _Seeded(KnowledgeGraph graph) : super() {
    state = graph;
  }
}

/// A plan on bp that looked at the map, and a run recorded before the
/// orientation was kept (prompts invented).
KnowledgeGraph _memory() {
  final at = DateTime.utc(2026, 10, 13, 9, 30);
  return KnowledgeGraph()
    ..upsertNode(
      GraphNode(
        id: 'task:map',
        type: NodeType.task,
        label: 'trova dove si svuota il carrello',
        props: {
          'outcome': 'completed',
          'verdict': 'passed',
          'stopCode': 'done',
          'startedAt': at.toIso8601String(),
          'durationMs': '163000',
          'iterations': '6',
          'steps': '6',
          'failedSteps': '0',
          'source': 'inline',
          'planMode': 'true',
          'project': '/home/u/sviluppo/bp',
          ...const RunOrientation(
            mapCalls: 2,
            readCalls: 5,
            readChars: 14000,
            searchCalls: 3,
            modelTurns: 6,
            modelMs: 100000,
          ).toProps(),
        },
      ),
    )
    ..upsertNode(
      GraphNode(
        id: 'task:old',
        type: NodeType.task,
        label: 'una run di prima',
        props: {
          'outcome': 'completed',
          'startedAt': at.subtract(const Duration(days: 2)).toIso8601String(),
          'durationMs': '40000',
          'steps': '3',
          'failedSteps': '0',
        },
      ),
    );
}

final _frame = GlobalKey();

Widget _runs() => RepaintBoundary(
  key: _frame,
  child: ProviderScope(
    overrides: [
      knowledgeGraphProvider.overrideWith((ref) => _Seeded(_memory())),
    ],
    child: const MaterialApp(home: AgentRunsScreen()),
  ),
);

Widget _dashboard(AgentActivity activity) => RepaintBoundary(
  key: _frame,
  child: ProviderScope(
    overrides: [
      runDetailsOpenProvider.overrideWith(
        (ref) => RunDetailsNotifier(open: true),
      ),
    ],
    child: MaterialApp(
      theme: ThemeData.dark(),
      home: Scaffold(
        backgroundColor: const Color(0xFF0B0E12),
        body: Center(
          child: SizedBox(
            width: 560,
            child: NeuralDashboard(activity: activity),
          ),
        ),
      ),
    ),
  ),
);

void _sized(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

/// The PNG of what is on screen, when F7_PNG_DIR asks for it.
Future<void> _png(WidgetTester tester, String name) async {
  final dir = Platform.environment['F7_PNG_DIR'];
  if (dir == null) return;
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(_frame),
  );
  await tester.runAsync(() async {
    final image = await boundary.toImage();
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    File('$dir/$name.png').writeAsBytesSync(bytes!.buffer.asUint8List());
  });
}

/// Real fonts for the PNGs: the text in DejaVu Sans, the icons from the
/// app's font manifest. Only with F7_PNG_DIR: the gate keeps the test font.
Future<void> _realFonts() async {
  if (Platform.environment['F7_PNG_DIR'] == null) return;
  for (final (family, file) in const [
    ('Roboto', 'DejaVuSans.ttf'),
    ('Roboto', 'DejaVuSans-Bold.ttf'),
    ('monospace', 'DejaVuSansMono.ttf'),
  ]) {
    final path = '/usr/share/fonts/truetype/dejavu/$file';
    if (!File(path).existsSync()) continue;
    await (FontLoader(family)..addFont(
          Future.value(ByteData.sublistView(File(path).readAsBytesSync())),
        ))
        .load();
  }
  final manifest =
      jsonDecode(await rootBundle.loadString('FontManifest.json')) as List;
  for (final entry in manifest.cast<Map<String, Object?>>()) {
    final loader = FontLoader(entry['family']! as String);
    for (final font in (entry['fonts']! as List).cast<Map>()) {
      loader.addFont(rootBundle.load(font['asset'] as String));
    }
    await loader.load();
  }
}

void main() {
  setUpAll(_realFonts);

  group('orientationLine', () {
    test('the spec\'s line', () {
      expect(
        orientationLine(
          const RunOrientation(
            mapCalls: 2,
            readCalls: 5,
            readChars: 14000,
            searchCalls: 3,
            modelTurns: 6,
            modelMs: 100000,
          ),
        ),
        _line,
      );
    });

    test('one of each, the zeros left out', () {
      expect(
        orientationLine(
          const RunOrientation(
            readCalls: 1,
            readChars: 850,
            listDirCalls: 1,
            modelTurns: 1,
            modelMs: 2400,
          ),
        ),
        _held(
          '1 lettura (850 caratteri) · 1 cartella elencata · 1 risposta del '
          'modello (2 s)',
        ),
      );
      expect(
        orientationLine(
          const RunOrientation(
            readCalls: 2,
            searchCalls: 1,
            listDirCalls: 3,
            modelTurns: 2,
            modelMs: 61000,
          ),
        ),
        _held(
          '2 letture · 1 ricerca · 3 cartelle elencate · 2 risposte del '
          'modello (1 min 1 s)',
        ),
      );
    });

    test('characters as they are said', () {
      expect(formatChars(1), '1 carattere');
      expect(formatChars(999), '999 caratteri');
      expect(formatChars(1000), 'mille caratteri');
      expect(formatChars(3840), '3,8 mila caratteri');
      expect(formatChars(14000), '14 mila caratteri');
      expect(formatChars(999600), '1 milione di caratteri');
      expect(formatChars(2350000), '2,4 milioni di caratteri');
    });

    test('never «run» nor «passi» (F4 spec §5.8)', () {
      for (final o in const [
        RunOrientation(),
        RunOrientation(mapCalls: 1, readCalls: 1, modelTurns: 1),
        RunOrientation(
          mapCalls: 4,
          readCalls: 30,
          readChars: 240000,
          searchCalls: 9,
          listDirCalls: 8,
          modelTurns: 40,
          modelMs: 1800000,
        ),
      ]) {
        expect(
          orientationLine(o),
          isNot(matches(RegExp(r'\b(run|passi)\b', caseSensitive: false))),
        );
      }
    });
  });

  group('the run detail', () {
    for (final size in _sizes) {
      final name = '${size.width.toInt()}x${size.height.toInt()}';
      testWidgets('«Ricognizione» under «Passi», whole, at $name', (
        tester,
      ) async {
        _sized(tester, size);
        await tester.pumpWidget(_runs());
        await tester.tap(find.text('trova dove si svuota il carrello'));
        await tester.pumpAndSettle();

        final row = find.byKey(const ValueKey('runSheet.orientation'));
        await tester.ensureVisible(row);
        await tester.pumpAndSettle();
        expect(row, findsOneWidget);
        expect(
          find.descendant(of: row, matching: find.text('Ricognizione')),
          findsOneWidget,
        );
        final text = find.descendant(of: row, matching: find.text(_line));
        expect(text, findsOneWidget);
        expect(
          tester.getTopLeft(row).dy,
          greaterThan(tester.getTopLeft(find.text('Passi')).dy),
        );
        // Whole: wrapped, never cut, inside the sheet.
        final para = tester.renderObject<RenderParagraph>(text);
        expect(para.didExceedMaxLines, isFalse);
        expect(tester.getBottomRight(text).dx, lessThanOrEqualTo(size.width));
        expect(tester.takeException(), isNull);
        await _png(tester, 'run_detail_$name');
      });
    }

    testWidgets('a run recorded before has no such row', (tester) async {
      await tester.pumpWidget(_runs());
      await tester.tap(find.text('una run di prima'));
      await tester.pumpAndSettle();
      expect(find.text('Passi'), findsOneWidget);
      expect(find.byKey(const ValueKey('runSheet.orientation')), findsNothing);
      expect(find.text('Ricognizione'), findsNothing);
    });
  });

  group('the live activity', () {
    for (final size in _sizes) {
      final name = '${size.width.toInt()}x${size.height.toInt()}';
      testWidgets('a map chip once the run looked at the map, at $name', (
        tester,
      ) async {
        _sized(tester, size);
        await tester.pumpWidget(
          _dashboard(
            AgentActivity(
              startedAt: DateTime.now(),
              phase: AgentPhase.thinking,
              stepCount: 3,
              filesRead: {'lib/data/repositories/cart_repository.dart'},
              mapLookups: 2,
              currentFile: 'lib/presentation/providers/cart_provider.dart',
            ),
          ),
        );
        await tester.pump();

        final chip = find.byKey(const ValueKey('activity.mapLookups'));
        expect(chip, findsOneWidget);
        expect(
          find.descendant(of: chip, matching: find.text('mappa ×2')),
          findsOneWidget,
        );
        final icon = tester.widget<Icon>(
          find.descendant(of: chip, matching: find.byType(Icon)),
        );
        expect(icon.icon, LucideIcons.map);
        // Next to «N letti».
        expect(
          tester.getTopLeft(chip).dx,
          greaterThan(tester.getTopLeft(find.text('1 letto')).dx),
        );
        expect(tester.takeException(), isNull);
        await _png(tester, 'activity_$name');
        await tester.pumpWidget(const SizedBox());
      });
    }

    testWidgets('no chip before the map is looked at', (tester) async {
      await tester.pumpWidget(
        _dashboard(AgentActivity(startedAt: DateTime.now(), stepCount: 1)),
      );
      await tester.pump();
      expect(find.byKey(const ValueKey('activity.mapLookups')), findsNothing);
      expect(find.textContaining('mappa'), findsNothing);
      await tester.pumpWidget(const SizedBox());
    });
  });
}
