import 'dart:async';
import 'dart:io';

import 'package:brainiac_plus/core/services/env_vault/env_vault.dart';
import 'package:brainiac_plus/core/services/cloud/cloud_bridge_adapter.dart';
import 'package:brainiac_plus/core/services/cloud/cloud_engine_store.dart';
import 'package:brainiac_plus/core/services/cloud/cloud_provider.dart';
import 'package:brainiac_plus/core/services/service_logo.dart';
import 'package:brainiac_plus/core/widgets/service_mark.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/project/env_git_ops.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/project/project_engine_panel.dart';
import 'package:brainiac_plus/features/settings/providers/cloud_engine_providers.dart';
import 'package:flutter/foundation.dart'
    show debugDefaultTargetPlatformOverride, debugPrint;
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/services/cloud/cloud_bridge_support.dart' as cloud;

import 'fake_env_vault_ops.dart';

void main() {
  late Directory home;
  late Directory project;
  late CloudEngineStore store;
  final now = DateTime(2026, 11, 21, 12);

  setUp(() {
    // The untrack question uses the dialog shell, which reads power save.
    SharedPreferences.setMockInitialValues({});
    home = Directory.systemTemp.createTempSync('engine_panel_home');
    project = Directory.systemTemp.createTempSync('engine_panel_project');
    store = CloudEngineStore(home: home.path);
  });
  tearDown(() {
    home.deleteSync(recursive: true);
    project.deleteSync(recursive: true);
  });

  Future<ProviderContainer> pump(
    WidgetTester tester, {
    VoidCallback? onOpenEnv,
    EnvGitOps? gitOps,
    Future<KeyCheck> Function(CloudProvider, String)? verify,
    Future<void> Function(Uri)? openUrl,
    FakeEnvVaultOps? vault,
  }) async {
    tester.view.physicalSize = const Size(900, 2200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final container = ProviderContainer(
      overrides: [
        cloudEngineStoreProvider.overrideWithValue(store),
        cloudSpendLedgerProvider.overrideWithValue(cloud.MemoryLedger()),
        cloudClockProvider.overrideWithValue(() => now),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: Scaffold(
            body: ProjectEnginePanel(
              projectPath: project.path,
              onOpenEnv: onOpenEnv,
              gitOps: gitOps ?? _Git(repo: false),
              verify: verify,
              openUrl: openUrl,
              vaultOps: vault ?? FakeEnvVaultOps(),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return container;
  }

  Future<void> chooseCloud(WidgetTester tester) async {
    await tester.tap(find.byKey(const ValueKey('engine-cloud')));
    await tester.pumpAndSettle();
  }

  testWidgets('senza «Ho capito» il cloud non si accende', (tester) async {
    await pump(tester);
    await chooseCloud(tester);
    await tester.tap(find.text('Salva'));
    await tester.pumpAndSettle();
    expect(store.read(project.path), isNull);
    expect(
      find.text('Per accendere il cloud spunta «Ho capito».'),
      findsOneWidget,
    );
  });

  testWidgets('accendere: servizio, modello, tetto e data', (tester) async {
    final container = await pump(tester);
    await chooseCloud(tester);
    await tester.tap(
      find.byKey(const ValueKey('engine-model-claude-sonnet-5-5')),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('engine-cap')), '30');
    await tester.tap(find.byKey(const ValueKey('engine-understood')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Salva'));
    await tester.pumpAndSettle();

    final saved = store.read(project.path)!;
    expect(saved.provider, CloudProviderId.anthropic);
    expect(saved.model, 'claude-sonnet-5-5');
    expect(saved.capUsd, 30);
    expect(saved.acceptedAt, now);
    expect(container.read(cloudEnginesProvider), isNotEmpty);
  });

  testWidgets('una modifica tiene la data; «locale» spegne', (tester) async {
    store.write(
      project.path,
      ProjectCloudEngine(
        provider: CloudProviderId.anthropic,
        model: 'claude-opus-5-5',
        acceptedAt: DateTime(2026, 10, 1),
      ),
    );
    await pump(tester);
    await tester.enterText(find.byKey(const ValueKey('engine-cap')), '50');
    // The typed cap rebuilds the panel before «Salva» is enabled.
    await tester.pump();
    await tester.tap(find.text('Salva'));
    await tester.pumpAndSettle();
    expect(store.read(project.path)!.capUsd, 50);
    expect(store.read(project.path)!.acceptedAt, DateTime(2026, 10, 1));

    await tester.tap(find.byKey(const ValueKey('engine-local')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Salva'));
    await tester.pumpAndSettle();
    expect(store.read(project.path), isNull);
  });

  testWidgets('un tetto pronto, e «Annulla modifiche» torna al salvato', (
    tester,
  ) async {
    final container = await pump(tester);
    await chooseCloud(tester);
    await tester.tap(find.byKey(const ValueKey('engine-cap-50')));
    await tester.pumpAndSettle();
    expect(find.textContaining('/ 50,00 \$ questo mese'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('panel-revert')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('engine-cap')), findsNothing);
    expect(container.read(cloudEnginesProvider), isEmpty);
  });

  testWidgets('lo stato della chiave, e «Apri Variabili d\'ambiente»', (
    tester,
  ) async {
    var opened = 0;
    await pump(tester, onOpenEnv: () => opened++);
    await chooseCloud(tester);
    expect(find.text('ANTHROPIC_API_KEY nel .env: manca'), findsOneWidget);
    await tester.tap(find.text('Apri Variabili d\'ambiente'));
    expect(opened, 1);
  });

  testWidgets('la chiave trovata', (tester) async {
    File(
      '${project.path}/.env',
    ).writeAsStringSync('ANTHROPIC_API_KEY=${cloud.fakeKey}\n');
    await pump(tester);
    await chooseCloud(tester);
    expect(find.text('ANTHROPIC_API_KEY nel .env: trovata'), findsOneWidget);
  });

  testWidgets('il contesto per chiamata e la sua stima', (tester) async {
    await pump(tester);
    await chooseCloud(tester);
    expect(find.text('120 000 caratteri per chiamata'), findsOneWidget);
    expect(
      find.text(
        'Una chiamata oltre il limite: circa 0,15 \$ con Claude Opus 5.5',
      ),
      findsOneWidget,
    );
  });

  testWidgets('Haiku non ha il ripiego sui rifiuti', (tester) async {
    await pump(tester);
    await chooseCloud(tester);
    expect(
      find.text('Se Claude rifiuta, riprova con un altro modello'),
      findsOneWidget,
    );
    await tester.tap(
      find.byKey(const ValueKey('engine-model-claude-haiku-5-5')),
    );
    await tester.pumpAndSettle();
    expect(
      find.text('Se Claude rifiuta, riprova con un altro modello'),
      findsNothing,
    );
    expect(find.text('Haiku 5.5 non ha il ripiego'), findsOneWidget);
  });

  testWidgets('i testi fissi: cosa esce, il consiglio sulla Console', (
    tester,
  ) async {
    await pump(tester);
    await chooseCloud(tester);
    expect(find.text(kCloudDisclosure), findsOneWidget);
    expect(find.text(kConsoleAdvice), findsOneWidget);
    expect(
      kCloudDisclosure,
      startsWith('Cosa esce dalla macchina: il prompt di sistema'),
    );
    expect(
      kConsoleAdvice,
      'Consiglio: crea nella Console un workspace per questo progetto, con '
      'una chiave sua e un limite di spesa. È il blocco vero, lato server.',
    );
  });

  testWidgets('la riga del rail: solo col cloud acceso', (tester) async {
    Future<void> rail() async {
      final container = ProviderContainer(
        overrides: [
          cloudEngineStoreProvider.overrideWithValue(store),
          cloudSpendLedgerProvider.overrideWithValue(cloud.MemoryLedger()),
          cloudClockProvider.overrideWithValue(() => now),
        ],
      );
      addTearDown(container.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            home: Scaffold(
              body: ProjectEngineRailCard(
                projectPath: project.path,
                onOpen: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    await rail();
    expect(find.text('claude-opus-5-5'), findsNothing);
    store.write(
      project.path,
      ProjectCloudEngine(
        provider: CloudProviderId.anthropic,
        model: 'claude-opus-5-5',
        acceptedAt: now,
      ),
    );
    await rail();
    expect(find.text('claude-opus-5-5'), findsOneWidget);
    expect(find.text('0,00 / 20,00 \$'), findsOneWidget);
  });

  Future<void> chooseProvider(WidgetTester tester, String label) async {
    await tester.tap(find.text(label));
    await tester.pumpAndSettle();
  }

  testWidgets('il menu del servizio offre i quattro servizi', (tester) async {
    await pump(tester);
    await chooseCloud(tester);
    for (final label in ['Anthropic', 'OpenAI', 'Gemini', 'OpenRouter']) {
      expect(find.text(label), findsWidgets, reason: label);
    }
  });

  testWidgets('OpenAI: la sua chiave, il suo modello, niente ripiego', (
    tester,
  ) async {
    await pump(tester);
    await chooseCloud(tester);
    await chooseProvider(tester, 'OpenAI');
    expect(find.text('OPENAI_API_KEY nel .env: manca'), findsOneWidget);
    expect(find.text('GPT-6.2 Sol'), findsOneWidget);
    expect(
      find.text('2 \$ letti · 10 \$ scritti, per milione di token'),
      findsOneWidget,
    );
    expect(
      find.text('Se Claude rifiuta, riprova con un altro modello'),
      findsNothing,
    );
    expect(find.textContaining('non ha il ripiego'), findsNothing);
    expect(find.text(cloudDisclosure(CloudProviderId.openai)), findsOneWidget);
    expect(
      cloudDisclosure(CloudProviderId.openai),
      allOf(
        startsWith('Cosa esce dalla macchina'),
        contains('OpenAI conserva input e output fino a 30 giorni'),
      ),
    );
    expect(find.text(cloudSpendAdvice(CloudProviderId.openai)), findsOneWidget);
  });

  test('Gemini dice del livello gratuito; OpenRouter dei fornitori', () {
    expect(
      cloudDisclosure(CloudProviderId.gemini),
      contains('Senza fatturazione (il livello gratuito) li usa'),
    );
    expect(
      cloudDisclosure(CloudProviderId.openrouter),
      contains('li passa al fornitore del modello'),
    );
    expect(cloudDisclosure(CloudProviderId.anthropic), kCloudDisclosure);
    expect(cloudSpendAdvice(CloudProviderId.anthropic), kConsoleAdvice);
  });

  testWidgets('accendere OpenRouter: servizio, modello predefinito, data', (
    tester,
  ) async {
    await pump(tester);
    await chooseCloud(tester);
    await chooseProvider(tester, 'OpenRouter');
    await tester.tap(find.byKey(const ValueKey('engine-understood')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Salva'));
    await tester.pumpAndSettle();
    final saved = store.read(project.path)!;
    expect(saved.provider, CloudProviderId.openrouter);
    expect(saved.model, 'qwen/qwen4-max');
    expect(saved.acceptedAt, now);
  });

  testWidgets('cambiare servizio chiede di nuovo «Ho capito»', (tester) async {
    store.write(
      project.path,
      ProjectCloudEngine(
        provider: CloudProviderId.anthropic,
        model: 'claude-opus-5-5',
        acceptedAt: DateTime(2026, 10, 1),
      ),
    );
    await pump(tester);
    expect(find.byKey(const ValueKey('engine-understood')), findsNothing);
    await chooseProvider(tester, 'Gemini');
    expect(find.byKey(const ValueKey('engine-understood')), findsOneWidget);
    await tester.tap(find.text('Salva'));
    await tester.pumpAndSettle();
    expect(store.read(project.path)!.provider, CloudProviderId.anthropic);
    expect(
      find.text('Per cambiare servizio spunta «Ho capito».'),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('engine-understood')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Salva'));
    await tester.pumpAndSettle();
    final saved = store.read(project.path)!;
    expect(saved.provider, CloudProviderId.gemini);
    expect(saved.model, 'gemini-3.8-flash');
    expect(saved.acceptedAt, now, reason: 'the new service was accepted now');
  });

  testWidgets('la riga del rail porta il logo del servizio', (tester) async {
    store.write(
      project.path,
      ProjectCloudEngine(
        provider: CloudProviderId.openai,
        model: 'gpt-6.2-sol',
        acceptedAt: now,
      ),
    );
    final container = ProviderContainer(
      overrides: [
        cloudEngineStoreProvider.overrideWithValue(store),
        cloudSpendLedgerProvider.overrideWithValue(cloud.MemoryLedger()),
        cloudClockProvider.overrideWithValue(() => now),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: Scaffold(
            body: ProjectEngineRailCard(
              projectPath: project.path,
              onOpen: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final mark = tester.widget<ServiceMark>(find.byType(ServiceMark));
    expect(mark.logos, [ServiceLogo.chatGpt]);
    expect(find.text('gpt-6.2-sol'), findsOneWidget);
  });

  group('la chiave nel pannello', () {
    // An engine already on: «Ho capito» is not in the way.
    void cloudOn() => store.write(
      project.path,
      ProjectCloudEngine(
        provider: CloudProviderId.anthropic,
        model: 'claude-opus-5-5',
        acceptedAt: DateTime(2026, 10, 1),
      ),
    );

    File env() => File('${project.path}/.env');

    TextField keyField(WidgetTester tester) =>
        tester.widget<TextField>(find.byKey(const ValueKey('engine-key')));

    Future<void> typeKey(WidgetTester tester, String key) async {
      await tester.enterText(find.byKey(const ValueKey('engine-key')), key);
      await tester.pump();
    }

    /// «Salva» writes real files with real processes (stat, dd): the IO
    /// runs outside the fake clock, and the wait lasts while the form is
    /// inert (the panel's own sign that it is saving), at most 5 s: a fixed
    /// pause is too short for a machine busy with the whole suite.
    Future<void> save(WidgetTester tester) async {
      bool saving() => tester
          .widget<AbsorbPointer>(
            find
                .ancestor(
                  of: find.byKey(const ValueKey('engine-local')),
                  matching: find.byType(AbsorbPointer),
                )
                .first,
          )
          .absorbing;
      await tester.runAsync(() async {
        await tester.tap(find.text('Salva'));
      });
      await tester.pump();
      for (var i = 0; i < 250 && saving(); i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
      }
      await tester.pumpAndSettle();
    }

    testWidgets('«Salva» la scrive nel .env, e il .env va nel .gitignore', (
      tester,
    ) async {
      cloudOn();
      final git = _Git();
      final vault = FakeEnvVaultOps();
      await pump(tester, gitOps: git, vault: vault);
      await typeKey(tester, '  ${cloud.fakeKey}  ');
      await save(tester);
      expect(env().readAsStringSync(), 'ANTHROPIC_API_KEY=${cloud.fakeKey}\n');
      expect(git.ignoredCalls, 1);
      // The encrypted copy follows, only when the project has one.
      expect(vault.refreshes, [(false, true)]);
      expect(keyField(tester).controller!.text, isEmpty);
      expect(find.text('ANTHROPIC_API_KEY nel .env: trovata'), findsOneWidget);
    });

    // Post-merge review F7: the copy's refresh after a saved key reports,
    // here too, what it could not do.
    testWidgets('a copy refresh that fails after a save says so', (
      tester,
    ) async {
      cloudOn();
      final vault = FakeEnvVaultOps()
        ..refreshResult = const VaultRefreshResult(
          VaultRefresh.failed,
          'age: error: x',
        );
      await pump(tester, gitOps: _Git(), vault: vault);
      await typeKey(tester, cloud.fakeKey);
      await save(tester);
      expect(
        find.text('La copia cifrata non si è aggiornata: age: error: x'),
        findsOneWidget,
      );
    });

    // A save into a .env that is already there (security review of
    // 2026-11-23, F1): building the file from scratch would lose every
    // other line.
    testWidgets('la chiave si aggiunge a un .env che c\'è, il resto resta', (
      tester,
    ) async {
      cloudOn();
      const before =
          '# database\n'
          'export DATABASE_URL=postgres://localhost/app\n'
          'OPENAI_API_KEY=sk-proj-test-other # di un altro progetto\n'
          '\n'
          'PORT=3000\n';
      env().writeAsStringSync(before);
      await pump(tester, gitOps: _Git());
      await typeKey(tester, cloud.fakeKey);
      await save(tester);
      expect(
        env().readAsStringSync(),
        '${before}ANTHROPIC_API_KEY=${cloud.fakeKey}\n',
      );
    });

    testWidgets('una chiave già nel .env cambia al suo posto', (tester) async {
      cloudOn();
      env().writeAsStringSync(
        'PORT=3000\n'
        'ANTHROPIC_API_KEY=sk-ant-test-old-0000 # vecchia\n'
        'DEBUG=1\n',
      );
      await pump(tester, gitOps: _Git());
      await typeKey(tester, cloud.fakeKey);
      await save(tester);
      expect(
        env().readAsStringSync(),
        'PORT=3000\n'
        'ANTHROPIC_API_KEY=${cloud.fakeKey} # vecchia\n'
        'DEBUG=1\n',
      );
    });

    // Where the key never goes (security review of 2026-11-23, F2): a
    // world-readable file, the log, the network on «Salva».
    testWidgets('il .env che nasce qui è solo del proprietario', (
      tester,
    ) async {
      cloudOn();
      await pump(tester, gitOps: _Git());
      await typeKey(tester, cloud.fakeKey);
      await save(tester);
      expect(env().statSync().modeString(), 'rw-------');
    });

    testWidgets('salvare non scrive la chiave nel log', (tester) async {
      cloudOn();
      final logged = <String>[];
      final debugPrintBefore = debugPrint;
      debugPrint = (message, {wrapWidth}) => logged.add(message ?? '');
      try {
        await pump(tester, gitOps: _Git());
        await typeKey(tester, cloud.fakeKey);
        await save(tester);
      } finally {
        debugPrint = debugPrintBefore;
      }
      expect(env().readAsStringSync(), contains(cloud.fakeKey));
      expect(logged.where((line) => line.contains(cloud.fakeKey)), isEmpty);
    });

    testWidgets('«Salva» non prova la chiave in rete', (tester) async {
      cloudOn();
      var checks = 0;
      await pump(
        tester,
        gitOps: _Git(),
        verify: (_, _) async {
          checks++;
          return KeyCheck.valid;
        },
      );
      await typeKey(tester, cloud.fakeKey);
      await save(tester);
      expect(env().readAsStringSync(), contains(cloud.fakeKey));
      expect(checks, 0, reason: 'only «Verifica» sends the key');
    });

    // Security review of 2026-11-23, R7: a .env with another name (a hard
    // link) is refused before git is asked anything.
    testWidgets('un .env collegamento fisico non si tocca, e il pannello '
        'lo dice', (tester) async {
      cloudOn();
      final outside = Directory.systemTemp.createTempSync('engine_hard');
      addTearDown(() => outside.deleteSync(recursive: true));
      final shared = File('${outside.path}/shared.env')
        ..writeAsStringSync('SHARED=1\n');
      Process.runSync('ln', [shared.path, env().path]);
      final git = _Git();
      await pump(tester, gitOps: git);
      await typeKey(tester, cloud.fakeKey);
      await save(tester);
      expect(shared.readAsStringSync(), 'SHARED=1\n');
      expect(git.ignoredCalls, 0);
      expect(
        find.text(
          'Il .env è un collegamento fisico a un altro file: salvando qui, '
          'quel file non cambierebbe. La chiave non è salvata.',
        ),
        findsOneWidget,
      );
    });

    // Security review of 2026-11-23, R2: git does not read a linked
    // .gitignore, and the panel says where it points.
    testWidgets('un .gitignore collegamento: il pannello dice dove punta', (
      tester,
    ) async {
      cloudOn();
      await pump(
        tester,
        gitOps: _Git()
          ..linkedGitignore = const GitignoreIsLink('/altrove/gitignore'),
      );
      await typeKey(tester, cloud.fakeKey);
      await save(tester);
      expect(env().existsSync(), isFalse);
      expect(
        find.text(
          'Il .gitignore è un collegamento a /altrove/gitignore: git non lo '
          'legge. La chiave non è salvata.',
        ),
        findsOneWidget,
      );
    });

    // R3: a .env.tmp that an older version left in the repository.
    testWidgets('un .env.tmp nel repository: l\'avviso e «Smetti di '
        'tracciarlo»', (tester) async {
      cloudOn();
      final git = _Git()..leftoverTracked = true;
      await pump(tester, gitOps: git);
      const warning =
          'Il repository tiene un .env.tmp lasciato da un salvataggio '
          'interrotto: può contenere chiavi';
      expect(find.text(warning), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('engine-untrack-leftover')));
      await tester.pumpAndSettle();
      expect(find.text('Smettere di tracciare .env.tmp?'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('env-untrack-confirm')));
      await tester.pumpAndSettle();
      expect(git.leftoverUntrackCalls, 1);
      expect(git.untrackCalls, 0);
      expect(find.text(warning), findsNothing);
    });

    // Security review of 2026-11-23, F10: a check speaks of the key it
    // checked, never of the one in the field now.
    // Security review of 2026-11-23, R4: a check still running when the
    // key or the service changes says nothing when it comes back.
    testWidgets('una verifica che torna dopo una chiave nuova non si mostra', (
      tester,
    ) async {
      cloudOn();
      final answer = Completer<KeyCheck>();
      await pump(tester, gitOps: _Git(), verify: (_, _) => answer.future);
      await typeKey(tester, cloud.fakeKey);
      await tester.tap(find.byKey(const ValueKey('engine-verify')));
      await tester.pump();
      await typeKey(tester, 'sk-ant-test-other-0002');
      answer.complete(KeyCheck.valid);
      await tester.pumpAndSettle();
      expect(find.text('valida'), findsNothing);
    });

    testWidgets('una verifica che torna dopo un servizio nuovo non si mostra', (
      tester,
    ) async {
      cloudOn();
      final answer = Completer<KeyCheck>();
      await pump(tester, gitOps: _Git(), verify: (_, _) => answer.future);
      await typeKey(tester, cloud.fakeKey);
      await tester.tap(find.byKey(const ValueKey('engine-verify')));
      await tester.pump();
      await chooseProvider(tester, 'OpenAI');
      answer.complete(KeyCheck.valid);
      await tester.pumpAndSettle();
      expect(find.text('valida'), findsNothing);
    });

    // R5: «locale» and back, or a saved key that leaves the .env, are a
    // new key too.
    testWidgets('dopo «locale» e ritorno «valida» non resta', (tester) async {
      cloudOn();
      env().writeAsStringSync('ANTHROPIC_API_KEY=sk-ant-test-revoked-0000\n');
      await pump(
        tester,
        gitOps: _Git(),
        verify: (_, key) async =>
            key == cloud.fakeKey ? KeyCheck.valid : KeyCheck.invalid,
      );
      await typeKey(tester, cloud.fakeKey);
      await tester.tap(find.byKey(const ValueKey('engine-verify')));
      await tester.pumpAndSettle();
      expect(find.text('valida'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('engine-local')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('engine-cloud')));
      await tester.pumpAndSettle();
      expect(find.text('valida'), findsNothing);
    });

    testWidgets('una chiave salvata che lascia il .env perde «valida»', (
      tester,
    ) async {
      cloudOn();
      env().writeAsStringSync('ANTHROPIC_API_KEY=${cloud.fakeKey}\n');
      await pump(
        tester,
        gitOps: _Git(),
        verify: (_, _) async => KeyCheck.valid,
      );
      await tester.tap(find.byKey(const ValueKey('engine-verify')));
      await tester.pumpAndSettle();
      expect(find.text('valida'), findsOneWidget);
      // An agent, or «Variabili d'ambiente», takes the key out.
      env().writeAsStringSync('PORT=3000\n');
      env().setLastModifiedSync(DateTime.now().add(const Duration(seconds: 2)));
      await tester.tap(find.byKey(const ValueKey('engine-key-show')));
      await tester.pumpAndSettle();
      expect(find.text('ANTHROPIC_API_KEY nel .env: manca'), findsOneWidget);
      expect(find.text('valida'), findsNothing);
    });

    testWidgets('una chiave nuova nel campo toglie «valida»', (tester) async {
      cloudOn();
      await pump(
        tester,
        gitOps: _Git(),
        verify: (_, _) async => KeyCheck.valid,
      );
      await typeKey(tester, cloud.fakeKey);
      await tester.tap(find.byKey(const ValueKey('engine-verify')));
      await tester.pumpAndSettle();
      expect(find.text('valida'), findsOneWidget);
      // Moving the cursor is not a new key.
      await tester.tap(find.byKey(const ValueKey('engine-key')));
      await tester.pumpAndSettle();
      expect(find.text('valida'), findsOneWidget);
      await typeKey(tester, 'sk-ant-test-other-0002');
      expect(find.text('valida'), findsNothing);
    });

    // Security review of 2026-11-23, F5: a .env that links outside the
    // project is neither replaced by a copy nor written through.
    testWidgets('un .env collegamento non si tocca, e il pannello lo dice', (
      tester,
    ) async {
      cloudOn();
      final outside = Directory.systemTemp.createTempSync('engine_shared');
      addTearDown(() => outside.deleteSync(recursive: true));
      final shared = File('${outside.path}/shared.env')
        ..writeAsStringSync('# condiviso\nPORT=3000\n');
      Link(env().path).createSync(shared.path);
      await pump(tester, gitOps: _Git());
      await typeKey(tester, cloud.fakeKey);
      await save(tester);
      expect(FileSystemEntity.isLinkSync(env().path), isTrue);
      expect(shared.readAsStringSync(), '# condiviso\nPORT=3000\n');
      expect(
        find.text(
          'Il .env è un collegamento a ${shared.path}: la chiave non è '
          'salvata. Scrivila in quel file.',
        ),
        findsOneWidget,
      );
    });

    // Security review of 2026-11-23, F4: the .env is read for the write
    // after git answers, so a line written meanwhile stays.
    testWidgets('una riga scritta mentre git risponde resta nel .env', (
      tester,
    ) async {
      cloudOn();
      env().writeAsStringSync('# mine\nPORT=3000\n');
      final git = _Git();
      await pump(tester, gitOps: git);
      // An agent adds a line while «Salva» waits for git.
      git.onRepo = () => env().writeAsStringSync(
        '# mine\nPORT=3000\nDATABASE_URL=postgres://localhost/app\n',
      );
      await typeKey(tester, cloud.fakeKey);
      await save(tester);
      expect(
        env().readAsStringSync(),
        '# mine\n'
        'PORT=3000\n'
        'DATABASE_URL=postgres://localhost/app\n'
        'ANTHROPIC_API_KEY=${cloud.fakeKey}\n',
      );
    });

    testWidgets('una chiave con caratteri invisibili non si salva', (
      tester,
    ) async {
      cloudOn();
      await pump(tester, gitOps: _Git());
      await typeKey(tester, 'sk-ant-test\u200b0001');
      expect(
        find.text(
          'La chiave ha caratteri non validi (uno spazio invisibile?): '
          'ricopiala',
        ),
        findsOneWidget,
      );
      await save(tester);
      expect(env().existsSync(), isFalse);
    });

    testWidgets('un .env tracciato da git blocca la chiave finché lo è', (
      tester,
    ) async {
      cloudOn();
      final git = _Git(tracked: true);
      await pump(tester, gitOps: git);
      expect(
        find.text('.env è nel repository: la chiave finirebbe nei commit'),
        findsOneWidget,
      );
      await typeKey(tester, cloud.fakeKey);
      await save(tester);
      expect(env().existsSync(), isFalse);
      expect(
        find.text(
          'Prima smetti di tracciare il .env: la chiave finirebbe nei '
          'commit.',
        ),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('engine-untrack')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('env-untrack-confirm')));
      await tester.pumpAndSettle();
      expect(git.untrackCalls, 1);
      await save(tester);
      expect(env().readAsStringSync(), contains(cloud.fakeKey));
    });

    testWidgets('«Verifica» prova la chiave scritta, prima di salvarla', (
      tester,
    ) async {
      cloudOn();
      String? asked;
      await pump(
        tester,
        gitOps: _Git(),
        verify: (provider, key) async {
          asked = key;
          return KeyCheck.valid;
        },
      );
      await typeKey(tester, cloud.fakeKey);
      await tester.tap(find.byKey(const ValueKey('engine-verify')));
      await tester.pumpAndSettle();
      expect(asked, cloud.fakeKey);
      expect(find.text('valida'), findsOneWidget);
      expect(env().existsSync(), isFalse);
    });

    testWidgets('cambiare servizio svuota il campo', (tester) async {
      cloudOn();
      await pump(tester, gitOps: _Git());
      await typeKey(tester, cloud.fakeKey);
      await chooseProvider(tester, 'OpenAI');
      expect(keyField(tester).controller!.text, isEmpty);
      expect(find.text('Chiave API (OPENAI_API_KEY)'), findsOneWidget);
    });

    testWidgets('la chiave salvata non si vede; il campo è mascherato', (
      tester,
    ) async {
      env().writeAsStringSync('ANTHROPIC_API_KEY=${cloud.fakeKey}\n');
      cloudOn();
      await pump(tester, gitOps: _Git());
      expect(find.textContaining('LEAKCHECK'), findsNothing);
      final field = keyField(tester);
      expect(field.controller!.text, isEmpty);
      expect(field.obscureText, isTrue);
      expect(field.autocorrect, isFalse);
      expect(field.enableSuggestions, isFalse);
      expect(
        find.text('Salvata nel .env: scrivine una nuova per sostituirla'),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('engine-key-show')));
      await tester.pumpAndSettle();
      expect(keyField(tester).obscureText, isFalse);
    });

    testWidgets('«Crea una chiave» apre la pagina del servizio', (
      tester,
    ) async {
      cloudOn();
      Uri? opened;
      await pump(tester, gitOps: _Git(), openUrl: (u) async => opened = u);
      await tester.tap(find.byKey(const ValueKey('engine-key-link')));
      await tester.pumpAndSettle();
      expect(opened, Uri.parse(CloudProviders.anthropic.keysUrl));
    });

    testWidgets('un .env che non si legge non si sovrascrive', (tester) async {
      cloudOn();
      // Latin-1, not UTF-8: «caffè» as one byte.
      final latin1 = [
        ...'NOME=caff'.codeUnits,
        0xE8,
        ...'\nPORT=3000\n'.codeUnits,
      ];
      env().writeAsBytesSync(latin1);
      final git = _Git();
      await pump(tester, gitOps: git);
      await typeKey(tester, cloud.fakeKey);
      await save(tester);
      expect(env().readAsBytesSync(), latin1);
      expect(git.ignoredCalls, 0, reason: 'a refused save touches nothing');
      expect(
        find.text(
          'Il .env non si legge (non è testo UTF-8, o mancano i '
          'permessi): la chiave non è salvata.',
        ),
        findsOneWidget,
      );
    });

    testWidgets('durante il salvataggio il pannello non cambia', (
      tester,
    ) async {
      cloudOn();
      final git = _Git()..gate = Completer<void>();
      await pump(tester, gitOps: git);
      await typeKey(tester, cloud.fakeKey);
      // The save starts in the real zone: its file writes then finish.
      await tester.runAsync(() async {
        await tester.tap(find.text('Salva'));
        await Future<void>.delayed(const Duration(milliseconds: 50));
      });
      await tester.pump();
      // git is slow: the person tries another service meanwhile.
      await tester.tap(
        find.byKey(const ValueKey('engine-provider-openai')),
        warnIfMissed: false,
      );
      await tester.pumpAndSettle();
      expect(
        find.text('Chiave API (OPENAI_API_KEY)'),
        findsNothing,
        reason: 'the form is inert',
      );
      await tester.runAsync(() async {
        git.gate!.complete();
        // Until the key is on disk, at most 3 s: a busy machine is slow.
        for (var i = 0; i < 150 && !env().existsSync(); i++) {
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });
      await tester.pumpAndSettle();
      expect(env().readAsStringSync(), 'ANTHROPIC_API_KEY=${cloud.fakeKey}\n');
      expect(store.read(project.path)!.provider, CloudProviderId.anthropic);
    });

    testWidgets('cambiare servizio toglie la spunta di «Ho capito»', (
      tester,
    ) async {
      await pump(tester, gitOps: _Git());
      await chooseCloud(tester);
      await tester.tap(find.byKey(const ValueKey('engine-understood')));
      await tester.pumpAndSettle();
      await chooseProvider(tester, 'Gemini');
      expect(
        tester
            .widget<CheckboxListTile>(
              find.byKey(const ValueKey('engine-understood')),
            )
            .value,
        isFalse,
      );
    });

    testWidgets('dopo il salvataggio Ctrl+Z non riporta la chiave', (
      tester,
    ) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      try {
        cloudOn();
        await pump(tester, gitOps: _Git());
        await tester.tap(find.byKey(const ValueKey('engine-key')));
        await tester.pump();
        await typeKey(tester, cloud.fakeKey);
        // The undo history records after a pause.
        await tester.pump(const Duration(seconds: 1));
        await save(tester);
        await tester.tap(find.byKey(const ValueKey('engine-key')));
        await tester.pump();
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pumpAndSettle();
        expect(keyField(tester).controller!.text, isEmpty);
        expect(keyField(tester).obscureText, isTrue);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });

    testWidgets('se il .gitignore non si aggiorna, la chiave non si scrive', (
      tester,
    ) async {
      cloudOn();
      await pump(tester, gitOps: _Git()..ignoreFails = true);
      await typeKey(tester, cloud.fakeKey);
      await save(tester);
      expect(env().existsSync(), isFalse);
      expect(
        find.text('Il .gitignore non si aggiorna: la chiave non è salvata.'),
        findsOneWidget,
      );
    });

    testWidgets('senza «Ho capito» non si scrive neanche la chiave', (
      tester,
    ) async {
      await pump(tester, gitOps: _Git());
      await chooseCloud(tester);
      await typeKey(tester, cloud.fakeKey);
      await save(tester);
      expect(env().existsSync(), isFalse);
      expect(store.read(project.path), isNull);
    });
  });

  test('i prezzi nel menu', () {
    expect(
      modelMenuLabel(CloudProviders.anthropic.model('claude-opus-5-5')!),
      'Claude Opus 5.5 · 4/20 \$ per milione',
    );
    expect(
      modelMenuLabel(CloudProviders.anthropic.model('claude-haiku-5-5')!),
      'Claude Haiku 5.5 · 0,10/0,50 \$ per milione',
    );
  });
}

/// git as the panel sees it, without running it.
class _Git implements EnvGitOps {
  _Git({this.repo = true, this.tracked = false});

  final bool repo;
  bool ignored = false;
  bool tracked;
  int ignoredCalls = 0;
  int untrackCalls = 0;

  /// When set, isRepo waits for it: a slow git.
  Completer<void>? gate;

  /// ignore() throws (a read-only .gitignore).
  bool ignoreFails = false;

  /// ignore() throws it: the .gitignore is a link.
  GitignoreIsLink? linkedGitignore;

  /// A .env.tmp of an older version is in the repository.
  bool leftoverTracked = false;
  int leftoverUntrackCalls = 0;

  /// Runs once, at the next isRepo: something happens while git answers.
  void Function()? onRepo;

  @override
  Future<bool> isRepo(String dir) async {
    final meanwhile = onRepo;
    onRepo = null;
    meanwhile?.call();
    await gate?.future;
    return repo;
  }

  @override
  Future<bool> isIgnored(String dir) async => ignored;
  @override
  Future<bool> isTracked(String dir) async => tracked;
  @override
  Future<bool> isLeftoverTracked(String dir) async => leftoverTracked;
  @override
  Future<void> ignore(String dir) async {
    ignoredCalls++;
    if (linkedGitignore case final link?) throw link;
    if (ignoreFails) throw const FileSystemException('sola lettura');
    ignored = true;
  }

  @override
  Future<void> untrack(String dir) async {
    untrackCalls++;
    tracked = false;
  }

  @override
  Future<void> untrackLeftover(String dir) async {
    leftoverUntrackCalls++;
    leftoverTracked = false;
  }
}
