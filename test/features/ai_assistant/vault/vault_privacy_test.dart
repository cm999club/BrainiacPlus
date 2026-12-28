import 'dart:math';

import 'package:brainiac_plus/features/ai_assistant/vault/vault_privacy.dart';
import 'package:flutter_test/flutter_test.dart';

// F6 spec §11 and §16 commit 3: nothing that looks like a secret reaches a
// note, even behind an opt-in; a command shows only its program unless the
// «Comandi» opt-in is on, and then only its first line. Every value below
// is invented: the shapes are real, the secrets are not.

const ph = secretPlaceholder;

/// [n] characters of [alphabet], deterministic.
String _fill(String alphabet, int n, [int seed = 7]) {
  final r = Random(seed);
  return List.generate(n, (_) => alphabet[r.nextInt(alphabet.length)]).join();
}

const _b62 = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789';

void main() {
  group('scrubSecrets hides every shape of §11', () {
    final hidden = <String, String>{
      // A keyword, `=` or `:`, and a value.
      'api_key=abc123': ph,
      'API-KEY: abc': ph,
      'apikey=xyz': ph,
      'token: abc': ph,
      'access_token=abc': ph,
      'GITHUB_TOKEN=abc': ph,
      'password=hunter2': ph,
      'password = hunter2': ph,
      'passwd: x1': ph,
      'secret=s': ph,
      'private_key: k': ph,
      'private-key=k': ph,
      'x-api-key: abc': ph,
      'spring.datasource.password=x': ph,
      '{"client_secret": "s3 cr3t"}': '{$ph}',
      "{'token': 'a b'}": '{$ph}',
      'Authorization: Bearer abc.def-ghi': ph,
      'authorization: Basic dXNlcjpwYXNz': ph,
      'Bearer abcdefgh12345678': ph,
      'curl -H "Authorization: Bearer abc" x': 'curl -H "$ph" x',
      // A name in capitals with URL, DSN, KEY, TOKEN, SECRET or PASS.
      'DATABASE_URL=postgres://app:pw@localhost:5432/app': ph,
      'SENTRY_DSN=https://abc@o1.ingest.sentry.io/1': ph,
      'STRIPE_SECRET=x': ph,
      'MY_PASS=x': ph,
      'OPENAI_API_KEY="sk-abc def"': ph,
      'export REDIS_URL=redis://h:6379': 'export $ph',
      // Credentials in a URL.
      'postgres://app:pw@host/db': ph,
      'vedi https://user:p%40ss@example.com/x, poi': 'vedi $ph poi',
      'redis://:secret@localhost:6379': ph,
      'mysql://root:@db': ph,
      // Known forms.
      'sk-${_fill(_b62, 24)}': ph,
      'sk-proj-${_fill(_b62, 30)}': ph,
      'sk-ant-api03-${_fill(_b62, 40)}': ph,
      'ghp_${_fill(_b62, 36)}': ph,
      'gho_${_fill(_b62, 36)}': ph,
      'ghs_${_fill(_b62, 36)}': ph,
      'github_pat_${_fill(_b62, 30)}': ph,
      'sbp_${_fill('0123456789abcdef', 40)}': ph,
      'sb_secret_${_fill(_b62, 31)}': ph,
      'EAAB${_fill(_b62, 180)}': ph,
      'IGAA${_fill(_b62, 140)}': ph,
      'IGQV${_fill(_b62, 140)}': ph,
      'xoxb-123456789012-abcdefghij': ph,
      'xoxp-123456789012-abcdefghij': ph,
      'xoxa-123456789012-abcdefghij': ph,
      'AKIAIOSFODNN7EXAMPLE': ph,
      // An age secret key of the .env vault (invented, bech32 body).
      'AGE-SECRET-KEY-1${'qpzry9x8gf2tvdw0s3jn54khce6mua7l' * 2}qpzry9x8gf2tvdw0s3jn54khce':
          ph,
      'AGE-SECRET-KEY-1${'qpzry9x8gf2tvdw0s3jn54khce6mua7l' * 2}qpzry9x8gf2tvdw0s3jn54khce'
              .toLowerCase():
          ph,
      'AIza${_fill(_b62, 35)}': ph,
      'eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxMjM0NTY3ODkwIn0.'
              'dozjgNryP4J3jVmNHl0w5N_XgL0n3I9PlFUP0THsR8U':
          ph,
      '-----BEGIN RSA PRIVATE KEY-----\nMIIEpAIBAAKCAQEA\n'
              '-----END RSA PRIVATE KEY-----':
          ph,
      'chiave: -----BEGIN OPENSSH PRIVATE KEY-----\nb3BlbnNzaC1rZXk':
          'chiave: $ph',
      // Hexadecimal or base64 of 32 characters or more.
      '0123456789abcdef0123456789abcdef01234567': ph,
      'commit 9F86D081884C7D659A2FEAA0C55AD015A3BF4F1B2B0B822CD15D6C15B0F00A08':
          'commit $ph',
      'Zm9vYmFyYmF6cXV4MTIzNDU2Nzg5MEFCQ0RFRkdISUo=': ph,
      'k=${_fill('$_b62+', 44, 3)}==': 'k=$ph',
      'url-safe ${_fill('${_b62}_-', 40, 5)} fine': 'url-safe $ph fine',
      // In prose: only the segment goes.
      'ho usato la chiave sk-${_fill(_b62, 24)} per provare':
          'ho usato la chiave $ph per provare',
    };
    hidden.forEach((input, expected) {
      test(input.split('\n').first, () {
        expect(scrubSecrets(input), expected);
      });
    });
  });

  group('scrubSecrets hides a password or a token on a command line, and in '
      'a sentence', () {
    // Read as a command line (`commandShapes`): the «Comandi» line, and the
    // other texts behind an opt-in.
    final hidden = <String, String>{
      // An option named for a secret, its value after a blank.
      'docker login -u mario --password Hunter2-Rossi! registry.acme.it':
          'docker login -u mario $ph registry.acme.it',
      'vercel deploy --prod --token 7xKq9LmP2nR4tV6wY8zA1bC3':
          'vercel deploy --prod $ph',
      'tool --api-key "a b c" run': 'tool $ph run',
      'tool --client-secret s3 run': 'tool $ph run',
      'keytool -list -storepass changeit -keystore k.jks':
          'keytool -list $ph -keystore k.jks',
      'tool --pwd=s3': 'tool $ph',
      // The short forms of a few programs.
      'mysql -u root -pS3cretRoot2026 shop': 'mysql -u root $ph shop',
      '/usr/bin/mysqldump -pS3cret shop > d.sql':
          '/usr/bin/mysqldump $ph '
          'shop > d.sql',
      'mariadb-dump -u r -pS3cret shop': 'mariadb-dump -u r $ph shop',
      'curl -u admin:S3cretRoot2026 https://api.acme.it/v1/orders':
          'curl $ph https://api.acme.it/v1/orders',
      'curl --user admin:S3cret https://x': 'curl $ph https://x',
      'curl --user=admin:S3cret https://x': 'curl $ph https://x',
      'curl -uadmin:S3cret https://x': 'curl $ph https://x',
      // curl's short flags in a group, the user's last (-su, -ku, -fsSLu).
      'curl -su admin:S3cret https://x': 'curl $ph https://x',
      'curl -ku admin:S3cret https://x': 'curl $ph https://x',
      'curl -fsSLu admin:S3cretRoot2026 https://api.acme.it':
          'curl $ph https://api.acme.it',
      'curl -sU proxy:S3cret -x http://p:3128 https://x':
          'curl $ph -x http://p:3128 https://x',
      'curl -suadmin:S3cret https://x': 'curl $ph https://x',
      'sshpass -p S3cretRoot2026 ssh deploy@10.0.0.4':
          'sshpass $ph ssh deploy@10.0.0.4',
      'sshpass -pS3cret ssh -p 2222 h': 'sshpass $ph ssh -p 2222 h',
      'docker login -u mario -p Hunter2 registry.acme.it':
          'docker login -u mario $ph registry.acme.it',
      // docker login after an earlier docker in the same command.
      'docker exec dind docker login -u ci -p Hunter2 registry.acme.it':
          'docker exec dind docker login -u ci $ph registry.acme.it',
      'docker run --rm docker:cli docker login -u ci -p Hunter2 r.acme.it':
          'docker run --rm docker:cli docker login -u ci $ph r.acme.it',
      // Any `<program> login … -p X`.
      'az login -u mario@acme.it -p S3cretRoot2026':
          'az login -u mario@acme.it $ph',
      'oc login https://api.acme.it:6443 -u dev -p S3cret':
          'oc login https://api.acme.it:6443 -u dev $ph',
      // A password literal in SQL (the role of the PostgreSQL add-on).
      'psql -c "CREATE ROLE app LOGIN PASSWORD \'S3cretRoot2026\'"':
          'psql -c "CREATE ROLE app LOGIN $ph"',
      'psql -c "ALTER ROLE app WITH password \'S3cret\'"':
          'psql -c "ALTER ROLE app WITH $ph"',
      'mysql -u root -e "CREATE USER \'app\'@\'%\' IDENTIFIED BY \'S3cret\'"':
          'mysql -u root -e "CREATE USER \'app\'@\'%\' $ph"',
      'mysql -e "ALTER USER x IDENTIFIED WITH mysql_native_password BY '
              '\'S3cret\'"':
          'mysql -e "ALTER USER x $ph"',
      // openssl's passphrase.
      'openssl pkcs12 -export -in c.pem -passout pass:S3cret -out c.p12':
          'openssl pkcs12 -export -in c.pem -passout $ph -out c.p12',
      'openssl rsa -in k.pem -passin pass:S3cret':
          'openssl rsa -in k.pem -passin $ph',
      'openssl enc -aes-256-cbc -in a -pass pass:S3cret':
          'openssl enc -aes-256-cbc -in a $ph',
      'openssl enc -aes-256-cbc -k S3cret -in a -out b':
          'openssl enc -aes-256-cbc $ph -in a -out b',
      // redis-cli, mongo and mongosh, zip and 7z.
      'redis-cli -h 127.0.0.1 -a S3cretRoot2026 PING':
          'redis-cli -h 127.0.0.1 $ph PING',
      'mongosh -u admin -p S3cret --authenticationDatabase admin':
          'mongosh -u admin $ph --authenticationDatabase admin',
      'mongodump -u admin -p S3cret --db shop':
          'mongodump -u admin $ph --db shop',
      'zip -P S3cret out.zip f.txt': 'zip $ph out.zip f.txt',
      'zip -rP S3cret out.zip dir': 'zip $ph out.zip dir',
      'unzip -P S3cret out.zip': 'unzip $ph out.zip',
      '7z a -pS3cret out.7z dir': '7z a $ph out.7z dir',
      // An assignment of a password, in capitals or not.
      'MYSQL_PWD=S3cretRoot2026 mysqldump shop': '$ph mysqldump shop',
      'export db_pass=S3cretRoot2026': 'export $ph',
      'pwd=S3cret ./run': '$ph ./run',
      // A Slack webhook: its pieces are under 32 characters each.
      'curl -X POST -d "{}" https://hooks.slack.com/services/T024BE7LD/'
              'B08J6LXCZ/Xq3fGh7kL2mNpR9sTvW4yZ1a':
          'curl -X POST -d "{}" $ph',
      // In a sentence, a value that is not a plain word.
      'echo "la password è S3cretRoot2026"': 'echo "la $ph"',
      'the token is 7xKq9LmP2 now': 'the $ph now',
      // The value of `gh secret set`, in every way gh takes it.
      'gh secret set API --body ghp_short1234': 'gh secret set API $ph',
      'gh secret set API -b ghp_short1234': 'gh secret set API $ph',
      'gh secret set API --body=ghp_short1234': 'gh secret set API $ph',
      'gh secret set API -bghp_short1234': 'gh secret set API $ph',
      'gh secret set API --repo acme/shop --body "s3 cr3t"':
          'gh secret set API --repo acme/shop $ph',
      'gh secret set --body S3cret API': 'gh secret set $ph API',
      // A `gh` before it in the same command (sudo's user) is not the one.
      'sudo -u gh gh secret set API -b ghp_short1234':
          'sudo -u gh gh secret set API $ph',
      // gh's repository given before `set`, as `gh secret` takes it too.
      'gh secret -R acme/shop set API --body ghp_short1234':
          'gh secret -R acme/shop set API $ph',
      'gh secret --repo acme/shop set API -b S3cret':
          'gh secret --repo acme/shop set API $ph',
      'gh secret --repo=acme/shop set API --body=S3cret':
          'gh secret --repo=acme/shop set API $ph',
      'gh secret -Racme/shop set API -b S3cret':
          'gh secret -Racme/shop set API $ph',
      // A one-time code.
      'npm publish --otp 123456': 'npm publish $ph',
      'npm publish --otp=123456': 'npm publish $ph',
      'yarn npm publish --otp 123456 --access public':
          'yarn npm publish $ph --access public',
      // An HTTP header that carries a credential, its value whole.
      'curl -H "Cookie: session=4f9a2c7e1b" https://x':
          'curl -H "$ph" https://x',
      'curl --header "Authorization: Bearer abc.def.ghi" https://x':
          'curl --header "$ph" https://x',
      "curl -H 'X-Api-Key: k123' https://x": "curl -H '$ph' https://x",
      'wget --header="Authorization: Basic dXNlcjpwYXNz" https://x':
          'wget --header="$ph" https://x',
      'wget --header "Cookie: a=1; b=2" https://x':
          'wget --header "$ph" https://x',
      'wget --header=\'Cookie: sid=4f9a2c7e1b\' https://x':
          'wget --header=\'$ph\' https://x',
      'curl -sH "X-Auth: k123" https://x': 'curl -sH "$ph" https://x',
      'curl -H Cookie:sid=4f9a2c7e1b https://x': 'curl -H $ph https://x',
      'curl -HCookie:sid=4f9a2c7e1b https://x': 'curl $ph https://x',
      'curl -H "X-Session-Id: 4f9a2c7e1b" https://x': 'curl -H "$ph" https://x',
      'curl -H "Ocp-Apim-Subscription-Key: k123" https://x':
          'curl -H "$ph" https://x',
      'curl --proxy-header "Proxy-Authorization: Basic dXNlcjpwYXNz" '
              'https://x':
          'curl --proxy-header "$ph" https://x',
      // The rest of a value after a blank goes too, not only its first word.
      'curl -H "Authorization: Bearer abc def" https://x':
          'curl -H "$ph" https://x',
      'curl -H "Cookie: a=\\"x y\\"" https://x': 'curl -H "$ph" https://x',
      // A quote that opens inside an unquoted header runs to its closing
      // one, its blanks and `;` with it, as a shell reads the word.
      'curl -H Cookie:"a=1; b=2" https://x': 'curl -H $ph https://x',
      "wget --header=Cookie:'x y' https://x": 'wget --header=$ph https://x',
      // A credential's word at the end of a part of a compound name.
      'curl -H "AccessKey: k123" https://x': 'curl -H "$ph" https://x',
      'curl -H "X-AccessToken: abc def" https://x': 'curl -H "$ph" https://x',
      // bash's ANSI-C quotes, a `\'` inside them included.
      r"curl -H $'Cookie: a=1; b=\'x y\'' https://x":
          "curl -H \$'$ph' https://x",
      r"curl -H$'X-Auth: k1 k2' https://x": "curl -H\$'$ph' https://x",
      // Any program that takes a header with -H, behind a wrapper too.
      'ab -n 10 -H "Cookie: sid=4f9a2c7e1b" https://x/':
          'ab -n 10 -H "$ph" https://x/',
      'sudo curl -sH "X-Auth: k123" https://x': 'sudo curl -sH "$ph" https://x',
      'gh api -H "Cookie: sid=4f9a; b=2" /user': 'gh api -H "$ph" /user',
    };
    hidden.forEach((input, expected) {
      test(input, () {
        expect(scrubSecrets(input, commandShapes: true), expected);
        expect(scrubSecrets(expected, commandShapes: true), expected);
      });
    });

    test('a value hidden first is not cut in two by its option later', () {
      // The key goes first as random text; then `-u` and the placeholder,
      // which has a `:`, read as a user: one placeholder for both.
      final key = _fill(_b62, 40, 11);
      for (final option in ['-u', '-su']) {
        expect(
          scrubSecrets('curl $option $key https://x', commandShapes: true),
          'curl $ph https://x',
        );
      }
    });
  });

  group('scrubSecrets keeps what is not a secret', () {
    for (final kept in [
      '7.000 token in uscita',
      'Token in uscita: 9.120',
      'il token scade domani',
      'fallita · errore di comunicazione',
      'Il motore AI non ha risposto per tutta la finestra di attesa.',
      'lib/features/ai_assistant/vault/vault_privacy.dart',
      '/home/utente/BrainiacPlus/agent_workspace/rete7/lib/game/'
          'water_grid.dart',
      '/home/utente/sviluppo/arborurbano/lib/screens/HomeScreen2',
      '-home-utente-BrainiacPlus--claude-worktrees-development-99cbce',
      'https://example.com/a_b?x=1#f',
      'http://localhost:3001/d/brainiac-agents?from=1791735173214',
      'git@github.com:user/repo.git',
      'https://medium.com/@nome',
      'task:1791735173214',
      'task-1791735173214',
      'bgtask:1791735173214123/sub-0',
      '123e4567-e89b-12d3-a456-426614174000',
      'ProjectCreationControllerProvider',
      'WaterGridControllerTestHelper2',
      'flutter test --coverage',
      // Options that only name a secret, or take none.
      'ollama run --max-tokens 512',
      'gh auth login --token-file t.txt',
      'docker login --password-stdin registry.acme.it',
      'gh auth login --with-token < t.txt',
      'mysql -u root -p shop',
      'ssh -p 2222 deploy@10.0.0.4',
      'docker run -u 1000:1000 alpine',
      'curl -u admin https://x',
      'bypass=1',
      'Tutti i test passano: 42 su 42',
      'la password è sbagliata',
      'il token è scaduto.',
      'deadbeefdeadbeefdeadbeefdeadbeef',
      '',
      // Prose, as a summary or a description says it: a number, a variable's
      // name, an option named and a comparison are not secrets.
      'Ogni token è 12ms più lento con il modello grande',
      'Il token è 4.096 in media, il secret è 100%',
      "Il secret è GITHUB_TOKEN, letto dall'ambiente",
      'Con --token il client legge il valore da un file',
      'Con --otp npm chiede il codice a sei cifre',
      'gh pr create --body "Fix the parser"',
      'Su mysql la latenza è scesa: -prima 40ms, ora 12ms',
      'Ora retry_pass == 3 ferma il ciclo',
    ]) {
      test(kept.isEmpty ? '(empty)' : kept, () {
        expect(scrubSecrets(kept), kept);
      });
    }

    // Read as a command line, what only looks like a secret's option stays.
    for (final kept in [
      'ollama run --max-tokens 512',
      'gh auth login --token-file t.txt',
      'docker login --password-stdin registry.acme.it',
      'gh auth login --with-token < t.txt',
      'mysql -u root -p shop',
      'ssh -p 2222 deploy@10.0.0.4',
      'docker run -u 1000:1000 alpine',
      'docker run -p 8080:80 nginx',
      'curl -u admin https://x',
      'curl -su admin https://x',
      'curl -fsSL https://x -o y',
      'mongosh -u admin -p --authenticationDatabase admin',
      'mongosh -u admin -p',
      '7z a -p out.7z dir',
      'unzip -p a.zip f.txt',
      'zip -r out.zip dir',
      'redis-cli -h 127.0.0.1 PING',
      'openssl rsa -in k.pem -passin env:KEY_PASS',
      'flutter test --coverage',
      // A PR's or an issue's body is prose; only a secret's is a secret.
      'gh pr create --body "Fix the parser"',
      'gh pr create -b "Fix the parser"',
      'gh issue create --title Bug --body "Steps: open, tap"',
      'gh variable set API_URL --body https://api.acme.it',
      'gh secret set API < api.txt',
      'gh secret set -f .env',
      'gh secret list',
      'gh secret -R acme/shop list',
      'gh secret --repo acme/shop delete API',
      'npm publish --access public',
      // Headers that carry no credential, and an empty one.
      'curl -H "Content-Type: application/json" https://x',
      'curl -H "Accept: */*" https://x',
      "curl -sSH 'User-Agent: brainiac/1.0' https://x",
      'wget --header="Accept-Language: it" https://x',
      'curl -H "Cookie:" https://x',
      'curl -H "Cache-Control: no-cache" https://x',
      'curl -H "X-Request-Id: 42" https://x',
      'curl -H "Accept-Encoding: gzip, br" https://x',
      // -H is a header only for the programs that take one: grep's file
      // names, rsync's hard links, ls's links are no header.
      'ls -lH /tmp',
      'grep -rnH "auth: required" config/',
      'rsync -aH session:/data .',
      'gh pr create -H session:fix-login',
      'curl -s https://x | grep -rnH "auth: required" -',
    ]) {
      test('$kept (command line)', () {
        expect(scrubSecrets(kept, commandShapes: true), kept);
      });
    }
  });

  test('only a command line, or a text behind an opt-in, is read as one: '
      'its options and short forms', () {
    const line = 'mysql -u root -pS3cretRoot2026 --password S3cret shop';
    expect(commandFirstLine(line), 'mysql -u root $ph $ph shop');
    expect(
      errorFirstLine('Exit 1: $line'),
      'Exit 1: mysql -u root $ph $ph shop',
    );
    expect(
      scrubbedExcerpt(line, 600, commandShapes: true),
      'mysql -u root $ph $ph shop',
    );
  });

  test('10,000 random strings never throw, never grow beyond the '
      'placeholder, and come out the same a second time', () {
    final r = Random(20261019);
    const pieces = [
      'token', 'Token', '=', ': ', ':', ' ', '\t', '\n', '"', "'", 'sk-', //
      'ghp_', 'xoxb-', 'AKIA', 'AIza', 'eyJ', '.', '://', '@', '/', '+', '_',
      '-', 'DATABASE_URL=', 'API_KEY', 'Bearer ', 'Authorization: ',
      'password', '-----BEGIN RSA PRIVATE KEY-----', '-----END', 'é', '😀',
      '\u0000', '\u0085', 'postgres', 'https', '[nascosto: sembra un segreto]',
      '7.000 token in uscita', '{', '}', ',', ';', 'lib/main.dart',
    ];
    for (var i = 0; i < 10000; i++) {
      final buf = StringBuffer();
      final n = r.nextInt(14);
      for (var j = 0; j < n; j++) {
        switch (r.nextInt(4)) {
          case 0:
            buf.write(pieces[r.nextInt(pieces.length)]);
          case 1:
            buf.write(_fill('$_b62+/=', r.nextInt(50), r.nextInt(1 << 30)));
          case 2:
            buf.write(_fill('0123456789abcdef', r.nextInt(45), r.nextInt(99)));
          default:
            buf.writeCharCode(r.nextInt(0x3000));
        }
      }
      final input = buf.toString();
      final out = scrubSecrets(input);
      expect(
        out.replaceAll(ph, '').length,
        lessThanOrEqualTo(input.length),
        reason: input,
      );
      expect(scrubSecrets(out), out, reason: input);
    }
  });

  test('10,000 random command lines: the same, read as command lines', () {
    final r = Random(20261023);
    const pieces = [
      ' ', ' ', ' ', '\t', '\n', ';', '|', '&&', '"', "'", ':', '=', '(', //
      'curl', '-u', '-su', '-fsSLu', '-U', '--user', 'mysql', '-p', '-pX',
      'sshpass', 'docker', 'login', 'redis-cli', '-a', 'mongosh', 'zip',
      '-P', '-rP', '7z', 'openssl', '-k', 'pass:', '-passin', 'PASSWORD ',
      'IDENTIFIED BY ', '--password', '--token', '-storepass', 'pwd=',
      'token è ', '12ms', 'GITHUB_TOKEN', '==', 'https://u:p@h',
      '[nascosto: sembra un segreto]', 'é', '😀', 'gh', 'secret', 'set',
      '--body', '--body=', '-b', '-bX', '--otp', '-H', '-sH', '-HCookie:',
      '--header', '--header=', 'Cookie: ', 'Cookie:', 'X-Auth: ', r'\', '<',
      r"$'", '-R', '--repo', 'wget', 'grep', 'AccessKey: ',
    ];
    for (var i = 0; i < 10000; i++) {
      final buf = StringBuffer();
      final n = r.nextInt(16);
      for (var j = 0; j < n; j++) {
        switch (r.nextInt(3)) {
          case 0:
          case 1:
            buf.write(pieces[r.nextInt(pieces.length)]);
          default:
            buf.write(_fill('$_b62+/=', r.nextInt(40), r.nextInt(1 << 30)));
        }
      }
      final input = buf.toString();
      final out = scrubSecrets(input, commandShapes: true);
      expect(
        out.replaceAll(ph, '').length,
        lessThanOrEqualTo(input.length),
        reason: input,
      );
      expect(scrubSecrets(out, commandShapes: true), out, reason: input);
    }
  });

  test('a long line of the same shape again and again is read in linear '
      'time: headers glued one to the next, gh, a one-time code', () {
    // Each about 200,000 characters: read once a header instead of once a
    // line took 13 s for the first; read once a line, well under 200 ms.
    for (final (program, unit) in [
      ('curl ', '-HCookie:'),
      ('curl ', '-H"Cookie:-H\'Cookie:'),
      ('curl ', '-HCookie:"'),
      ('curl ', "-H\$'Cookie:"),
      ('wget ', '--header=Cookie::'),
      ('', 'gh secret set A --body x '),
      ('', 'gh secret -R a/b set A --body x '),
      ('', '--otp 1 '),
    ]) {
      final line = program + unit * (200000 ~/ unit.length);
      final watch = Stopwatch()..start();
      final out = scrubSecrets(line, commandShapes: true);
      expect(watch.elapsedMilliseconds, lessThan(1500), reason: unit);
      expect(out, isNot(line), reason: unit);
    }
  });

  group('commandProgram', () {
    final programs = <String, String>{
      'flutter test': 'flutter',
      'cd /p && flutter test': 'flutter',
      'cd "/a b" && make': 'make',
      'cd /p; make': 'make',
      'cd /p && cd lib && dart test': 'dart',
      'cd /p': 'cd',
      'sudo env A=1 /usr/bin/make x': 'make',
      'sudo -u root apt-get install x': 'apt-get',
      'sudo --user=root -E make': 'make',
      'env -i PATH=/bin ls': 'ls',
      'DATABASE_URL=postgres://app:pw@localhost npm run migrate': 'npm',
      'A="x y" B=2 python3 app.py': 'python3',
      'bash -c "echo hi && rm -rf x"': 'bash',
      'nohup ./server &': 'server',
      'time -p dart test': 'dart',
      'command -v flutter': 'flutter',
      'exec python3 app.py': 'python3',
      'exec -a nome ./tool': 'tool',
      '/home/x/bin/tool --flag': 'tool',
      '"make" all': 'make',
      "cat > f <<'EOF'\nSECRET=1\nEOF": 'cat',
      'g++ -O2 x.cpp': 'g++',
      '  ls  ': 'ls',
    };
    programs.forEach((command, expected) {
      test(command.split('\n').first, () {
        expect(commandProgram(command), expected);
      });
    });

    test('anything outside ^[A-Za-z0-9._+-]{1,40}\$ is «altro»', () {
      for (final command in [
        '',
        '   ',
        '(cd x && make)',
        'echo`whoami`',
        'ç',
        '${'a' * 41} x',
        'A=1',
        'sudo',
        'sudo -u root',
        '"/usr/bin/my tool" x',
        '/usr/bin/ x',
        '> f cat',
        '&& make',
      ]) {
        expect(commandProgram(command), 'altro', reason: command);
      }
    });

    test('a program that looks like a secret is «altro»', () {
      expect(commandProgram('ghp_${_fill(_b62, 36)} x'), 'altro');
    });
  });

  test('commandPrograms counts them, the most frequent first', () {
    final counted = commandPrograms([
      'cat a',
      'flutter test',
      'cd /p && flutter analyze',
      '',
    ]);
    expect(
      [for (final c in counted) (c.program, c.count)],
      [('flutter', 2), ('cat', 1), ('altro', 1)],
    );
  });

  group('commandFirstLine', () {
    test('a heredoc keeps only its first line', () {
      expect(
        commandFirstLine("cat > .env <<'EOF'\nAPI_KEY=abc\nEOF"),
        "cat > .env <<'EOF'",
      );
    });

    test('at most 120 characters, with an ellipsis', () {
      final line = commandFirstLine('echo ${'x' * 300}');
      expect(line.runes.length, 120);
      expect(line, endsWith('…'));
    });

    test('a secret in the line is hidden', () {
      expect(
        commandFirstLine('curl -H "Authorization: Bearer abcdefgh" https://x'),
        'curl -H "$ph" https://x',
      );
    });

    test('the cut never splits the placeholder, nor leaks half a key', () {
      final line = commandFirstLine('${'x' * 100} sk-${_fill(_b62, 30)}');
      expect(line, '${'x' * 100}…');
      expect(line.runes.length, lessThanOrEqualTo(120));
    });

    test('the cut never splits a character', () {
      final line = commandFirstLine('😀' * 200);
      expect(line, '${'😀' * 119}…');
    });

    test("a secret's body, a one-time code and a cookie are hidden", () {
      expect(
        commandFirstLine('gh secret set API --body ghp_short1234'),
        'gh secret set API $ph',
      );
      expect(commandFirstLine('npm publish --otp 123456'), 'npm publish $ph');
      expect(
        commandFirstLine('curl -H "Cookie: session=4f9a2c7e1b" https://x'),
        'curl -H "$ph" https://x',
      );
    });

    test('blank lines before the command are skipped', () {
      expect(commandFirstLine('\r\n  \r\nmake all\r\nmake x'), 'make all');
    });
  });

  group('errorFirstLine', () {
    test('only the first line of an exception with an HTTP body', () {
      expect(
        errorFirstLine(
          'ClientException: HTTP 401 Unauthorized\n'
          '<html><body>Invalid key sk-${_fill(_b62, 30)}</body></html>',
        ),
        'ClientException: HTTP 401 Unauthorized',
      );
    });

    test('a key on the first line is hidden', () {
      final line = errorFirstLine(
        'Exception: {"error":"bad key sk-${_fill(_b62, 30)}"}',
      );
      expect(line, 'Exception: {"error":"bad key $ph"}');
    });

    test('at most 200 characters', () {
      final line = errorFirstLine('E: ${'y' * 500}');
      expect(line.runes.length, 200);
      expect(line, endsWith('…'));
    });
  });

  group('scrubbedExcerpt', () {
    test('short text is only scrubbed', () {
      expect(scrubbedExcerpt('token=abc ok', 600), '$ph ok');
    });

    test('long text is cut at max, after scrubbing', () {
      final text = '${'a' * 590} sk-${_fill(_b62, 30)} ${'b' * 50}';
      final out = scrubbedExcerpt(text, 600);
      expect(out, '${'a' * 590}…');
      expect(out, isNot(contains('sk-')));
    });

    test('keeps the lines', () {
      expect(scrubbedExcerpt('riga uno\nriga due', 600), 'riga uno\nriga due');
    });
  });
}
