import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/features/ai_assistant/controllers/background_agents_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/graph_recorder.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/knowledge_graph_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_tool_call.dart';
import 'package:brainiac_plus/features/ai_assistant/models/background_task.dart';
import 'package:brainiac_plus/features/ai_assistant/models/run_verdict.dart';
import 'package:brainiac_plus/features/ai_assistant/observability/metrics_label_settings.dart';
import 'package:brainiac_plus/features/ai_assistant/observability/metrics_labels.dart';
import 'package:brainiac_plus/features/ai_assistant/observability/metrics_providers.dart';
import 'package:brainiac_plus/features/ai_assistant/observability/metrics_registry.dart';
import 'package:brainiac_plus/features/ai_assistant/observability/otlp_exporter.dart';
import 'package:brainiac_plus/features/ai_assistant/services/background_task_store.dart';
import 'package:brainiac_plus/features/ai_assistant/usage/gpu_energy_meter.dart';
import 'package:brainiac_plus/features/ai_assistant/usage/usage_ledger.dart';
import 'package:brainiac_plus/features/ai_assistant/usage/usage_providers.dart';
import 'package:brainiac_plus/features/dashboard/controllers/projects_provider.dart';
import 'package:brainiac_plus/features/dashboard/services/workspace_scanner.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/providers/llm_client_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

// Spec F4 commit 8 (§4.6): the dashboard projects' folder names on runs,
// tokens and energy — opt-in, off by default, at most twenty names, every
// series at 0 the moment it is switched on, gone the moment it is off.

const _runs = 'brainiacplus_project_runs_total';
const _tokens = 'brainiacplus_project_tokens_total';
const _energy = 'brainiacplus_project_energy_joules_total';

const _rete7 = '/home/u/sviluppo/rete7';
const _meno = '/home/u/sviluppo/lumenbistro';

/// The sample lines of [metric] (no HELP/TYPE).
List<String> _lines(String render, String metric) => [
  for (final l in render.split('\n'))
    if (l.startsWith('$metric{') || l.startsWith('$metric ')) l,
];

Set<String> _values(String render, String metric, String label) => {
  for (final l in _lines(render, metric))
    for (final m in RegExp('$label="([^"]*)"').allMatches(l)) m.group(1)!,
};

double _sample(String render, String series) {
  final line = render
      .split('\n')
      .firstWhere((l) => l.startsWith('$series '), orElse: () => '');
  expect(line, isNotEmpty, reason: 'no sample for $series');
  return double.parse(line.split(' ').last);
}

RunMeta _meta({
  String? project = _rete7,
  int subtasks = 0,
  String outcome = 'completed',
  String? summary,
  RunOutcome? verdict,
}) => RunMeta(
  outcome: outcome,
  startedAt: DateTime.utc(2026, 10, 12, 9),
  durationMs: 60000,
  iterations: 3,
  source: 'background',
  planMode: false,
  project: project,
  promptTokens: 5000,
  completionTokens: 800,
  summary: summary,
  verdict: verdict,
  subtasks: subtasks,
  energyWh: subtasks > 0 ? null : 2.5,
);

WorkspaceProject _project(String path) =>
    WorkspaceProject(name: path.split('/').last, path: path, hasLib: true);

class _MemStore implements BackgroundTaskStore {
  @override
  Future<List<BackgroundTask>> load() async => const [];
  @override
  Future<void> save(List<BackgroundTask> tasks) async {}
}

class _MemoryLedger implements UsageLedger {
  final rows = <UsageRecord>[];
  @override
  Future<void> append(UsageRecord record) async => rows.add(record);
  @override
  Future<List<UsageRecord>> readAll() async => List.of(rows);
}

/// No span leaves the test; the project label each one would carry is kept.
class _KeptOtlp extends OtlpRunExporter {
  final projects = <String?>[];
  @override
  Future<void> export(
    String taskId,
    String request,
    RunMeta meta, {
    String? projectLabel,
  }) async => projects.add(projectLabel);
}

/// The dashboard's projects, changeable from a test.
final _dashboard = StateProvider<List<String>>((ref) => [_rete7]);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('the registry', () {
    test('off by default: no project series, whatever a run carries', () {
      final m = BrainiacMetrics();
      expect(m.registry.render(), isNot(contains('brainiacplus_project_')));
      expect(m.projectLabelFor(_rete7), isNull);
      m.onRun(_meta(), projectLabel: 'rete7');
      expect(m.registry.render(), isNot(contains('brainiacplus_project_')));
    });

    test('on: every series at 0 at once, values in names, other and none', () {
      final m = BrainiacMetrics()
        ..syncProjectSeries(projectLabels([_rete7, _meno]));
      final out = m.registry.render();
      const values = {'rete7', 'lumenbistro', 'other', 'none'};
      expect(_lines(out, _runs), hasLength(values.length * 5));
      expect(_lines(out, _tokens), hasLength(values.length * 2));
      expect(_lines(out, _energy), hasLength(values.length));
      for (final metric in [_runs, _tokens, _energy]) {
        expect(_values(out, metric, 'project'), values, reason: metric);
        for (final l in _lines(out, metric)) {
          expect(l, endsWith(' 0'));
        }
      }
    });

    test('a run counts under its project: runs, tokens, energy', () {
      final m = BrainiacMetrics()
        ..syncProjectSeries(projectLabels([_rete7, _meno]));
      m.onRun(_meta(), projectLabel: m.projectLabelFor(_rete7));
      final out = m.registry.render();
      expect(_sample(out, '$_runs{outcome="completed",project="rete7"}'), 1);
      expect(
        _sample(out, '$_tokens{direction="prompt",project="rete7"}'),
        5000,
      );
      expect(
        _sample(out, '$_tokens{direction="completion",project="rete7"}'),
        800,
      );
      expect(_sample(out, '$_energy{project="rete7"}'), 2.5 * 3600);
      expect(
        _sample(out, '$_runs{outcome="completed",project="lumenbistro"}'),
        0,
      );
    });

    test('the label of a path: none without one, other off the dashboard', () {
      final m = BrainiacMetrics()..syncProjectSeries(projectLabels([_rete7]));
      expect(m.projectLabelFor(_rete7), 'rete7');
      expect(m.projectLabelFor('$_rete7/'), 'rete7');
      expect(m.projectLabelFor(null), noneLabel);
      expect(m.projectLabelFor('/tmp/altro'), otherLabel);
    });

    test('a team parent is a container: no project series move', () {
      final m = BrainiacMetrics()..syncProjectSeries(projectLabels([_rete7]));
      m.onRun(_meta(subtasks: 2), projectLabel: 'rete7');
      for (final l in [
        ..._lines(m.registry.render(), _runs),
        ..._lines(m.registry.render(), _tokens),
        ..._lines(m.registry.render(), _energy),
      ]) {
        expect(l, endsWith(' 0'));
      }
    });

    test('a new dashboard project gets its series at 0; counts are kept', () {
      final m = BrainiacMetrics()..syncProjectSeries(projectLabels([_rete7]));
      m.onRun(_meta(), projectLabel: 'rete7');
      m.syncProjectSeries(projectLabels([_rete7, _meno]));
      final out = m.registry.render();
      expect(_sample(out, '$_runs{outcome="completed",project="rete7"}'), 1);
      expect(_sample(out, '$_runs{outcome="failed",project="lumenbistro"}'), 0);
      expect(_sample(out, '$_energy{project="lumenbistro"}'), 0);
    });

    test('a project that left the dashboard takes its series with it', () {
      final m = BrainiacMetrics()
        ..syncProjectSeries(projectLabels([_rete7, _meno]));
      m.syncProjectSeries(projectLabels([_meno]));
      expect(_values(m.registry.render(), _runs, 'project'), {
        'lumenbistro',
        'other',
        'none',
      });
    });

    test('switching off removes every project series and stops counting', () {
      final m = BrainiacMetrics()..syncProjectSeries(projectLabels([_rete7]));
      m.onRun(_meta(), projectLabel: 'rete7');
      m.clearProjectSeries();
      expect(m.registry.render(), isNot(contains('brainiacplus_project_')));
      expect(m.projectLabelFor(_rete7), isNull);
      m.onRun(_meta(), projectLabel: 'rete7');
      expect(m.registry.render(), isNot(contains('brainiacplus_project_')));
      // The other series are untouched by the opt-in.
      expect(
        _sample(
          m.registry.render(),
          'brainiacplus_runs_total{outcome="completed",plan_mode="false",'
          'source="background"}',
        ),
        2,
      );
    });

    test(
      '21 projects: 20 names, the rest other, never more than 22 values',
      () {
        final paths = [
          for (var i = 0; i < 21; i++) '/w/p${'$i'.padLeft(2, '0')}',
        ];
        final m = BrainiacMetrics()..syncProjectSeries(projectLabels(paths));
        final values = _values(m.registry.render(), _runs, 'project');
        expect(values, hasLength(22));
        expect(values, containsAll(['other', 'none', 'p00', 'p19']));
        expect(values, isNot(contains('p20')));
      },
    );
  });

  test('the span carries the label, never the path, and only when given', () {
    const exporter = OtlpRunExporter();
    Map<String, Object?> attrs(Map<String, dynamic> payload) {
      final span =
          (((payload['resourceSpans'] as List).single as Map)['scopeSpans']
                      as List)
                  .single['spans']
                  .single
              as Map;
      return {
        for (final a in span['attributes'] as List)
          a['key'] as String: (a['value'] as Map).values.single,
      };
    }

    final on = exporter.buildPayload('t', 'x', _meta(), projectLabel: 'rete7');
    expect(attrs(on)['brainiac.project'], 'rete7');
    expect(jsonEncode(on), isNot(contains('sviluppo')));
    final off = exporter.buildPayload('t', 'x', _meta());
    expect(attrs(off).containsKey('brainiac.project'), isFalse);
  });

  group('the preference', () {
    test('off by default, and it persists', () async {
      final c = ProviderContainer();
      addTearDown(c.dispose);
      expect(c.read(metricsProjectLabelsProvider), isFalse);
      await c.read(metricsProjectLabelsProvider.notifier).set(true);
      expect(c.read(metricsProjectLabelsProvider), isTrue);
      final prefs = await SharedPreferences.getInstance();
      expect(jsonDecode(prefs.getString(metricsLabelsPrefsKey)!), {
        'projects': true,
      });

      final again = ProviderContainer();
      addTearDown(again.dispose);
      again.read(metricsProjectLabelsProvider);
      await Future<void>.delayed(Duration.zero);
      expect(again.read(metricsProjectLabelsProvider), isTrue);
    });

    test('an unreadable value reads as off', () async {
      SharedPreferences.setMockInitialValues({metricsLabelsPrefsKey: '{x'});
      final c = ProviderContainer();
      addTearDown(c.dispose);
      c.read(metricsProjectLabelsProvider);
      await Future<void>.delayed(Duration.zero);
      expect(c.read(metricsProjectLabelsProvider), isFalse);
    });

    test(
      'a choice made before the stored one loads is not overwritten',
      () async {
        SharedPreferences.setMockInitialValues({
          metricsLabelsPrefsKey: jsonEncode({'projects': true}),
        });
        final c = ProviderContainer();
        addTearDown(c.dispose);
        final n = c.read(metricsProjectLabelsProvider.notifier);
        await n.set(false);
        await Future<void>.delayed(Duration.zero);
        expect(c.read(metricsProjectLabelsProvider), isFalse);
      },
    );
  });

  group('the app wiring', () {
    late Directory dir;
    late _KeptOtlp otlp;
    setUp(() {
      dir = Directory.systemTemp.createTempSync('project_labels');
      otlp = _KeptOtlp();
    });
    tearDown(() {
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    });

    ProviderContainer container() {
      final c = ProviderContainer(
        overrides: [
          knowledgeGraphProvider.overrideWith(
            (ref) => appKnowledgeGraphController(ref),
          ),
          workspaceProjectsProvider.overrideWith(
            (ref) async => [for (final p in ref.watch(_dashboard)) _project(p)],
          ),
          backgroundTaskStoreProvider.overrideWithValue(_MemStore()),
          backgroundCheckpointRootProvider.overrideWithValue(
            () => Directory('${dir.path}/checkpoints'),
          ),
          backendStatusProvider.overrideWith(
            (ref) async => (primary: true, fallback: null),
          ),
          usageLedgerProvider.overrideWithValue(_MemoryLedger()),
          usageModelNameProvider.overrideWithValue(() => 'qwen3.8-27b'),
          gpuEnergyMeterProvider.overrideWithValue(
            GpuEnergyMeter(readWatts: () async => null),
          ),
          otlpExporterProvider.overrideWithValue(otlp),
        ],
      );
      addTearDown(c.dispose);
      return c;
    }

    Future<void> settle() async {
      for (var i = 0; i < 5; i++) {
        await Future<void>.delayed(Duration.zero);
      }
    }

    String render(ProviderContainer c) =>
        c.read(metricsProvider).registry.render();

    test('off: the dashboard is never read for the metrics', () async {
      final c = container();
      c.read(metricsWiringProvider);
      await settle();
      expect(render(c), isNot(contains('brainiacplus_project_')));
    });

    test(
      'on: series at 0; a new dashboard project gets its own; off: gone',
      () async {
        final c = container();
        c.read(metricsWiringProvider);
        await c.read(metricsProjectLabelsProvider.notifier).set(true);
        await settle();
        expect(_values(render(c), _runs, 'project'), {
          'rete7',
          'other',
          'none',
        });

        c.read(_dashboard.notifier).state = [_rete7, _meno];
        await settle();
        expect(
          _sample(
            render(c),
            '$_runs{outcome="completed",project="lumenbistro"}',
          ),
          0,
        );

        await c.read(metricsProjectLabelsProvider.notifier).set(false);
        await settle();
        expect(render(c), isNot(contains('brainiacplus_project_')));
      },
    );

    test('acceptance: project_runs_total{project="rete7"} at 0, then 1 '
        'after a run; the span carries the same label', () async {
      final c = container();
      c.read(metricsWiringProvider);
      await c.read(metricsProjectLabelsProvider.notifier).set(true);
      await settle();
      expect(
        _sample(render(c), '$_runs{outcome="completed",project="rete7"}'),
        0,
      );

      c
          .read(knowledgeGraphProvider.notifier)
          .recordRun('task:1', 'scrivi', const [], meta: _meta());
      await settle();
      expect(
        _sample(render(c), '$_runs{outcome="completed",project="rete7"}'),
        1,
      );
      expect(otlp.projects, ['rete7']);
    });

    // F4-ADV-UXP-01: the opt-in stored on while «Metriche Prometheus» is
    // off. The switch is disabled then, so the user cannot take it back:
    // the names must stop with the metrics, the OTLP spans included.
    test('metrics off, OTLP on, opt-in stored on: the span carries no '
        'project label', () async {
      SharedPreferences.setMockInitialValues({
        metricsLabelsPrefsKey: '{"projects":true}',
      });
      final c = container();
      await c
          .read(extendedSettingsProvider.notifier)
          .setSettings(
            c
                .read(extendedSettingsProvider)
                .copyWith(
                  metricsExporterEnabled: false,
                  otlpExportEnabled: true,
                ),
          );
      c.read(metricsWiringProvider);
      // The stored choice, loaded: it is on, and still nothing leaves.
      c.read(metricsProjectLabelsProvider);
      await settle();
      expect(c.read(metricsProjectLabelsProvider), isTrue);
      c
          .read(knowledgeGraphProvider.notifier)
          .recordRun('task:1', 'scrivi', const [], meta: _meta());
      await settle();
      expect(otlp.projects, [null]);
      expect(render(c), isNot(contains('brainiacplus_project_')));
    });

    test('turning the metrics off stops the names on the spans at once; '
        'back on, they come back', () async {
      final c = container();
      c.read(metricsWiringProvider);
      await c.read(metricsProjectLabelsProvider.notifier).set(true);
      await settle();
      Future<void> metrics(bool on) => c
          .read(extendedSettingsProvider.notifier)
          .setSettings(
            c
                .read(extendedSettingsProvider)
                .copyWith(metricsExporterEnabled: on),
          );
      void run(String id) => c
          .read(knowledgeGraphProvider.notifier)
          .recordRun(id, 'scrivi', const [], meta: _meta());

      run('task:1');
      await settle();
      await metrics(false);
      await settle();
      run('task:2');
      await settle();
      await metrics(true);
      await settle();
      run('task:3');
      await settle();
      expect(otlp.projects, ['rete7', null, 'rete7']);
    });

    test('off: the span carries no project label', () async {
      final c = container();
      c.read(metricsWiringProvider);
      await settle();
      c
          .read(knowledgeGraphProvider.notifier)
          .recordRun('task:1', 'scrivi', const [], meta: _meta());
      await settle();
      expect(otlp.projects, [null]);
    });

    test('poisoned strings never reach render(), opt-in on or off', () async {
      const poisonedProject = '/home/u/sviluppo/Évil "} 1\nfake';
      const poison = ['/home/u', 'sviluppo', 'Évil', 'SEGRETO', 'secret'];
      for (final on in [false, true]) {
        final c = container();
        c.read(_dashboard.notifier).state = [_rete7, poisonedProject];
        c.read(metricsWiringProvider);
        await c.read(metricsProjectLabelsProvider.notifier).set(on);
        await settle();
        final notifier = c.read(knowledgeGraphProvider.notifier);
        for (final project in [poisonedProject, '/home/u/secret', null]) {
          notifier.recordRun(
            'task:SEGRETO',
            'PROMPT SEGRETO /home/u/secret',
            const [],
            meta: _meta(
              project: project,
              summary: 'SEGRETO /home/u/secret',
              verdict: const RunOutcome(
                verdict: RunVerdict.failed,
                stopCode: StopCode.transportError,
                rationale: 'SEGRETO /home/u/secret',
              ),
            ),
          );
        }
        c
            .read(metricsProvider)
            .onTool(
              ToolType.mcp,
              ok: true,
              refused: false,
              elapsed: const Duration(milliseconds: 3),
            );
        await settle();
        final out = render(c);
        for (final p in poison) {
          expect(out, isNot(contains(p)), reason: 'opt-in $on: $p');
        }
        if (on) {
          // The poisoned folder is a dashboard project: its sanitised name
          // is a label value, nothing else of it.
          expect(
            _values(out, _runs, 'project'),
            everyElement(matches(RegExp(r'^[a-z0-9_-]{1,40}$'))),
          );
        }
      }
    });
  });
}
