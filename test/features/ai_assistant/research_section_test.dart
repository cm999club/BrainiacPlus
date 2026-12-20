import 'dart:async';
import 'dart:convert';

import 'package:brainiac_plus/core/model_params/model_params_resolver.dart';
import 'package:brainiac_plus/core/model_params/model_profile.dart';
import 'package:brainiac_plus/core/model_params/param_probe.dart';
import 'package:brainiac_plus/core/services/engine_live.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/chat_scope.dart'
    show chatTaskRunningProvider;
import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_providers.dart';
import 'package:brainiac_plus/features/ai_assistant/research/notebooklm_client.dart';
import 'package:brainiac_plus/features/ai_assistant/research/research_providers.dart';
import 'package:brainiac_plus/features/ai_assistant/services/inference_gate.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/engines_live_provider.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/providers/model_params_provider.dart';
import 'package:brainiac_plus/features/settings/providers/param_probe_provider.dart';
import 'package:brainiac_plus/features/settings/screens/pages/model_params_page.dart';
import 'package:brainiac_plus/features/settings/services/extended_settings_storage.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agentic_runner.dart';
import 'package:brainiac_plus/features/settings/settings_paths.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/model_params/model_params_section.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/research_section.dart';
import 'package:brainiac_plus/features/settings/widgets/settings_link_row.dart';
import 'package:brainiac_plus/features/settings/widgets/settings_refresh_button.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _NullStorage extends ExtendedSettingsStorage {
  /// What was written to the settings file, in order.
  static final List<ExtendedAppSettings> saved = [];

  @override
  Future<ExtendedAppSettings?> load() async => null;
  @override
  Future<void> save(ExtendedAppSettings settings) async => saved.add(settings);
}

class _Seed extends ExtendedSettingsController {
  _Seed(ExtendedAppSettings seed) : super(_NullStorage()) {
    state = seed;
  }
}

/// A NotebookLM account: lists [notebooks], or fails with [error]; with a
/// [hold] the answer waits for the test.
class _FakeClient implements NotebookLmClient {
  List<NlmNotebook> notebooks;
  NlmException? error;
  Completer<void>? hold;
  int listCalls = 0;

  _FakeClient({this.notebooks = const [], this.error, this.hold});

  @override
  Future<List<NlmNotebook>> listNotebooks({CancellationSignal? signal}) async {
    listCalls++;
    await hold?.future;
    if (error != null) throw error!;
    return notebooks;
  }

  @override
  Future<NlmNotebook> createNotebook(String title) =>
      throw UnimplementedError();
  @override
  Future<NlmAnswer> query(
    String notebookId,
    String question, {
    CancellationSignal? signal,
  }) => throw UnimplementedError();
  @override
  Future<void> research(
    String notebookId,
    String query, {
    required bool deep,
    CancellationSignal? signal,
  }) => throw UnimplementedError();
  @override
  Future<void> addUrls(String notebookId, List<String> urls) =>
      throw UnimplementedError();
  @override
  Future<List<NlmSource>> sources(
    String notebookId, {
    CancellationSignal? signal,
  }) => throw UnimplementedError();
}

const _libraries = [
  NlmNotebook(id: 'nb-a', title: 'Biblioteca Flutter', sourceCount: 48),
  NlmNotebook(id: 'nb-b', title: 'Appunti Go', sourceCount: 2),
];

/// No engine answers: the probe of «Parametri del modello» never starts on
/// its own, and nobody here starts it.
class _NoEngine implements ProbeHttp {
  @override
  Future<ProbeHttpResponse> postJson(
    String url,
    Map<String, Object?> body, {
    required Duration timeout,
    ProbeCancel? cancel,
  }) async => throw const ProbeHttpException('Nessun motore.');

  @override
  Future<Object?> getJson(
    String url, {
    Duration timeout = const Duration(seconds: 5),
  }) async => null;
}

/// The research profile of the defaults with [edit] applied to its JSON, as
/// a settings file that was edited would hold it.
ExtendedAppSettings _researchSettings(
  void Function(Map<String, Object?> research) edit,
) {
  final json =
      jsonDecode(jsonEncode(ModelProfiles.defaults.toJson()))
          as Map<String, Object?>;
  edit(
    (json['profiles']! as Map<String, Object?>)['research']!
        as Map<String, Object?>,
  );
  return ExtendedAppSettings(modelProfiles: ModelProfiles.fromJson(json));
}

void main() {
  late List<String> probed;

  setUp(_NullStorage.saved.clear);

  ProviderContainer containerFor({
    required _FakeClient client,
    bool searxngUp = true,
    ExtendedAppSettings settings = const ExtendedAppSettings(),
  }) {
    probed = [];
    return ProviderContainer(
      overrides: [
        extendedSettingsProvider.overrideWith((ref) => _Seed(settings)),
        notebookLmClientProvider.overrideWithValue(client),
        searxngProbeProvider.overrideWithValue((endpoint) async {
          probed.add(endpoint);
          return searxngUp;
        }),
      ],
    );
  }

  Future<void> mount(WidgetTester t, ProviderContainer container) async {
    await t.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          home: Scaffold(body: SingleChildScrollView(child: ResearchSection())),
        ),
      ),
    );
    await t.pumpAndSettle();
  }

  Future<void> check(WidgetTester t) async {
    await t.tap(find.byKey(const Key('research-nlm-check')));
    await t.pumpAndSettle();
  }

  /// Pumps the section on fakes: no `nlm` run, no connection. NotebookLM is
  /// asked once, by the button, unless [checked] is false.
  Future<ProviderContainer> pump(
    WidgetTester t, {
    required _FakeClient client,
    bool searxngUp = true,
    bool checked = true,
    ExtendedAppSettings settings = const ExtendedAppSettings(),
  }) async {
    final container = containerFor(
      client: client,
      searxngUp: searxngUp,
      settings: settings,
    );
    addTearDown(container.dispose);
    await mount(t, container);
    if (checked) await check(t);
    return container;
  }

  group('NotebookLM is only asked when the button is pressed', () {
    testWidgets('building the section makes no call', (t) async {
      final client = _FakeClient(notebooks: _libraries);

      await pump(t, client: client, checked: false);

      expect(client.listCalls, 0);
      expect(find.text('non controllato'), findsOneWidget);
      expect(find.text('Controlla NotebookLM'), findsOneWidget);
      expect(find.byType(CheckboxListTile), findsNothing);
    });

    testWidgets('pressing «Controlla NotebookLM» makes one call and shows '
        'the notebooks', (t) async {
      final client = _FakeClient(notebooks: _libraries);
      await pump(t, client: client, checked: false);

      await check(t);

      expect(client.listCalls, 1);
      expect(find.text('pronto · 2 notebook'), findsOneWidget);
      expect(find.byType(CheckboxListTile), findsNWidgets(2));
    });

    testWidgets('while it runs there is no second call', (t) async {
      final client = _FakeClient(
        notebooks: _libraries,
        hold: Completer<void>(),
      );
      await pump(t, client: client, checked: false);

      await t.tap(find.byKey(const Key('research-nlm-check')));
      await t.pump();
      expect(find.text('controllo…'), findsWidgets);
      expect(find.byKey(const Key('research-nlm-check')), findsNothing);
      expect(find.byKey(const Key('research-nlm-refresh')), findsOneWidget);
      expect(
        t
            .widget<SettingsRefreshButton>(
              find.byKey(const Key('research-nlm-refresh')),
            )
            .onPressed,
        isNull,
      );
      expect(client.listCalls, 1);

      client.hold!.complete();
      await t.pumpAndSettle();
      expect(client.listCalls, 1);
      expect(find.text('pronto · 2 notebook'), findsOneWidget);
    });

    testWidgets('the result is kept for the session: a section built again '
        'shows it without calling', (t) async {
      final client = _FakeClient(notebooks: _libraries);
      final container = await pump(t, client: client);
      expect(client.listCalls, 1);

      // Settings closed, then opened again.
      await t.pumpWidget(const SizedBox());
      await mount(t, container);

      expect(client.listCalls, 1);
      expect(find.text('pronto · 2 notebook'), findsOneWidget);
      expect(find.text('Biblioteca Flutter'), findsOneWidget);
      expect(find.byKey(const Key('research-nlm-check')), findsNothing);
    });

    testWidgets('a failure is kept too: no call again just by looking', (
      t,
    ) async {
      final client = _FakeClient(
        error: const NlmException(NlmFailure.missing, 'nlm non trovato'),
      );
      final container = await pump(t, client: client);

      await t.pumpWidget(const SizedBox());
      await mount(t, container);

      expect(client.listCalls, 1);
      expect(find.text('nlm non trovato'), findsOneWidget);
    });

    testWidgets('«Ricontrolla» is the way to ask again', (t) async {
      final client = _FakeClient(notebooks: _libraries);
      await pump(t, client: client);

      client.notebooks = [_libraries.first];
      await t.tap(find.byKey(const Key('research-nlm-refresh')));
      await t.pumpAndSettle();

      expect(client.listCalls, 2);
      expect(find.text('pronto · 1 notebook'), findsOneWidget);
    });

    testWidgets('the answer of a call that outlives the section lands in the '
        'cache, and nothing breaks', (t) async {
      final client = _FakeClient(
        notebooks: _libraries,
        hold: Completer<void>(),
      );
      final container = await pump(t, client: client, checked: false);
      await t.tap(find.byKey(const Key('research-nlm-check')));
      await t.pump();

      await t.pumpWidget(const SizedBox()); // the section is gone
      client.hold!.complete();
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);

      await mount(t, container);
      expect(client.listCalls, 1);
      expect(find.text('pronto · 2 notebook'), findsOneWidget);
    });

    testWidgets('the answer of a call that outlives the whole app state is '
        'dropped quietly', (t) async {
      final client = _FakeClient(
        notebooks: _libraries,
        hold: Completer<void>(),
      );
      final container = containerFor(client: client);
      await mount(t, container);
      await t.tap(find.byKey(const Key('research-nlm-check')));
      await t.pump();

      await t.pumpWidget(const SizedBox());
      container.dispose();
      client.hold!.complete();
      await t.pump();

      expect(t.takeException(), isNull);
    });

    testWidgets('libraries chosen before the first check are mentioned', (
      t,
    ) async {
      await pump(
        t,
        client: _FakeClient(notebooks: _libraries),
        checked: false,
        settings: const ExtendedAppSettings(
          researchSharedNotebooks: ['nb-a', 'nb-b'],
        ),
      );

      expect(
        find.textContaining('2 biblioteche condivise scelte'),
        findsOneWidget,
      );
    });
  });

  group('NotebookLM', () {
    testWidgets('an expired login says what to do', (t) async {
      await pump(
        t,
        client: _FakeClient(
          error: const NlmException(
            NlmFailure.authExpired,
            'Accesso scaduto: esegui `nlm login` nel terminale',
          ),
        ),
      );

      expect(
        find.text('Accesso scaduto: esegui `nlm login` nel terminale'),
        findsOneWidget,
      );
      expect(find.byType(CheckboxListTile), findsNothing);
    });

    testWidgets('no nlm: «nlm non trovato»', (t) async {
      await pump(
        t,
        client: _FakeClient(
          error: const NlmException(NlmFailure.missing, 'nlm non trovato'),
        ),
      );

      expect(find.text('nlm non trovato'), findsOneWidget);
    });

    testWidgets('any other failure shows its message', (t) async {
      await pump(
        t,
        client: _FakeClient(
          error: const NlmException(
            NlmFailure.failed,
            'NotebookLM non ha risposto in tempo',
          ),
        ),
      );

      expect(find.text('NotebookLM non ha risposto in tempo'), findsOneWidget);
    });

    testWidgets('ready: the count, the notebooks, and the note about the '
        'libraries', (t) async {
      await pump(t, client: _FakeClient(notebooks: _libraries));

      expect(find.text('pronto · 2 notebook'), findsOneWidget);
      expect(find.text('Biblioteca Flutter'), findsOneWidget);
      expect(find.text('Appunti Go'), findsOneWidget);
      expect(find.byType(CheckboxListTile), findsNWidgets(2));
      expect(
        find.text(
          'Le biblioteche sono interrogate solo nei progetti collegati a '
          'NotebookLM',
        ),
        findsOneWidget,
      );
    });

    testWidgets('ticking a notebook stores its id, unticking takes it off', (
      t,
    ) async {
      final c = await pump(t, client: _FakeClient(notebooks: _libraries));

      await t.tap(find.byKey(const Key('research-shared-nb-b')));
      await t.pumpAndSettle();
      expect(c.read(extendedSettingsProvider).researchSharedNotebooks, [
        'nb-b',
      ]);

      await t.tap(find.byKey(const Key('research-shared-nb-a')));
      await t.pumpAndSettle();
      expect(c.read(extendedSettingsProvider).researchSharedNotebooks, [
        'nb-b',
        'nb-a',
      ]);

      await t.tap(find.byKey(const Key('research-shared-nb-b')));
      await t.pumpAndSettle();
      expect(c.read(extendedSettingsProvider).researchSharedNotebooks, [
        'nb-a',
      ]);
    });

    testWidgets('a library already chosen shows ticked', (t) async {
      await pump(
        t,
        client: _FakeClient(notebooks: _libraries),
        settings: const ExtendedAppSettings(researchSharedNotebooks: ['nb-a']),
      );

      expect(
        t
            .widget<CheckboxListTile>(
              find.byKey(const Key('research-shared-nb-a')),
            )
            .value,
        isTrue,
      );
      expect(
        t
            .widget<CheckboxListTile>(
              find.byKey(const Key('research-shared-nb-b')),
            )
            .value,
        isFalse,
      );
    });

    testWidgets('a chosen library that is gone from the account can still be '
        'taken off', (t) async {
      final c = await pump(
        t,
        client: _FakeClient(notebooks: _libraries),
        settings: const ExtendedAppSettings(
          researchSharedNotebooks: ['nb-gone'],
        ),
      );

      await t.tap(find.byKey(const Key('research-shared-nb-gone')));
      await t.pumpAndSettle();

      expect(c.read(extendedSettingsProvider).researchSharedNotebooks, isEmpty);
    });

    testWidgets('«Ricontrolla» asks the account again', (t) async {
      final client = _FakeClient(notebooks: _libraries);
      await pump(t, client: client);
      expect(client.listCalls, 1);

      await t.tap(find.byKey(const Key('research-nlm-refresh')));
      await t.pumpAndSettle();

      expect(client.listCalls, 2);
    });
  });

  group('SearXNG', () {
    testWidgets('reachable', (t) async {
      await pump(t, client: _FakeClient(), searxngUp: true);

      expect(find.text('raggiungibile'), findsOneWidget);
      expect(probed, ['http://127.0.0.1:8888']);
      expect(
        t
            .widget<TextField>(find.byKey(const Key('research-searxng-field')))
            .controller!
            .text,
        'http://127.0.0.1:8888',
      );
    });

    testWidgets('off: says how to start it', (t) async {
      await pump(t, client: _FakeClient(), searxngUp: false);

      expect(find.text('spento'), findsOneWidget);
      expect(
        find.textContaining('docker compose -f ~/ai/compose/search.yml up -d'),
        findsOneWidget,
      );
    });

    testWidgets('saving an address that is not local is refused, and nothing '
        'changes', (t) async {
      final c = await pump(t, client: _FakeClient());

      await t.enterText(
        find.byKey(const Key('research-searxng-field')),
        'http://search.example.com:8888',
      );
      await t.tap(find.byKey(const Key('research-searxng-save')));
      await t.pumpAndSettle();

      expect(find.text('Solo indirizzi locali (127.0.0.1)'), findsOneWidget);
      expect(
        c.read(extendedSettingsProvider).researchSearxngEndpoint,
        'http://127.0.0.1:8888',
      );
      expect(probed, hasLength(1), reason: 'only the first probe');
    });

    testWidgets('a LAN address is not local either', (t) async {
      final c = await pump(t, client: _FakeClient());

      await t.enterText(
        find.byKey(const Key('research-searxng-field')),
        'http://192.168.1.20:8888',
      );
      await t.tap(find.byKey(const Key('research-searxng-save')));
      await t.pumpAndSettle();

      expect(find.text('Solo indirizzi locali (127.0.0.1)'), findsOneWidget);
      expect(
        c.read(extendedSettingsProvider).researchSearxngEndpoint,
        'http://127.0.0.1:8888',
      );
    });

    testWidgets('a local address is saved, and probed again', (t) async {
      final c = await pump(t, client: _FakeClient());

      await t.enterText(
        find.byKey(const Key('research-searxng-field')),
        '  http://localhost:9999  ',
      );
      await t.tap(find.byKey(const Key('research-searxng-save')));
      await t.pumpAndSettle();

      expect(find.text('Solo indirizzi locali (127.0.0.1)'), findsNothing);
      expect(
        c.read(extendedSettingsProvider).researchSearxngEndpoint,
        'http://localhost:9999',
      );
      expect(probed.last, 'http://localhost:9999');
    });

    testWidgets('an empty address is allowed: SearXNG is skipped', (t) async {
      final c = await pump(t, client: _FakeClient());

      await t.enterText(find.byKey(const Key('research-searxng-field')), '');
      await t.tap(find.byKey(const Key('research-searxng-save')));
      await t.pumpAndSettle();

      expect(c.read(extendedSettingsProvider).researchSearxngEndpoint, '');
      expect(find.text('non usato'), findsOneWidget);
    });

    testWidgets('after an error, a good address clears the message', (t) async {
      await pump(t, client: _FakeClient());
      final field = find.byKey(const Key('research-searxng-field'));

      await t.enterText(field, 'https://example.com');
      await t.tap(find.byKey(const Key('research-searxng-save')));
      await t.pumpAndSettle();
      expect(find.text('Solo indirizzi locali (127.0.0.1)'), findsOneWidget);

      await t.enterText(field, 'http://127.0.0.1:8888');
      await t.tap(find.byKey(const Key('research-searxng-save')));
      await t.pumpAndSettle();
      expect(find.text('Solo indirizzi locali (127.0.0.1)'), findsNothing);
    });
  });

  group('«Lascia ragionare il modello durante la ricerca»', () {
    const switchKey = Key('research-reasoning-switch');

    bool switchIsOn(WidgetTester t) => t
        .widget<Switch>(
          find.descendant(
            of: find.byKey(switchKey),
            matching: find.byType(Switch),
          ),
        )
        .value;

    ModelProfile research(ProviderContainer c) =>
        c.read(modelProfilesProvider).profileFor(ModelProfileId.research);

    testWidgets('is off by default, with the reason spelled out and a '
        'pointer to the lengths and times of the research', (t) async {
      await pump(t, client: _FakeClient(), checked: false);

      expect(
        find.text('Lascia ragionare il modello durante la ricerca'),
        findsOneWidget,
      );
      expect(switchIsOn(t), isFalse);
      expect(
        find.textContaining('Spento, il modello risponde subito'),
        findsOneWidget,
      );
      expect(
        find.textContaining('Acceso, si aggiunge lo spazio per ragionare'),
        findsOneWidget,
      );
      // The pointer names the whole path: the section lives in Strumenti,
      // the parameters in Motore.
      final link = t.widget<SettingsLinkRow>(
        find.byKey(const ValueKey('research.paramsLink')),
      );
      expect(link.title, 'Lunghezze e tempi della ricerca');
      expect(
        link.subtitle,
        'In Impostazioni → Motore → Parametri del modello, profilo '
        '«Ricerca».',
      );
      expect(link.subtitle, contains(kSettingsModelParams));
      // No exception to tell: the defaults have a choice per profile only.
      expect(find.textContaining('Eccezioni per riga'), findsNothing);
    });

    // «in Parametri del modello → Ricerca» was written when the section
    // shared its tab with those parameters: from Strumenti it led nowhere.
    // The row opens the page, on the profile of the research.
    testWidgets('the row under the switch opens «Parametri del modello» on '
        'the profile «Ricerca»', (t) async {
      t.view.physicalSize = const Size(1400, 6000);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final container = ProviderContainer(
        overrides: [
          extendedSettingsProvider.overrideWith(
            (ref) =>
                _Seed(const ExtendedAppSettings(aiBackendPreset: 'ollama')),
          ),
          notebookLmClientProvider.overrideWithValue(_FakeClient()),
          searxngProbeProvider.overrideWithValue((_) async => false),
          // What «Parametri del modello» reads: no engine, no probe, no run.
          enginesLiveProvider.overrideWith(
            (ref) async => const EngineLive(up: {}),
          ),
          qwenPropsProvider.overrideWith((ref) async => null),
          mcpToolCountProvider.overrideWithValue(0),
          paramProbeProvider.overrideWithValue(ParamProbe(http: _NoEngine())),
          inferenceGateProvider.overrideWithValue(InferenceGate()),
          chatTaskRunningProvider.overrideWithValue(false),
        ],
      );
      addTearDown(container.dispose);
      // Another profile was the last one open on the page.
      container.read(selectedModelProfileProvider.notifier).state =
          ModelProfileId.chat;
      await mount(t, container);

      await t.tap(find.byKey(const ValueKey('research.paramsLink')));
      await t.pumpAndSettle();

      expect(find.byType(ModelParamsPage), findsOneWidget);
      expect(
        container.read(selectedModelProfileProvider),
        ModelProfileId.research,
      );
      expect(find.text('Profilo: Ricerca'), findsOneWidget);
      // It only opens: nothing is written.
      expect(_NullStorage.saved, isEmpty);
    });

    testWidgets('writes the Ricerca profile\'s reasoning, the field the '
        'profile editor writes: on, then off again', (t) async {
      final c = await pump(t, client: _FakeClient(), checked: false);
      expect(research(c).thinking, ThinkingMode.off);

      await t.tap(find.byKey(switchKey));
      await t.pumpAndSettle();
      expect(research(c).thinking, ThinkingMode.on);
      expect(switchIsOn(t), isTrue);
      // What the next call of every research row will say.
      for (final use in ModelUse.values.where(
        (u) => u.profile == ModelProfileId.research,
      )) {
        expect(
          resolveModelParams(c.read(modelProfilesProvider), use).thinking,
          ThinkingMode.on,
          reason: '$use',
        );
      }

      await t.tap(find.byKey(switchKey));
      await t.pumpAndSettle();
      expect(research(c).thinking, ThinkingMode.off);
      expect(switchIsOn(t), isFalse);
    });

    testWidgets('changes nothing else: the other profiles, the rows and the '
        'ceiling stay as they were, and it is saved', (t) async {
      final c = await pump(
        t,
        client: _FakeClient(),
        checked: false,
        settings: _researchSettings((r) {
          r['researchCeilingMin'] = 30;
          ((r['calls']! as Map<String, Object?>)['researchNote']!
                  as Map<String, Object?>)['answerTokens'] =
              1000;
        }),
      );
      final before = c.read(modelProfilesProvider).toJson();

      await t.tap(find.byKey(switchKey));
      await t.pumpAndSettle();

      final after =
          jsonDecode(jsonEncode(c.read(modelProfilesProvider).toJson()))
              as Map<String, Object?>;
      final expected = jsonDecode(jsonEncode(before)) as Map<String, Object?>;
      ((expected['profiles']! as Map<String, Object?>)['research']!
              as Map<String, Object?>)['thinking'] =
          'on';
      expect(after, expected);
      expect(research(c).researchCeiling, const Duration(minutes: 30));
      expect(_NullStorage.saved, hasLength(1));
      expect(
        _NullStorage.saved.single.modelProfiles
            .profileFor(ModelProfileId.research)
            .thinking,
        ThinkingMode.on,
      );
    });

    testWidgets('keeps what a newer build wrote in the profiles: the keys it '
        'does not know come back out of the save', (t) async {
      final c = await pump(
        t,
        client: _FakeClient(),
        checked: false,
        settings: _researchSettings((r) => r['futureKey'] = {'a': 1}),
      );

      await t.tap(find.byKey(switchKey));
      await t.pumpAndSettle();

      final saved =
          jsonDecode(
                jsonEncode(_NullStorage.saved.single.modelProfiles.toJson()),
              )
              as Map<String, Object?>;
      final researchJson =
          (saved['profiles']! as Map<String, Object?>)['research']!
              as Map<String, Object?>;
      expect(researchJson['futureKey'], {'a': 1});
      expect(researchJson['thinking'], 'on');
      expect(research(c).unknown['futureKey'], {'a': 1});
    });

    testWidgets('fits a narrow column, rows that differ included', (t) async {
      t.view.physicalSize = const Size(340, 900);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await pump(
        t,
        client: _FakeClient(),
        checked: false,
        settings: _researchSettings((r) {
          r['thinking'] = 'on';
          final calls = r['calls']! as Map<String, Object?>;
          for (final use in calls.keys) {
            (calls[use]! as Map<String, Object?>)['thinking'] = 'off';
          }
        }),
      );
      expect(find.byKey(switchKey), findsOneWidget);
      expect(
        find.textContaining(
          'Eccezioni per riga: spento nelle domande, nelle note, nel testo '
          'proposto, nel controllo e nel contesto delle fonti',
        ),
        findsOneWidget,
      );
      expect(t.takeException(), isNull);
    });

    testWidgets('shows the switch on when the profile reasons', (t) async {
      await pump(
        t,
        client: _FakeClient(),
        checked: false,
        settings: _researchSettings((r) => r['thinking'] = 'on'),
      );
      expect(switchIsOn(t), isTrue);
      expect(find.textContaining('Eccezioni per riga'), findsNothing);
    });

    testWidgets('says when a row differs, and stays on the profile\'s value: '
        '«acceso nel testo proposto»', (t) async {
      final c = await pump(
        t,
        client: _FakeClient(),
        checked: false,
        settings: _researchSettings(
          (r) => (r['calls']! as Map<String, Object?>)['researchCompose'] = {
            'answerTokens': 3000,
            'temperature': 0.3,
            'thinking': 'on',
          },
        ),
      );

      expect(switchIsOn(t), isFalse);
      expect(
        find.textContaining('Eccezioni per riga: acceso nel testo proposto'),
        findsOneWidget,
      );

      // Turning the profile on does not touch the row's own choice, and the
      // exception goes away: the row now says what the profile says.
      await t.tap(find.byKey(switchKey));
      await t.pumpAndSettle();
      expect(research(c).thinking, ThinkingMode.on);
      expect(
        research(c).calls[ModelUse.researchCompose]!.thinking,
        ThinkingMode.on,
      );
      expect(find.textContaining('Eccezioni per riga'), findsNothing);
    });

    testWidgets('names every row that differs, grouped by what it does', (
      t,
    ) async {
      await pump(
        t,
        client: _FakeClient(),
        checked: false,
        settings: _researchSettings((r) {
          r['thinking'] = 'on';
          final calls = r['calls']! as Map<String, Object?>;
          for (final use in ['researchNote', 'researchAudit']) {
            (calls[use]! as Map<String, Object?>)['thinking'] = 'off';
          }
          (calls['researchQuestions']! as Map<String, Object?>)['thinking'] =
              'engineDefault';
        }),
      );

      expect(
        find.textContaining(
          'Eccezioni per riga: predefinito del motore nelle domande; '
          'spento nelle note e nel controllo',
        ),
        findsOneWidget,
      );
    });
  });
}
