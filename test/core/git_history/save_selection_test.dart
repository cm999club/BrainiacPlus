import 'package:brainiac_plus/core/git_history/history_reader.dart';
import 'package:brainiac_plus/core/git_history/save_selection.dart';
import 'package:flutter_test/flutter_test.dart';

WorkingChange c(
  String path, {
  String code = ' M',
  bool secret = false,
  bool ignored = false,
  bool unfollowed = false,
  String? from,
}) => WorkingChange(
  path: path,
  code: code,
  untracked: code == '??',
  secret: secret,
  ignored: ignored,
  unfollowed: unfollowed,
  oldPath: from,
);

void main() {
  final a = c('lib/a.dart');
  final n = c('lib/New.dart', code: '??');
  final readme = c('README.md');
  final gone = c('old.txt', code: ' D');
  final env = c('.env', code: '??', secret: true);
  final built = c('build/out.txt', ignored: true);
  final clash = c('x.txt', code: 'UU');
  final all = [a, n, readme, gone, env, built, clash];

  test('in by default: not secrets, not ignored files, not conflicts', () {
    final s = SaveSelection(all);
    expect(s.chosen, [a, n, readme, gone]);
    expect(s.put(all, true).chosen, [a, n, readme, gone, built]);
    expect(s.stateOf(all), isNull);
    expect(s.stateOf([env]), isFalse);
    expect(s.only(readme).chosen, [readme]);
  });

  test('a file that appears later comes in; the choices stay', () {
    final s = SaveSelection(all).put([a], false);
    final ignore = c('.gitignore', code: '??');
    expect(s.over([a, ignore]).chosen, [ignore]);
  });

  test('ignored files leave git only when asked, and not if put in', () {
    final s = SaveSelection(all);
    expect(s.toSave(stopFollowing: false).unfollow, isEmpty);
    expect(s.toSave(stopFollowing: true).unfollow, ['build/out.txt']);
    final forced = s.put([built], true).toSave(stopFollowing: true);
    expect(forced.unfollow, isEmpty);
    expect(forced.paths, contains('build/out.txt'));
  });

  test('a rename carries its old name, a file taken out goes apart', () {
    final s = SaveSelection([
      c('b', code: 'R ', from: 'a'),
      c('out', code: 'D ', unfollowed: true),
    ]).toSave(stopFollowing: false);
    expect(s.paths, ['b']);
    expect(s.renamedFrom, ['a']);
    expect(s.unfollow, ['out']);
  });

  test('search and filters', () {
    expect(visibleChanges(all, query: 'LIB new'), [n]);
    expect(visibleChanges(all, filter: ChangeFilter.deleted), [gone]);
    expect(visibleChanges(all, filter: ChangeFilter.added), [n, env]);
    expect(visibleChanges(all, query: 'zzz'), isEmpty);
  });

  test('rows: the root, the folders, then what stays out', () {
    final rows = saveRows(all, closed: {'lib'});
    expect(
      [
        for (final r in rows)
          switch (r) {
            FolderRow(:final folder, :final closed) => '[$folder $closed]',
            FileRow(:final change) => change.path,
            LeftOutRow(:final ignored, :final secrets) =>
              'out ${ignored.length} ${secrets.length}',
          },
      ],
      [
        '[ false]', 'old.txt', 'README.md', 'x.txt', '[lib true]', //
        'out 1 1', 'build/out.txt', '.env',
      ],
    );
  });

  test('the message of the model in two fields, and back', () {
    final m = splitMessage('```\n"feat: menu"\n\n- prices\n- photos\n```');
    expect(m.title, 'feat: menu');
    expect(m.details, '- prices\n- photos');
    expect(joinMessage(m.title, m.details), 'feat: menu\n\n- prices\n- photos');
    expect(joinMessage(' x ', ' '), 'x');
    expect(splitMessage('').title, '');
  });
}
