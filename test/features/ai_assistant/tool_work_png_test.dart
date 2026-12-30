// La card «al lavoro in un programma» disegnata in PNG, uno stato per volta.
//
//   mkdir -p /abs/cartella && TOOL_WORK_PNG=/abs/cartella \
//     [TOOL_WORK_IMAGE=/abs/immagine.png] [TOOL_WORK_ICONS=/abs/icone] \
//     flutter test test/features/ai_assistant/tool_work_png_test.dart
//
// Senza TOOL_WORK_PNG il gruppo si salta. I dati sono inventati.
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:brainiac_plus/core/theme/app_theme.dart';
import 'package:brainiac_plus/core/widgets/cosmic/cosmic_backdrop.dart';
import 'package:brainiac_plus/features/ai_assistant/tool_activity/document_marks.dart';
import 'package:brainiac_plus/features/ai_assistant/tool_activity/operation_words.dart';
import 'package:brainiac_plus/features/ai_assistant/tool_activity/tool_activity.dart';
import 'package:brainiac_plus/features/ai_assistant/tool_activity/tool_work_card.dart';
import 'package:brainiac_plus/features/craft_apps/craft_suite_provider.dart';
import 'package:brainiac_plus/features/craft_apps/craft_suite_service.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Future<void> _loadFonts() async {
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

class _Suite extends CraftSuiteController {
  _Suite(Map<String, String> icons) : super(CraftSuiteService()) {
    state = state.copyWith(icons: icons);
  }
}

var _id = 0;

ToolOperation _op(
  String tool,
  Map<String, Object?> args, {
  OperationPhase phase = OperationPhase.done,
  int? ms = 90,
  int since = 0,
  double? progress,
  String? note,
}) => ToolOperation(
  id: _id++,
  words: describeOperation(tool, args),
  phase: phase,
  startedAt: DateTime.now().subtract(Duration(seconds: since)),
  took: phase == OperationPhase.done || phase == OperationPhase.failed
      ? Duration(milliseconds: ms!)
      : null,
  progress: progress,
  note: note,
);

ToolOperation _draw(
  String id,
  Map<String, Object?> params, {
  OperationPhase phase = OperationPhase.done,
  int since = 0,
}) => _op(
  'command_run',
  {'id': id, 'params': params},
  phase: phase,
  since: since,
);

List<ToolOperation> _poster({OperationPhase last = OperationPhase.running}) => [
  _draw('file.new', {'width': 800, 'height': 500}),
  _draw('shape.rectangle', {'x': 0, 'y': 0, 'width': 800, 'height': 500}),
  _draw('paint.setFill', {'color': '#1e1b4b'}),
  _draw('shape.ellipse', {'x': 500, 'y': 70, 'width': 190, 'height': 190}),
  _draw('paint.setFill', {'color': '#fb923c'}),
  _draw('shape.polygon', {'cx': 250, 'cy': 420, 'radius': 230, 'sides': 3}),
  _draw('shape.star', {'cx': 160, 'cy': 110, 'radius1': 34}, phase: last),
];

void main() {
  final dir = Platform.environment['TOOL_WORK_PNG'];
  final picture = Platform.environment['TOOL_WORK_IMAGE'];
  final icons = Platform.environment['TOOL_WORK_ICONS'];

  group('tool work PNG', skip: dir == null, () {
    setUpAll(_loadFonts);
    final image = picture == null ? null : File(picture).readAsBytesSync();

    Future<void> shoot(
      WidgetTester tester,
      String name,
      ToolWork work, {
      bool live = true,
      bool open = false,
      double width = 820,
    }) async {
      tester.view.physicalSize = Size(width * 2, 2400);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      final key = GlobalKey();
      final tree = ProviderScope(
        overrides: [
          craftSuiteProvider.overrideWith(
            (ref) => _Suite({
              if (icons != null)
                for (final f in Directory(icons).listSync())
                  f.path.split('/').last.split('.').first: f.path,
            }),
          ),
        ],
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: AppTheme.darkTheme,
          home: Align(
            alignment: Alignment.topCenter,
            child: RepaintBoundary(
              key: key,
              child: Material(
                color: Neon.deep,
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: ToolWorkCard(work: work, live: live),
                ),
              ),
            ),
          ),
        ),
      );
      // Out of the test's own clock, or the files never finish loading.
      await tester.runAsync(() => tester.pumpWidget(tree));
      // The pictures decode outside the test's own clock.
      for (var i = 0; i < 3; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 120)),
        );
        await tester.pump(const Duration(milliseconds: 100));
      }
      if (open) {
        await tester.tap(find.byKey(const ValueKey('tool-work.toggle')));
        await tester.pump(const Duration(milliseconds: 300));
      }
      expect(tester.takeException(), isNull);
      await tester.runAsync(() async {
        final box =
            key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        final shot = await box.toImage(pixelRatio: 2);
        final bytes = await shot.toByteData(format: ui.ImageByteFormat.png);
        File('$dir/$name.png').writeAsBytesSync(bytes!.buffer.asUint8List());
        shot.dispose();
      });
      await tester.pumpWidget(const SizedBox());
    }

    ToolWork vector(
      List<ToolOperation> ops, {
      Uint8List? shown,
      List<WorkMark> marks = const [],
      WorkPlace place = WorkPlace.openWindow,
    }) => ToolWork(
      server: 'vectorcraft',
      operations: ops,
      image: shown,
      marks: marks,
      place: place,
    );

    testWidgets(
      'al lavoro',
      (t) => shoot(
        t,
        '1-al-lavoro',
        vector(
          _poster(),
          shown: image,
          // The triangle and the sun of the poster, 800 by 500.
          marks: const [
            WorkMark('Polygon', Rect.fromLTRB(.063, .38, .562, 1)),
            WorkMark('Ellipse', Rect.fromLTRB(.625, .14, .8625, .52)),
          ],
        ),
      ),
    );
    testWidgets(
      'aspetta il sì',
      (t) => shoot(
        t,
        '2-aspetta-il-si',
        ToolWork(
          server: 'blender',
          place: WorkPlace.openWindow,
          operations: [
            _op('get_scene_info', const {}, ms: 40),
            _op('execute_blender_code', const {
              'code':
                  'import bpy\nbpy.ops.mesh.primitive_cylinder_add(radius=.15)'
                  '\nbpy.ops.mesh.primitive_uv_sphere_add(radius=.5)',
            }, phase: OperationPhase.waiting),
          ],
        ),
      ),
    );
    testWidgets(
      'avanzamento',
      (t) => shoot(
        t,
        '3-avanzamento-dal-programma',
        ToolWork(
          server: 'filmcraft',
          place: WorkPlace.noWindow,
          operations: [
            _draw('file.importMedia', {'path': 'riprese/tramonto.mp4'}),
            _op(
              'command_run',
              const {
                'id': 'file.exportMedia',
                'params': {'path': 'exports/trailer.mp4'},
              },
              phase: OperationPhase.running,
              since: 23,
              progress: 0.62,
              note: '1488 / 2400',
            ),
          ],
        ),
      ),
    );
    testWidgets(
      'pensa',
      (t) => shoot(
        t,
        '4-pensa-al-prossimo-passo',
        vector(_poster(last: OperationPhase.done), shown: image),
      ),
    );
    testWidgets(
      'finito',
      (t) => shoot(
        t,
        '5-finito-chiuso',
        vector(_poster(last: OperationPhase.done), shown: image),
        live: false,
      ),
    );
    testWidgets(
      'finito aperto',
      (t) => shoot(
        t,
        '6-finito-aperto',
        vector(_poster(last: OperationPhase.done), shown: image),
        live: false,
        open: true,
      ),
    );
    testWidgets(
      'non riuscito',
      (t) => shoot(
        t,
        '7-errori-e-rifiuti',
        ToolWork(
          server: 'blender',
          place: WorkPlace.openWindow,
          operations: [
            _op(
              'execute_blender_code',
              const {'code': "# Sposto il lampione\nbpy.data.objects['Palo']"},
              phase: OperationPhase.failed,
              ms: 60,
            ),
            _op('execute_blender_code', const {
              'code': 'bpy.ops.object.delete()',
            }, phase: OperationPhase.refused),
          ],
        ),
        live: false,
        open: true,
      ),
    );
    testWidgets(
      'finito con errori',
      (t) => shoot(
        t,
        '11-finito-con-errori',
        vector([
          _draw('file.new', {'width': 800, 'height': 500}),
          _draw('shape.star', {
            'cx': 160,
            'cy': 110,
          }, phase: OperationPhase.failed),
          _draw('paint.setFill', {'color': '#fb923c'}),
        ]),
        live: false,
      ),
    );
    testWidgets(
      'fermato',
      (t) => shoot(
        t,
        '8-fermato',
        vector(_poster(last: OperationPhase.stopped)),
        live: false,
        open: true,
      ),
    );
    testWidgets(
      'altro MCP',
      (t) => shoot(
        t,
        '9-qualsiasi-mcp',
        ToolWork(
          server: 'my-notes',
          operations: [
            _op('search_notes', const {'query': 'riunione di marzo'}, ms: 420),
            _op(
              'create_note',
              const {'title': 'Riassunto della riunione'},
              phase: OperationPhase.running,
              since: 2,
            ),
          ],
        ),
      ),
    );
    testWidgets(
      'stretta',
      (t) =>
          shoot(t, '10-stretta', vector(_poster(), shown: image), width: 380),
    );
  });
}
