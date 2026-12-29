import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/features/ai_assistant/knowledge/graph_recorder.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/knowledge_graph_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/observability/metrics_providers.dart';
import 'package:brainiac_plus/features/ai_assistant/observability/otlp_exporter.dart';
import 'package:brainiac_plus/features/ai_assistant/usage/gpu_energy_meter.dart';
import 'package:brainiac_plus/features/ai_assistant/usage/usage_ledger.dart';
import 'package:brainiac_plus/features/ai_assistant/usage/usage_providers.dart';
import 'package:brainiac_plus/features/ai_assistant/vault/vault_exporter.dart';
import 'package:brainiac_plus/features/ai_assistant/vault/vault_manifest.dart';
import 'package:brainiac_plus/features/ai_assistant/vault/vault_plan.dart';
import 'package:brainiac_plus/features/ai_assistant/vault/vault_settings.dart';
import 'package:brainiac_plus/features/ai_assistant/vault/vault_sync.dart';
import 'package:brainiac_plus/features/ai_assistant/vault/vault_writer.dart';
import 'package:brainiac_plus/features/dashboard/controllers/projects_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

// F6 spec §8.5, D12 and §16 commit 18: the vault follows the memory. Each
// run asks for an export; the export starts 5 s after the last ask (a team
// finishes in a burst), one at a time, at most one waiting. About 20 s
// after the app starts, one full export. «Rigenera» and «Apri in
// Obsidian» (flush) go through the same queue. The controller reads the
// memory when it exports, so it lives across records. With the vault off,
// nothing runs. The clock and the exporter are fakes; the projects and
// the memory are invented, in temporary folders.

/// Timers on a clock the test moves.
class FakeTimers {
  Duration now = Duration.zero;
  final List<_FakeTimer> _timers = [];

  Timer call(Duration delay, void Function() callback) {
    final timer = _FakeTimer(now + delay, callback);
    _timers.add(timer);
    return timer;
  }

  int get active => _timers.where((t) => t.isActive).length;

  /// Moves the clock by [by], firing what falls due on the way, in order,
  /// and letting what they start run.
  Future<void> elapse(Duration by) async {
    // What the test started runs at the time it started it.
    await settle();
    final end = now + by;
    while (true) {
      final due = _timers.where((t) => t.isActive && t.at <= end).toList()
        ..sort((a, b) => a.at.compareTo(b.at));
      if (due.isEmpty) break;
      now = due.first.at;
      due.first.fire();
      await settle();
    }
    now = end;
    await settle();
  }
}

class _FakeTimer implements Timer {
  _FakeTimer(this.at, this._callback);

  final Duration at;
  final void Function() _callback;
  var _active = true;

  void fire() {
    if (!_active) return;
    _active = false;
    _callback();
  }

  @override
  void cancel() => _active = false;

  @override
  bool get isActive => _active;

  @override
  int get tick => 0;
}

Future<void> settle() async {
  for (var i = 0; i < 20; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

const s1 = Duration(seconds: 1);

/// An exporter that answers when the test says so, and remembers what it
/// was asked.
class GatedExports {
  final jobs = <VaultSyncJob>[];
  final _gates = <Completer<VaultReport?>>[];
  var gated = false;

  /// What the next export answers.
  VaultReport? Function(VaultSyncJob job) answer = (_) => const VaultReport();

  Future<VaultReport?> call(VaultSyncJob job) {
    jobs.add(job);
    if (!gated) return Future.value(answer(job));
    final gate = Completer<VaultReport?>();
    _gates.add(gate);
    return gate.future;
  }

  /// Lets the oldest export still running finish.
  Future<void> finish([VaultReport? report = const VaultReport()]) async {
    _gates.removeAt(0).complete(report);
    await settle();
  }
}

/// A store holding [value].
class MemoryStore implements VaultSettingsStore {
  MemoryStore([this.value]);

  String? value;

  @override
  Future<String?> read() async => value;

  @override
  Future<void> write(String value) async => this.value = value;
}

class _MemoryLedger implements UsageLedger {
  @override
  Future<void> append(UsageRecord record) async {}
  @override
  Future<List<UsageRecord>> readAll() async => const [];
}

/// No span leaves the test.
class _NoOtlp extends OtlpRunExporter {
  @override
  Future<void> export(
    String taskId,
    String request,
    RunMeta meta, {
    String? projectLabel,
  }) async {}
}

RunMeta metaOf({String? project, String? root, DateTime? at}) => RunMeta(
  outcome: 'completed',
  startedAt: at ?? DateTime.utc(2026, 10, 19, 9),
  durationMs: 60000,
  iterations: 3,
  source: 'inline',
  planMode: false,
  project: project,
  root: root,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('the queue', () {
    late FakeTimers timers;
    late GatedExports exports;
    late bool enabled;
    late VaultSyncController sync;

    setUp(() {
      timers = FakeTimers();
      exports = GatedExports();
      enabled = true;
      sync = VaultSyncController(
        export: exports.call,
        enabled: () async => enabled,
        timer: timers.call,
      );
    });
    tearDown(() {
      if (sync.mounted) sync.dispose();
    });

    test('three runs within 2 s give one export, 5 s after the last, '
        'with the three projects', () async {
      sync.schedule('/home/u/sviluppo/a');
      await timers.elapse(s1);
      sync.schedule('/home/u/sviluppo/b');
      await timers.elapse(s1);
      sync.schedule('/home/u/sviluppo/a');
      await timers.elapse(const Duration(milliseconds: 4900));
      expect(exports.jobs, isEmpty);

      await timers.elapse(const Duration(milliseconds: 200));
      expect(exports.jobs, hasLength(1));
      expect(exports.jobs.single.scope, {
        '/home/u/sviluppo/a',
        '/home/u/sviluppo/b',
      });
      expect(exports.jobs.single.full, isFalse);

      await timers.elapse(const Duration(seconds: 30));
      expect(exports.jobs, hasLength(1));
    });

    test('a run without a project is the sandbox\'s: it exports, and '
        'rescans no project', () async {
      sync.schedule(null);
      await timers.elapse(const Duration(seconds: 5));
      expect(exports.jobs.single.scope, isEmpty);
    });

    test('a run during an export gives one more after it, 5 s after the '
        'run — and only one, however many arrive', () async {
      exports.gated = true;
      sync.schedule('/a');
      await timers.elapse(const Duration(seconds: 5));
      expect(exports.jobs, hasLength(1));
      expect(sync.state.running, isTrue);

      sync.schedule('/b');
      await timers.elapse(s1);
      sync.schedule('/c');
      await timers.elapse(const Duration(seconds: 10));
      // Still one: the first has not finished.
      expect(exports.jobs, hasLength(1));

      await exports.finish();
      expect(exports.jobs, hasLength(2));
      expect(exports.jobs.last.scope, {'/b', '/c'});
      await exports.finish();
      await timers.elapse(const Duration(seconds: 30));
      expect(exports.jobs, hasLength(2));
      expect(sync.state.running, isFalse);
    });

    test('a run during an export that ends before the 5 s: the next one '
        'still waits for them', () async {
      exports.gated = true;
      sync.schedule('/a');
      await timers.elapse(const Duration(seconds: 5));
      sync.schedule('/b');
      await timers.elapse(s1);
      await exports.finish();
      // The first is done; the second waits for its 5 s.
      expect(exports.jobs, hasLength(1));
      await timers.elapse(const Duration(seconds: 4));
      expect(exports.jobs, hasLength(2));
      expect(exports.jobs.last.scope, {'/b'});
      await exports.finish();
    });

    test('one full export about 20 s after start, once', () async {
      sync
        ..start()
        ..start();
      await timers.elapse(const Duration(seconds: 19));
      expect(exports.jobs, isEmpty);
      await timers.elapse(const Duration(seconds: 2));
      expect(exports.jobs, hasLength(1));
      expect(exports.jobs.single.full, isTrue);
      expect(exports.jobs.single.scope, isNull);
      await timers.elapse(const Duration(minutes: 5));
      expect(exports.jobs, hasLength(1));
    });

    test('with the vault off nothing runs: no run, no start, no flush, no '
        'regenerate — and no timer is left waiting', () async {
      enabled = false;
      sync
        ..start()
        ..schedule('/a');
      await settle();
      expect(timers.active, 0);
      await timers.elapse(const Duration(minutes: 1));
      expect(await sync.flush(), isNull);
      expect(await sync.regenerate(), isNull);
      expect(exports.jobs, isEmpty);
      expect(timers.active, 0);
    });

    test('a run while the settings are still loading waits for them: on, '
        'it exports', () async {
      final loaded = Completer<bool>();
      final late = VaultSyncController(
        export: exports.call,
        enabled: () => loaded.future,
        timer: timers.call,
      );
      addTearDown(late.dispose);
      late.schedule('/a');
      await timers.elapse(const Duration(seconds: 10));
      expect(exports.jobs, isEmpty);
      loaded.complete(true);
      await settle();
      await timers.elapse(const Duration(seconds: 5));
      expect(exports.jobs.single.scope, {'/a'});
    });

    test(
      'flush exports right away what is waiting, and waits for it',
      () async {
        exports.gated = true;
        sync.schedule('/a');
        var done = false;
        final flushed = sync.flush().then((r) => done = true);
        await settle();
        expect(exports.jobs.single.scope, {'/a'});
        expect(done, isFalse);
        await exports.finish();
        await flushed;
        expect(done, isTrue);
        // The 5 s of the run are spent: nothing more.
        await timers.elapse(const Duration(seconds: 30));
        expect(exports.jobs, hasLength(1));
      },
    );

    test(
      'flush with nothing waiting exports once, rescanning no project; '
      'during an export with nothing waiting, it waits for that one',
      () async {
        await sync.flush();
        expect(exports.jobs.single.scope, isEmpty);

        exports.gated = true;
        sync.schedule('/a');
        await timers.elapse(const Duration(seconds: 5));
        expect(exports.jobs, hasLength(2));
        var done = false;
        final flushed = sync.flush().then((_) => done = true);
        await settle();
        expect(done, isFalse);
        await exports.finish();
        await flushed;
        expect(exports.jobs, hasLength(2));
      },
    );

    test('«Rigenera» is a full export through the same queue, and gives its '
        'report', () async {
      exports.gated = true;
      sync.schedule('/a');
      await timers.elapse(const Duration(seconds: 5));
      sync.schedule('/b');
      final regenerated = sync.regenerate();
      await settle();
      expect(exports.jobs, hasLength(1));

      await exports.finish();
      // The run waiting is inside the full export: one, not two.
      expect(exports.jobs, hasLength(2));
      expect(exports.jobs.last.full, isTrue);
      const report = VaultReport(written: ['BrainiacPlus.md']);
      await exports.finish(report);
      expect(await regenerated, same(report));
      await timers.elapse(const Duration(seconds: 30));
      expect(exports.jobs, hasLength(2));
    });

    test('«Crea il vault» and «Collega» are full exports through the same '
        'queue, with what was waiting in them', () async {
      exports.gated = true;
      sync.schedule('/a');
      await timers.elapse(const Duration(seconds: 5));
      sync.schedule('/b');
      final created = sync.create();
      final relinked = sync.relink();
      await settle();
      expect(exports.jobs, hasLength(1));
      await exports.finish();
      // One export for the three: full, creating and relinking.
      expect(exports.jobs, hasLength(2));
      final job = exports.jobs.last;
      expect(job.full, isTrue);
      expect(job.create, isTrue);
      expect(job.relink, isTrue);
      await exports.finish(const VaultReport(written: ['BrainiacPlus.md']));
      expect((await created)?.written, ['BrainiacPlus.md']);
      expect((await relinked)?.written, ['BrainiacPlus.md']);
      await timers.elapse(const Duration(seconds: 30));
      expect(exports.jobs, hasLength(2));
    });

    test('a job merged with another keeps both flags and the wider scope', () {
      const a = VaultSyncJob(scope: {'/a'});
      const b = VaultSyncJob(scope: {'/b'}, create: true);
      expect(a.merge(b).scope, {'/a', '/b'});
      expect(a.merge(b).create, isTrue);
      expect(a.merge(b).relink, isFalse);
      expect(a.merge(const VaultSyncJob.full(relink: true)).full, isTrue);
      expect(a.merge(const VaultSyncJob.full(relink: true)).relink, isTrue);
    });

    test('the state: running during an export, then the report and when it '
        'ended', () async {
      final at = DateTime.utc(2026, 10, 19, 10, 30);
      final clocked = VaultSyncController(
        export: exports.call,
        enabled: () async => true,
        timer: timers.call,
        clock: () => at,
      );
      addTearDown(clocked.dispose);
      exports.gated = true;
      final regenerated = clocked.regenerate();
      await settle();
      expect(clocked.state.running, isTrue);
      expect(clocked.state.report, isNull);
      const report = VaultReport(written: ['BrainiacPlus.md']);
      await exports.finish(report);
      await regenerated;
      expect(clocked.state.running, isFalse);
      expect(clocked.state.report, same(report));
      expect(clocked.state.at, at);
      expect(clocked.state.error, isNull);
    });

    test('an export that throws: the state says so, nothing propagates, and '
        'the next one runs', () async {
      exports.answer = (_) => throw const FileSystemException('disco pieno');
      sync.schedule('/a');
      await timers.elapse(const Duration(seconds: 5));
      expect(sync.state.running, isFalse);
      expect(sync.state.error, contains('disco pieno'));

      exports.answer = (_) => const VaultReport();
      sync.schedule('/a');
      await timers.elapse(const Duration(seconds: 5));
      expect(exports.jobs, hasLength(2));
      expect(sync.state.error, isNull);
      expect(sync.state.report, isNotNull);
    });

    test('an export that does not happen (no vault yet) keeps the last '
        'report', () async {
      const first = VaultReport(written: ['BrainiacPlus.md']);
      exports.answer = (_) => first;
      await sync.regenerate();
      exports.answer = (_) => null;
      await sync.regenerate();
      expect(sync.state.report, same(first));
    });

    test('a scoped export keeps what the code layer held back in the '
        'projects it left out; a full one replaces it all', () async {
      const a = VaultCodeIssue('/s/a', VaultCodeProblem.scanFailed);
      const b = VaultCodeIssue(
        '/s/b',
        VaultCodeProblem.tooManyFiles,
        files: 2341,
        limit: 2000,
      );
      exports.answer = (_) => const VaultReport(codeIssues: [a, b]);
      await sync.regenerate();
      expect(sync.state.codeIssues, [a, b]);

      // After a run in /s/a: /s/a was rescanned and is fine now; /s/b was
      // not looked at.
      exports.answer = (_) => const VaultReport();
      sync.schedule('/s/a');
      await timers.elapse(const Duration(seconds: 5));
      expect(sync.state.codeIssues, [b]);

      await sync.regenerate();
      expect(sync.state.codeIssues, isEmpty);
    });

    test('disposed: nothing waits and nothing runs', () async {
      sync
        ..start()
        ..schedule('/a');
      await settle();
      sync.dispose();
      await timers.elapse(const Duration(minutes: 1));
      expect(exports.jobs, isEmpty);
      expect(timers.active, 0);
    });
  });

  group('which projects a scoped export rescans', () {
    test('the run\'s project, those inside it and the one holding it', () {
      expect(vaultCodeInScope('/a/b', null), isTrue);
      expect(vaultCodeInScope('/a/b', const {}), isFalse);
      expect(vaultCodeInScope('/a/b', const {'/a/b'}), isTrue);
      expect(vaultCodeInScope('/a/b', const {'/a/b/'}), isTrue);
      expect(vaultCodeInScope('/a/b', const {'/a'}), isTrue);
      expect(vaultCodeInScope('/a/b', const {'/a/b/c'}), isTrue);
      expect(vaultCodeInScope('/a/b', const {'/a/bc'}), isFalse);
      expect(vaultCodeInScope('/a/bc', const {'/a/b'}), isFalse);
      expect(vaultCodeInScope('/a/b', const {'/x', '/a/b'}), isTrue);
    });
  });

  group('in the app', () {
    late Directory tmp;
    late String home;
    late String documents;
    late String vault;
    late String memoryFile;
    late FakeTimers timers;
    late List<VaultRequest> requests;
    late MemoryStore store;
    late Future<VaultReport> Function(VaultRequest) exporter;
    late int placesReads;
    late int placesFailures;
    late Map<String, String> placesEnvironment;

    setUp(() {
      tmp = Directory.systemTemp.createTempSync('vault_sync_');
      home = tmp.resolveSymbolicLinksSync();
      documents = p.join(home, 'Documents');
      vault = p.join(documents, vaultDefaultFolderName);
      memoryFile = p.join(home, '.brainiac', 'knowledge_graph.json');
      // A vault «Crea il vault» made: it has the manifest.
      File(vaultManifestPath(vault))
        ..parent.createSync(recursive: true)
        ..writeAsStringSync('{}');
      timers = FakeTimers();
      requests = [];
      store = MemoryStore(jsonEncode({'enabled': true}));
      exporter = (request) async {
        requests.add(request);
        return const VaultReport();
      };
      placesReads = 0;
      placesFailures = 0;
      placesEnvironment = const {};
    });
    tearDown(() => tmp.deleteSync(recursive: true));

    ProviderContainer container({List<Override> extra = const []}) {
      final c = ProviderContainer(
        overrides: [
          ...extra,
          knowledgeGraphProvider.overrideWith(
            (ref) => appKnowledgeGraphController(ref, persistPath: memoryFile),
          ),
          workspaceProjectsProvider.overrideWith((ref) async => const []),
          usageLedgerProvider.overrideWithValue(_MemoryLedger()),
          usageModelNameProvider.overrideWithValue(() => 'qwen3.8-27b'),
          gpuEnergyMeterProvider.overrideWithValue(
            GpuEnergyMeter(readWatts: () async => null),
          ),
          otlpExporterProvider.overrideWithValue(_NoOtlp()),
          vaultSupportedProvider.overrideWithValue(true),
          vaultSettingsStoreProvider.overrideWithValue(store),
          vaultSyncTimerProvider.overrideWithValue(timers.call),
          vaultPlacesProvider.overrideWithValue(() async {
            placesReads++;
            if (placesFailures > 0) {
              placesFailures--;
              // `xdg-user-dir` not forked: memory is short at the start.
              throw const ProcessException('xdg-user-dir', [
                'DOCUMENTS',
              ], 'Resource temporarily unavailable');
            }
            return VaultPlaces(
              home: home,
              documents: documents,
              support: p.join(home, '.local', 'share', 'app'),
              environment: placesEnvironment,
            );
          }),
          vaultExporterProvider.overrideWithValue((r) => exporter(r)),
          // The vaults here live in a temporary folder.
          vaultRootRulesProvider.overrideWithValue(
            const VaultRootRules(temporary: []),
          ),
        ],
      );
      addTearDown(() async {
        // A run's memory is saved in the background: the folder goes only
        // after the last save has landed in it.
        final saved = c.exists(knowledgeGraphProvider)
            ? c.read(knowledgeGraphProvider.notifier).idle
            : null;
        c.dispose();
        await saved;
      });
      return c;
    }

    void record(ProviderContainer c, String id, RunMeta meta) => c
        .read(knowledgeGraphProvider.notifier)
        .recordRun(id, 'una richiesta inventata', const [], meta: meta);

    test('a recorded run schedules its project: meta.root, else '
        'meta.project', () async {
      final c = container();
      record(
        c,
        'task-1',
        metaOf(project: '/home/u/sviluppo/rete7', root: '/home/u/agent_ws'),
      );
      record(c, 'task-2', metaOf(project: '/home/u/sviluppo/bp'));
      await settle();
      await timers.elapse(const Duration(seconds: 5));
      expect(requests, hasLength(1));
      expect(requests.single.input.codeScope, {
        '/home/u/agent_ws',
        '/home/u/sviluppo/bp',
      });
    });

    test('the controller lives across records and reads the memory when it '
        'exports: both runs are in the one export', () async {
      final c = container();
      record(c, 'task-1', metaOf(project: '/p'));
      await settle();
      final first = c.read(vaultSyncProvider.notifier);
      await timers.elapse(s1);
      record(c, 'task-2', metaOf(project: '/p'));
      await settle();
      expect(identical(c.read(vaultSyncProvider.notifier), first), isTrue);
      await timers.elapse(const Duration(seconds: 5));

      final request = requests.single;
      final ids = [
        for (final n in request.input.graph['nodes'] as List) (n as Map)['id'],
      ];
      expect(ids, containsAll(['task-1', 'task-2']));
      expect(request.root, vault);
      expect(request.create, isFalse);
      expect(request.input.memory, memoryFile);
      expect(request.input.home, home);
      expect(
        request.input.agentWorkspace,
        p.join(home, 'BrainiacPlus', 'agent_workspace'),
      );
      expect(
        request.input.ledger,
        p.join(home, '.local', 'share', 'app', 'usage_ledger.jsonl'),
      );
      expect(request.input.grafanaDashboard, startsWith('http://'));
      expect(request.input.now, isNotNull);
    });

    test('the settings reach the export: folder, opt-ins, code projects; '
        'the start is full', () async {
      final chosen = p.join(home, 'Vault mio');
      File(vaultManifestPath(chosen))
        ..parent.createSync(recursive: true)
        ..writeAsStringSync('{}');
      store.value = jsonEncode({
        'enabled': true,
        'root': chosen,
        'commands': true,
        'codeProjects': ['/home/u/sviluppo/bp'],
      });
      final c = container();
      c.read(vaultSyncProvider.notifier).start();
      await timers.elapse(const Duration(seconds: 21));
      final request = requests.single;
      expect(request.root, chosen);
      expect(request.input.codeScope, isNull);
      expect(request.input.options.commands, isTrue);
      expect(request.input.options.requests, isFalse);
      expect(request.input.codeProjects, {'/home/u/sviluppo/bp'});
    });

    test(
      'a throwing exporter never breaks observeRun nor the record',
      () async {
        exporter = (_) async => throw StateError('boom');
        final c = container();
        record(c, 'task-1', metaOf(project: '/p'));
        await settle();
        await timers.elapse(const Duration(seconds: 5));
        expect(
          c.read(knowledgeGraphProvider).nodes.map((n) => n.id),
          contains('task-1'),
        );
        expect(
          c.read(metricsProvider).registry.render(),
          contains('brainiacplus_runs_total{outcome="completed"'),
        );
        expect(c.read(vaultSyncProvider).error, contains('boom'));
        // The next run still exports.
        exporter = (request) async {
          requests.add(request);
          return const VaultReport();
        };
        record(c, 'task-2', metaOf(project: '/p'));
        await settle();
        await timers.elapse(const Duration(seconds: 5));
        expect(requests, hasLength(1));
      },
    );

    test('with the vault off a run exports nothing', () async {
      store.value = null;
      final c = container();
      record(c, 'task-1', metaOf(project: '/p'));
      await settle();
      await timers.elapse(const Duration(minutes: 1));
      expect(requests, isEmpty);
      expect(timers.active, 0);
    });

    test('a folder that is not a vault yet is never written: only «Crea il '
        'vault» makes one', () async {
      final mine = p.join(home, 'Cartella mia');
      Directory(mine).createSync(recursive: true);
      store.value = jsonEncode({'enabled': true, 'root': mine});
      final c = container();
      record(c, 'task-1', metaOf(project: '/p'));
      await settle();
      await timers.elapse(const Duration(seconds: 5));
      expect(await c.read(vaultSyncProvider.notifier).regenerate(), isNull);
      expect(requests, isEmpty);
    });

    test('a vault whose manifest was lost is still the app\'s: the next '
        'export rebuilds it by adoption (§13)', () async {
      Directory(vault).deleteSync(recursive: true);
      final c = container();
      exporter = exportVault;
      final made = await c.read(vaultSyncProvider.notifier).create();
      expect(made?.status, VaultExportStatus.exported);
      File(vaultManifestPath(vault)).deleteSync();

      final report = await c.read(vaultSyncProvider.notifier).regenerate();
      expect(readVaultManifest(vault), isA<ManifestLoaded>());
      expect(report?.manifestState, VaultManifestState.missing);
      expect(report?.adopted, contains('BrainiacPlus.md'));
      expect(report?.foreign, isEmpty);
    });

    test('after «Togli le note dell\'app» the copies in backup/ alone are not '
        'a vault: nothing is exported there (§19.4)', () async {
      Directory(p.join(vault, vaultHiddenDir)).deleteSync(recursive: true);
      Directory(
        p.join(vault, vaultHiddenDir, 'backup', '2026-10-19 10.00'),
      ).createSync(recursive: true);
      Directory(p.join(vault, '.obsidian')).createSync();
      final c = container();
      exporter = exportVault;
      expect(await c.read(vaultSyncProvider.notifier).regenerate(), isNull);
      expect(Directory(p.join(vault, vaultHiddenDir)).listSync(), hasLength(1));
    });

    test('a vault folder that is gone goes to the exporter, which says so '
        '(it is not recreated)', () async {
      Directory(vault).deleteSync(recursive: true);
      final c = container();
      exporter = exportVault;
      final report = await c.read(vaultSyncProvider.notifier).regenerate();
      expect(report?.status, VaultExportStatus.missingRoot);
      expect(Directory(vault).existsSync(), isFalse);
    });

    test('«Crea il vault» checks the folder and creates it; a folder with '
        'files of the user\'s is refused with its sentence', () async {
      Directory(vault).deleteSync(recursive: true);
      final c = container();
      exporter = exportVault;
      final report = await c.read(vaultSyncProvider.notifier).create();
      expect(report?.status, VaultExportStatus.exported);
      expect(File(vaultManifestPath(vault)).existsSync(), isTrue);
      expect(File(p.join(vault, 'BrainiacPlus.md')).existsSync(), isTrue);

      final mine = p.join(home, 'Cartella mia');
      File(p.join(mine, 'appunti.md'))
        ..parent.createSync(recursive: true)
        ..writeAsStringSync('miei');
      store.value = jsonEncode({'enabled': true, 'root': mine});
      final c2 = container();
      final refused = await c2.read(vaultSyncProvider.notifier).create();
      expect(refused?.status, VaultExportStatus.refused);
      expect(refused?.refusal, 'Ci sono già dei file tuoi.');
      expect(Directory(mine).listSync().map((e) => p.basename(e.path)), [
        'appunti.md',
      ]);
    });

    test('a vault of another memory is not written; «Collega questo vault a '
        'questa memoria» relinks it, and the export goes on', () async {
      Directory(vault).deleteSync(recursive: true);
      final other = p.join(home, 'altra', '.brainiac', 'knowledge_graph.json');
      final made = exportVaultNow(
        VaultRequest(
          root: vault,
          input: VaultInput(
            graph: const {'nodes': [], 'edges': []},
            memory: other,
            home: home,
          ),
          create: true,
          rules: const VaultRootRules(temporary: []),
        ),
      );
      expect(made.status, VaultExportStatus.exported);

      final c = container();
      exporter = exportVault;
      final refused = await c.read(vaultSyncProvider.notifier).regenerate();
      expect(refused?.status, VaultExportStatus.otherMemory);

      final relinked = await c.read(vaultSyncProvider.notifier).relink();
      expect(relinked?.status, VaultExportStatus.exported);
      final manifest = (readVaultManifest(vault) as ManifestLoaded).manifest;
      expect(manifest.memory, resolveMemoryPath(memoryFile));
    });

    test('the places are read once: every export and the removal share them '
        '(§8.7 — the documents folder is `xdg-user-dir`, run with '
        '`Process.runSync` on the isolate that asks, the UI\'s)', () async {
      final removedAt = <String>[];
      final c = container(
        extra: [
          vaultRemoverProvider.overrideWithValue((root, memory) async {
            removedAt.add(root);
            return const VaultRemovalReport();
          }),
        ],
      );
      final sync = c.read(vaultSyncProvider.notifier);
      await sync.regenerate();
      record(c, 'task-1', metaOf(project: '/p'));
      await settle();
      await timers.elapse(const Duration(seconds: 5));
      await sync.regenerate();
      await sync.removeAppNotes();
      expect(requests.map((r) => r.root), [vault, vault, vault]);
      expect(removedAt, [vault]);
      expect(placesReads, 1);
    });

    test('a reading of the places that failed is not kept: the next export '
        'reads them again, and the removal too', () async {
      final removedAt = <String>[];
      final c = container(
        extra: [
          vaultRemoverProvider.overrideWithValue((root, memory) async {
            removedAt.add(root);
            return const VaultRemovalReport();
          }),
        ],
      );
      final sync = c.read(vaultSyncProvider.notifier);
      placesFailures = 1;
      await sync.regenerate();
      expect(requests, isEmpty);
      expect(c.read(vaultSyncProvider).error, contains('xdg-user-dir'));
      await sync.regenerate();
      await sync.removeAppNotes();
      await sync.regenerate();
      expect(requests.map((r) => r.root), [vault, vault]);
      expect(removedAt, [vault]);
      // One that failed, one that worked: that one is kept.
      expect(placesReads, 2);

      final c2 = container(
        extra: [
          vaultRemoverProvider.overrideWithValue((root, memory) async {
            removedAt.add(root);
            return const VaultRemovalReport();
          }),
        ],
      );
      final sync2 = c2.read(vaultSyncProvider.notifier);
      placesFailures = 1;
      expect((await sync2.removeAppNotes())?.status, VaultRemovalStatus.failed);
      await sync2.removeAppNotes();
      expect(removedAt, [vault, vault]);
    });

    test('a Flatpak Obsidian installed where XDG_DATA_HOME says is known to '
        'the export (§3.1)', () async {
      final data = p.join(home, 'dati');
      File(
        p.join(
          data,
          'flatpak',
          'exports',
          'share',
          'applications',
          'md.obsidian.Obsidian.desktop',
        ),
      ).createSync(recursive: true);
      placesEnvironment = {'XDG_DATA_HOME': data};
      final c = container();
      await c.read(vaultSyncProvider.notifier).regenerate();
      expect(requests.single.flatpak, isTrue);
    });

    test(
      'a run without meta does not schedule (it joins the next export)',
      () async {
        final c = container();
        c
            .read(knowledgeGraphProvider.notifier)
            .recordRun('task-1', 'senza meta', const []);
        await settle();
        await timers.elapse(const Duration(minutes: 1));
        expect(requests, isEmpty);
      },
    );
  });
}
