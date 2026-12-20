import 'dart:async';

import 'package:brainiac_plus/core/image_engine/comfy_state.dart';
import 'package:brainiac_plus/core/image_engine/io/comfy_container.dart';
import 'package:brainiac_plus/core/services/comfyui_client.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/providers/image_engine_providers.dart';
import 'package:brainiac_plus/features/settings/screens/pages/comfy_log_page.dart';
import 'package:brainiac_plus/features/settings/services/extended_settings_storage.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/ds4_log_panel.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../images_fakes.dart';

class _NullStorage extends ExtendedSettingsStorage {
  @override
  Future<ExtendedAppSettings?> load() async => null;
  @override
  Future<void> save(ExtendedAppSettings settings) async {}
}

class _Seed extends ExtendedSettingsController {
  _Seed(String endpoint) : super(_NullStorage()) {
    state = ExtendedAppSettings(
      imageBackend: ExtendedAppSettings.imageBackendComfyui,
      imageEndpoint: endpoint,
    );
  }
}

const _internal =
    '{"entries": [{"t": "1", "m": "got prompt\\n"}, {"t": "2", "m": "done\\n"}]}';

/// The page over the settings: Docker says [lookup] of the container and
/// `docker logs` prints [log] (or waits for [logHold]); ComfyUI at
/// [endpoint] [answers] or not.
Future<FakeComfyContainerControl> _open(
  WidgetTester tester, {
  required ContainerLookup lookup,
  String log = '',
  Completer<String>? logHold,
  bool answers = false,
  String endpoint = 'http://127.0.0.1:8188',
}) async {
  SharedPreferences.setMockInitialValues({});
  tester.view.physicalSize = const Size(1280, 2400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final docker = FakeComfyContainerControl(lookup: lookup, log: log)
    ..logHold = logHold;
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        extendedSettingsProvider.overrideWith((ref) => _Seed(endpoint)),
        ...imageFakes(
          docker: docker,
          live: ComfyLive(answers: answers),
          comfy: (endpoint) => fakeComfyClient(
            endpoint,
            get: (url, timeout) async => url.path == '/internal/logs/raw'
                ? const ComfyHttpReply(200, _internal)
                : const ComfyHttpReply(404, ''),
          ),
        ),
      ],
      child: MaterialApp(
        theme: ThemeData.dark(),
        home: const Scaffold(body: Text('la scheda')),
      ),
    ),
  );
  unawaited(ComfyLogPage.open(tester.element(find.text('la scheda'))));
  // A busy pill spins forever: pumpAndSettle would never return.
  for (var i = 0; i < 5; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
  return docker;
}

void main() {
  testWidgets('with our container it shows docker logs', (tester) async {
    final docker = await _open(
      tester,
      lookup: ourComfyContainer(),
      log: 'Starting server\nplain line\n',
    );
    expect(find.text('Log di ComfyUI (container Docker)'), findsOneWidget);
    expect(find.textContaining('plain line'), findsOneWidget);
    expect(docker.calls, contains('logs'));
    expect(
      find.text(
        "Cosa scrive ComfyUI: aggiornamento all'avvio, nodi caricati, "
        'prompt, errori.',
      ),
      findsOneWidget,
    );
    expect(find.byType(Ds4LogPanel), findsOneWidget);
  });

  // Review ORD-5: the hints under «Cosa vuol dire» are the chat engines'
  // (a server script, «Ferma …», «Togli … da Ollama»): wrong for ComfyUI.
  testWidgets('no hint of the chat engines over ComfyUI\'s log', (
    tester,
  ) async {
    await _open(
      tester,
      lookup: ourComfyContainer(),
      log:
          '2026-11-24T10:03:12Z FileNotFoundError: [Errno 2] No such file or '
          "directory: '/comfyui/models/loras/gone.safetensors'\n"
          '2026-11-24T10:04:40Z torch.OutOfMemoryError: HIP out of memory\n',
    );
    expect(find.textContaining('gone.safetensors'), findsOneWidget);
    expect(find.text('Cosa vuol dire'), findsNothing);
    expect(find.textContaining('script del server'), findsNothing);
    expect(find.textContaining('da Ollama'), findsNothing);
  });

  // Review control-4: the panel read again every 3 s while the read before
  // still ran; with Docker hung, a `docker logs` process (killed only at
  // 20 s) started every 3 s.
  testWidgets('a docker logs that does not end: no second one while it '
      'runs', (tester) async {
    final docker = await _open(
      tester,
      lookup: ourComfyContainer(),
      logHold: Completer<String>(),
    );
    await tester.pump(const Duration(seconds: 21));
    expect(docker.calls.where((c) => c == 'logs'), hasLength(1));
  });

  // Review control-3 (fix A's carry A3): the card does not drive our
  // container for an address on another port; its log is not the log of
  // the ComfyUI at that address.
  testWidgets('ours on another port than the address, which answers: the '
      'server\'s own log, never docker logs', (tester) async {
    final docker = await _open(
      tester,
      lookup: ourComfyContainer(),
      log: 'the 8188 container\n',
      answers: true,
      endpoint: 'http://127.0.0.1:8189',
    );
    expect(find.text('Log di ComfyUI (dal server)'), findsOneWidget);
    expect(find.textContaining('got prompt'), findsOneWidget);
    expect(find.textContaining('the 8188 container'), findsNothing);
    expect(docker.calls, isNot(contains('logs')));
  });

  testWidgets('ours on another port than the address, which is silent: why '
      'there is no log, and no docker logs', (tester) async {
    final docker = await _open(
      tester,
      lookup: ourComfyContainer(),
      log: 'the 8188 container\n',
      endpoint: 'http://127.0.0.1:8189',
    );
    expect(find.byKey(const ValueKey('engine.log.none')), findsOneWidget);
    expect(
      find.text(
        'ComfyUI non ha un log da leggere qui: l\'indirizzo di ComfyUI non è '
        'quello del container comfyui (la app non ne legge il log) e ComfyUI '
        'non risponde.',
      ),
      findsOneWidget,
    );
    expect(docker.calls, isNot(contains('logs')));
  });

  testWidgets('not ours but answering: the server\'s own log', (tester) async {
    final docker = await _open(
      tester,
      lookup: const ContainerLookup(ContainerVerdict.notOurs),
      answers: true,
    );
    expect(find.text('Log di ComfyUI (dal server)'), findsOneWidget);
    expect(find.textContaining('got prompt'), findsOneWidget);
    expect(docker.calls, isNot(contains('logs')));
  });

  for (final v in [
    ContainerVerdict.missing,
    ContainerVerdict.dockerUnavailable,
  ]) {
    testWidgets('$v and answering: the server\'s own log', (tester) async {
      final docker = await _open(
        tester,
        lookup: ContainerLookup(v),
        answers: true,
      );
      expect(find.text('Log di ComfyUI (dal server)'), findsOneWidget);
      expect(find.textContaining('got prompt'), findsOneWidget);
      expect(docker.calls, isNot(contains('logs')));
    });
  }

  // The container is there, only not ours: the card's words for it, never
  // «non c'è» (final review M7). One sentence per verdict.
  testWidgets('notOurs and silent: the no-log card says the container is '
      'not ours', (tester) async {
    final docker = await _open(
      tester,
      lookup: const ContainerLookup(ContainerVerdict.notOurs),
    );
    expect(find.byKey(const ValueKey('engine.log.none')), findsOneWidget);
    expect(
      find.text(
        'ComfyUI non ha un log da leggere qui: il container comfyui non viene '
        'da ~/ai/compose/comfy.yml (la app non lo comanda) e ComfyUI non '
        'risponde.',
      ),
      findsOneWidget,
    );
    expect(find.textContaining("non c'è"), findsNothing);
    expect(docker.calls, isNot(contains('logs')));
  });

  testWidgets('Docker silent too: the no-log card says so, not that the '
      'container is missing', (tester) async {
    final docker = await _open(
      tester,
      lookup: const ContainerLookup(
        ContainerVerdict.dockerUnavailable,
        reason: 'Docker non risponde: permesso negato',
      ),
    );
    expect(
      find.text(
        'ComfyUI non ha un log da leggere qui: Docker non risponde e ComfyUI '
        'nemmeno.',
      ),
      findsOneWidget,
    );
    expect(find.textContaining("non c'è"), findsNothing);
    expect(docker.calls, isNot(contains('logs')));
  });

  // Review ORD-3: no docker binary is not Docker that does not answer.
  testWidgets('no Docker installed: the no-log card says so', (tester) async {
    final docker = await _open(
      tester,
      lookup: const ContainerLookup(
        ContainerVerdict.noDocker,
        reason: 'Docker non è installato',
      ),
    );
    expect(
      find.text(
        'ComfyUI non ha un log da leggere qui: Docker non è installato e '
        'ComfyUI non risponde.',
      ),
      findsOneWidget,
    );
    expect(docker.calls, isNot(contains('logs')));
  });

  testWidgets('neither: the no-log card, and docker logs never runs', (
    tester,
  ) async {
    final docker = await _open(
      tester,
      lookup: const ContainerLookup(ContainerVerdict.missing),
    );
    expect(
      find.text(
        'ComfyUI non ha un log da leggere qui: il container comfyui non c\'è '
        'e ComfyUI non risponde.',
      ),
      findsOneWidget,
    );
    expect(docker.calls, isNot(contains('logs')));
  });

  // Review ORD-4: «Starting server» comes after ComfyUI loaded its custom
  // nodes, so the errors of this start's packs were never counted. The
  // start is the container's (`State.StartedAt`), against Docker's stamps.
  group('comfyLogErrors', () {
    final start = DateTime.parse('2026-11-24T10:00:00.123456Z');

    test('counts the errors since the container\'s last start: a pack that '
        'fails to import before «Starting server» too', () {
      const log =
          '2026-11-23T18:49:46.4Z Traceback (most recent call last):\n'
          '2026-11-23T18:49:46.4Z [ERROR] ieri\n'
          '2026-11-24T10:00:05.2Z Requirement already satisfied: torch\n'
          '2026-11-24T10:01:40.25Z Traceback (most recent call last):\n'
          "2026-11-24T10:01:40.3Z ModuleNotFoundError: No module named 'gguf'\n"
          '2026-11-24T10:01:45Z Starting server\n'
          '2026-11-24T10:03:12Z [ERROR] !!! Exception during processing !!!\n';
      expect(comfyLogErrors(log, startedAt: start), 2);
    });

    test('a line stamped at the start counts; one a microsecond before '
        'does not', () {
      expect(
        comfyLogErrors(
          '2026-11-24T10:00:00.123455Z [ERROR] prima\n'
          '2026-11-24T10:00:00.123456789Z [ERROR] subito\n',
          startedAt: start,
        ),
        1,
      );
    });

    test('a line without a stamp goes with the one before it', () {
      expect(
        comfyLogErrors(
          '2026-11-23T18:49:46Z old\n'
          'Traceback (most recent call last):\n'
          '2026-11-24T10:01:40Z new\n'
          'Traceback (most recent call last):\n',
          startedAt: start,
        ),
        1,
      );
    });

    test('the start not known: the whole log counts', () {
      const tb = 'Traceback (most recent call last):\n  boom\n';
      expect(comfyLogErrors('$tb[ERROR] y\nStarting server\n$tb'), 3);
      expect(comfyLogErrors(''), 0);
    });
  });
}
