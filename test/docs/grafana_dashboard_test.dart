import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/features/ai_assistant/observability/metrics_registry.dart';
import 'package:flutter_test/flutter_test.dart';

// Spec F4 commit 9 (§4.7): the versioned Grafana dashboard reads only
// metrics the app really exports, from the very first scrape, and never
// filters by instance (the scrape target moved from host.docker.internal
// to 127.0.0.1 on 2026-10-11: a filter would cut the history in two).

const _path = 'docs/observability/grafana-brainiacplus-agents.json';

/// Every panel, rows' nested panels included.
List<Map<String, dynamic>> _panels(Map<String, dynamic> dashboard) => [
  for (final p
      in (dashboard['panels'] as List).cast<Map<String, dynamic>>()) ...[
    p,
    ...((p['panels'] as List?) ?? const []).cast<Map<String, dynamic>>(),
  ],
];

List<String> _exprs(Map<String, dynamic> panel) => [
  for (final t in ((panel['targets'] as List?) ?? const []))
    (t as Map)['expr'] as String,
];

final _metricName = RegExp(r'\bbrainiacplus_[a-z0-9_]+');

void main() {
  late Map<String, dynamic> dashboard;
  late List<String> exprs;
  late String fresh;

  setUpAll(() {
    dashboard =
        jsonDecode(File(_path).readAsStringSync()) as Map<String, dynamic>;
    exprs = [for (final p in _panels(dashboard)) ..._exprs(p)];
    fresh = BrainiacMetrics().registry.render();
  });

  test('the JSON reads, keeps its uid and has expressions', () {
    expect(dashboard['uid'], 'brainiacplus-agents');
    expect(exprs, isNotEmpty);
  });

  test('every metric an expression reads is in a fresh registry', () {
    final declared = {
      for (final l in fresh.split('\n'))
        if (l.startsWith('# TYPE ')) l.split(' ')[2],
    };
    final samples = {
      for (final l in fresh.split('\n'))
        if (l.isNotEmpty && !l.startsWith('#'))
          _metricName.firstMatch(l)!.group(0)!,
    };
    for (final e in exprs) {
      for (final m in _metricName.allMatches(e)) {
        final name = m.group(0)!;
        // A histogram's _bucket/_sum/_count are samples, not declarations.
        expect(
          declared.contains(name) || samples.contains(name),
          isTrue,
          reason: '$name in «$e» is not in BrainiacMetrics().registry',
        );
      }
    }
  });

  test('no expression filters by instance', () {
    for (final e in exprs) {
      expect(e, isNot(contains('instance')), reason: e);
    }
  });

  test('every counter and histogram is aggregated with sum by', () {
    for (final e in exprs) {
      if (e.contains('_total') || e.contains('_bucket')) {
        expect(e, contains('sum by ('), reason: e);
      }
    }
  });

  group('the «Dettaglio» row', () {
    Map<String, dynamic> panel(String title) => _panels(
      dashboard,
    ).singleWhere((p) => p['title'] == title, orElse: () => {});

    test('has the four panels of the spec, each reading its metric', () {
      final row = _panels(
        dashboard,
      ).where((p) => p['type'] == 'row' && p['title'] == 'Dettaglio');
      expect(row, hasLength(1));
      final expected = {
        'Strumenti eseguiti (per ora, per esito)':
            'brainiacplus_tool_executions_total',
        'Durata strumenti p95': 'brainiacplus_tool_duration_seconds_bucket',
        'Perché si fermano (stop code × verdetto, 24 h)':
            'brainiacplus_run_stop_total',
        'Energia GPU nelle finestre (Wh/h, un massimo)':
            'brainiacplus_run_energy_joules_total',
      };
      for (final MapEntry(key: title, value: metric) in expected.entries) {
        final p = panel(title);
        expect(p, isNotEmpty, reason: title);
        expect(_exprs(p).join(' '), contains(metric), reason: title);
      }
    });

    test('energy is shown in Wh, and says it is a maximum', () {
      final p = panel('Energia GPU nelle finestre (Wh/h, un massimo)');
      expect(_exprs(p).single, contains('/ 3600'));
      expect(p['description'], contains('massimo'));
    });

    test('panels do not overlap', () {
      final boxes = [
        for (final p in _panels(dashboard))
          if (p['gridPos'] != null) p['gridPos'] as Map<String, dynamic>,
      ];
      for (var i = 0; i < boxes.length; i++) {
        for (var j = i + 1; j < boxes.length; j++) {
          final a = boxes[i], b = boxes[j];
          final apart =
              (a['x'] as int) + (a['w'] as int) <= (b['x'] as int) ||
              (b['x'] as int) + (b['w'] as int) <= (a['x'] as int) ||
              (a['y'] as int) + (a['h'] as int) <= (b['y'] as int) ||
              (b['y'] as int) + (b['h'] as int) <= (a['y'] as int);
          expect(apart, isTrue, reason: '$a overlaps $b');
        }
      }
    });

    test('panel ids are unique', () {
      final ids = [for (final p in _panels(dashboard)) p['id']];
      expect(ids.toSet(), hasLength(ids.length));
    });
  });
}
