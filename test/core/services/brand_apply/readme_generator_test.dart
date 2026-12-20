import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/services/brand_apply/brand_generator.dart';
import 'package:brainiac_plus/core/services/brand_apply/project_file_writer.dart';
import 'package:brainiac_plus/core/services/brand_apply/project_probe.dart';
import 'package:brainiac_plus/core/services/brand_apply/readme_generator.dart';
import 'package:brainiac_plus/features/ai_assistant/services/project_identity_service.dart';
import 'package:flutter_test/flutter_test.dart';

import 'brand_test_support.dart';

const _start = '<!-- brainiac:brand start -->';
const _end = '<!-- brainiac:brand end -->';

Future<KitProposal> planReadme(
  ProjectIdentity identity, [
  Map<String, String> files = const {},
]) => const ReadmeGenerator().plan(
  GeneratorInputs(identity: identity, logo: null, probe: InMemoryProbe(files)),
);

int count(String text, String needle) => needle.allMatches(text).length;

void main() {
  const generator = ReadmeGenerator();

  test('it is the readme generator, for every project', () {
    expect(generator.id, 'readme');
    expect(generator.applies(InMemoryProbe({}), null, null), isTrue);
    expect(generator.consumes, identityFieldsByGenerator['readme']);
  });

  group('no README', () {
    test('a new README.md holds just the marker region', () async {
      final proposal = await planReadme(palestra());
      expect(proposal.changes, hasLength(1));
      final change = proposal.changes.single;
      expect(change.path, 'README.md');
      expect(change.previous, isNull);
      expect(change.isBinary, isFalse);
      final text = change.text!;
      expect(text.startsWith('$_start\n'), isTrue);
      expect(text.trimRight().endsWith(_end), isTrue);
      expect(count(text, _start), 1);
      expect(count(text, _end), 1);
    });

    test('logo at 96 px, the name, the tagline and the six roles', () async {
      final text = (await planReadme(palestra())).changes.single.text!;
      expect(
        text,
        contains('<img src=".brainiac/identity/logo.png" width="96">'),
      );
      expect(text, contains('\n# Palestra Pro\n'));
      expect(text, contains('\nIscritti, abbonamenti, tornello\n'));
      for (final row in [
        '| primary | `#6366F1` |',
        '| secondary | `#7C3AED` |',
        '| accent | `#FB923C` |',
        '| background | `#FFFFFF` light · `#1E1B4B` dark |',
        '| surface | `#F4F4F5` light · `#2A2550` dark |',
        '| text | `#111827` light · `#F4F4F5` dark |',
      ]) {
        expect(text, contains(row));
      }
      // Logo, then name, then tagline, then the table.
      expect(text.indexOf('<img'), lessThan(text.indexOf('# Palestra Pro')));
      expect(
        text.indexOf('# Palestra Pro'),
        lessThan(text.indexOf('Iscritti')),
      );
      expect(text.indexOf('Iscritti'), lessThan(text.indexOf('| primary')));
    });

    test('no PNG, no image; the SVG is never inlined or referenced', () async {
      final svgOnly = palestra().copyWith(
        logo: const IdentityLogo(svg: 'identity/logo.svg'),
      );
      final text = (await planReadme(svgOnly)).changes.single.text!;
      expect(text, isNot(contains('<img')));
      expect(text, isNot(contains('<svg')));
      expect(text, isNot(contains('logo.svg')));
      final none = (await planReadme(
        palestra().copyWith(logo: null),
      )).changes.single.text!;
      expect(none, isNot(contains('<img')));
      expect(none, contains('# Palestra Pro'));
    });

    test('with a PNG and an SVG the README points at the PNG only', () async {
      final text = (await planReadme(palestra())).changes.single.text!;
      expect(text, isNot(contains('logo.svg')));
      expect(text, isNot(contains('<svg')));
    });

    test(
      'an empty tagline leaves no tagline line; unset colours no row',
      () async {
        final identity = palestra().copyWith(
          tagline: '',
          secondary: null,
          accent: null,
        );
        final text = (await planReadme(identity)).changes.single.text!;
        expect(text, contains('# Palestra Pro\n\n| Role | Value |'));
        expect(text, isNot(contains('secondary')));
        expect(text, isNot(contains('accent')));
        expect(text, contains('| primary |'));
      },
    );
  });

  group('existing README', () {
    const before = '# Old title\n\nSome words the user wrote.\n';
    const after = '\n## Install\n\nrun it — è così\n';

    test('a region is replaced and nothing outside it moves', () async {
      final original =
          '$before$_start\n<img src="old.png">\n# Old name\n$_end$after';
      final proposal = await planReadme(palestra(), {'README.md': original});
      final change = proposal.changes.single;
      expect(change.path, 'README.md');
      expect(change.previous, original);
      final text = change.text!;
      expect(text.startsWith(before), isTrue);
      expect(text.endsWith(after), isTrue);
      expect(text, isNot(contains('old.png')));
      expect(text, isNot(contains('Old name')));
      expect(text, contains('# Palestra Pro'));
      expect(count(text, _start), 1);
      expect(count(text, _end), 1);
    });

    test('a region in the middle of the README stays in the middle', () async {
      final original = 'top\n\n$_start\nstale\n$_end\n\nbottom\n';
      final text = (await planReadme(palestra(), {
        'README.md': original,
      })).changes.single.text!;
      expect(text.startsWith('top\n\n$_start\n'), isTrue);
      expect(text.endsWith('$_end\n\nbottom\n'), isTrue);
    });

    test(
      'without a region it is prepended and the rest is untouched',
      () async {
        const original = '# My App\n\nHello.\n';
        final change = (await planReadme(palestra(), {
          'README.md': original,
        })).changes.single;
        final text = change.text!;
        expect(change.previous, original);
        expect(text.startsWith('$_start\n'), isTrue);
        expect(text.endsWith(original), isTrue);
        expect(text, contains('$_end\n\n# My App'));
      },
    );

    test('applying twice changes nothing: the same text comes back as an '
        '«identico» change', () async {
      final first = (await planReadme(palestra(), {
        'README.md': '# My App\n',
      })).changes.single.text!;
      final again = (await planReadme(palestra(), {
        'README.md': first,
      })).changes.single;
      expect(again.text, first);
      expect(again.previous, first);
      final fresh = (await planReadme(palestra())).changes.single.text!;
      final freshAgain = (await planReadme(palestra(), {
        'README.md': fresh,
      })).changes.single;
      expect(freshAgain.previous, freshAgain.text);
    });

    test('a README that uses CRLF gets a CRLF region', () async {
      const original = '# My App\r\n\r\nHello.\r\n';
      final text = (await planReadme(palestra(), {
        'README.md': original,
      })).changes.single.text!;
      expect(text.endsWith(original), isTrue);
      expect(RegExp(r'(?<!\r)\n').hasMatch(text), isFalse);
    });

    test('the file keeps the case the user gave it', () async {
      final proposal = await planReadme(palestra(), {'readme.md': '# x\n'});
      expect(proposal.changes.single.path, 'readme.md');
      final both = await planReadme(palestra(), {
        'readme.md': '# x\n',
        'README.md': '# y\n',
      });
      expect(both.changes.single.path, 'README.md');
    });

    test(
      'a README that is not Markdown is left alone, a new one is made',
      () async {
        final proposal = await planReadme(palestra(), {
          'README.rst': 'Title\n=====\n',
        });
        expect(proposal.changes.single.path, 'README.md');
        expect(proposal.changes.single.previous, isNull);
        expect(proposal.notes.join(' '), contains('README.rst'));
      },
    );

    test('markers that do not pair up are never guessed at', () async {
      for (final broken in [
        '# x\n$_start\nno end\n',
        '# x\n$_end\nno start\n',
        '$_end\n$_start\n',
        '$_start\na\n$_end\n$_start\nb\n$_end\n',
        '$_start\n$_start\n$_end\n',
      ]) {
        final proposal = await planReadme(palestra(), {'README.md': broken});
        expect(proposal.changes, isEmpty, reason: broken);
        expect(proposal.notes.join(' '), contains('README.md'), reason: broken);
      }
    });

    test('a README that cannot be read as text is not touched', () async {
      final probe = _UnreadableProbe('README.md');
      final proposal = await const ReadmeGenerator().plan(
        GeneratorInputs(identity: palestra(), logo: null, probe: probe),
      );
      expect(proposal.changes, isEmpty);
      expect(proposal.notes.join(' '), contains('README.md'));
    });
  });

  group('user text cannot break out of the region', () {
    test(
      'markup in the name and the tagline is escaped, newlines collapsed',
      () async {
        final identity = palestra().copyWith(
          name: 'Evil <script>alert(1)</script>\n$_end\n# fake',
          tagline: '<img src=x onerror=1>\n$_start',
        );
        final text = (await planReadme(identity)).changes.single.text!;
        expect(count(text, _start), 1);
        expect(count(text, _end), 1);
        // The only tags left are the Kit's own: both markers and the logo.
        expect(RegExp(r'(?<!\\)<').allMatches(text), hasLength(3));
        expect(text.split('\n').where((l) => l.startsWith('# ')), hasLength(1));
        // And the next apply still finds exactly its own region, unchanged.
        final again = (await planReadme(identity, {
          'README.md': text,
        })).changes.single;
        expect(again.previous, text);
        expect(again.text, text);
      },
    );

    test('a tagline that starts like a block — a list, a rule, a fence — is '
        'escaped so it stays one line of text', () async {
      // As written → as it must be in the README (the backslash goes before
      // the punctuation: a backslash before a digit would show).
      const cases = {
        '- compra ora': r'\- compra ora',
        '+ più veloce': r'\+ più veloce',
        '= uguale': r'\= uguale',
        '---': r'\---',
        '1. primo': r'1\. primo',
        '42) la risposta': r'42\) la risposta',
        '~~~': r'\~\~\~',
        'non ~~barrato~~': r'non \~\~barrato\~\~',
        'a - b, 1. c': 'a - b, 1. c',
        'v1.2 stabile': 'v1.2 stabile',
      };
      for (final entry in cases.entries) {
        final text = (await planReadme(
          palestra().copyWith(tagline: entry.key),
        )).changes.single.text!;
        final lines = text.split('\n');
        final heading = lines.indexWhere((l) => l.startsWith('# '));
        expect(lines[heading + 2], entry.value, reason: entry.key);
      }
    });

    test('the name too, under its heading mark', () async {
      final text = (await planReadme(
        palestra().copyWith(name: '1. Palestra ~ Pro'),
      )).changes.single.text!;
      expect(text, contains('\n# 1\\. Palestra \\~ Pro\n'));
    });
  });

  group('YAML front-matter', () {
    const front = '---\ntitle: My App\nlayout: default\n---\n';
    const body = '# My App\n\nHello.\n';

    Future<String> planned(String original) async => (await planReadme(
      palestra(),
      {'README.md': original},
    )).changes.single.text!;

    test('the region goes right after it: the front-matter stays the first '
        'thing in the file', () async {
      final text = await planned('$front$body');
      expect(text.startsWith('$front$_start\n'), isTrue, reason: text);
      expect(text.endsWith('$_end\n\n$body'), isTrue, reason: text);
      expect(count(text, _start), 1);
    });

    test('closed by «...», empty, or with nothing after it', () async {
      final dots = await planned('---\ntitle: x\n...\nbody\n');
      expect(dots.startsWith('---\ntitle: x\n...\n$_start\n'), isTrue);
      expect(dots.endsWith('$_end\n\nbody\n'), isTrue);

      final empty = await planned('---\n---\nbody\n');
      expect(empty.startsWith('---\n---\n$_start\n'), isTrue);

      // The closing line is the last one, with no line break after it.
      final whole = await planned('---\ntitle: x\n---');
      expect(whole.startsWith('---\ntitle: x\n---\n$_start\n'), isTrue);
      expect(whole.endsWith('$_end\n\n'), isTrue);
    });

    test('with CRLF and a byte order mark', () async {
      final text = await planned('$utf8Bom---\r\ntitle: x\r\n---\r\nbody\r\n');
      expect(
        text.startsWith('$utf8Bom---\r\ntitle: x\r\n---\r\n$_start\r\n'),
        isTrue,
      );
      expect(text.endsWith('$_end\r\n\r\nbody\r\n'), isTrue);
      expect(RegExp(r'(?<!\r)\n').hasMatch(text), isFalse);
    });

    test('a README that only opens like one is not front-matter: the region '
        'goes on top, as before', () async {
      for (final original in [
        '---\n# A rule above, never closed\n',
        '----\ntitle: x\n----\nbody\n',
        '--- title\nx\n---\n',
        '\n---\ntitle: x\n---\n',
      ]) {
        final text = await planned(original);
        expect(text.startsWith('$_start\n'), isTrue, reason: original);
        expect(text.endsWith(original), isTrue, reason: original);
      }
    });

    // Markdown between two `---` rules: closed like front-matter, but its
    // body is not YAML (a blank first line, a heading, text, a bare list).
    const fencedMarkdown = [
      '---\n\n## Install\n\nRun it.\n\n---\n\n## Use\n',
      '---\n\ntitle: x\n---\n',
      '---\n## Install\nRun it.\n---\nbody\n',
      '---\nSome intro text.\n---\nbody\n',
      '---\n# Only a heading\n---\nbody\n',
      '---\n- Fast\n- Local\n---\nbody\n',
      '---\n  indented: first\n---\nbody\n',
      '---\nSee also: this\n---\nbody\n',
    ];

    test('Markdown fenced by `---` rules is not front-matter: the region '
        'goes on top', () async {
      for (final original in fencedMarkdown) {
        final text = await planned(original);
        expect(text.startsWith('$_start\n'), isTrue, reason: original);
        expect(text.endsWith('$_end\n\n$original'), isTrue, reason: original);
      }
    });

    test('a README the Kit made, with sections between `---` rules added '
        'under the region, keeps the region where it is', () async {
      for (final tail in fencedMarkdown) {
        for (final gap in ['\n', '\n\n']) {
          final original = '$_start\nstale\n$_end$gap$tail';
          final text = await planned(original);
          expect(text.startsWith('$_start\n'), isTrue, reason: original);
          expect(text.endsWith('$_end$gap$tail'), isTrue, reason: original);
          expect(text, isNot(contains('stale')));
          expect(count(text, _start), 1);
        }
      }
    });

    test('YAML with comments, lists, nested maps and block scalars is still '
        'front-matter, also below an older region', () async {
      const yaml =
          '---\n'
          '# Site settings\n'
          'title: My App\n'
          'nav_order: 2\n'
          'last-modified: 2026-10-25\n'
          '"quoted key": yes\n'
          'località: Milano\n'
          'tags:\n'
          '- flutter\n'
          '- kit\n'
          'nav:\n'
          '  - title: Home\n'
          '    url: /\n'
          'description: |\n'
          '  Line one\n'
          '\n'
          '  Line two\n'
          'empty:\n'
          '---\n';
      final text = await planned('$yaml$body');
      expect(text.startsWith('$yaml$_start\n'), isTrue, reason: text);
      expect(text.endsWith('$_end\n\n$body'), isTrue, reason: text);

      final moved = await planned('$_start\nstale\n$_end\n\n$yaml$body');
      expect(moved, text);
    });

    test('a region already after it is replaced where it is', () async {
      final text = await planned('$front$_start\nstale\n$_end\n\n$body');
      expect(text.startsWith('$front$_start\n'), isTrue);
      expect(text.endsWith('$_end\n\n$body'), isTrue);
      expect(text, isNot(contains('stale')));
    });

    test('a region an older Kit put above it moves to just after it, as a '
        'first apply would put it', () async {
      final text = await planned('$_start\nstale\n$_end\n\n$front$body');
      expect(text.startsWith('$front$_start\n'), isTrue, reason: text);
      expect(text, await planned('$front$body'));
      expect(text, isNot(contains('stale')));
      final bom = await planned('$utf8Bom$_start\nstale\n$_end\n\n$front$body');
      expect(bom, '$utf8Bom${await planned('$front$body')}');
    });

    test('applying twice changes nothing', () async {
      final first = await planned('$front$body');
      final again = (await planReadme(palestra(), {
        'README.md': first,
      })).changes.single;
      expect(again.text, first);
      expect(again.previous, first);
    });
  });

  group('byte order mark', () {
    test('prepending keeps the mark first (in memory)', () async {
      final original = '$utf8Bom# My App\r\n\r\nHello.\r\n';
      final text = (await planReadme(palestra(), {
        'README.md': original,
      })).changes.single.text!;
      expect(text.startsWith('$utf8Bom$_start\r\n'), isTrue);
      expect(text.endsWith('# My App\r\n\r\nHello.\r\n'), isTrue);
      expect(text.indexOf(utf8Bom), 0);
      expect(text.indexOf(utf8Bom, 1), -1);
    });

    test('replacing leaves the mark where it was', () async {
      final original = '${utf8Bom}top\n$_start\nold\n$_end\nbottom\n';
      final text = (await planReadme(palestra(), {
        'README.md': original,
      })).changes.single.text!;
      expect(text.startsWith('${utf8Bom}top\n$_start\n'), isTrue);
      expect(text.endsWith('$_end\nbottom\n'), isTrue);
    });
  });

  group('on a real folder', () {
    Future<List<int>> applyTo(Directory root) async {
      final plan = await const ReadmeGenerator().plan(
        GeneratorInputs(
          identity: palestra(),
          logo: null,
          probe: FileProbe(root.path),
        ),
      );
      final outcome = await ProjectFileWriter(root.path).apply(plan.changes);
      expect(outcome.failed, isEmpty, reason: outcome.messages.join('; '));
      return File('${root.path}/README.md').readAsBytesSync();
    }

    List<int> region(List<int> bytes) {
      final text = utf8.decode(bytes, allowMalformed: true);
      final start = text.indexOf(_start);
      final end = text.indexOf(_end) + _end.length;
      return utf8.encode(text.substring(start, end));
    }

    /// [bytes] without the first occurrence of [cut].
    List<int> without(List<int> bytes, List<int> cut) {
      for (var i = 0; i + cut.length <= bytes.length; i++) {
        var same = true;
        for (var j = 0; j < cut.length; j++) {
          if (bytes[i + j] != cut[j]) {
            same = false;
            break;
          }
        }
        if (same) return [...bytes.take(i), ...bytes.skip(i + cut.length)];
      }
      return bytes;
    }

    test(
      'a README with a BOM and CRLF: the BOM stays first, the rest is as it was',
      () async {
        final root = tempDir('readme');
        final original = withBom('# My App\r\n\r\nHello — è così.\r\n');
        File('${root.path}/README.md').writeAsBytesSync(original);
        final after = await applyTo(root);
        expect(after.take(3), [0xEF, 0xBB, 0xBF]);
        expect(after.skip(3).take(4), utf8.encode('<!--'));
        // Cut the region and the blank line after it: what is left is the file.
        final cut = [...region(after), 13, 10, 13, 10];
        expect(without(after, cut), original);
      },
    );

    test(
      'a README with a BOM and a region: replaced, the bytes around it identical',
      () async {
        final root = tempDir('readme');
        final before = withBom('top\r\n\r\n');
        final after = utf8.encode('\r\n\r\nbottom — è\r\n');
        File('${root.path}/README.md').writeAsBytesSync([
          ...before,
          ...utf8.encode('$_start\r\nstale\r\n$_end'),
          ...after,
        ]);
        final written = await applyTo(root);
        expect(written.take(before.length), before);
        expect(written.skip(written.length - after.length), after);
        expect(utf8.decode(region(written)), contains('# Palestra Pro'));
      },
    );

    test('a README without a BOM gets none', () async {
      final root = tempDir('readme');
      File('${root.path}/README.md').writeAsStringSync('# My App\n');
      final after = await applyTo(root);
      expect(after.take(4), utf8.encode('<!--'));
      expect(after.skip(after.length - 9), utf8.encode('# My App\n'));
    });

    test(
      'a README that is a symbolic link is not touched, and a note says so',
      () async {
        final outside = tempDir('outside');
        final target = File('${outside.path}/README.md')
          ..writeAsStringSync('mine');
        final root = tempDir('readme');
        Link('${root.path}/README.md').createSync(target.path);
        final plan = await const ReadmeGenerator().plan(
          GeneratorInputs(
            identity: palestra(),
            logo: null,
            probe: FileProbe(root.path),
          ),
        );
        expect(plan.changes, isEmpty);
        expect(
          plan.notes.single,
          'README.md è un collegamento simbolico: non toccato.',
        );
        expect(target.readAsStringSync(), 'mine');
      },
    );

    test(
      'a README edited between the plan and the apply is not overwritten',
      () async {
        final root = tempDir('readme');
        File('${root.path}/README.md').writeAsStringSync('# My App\n');
        final plan = await const ReadmeGenerator().plan(
          GeneratorInputs(
            identity: palestra(),
            logo: null,
            probe: FileProbe(root.path),
          ),
        );
        File(
          '${root.path}/README.md',
        ).writeAsStringSync('# My App\n\nwritten meanwhile\n');
        final outcome = await ProjectFileWriter(root.path).apply(plan.changes);
        expect(outcome.failed, ['README.md']);
        expect(
          File('${root.path}/README.md').readAsStringSync(),
          '# My App\n\nwritten meanwhile\n',
        );
      },
    );
  });

  test('a link in memory: no change, a note', () async {
    final proposal = await const ReadmeGenerator().plan(
      GeneratorInputs(
        identity: palestra(),
        logo: null,
        probe: LinkProbe({'README.md': '# x\n'}, {'README.md'}),
      ),
    );
    expect(proposal.changes, isEmpty);
    expect(proposal.notes.single, contains('collegamento simbolico'));
  });

  test('only the consumed fields change the README', () async {
    final base = (await planReadme(palestra())).changes.single.text;
    final same = [
      palestra().copyWith(schemes: ColorSchemes.light),
      palestra().copyWith(fonts: const IdentityFonts(display: 'Other')),
      palestra().copyWith(applied: {'readme': 'deadbeef'}),
    ];
    for (final identity in same) {
      expect((await planReadme(identity)).changes.single.text, base);
    }
    final differs = [
      palestra().copyWith(name: 'Other'),
      palestra().copyWith(tagline: 'Other'),
      palestra().copyWith(primary: hex('#112233')),
      palestra().copyWith(logo: null),
    ];
    for (final identity in differs) {
      expect((await planReadme(identity)).changes.single.text, isNot(base));
    }
  });
}

/// A probe whose README exists but cannot be read as text.
class _UnreadableProbe extends InMemoryProbe {
  final String unreadable;
  _UnreadableProbe(this.unreadable) : super({unreadable: ''});

  @override
  String? read(String rel) => rel == unreadable ? null : super.read(rel);
}
