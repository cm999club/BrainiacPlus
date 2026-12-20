// Review of cbfefde6 (evr4-colon-separator-key-shown, evr4-cr-only-line-ends,
// evr4-key-value-backticks-glued-hash): three shapes node dotenv 17 reads
// and the parser did not. The key the project's Node app sends is the key
// BrainiacPlus reads and hides, and an agent's rewrite keeps it.
import 'dart:io';

import 'package:brainiac_plus/core/services/cloud/project_env_file.dart';
import 'package:brainiac_plus/core/services/cloud/project_env_store.dart';
import 'package:brainiac_plus/features/ai_assistant/services/cloud_key_scrubber.dart';
import 'package:flutter_test/flutter_test.dart';

const _key = 'sk-ant-made-up-0123456789abcdef';
const _old = 'sk-ant-made-up-old-fedcba9876543210';

void main() {
  late Directory project;

  setUp(() => project = Directory.systemTemp.createTempSync('node_shapes'));
  tearDown(() => project.deleteSync(recursive: true));

  for (final (label, text) in [
    ('NAME: value', 'A=1\nANTHROPIC_API_KEY: $_key\nB=2\n'),
    (
      'NAME: value below a stale NAME=',
      'ANTHROPIC_API_KEY=$_old\nANTHROPIC_API_KEY: $_key\n',
    ),
    ('CR line ends only', 'A=1\rANTHROPIC_API_KEY=$_key\rB=2\r'),
    ('a lone CR in a CRLF file', 'NOTE=x\rANTHROPIC_API_KEY=$_key\r\n'),
    ('backticks', 'ANTHROPIC_API_KEY=`$_key`\n'),
    ('a comment glued to the key', 'ANTHROPIC_API_KEY=$_key#personale\n'),
  ]) {
    test('$label: the key node reads is the key read and hidden', () {
      File('${project.path}/.env').writeAsStringSync(text);
      expect(ProjectKeyReader(project.path).keyFor('ANTHROPIC_API_KEY'), _key);

      final scrubber = CloudKeyScrubber(project.path);
      for (final seen in [
        './call.sh:1: curl -H "x-api-key: $_key"',
        'Authorization header: $_key',
        './.env:2: ANTHROPIC_API_KEY=$_key',
      ]) {
        expect(scrubber.scrub(seen), isNot(contains(_key)), reason: seen);
      }
      if (text.contains(_old)) {
        expect(scrubber.scrub('old: $_old'), isNot(contains(_old)));
      }

      final env = ProjectEnvFile.parse(text);
      final rewritten = restoreEnvPlaceholders(
        'ANTHROPIC_API_KEY=${hiddenValue('ANTHROPIC_API_KEY')}\nPORT=3000\n',
        env,
      );
      expect(rewritten, 'ANTHROPIC_API_KEY=$_key\nPORT=3000\n');
    });
  }

  // Review of e788f740, evr5-fuzz-non-utf8-env-read-empty: a Latin-1 accent
  // left the scrubber without the key, and grep of another file showed it.
  test('a byte that is not UTF-8: the key is still read and hidden', () {
    File('${project.path}/.env').writeAsBytesSync([
      ...'# perch'.codeUnits,
      0xE9,
      0x0A,
      ...'ANTHROPIC_API_KEY=$_key\n'.codeUnits,
    ]);
    expect(ProjectKeyReader(project.path).keyFor('ANTHROPIC_API_KEY'), _key);
    expect(
      CloudKeyScrubber(
        project.path,
      ).scrub('./call.sh:1: curl -H "x-api-key: $_key"'),
      isNot(contains(_key)),
    );
  });
}
