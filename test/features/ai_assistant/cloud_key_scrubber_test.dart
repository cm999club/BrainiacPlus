import 'dart:io';

import 'package:brainiac_plus/core/services/cloud/project_env_file.dart';
import 'package:brainiac_plus/features/ai_assistant/services/cloud_key_scrubber.dart';
import 'package:brainiac_plus/features/ai_assistant/vault/vault_privacy.dart'
    show secretPlaceholder;
import 'package:flutter_test/flutter_test.dart';

const _key = 'sk-ant-test-abc123XYZ';

void main() {
  late Directory project;

  setUp(() {
    project = Directory.systemTemp.createTempSync('scrubber');
    File(
      '${project.path}/.env',
    ).writeAsStringSync('ANTHROPIC_API_KEY=$_key\nPORT=3000\n');
  });
  tearDown(() => project.deleteSync(recursive: true));

  test('il segnaposto ha il nome della variabile', () {
    expect(
      hiddenValue('ANTHROPIC_API_KEY'),
      '[valore nascosto: ANTHROPIC_API_KEY]',
    );
  });

  group('scrub', () {
    test('il valore della chiave sparisce ovunque compaia', () {
      final s = CloudKeyScrubber(project.path);
      expect(s.scrub('x $_key y'), 'x [valore nascosto: ANTHROPIC_API_KEY] y');
      expect(
        s.scrub('.env:1: ANTHROPIC_API_KEY=$_key'),
        '.env:1: ANTHROPIC_API_KEY=[valore nascosto: ANTHROPIC_API_KEY]',
      );
    });

    test('le altre variabili restano come sono', () {
      expect(CloudKeyScrubber(project.path).scrub('PORT=3000'), 'PORT=3000');
    });

    test('un valore lungo che non è di una chiave cloud resta visibile', () {
      File('${project.path}/.env').writeAsStringSync(
        'ANTHROPIC_API_KEY=$_key\nDB_URL=postgres://utente@db/progetto\n',
      );
      expect(
        CloudKeyScrubber(project.path).scrub('postgres://utente@db/progetto'),
        'postgres://utente@db/progetto',
      );
    });

    test('dopo una riscrittura del .env vale la chiave nuova', () {
      final s = CloudKeyScrubber(project.path);
      expect(s.scrub(_key), isNot(contains(_key)));
      final env = File('${project.path}/.env')
        ..writeAsStringSync('ANTHROPIC_API_KEY=sk-ant-test-the-new-one\n');
      env.setLastModifiedSync(DateTime.now().add(const Duration(seconds: 2)));
      expect(s.scrub(_key), _key, reason: 'la vecchia non è più una chiave');
      expect(
        s.scrub('sk-ant-test-the-new-one'),
        '[valore nascosto: ANTHROPIC_API_KEY]',
      );
    });

    test('senza .env non cambia nulla', () {
      final empty = Directory.systemTemp.createTempSync('scrubber_empty');
      addTearDown(() => empty.deleteSync(recursive: true));
      expect(
        CloudKeyScrubber(empty.path).scrub('niente $_key'),
        'niente $_key',
      );
    });

    // Review of cbfefde6, evr4-open-quote-on-key-line-destroyed: node reads
    // a key whose quote never closes with the quote, and only that text was
    // hidden; a copy of the bare key elsewhere showed.
    test('la chiave con una virgoletta orfana si nasconde anche nuda', () {
      for (final (env, bare) in [
        (
          'ANTHROPIC_API_KEY="k-open-made-up-1234-value\nNAME="Mario"\n',
          'k-open-made-up-1234-value',
        ),
        (
          "GEMINI_API_KEY='k-open-made-up-5678-value\n",
          'k-open-made-up-5678-value',
        ),
        (
          'OPENAI_API_KEY=k-close-made-up-9012-value"\n',
          'k-close-made-up-9012-value',
        ),
      ]) {
        File('${project.path}/.env').writeAsStringSync(env);
        final s = CloudKeyScrubber(project.path);
        expect(
          s.scrub('curl -H "x-api-key: $bare" https://x.test'),
          isNot(contains(bare)),
          reason: env,
        );
      }
      File('${project.path}/.env').writeAsStringSync(
        'ANTHROPIC_API_KEY="sk-ant-made-up-0123456789abcdefghij\n',
      );
      expect(
        hideCloudKeyValues(
          'la chiave è sk-ant-made-up-0123456789abcdefghij, vero?',
          projectPath: project.path,
        ),
        isNot(contains('0123456789abcdefghij')),
        reason: 'text the person wrote: a key that looks real',
      );
    });

    test('un valore troppo corto non si cerca nel testo', () {
      File('${project.path}/.env').writeAsStringSync('OPENAI_API_KEY=abc\n');
      expect(CloudKeyScrubber(project.path).scrub('abc abc'), 'abc abc');
    });
  });

  group('restoreEnvPlaceholders', () {
    final current = ProjectEnvFile.parse(
      'ANTHROPIC_API_KEY=$_key\nDB_PASSWORD=S3greta!\n',
    );

    test('il segnaposto col nome torna il valore vero, ovunque sia', () {
      expect(
        restoreEnvPlaceholders(
          'ANTHROPIC_API_KEY=[valore nascosto: ANTHROPIC_API_KEY]\nNEW=1\n',
          current,
        ),
        'ANTHROPIC_API_KEY=$_key\nNEW=1\n',
      );
      expect(
        restoreEnvPlaceholders(
          'COPIA=[valore nascosto: ANTHROPIC_API_KEY]\n',
          current,
        ),
        'COPIA=$_key\n',
      );
    });

    test('il segnaposto del vault torna il valore della sua riga', () {
      expect(
        restoreEnvPlaceholders(
          'DB_PASSWORD=$secretPlaceholder\nexport ANTHROPIC_API_KEY="$secretPlaceholder"\n',
          current,
        ),
        'DB_PASSWORD=S3greta!\nexport ANTHROPIC_API_KEY="$_key"\n',
      );
    });

    test('un nome che il file non ha resta col segnaposto', () {
      const text =
          'ALTRA=[valore nascosto: OPENAI_API_KEY]\nX=$secretPlaceholder\n';
      expect(restoreEnvPlaceholders(text, current), text);
    });

    // Review of e788f740, evr5-fuzz-rewrite-overwrites-earlier-duplicate-
    // key: every line of a doubled name showed the same placeholder, and a
    // rewrite put the last line's key on all of them.
    test('due valori di un nome: un numero ciascuno, e ognuno al suo posto', () {
      const text =
          '# personale\nANTHROPIC_API_KEY=k-old-made-up-0000-aaaa\n'
          '# lavoro\nANTHROPIC_API_KEY=k-new-made-up-1111-bbbb\n';
      File('${project.path}/.env').writeAsStringSync(text);
      final shown = CloudKeyScrubber(project.path).scrub(text);
      expect(
        shown,
        '# personale\nANTHROPIC_API_KEY=${hiddenValue('ANTHROPIC_API_KEY', 1)}\n'
        '# lavoro\nANTHROPIC_API_KEY=${hiddenValue('ANTHROPIC_API_KEY', 2)}\n',
      );
      final env = ProjectEnvFile.parse(text);
      expect(
        restoreEnvPlaceholders('${shown}PORT=3000\n', env),
        '${text}PORT=3000\n',
      );
      // The first line dropped: the one left keeps its own key.
      expect(
        restoreEnvPlaceholders(
          'ANTHROPIC_API_KEY=${hiddenValue('ANTHROPIC_API_KEY', 2)}\n',
          env,
        ),
        'ANTHROPIC_API_KEY=k-new-made-up-1111-bbbb\n',
      );
      expect(
        restoreEnvPlaceholders(
          'X=${hiddenValue('ANTHROPIC_API_KEY', 3)}\n',
          env,
        ),
        'X=${hiddenValue('ANTHROPIC_API_KEY', 3)}\n',
        reason: 'no third value',
      );
    });

    test('segnaposti senza numero di un nome doppio: uno per riga', () {
      final env = ProjectEnvFile.parse(
        'GEMINI_API_KEY=k-a-made-up\nGEMINI_API_KEY=k-b-made-up\n',
      );
      final plain = hiddenValue('GEMINI_API_KEY');
      expect(
        restoreEnvPlaceholders(
          'GEMINI_API_KEY=$plain\nGEMINI_API_KEY=$plain\nPORT=1\n',
          env,
        ),
        'GEMINI_API_KEY=k-a-made-up\nGEMINI_API_KEY=k-b-made-up\nPORT=1\n',
      );
      expect(
        restoreEnvPlaceholders('GEMINI_API_KEY=$plain\n', env),
        'GEMINI_API_KEY=k-b-made-up\n',
        reason: 'not one per line: the value node reads',
      );
    });

    test('il valore torna senza gli spazi attorno', () {
      const text = 'ANTHROPIC_API_KEY="  k-spaced-made-up-value  "\n';
      File('${project.path}/.env').writeAsStringSync(text);
      final shown = CloudKeyScrubber(project.path).scrub(text);
      expect(shown, isNot(contains('made-up')));
      expect(restoreEnvPlaceholders(shown, ProjectEnvFile.parse(text)), text);
    });

    test('una chiave fra virgolette su più righe torna com\'era', () {
      const text = 'ANTHROPIC_API_KEY="\nk-multi-made-up-value-0000\n"\n';
      File('${project.path}/.env').writeAsStringSync(text);
      final shown = CloudKeyScrubber(project.path).scrub(text);
      expect(
        shown,
        startsWith('ANTHROPIC_API_KEY="\n'),
        reason: 'the lone quote stays',
      );
      expect(shown, isNot(contains('made-up')));
      expect(restoreEnvPlaceholders(shown, ProjectEnvFile.parse(text)), text);
    });

    // Review of 31e8935a, cks-1: the scrubber numbers a doubled name after
    // the root .env, and the restore read the number against the file being
    // written, so rewriting .env.local dropped or swapped its keys.
    group('un altro .env, col nome doppio nel .env della radice', () {
      const a = 'k-root-first-made-up-0000';
      const b = 'k-root-second-made-up-1111';
      late ProjectEnvFile root;
      setUp(() {
        const text = 'OPENAI_API_KEY=$a\nOPENAI_API_KEY=$b\n';
        File('${project.path}/.env').writeAsStringSync(text);
        root = ProjectEnvFile.parse(text);
      });

      String roundTrip(String local) {
        final shown = CloudKeyScrubber(project.path).scrub(local);
        expect(shown, isNot(contains('made-up')), reason: local);
        return restoreEnvPlaceholders(
          shown,
          ProjectEnvFile.parse(local),
          numberedFrom: root,
        );
      }

      test('il secondo valore della radice, solo nel file: resta', () {
        const local = 'OPENAI_API_KEY=$b\nPORT=1\n';
        expect(roundTrip(local), local);
      });

      test('i due valori in ordine inverso: nessuno scambio', () {
        const local = 'OPENAI_API_KEY=$b\nOPENAI_API_KEY=$a\n';
        expect(roundTrip(local), local);
      });

      test('il primo valore della radice, solo nel file: resta', () {
        const local = 'OPENAI_API_KEY=$a\n';
        expect(roundTrip(local), local);
      });

      test('un valore della radice accanto a uno solo del file', () {
        const local =
            'OPENAI_API_KEY=k-local-own-made-up-2222\nOPENAI_API_KEY=$b\n';
        expect(roundTrip(local), local);
      });

      test('un numero della radice che il file non ha resta segnaposto', () {
        final text = 'OPENAI_API_KEY=${hiddenValue('OPENAI_API_KEY', 1)}\n';
        expect(
          restoreEnvPlaceholders(
            text,
            ProjectEnvFile.parse('OPENAI_API_KEY=$b\n'),
            numberedFrom: root,
          ),
          text,
          reason: 'the root key never travels into another file',
        );
      });
    });

    test('una chiave non si copia da un altro .env', () {
      // Review: a placeholder copied from the root .env into another file
      // (.env.production, often committed) must stay a placeholder.
      expect(
        restoreEnvPlaceholders(
          'KEY=[valore nascosto: ANTHROPIC_API_KEY]\n',
          ProjectEnvFile.empty,
        ),
        'KEY=[valore nascosto: ANTHROPIC_API_KEY]\n',
      );
    });
  });

  group('le righe NOME=valore dei quattro nomi', () {
    test('si nascondono, con export e virgolette, e il CRLF resta', () {
      expect(
        hideKeyAssignments(
          'export OPENAI_API_KEY="sk-test-1"\r\nOPENROUTER_API_KEY=x\n',
        ),
        'export OPENAI_API_KEY=[valore nascosto: OPENAI_API_KEY]\r\n'
        'OPENROUTER_API_KEY=[valore nascosto: OPENROUTER_API_KEY]\n',
      );
    });

    // Review of e788f740, evr5-fuzz-grep-lines-skip-key-assignment-rule: the
    // rule was anchored at the line start, so the grep tool's «path:N: line»
    // showed a key of .env.local or apps/web/.env in clear.
    test('anche dopo il prefisso di grep, e dopo export', () {
      for (final (line, name) in [
        (
          './.env.local:1: ANTHROPIC_API_KEY=k-local-made-up',
          'ANTHROPIC_API_KEY',
        ),
        (
          'apps/web/.env:3: export OPENAI_API_KEY="k-web-made-up"',
          'OPENAI_API_KEY',
        ),
        (
          'apps/web/.env:3:export OPENAI_API_KEY=k-web-made-up',
          'OPENAI_API_KEY',
        ),
        ('.env.local:GEMINI_API_KEY=k-gemini-made-up', 'GEMINI_API_KEY'),
        ('12:OPENROUTER_API_KEY=k-router-made-up', 'OPENROUTER_API_KEY'),
        ('./.env-4-ANTHROPIC_API_KEY=k-context-made-up', 'ANTHROPIC_API_KEY'),
        (
          'C:\\progetto\\.env:2:  ANTHROPIC_API_KEY = k-spaced-made-up',
          'ANTHROPIC_API_KEY',
        ),
      ]) {
        final hidden = hideKeyAssignments('$line\n');
        expect(hidden, isNot(contains('made-up')), reason: line);
        expect(hidden, contains(hiddenValue(name)), reason: line);
      }
    });

    // Review of cbfefde6, evr4-colon-separator-key-shown: node also reads
    // NAME: value, and without a project only this rule hides it.
    test('NOME: valore, come lo legge node', () {
      for (final (line, name) in [
        ('ANTHROPIC_API_KEY: k-colon-made-up', 'ANTHROPIC_API_KEY'),
        ('export OPENAI_API_KEY: "k-colon-made-up"', 'OPENAI_API_KEY'),
        ('./.env:2: GEMINI_API_KEY:\tk-colon-made-up', 'GEMINI_API_KEY'),
        ('  OPENROUTER_API_KEY:   k-colon-made-up', 'OPENROUTER_API_KEY'),
      ]) {
        expect(
          hideCloudKeys('$line\n'),
          isNot(contains('made-up')),
          reason: line,
        );
        expect(hideKeyAssignments('$line\n'), contains(hiddenValue(name)));
      }
      // node reads no variable here, and a reference stays.
      for (final line in [
        'ANTHROPIC_API_KEY:k-glued-made-up',
        'ANTHROPIC_API_KEY : k-spaced-made-up',
        'OPENAI_API_KEY: \${OPENAI_API_KEY}',
      ]) {
        expect(hideKeyAssignments('$line\n'), '$line\n', reason: line);
      }
    });

    // Review of 31e8935a, cks-5: after a `:` that is not grep's, an
    // unquoted value with a space in it is prose; grep's lines and the
    // lines of a .env are hidden as before.
    test('dopo un «:» qualunque, una frase resta; una chiave no', () {
      for (final line in [
        'Passo 2: OPENAI_API_KEY = la chiave del progetto',
        'Variabili richieste: OPENAI_API_KEY=... e PORT',
        'KeyError: OPENAI_API_KEY=None nel log',
      ]) {
        expect(hideKeyAssignments('$line\n'), '$line\n', reason: line);
      }
      for (final line in [
        './.env.local:3: OPENAI_API_KEY=k-made-up-value # la vecchia',
        'apps/.env:2: OPENAI_API_KEY="k made up"',
        'OPENAI_API_KEY=k made up value',
      ]) {
        expect(
          hideKeyAssignments('$line\n'),
          isNot(contains('made')),
          reason: line,
        );
      }
    });

    test('un nome dentro un altro testo resta', () {
      const text =
          'config.ANTHROPIC_API_KEY = k-attr-made-up\n'
          'MY_OPENAI_API_KEY_HINT=uno\n'
          'see the ANTHROPIC_API_KEY=docs line\n'
          'ANTHROPIC_API_KEY_OLD=k-other-made-up\n';
      expect(hideKeyAssignments(text), text);
    });

    test('un riferimento, un valore vuoto e un altro nome restano', () {
      const text =
          'OPENAI_API_KEY=\$OPENAI_API_KEY\n'
          'GEMINI_API_KEY="\${GEMINI_API_KEY}"\n'
          'ANTHROPIC_API_KEY=\n'
          'MY_OPENAI_API_KEY_HINT=uno\n';
      expect(hideKeyAssignments(text), text);
    });
  });
}
