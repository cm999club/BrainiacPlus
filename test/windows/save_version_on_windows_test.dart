// «Salva versione» on a real Windows machine (the windows-build workflow):
// the dialog and where a publish goes, as on Linux; and the machine's own
// git, through SafeGit's plain mode, that saves, stops following an ignored
// file and keeps it on the disk.
import 'dart:io';

import 'package:brainiac_plus/core/git_history/history_reader.dart';
import 'package:brainiac_plus/core/git_history/ignore_file.dart';
import 'package:brainiac_plus/core/git_history/save_and_update.dart';
import 'package:brainiac_plus/core/git_history/time_travel.dart';
import 'package:brainiac_plus/features/dashboard/history/history_providers.dart';
import 'package:flutter_test/flutter_test.dart';

import '../core/git_history/temp_repo.dart';
import '../core/services/github/github_destination_test.dart' as destination;
import '../features/dashboard/history/save_version_dialog_test.dart' as dialog;

void main() => group('saving a version on Windows', () {
  dialog.main();
  destination.main();

  test('real git: what is ignored leaves git and stays on the disk', () async {
    final repo = await TempRepo.create();
    addTearDown(repo.dispose);
    await repo.commit('one', {'src/a.txt': 'one\n', 'log/out.txt': 'x\n'});
    expect(ignoreFromNowOn(repo.root, 'log', folder: true), isA<TravelOk>());
    repo.write('src/a.txt', 'two\n');
    repo.write('log/out.txt', 'y\n');

    const reader = HistoryReader(runHistoryGit);
    final changes = {
      for (final c in (await reader.workingChanges(repo.root))!) c.path: c,
    };
    expect(changes.keys, containsAll(['src/a.txt', 'log/out.txt']));
    expect(changes['log/out.txt']!.ignored, isTrue);
    expect(await reader.savedText(repo.root, 'src/a.txt'), contains('one'));

    final saved =
        await SaveAndUpdate(runHistoryGit, network: runHistoryNetworkGit).save(
          repo.root,
          ['src/a.txt', '.gitignore'],
          'two',
          unfollow: ['log/out.txt'],
        );
    expect(saved, isA<TravelOk>());
    expect(
      (await repo.git(['ls-files'])).split('\n').map((l) => l.trim()),
      unorderedEquals(['.gitignore', 'src/a.txt']),
    );
    expect(repo.read('log/out.txt'), 'y\n');
  });
}, skip: !Platform.isWindows ? 'only on Windows' : false);
