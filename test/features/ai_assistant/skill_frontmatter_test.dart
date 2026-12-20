import 'package:brainiac_plus/features/ai_assistant/services/skill_frontmatter.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('full frontmatter is parsed and stripped from the body', () {
    const text =
        '---\n'
        'description: Locandina A3 per eventi\n'
        'when: serata o concerto\n'
        'apps: vectorcraft, photocraft\n'
        'user_only: true\n'
        'colour: rosso\n'
        '---\n'
        'Passo 1\nPasso 2\n';
    final parsed = parseSkillFile(text);
    expect(parsed.meta.description, 'Locandina A3 per eventi');
    expect(parsed.meta.when, 'serata o concerto');
    expect(parsed.meta.apps, ['vectorcraft', 'photocraft']);
    expect(parsed.meta.userOnly, isTrue);
    expect(parsed.body, 'Passo 1\nPasso 2\n');
  });

  test('user_only defaults to false; apps to empty', () {
    final parsed = parseSkillFile('---\ndescription: x\n---\nbody');
    expect(parsed.meta.userOnly, isFalse);
    expect(parsed.meta.apps, isEmpty);
    expect(parsed.body, 'body');
  });

  test('an unclosed frontmatter leaves the whole file as body', () {
    const text = '---\ndescription: mai chiusa\nPasso 1';
    final parsed = parseSkillFile(text);
    expect(identical(parsed.meta, SkillMeta.none), isTrue);
    expect(parsed.body, text);
  });

  test('no frontmatter: body is the text, meta is none', () {
    const text = 'Rilascia su fly.io\ndettagli';
    final parsed = parseSkillFile(text);
    expect(identical(parsed.meta, SkillMeta.none), isTrue);
    expect(parsed.body, text);
  });

  test('description and when are capped', () {
    final parsed = parseSkillFile(
      '---\ndescription: ${'d' * 400}\nwhen: ${'w' * 300}\n---\nb',
    );
    expect(parsed.meta.description!.length, 300);
    expect(parsed.meta.when!.length, 200);
  });

  test('CRLF files parse like LF files', () {
    final parsed = parseSkillFile('---\r\ndescription: x\r\n---\r\nbody');
    expect(parsed.meta.description, 'x');
    expect(parsed.body, 'body');
  });

  test('fallbackDescription skips an unclosed opening fence', () {
    expect(fallbackDescription('---\n\nPrima riga\naltro'), 'Prima riga');
    expect(fallbackDescription('\nRiga'), 'Riga');
    expect(fallbackDescription(''), '');
  });
}
