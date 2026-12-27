import 'dart:io';

import 'package:brainiac_plus/core/git_history/history_reader.dart';
import 'package:brainiac_plus/core/git_history/ignore_file.dart';
import 'package:brainiac_plus/core/git_history/time_travel.dart';
import 'package:brainiac_plus/core/services/github/project_repo.dart';
import 'package:flutter_test/flutter_test.dart';

import 'temp_repo.dart';

void main() {
  test('one line, tied to the root, odd names escaped', () {
    expect(ignoreLine('lib/a.dart'), '/lib/a.dart');
    expect(ignoreLine('build', folder: true), '/build/');
    expect(ignoreLine('a[1]*.txt'), r'/a\[1]\*.txt');
    expect(ignoreLine('tail  '), r'/tail\ \ ');
    expect(ignoreLine('a\nb'), isNull);
  });

  test('keeps the line ends of the file, never the same line twice', () {
    expect(withIgnoreLine('', '/a'), '/a\n');
    expect(withIgnoreLine('x', '/a'), 'x\n/a\n');
    expect(withIgnoreLine('x\r\n', '/a'), 'x\r\n/a\r\n');
    expect(withIgnoreLine('/a\r\nx\r\n', '/a'), '/a\r\nx\r\n');
  });

  test('git agrees: exactly that file, exactly that folder', () async {
    final repo = await TempRepo.create();
    addTearDown(repo.dispose);
    await repo.commit('one', {'a': '1'});
    const odd = ['a[1].txt', '#note', '!important', 'sub/keep.txt'];
    for (final f in [...odd, 'a1.txt', 'out/x', 'out/y/z', 'sub/out/x']) {
      repo.write(f, 'n');
    }
    for (final f in odd) {
      expect(ignoreFromNowOn(repo.root, f), isA<TravelOk>());
    }
    ignoreFromNowOn(repo.root, 'out', folder: true);
    final left = (await HistoryReader(runGit).workingChanges(repo.root))!;
    expect(
      {for (final c in left) c.path},
      {'.gitignore', 'a1.txt', 'sub/out/x'},
    );
  });

  test('a .gitignore that is a link is left alone', () async {
    final repo = await TempRepo.create();
    addTearDown(repo.dispose);
    final target = File('${repo.root}/elsewhere')..writeAsStringSync('x\n');
    Link('${repo.root}/.gitignore').createSync(target.path);
    expect(ignoreFromNowOn(repo.root, 'a'), isA<TravelRefused>());
    expect(target.readAsStringSync(), 'x\n');
  });
}
