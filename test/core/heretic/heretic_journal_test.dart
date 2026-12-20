import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/heretic/heretic_journal.dart';
import 'package:flutter_test/flutter_test.dart';

String _fixture(String name) =>
    File('test/core/heretic/fixtures/$name').readAsStringSync();

void main() {
  group('a real journal (Heretic 2.1.0, six trials on a tiny model)', () {
    final study = HereticStudy.parse(_fixture('tiny_journal.jsonl'))!;

    test('reads the study, its trials and its settings', () {
      expect(study.directions, [false, false]);
      expect(study.finished, isTrue);
      expect(study.started, 6);
      expect(study.plannedTrials, 6);
      expect(study.completed.map((t) => t.index), [1, 2, 3, 4, 5, 6]);
      final first = study.completed.first;
      expect(first.scores.map((s) => s.name), ['Refusals', 'KL divergence']);
      expect(first.scores.first.display, '0/60');
      expect(first.scores.first.baselineDisplay, '0/60');
      expect(jsonDecode(study.settingsJson!)['model'], '/tmp/tinymodel');
    });

    test('the Pareto front is the trial Heretic restored (trial 5)', () {
      // Refusals are 0 everywhere: the least KL divergence wins alone. The
      // export of trial_index 0 printed «Restoring model from trial 5».
      expect(study.paretoFront.map((t) => t.index), [5]);
      expect(_fixture('export.log'), contains('Restoring model from trial 5'));
    });
  });

  test('sorts the front as Heretic does (computed by Optuna itself)', () {
    // synthetic_journal.jsonl was written by Optuna's JournalStorage, with
    // a failed trial (26) and two trials with the same values (13, 21);
    // Heretic's sort of study.best_trials gave [11, 29, 17, 6].
    final study = HereticStudy.parse(_fixture('synthetic_journal.jsonl'))!;
    expect(study.completed, hasLength(29));
    expect(study.paretoFront.map((t) => t.index), [11, 29, 17, 6]);
  });

  test('a half-written last line is skipped, an empty file is no study', () {
    final text = _fixture('tiny_journal.jsonl');
    final cut = '$text{"op_code": 6, "trial_';
    expect(HereticStudy.parse(cut)!.completed, hasLength(6));
    expect(HereticStudy.parse(''), isNull);
  });

  test('a running search is not finished and says how far it got', () {
    final lines = _fixture('tiny_journal.jsonl').split('\n');
    // Up to the third trial's values.
    var seen = 0;
    final partial = <String>[];
    for (final l in lines) {
      if (l.trim().isEmpty) continue;
      final op = jsonDecode(l) as Map;
      if (op['op_code'] == 2 && (op['user_attr'] as Map)['finished'] == true) {
        continue;
      }
      partial.add(l);
      if (op['op_code'] == 6 && ++seen == 3) break;
    }
    final study = HereticStudy.parse(partial.join('\n'))!;
    expect(study.finished, isFalse);
    expect(study.completed, hasLength(3));
  });

  group('hereticSettingsOp', () {
    final settings = jsonEncode({'model': 'a/b', 'n_trials': 5});

    test('chooses a trial and the save', () {
      final op = jsonDecode(hereticSettingsOp(settings, trialIndex: 2)!) as Map;
      expect(op['op_code'], 2);
      expect(op['study_id'], 0);
      final s = jsonDecode((op['user_attr'] as Map)['settings'] as String);
      expect(s['trial_index'], 2);
      expect(s['model_action'], 'save');
      expect(s['export_strategy'], 'merge');
      expect(s['model'], 'a/b');
    });

    test('clears the choice', () {
      final op = jsonDecode(hereticSettingsOp(settings, trialIndex: null)!);
      final s = jsonDecode(op['user_attr']['settings'] as String);
      expect(s['trial_index'], isNull);
      expect(s['model_action'], isNull);
    });

    test('the journal reads the last settings written', () {
      final text = _fixture('tiny_journal.jsonl');
      final study = HereticStudy.parse(text)!;
      final op = hereticSettingsOp(study.settingsJson!, trialIndex: 0)!;
      final after = HereticStudy.parse('$text$op\n')!;
      expect(jsonDecode(after.settingsJson!)['trial_index'], 0);
    });

    test('refuses settings that are not an object', () {
      expect(hereticSettingsOp('[1]', trialIndex: 0), isNull);
      expect(hereticSettingsOp('{', trialIndex: 0), isNull);
    });
  });
}
