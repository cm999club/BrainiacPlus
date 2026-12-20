import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/features/ai_assistant/services/project_skills_service.dart';
import 'package:brainiac_plus/features/ai_assistant/services/skill_frontmatter.dart';
import 'package:brainiac_plus/features/ai_assistant/services/skill_library.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';

SkillLibraryEntry _entry(String sha, {bool more = false}) => SkillLibraryEntry(
  id: 'demo-skill',
  title: 'Demo',
  repo: 'acme/skills',
  path: 'skills/demo-skill',
  commit: '0123456789abcdef0123456789abcdef01234567',
  sha256: sha,
  installs: 10,
  license: 'MIT',
  moreFiles: more,
  it: 'Prova.',
  en: 'A demo.',
);

const _source = '''---
name: demo-skill
description: >
  Does the demo thing,
  over two lines.
license: MIT
---

# Demo

Step one.
''';

void main() {
  group('kSkillLibrary', () {
    test('25 skills, best first, open licences, pinned', () {
      expect(kSkillLibrary, hasLength(25));
      final ids = kSkillLibrary.map((e) => e.id).toList();
      expect(ids.toSet(), hasLength(25));
      for (var i = 1; i < kSkillLibrary.length; i++) {
        expect(
          kSkillLibrary[i].installs,
          lessThanOrEqualTo(kSkillLibrary[i - 1].installs),
        );
      }
      for (final e in kSkillLibrary) {
        expect(e.license, isIn(['MIT', 'Apache-2.0']), reason: e.id);
        expect(e.commit, matches(RegExp(r'^[0-9a-f]{40}$')), reason: e.id);
        expect(e.sha256, matches(RegExp(r'^[0-9a-f]{64}$')), reason: e.id);
        expect(ProjectSkillsService.slugify(e.id), e.id, reason: e.id);
        expect(e.it.trim(), isNotEmpty, reason: e.id);
        expect(e.en.trim(), isNotEmpty, reason: e.id);
        expect(e.rawUri.host, 'raw.githubusercontent.com');
        expect(e.rawUri.path, endsWith('/${e.commit}/${e.path}/SKILL.md'));
      }
    });
  });

  group('skillFromLibrary', () {
    test('keeps the body, rewrites the frontmatter, adds the source', () {
      final out = skillFromLibrary(_entry('x', more: true), _source);
      final parsed = parseSkillFile(out);
      expect(parsed.meta.description, 'Does the demo thing, over two lines.');
      expect(parsed.body, contains('# Demo\n\nStep one.'));
      expect(parsed.body, contains('acme/skills'));
      expect(parsed.body, contains('0123456'));
      expect(parsed.body, contains('licenza MIT'));
      expect(
        parsed.body,
        contains('https://github.com/acme/skills/tree/0123456789abcdef'),
      );
      expect(out, isNot(contains('name: demo-skill')));
    });

    test('quoted descriptions lose their quotes; none falls back to en', () {
      final quoted = skillFromLibrary(
        _entry('x'),
        '---\ndescription: "Quoted one."\n---\nBody',
      );
      expect(parseSkillFile(quoted).meta.description, 'Quoted one.');
      final none = skillFromLibrary(_entry('x'), 'Just a body');
      expect(parseSkillFile(none).meta.description, 'A demo.');
      expect(parseSkillFile(none).body, contains('Just a body'));
      expect(none, isNot(contains('altri file')));
    });
  });

  group('installLibrarySkill', () {
    late Directory project;
    setUp(() => project = Directory.systemTemp.createTempSync('sklib'));
    tearDown(() => project.deleteSync(recursive: true));

    final bytes = utf8.encode(_source);
    final good = sha256.convert(bytes).toString();

    test('writes the checked file as a project skill', () async {
      Uri? asked;
      final out = await installLibrarySkill(
        _entry(good),
        projectPath: project.path,
        fetch: (u) async {
          asked = u;
          return bytes;
        },
      );
      expect(out, SkillInstallOutcome.installed);
      expect(asked!.path, contains('/acme/skills/0123456789abcdef'));
      final skills = const ProjectSkillsService().list(project.path);
      expect(skills.single.name, 'demo-skill');
      expect(skills.single.description, startsWith('Does the demo thing'));
    });

    test('a different file is refused and nothing is written', () async {
      final out = await installLibrarySkill(
        _entry(good),
        projectPath: project.path,
        fetch: (_) async => utf8.encode('$_source\nevil'),
      );
      expect(out, SkillInstallOutcome.hashMismatch);
      expect(const ProjectSkillsService().list(project.path), isEmpty);
    });

    test('no answer or an error is offline', () async {
      expect(
        await installLibrarySkill(
          _entry(good),
          projectPath: project.path,
          fetch: (_) async => null,
        ),
        SkillInstallOutcome.offline,
      );
      expect(
        await installLibrarySkill(
          _entry(good),
          projectPath: project.path,
          fetch: (_) async => throw const SocketException('down'),
        ),
        SkillInstallOutcome.offline,
      );
    });
  });
}
