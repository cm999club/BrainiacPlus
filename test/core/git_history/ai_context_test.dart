import 'package:brainiac_plus/core/git_history/ai_context.dart';
import 'package:brainiac_plus/core/git_history/diff_model.dart';
import 'package:flutter_test/flutter_test.dart';

FileDiff _file(String path, int hunks, {int lines = 3}) => FileDiff(
  oldPath: path,
  newPath: path,
  change: FileChange.modified,
  hunks: [
    for (var h = 0; h < hunks; h++)
      Hunk(
        oldStart: h * 10 + 1,
        oldCount: lines,
        newStart: h * 10 + 1,
        newCount: lines,
        section: '',
        lines: [
          for (var i = 0; i < lines; i++)
            DiffLine(LineKind.added, '$path h$h riga $i', newNo: i + 1),
        ],
      ),
  ],
);

void main() {
  test('under the limit: everything, no cut note', () {
    final c = buildDiffContext(
      subject: 'feat: x',
      body: 'perché',
      stats: const [FileStat(path: 'a.dart', added: 3, removed: 0)],
      diffs: [_file('a.dart', 1)],
    );
    expect(c.text, contains('feat: x'));
    expect(c.text, contains('perché'));
    expect(c.text, contains('a.dart (+3 −0)'));
    expect(c.text, contains('+a.dart h0 riga 2'));
    expect(c.text, isNot(contains('[Tagliato')));
    expect(c.cutFiles, 0);
    expect(c.cutHunks, 0);
  });

  test('over the limit keeps preferred hunks first and says what was cut', () {
    final diffs = [
      _file('a.dart', 5, lines: 40),
      _file('b.dart', 5, lines: 40),
    ];
    final c = buildDiffContext(
      subject: 's',
      stats: const [],
      diffs: diffs,
      prefer: {('b.dart', 3)},
      limit: 2000,
    );
    expect(c.text.length, lessThanOrEqualTo(2000 + 200));
    expect(c.text, contains('b.dart h3 riga 0'));
    expect(c.cutHunks, greaterThan(0));
    expect(c.text, contains('[Tagliato:'));
  });

  test('binary and too big files are named, not read', () {
    final c = buildDiffContext(
      subject: 's',
      stats: const [FileStat(path: 'img.png')],
      diffs: const [
        FileDiff(
          oldPath: 'img.png',
          newPath: 'img.png',
          change: FileChange.modified,
          binary: true,
        ),
        FileDiff(
          oldPath: 'lock',
          newPath: 'lock',
          change: FileChange.modified,
          tooBig: true,
        ),
      ],
    );
    expect(c.text, contains('img.png (binario)'));
    expect(c.text, contains('(img.png: binario o troppo grande, non letto)'));
    expect(c.text, contains('(lock: binario o troppo grande, non letto)'));
  });

  test('thousands of files: the whole text stays within the limit', () {
    final stats = [
      for (var i = 0; i < 5000; i++)
        FileStat(path: 'lib/cartella/file_$i.dart', added: 1, removed: 1),
    ];
    final c = buildDiffContext(
      subject: 'feat: tanti file',
      body: 'corpo ' * 5000,
      stats: stats,
      diffs: [
        for (var i = 0; i < 20; i++) _file('lib/cartella/file_$i.dart', 1),
      ],
      totalFiles: 5000,
    );
    expect(c.text.length, lessThanOrEqualTo(kAiContextChars));
    expect(c.text, contains('feat: tanti file'));
    expect(c.text, matches(RegExp(r'… e altri \d+ file')));
    expect(c.text, contains('[Tagliato:'));
  });

  test('files not read count as cut: the note says it', () {
    final stats = [
      for (var i = 0; i < 25; i++)
        FileStat(path: 'f$i.dart', added: 3, removed: 0),
    ];
    final c = buildDiffContext(
      subject: 'feat: 25 file',
      stats: stats,
      diffs: [for (var i = 0; i < 20; i++) _file('f$i.dart', 1)],
      totalFiles: 25,
    );
    expect(c.cutFiles, 5);
    expect(c.text, contains('[Tagliato: 5 file'));
  });

  test('the explainer reserve leaves room inside the limit', () {
    final c = buildDiffContext(
      subject: 's',
      stats: const [],
      diffs: [for (var i = 0; i < 50; i++) _file('f$i.dart', 5, lines: 40)],
    );
    final asked = withAsk(c.text, 'Domanda: ', 'x' * 50000);
    expect(asked.length, lessThanOrEqualTo(kAiContextChars));
    expect(asked, startsWith(c.text));
  });

  test('one file in focus out of many: no cut note when it fits', () {
    final c = buildDiffContext(
      subject: 's',
      stats: [
        for (var i = 0; i < 5; i++)
          FileStat(path: 'f$i.dart', added: 3, removed: 0),
      ],
      diffs: [_file('f2.dart', 1)],
      totalFiles: 1,
      focus: 'f2.dart',
    );
    expect(c.text, contains('File in esame: f2.dart'));
    expect(c.text, isNot(contains('[Tagliato')));
    expect(c.cutFiles, 0);
  });

  test('nothing missing: no cut note', () {
    final c = buildDiffContext(
      subject: 's',
      stats: [
        for (var i = 0; i < 3; i++)
          FileStat(path: 'f$i.dart', added: 3, removed: 0),
      ],
      diffs: [for (var i = 0; i < 3; i++) _file('f$i.dart', 2)],
      totalFiles: 3,
    );
    expect(c.text, isNot(contains('[Tagliato')));
    expect(c.cutFiles, 0);
    expect(c.cutHunks, 0);
  });

  test('only the file list shortened: the note says so', () {
    final c = buildDiffContext(
      subject: 's',
      stats: [
        for (var i = 0; i < 600; i++) FileStat(path: 'lib/rinominato_$i.dart'),
      ],
      diffs: [
        for (var i = 0; i < 600; i++)
          FileDiff(
            oldPath: 'lib/vecchio_$i.dart',
            newPath: 'lib/rinominato_$i.dart',
            change: FileChange.renamed,
          ),
      ],
    );
    expect(c.text, contains('[Tagliato: elenco file accorciato]'));
    expect(c.text, isNot(contains('0 file, 0 blocchi')));
  });

  test('a tiny limit keeps the note and never goes over', () {
    for (final limit in [50, 80, 119]) {
      final c = buildDiffContext(
        subject: 'feat: un oggetto lungo ' * 10,
        body: 'corpo ' * 100,
        stats: const [FileStat(path: 'a.dart', added: 3, removed: 0)],
        diffs: [_file('a.dart', 3, lines: 20)],
        limit: limit,
      );
      expect(c.text.length, lessThanOrEqualTo(limit), reason: '$limit');
      expect(c.text, contains('[Tagliato'), reason: '$limit');
    }
  });

  test('clipping never splits a surrogate pair', () {
    bool wellFormed(String s) {
      for (var i = 0; i < s.length; i++) {
        final u = s.codeUnitAt(i);
        if (u >= 0xD800 && u <= 0xDBFF) {
          if (i + 1 >= s.length) return false;
          final v = s.codeUnitAt(i + 1);
          if (v < 0xDC00 || v > 0xDFFF) return false;
          i++;
        } else if (u >= 0xDC00 && u <= 0xDFFF) {
          return false;
        }
      }
      return true;
    }

    for (var extra = 0; extra < 4; extra++) {
      final asked = withAsk(
        '',
        '',
        '😀' * 5000,
        limit: kAiAskReserve + 100 + extra,
      );
      expect(wellFormed(asked), isTrue, reason: '$extra');
      final c = buildDiffContext(
        subject: 's',
        body: '😀' * 5000,
        stats: const [],
        diffs: const [],
        limit: 1000 + extra,
      );
      expect(wellFormed(c.text), isTrue, reason: '$extra');
    }
  });

  test('hunks not preferred keep their order', () {
    final diffs = [for (var i = 0; i < 40; i++) _file('f$i.dart', 1)];
    final c = buildDiffContext(
      subject: 's',
      stats: const [],
      diffs: diffs,
      prefer: {('f20.dart', 0)},
    );
    final at = [for (var i = 0; i < 40; i++) c.text.indexOf('--- f$i.dart @@')];
    expect(at[20], lessThan(at[0]));
    for (var i = 1; i < 40; i++) {
      if (i == 20 || i == 21) continue;
      expect(at[i - 1], lessThan(at[i]), reason: 'f${i - 1} before f$i');
    }
    expect(at[19], lessThan(at[21]));
  });

  test('parseRisk', () {
    expect(parseRisk('Fa x.\nRischio: medio'), Risk.medium);
    expect(parseRisk('Rischio: Basso.'), Risk.low);
    expect(parseRisk('**Rischio:** alto'), Risk.high);
    expect(parseRisk('niente'), Risk.unknown);
  });

  test('commit style hint', () {
    expect(
      commitStyleHint(['feat: a', 'fix(x): b', 'chore: c', 'random']),
      allOf(contains('feat:'), contains('English')),
    );
    expect(
      commitStyleHint(['aggiunto il menu', 'tolta la barra per ora']),
      allOf(contains('italiano'), isNot(contains('feat:'))),
    );
    expect(commitStyleHint(const []), contains('English'));
  });

  test('chat prefill', () {
    expect(
      chatPrefill(question: 'Perché?', sha7: 'abc1234', path: 'lib/a.dart'),
      'Perché?\n\n(commit abc1234, file lib/a.dart)',
    );
    expect(
      chatPrefill(question: 'Perché?', sha7: 'abc1234'),
      'Perché?\n\n(commit abc1234)',
    );
  });
}
