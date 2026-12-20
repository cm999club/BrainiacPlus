// La chat «neon vetro» disegnata in PNG, per guardare quello che i test
// verificano: righe dei file, pannello agganciato, pannello staccato in
// modifica.
//
//   mkdir -p /abs/cartella && CHAT_PNG=/abs/cartella \
//     flutter test test/features/ai_assistant/artifacts/chat_png_test.dart
//
// Senza CHAT_PNG il gruppo si salta. `flutter test` disegna con Skia in
// software: non sono i pixel dell'app.
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:brainiac_plus/features/ai_assistant/services/chat_history_store.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_task_record.dart';
import 'package:brainiac_plus/features/ai_assistant/models/ai_message.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/chat_workspace.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import '../chat_send_harness.dart';

Future<void> _loadFonts() async {
  const fallback = [
    '/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf',
    '/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf',
  ];
  final files = fallback.where((f) => File(f).existsSync()).toList();
  for (final family in ['Roboto', 'FlutterTest', 'monospace']) {
    final loader = FontLoader(family);
    for (final f in files) {
      loader.addFont(
        Future.value(ByteData.sublistView(File(f).readAsBytesSync())),
      );
    }
    await loader.load();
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

AiMessage _m(String id, String role, String content, {AgentTaskRecord? task}) =>
    AiMessage(
      id: id,
      role: role,
      content: content,
      timestamp: DateTime(2026, 12, 5, 4, 10),
      agentId: role == 'user' ? null : 'ai_assistant',
      task: task,
    );

void main() {
  final dir = Platform.environment['CHAT_PNG'];

  group('chat PNG', skip: dir == null, () {
    setUpAll(_loadFonts);
    setUp(() => SharedPreferences.setMockInitialValues({}));

    testWidgets('righe, pannello agganciato e staccato', (tester) async {
      const scale = 1.0;
      const size = Size(1600, 1000);
      tester.view.physicalSize = size * scale;
      tester.view.devicePixelRatio = scale;
      addTearDown(tester.view.reset);

      final root = Directory.systemTemp.createTempSync('chat_png');
      final project = '${root.path}/rete7';
      File('$project/lib/game/ball.dart')
        ..createSync(recursive: true)
        ..writeAsStringSync(
          "import 'dart:ui';\n\n/// La palla del gioco.\nclass Ball {\n"
          '  Ball(this.position);\n\n  Offset position;\n'
          '  double speed = 240;\n\n  void move(double dt) {\n'
          '    position += Offset(speed * dt, 0);\n  }\n}\n',
        );
      File(
        '$project/README.md',
      ).writeAsStringSync('# Rete7\n\nUn gioco con una palla che rimbalza.\n');
      // Come la prima volta del harness: l'indice delle conversazioni.
      Directory('${root.path}/support').createSync();
      File(
        '${root.path}/support/${chatSessionsIndexFileName(project)}',
      ).writeAsStringSync(
        jsonEncode({
          'activeId': kSessionId,
          'sessions': [
            {
              'id': kSessionId,
              'title': 'Lancio e classe Ball',
              'createdAt': '2026-12-05T03:35:57.533764',
              'updatedAt': kStaleUpdatedAt,
            },
          ],
        }),
      );
      File('$project/pubspec.yaml').writeAsStringSync('name: rete7\n');
      final h = ChatHarness.create(
        root: root,
        seed: [
          _m('system', 'assistant', 'In ascolto su **rete7**.'),
          _m('u2', 'user', 'Cerca come fanno il rimbalzo gli altri giochi.'),
          _m(
            'a2',
            'assistant',
            [
              'Ho cercato sul web **rimbalzo palla 2D**:',
              for (var i = 1; i <= 14; i++)
                '$i. Risultato $i: un articolo sul rimbalzo elastico',
              '',
              'Il metodo più semplice: inverti la velocità sull\'asse '
                  'che tocca il bordo.',
            ].join('\n'),
          ),
          _m(
            'u1',
            'user',
            'Scrivimi un piano per il lancio e sistema la classe Ball.',
          ),
          _m(
            'a1',
            'assistant',
            'Ecco il piano, in un documento a parte:\n\n'
                '<artifact title="Piano di lancio" type="markdown">\n'
                '# Piano di lancio\n\n## Settimana 1\n- Beta chiusa\n'
                '- Video sul canale\n\n## Settimana 2\n- Beta aperta\n'
                '</artifact>\n\nE ho sistemato la classe `Ball`: ora si '
                'muove con `move(dt)`.',
            task: AgentTaskRecord(
              request: 'sistema Ball',
              digest: 'Done.',
              root: project,
              changed: const ['lib/game/ball.dart', 'README.md'],
            ),
          ),
        ],
      );
      addTearDown(() => root.deleteSync(recursive: true));

      Future<void> shoot(String name) async {
        await tester.pump(const Duration(milliseconds: 300));
        await tester.runAsync(() async {
          final boundary = tester.renderObject<RenderRepaintBoundary>(
            find.byKey(const ValueKey('chat.png')),
          );
          final image = await boundary.toImage(pixelRatio: 2);
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          File(
            p.join(dir!, 'chat-$name.png'),
          ).writeAsBytesSync(bytes!.buffer.asUint8List());
        });
      }

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: h.container,
          child: RepaintBoundary(
            key: const ValueKey('chat.png'),
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: ThemeData.dark(useMaterial3: true),
              locale: const Locale('it'),
              supportedLocales: AppLocalizations.supportedLocales,
              localizationsDelegates: const [
                AppLocalizations.delegate,
                ...GlobalMaterialLocalizations.delegates,
              ],
              home: const Scaffold(
                backgroundColor: Color(0xFF0B0717),
                body: ChatWorkspace(),
              ),
            ),
          ),
        ),
      );
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      await shoot('1-righe');

      await tester.tap(
        find.byKey(ValueKey('chat.file.$project/lib/game/ball.dart')),
      );
      await tester.pump(const Duration(milliseconds: 300));
      await shoot('2-agganciato');

      await tester.drag(
        find.byKey(const ValueKey('chatpanel.grip')),
        const Offset(-260, 90),
      );
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.byKey(const ValueKey('chatfile.mode')));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.enterText(
        find.byKey(const ValueKey('code.editor')),
        "import 'dart:ui';\n\n/// La palla del gioco.\nclass Ball {\n"
        '  Ball(this.position);\n\n  Offset position;\n'
        '  double speed = 320; // più veloce\n',
      );
      await shoot('3-staccato-in-modifica');
      // Chiuso il pannello: la vista compatta e la ricerca nella chat.
      await tester.tap(find.byKey(const ValueKey('chatpanel.dock')));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.byKey(const ValueKey('chat.view.compact')));
      await tester.pump(const Duration(milliseconds: 300));
      await shoot('4-compatta');
      await tester.tap(find.byKey(const ValueKey('chat.search.open')));
      await tester.pump();
      await tester.enterText(
        find.byKey(const ValueKey('chat.search.field')),
        'classe Ball',
      );
      await tester.pump(const Duration(milliseconds: 500));
      await shoot('5-ricerca');
      await tester.pumpWidget(const SizedBox());
      h.container.dispose();
      await tester.pump(const Duration(minutes: 2));
    });
  });
}
