// Le approvazioni col loro aspetto: terminale, argomenti MCP, bolla di
// WhatsApp, testo del browser, rischio e pulsanti.
//
// PNG del prima e del dopo, su richiesta:
//   mkdir -p /abs/cartella && APPROVAL_PNG=/abs/cartella \
//     flutter test test/features/ai_assistant/widgets/chat/approval_look_view_test.dart
import 'dart:io';
import 'dart:ui' as ui;

import 'package:brainiac_plus/core/git_hosts/git_host.dart';
import 'package:brainiac_plus/core/git_hosts/publish_destination.dart';
import 'package:brainiac_plus/core/instagram/instagram_post.dart';
import 'package:brainiac_plus/core/instagram/instagram_store.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:brainiac_plus/core/theme/app_theme.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/interaction_broker_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/models/interaction.dart';
import 'package:brainiac_plus/features/ai_assistant/models/publish_ask.dart';
import 'package:brainiac_plus/features/ai_assistant/services/interaction_broker.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/approval_look_view.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/interaction_card.dart';
import 'package:brainiac_plus/features/connections/instagram/instagram_preview.dart';
import 'package:brainiac_plus/features/connections/instagram/instagram_providers.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../support/fake_instagram.dart';
import '../../../../support/png_fonts.dart';

const _command = InteractionRequest(
  id: 'ap-cmd',
  kind: InteractionKind.approval,
  title: 'eseguire «sudo rm -rf build/ && flutter clean»',
  detail: 'Cancella una cartella con i permessi di root.',
  look: InteractionLook(
    subject: InteractionSubject.command,
    risk: InteractionRisk.danger,
    label: 'Comando nel terminale',
    note: 'Cancella una cartella con i permessi di root.',
    code: 'sudo rm -rf build/ && flutter clean',
  ),
);

const _mcpArgs = '{"path":"/ws/conti.xlsx","sheet":"Marzo","rows":[1,2,3]}';
const _mcp = InteractionRequest(
  id: 'ap-mcp',
  kind: InteractionKind.approval,
  title: 'usare «open_workbook» di gridcraft (server non fidato)',
  detail: _mcpArgs,
  offerAlways: true,
  actionKind: 'mcp:gridcraft',
  look: InteractionLook(
    subject: InteractionSubject.mcp,
    label: 'Server MCP · gridcraft',
    note:
        'Il server non è fra quelli fidati: questi sono i dati che gli '
        'arrivano.',
    code: _mcpArgs,
  ),
);

const _whatsapp = InteractionRequest(
  id: 'ap-wa',
  kind: InteractionKind.approval,
  title: 'WhatsApp: inviare a Mario (+39333000111)',
  detail:
      'Ciao Mario, domani alle 10 va bene per la riunione?\n\nParte questo '
      'testo, uguale, dal tuo numero. Lo decidi tu, non l\'agente.',
  actionKind: kWhatsappSendAction,
  look: InteractionLook(
    subject: InteractionSubject.whatsapp,
    label: 'WhatsApp · Mario',
    note:
        'Parte questo testo, uguale, dal tuo numero. Lo decidi tu, non '
        'l\'agente.',
    code: 'Ciao Mario, domani alle 10 va bene per la riunione?',
  ),
);

final _byTask = _whatsapp.byTask(
  'manda al gruppo Amici del forno che il sito è online',
);

const _type = InteractionRequest(
  id: 'ap-type',
  kind: InteractionKind.approval,
  title:
      'su negozio.example: scrivere nel campo «Indirizzo» e inviare il modulo',
  detail:
      'Invio in un campo invia il modulo: dati, ordini o pagamenti possono '
      'partire. Lo decidi tu, non l\'agente.\n\nTesto:\nVia Roma 1, Milano',
  look: InteractionLook(
    subject: InteractionSubject.browserType,
    risk: InteractionRisk.danger,
    label: 'Browser · negozio.example',
    note:
        'Invio in un campo invia il modulo: dati, ordini o pagamenti possono '
        'partire. Lo decidi tu, non l\'agente.',
    code: 'Via Roma 1, Milano',
  ),
);

final _instagram = InteractionRequest(
  id: 'ap-ig',
  kind: InteractionKind.approval,
  title: 'pubblicare questo reel su @casa.di.prova',
  detail: 'reel.mp4 · 0:32\nTre idee per domani.',
  look: InteractionLook(
    subject: InteractionSubject.instagram,
    label: 'Instagram · @casa.di.prova',
    note: 'Va online subito e lo vedono tutti.',
    code: 'Tre idee per domani.',
    instagram: (
      post: kFakeInstagramPost,
      before: InstagramRecord(
        at: DateTime(2026, 12, 27, 19, 1),
        username: 'casa.di.prova',
        kind: InstagramPostKind.reel,
        fileName: 'reel.mp4',
      ),
    ),
  ),
);

const _publishWords =
    'Pubblica su git.example.com come ada: nuovo repo PUBBLICO «web/app», '
    'branch main, 12 commit. Autore o committer inattesi in: 4f2a91c.';

final _publish = InteractionRequest(
  id: 'ap-pub',
  kind: InteractionKind.approval,
  title: 'pubblicare «web/app» su git.example.com (GitLab)',
  detail: _publishWords,
  look: InteractionLook(
    subject: InteractionSubject.publish,
    risk: InteractionRisk.danger,
    label: 'git.example.com (GitLab) · ada',
    note: _publishWords,
    code: 'git push -u origin main',
    publish: PublishAsk(
      place: PublishPlace.host(
        GitServer.parse('git.example.com'),
        GitHostKind.gitlab,
      ),
      login: 'ada',
      repo: 'web/app',
      branch: 'main',
      commits: 12,
      first: true,
      visibility: RepoVisibility.public,
      notes: const ['Autore o committer inattesi in: 4f2a91c.'],
      command: 'git push -u origin main',
      reason: _publishWords,
    ),
  ),
);

InteractionRequest _plain(InteractionRequest r) => InteractionRequest(
  id: r.id,
  kind: r.kind,
  title: r.title,
  detail: r.detail,
  offerAlways: r.offerAlways,
  actionKind: r.actionKind,
);

/// The videos the person opened from a card.
final _watched = <String>[];

Future<Future<InteractionAnswer?>> _pump(
  WidgetTester tester,
  List<InteractionRequest> requests, {
  Key? frame,
}) async {
  final broker = InteractionBroker();
  final futures = [for (final r in requests) broker.request(r)];
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        interactionBrokerProvider.overrideWithValue(broker),
        instagramFrameProvider.overrideWith(
          (_, _) async => Platform.environment['INSTAGRAM_STILL'],
        ),
        instagramWatchProvider.overrideWithValue((path) async {
          _watched.add(path);
          return true;
        }),
      ],
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        darkTheme: AppTheme.darkTheme,
        themeMode: ThemeMode.dark,
        locale: const Locale('it'),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: const [
          AppLocalizations.delegate,
          ...GlobalMaterialLocalizations.delegates,
        ],
        home: Scaffold(
          backgroundColor: const Color(0xFF15122E),
          body: SingleChildScrollView(
            child: RepaintBoundary(
              key: frame,
              child: Container(
                color: const Color(0xFF15122E),
                padding: const EdgeInsets.all(16),
                child: Column(
                  children: [
                    for (final r in requests) InteractionCard(request: r),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  return futures.first;
}

void main() {
  test('commandParts: le parole pericolose, e il comando torna intero', () {
    const cmd = 'sudo rm -rf  build/ && ls > out.txt';
    final parts = commandParts(cmd);
    expect(parts.map((p) => p.text).join(), cmd);
    expect(
      [
        for (final p in parts)
          if (p.risky) p.text,
      ],
      ['sudo', 'rm', '-rf', '&&', '>'],
    );
    expect(commandParts('/usr/bin/rm x').first.risky, isTrue);
    expect(commandParts('ls -la').where((p) => p.risky), isEmpty);
  });

  test('argumentRows: un oggetto diventa righe, il resto no', () {
    expect(argumentRows('{"a":"x","b":[1,2]}'), [('a', 'x'), ('b', '[1,2]')]);
    expect(argumentRows('[1,2]'), isNull);
    expect(argumentRows('non json'), isNull);
    expect(argumentRows('{}'), isNull);
  });

  test(
    'il look sopravvive al JSON, e senza look il JSON è quello di prima',
    () {
      final back = InteractionRequest.fromJson(_command.toJson())!;
      final look = back.look!;
      expect(
        (look.subject, look.risk, look.label, look.code),
        (
          InteractionSubject.command,
          InteractionRisk.danger,
          'Comando nel terminale',
          'sudo rm -rf build/ && flutter clean',
        ),
      );
      expect(_plain(_command).toJson().containsKey('look'), isFalse);
      expect(
        InteractionLook.fromJson({'subject': 'boh', 'label': 'x'}),
        isNull,
      );
    },
  );

  testWidgets('il comando in un terminale, rischio e «Consenti una volta»', (
    tester,
  ) async {
    final answer = await _pump(tester, [_command]);
    expect(find.byKey(const ValueKey('approval.terminal')), findsOneWidget);
    expect(find.text('Pericoloso'), findsOneWidget);
    expect(find.text('Comando nel terminale'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('approval.once')));
    await tester.pump();
    expect((await answer)!.approval, ApprovalScope.once);
  });

  testWidgets('gli argomenti MCP come righe, il JSON a un clic, «Sempre»', (
    tester,
  ) async {
    final answer = await _pump(tester, [_mcp]);
    expect(find.text('sheet'), findsOneWidget);
    expect(find.text('Marzo'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('approval.json')));
    await tester.pump();
    expect(find.textContaining('"sheet": "Marzo"'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('approval.project')));
    await tester.pump();
    expect((await answer)!.approval, ApprovalScope.project);
  });

  testWidgets('WhatsApp: il messaggio in una bolla, «Non consentire»', (
    tester,
  ) async {
    final answer = await _pump(tester, [_whatsapp]);
    expect(find.byKey(const ValueKey('approval.bubble')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('approval.never')));
    await tester.pump();
    expect((await answer)!.approval, ApprovalScope.never);
  });

  testWidgets('Instagram: il post com\'è, il video da guardare, «Pubblica '
      'adesso» e mai «sempre»', (tester) async {
    final answer = await _pump(tester, [_instagram]);
    expect(find.text('Instagram · @casa.di.prova'), findsOneWidget);
    expect(find.text('Tre idee per domani.'), findsOneWidget);
    expect(find.textContaining('@bottega_di_prova'), findsOneWidget);
    expect(find.textContaining('1080×1920 · 30\u00A0fps'), findsOneWidget);
    expect(find.text('Va online subito e lo vedono tutti.'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('instagram.confirm.twice')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('approval.project')), findsNothing);
    _watched.clear();
    await tester.tap(find.byKey(const ValueKey('instagram.watch')));
    expect(_watched, ['/video/reel.mp4']);
    await tester.tap(find.text('Pubblica adesso'));
    await tester.pump();
    expect((await answer)!.approval, ApprovalScope.once);
  });

  testWidgets('una card di Instagram riletta dal disco dice le parole', (
    tester,
  ) async {
    await _pump(tester, [InteractionRequest.fromJson(_instagram.toJson())!]);
    expect(find.textContaining('Tre idee per domani.'), findsOneWidget);
    expect(find.byKey(const ValueKey('instagram.watch')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('una pubblicazione: ogni fatto al suo posto, il comando sotto', (
    tester,
  ) async {
    final answer = await _pump(tester, [_publish]);
    for (final said in [
      'Posso pubblicare «web/app» su git.example.com (GitLab)?',
      'web/app',
      'nuovo',
      'Pubblico: lo vedono tutti',
      'main',
      '12 commit',
      'Autore o committer inattesi in: 4f2a91c.',
      'git push -u origin main',
      'Pericoloso',
    ]) {
      expect(find.text(said), findsOneWidget, reason: said);
    }
    // Drawn one by one, not said again below.
    expect(find.text(_publishWords), findsNothing);
    await tester.tap(find.text('Pubblica'));
    expect((await answer)!.approval, ApprovalScope.once);
  });

  testWidgets('una pubblicazione riletta dal disco dice le parole', (
    tester,
  ) async {
    await _pump(tester, [InteractionRequest.fromJson(_publish.toJson())!]);
    expect(find.text(_publishWords), findsOneWidget);
    expect(find.byKey(const ValueKey('approval.terminal')), findsOneWidget);
  });

  testWidgets('stretta: niente overflow', (tester) async {
    tester.view.physicalSize = const Size(380, 3000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await _pump(tester, [
      _command,
      _mcp,
      _whatsapp,
      _type,
      _instagram,
      _publish,
    ]);
    expect(tester.takeException(), isNull);
  });

  final pngDir = Platform.environment['APPROVAL_PNG'];
  group('PNG', () {
    setUpAll(loadPngFonts);
    for (final after in [false, true]) {
      testWidgets(after ? 'dopo' : 'prima', (tester) async {
        tester.view.physicalSize = const Size(1640, 4000);
        tester.view.devicePixelRatio = 2;
        addTearDown(tester.view.reset);
        const frame = ValueKey('frame');
        final all = [
          _command,
          _mcp,
          _whatsapp,
          _byTask,
          _type,
          _instagram,
          _publish,
        ];
        // A picture an earlier test began to load would never arrive here.
        PaintingBinding.instance.imageCache
          ..clear()
          ..clearLiveImages();
        await _pump(tester, [
          for (final r in all) after ? r : _plain(r),
        ], frame: frame);
        // The logos and the still arrive a step at a time.
        for (var i = 0; i < 12; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 40)),
          );
          await tester.pump();
        }
        await tester.runAsync(() async {
          final boundary = tester.renderObject<RenderRepaintBoundary>(
            find.byKey(frame),
          );
          final image = await boundary.toImage(pixelRatio: 2);
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          File(
            '$pngDir/approvals-${after ? 'dopo' : 'prima'}.png',
          ).writeAsBytesSync(bytes!.buffer.asUint8List());
          image.dispose();
        });
      });
    }
  }, skip: pngDir == null ? 'APPROVAL_PNG=<cartella> per i PNG' : null);
}
