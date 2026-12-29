// I box di WhatsApp, Instagram, database, web, GitHub e GitLab nella chat del
// computer. PNG:
//   APP_BOXES_PNG=<cartella> flutter test test/features/ai_assistant/tool_boxes/app_boxes_in_chat_test.dart
import 'dart:io';
import 'dart:ui' as ui;

import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:brainiac_plus/core/theme/app_theme.dart';
import 'package:brainiac_plus/core/widgets/cosmic/cosmic_backdrop.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_turn.dart';
import 'package:brainiac_plus/features/ai_assistant/tool_boxes/app_results.dart';
import 'package:brainiac_plus/features/ai_assistant/tool_boxes/app_tool_presenter.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/message_bubble.dart';
import 'package:brainiac_plus/features/connections/github_app_login.dart'
    show githubOpenUrlProvider;
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../../support/box_answers.dart';
import '../../../support/find_tooltip.dart';
import '../../../support/png_fonts.dart';
import '../../../support/precache_images.dart';

const _names = [
  'whatsapp',
  'conversazione',
  'whatsapp-inviato',
  'instagram',
  'instagram-ultimi',
  'database',
  'righe',
  'web',
  'github',
  'gitlab',
];

void main() {
  final folder = Platform.environment['APP_BOXES_PNG'];

  testWidgets('un post uscito senza il suo testo lo dice, e il testo resta '
      'tutto', (tester) async {
    tester.view.physicalSize = const Size(320, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final text = List.generate(9, (i) => 'Riga $i').join('\n');
    Uri? opened;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          githubOpenUrlProvider.overrideWithValue((url) async {
            opened = url;
            return true;
          }),
        ],
        child: MaterialApp(
          theme: AppTheme.darkTheme,
          home: Material(
            child: AppResultBox(
              IgPublished(
                account: 'casa.di.prova',
                file: 'un-nome-di-file-molto-lungo-che-non-ci-sta-mai.mp4',
                text: text,
                collaborators: const ['bottega_di_prova', 'officina_di_prova'],
                captionLost: true,
              ),
            ),
          ),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    expect(find.textContaining('senza il testo'), findsOneWidget);
    expect(tester.widget<Text>(find.text(text)).maxLines, isNull);
    // Instagram gave no address: the profile is where it can be seen.
    await tester.tap(findTooltip('Guarda il profilo'));
    expect('$opened', 'https://www.instagram.com/casa.di.prova/');
  });

  for (final name in _names) {
    testWidgets('$name: il box è sotto la risposta', (tester) async {
      final turn = kBoxTurns[name]!;
      if (folder != null) await tester.runAsync(loadPngFonts);
      tester.view.physicalSize = const Size(1640, 2400);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      final key = GlobalKey();
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: AppTheme.darkTheme,
            locale: const Locale('it'),
            localizationsDelegates: const [
              AppLocalizations.delegate,
              ...GlobalMaterialLocalizations.delegates,
            ],
            supportedLocales: AppLocalizations.supportedLocales,
            home: Align(
              alignment: Alignment.topCenter,
              child: RepaintBoundary(
                key: key,
                child: Material(
                  color: Neon.deep,
                  child: Padding(
                    padding: const EdgeInsets.all(20),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        for (final e in groupChat(
                          boxTurnMessages(turn),
                          running: false,
                        ))
                          MessageBubble(
                            message:
                                e.message ??
                                e.turn!.report ??
                                e.turn!.steps.last.message,
                            turn: e.turn,
                            onSpeak: () {},
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byType(AppResultBox), findsOneWidget);
      if (folder == null) return;
      await precacheShownImages(tester);
      await tester.runAsync(() async {
        final box =
            key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        final image = await box.toImage(pixelRatio: 2);
        final data = await image.toByteData(format: ui.ImageByteFormat.png);
        File(
          '$folder/box-$name.png',
        ).writeAsBytesSync(data!.buffer.asUint8List());
      });
    });
  }
}
