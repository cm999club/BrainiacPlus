import 'dart:io';

import 'package:brainiac_plus/core/heretic/heretic_progress.dart';
import 'package:flutter_test/flutter_test.dart';

HereticProgress _readAll(String text, [HereticProgress? from]) {
  var p = from ?? const HereticProgress();
  for (final l in text.split('\n')) {
    p = p.read(l);
  }
  return p;
}

void main() {
  test('a real search: trials counted, then finished', () {
    final log = File(
      'test/core/heretic/fixtures/search.log',
    ).readAsStringSync();
    final head = log.substring(0, log.indexOf('Running trial 4 of 6'));
    final mid = _readAll(head);
    expect(mid.stage, HereticStage.searching);
    expect(mid.trial, 3);
    expect(mid.trials, 6);
    expect(mid.remaining, '5s');
    expect(mid.noAccelerator, isTrue);

    final end = _readAll(log);
    expect(end.stage, HereticStage.searchDone);
    expect(end.trial, 6);
    expect(end.remaining, isNull);
    expect(hereticErrorOf(log.split('\n')), 'EOFError');
  });

  test('a real export: the trial restored and where it went', () {
    final log = File(
      'test/core/heretic/fixtures/export.log',
    ).readAsStringSync();
    final p = _readAll(log);
    expect(p.stage, HereticStage.saved);
    expect(p.restoredTrial, 5);
    expect(p.savedTo, '/tmp/hjob/out');
  });

  test('stages before the trials', () {
    var p = const HereticProgress().read('Loading model Qwen/Qwen3-4B...');
    expect(p.stage, HereticStage.loadingModel);
    p = p.read('Determining optimal batch size...');
    expect(p.stage, HereticStage.measuring);
    p = p.read('Getting baseline scores...');
    expect(p.stage, HereticStage.preparing);
    expect(p.lastLine, 'Getting baseline scores...');
  });

  test('a progress bar redrawn with carriage returns keeps its end', () {
    final p = const HereticProgress().read(
      'Loading weights:  10%|█\rLoading weights: 100%|██████████| 39/39',
    );
    expect(p.lastLine, 'Loading weights: 100%|██████████| 39/39');
  });

  test('the error of a traceback', () {
    expect(
      hereticErrorOf([
        '│ ❱ 12 │ x │',
        'torch.OutOfMemoryError: CUDA out of memory.',
        '',
      ]),
      'torch.OutOfMemoryError: CUDA out of memory.',
    );
    expect(hereticErrorOf(['all fine']), isNull);
  });
}
