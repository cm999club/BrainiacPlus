import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_library.dart';
import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_server_config.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/mcp/mcp_server_templates.dart';
import 'package:flutter_test/flutter_test.dart';

/// A version pinned the way [McpServerTemplate] pins them.
final _npmPinned = RegExp(r'^(@[^/\s]+/)?[^@\s]+@\d+\.\d+\.\d+([-.+][\w.]+)?$');
final _pyPinned = RegExp(r'==\d');
final _gitPinned = RegExp(r'^git\+https://github\.com/.+@[0-9a-f]{40}$');

/// What a secret looks like: a value never belongs in the library.
final _secretShape = RegExp(
  r'(sk-[A-Za-z0-9]{8}|ghp_|github_pat_|AIza|xox[bp]-|eyJ[A-Za-z0-9_-]{10})',
);

void main() {
  group('kMcpLibrary', () {
    test('holds at least 100 servers besides the ready-made ones', () {
      final fresh = kMcpLibrary.where((e) => e.templateId == null);
      expect(fresh.length, greaterThanOrEqualTo(100));
    });

    test('ids, repositories and server names are unique', () {
      final ids = kMcpLibrary.map((e) => e.id).toList();
      expect(ids.toSet().length, ids.length);
      final repos = kMcpLibrary.map((e) => e.repo).toList();
      expect(repos.toSet().length, repos.length);
      final names = kMcpLibrary.map((e) => e.name).toList();
      expect(names.toSet().length, names.length);
    });

    test('every entry says where it comes from and what it does', () {
      for (final e in kMcpLibrary) {
        expect(e.repo, matches(RegExp(r'^[\w.-]+/[\w.-]+$')), reason: e.id);
        expect(e.license.trim(), isNotEmpty, reason: e.id);
        expect(e.it.trim(), isNotEmpty, reason: e.id);
        expect(e.en.trim(), isNotEmpty, reason: e.id);
        expect(e.stars, greaterThan(1000), reason: e.id);
        expect(
          e.isRemote || e.command.isNotEmpty,
          isTrue,
          reason: '${e.id}: neither a command nor an address',
        );
      }
    });

    test('nothing pulls «latest»: npm, PyPI and git are pinned', () {
      for (final e in kMcpLibrary) {
        final all = [...e.args, e.install ?? ''].join(' ');
        expect(all, isNot(contains('@latest')), reason: e.id);
        if (e.templateId != null) continue;
        switch (e.command) {
          case 'npx' || 'bunx':
            final pkg = e.args.firstWhere((a) => !a.startsWith('-'));
            expect(pkg, matches(_npmPinned), reason: e.id);
          case 'uvx' || 'pipx':
            final git = e.args.where((a) => a.startsWith('git+')).toList();
            if (git.isNotEmpty) {
              expect(git.single, matches(_gitPinned), reason: e.id);
            } else {
              expect(e.args.any(_pyPinned.hasMatch), isTrue, reason: e.id);
            }
          case 'docker':
            final image = e.args.last;
            expect(image, matches(RegExp(r':\d+\.\d+')), reason: e.id);
            expect(image, isNot(endsWith(':latest')), reason: e.id);
        }
      }
    });

    test('remote addresses are ones the form accepts', () {
      for (final e in kMcpLibrary.where((e) => e.isRemote)) {
        expect(remoteUrlRefusal(e.url!), isNull, reason: e.id);
      }
    });

    test('no secret values: keys are names, env holds plain settings', () {
      for (final e in kMcpLibrary) {
        for (final k in e.keys) {
          expect(k, matches(RegExp(r'^[A-Z][A-Z0-9_]*$')), reason: e.id);
          expect(e.env.containsKey(k), isFalse, reason: e.id);
        }
        final values = [
          ...e.env.values,
          ...e.headers.values,
          ...e.args,
          e.url ?? '',
        ];
        for (final v in values) {
          expect(_secretShape.hasMatch(v), isFalse, reason: '${e.id}: $v');
        }
        for (final h in e.headers.values) {
          // A header is a placeholder the person fills in, never a value.
          expect(h, contains('<'), reason: e.id);
        }
      }
    });

    test('every category is used', () {
      final used = {for (final e in kMcpLibrary) e.category};
      expect(used, McpLibraryCategory.values.toSet());
    });

    test('ready-made ones point at a template that exists', () {
      final ids = {for (final t in McpServerTemplate.all) t.id};
      for (final e in kMcpLibrary.where((e) => e.templateId != null)) {
        expect(ids, contains(e.templateId), reason: e.id);
      }
    });
  });

  group('Glama', () {
    test('the top list has 25 distinct entries, all graded', () {
      expect(kMcpGlamaTop, hasLength(25));
      expect(kMcpGlamaTop.toSet(), hasLength(25));
      final ids = {for (final e in kMcpLibrary) e.id};
      for (final id in kMcpGlamaTop) {
        expect(ids, contains(id));
        expect(kMcpGlamaGrades[id], isNotNull, reason: id);
      }
    });

    test('grades are letters of known entries', () {
      final ids = {for (final e in kMcpLibrary) e.id};
      kMcpGlamaGrades.forEach((id, g) {
        expect(ids, contains(id));
        expect(g, matches(RegExp(r'^[A-F]$')));
      });
    });

    test('rank and page of an entry', () {
      final serena = kMcpLibrary.firstWhere((e) => e.id == 'serena');
      expect(serena.glamaRank, 2);
      expect(serena.glamaUrl, 'https://glama.ai/mcp/servers/oraios/serena');
      final pinky = kMcpLibrary.firstWhere((e) => e.id == 'pinky');
      expect(pinky.glamaRank, isNull);
      expect(pinky.glamaGrade, isNull);
    });
  });

  group('draft', () {
    final notion = kMcpLibrary.firstWhere((e) => e.id == 'notion');

    test('keys come in empty, untrusted, numbered when taken', () {
      final d = notion.draft(taken: {'notion', 'notion-2'});
      expect(d.name, 'notion-3');
      expect(d.env, {'NOTION_TOKEN': ''});
      expect(d.trusted, isFalse);
      expect(d.args, notion.args);
    });

    test('a remote one has no command nor args', () {
      final exa = kMcpLibrary.firstWhere((e) => e.id == 'exa');
      final d = exa.draft();
      expect(d.url, 'https://mcp.exa.ai/mcp');
      expect(d.command, isEmpty);
      expect(d.args, isEmpty);
    });

    test('search matches title, repository and descriptions', () {
      expect(notion.matches(''), isTrue);
      expect(notion.matches('notion'), isTrue);
      expect(notion.matches('makenotion'), isTrue);
      expect(notion.matches('zzzz'), isFalse);
    });
  });

  group('mcpLibraryAdded', () {
    final tavily = kMcpLibrary.firstWhere((e) => e.id == 'tavily');

    test('same package at another version counts as added', () {
      const s = McpServerConfig(
        name: 'mine',
        command: 'npx',
        args: ['-y', 'tavily-mcp@0.1.0'],
      );
      expect(mcpLibraryAdded(tavily, [s]), isTrue);
    });

    test('another package does not', () {
      const s = McpServerConfig(
        name: 'mine',
        command: 'npx',
        args: ['-y', 'firecrawl-mcp@1.0.0'],
      );
      expect(mcpLibraryAdded(tavily, [s]), isFalse);
    });

    test('a remote one by its address', () {
      final exa = kMcpLibrary.firstWhere((e) => e.id == 'exa');
      const s = McpServerConfig(
        name: 'x',
        command: '',
        url: 'https://mcp.exa.ai/mcp',
      );
      expect(mcpLibraryAdded(exa, [s]), isTrue);
    });
  });
}
