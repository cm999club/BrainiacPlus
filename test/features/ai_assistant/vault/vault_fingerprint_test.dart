import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/features/ai_assistant/vault/vault_fingerprint.dart';
import 'package:flutter_test/flutter_test.dart';

// F6 spec §8.2 and §16 commit 5: three fingerprints per file. What
// Obsidian rewrites on its own — a re-serialised `.base` or `.canvas`, the
// links and the whole frontmatter after a rename — changes `raw` but not
// `own`; only a real change by the user does. The files under
// test/fixtures/vault/obsidian/ were written by Obsidian 1.14.4 itself in
// scratch vaults with invented data (§1.4, §17.2): `*-written` is what the
// app (or its prototype) wrote, `*-obsidian` and `*-after-rename` what
// Obsidian made of it.

String fixture(String name) =>
    File('test/fixtures/vault/obsidian/$name').readAsStringSync();

VaultFingerprints fp(String path, String text) => fingerprintText(path, text);

void main() {
  group('SHA-256', () {
    test('the known vectors', () {
      expect(
        sha256Hex(const []),
        'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855',
      );
      expect(
        sha256Hex(utf8.encode('abc')),
        'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad',
      );
    });

    test('a file of no kind the vault reads: only its bytes', () {
      final f = fingerprintBytes('lock', const []);
      expect(f.raw, sha256Hex(const []));
      expect(f.bytesOnly, isTrue);
    });
  });

  group('notes', () {
    final written = fixture('run-written.md');
    final plain = written
        .replaceAll('esito: "fallita"', 'esito: fallita')
        .replaceAll(
          'motivo: "errore di comunicazione"',
          'motivo: errore di comunicazione',
        )
        .replaceAll('tono: "esterno"', 'tono: esterno');

    test('quoted and plain frontmatter mean the same', () {
      expect(plain, isNot(written));
      final a = fp('a.md', written), b = fp('a.md', plain);
      expect(a.raw, isNot(b.raw));
      expect(a.content, b.content);
      expect(a.own, b.own);
    });

    test('the order of the properties does not count', () {
      final swapped = plain.replaceFirst(
        'esito: fallita\nmotivo: errore di comunicazione\n',
        'motivo: errore di comunicazione\nesito: fallita\n',
      );
      expect(swapped, isNot(plain));
      expect(fp('a.md', swapped).content, fp('a.md', plain).content);
    });

    test('nor does CRLF', () {
      final crlf = plain.replaceAll('\n', '\r\n');
      expect(fp('a.md', crlf).content, fp('a.md', plain).content);
      expect(fp('a.md', crlf).own, fp('a.md', plain).own);
    });

    test('blanks the user put at the end of a line of the body make the '
        'note theirs: two spaces are a line break in Markdown', () {
      final breaks = plain.replaceAll('\n## ', '  \n## ');
      final tab = plain.replaceAll('metà.\n', 'metà.\t\n');
      for (final changed in [breaks, tab]) {
        expect(changed, isNot(plain));
        expect(fp('a.md', changed).bytesOnly, isFalse);
        expect(fp('a.md', changed).content, isNot(fp('a.md', plain).content));
        expect(fp('a.md', changed).own, isNot(fp('a.md', plain).own));
      }
    });

    test('a comment the user wrote in the frontmatter makes the note '
        'theirs: on a line of its own, or after a value', () {
      final own = fp('a.md', written).own;
      final noted = [
        written.replaceFirst(
          'tono: "esterno"\n',
          'tono: "esterno"\n# NB: il deploy di venerdì dipende da questa\n',
        ),
        written.replaceFirst('tags:\n', 'tags:\n  # mie\n'),
        written.replaceFirst('durata_s: 1091\n', 'durata_s: 1091 # NB\n'),
        written.replaceFirst('tono: "esterno"\n', 'tono: "esterno" # NB\n'),
      ];
      for (final text in noted) {
        expect(text, isNot(written));
        expect(fp('a.md', text).bytesOnly, isFalse);
        expect(fp('a.md', text).own, isNot(own), reason: text);
      }
      // A comment the user changed is a change too.
      final other = noted.first.replaceFirst('venerdì', 'lunedì');
      expect(fp('a.md', other).own, isNot(fp('a.md', noted.first).own));
    });

    test('a line of a |- block that starts with # is text, not a comment: '
        'Obsidian\'s block for a quoted value of the app means the same', () {
      final a = fp('a.md', '---\nnota: "riga\\n# non un commento"\n---\n\nx\n');
      final b = fp(
        'a.md',
        '---\nnota: |-\n  riga\n  # non un commento\n---\n\nx\n',
      );
      expect(b.bytesOnly, isFalse);
      expect(a.content, b.content);
      expect(a.own, b.own);
    });

    test('what the app writes — no comment, no blank at the end of a line — '
        'keeps the fingerprints the manifests on disk already hold', () {
      final run = fp('x.md', fixture('run-written.md'));
      expect(
        run.content,
        'd2920d55d64d1b4d11c0a1e723ad159351b051ea6b41b7da04f91772951ba2f8',
      );
      expect(
        run.own,
        'c04601a00404c1e3cb37ff35adf15723ec8aef7000d3140e0d6d8860e5adbab7',
      );
      final part = fp('x.md', fixture('team-part-written.md'));
      expect(
        part.own,
        '2a6bba9ff8672345afb0e269fd5fb2c6c15d8496f09b287f7815e72871b8da3b',
      );
      expect(
        fp('x.md', fixture('reserialised-written.md')).own,
        '19c0673ec6ccf702e1ef5b888d2aea34ab9f560b19078de3bf98b1cac1fdd966',
      );
      expect(
        fp('x.base', fixture('Esecuzioni-written.base')).own,
        '79599633a2a65618fb7b488ef3048dcc9f0b648e73ede3cfecc1c5f1f5317e6a',
      );
    });

    test('[[progetti/rete7.md|rete7]] and [[Water Seven|Water Seven]]: the '
        'same own, a different content', () {
      final renamed = plain.replaceAll(
        '[[progetti/rete7.md|rete7]]',
        '[[Water Seven|Water Seven]]',
      );
      final a = fp('a.md', plain), b = fp('a.md', renamed);
      expect(a.content, isNot(b.content));
      expect(a.own, b.own);
    });

    test('the real rename of §1.4: Obsidian rewrote the link and the whole '
        'frontmatter, and the note is still the app\'s', () {
      final before = fp('run.md', written);
      final after = fp('run.md', fixture('run-after-rename.md'));
      expect(after.raw, isNot(before.raw));
      expect(after.content, isNot(before.content));
      expect(after.own, before.own);
    });

    test('the rename captured for this commit: the project, a file and the '
        'team\'s container renamed, the links in the frontmatter and the '
        'body shortened, the texts changed where they were the old name', () {
      final before = fp('part.md', fixture('team-part-written.md'));
      final after = fp('part.md', fixture('team-part-after-rename.md'));
      expect(after.content, isNot(before.content));
      expect(after.own, before.own);
    });

    test('a value the user changed makes the note theirs', () {
      final changed = plain.replaceAll('esito: fallita', 'esito: passata');
      expect(fp('a.md', changed).own, isNot(fp('a.md', plain).own));
    });

    test('so does a line the user added to the body', () {
      final added = plain.replaceAll('## Numeri', 'Mia nota.\n\n## Numeri');
      expect(fp('a.md', added).own, isNot(fp('a.md', plain).own));
    });

    test('so does a property the user removed', () {
      final removed = plain.replaceAll('token_out: 9120\n', '');
      expect(fp('a.md', removed).own, isNot(fp('a.md', plain).own));
    });

    test('what else Obsidian re-serialises (commit 2, measured) means the '
        'same: prudent quotes dropped, a line break as a |- block, a bare '
        'tab, C1 written raw', () {
      final a = fp(
        'a.md',
        '---\nnome: "-x"\nsi: "yes"\npercorso: "a\\nb"\ntab: "a\\tb"\n'
            'nel: "a\\u0085b"\n---\n\ncorpo\n',
      );
      final b = fp(
        'a.md',
        '---\nnome: -x\nsi: yes\npercorso: |-\n  a\n  b\ntab: a\tb\n'
            'nel: a\u0085b\n---\n\ncorpo\n',
      );
      expect(b.bytesOnly, isFalse);
      expect(a.content, b.content);
    });

    test('and the same, as Obsidian 1.14.4 itself re-serialised them after an '
        'empty processFrontMatter (|-, |2-, |, |+, bare and raw)', () {
      final written = fp('p.md', fixture('reserialised-written.md'));
      final obsidian = fp('p.md', fixture('reserialised-obsidian.md'));
      expect(fixture('reserialised-obsidian.md'), contains('spazio: |2-\n'));
      expect(obsidian.bytesOnly, isFalse);
      expect(obsidian.raw, isNot(written.raw));
      expect(obsidian.content, written.content);
      expect(obsidian.own, written.own);
    });

    test('an escaped \\[\\[ is text, not a link: changing it counts', () {
      const a = '---\ntipo: x\n---\n\nvedi \\[\\[acqua\\]\\]\n';
      const b = '---\ntipo: x\n---\n\nvedi \\[\\[fuoco\\]\\]\n';
      expect(fp('a.md', a).own, isNot(fp('a.md', b).own));
    });

    test('a Markdown link to a note of the vault — the fallback for a name '
        'with # or | — is reduced like a wikilink: Obsidian updates it after '
        'a rename too', () {
      const written =
          '---\ntipo: esecuzione\nprogetto: "rete7 #1"\n---\n\n'
          '**passata** · [rete7 \\#1](progetti/rete7%20%231.md)\n';
      final a = fp('a.md', written);
      for (final after in [
        written.replaceAll('%231.md)', '%232.md)'),
        written.replaceAll(
          '(progetti/rete7%20%231.md)',
          '(<progetti/rete7 #2.md>)',
        ),
        written.replaceAll('[rete7 \\#1]', '[rete7 #2]'),
        written.replaceAll('%20%231.md)', '%20%231%20(2).md)'),
      ]) {
        final b = fp('a.md', after);
        expect(b.bytesOnly, isFalse, reason: after);
        expect(b.content, isNot(a.content), reason: after);
        expect(b.own, a.own, reason: after);
      }
    });

    test('a Markdown link to the web or to a file outside the vault, or an '
        'escaped \\[x\\](y), is not reduced: changing it counts', () {
      for (final (before, after) in [
        (
          '[Grafana](http://localhost:3001/d/a)',
          '[Grafana](http://localhost:3002/d/a)',
        ),
        ('[regole](file:///w/CLAUDE.md)', '[regole](file:///x/CLAUDE.md)'),
        ('[regole](<file:///w/C L.md>)', '[regole](<file:///x/C L.md>)'),
        ('vedi \\[acqua\\](a.md)', 'vedi \\[acqua\\](b.md)'),
      ]) {
        expect(
          fp('a.md', '---\ntipo: x\n---\n\n$after\n').own,
          isNot(fp('a.md', '---\ntipo: x\n---\n\n$before\n').own),
          reason: after,
        );
      }
    });

    test('a note without frontmatter: its body, links reduced', () {
      final a = fp('a.md', 'testo [[x/y.md|y]] fine\n');
      final b = fp('a.md', 'testo [[Y|Y]] fine\n');
      expect(a.bytesOnly, isFalse);
      expect(a.content, isNot(b.content));
      expect(a.own, b.own);
    });

    test('a frontmatter outside the subset: only the bytes', () {
      const text = '---\nnota: >\n  due righe\n---\n\ncorpo\n';
      expect(fp('a.md', text).bytesOnly, isTrue);
    });

    test('malformed UTF-8: only the bytes', () {
      final f = fingerprintBytes('a.md', [0x2D, 0x2D, 0x2D, 0x0A, 0xC3, 0x28]);
      expect(f.bytesOnly, isTrue);
    });
  });

  group('version 1, the F6 as shipped', () {
    VaultFingerprints v1(String path, String text) =>
        fingerprintBytes(path, utf8.encode(text), version: 1);
    const written =
        '---\ntipo: esecuzione\n'
        'progetto: "[rete7 #1](progetti/rete7%20%231.md)"\n---\n\n'
        '**passata** · [rete7 \\#1](progetti/rete7%20%231.md) · '
        '[[esecuzioni/altra.md|altra]]\n';

    test('its own reduces the wikilinks only: a Markdown link to the vault '
        'counts; raw and content are this build\'s', () {
      expect(v1('a.md', written).raw, fp('a.md', written).raw);
      expect(v1('a.md', written).content, fp('a.md', written).content);
      expect(
        v1(
          'a.md',
          written.replaceAll('[[esecuzioni/altra.md|altra]]', '[[x]]'),
        ).own,
        v1('a.md', written).own,
      );
      final renamed = written.replaceAll('%231.md)', '%232.md)');
      expect(v1('a.md', renamed).own, isNot(v1('a.md', written).own));
      expect(fp('a.md', renamed).own, fp('a.md', written).own);
      // The content of the text with every wikilink written [[]]: what the
      // tests of a shipped manifest record.
      expect(
        v1('a.md', written).own,
        fp(
          'a.md',
          written.replaceAll('[[esecuzioni/altra.md|altra]]', '[[]]'),
        ).content,
      );
    });

    test('without a Markdown link to the vault, both versions agree', () {
      final text = fixture('run-written.md');
      expect(v1('a.md', text), fp('a.md', text));
      final board = fixture('rete7-written.canvas');
      expect(v1('a.canvas', board), fp('a.canvas', board));
    });

    test('a canvas: the same in its texts', () {
      String board(String target) =>
          '{"nodes":[{"id":"a","type":"text","text":"[w]($target)",'
          '"x":0,"y":0,"width":1,"height":1}],"edges":[]}';
      expect(
        v1('a.canvas', board('a%231.md')).own,
        isNot(v1('a.canvas', board('a%232.md')).own),
      );
      expect(
        fp('a.canvas', board('a%231.md')).own,
        fp('a.canvas', board('a%232.md')).own,
      );
    });
  });

  group('canvases', () {
    test('a tab-indented canvas and an indent=1 canvas mean the same', () {
      final written = fixture('rete7-written.canvas');
      final obsidian = fixture('rete7-obsidian.canvas');
      expect(written, contains('\n "nodes"'));
      expect(obsidian, contains('\n\t"nodes"'));
      final a = fp('c.canvas', written), b = fp('c.canvas', obsidian);
      expect(a.raw, isNot(b.raw));
      expect(a.content, b.content);
      expect(a.own, b.own);
    });

    test('links Obsidian updated in texts after a rename: the same own', () {
      final before = fp('c.canvas', fixture('rete7-obsidian.canvas'));
      final after = fp('c.canvas', fixture('rete7-after-rename.canvas'));
      expect(after.content, isNot(before.content));
      expect(after.own, before.own);
    });

    test('a link in a group\'s label is reduced too', () {
      const a = '{"nodes":[{"id":"g","type":"group","label":"[[a.md|a]]"}]}';
      const b = '{"nodes":[{"id":"g","type":"group","label":"[[B|B]]"}]}';
      expect(fp('c.canvas', a).own, fp('c.canvas', b).own);
    });

    test('a card the user moved makes the board theirs', () {
      final obsidian = fixture('rete7-obsidian.canvas');
      final moved = obsidian.replaceFirst('"x":0,"y":0,', '"x":40,"y":0,');
      expect(moved, isNot(obsidian));
      expect(fp('c.canvas', moved).own, isNot(fp('c.canvas', obsidian).own));
    });

    test('numbers as JavaScript has them: 40.0 is 40, 0.5 is not', () {
      const a = '{"nodes":[{"id":"r","x":40,"y":0.5}]}';
      const b = '{"nodes":[{"id":"r","x":40.0,"y":0.5}]}';
      const c = '{"nodes":[{"id":"r","x":40,"y":0.25}]}';
      expect(fp('c.canvas', a).content, fp('c.canvas', b).content);
      expect(fp('c.canvas', a).content, isNot(fp('c.canvas', c).content));
    });

    test('JSON that does not parse, or is not an object: only the bytes', () {
      expect(fp('c.canvas', '{"nodes":[').bytesOnly, isTrue);
      expect(fp('c.canvas', '[]').bytesOnly, isTrue);
    });
  });

  group('bases', () {
    test('a quoted and an unquoted .base mean the same', () {
      final written = fixture('Esecuzioni-written.base');
      final obsidian = fixture('Esecuzioni-obsidian.base');
      expect(written, contains("- 'tipo == \"esecuzione\"'"));
      expect(obsidian, contains('- tipo == "esecuzione"'));
      final a = fp('E.base', written), b = fp('E.base', obsidian);
      expect(a.raw, isNot(b.raw));
      expect(a.content, b.content);
      expect(a.own, a.content);
    });

    test('a view the user changed makes the views theirs', () {
      final obsidian = fixture('Esecuzioni-obsidian.base');
      final changed = obsidian.replaceFirst(
        'direction: DESC',
        'direction: ASC',
      );
      expect(changed, isNot(obsidian));
      expect(fp('E.base', changed).own, isNot(fp('E.base', obsidian).own));
    });

    test('a comment the user wrote in a .base makes the views theirs', () {
      final obsidian = fixture('Esecuzioni-obsidian.base');
      final own = fp('E.base', obsidian).own;
      for (final noted in [
        obsidian.replaceFirst('formulas:\n', '# la mia vista\nformulas:\n'),
        obsidian.replaceFirst(
          '    displayName: Progetto\n',
          '    displayName: Progetto # mia\n',
        ),
      ]) {
        expect(noted, isNot(obsidian));
        expect(fp('E.base', noted).bytesOnly, isFalse);
        expect(fp('E.base', noted).own, isNot(own));
      }
    });

    test('.nan and .inf are values like any other', () {
      final a = fp('E.base', 'a: .nan\nb: -.inf\nc: 1e3\n');
      final b = fp('E.base', 'a: .NaN\nb: -.Inf\nc: 1000\n');
      expect(a.bytesOnly, isFalse);
      expect(a.content, b.content);
    });

    test('a .base outside the subset: only the bytes', () {
      expect(fp('E.base', 'views:\n\t- type: table\n').bytesOnly, isTrue);
      expect(fp('E.base', 'a: >\n  b\n').bytesOnly, isTrue);
    });
  });

  test('two fingerprints of one text are the same', () {
    final text = fixture('team-part-written.md');
    expect(fp('a.md', text), fp('a.md', text));
    expect(fp('a.md', text).hashCode, fp('a.md', text).hashCode);
  });
}
