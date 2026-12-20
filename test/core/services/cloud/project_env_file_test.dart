import 'package:brainiac_plus/core/services/cloud/project_env_file.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  // Un .env vero e disordinato: BOM, CRLF, export, # fra virgolette, un
  // commento in coda a una riga, una riga vuota e un nome doppio.
  const messy =
      '﻿# db\r\nexport DB_URL="postgres://a#b"\r\n\r\n'
      'ANTHROPIC_API_KEY=sk-ant-test-1 # chiave\r\nNAME=\'x y\'\r\nNAME=z\r\n';

  group('lettura', () {
    final env = ProjectEnvFile.parse(messy);

    test('andata e ritorno identica, byte per byte', () {
      expect(env.serialize(), messy);
    });

    test('i valori: virgolette, export, commento in coda', () {
      expect(env.valueOf('DB_URL'), 'postgres://a#b');
      expect(env.valueOf('ANTHROPIC_API_KEY'), 'sk-ant-test-1');
      expect(env.valueOf('MISSING'), isNull);
    });

    test('un nome doppio: vale l\'ultimo, e si sa', () {
      expect(env.valueOf('NAME'), 'z');
      expect(env.duplicateNames, {'NAME'});
      expect(env.entries.map((e) => e.name), [
        'DB_URL',
        'ANTHROPIC_API_KEY',
        'NAME',
        'NAME',
      ]);
      expect(env.entries[2].value, 'x y');
    });

    // Come node dotenv 17 (revisione di cbfefde6): fra virgolette doppie
    // solo \n e \r sono escape; \" e \\ restano come sono scritti.
    test('fra virgolette doppie solo \\n e \\r sono escape', () {
      final e = ProjectEnvFile.parse(r'A="riga\nnuova \"citata\" \\ fine"');
      expect(e.valueOf('A'), 'riga\n${r'nuova \"citata\" \\ fine'}');
      expect(ProjectEnvFile.parse(r'B="a\tb\rc"').valueOf('B'), 'a\\tb\rc');
    });

    test('le virgolette singole sono letterali', () {
      expect(ProjectEnvFile.parse(r"A='x\ny'").valueOf('A'), r'x\ny');
    });

    test('un valore nudo perde gli spazi attorno e finisce al #', () {
      final e = ProjectEnvFile.parse('A=  v1#v2   # nota\nB=\nC= # vuota\n');
      expect(e.valueOf('A'), 'v1');
      expect(e.valueOf('B'), '');
      expect(e.valueOf('C'), '');
    });

    test('una riga che non si legge resta com\'è e non è una variabile', () {
      const text = 'questa non è una variabile\nA="aperta\nB=1\n';
      final e = ProjectEnvFile.parse(text);
      expect(e.serialize(), text);
      expect(e.entries.map((x) => x.name), ['A', 'B']);
      expect(e.unreadLines, ['questa non è una variabile']);
      // Una virgoletta mai chiusa resta nel valore, come per node.
      expect(e.valueOf('A'), '"aperta');
    });

    test('un file vuoto è vuoto', () {
      expect(ProjectEnvFile.parse('').entries, isEmpty);
      expect(ProjectEnvFile.empty.serialize(), '');
    });
  });

  group('scrittura', () {
    final env = ProjectEnvFile.parse(messy);

    test('withValue cambia solo quella riga, CRLF e commento compresi', () {
      final next = env.withValue('ANTHROPIC_API_KEY', 'sk-ant-test-2');
      expect(
        next.serialize(),
        messy.replaceFirst(
          'ANTHROPIC_API_KEY=sk-ant-test-1 # chiave',
          'ANTHROPIC_API_KEY=sk-ant-test-2 # chiave',
        ),
      );
      expect(next.valueOf('ANTHROPIC_API_KEY'), 'sk-ant-test-2');
    });

    test('withValue su un nome doppio cambia l\'ultima occorrenza', () {
      final next = env.withValue('NAME', 'w');
      expect(next.serialize(), messy.replaceFirst('NAME=z', 'NAME=w'));
    });

    test('withValue tiene il prefisso export', () {
      final next = env.withValue('DB_URL', 'sqlite://x');
      expect(next.serialize(), contains('export DB_URL=sqlite://x\r\n'));
    });

    // Security review of 2026-11-23, F6: written bare, the new key would
    // take in the text glued after the old closing quote.
    test('il testo attaccato dopo le virgolette resta fuori dal valore', () {
      for (final old in ['"sk-ant-test-old"', "'sk-ant-test-old'"]) {
        final next = ProjectEnvFile.parse(
          'ANTHROPIC_API_KEY=$old#vecchia\n',
        ).withValue('ANTHROPIC_API_KEY', 'sk-ant-test-new-0001');
        expect(
          next.serialize(),
          'ANTHROPIC_API_KEY="sk-ant-test-new-0001"#vecchia\n',
          reason: old,
        );
        expect(
          ProjectEnvFile.parse(next.serialize()).valueOf('ANTHROPIC_API_KEY'),
          'sk-ant-test-new-0001',
          reason: old,
        );
      }
    });

    test('un nome nuovo va in coda, fra virgolette se serve', () {
      final next = env.withValue('NEW', 'a b');
      expect(next.serialize(), '${messy}NEW="a b"\r\n');
      expect(next.valueOf('NEW'), 'a b');
    });

    test('in coda a un file senza a capo finale si va a capo prima', () {
      final next = ProjectEnvFile.parse('A=1').withValue('B', '2');
      expect(next.serialize(), 'A=1\nB=2\n');
    });

    test('un valore con #, virgolette o = si scrive fra virgolette', () {
      for (final (value, written) in [
        ('a#b', '"a#b"'),
        // node non toglie gli escape \" e \\: chi ha " va fra apici.
        ('dice "sì"', '\'dice "sì"\''),
        ("it's", '"it\'s"'),
        ('a`b', '"a`b"'),
        ('k=v', '"k=v"'),
        ('back\\slash', r'"back\slash"'),
        // \n fra virgolette doppie diventerebbe un a capo.
        (r'C:\temp\new', r"'C:\temp\new'"),
        ('due\nrighe', r'"due\nrighe"'),
        ('nudo', 'nudo'),
      ]) {
        final e = ProjectEnvFile.empty.withValue('X', value);
        expect(e.serialize(), 'X=$written\n', reason: value);
        expect(ProjectEnvFile.parse(e.serialize()).valueOf('X'), value);
      }
    });

    test('without toglie ogni occorrenza del nome', () {
      final next = env.without('NAME');
      expect(next.valueOf('NAME'), isNull);
      expect(next.duplicateNames, isEmpty);
      expect(next.serialize(), isNot(contains('NAME=')));
      expect(next.serialize(), contains('ANTHROPIC_API_KEY=sk-ant-test-1'));
    });

    test('il BOM resta in testa anche se cambia la prima riga', () {
      final e = ProjectEnvFile.parse('﻿A=1\n').withValue('A', '2');
      expect(e.serialize(), '﻿A=2\n');
    });
  });

  group('linesFor', () {
    test('le righe scritte dei nomi scelti, in ordine di file', () {
      final env = ProjectEnvFile.parse(
        '﻿# c\nexport A="x \$y" # n\r\nB=1\nA=\'last\'\nC=3',
      );
      expect(env.linesFor({'C', 'A'}), "A='last'\nC=3\n");
    });

    test('un nome che non c\'è non conta, nessuno dà testo vuoto', () {
      final env = ProjectEnvFile.parse('A=1\n');
      expect(env.linesFor({'Z'}), '');
      expect(env.linesFor({'Z', 'A'}), 'A=1\n');
      expect(ProjectEnvFile.empty.linesFor({'A'}), '');
    });

    test('la riga resta com\'è: export, virgolette e commento', () {
      final env = ProjectEnvFile.parse('export K="a\\nb" # nota\r\n');
      expect(env.linesFor({'K'}), 'export K="a\\nb" # nota\n');
    });
  });
  // Review of 90b28ea0 (vault2-multiline-silent-change, pem-fragments-shown,
  // multiline-edit-blocks-refresh): a quoted value over several lines is
  // one variable, as python-dotenv and node dotenv read it.
  group('un valore fra virgolette su più righe', () {
    const pem =
        'K="-----BEGIN PRIVATE KEY-----\nMIIEvQIBADANBgkqhkiG9w0BAQEFAAS=\n'
        '-----END PRIVATE KEY-----"\n';

    test('è una variabile sola, le righe dentro comprese', () {
      final e = ProjectEnvFile.parse('A=1\n$pem# fine\nB=2\n');
      expect(e.entries.map((x) => x.name), ['A', 'K', 'B']);
      expect(
        e.valueOf('K'),
        '-----BEGIN PRIVATE KEY-----\nMIIEvQIBADANBgkqhkiG9w0BAQEFAAS=\n'
        '-----END PRIVATE KEY-----',
      );
      expect(e.unreadLines, isEmpty);
      expect(e.serialize(), 'A=1\n$pem# fine\nB=2\n');
    });

    test('righe #, vuote e rientrate sono parte del valore', () {
      final e = ProjectEnvFile.parse(
        'P="Sei utile.\n# Regole: rispondi in italiano\n\n  rientro"\n',
      );
      expect(
        e.valueOf('P'),
        'Sei utile.\n# Regole: rispondi in italiano\n\n  rientro',
      );
    });

    test('CRLF, apici singoli, escape e commento dopo la chiusura', () {
      final crlf = ProjectEnvFile.parse('K="a\r\nb\\tc" # nota\r\nB=2\r\n');
      expect(crlf.valueOf('K'), 'a\nb\\tc');
      expect(crlf.valueOf('B'), '2');
      expect(crlf.serialize(), 'K="a\r\nb\\tc" # nota\r\nB=2\r\n');
      expect(ProjectEnvFile.parse("S='x\n\\n y'\n").valueOf('S'), 'x\n\\n y');
    });

    test('aperta fino in fondo al file: la virgoletta resta nel valore', () {
      final e = ProjectEnvFile.parse('A="aperta\nB=1\nC=2\n');
      expect(e.entries.map((x) => x.name), ['A', 'B', 'C']);
      expect(e.valueOf('A'), '"aperta');
      expect(e.unreadLines, isEmpty);
    });

    test('withValue e without la trattano come una variabile', () {
      final e = ProjectEnvFile.parse('A=1\n${pem}B=2\n');
      expect(e.withValue('K', 'nuova').serialize(), 'A=1\nK=nuova\nB=2\n');
      expect(e.without('K').serialize(), 'A=1\nB=2\n');
      expect(e.linesFor(['K']), pem);
    });

    test('writtenOf: il valore com\'è scritto, senza il commento in coda', () {
      final e = ProjectEnvFile.parse(
        "A=1 # nota\nB=\"x\"y\nC='it\\'s'\nD=\"q\" # c\n",
      );
      expect(e.writtenOf('A'), '1');
      expect(e.writtenOf('B'), '"x"y');
      expect(e.writtenOf('C'), "'it\\'s'");
      expect(e.writtenOf('D'), '"q"');
      expect(e.writtenOf('Z'), isNull);
    });
  });

  // Revisione di cbfefde6: le quattro forme che node legge e il parser di
  // prima no. Ognuna è anche nella tabella di dotenv_node_parity_test.dart.
  group('come le legge node dotenv 17', () {
    test('NOME: valore è una variabile, e resta scritta così', () {
      final e = ProjectEnvFile.parse(
        'ANTHROPIC_API_KEY=sk-ant-test-old\nANTHROPIC_API_KEY: sk-ant-test-1\n',
      );
      expect(e.valueOf('ANTHROPIC_API_KEY'), 'sk-ant-test-1');
      expect(
        e.withValue('ANTHROPIC_API_KEY', 'sk-ant-test-2').serialize(),
        'ANTHROPIC_API_KEY=sk-ant-test-old\nANTHROPIC_API_KEY: sk-ant-test-2\n',
      );
    });

    test('righe finite dal solo CR: tre variabili, i CR restano', () {
      const text = 'A=1\rANTHROPIC_API_KEY=sk-ant-test-1\rB=2\r';
      final e = ProjectEnvFile.parse(text);
      expect(e.entries.map((x) => x.name), ['A', 'ANTHROPIC_API_KEY', 'B']);
      expect(e.valueOf('ANTHROPIC_API_KEY'), 'sk-ant-test-1');
      expect(e.serialize(), text);
      expect(
        e.withValue('B', '3').serialize(),
        text.replaceFirst('B=2', 'B=3'),
      );
      expect(
        e.withValue('NEW', 'x').serialize(),
        '${text}NEW=x\r',
        reason: 'la riga nuova va a capo come le altre',
      );
    });

    test('apici inversi e # attaccato: la chiave senza nient\'altro', () {
      expect(
        ProjectEnvFile.parse('K=`sk-ant-test-1`\n').valueOf('K'),
        'sk-ant-test-1',
      );
      expect(
        ProjectEnvFile.parse('K=sk-ant-test-1#personale\n').valueOf('K'),
        'sk-ant-test-1',
      );
    });

    test('il BOM non è della prima variabile', () {
      final e = ProjectEnvFile.parse('\uFEFFA=1\nB=2\n');
      expect(e.linesFor(['A']), 'A=1\n');
      expect(e.without('A').serialize(), '\uFEFFB=2\n');
    });

    test('le righe vuote prima di un nome non sono sue', () {
      final e = ProjectEnvFile.parse('# c\n\n  \nA=1\n');
      expect(e.linesFor(['A']), 'A=1\n');
      expect(e.without('A').serialize(), '# c\n\n  \n');
    });

    test('un valore vuoto prima di un commento: gli spazi restano lì', () {
      expect(
        ProjectEnvFile.parse('A= # vuota\n').withValue('A', 'x').serialize(),
        'A=x # vuota\n',
      );
    });

    test('una riga nuova va a capo con CR, CRLF o LF, mai con U+2028', () {
      expect(
        ProjectEnvFile.parse('A="x"\u2028B=2').withValue('C', '1').serialize(),
        'A="x"\u2028B=2\nC=1\n',
      );
    });

    // Review of e788f740, evr5-fuzz-blank-block-dart-regexp-gives-up: node's
    // LINE run over the whole text gave up after about 14 s on some 25 000
    // blank lines before a comment, and nothing after them was read.
    test(
      '100 000 righe vuote prima di un commento: la chiave dopo, subito',
      () {
        const key = 'ANTHROPIC_API_KEY=sk-ant-test-1';
        final blank = '\n' * 100000;
        for (final (label, text) in [
          ('LF', '# a\n$blank# b\n$key\n'),
          ('CRLF', '# a\r\n${'\r\n' * 100000}# b\r\n$key\r\n'),
          ('spazi e tab', '# a\n${' \t\n' * 100000}# b\n$key\n'),
          ('dopo un =', 'EMPTY=$blank# b\n$key\n'),
          ('dopo un nome', 'NAME$blank# b\n$key\n'),
          ('dopo export', 'export$blank# b\n$key\n'),
          ('dentro un valore', 'A=x${' ' * 100000}y\n$key\n'),
          ('virgolette aperte', 'A="x$blank# b\n$key\n'),
        ]) {
          final clock = Stopwatch()..start();
          final env = ProjectEnvFile.parse(text);
          final next = env.withValue('ANTHROPIC_API_KEY', 'sk-ant-test-2');
          expect(
            env.valueOf('ANTHROPIC_API_KEY'),
            'sk-ant-test-1',
            reason: label,
          );
          expect(
            next.valueOf('ANTHROPIC_API_KEY'),
            'sk-ant-test-2',
            reason: label,
          );
          expect(env.serialize(), text, reason: label);
          expect(clock.elapsedMilliseconds, lessThan(3000), reason: label);
        }
      },
    );

    test(
      'la riga della chiave con la virgoletta aperta resta una variabile',
      () {
        const text = 'ANTHROPIC_API_KEY="sk-ant-test-1\nNAME="Mario"\n';
        final e = ProjectEnvFile.parse(text);
        expect(e.valueOf('ANTHROPIC_API_KEY'), '"sk-ant-test-1');
        expect(e.valueOf('NAME'), 'Mario');
        expect(e.serialize(), text);
      },
    );
  });
}
