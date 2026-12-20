import 'package:brainiac_plus/features/ai_assistant/vault/vault_text.dart';
import 'package:flutter_test/flutter_test.dart';

// F6 spec §4.6 and §16 commit 2: frontmatter written the way Obsidian's own
// YAML library writes it, so a re-serialisation changes nothing, and body
// text that Obsidian shows as written and never runs.

void main() {
  group('yamlValue: plain where the library leaves it plain', () {
    test('words, paths and dates stay plain', () {
      for (final s in [
        'fallita',
        'errore di comunicazione',
        'lib/main.dart',
        '/home/u/agent_workspace/rete7',
        'brainiac/tono/esterno',
        '2026-10-11T18:12:53',
        '2026-10-13',
        'Flutter',
        'a:b',
        'a#b',
        '100%',
        'modello non raggiungibile',
        'caffè',
        'emoji \u{1F600} 日本',
      ]) {
        expect(yamlValue(s), s, reason: s);
      }
    });

    test('what would read as something else is double-quoted', () {
      final quoted = {
        '[[progetti/rete7.md|rete7]]': r'"[[progetti/rete7.md|rete7]]"',
        '- x': r'"- x"',
        '-': r'"-"',
        '-x': r'"-x"',
        '?x': r'"?x"',
        ':x': r'":x"',
        'a: b': r'"a: b"',
        'a #b': r'"a #b"',
        'a:': r'"a:"',
        'a ': r'"a "',
        ' a': r'" a"',
        '': r'""',
        'true': r'"true"',
        'False': r'"False"',
        'No': r'"No"',
        'yes': r'"yes"',
        'off': r'"off"',
        '~': r'"~"',
        'null': r'"null"',
        '1e3': r'"1e3"',
        '0x1F': r'"0x1F"',
        '0o17': r'"0o17"',
        '42': r'"42"',
        '-1.5': r'"-1.5"',
        '.5': r'".5"',
        '.inf': r'".inf"',
        '.NaN': r'".NaN"',
        '{a}': r'"{a}"',
        '#tag': r'"#tag"',
        '&a': r'"&a"',
        '*a': r'"*a"',
        '!a': r'"!a"',
        '|a': r'"|a"',
        '>a': r'">a"',
        '%a': r'"%a"',
        '@a': r'"@a"',
        '`a': r'"`a"',
        ',a': r'",a"',
        "'a": '"\'a"',
        '---': r'"---"',
        '...x': r'"...x"',
      };
      quoted.forEach((input, want) {
        expect(yamlValue(input), want, reason: input);
      });
    });

    test('escapes inside double quotes, as the library writes them', () {
      expect(yamlValue(r'a\b: c'), r'"a\\b: c"');
      expect(yamlValue('riga\nriga'), r'"riga\nriga"');
      expect(yamlValue('a\tb'), r'"a\tb"');
      expect(yamlValue('a\u0000b'), r'"a\0b"');
      expect(yamlValue('a\u0001b'), r'"a\x01b"');
      expect(yamlValue('a\u001bb'), r'"a\eb"');
      expect(yamlValue('a\rb'), r'"a\rb"');
    });

    test('DEL, C1, line and paragraph separators and BOM are escaped', () {
      expect(yamlValue('a\u007Fb'), r'"a\u007Fb"');
      expect(yamlValue('a\u0085b'), r'"a\u0085b"');
      expect(yamlValue('a\u009Fb'), r'"a\u009Fb"');
      expect(yamlValue('a\u2028b'), r'"a\u2028b"');
      expect(yamlValue('a\u2029b'), r'"a\u2029b"');
      expect(yamlValue('a\uFEFFb'), r'"a\uFEFFb"');
      // An unpaired surrogate too; a well-formed pair is one character.
      expect(yamlValue('a\uD800b'), r'"a\uD800b"');
      expect(yamlValue('a \u{1F600}: b'), '"a \u{1F600}: b"');
    });

    test(
      'a double quote and no single quote: single quotes, as the library does',
      () {
        expect(yamlValue('"citato"'), "'\"citato\"'");
        expect(yamlValue('a "b": c'), "'a \"b\": c'");
        // Both kinds: double quotes, escaped.
        expect(
          yamlValue('"a" e \'b\''),
          r'"\"a\" e '
          "'b'"
          '"',
        );
      },
    );

    test('numbers, booleans and dates', () {
      expect(yamlValue(1091), '1091');
      expect(yamlValue(-3), '-3');
      expect(yamlValue(88.9), '88.9');
      expect(yamlValue(140.0), '140');
      expect(yamlValue(0.1 + 0.2), '0.30000000000000004');
      expect(yamlValue(double.infinity), '.inf');
      expect(yamlValue(double.negativeInfinity), '-.inf');
      expect(yamlValue(double.nan), '.nan');
      expect(yamlValue(true), 'true');
      expect(yamlValue(false), 'false');
      expect(
        yamlValue(DateTime(2026, 10, 11, 18, 12, 53, 214)),
        '2026-10-11T18:12:53',
      );
    });
  });

  group('frontmatter', () {
    test('keys in order, lists as blocks, between two --- lines', () {
      final fm = frontmatter({
        'tipo': 'esecuzione',
        'progetto': '[[progetti/rete7.md|rete7]]',
        'inizio': DateTime(2026, 10, 11, 18, 12, 53),
        'durata_s': 1091,
        'esito': 'fallita',
        'energia_gpu_wh': 88.9,
        'esiste': true,
        'assente': null,
        'tags': ['brainiac/esecuzione', 'brainiac/tono/esterno'],
        'vuota': <String>[],
      });
      expect(
        fm,
        '---\n'
        'tipo: esecuzione\n'
        'progetto: "[[progetti/rete7.md|rete7]]"\n'
        'inizio: 2026-10-11T18:12:53\n'
        'durata_s: 1091\n'
        'esito: fallita\n'
        'energia_gpu_wh: 88.9\n'
        'esiste: true\n'
        'tags:\n'
        '  - brainiac/esecuzione\n'
        '  - brainiac/tono/esterno\n'
        'vuota: []\n'
        '---\n',
      );
    });

    test('a key that is not a plain identifier is refused', () {
      expect(() => frontmatter({'a: b': 1}), throwsArgumentError);
      expect(() => frontmatter({'Tipo': 1}), throwsArgumentError);
      expect(() => frontmatter({'x': Object()}), throwsArgumentError);
    });

    test('isoLocalDateTime and isoDate read the wall clock fields', () {
      expect(
        isoLocalDateTime(DateTime.utc(2026, 1, 2, 3, 4, 5)),
        '2026-01-02T03:04:05',
      );
      expect(isoDate(DateTime(2026, 10, 3, 23, 59)), '2026-10-03');
    });
  });

  group('mdText: shown as written, never run', () {
    test('HTML and Templater cannot survive', () {
      expect(mdText('<%* x %>'), r'&lt;%\* x %&gt;');
      expect(
        mdText('<b>grassetto</b> & co'),
        '&lt;b&gt;grassetto&lt;/b&gt; &amp; co',
      );
      expect(
        mdText('<script>alert(1)</script>'),
        '&lt;script&gt;alert(1)&lt;/script&gt;',
      );
    });

    test('no code span, no Dataview, no braces', () {
      expect(mdText(r'`$= x`'), r'\`\$\= x\`');
      expect(mdText('{{x}}'), r'\{\{x\}\}');
    });

    test('Markdown and Obsidian syntax are escaped', () {
      expect(mdText('#tag'), r'\#tag');
      expect(mdText('[[x]]'), r'\[\[x\]\]');
      expect(mdText('![[x.png]]'), r'!\[\[x.png\]\]');
      expect(mdText('==evidenza=='), r'\=\=evidenza\=\=');
      expect(mdText('%%commento%%'), r'\%\%commento\%\%');
      expect(mdText('100% vero'), '100% vero');
      expect(mdText('*a* _b_ ~~c~~ ^d a|b'), r'\*a\* \_b\_ \~\~c\~\~ \^d a\|b');
      expect(mdText(r'C:\dir'), r'C\:\\dir');
      expect(mdText(r'$x$'), r'\$x\$');
    });

    test('only http and https stay links', () {
      expect(mdText('obsidian://open'), r'obsidian\://open');
      expect(mdText('obsidian://open?vault=x'), r'obsidian\://open?vault\=x');
      expect(mdText('apri file:///etc/passwd'), r'apri file\:///etc/passwd');
      expect(mdText('javascript:alert(1)'), r'javascript\:alert(1)');
      expect(mdText('task:1791735173214'), r'task\:1791735173214');
      expect(mdText('https://example.com/a'), 'https://example.com/a');
      expect(mdText('HTTP://example.com'), 'HTTP://example.com');
      // A colon in prose, or in a time, is left alone.
      expect(
        mdText('Errore: timeout alle 18:12'),
        'Errore: timeout alle 18:12',
      );
      // An e-mail address does not become a mailto link (checked in
      // Obsidian 1.14.4: `a\@b.it` is plain text, `a@b.it` a link).
      expect(mdText('scrivi a a@b.it'), r'scrivi a a\@b.it');
    });

    test('an http(s) URL is left whole, so its link still works', () {
      // Escapes inside an autolink show as backslashes and break the href
      // (checked in Obsidian 1.14.4); `&amp;` is decoded.
      expect(
        mdText('vedi https://example.com/a_b?x=1&y=2#f, poi'),
        'vedi https://example.com/a_b?x=1&amp;y=2#f, poi',
      );
      expect(mdText('http://localhost:3001/d'), 'http://localhost:3001/d');
      expect(mdText('https://medium.com/@nome'), 'https://medium.com/@nome');
      // What could leave the link is not part of it, and is escaped.
      expect(mdText('https://x.com/[[evil]]'), r'https://x.com/\[\[evil\]\]');
      expect(mdText(r'https://x.com/`$= x`'), r'https://x.com/\`\$\= x\`');
      expect(mdText('https://x.com/a%%b%%'), r'https://x.com/a\%\%b\%\%');
      expect(mdText('https://x.com/a|b'), r'https://x.com/a\|b');
      // Another URI inside one is still neutralised.
      expect(
        mdText('https://x.com/?u=obsidian://open'),
        r'https://x.com/?u=obsidian\://open',
      );
      expect(mdText('xhttps://x.com'), r'xhttps\://x.com');
    });

    test('a line cannot start a list, a rule or a heading', () {
      expect(mdText('- elenco'), r'\- elenco');
      expect(mdText('+ più'), r'\+ più');
      expect(mdText('---'), r'\---');
      expect(mdText('1. primo'), r'1\. primo');
      expect(mdText('12) dodici'), r'12\) dodici');
      expect(mdText('*** '), r'\*\*\*');
      expect(mdText('a - b'), 'a - b');
      expect(mdText('2026. Anno'), r'2026\. Anno');
    });

    test('controls go, line breaks become spaces, ends are trimmed', () {
      expect(mdText('a\u0000b'), 'ab');
      expect(mdText('a\u0007b\u007F'), 'ab');
      expect(mdText('uno\ndue\r\ntre\u2028quattro'), 'uno due tre quattro');
      expect(mdText('a\tb'), 'a b');
      expect(mdText('   rientro'), 'rientro');
      expect(mdText('> citazione'), '&gt; citazione');
    });
  });

  group('Italian formatting', () {
    test('numbers: decimal comma, dotted thousands', () {
      expect(itNumber(88.9), '88,9');
      expect(itNumber(140.0), '140');
      expect(itNumber(140.25), '140,3');
      expect(itNumber(846990), '846.990');
      expect(itNumber(1203400), '1.203.400');
      expect(itNumber(999), '999');
      expect(itNumber(-1234.5), '-1.234,5');
      expect(itNumber(0.04), '0');
      expect(itNumber(3.14159, decimals: 2), '3,14');
    });

    test('durations', () {
      expect(itDuration(const Duration(seconds: 1091)), '18 min 11 s');
      expect(itDuration(const Duration(minutes: 18)), '18 min');
      expect(itDuration(const Duration(seconds: 42)), '42 s');
      expect(itDuration(Duration.zero), '0 s');
      expect(
        itDuration(const Duration(hours: 1, minutes: 5, seconds: 9)),
        '1 h 5 min',
      );
      expect(itDuration(const Duration(hours: 2)), '2 h');
      expect(itDuration(const Duration(milliseconds: 1500)), '2 s');
    });

    test('dates with the month in letters, never 11/10', () {
      final d = DateTime(2026, 10, 11, 18, 12);
      expect(itDayMonth(d), '11 ott');
      expect(itDayMonthYear(d), '11 ott 2026');
      expect(itDayMonthTime(d), '11 ott 18:12');
      expect(itTime(DateTime(2026, 1, 1, 7, 5)), '07:05');
      expect(itLongDate(DateTime(2026, 10, 13)), 'martedì 13 ottobre 2026');
      expect(itLongDate(DateTime(2026, 3, 1)), 'domenica 1 marzo 2026');
      expect(
        [for (var m = 1; m <= 12; m++) itDayMonth(DateTime(2026, m, 1))],
        [
          '1 gen', '1 feb', '1 mar', '1 apr', '1 mag', '1 giu', //
          '1 lug', '1 ago', '1 set', '1 ott', '1 nov', '1 dic',
        ],
      );
    });
  });
}
