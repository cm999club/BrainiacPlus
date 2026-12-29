import 'dart:math';

import 'package:brainiac_plus/features/ai_assistant/models/agent_tool_call.dart';
import 'package:brainiac_plus/features/ai_assistant/models/run_verdict.dart';
import 'package:brainiac_plus/features/ai_assistant/observability/metrics_labels.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_registry.dart';
import 'package:flutter_test/flutter_test.dart';

/// Strings no label may ever carry through: empty, unicode, quotes,
/// newlines, paths, URLs, plus near-misses of the real values.
List<String> _poisoned(int count, {int seed = 4012}) {
  final rnd = Random(seed);
  const pieces = [
    '',
    ' ',
    '"',
    "'",
    r'\',
    '\n',
    '\r\n',
    '\t',
    '{',
    '}',
    '=',
    ',',
    '/',
    '..',
    '/home/utente/sviluppo/rete7',
    'lib/game/water_grid.dart',
    'C:\\Users\\x',
    'http://127.0.0.1:9090/api/v1/query?q=up',
    'https://example.com/a b',
    'è',
    'à',
    'Ü',
    '中文',
    '🙂',
    '\u0000',
    '\u200b',
    'rm -rf /',
    'completed',
    'Completed',
    'completed ',
    'inline',
    'team',
    'coordinator',
    'other',
    'none',
    'Meno Tredici!',
    'a',
    'Z',
    '9',
    '_',
    '-',
  ];
  return [
    for (var i = 0; i < count; i++)
      [
        for (var j = 0, n = rnd.nextInt(5); j < n; j++)
          pieces[rnd.nextInt(pieces.length)],
        // Random code units too, surrogates and controls included.
        if (rnd.nextBool()) String.fromCharCode(rnd.nextInt(0xFFFF)),
      ].join(),
  ];
}

final _labelShape = RegExp(r'^[a-z0-9_-]{1,40}$');

void main() {
  final poisoned = _poisoned(10000);

  group('every label function stays in its set', () {
    test('outcomeLabel', () {
      final allowed = {...outcomeLabels, otherLabel};
      for (final s in poisoned) {
        expect(allowed, contains(outcomeLabel(s)), reason: s);
      }
      for (final o in outcomeLabels) {
        expect(outcomeLabel(o), o);
      }
    });

    test('sourceLabel', () {
      final allowed = {...sourceLabels, otherLabel};
      for (final s in poisoned) {
        expect(allowed, contains(sourceLabel(s)), reason: s);
      }
      for (final v in sourceLabels) {
        expect(sourceLabel(v), v);
      }
    });

    test('agentLabel', () {
      final allowed = {...agentLabels, otherLabel};
      for (final s in poisoned) {
        expect(allowed, contains(agentLabel(s)), reason: s);
      }
      expect(agentLabel(null), noneLabel);
      expect(agentLabel('coordinator'), 'coordinator');
      expect(agentLabel('mcp__server__tool'), otherLabel);
    });

    test('toolLabel and toolResultLabel', () {
      for (final t in ToolType.values) {
        expect(toolLabels, contains(toolLabel(t)));
      }
      expect(toolLabel(ToolType.mcp), 'mcp');
      expect(toolLabel(ToolType.codeMap), 'codeMap');
      for (final ok in [true, false]) {
        for (final refused in [true, false]) {
          expect(
            toolResultLabels,
            contains(toolResultLabel(ok: ok, refused: refused)),
          );
        }
      }
      expect(toolResultLabel(ok: true), 'ok');
      expect(toolResultLabel(ok: false), 'error');
      expect(toolResultLabel(ok: false, refused: true), 'refused');
    });

    test('stopLabels', () {
      expect(stopLabels(null), (stopCode: noneLabel, verdict: noneLabel));
      for (final v in RunVerdict.values) {
        for (final c in StopCode.values) {
          final l = stopLabels(
            RunOutcome(verdict: v, stopCode: c, rationale: 'poison "\n" /x'),
          );
          expect(stopCodeLabels, contains(l.stopCode));
          expect(verdictLabels, contains(l.verdict));
        }
      }
      expect(
        stopLabels(
          const RunOutcome(
            verdict: RunVerdict.failed,
            stopCode: StopCode.transportError,
            rationale: 'x',
          ),
        ),
        (stopCode: 'transportError', verdict: 'failed'),
      );
    });

    test('planModeLabel', () {
      expect(planModeLabels, [planModeLabel(false), planModeLabel(true)]);
    });

    test('projectLabels and projectLabelOf, over random project names', () {
      final rnd = Random(9);
      for (var batch = 0; batch < 200; batch++) {
        final names = [
          for (var i = 0, n = rnd.nextInt(30); i < n; i++)
            poisoned[rnd.nextInt(poisoned.length)],
        ];
        final paths = [for (final n in names) '/home/u/sviluppo/$n'];
        final labels = projectLabels(paths);
        final named = labels.values.where((v) => v != otherLabel).toSet();
        expect(named.length, lessThanOrEqualTo(maxProjectLabels));
        for (final v in labels.values) {
          expect(v == otherLabel || _labelShape.hasMatch(v), isTrue, reason: v);
          expect(v, isNot(noneLabel));
        }
        // Names are unique: two projects never share one label.
        expect(
          named.length,
          labels.values.where((v) => v != otherLabel).length,
        );
        final allowed = {...named, otherLabel, noneLabel};
        for (final s in poisoned.take(500)) {
          expect(allowed, contains(projectLabelOf(s, labels)), reason: s);
        }
        expect(projectLabelOf(null, labels), noneLabel);
      }
    });
  });

  group('projectLabels', () {
    test('21 projects give 20 names plus other', () {
      final paths = [
        for (var i = 0; i < 21; i++)
          '/home/u/sviluppo/p${i.toString().padLeft(2, '0')}',
      ];
      final labels = projectLabels(paths);
      expect(labels, hasLength(21));
      expect(labels.values.where((v) => v != otherLabel), hasLength(20));
      // The first twenty by sanitised name keep theirs.
      expect(labels['/home/u/sviluppo/p00'], 'p00');
      expect(labels['/home/u/sviluppo/p19'], 'p19');
      expect(labels['/home/u/sviluppo/p20'], otherLabel);
    });

    test('two projects with the same sanitised name both map to other', () {
      final labels = projectLabels([
        '/home/u/sviluppo/rete7',
        '/home/u/BrainiacPlus/agent_workspace/Rete7',
        '/home/u/sviluppo/bp',
      ]);
      expect(labels['/home/u/sviluppo/rete7'], otherLabel);
      expect(labels['/home/u/BrainiacPlus/agent_workspace/Rete7'], otherLabel);
      expect(labels['/home/u/sviluppo/bp'], 'bp');
    });

    test('collisions do not take one of the twenty places', () {
      final paths = [
        '/a/dup',
        '/b/dup',
        for (var i = 0; i < 20; i++) '/c/q${i.toString().padLeft(2, '0')}',
      ];
      final labels = projectLabels(paths);
      expect(labels.values.where((v) => v != otherLabel), hasLength(20));
    });

    test("'Meno Tredici!' gives meno_tredici_", () {
      expect(projectNameLabel('Meno Tredici!'), 'meno_tredici_');
      expect(
        projectLabels(['/home/u/sviluppo/Meno Tredici!']).values.single,
        'meno_tredici_',
      );
    });

    test('41 chars are cut to 40', () {
      final long = 'a' * 41;
      expect(projectNameLabel(long), 'a' * 40);
      expect(projectLabels(['/x/$long']).values.single, 'a' * 40);
    });

    test('repeated underscores are merged', () {
      expect(projectNameLabel('a  --  b__c'), 'a_--_b_c');
    });

    test('a name that would read as a reserved value maps to other', () {
      final labels = projectLabels(['/x/other', '/x/None', '/x/中文']);
      expect(labels['/x/other'], otherLabel);
      expect(labels['/x/None'], otherLabel);
      // «中文» sanitises to «_»: a real, if ugly, name.
      expect(labels['/x/中文'], '_');
    });

    test('the same project path twice is one project, not a collision', () {
      final labels = projectLabels(['/x/rete7', '/x/rete7/']);
      expect(labels.values.toSet(), {'rete7'});
      expect(projectLabelOf('/x/rete7/', labels), 'rete7');
    });

    test('projectLabelOf: null is none, an unknown path is other', () {
      final labels = projectLabels(['/x/rete7']);
      expect(projectLabelOf(null, labels), noneLabel);
      expect(projectLabelOf('/x/rete7', labels), 'rete7');
      expect(projectLabelOf('/y/rete7', labels), otherLabel);
    });
  });

  test('knownAgentIds equals the AgentRegistry ids', () {
    expect(knownAgentIds, [for (final a in AgentRegistry().agents) a.id]);
    expect(agentLabels, [...knownAgentIds, noneLabel]);
  });

  test("outcomeLabel('x') gives other", () {
    expect(outcomeLabel('x'), otherLabel);
  });

  test('the declared sets are the closed vocabularies, sized as the spec '
      'says', () {
    expect(outcomeLabels, hasLength(5));
    expect(sourceLabels, hasLength(3));
    expect(toolLabels, hasLength(ToolType.values.length));
    // 21 since `ask` (2026-11-05), 23 with mcp_script and mcp_search
    // (spec 2026-11-03-mcp-script-design), 24 with phone.
    // 25 with github (spec 2026-11-05-github-link-design), 26 with skill
    // (the skills of 2026-11-07), 27 with browser (spec 2026-11-18), 28
    // with threads (spec 2026-12-02), 29 with room (workspace3d, M3), 30
    // with whatsapp (spec 2026-12-10), 31 with seo (spec 2026-12-14), 32
    // with computer (spec 2026-12-16), 33 with generate (spec 2026-12-21),
    // 34 with images (spec 2026-12-26), 35 with instagram (spec 2026-12-28).
    expect(toolLabels, hasLength(35));
    expect(stopCodeLabels, hasLength(StopCode.values.length + 1));
    expect(verdictLabels, hasLength(RunVerdict.values.length + 1));
    expect(agentLabels, hasLength(13));
    for (final set in [
      outcomeLabels,
      sourceLabels,
      toolLabels,
      toolResultLabels,
      stopCodeLabels,
      verdictLabels,
      agentLabels,
      planModeLabels,
      tokenDirectionLabels,
    ]) {
      expect(set.toSet(), hasLength(set.length), reason: '$set');
      expect(set, isNot(contains(otherLabel)), reason: '$set');
    }
  });
}
