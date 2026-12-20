// Review of 055dbb9e, evr3-open-quote-swallows-cloud-key: a quote left open
// on its line took in every line below it, up to the next quote anywhere,
// and a cloud key there stopped being a variable for every reader of the
// .env. The parser reads as node dotenv 17 does (review of cbfefde6): a
// value goes over several lines only where node's quote closes; otherwise
// the open quote is part of a one-line value.
import 'dart:io';

import 'package:brainiac_plus/core/services/cloud/project_env_file.dart';
import 'package:brainiac_plus/core/services/cloud/project_env_store.dart';
import 'package:brainiac_plus/features/ai_assistant/services/cloud_key_scrubber.dart';
import 'package:flutter_test/flutter_test.dart';

const _key = 'sk-ant-made-up-0123456789abcdef';

void main() {
  late Directory project;

  setUp(() => project = Directory.systemTemp.createTempSync('open_quote'));
  tearDown(() => project.deleteSync(recursive: true));

  for (final (label, above) in [
    ('an open double quote, a quote further down', 'GREETING="Ciao a tutti\n'),
    ('a Windows path that ends in a backslash', 'OUT_DIR="C:\\out\\"\n'),
    ("an open single quote, an apostrophe further down", "X='aperta\n"),
  ]) {
    test('$label: the key below stays a key for every reader', () {
      final text =
          '${above}ANTHROPIC_API_KEY=$_key\nNAME="Mario"\n'
          'MOTTO="it\'s fine"\n';
      final env = ProjectEnvFile.parse(text);
      expect(env.valueOf('ANTHROPIC_API_KEY'), _key);
      expect(env.valueOf('NAME'), 'Mario');
      expect(env.serialize(), text);

      File('${project.path}/.env').writeAsStringSync(text);
      expect(ProjectKeyReader(project.path).keyFor('ANTHROPIC_API_KEY'), _key);
      expect(
        CloudKeyScrubber(project.path).scrub('{"key": "$_key"}'),
        isNot(contains(_key)),
      );
      final rewritten = restoreEnvPlaceholders(
        '${above}ANTHROPIC_API_KEY=${hiddenValue('ANTHROPIC_API_KEY')}\n'
        'PORT=3000\n',
        env,
      );
      expect(rewritten, contains('ANTHROPIC_API_KEY=$_key'));
    });
  }

  // Review of cbfefde6, evr4-open-quote-on-key-line-destroyed: the key's own
  // line left open was no variable, and an agent's whole-file rewrite put the
  // placeholder where the key was. node reads the line with its stray quote.
  test('the key line itself left open: the rewrite keeps the key text', () {
    const text = 'ANTHROPIC_API_KEY="$_key\nNAME="Mario"\n';
    final env = ProjectEnvFile.parse(text);
    expect(env.valueOf('ANTHROPIC_API_KEY'), '"$_key');
    expect(env.valueOf('NAME'), 'Mario');

    File('${project.path}/.env').writeAsStringSync(text);
    expect(
      ProjectKeyReader(project.path).keyFor('ANTHROPIC_API_KEY'),
      '"$_key',
      reason: 'the key node reads, stray quote and all',
    );
    final scrubber = CloudKeyScrubber(project.path);
    for (final seen in [
      './.env:1: ANTHROPIC_API_KEY="$_key',
      // The bare key, copied elsewhere (review of e788f740).
      './call.sh:1: curl -H "x-api-key: $_key"',
    ]) {
      expect(scrubber.scrub(seen), isNot(contains(_key)), reason: seen);
    }
    final rewritten = restoreEnvPlaceholders(
      'ANTHROPIC_API_KEY=${hiddenValue('ANTHROPIC_API_KEY')}\n'
      'NAME="Mario"\nPORT=3000\n',
      env,
    );
    expect(rewritten, startsWith('ANTHROPIC_API_KEY="$_key\n'));
  });

  test('a value whose closing quote ends a line still spans lines', () {
    final env = ProjectEnvFile.parse(
      'K="-----BEGIN-----\nMIIE\n-----END-----" # chiave\n'
      'ANTHROPIC_API_KEY=$_key\n',
    );
    expect(env.valueOf('K'), '-----BEGIN-----\nMIIE\n-----END-----');
    expect(env.valueOf('ANTHROPIC_API_KEY'), _key);
  });
}
