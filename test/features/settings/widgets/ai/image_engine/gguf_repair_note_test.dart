// The note of a ComfyUI-GGUF that does not load (spec
// 2026-11-23-image-engine-deck, §8.5): what it says, its one repair and the
// restart after it. Every door is faked: no docker, no pip, no ComfyUI.
import 'dart:async';

import 'package:brainiac_plus/core/image_engine/comfy_state.dart';
import 'package:brainiac_plus/core/image_engine/comfy_templates.dart';
import 'package:brainiac_plus/core/image_engine/io/comfy_container.dart';
import 'package:brainiac_plus/core/image_engine/io/comfy_setup_reader.dart';
import 'package:brainiac_plus/core/theme/app_theme.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/providers/image_engine_providers.dart';
import 'package:brainiac_plus/features/settings/services/extended_settings_storage.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/image_engine/gguf_repair_note.dart';
import 'package:brainiac_plus/features/settings/widgets/settings_action.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../images_fakes.dart';

class _NullStorage extends ExtendedSettingsStorage {
  @override
  Future<ExtendedAppSettings?> load() async => null;
  @override
  Future<void> save(ExtendedAppSettings settings) async {}
}

class _Seed extends ExtendedSettingsController {
  _Seed() : super(_NullStorage()) {
    state = const ExtendedAppSettings(
      imageBackend: ExtendedAppSettings.imageBackendComfyui,
    );
  }
}

NodeFacts _nodes({required bool gguf}) => NodeFacts(
  nodes: {'KSampler', if (gguf) 'UnetLoaderGGUF'},
  apiNodes: const {},
  customPacks: {if (gguf) 'ComfyUI-GGUF'},
);

const _missing =
    "ModuleNotFoundError: No module named 'gguf'\n"
    'Cannot import /comfyui/custom_nodes/ComfyUI-GGUF module for custom nodes';

const _reasoned =
    "ComfyUI-GGUF non si carica: manca il pacchetto Python gguf. Le ricette "
    "GGUF (FLUX.1 dev, i GGUF di unsloth) non girano.";
const _plain =
    'ComfyUI-GGUF non si carica. Le ricette GGUF (FLUX.1 dev, i GGUF di '
    'unsloth) non girano.';
// Review ORD-7: the note named a line to add to the start script but never
// showed it, and «per tenerla» had no noun to refer to.
const _pip =
    '/opt/venv/bin/pip install -r '
    '/comfyui/custom_nodes/ComfyUI-GGUF/requirements.txt';
const _runs = 'Il pulsante esegue, nel container:';
const _persist =
    'I pacchetti installati così si perdono se il container viene ricreato: '
    'per tenerli, aggiungi la stessa riga a ~/ai/scripts/comfyui_entrypoint.sh '
    '(lo modifichi tu, la app no).';

/// The pip line, as text to select and copy.
final _command = find.byWidgetPredicate(
  (w) => w is SelectableText && w.data == _pip,
);

/// The note on its own: ComfyUI-GGUF's folder there ([folder]) and its
/// loader among ComfyUI's nodes ([gguf]); `docker logs` prints [log]; Docker
/// says [lookup] of the container (ours, the card driving it, by default).
Future<FakeComfyContainerControl> _pump(
  WidgetTester t, {
  bool folder = true,
  bool gguf = false,
  String log = _missing,
  ContainerLookup? lookup,
  FakeComfyContainerControl? docker,
  ComfyLive live = const ComfyLive(),
}) async {
  SharedPreferences.setMockInitialValues({});
  final fake =
      docker ??
      FakeComfyContainerControl(
        log: log,
        lookup: lookup ?? ourComfyContainer(),
      );
  final c = ProviderContainer(
    overrides: [
      extendedSettingsProvider.overrideWith((ref) => _Seed()),
      ...imageFakes(
        docker: fake,
        live: live,
        setup: ComfySetup(customNodeFolders: [if (folder) 'ComfyUI-GGUF']),
      ),
      comfyNodeFactsProvider.overrideWith((ref) async => _nodes(gguf: gguf)),
    ],
  );
  addTearDown(c.dispose);
  await t.pumpWidget(
    UncontrolledProviderScope(
      container: c,
      child: MaterialApp(
        theme: AppTheme.darkTheme,
        home: const Scaffold(
          body: SingleChildScrollView(child: GgufRepairNote()),
        ),
      ),
    ),
  );
  await _settle(t);
  return fake;
}

Future<void> _settle(WidgetTester t) async {
  for (var i = 0; i < 6; i++) {
    await t.pump(const Duration(milliseconds: 10));
  }
}

Finder _key(String k) => find.byKey(ValueKey(k));

void main() {
  group('ggufReason', () {
    test('names the missing package', () {
      expect(ggufReason(_missing), 'manca il pacchetto Python gguf');
    });
    test('says nothing without it', () {
      expect(ggufReason(''), isNull);
      expect(ggufReason('Traceback: boom'), isNull);
    });
  });

  group('the note', () {
    testWidgets('says why, offers the repair, shows the line it runs and '
        'where to keep it', (t) async {
      await _pump(t);
      expect(find.text(_reasoned), findsOneWidget);
      expect(
        find.text('Installa le dipendenze di ComfyUI-GGUF'),
        findsOneWidget,
      );
      expect(find.text(_runs), findsOneWidget);
      expect(_command, findsOneWidget);
      expect(find.text(_persist), findsOneWidget);
      // The line is the one the repair runs inside the container.
      expect(ComfyContainerControl.ggufRepairCommand.join(' '), _pip);
    });

    testWidgets('without a known reason: the sentence without it', (t) async {
      await _pump(t, log: '');
      expect(find.text(_plain), findsOneWidget);
      expect(
        find.text('Installa le dipendenze di ComfyUI-GGUF'),
        findsOneWidget,
      );
      expect(find.text(_persist), findsOneWidget);
    });

    testWidgets('absent when GGUF loads', (t) async {
      final docker = await _pump(t, gguf: true);
      expect(_key('image.engine.gguf'), findsNothing);
      expect(docker.calls, isNot(contains('logs')));
    });

    testWidgets('absent when the folder is not there', (t) async {
      final docker = await _pump(t, folder: false);
      expect(_key('image.engine.gguf'), findsNothing);
      expect(docker.calls, isNot(contains('logs')));
    });
  });

  // `docker logs` is read only for our container (spec §9), and the repair
  // is offered only where the card drives it: the door would refuse it
  // anyway. Elsewhere the note still says what does not load (final review
  // M1).
  group('only for our container, which the card drives', () {
    for (final (what, lookup) in [
      ('a container not ours', const ContainerLookup(ContainerVerdict.notOurs)),
      ('no container', const ContainerLookup(ContainerVerdict.missing)),
      (
        'Docker not answering',
        const ContainerLookup(
          ContainerVerdict.dockerUnavailable,
          reason: 'Docker non risponde: permesso negato',
        ),
      ),
      (
        'ours, publishing another port',
        const ContainerLookup(
          ContainerVerdict.ours,
          info: ComfyContainerInfo(
            running: true,
            status: 'running',
            service: 'comfyui',
            configFiles: ['/home/tester/ai/compose/comfy.yml'],
            publishedPorts: [8190],
          ),
        ),
      ),
    ]) {
      testWidgets('$what: what does not load, no repair, no docker logs', (
        t,
      ) async {
        final docker = await _pump(t, lookup: lookup);
        expect(find.text(_plain), findsOneWidget);
        expect(
          find.text('Installa le dipendenze di ComfyUI-GGUF'),
          findsNothing,
        );
        expect(find.text(_persist), findsNothing);
        expect(_command, findsNothing);
        expect(docker.calls, isNot(contains('logs')));
      });
    }
  });

  group('the repair', () {
    testWidgets('asks first; Annulla repairs nothing', (t) async {
      final docker = await _pump(t);
      await t.tap(find.text('Installa le dipendenze di ComfyUI-GGUF'));
      await _settle(t);
      expect(find.text('Installare le dipendenze?'), findsOneWidget);
      expect(
        find.text(
          "Scarica da PyPI i pacchetti di ComfyUI-GGUF dentro il container, "
          "come fa lo script d'avvio.\n"
          'Esegue nel container comfyui: $_pip',
        ),
        findsOneWidget,
      );
      await t.tap(find.text('Annulla'));
      await _settle(t);
      expect(docker.calls, isNot(contains('repairGguf')));
    });

    testWidgets('once, then offers «Riavvia»', (t) async {
      final docker = await _pump(t);
      expect(_key('image.engine.gguf.restart'), findsNothing);
      await t.tap(find.text('Installa le dipendenze di ComfyUI-GGUF'));
      await _settle(t);
      await t.tap(find.text('Installa'));
      await _settle(t);
      expect(docker.calls.where((c) => c == 'repairGguf'), hasLength(1));
      expect(_key('image.engine.gguf.restart'), findsOneWidget);
    });

    testWidgets('«Riavvia» warns of a job in the queue, as the card does, '
        'and restarts once', (t) async {
      final docker = await _pump(
        t,
        live: const ComfyLive(answers: true, queue: (running: 1, pending: 2)),
      );
      await t.tap(find.text('Installa le dipendenze di ComfyUI-GGUF'));
      await _settle(t);
      await t.tap(find.text('Installa'));
      await _settle(t);
      await t.tap(_key('image.engine.gguf.restart'));
      await _settle(t);
      expect(find.text('Riavviare ComfyUI?'), findsOneWidget);
      expect(
        find.textContaining(
          'ComfyUI sta lavorando (1 in corso, 2 in attesa): riavviarlo li '
          'interrompe.',
        ),
        findsOneWidget,
      );
      await t.tap(find.text('Riavvia').last);
      await _settle(t);
      expect(docker.calls.where((c) => c == 'stop'), hasLength(1));
      // Let the restart's waits run out.
      await t.pump(const Duration(seconds: 1));
      await t.pump(const Duration(seconds: 1));
    });

    testWidgets('«Riavvia» with a queue the app could not read says it '
        'cannot see what ComfyUI does, as the card does', (t) async {
      final docker = await _pump(t, live: const ComfyLive(answers: true));
      await t.tap(find.text('Installa le dipendenze di ComfyUI-GGUF'));
      await _settle(t);
      await t.tap(find.text('Installa'));
      await _settle(t);
      await t.tap(_key('image.engine.gguf.restart'));
      await _settle(t);
      expect(find.text('Riavviare ComfyUI?'), findsOneWidget);
      expect(
        find.textContaining(
          'La app non vede cosa sta facendo ComfyUI: riavviarlo può '
          'interrompere un lavoro in corso.',
        ),
        findsOneWidget,
      );
      await t.tap(find.text('Annulla'));
      await _settle(t);
      expect(docker.calls, isNot(contains('stop')));
    });

    testWidgets('a failure offers no «Riavvia»', (t) async {
      final docker = FakeComfyContainerControl(
        log: _missing,
        lookup: ourComfyContainer(),
      )..answers['repairGguf'] = (ok: false, message: 'pip: boom');
      await _pump(t, docker: docker);
      await t.tap(find.text('Installa le dipendenze di ComfyUI-GGUF'));
      await _settle(t);
      await t.tap(find.text('Installa'));
      await _settle(t);
      expect(_key('image.engine.gguf.restart'), findsNothing);
    });

    testWidgets('the button waits while the controller acts', (t) async {
      final docker = FakeComfyContainerControl(
        log: _missing,
        lookup: ourComfyContainer(),
      );
      docker.holds['repairGguf'] = Completer();
      await _pump(t, docker: docker);
      await t.tap(find.text('Installa le dipendenze di ComfyUI-GGUF'));
      await _settle(t);
      await t.tap(find.text('Installa'));
      await _settle(t);
      final button = t.widget<SettingsAction>(_key('image.engine.gguf.repair'));
      expect(button.onPressed, isNull);
      docker.holds['repairGguf']!.complete((ok: true, message: ''));
      await _settle(t);
    });
  });
}
