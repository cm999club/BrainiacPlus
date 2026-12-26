import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:brainiac_plus/core/theme/app_theme.dart';
import 'package:brainiac_plus/core/widgets/cosmic/cosmic_backdrop.dart';
import 'package:brainiac_plus/features/ai_assistant/models/ai_message.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_turn.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/message_bubble.dart';
import 'package:brainiac_plus/features/connections/google/results/google_box.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../support/png_fonts.dart';
import '../../../../support/precache_images.dart';
import 'hosted_answers.dart';

final _suite =
    (jsonDecode(
              File(
                'test/features/connections/google/results/suite_answers.json',
              ).readAsStringSync(),
            )
            as Map)
        .cast<String, String>();

/// A turn as the chat saves it: the question, one step, the answer.
List<AiMessage> _turn(String ask, String tool, String output, String answer) =>
    [
      userMessage(ask),
      assistantMessage(
        '**✓ usa** `$tool` · ${output.split('\n').length} righe\n'
        '```\n$output\n```',
        agentId: 'action',
        intent: 'action',
      ),
      assistantMessage(answer, agentId: 'action', intent: 'action'),
    ];

final _turns = {
  'calendar': _turn(
    'Che impegni ho lunedì?',
    'google/get_events',
    _suite['get_events.detailed']!,
    'Lunedì hai una **Riunione di progetto** alle 11:00, in Via Roma 1. '
        'La cena è stata annullata, e da mercoledì sei in ferie.',
  ),
  'gmail': _turn(
    'È arrivato il preventivo?',
    'google/search_gmail_messages',
    _suite['search_gmail_messages']!,
    'Sì, te l’ha mandato **Anna Neri** questa mattina.',
  ),
  'sheets': _turn(
    'Quanto ho speso a dicembre?',
    'google/read_sheet_values',
    _suite['read_sheet_values']!,
    'A dicembre hai speso **732,40 €**, quasi tutto per l’affitto.',
  ),
  'analytics': _turn(
    'Da dove arrivano le visite?',
    'google-analytics/run_report',
    const JsonEncoder.withIndent('  ').convert(analyticsReport.json),
    'Soprattutto dall’**Italia**: 812 persone.',
  ),
};

void main() {
  final folder = Platform.environment['GOOGLE_BOXES_PNG'];

  for (final MapEntry(key: name, value: turn) in _turns.entries) {
    testWidgets('$name: the box is under the answer', (tester) async {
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
                        for (final e in groupChat(turn, running: false))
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
      expect(find.byType(GoogleResultBox), findsOneWidget);
      if (folder == null) return;
      await precacheShownImages(tester);
      await tester.runAsync(() async {
        final box =
            key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        final image = await box.toImage(pixelRatio: 2);
        final data = await image.toByteData(format: ui.ImageByteFormat.png);
        File(
          '$folder/chat-$name.png',
        ).writeAsBytesSync(data!.buffer.asUint8List());
      });
    });
  }
}
