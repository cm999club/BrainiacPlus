import 'dart:io';

import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_tool_call.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_tool_executor.dart';
import 'package:brainiac_plus/features/ai_assistant/services/attached_roots.dart';
import 'package:brainiac_plus/features/ai_assistant/services/chat_sessions_store.dart';
import 'package:brainiac_plus/features/ai_assistant/services/file_checkpoint.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory tmp;
  late String home;
  late String project;
  late String other;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('attached_roots');
    home = p.join(tmp.resolveSymbolicLinksSync(), 'home');
    project = p.join(home, 'progetti', 'chat');
    other = p.join(home, 'progetti', 'altro');
    Directory(project).createSync(recursive: true);
    Directory(p.join(other, 'lib')).createSync(recursive: true);
    File(p.join(other, 'README.md')).writeAsStringSync('ciao\nmondo\n');
    File(p.join(other, 'lib', 'main.dart')).writeAsStringSync('void main() {}');
    Directory(p.join(home, '.brainiac', 'gateway')).createSync(recursive: true);
    File(
      p.join(home, '.brainiac', 'gateway', 'claude-code.token'),
    ).writeAsStringSync('bpgw_secret');
    Directory(p.join(home, '.ssh')).createSync();
    File(p.join(home, '.ssh', 'id_ed25519')).writeAsStringSync('KEY');
  });

  tearDown(() => tmp.deleteSync(recursive: true));

  group('attachedRootsOf', () {
    test('folder names, made safe and unique', () {
      final roots = attachedRootsOf([
        '/a/app',
        '/b/app',
        '/c/Il mio sito',
        '/d/app/',
      ]);
      expect(roots.map((r) => r.alias), [
        'app',
        'app-2',
        'Il-mio-sito',
        'app-3',
      ]);
      expect(roots.last.path, '/d/app');
    });
  });

  group('attachRootRefusal', () {
    test('a project folder in the home is fine', () {
      expect(attachRootRefusal(other, home: home), isNull);
    });

    test('the home, above it, the system, the app state and credentials '
        'are refused', () {
      expect(attachRootRefusal(home, home: home), isNotNull);
      expect(attachRootRefusal(p.dirname(home), home: home), isNotNull);
      expect(attachRootRefusal('/', home: home), isNotNull);
      expect(attachRootRefusal('/etc', home: home), isNotNull);
      expect(
        attachRootRefusal(p.join(home, '.brainiac'), home: home),
        isNotNull,
      );
      expect(
        attachRootRefusal(p.join(home, '.brainiac', 'gateway'), home: home),
        isNotNull,
      );
      expect(attachRootRefusal(p.join(home, '.ssh'), home: home), isNotNull);
      expect(
        attachRootRefusal(p.join(home, '.supabase'), home: home),
        isNotNull,
      );
      expect(attachRootRefusal(p.join(home, 'nope'), home: home), isNotNull);
      expect(attachRootRefusal('relativo', home: home), isNotNull);
    });

    test('a link to a refused folder is judged where it leads', () {
      final link = Link(p.join(home, 'progetti', 'chiavi'))
        ..createSync(p.join(home, '.ssh'));
      expect(attachRootRefusal(link.path, home: home), isNotNull);
    });
  });

  group('resolveAttachedPath', () {
    late List<AttachedRoot> roots;
    setUp(() => roots = attachedRootsOf([other]));

    test('@alias and absolute paths inside a root', () {
      final a = resolveAttachedPath('@altro/README.md', roots, home: home);
      expect(a, isA<AttachedTarget>());
      expect((a as AttachedTarget).shown, '@altro/README.md');
      final b = resolveAttachedPath(
        p.join(other, 'lib', 'main.dart'),
        roots,
        home: home,
      );
      expect((b as AttachedTarget).shown, '@altro/lib/main.dart');
      expect(
        (resolveAttachedPath('@altro', roots, home: home) as AttachedTarget)
            .shown,
        '@altro',
      );
    });

    test('a project path is not theirs', () {
      expect(resolveAttachedPath('lib/main.dart', roots, home: home), isNull);
      expect(resolveAttachedPath(project, roots, home: home), isNull);
    });

    test('unknown alias, .. and a link out are refused', () {
      expect(
        resolveAttachedPath('@boh/x', roots, home: home),
        isA<AttachedRefusal>(),
      );
      expect(
        resolveAttachedPath('@altro/../chat/x', roots, home: home),
        isA<AttachedRefusal>(),
      );
      Link(p.join(other, 'fuga')).createSync(p.join(home, '.ssh'));
      expect(
        resolveAttachedPath('@altro/fuga/id_ed25519', roots, home: home),
        isA<AttachedRefusal>(),
      );
      Link(p.join(other, 'token')).createSync(p.join(home, '.brainiac'));
      expect(
        resolveAttachedPath(
          '@altro/token/gateway/claude-code.token',
          roots,
          home: home,
        ),
        isA<AttachedRefusal>(),
      );
    });

    test('credential files inside the root are refused', () {
      File(p.join(other, '.netrc')).writeAsStringSync('x');
      File(p.join(other, 'client_secret.json')).writeAsStringSync('x');
      expect(
        resolveAttachedPath('@altro/.netrc', roots, home: home),
        isA<AttachedRefusal>(),
      );
      expect(
        resolveAttachedPath('@altro/client_secret.json', roots, home: home),
        isA<AttachedRefusal>(),
      );
    });
  });

  group('executor', () {
    late AgentToolExecutor executor;
    late List<AttachedRoot> roots;
    setUp(() {
      roots = attachedRootsOf([other]);
      executor = AgentToolExecutor(
        workspaceRoot: project,
        homeDir: () => home,
        attachedRoots: () => roots,
        runCommand: (cmd) async => ProcessRunResult.ok('ran $cmd'),
      );
    });

    test('read_file, list_dir and grep read an attached folder', () async {
      final read = await executor.execute(
        const AgentToolCall(tool: ToolType.readFile, path: '@altro/README.md'),
      );
      expect(read.ok, isTrue);
      expect(read.output, contains('ciao'));
      expect(read.output, contains('@altro/README.md'));

      final list = await executor.execute(
        const AgentToolCall(tool: ToolType.listDir, path: '@altro'),
      );
      expect(list.ok, isTrue);
      expect(list.output, contains('README.md'));
      expect(list.output, contains('lib/'));

      final grep = await executor.execute(
        const AgentToolCall(tool: ToolType.grep, path: '@altro', query: 'main'),
      );
      expect(grep.ok, isTrue);
      expect(grep.output, contains('@altro/lib/main.dart:1:'));
    });

    test('grep skips credential files', () async {
      File(p.join(other, 'client_secret.json')).writeAsStringSync('main=1');
      final grep = await executor.execute(
        const AgentToolCall(tool: ToolType.grep, path: '@altro', query: 'main'),
      );
      expect(grep.output, isNot(contains('client_secret')));
    });

    test('every write into a read-only attached folder is refused', () async {
      for (final path in ['@altro/new.txt', p.join(other, 'new.txt')]) {
        final w = await executor.execute(
          AgentToolCall(tool: ToolType.writeFile, path: path, content: 'x'),
        );
        expect(w.ok, isFalse, reason: path);
        expect(w.output, contains('read-only'));
      }
      expect(File(p.join(other, 'new.txt')).existsSync(), isFalse);
      expect(Directory(p.join(project, '@altro')).existsSync(), isFalse);
    });

    group('with writing turned on', () {
      setUp(() => roots = attachedRootsOf([other], writable: [other]));

      test('write_file and edit_file write through @name', () async {
        final w = await executor.execute(
          const AgentToolCall(
            tool: ToolType.writeFile,
            path: '@altro/docs/nota.md',
            content: 'prima',
          ),
        );
        expect(w.ok, isTrue, reason: w.output);
        expect(w.output, contains('@altro/docs/nota.md'));
        final file = File(p.join(other, 'docs', 'nota.md'));
        expect(file.readAsStringSync(), 'prima');

        final e = await executor.execute(
          const AgentToolCall(
            tool: ToolType.editFile,
            path: '@altro/docs/nota.md',
            oldText: 'prima',
            newText: 'dopo',
          ),
        );
        expect(e.ok, isTrue, reason: e.output);
        expect(file.readAsStringSync(), 'dopo');
        expect(Directory(p.join(project, '@altro')).existsSync(), isFalse);
      });

      test('undo puts an attached file back', () async {
        final file = File(p.join(other, 'README.md'));
        executor.checkpoint = FileCheckpoint(
          id: 'c1',
          store: Directory(p.join(tmp.path, 'undo')),
        );
        await executor.execute(
          const AgentToolCall(
            tool: ToolType.writeFile,
            path: '@altro/README.md',
            content: 'riscritto',
          ),
        );
        await executor.execute(
          const AgentToolCall(
            tool: ToolType.writeFile,
            path: '@altro/nuovo.txt',
            content: 'x',
          ),
        );
        expect(file.readAsStringSync(), 'riscritto');
        await executor.checkpoint!.restore();
        expect(file.readAsStringSync(), 'ciao\nmondo\n');
        expect(File(p.join(other, 'nuovo.txt')).existsSync(), isFalse);
      });

      test('an absolute path is refused, with the @name way', () async {
        final w = await executor.execute(
          AgentToolCall(
            tool: ToolType.writeFile,
            path: p.join(other, 'x.txt'),
            content: 'x',
          ),
        );
        expect(w.ok, isFalse);
        expect(w.output, contains('@altro/'));
        expect(File(p.join(other, 'x.txt')).existsSync(), isFalse);
      });

      test('.git, .brainiac, credentials, links out and the folder itself '
          'are refused', () async {
        Directory(p.join(other, '.git')).createSync();
        Link(p.join(other, 'fuga')).createSync(p.join(home, '.ssh'));
        for (final path in [
          '@altro/.git/config',
          '@altro/.brainiac/rules.md',
          '@altro/.netrc',
          '@altro/client_secret.json',
          '@altro/fuga/authorized_keys',
          '@altro/../chat/x.txt',
          '@altro',
          '@altro/lib',
        ]) {
          final w = await executor.execute(
            AgentToolCall(tool: ToolType.writeFile, path: path, content: 'x'),
          );
          expect(w.ok, isFalse, reason: path);
        }
        expect(File(p.join(other, '.git', 'config')).existsSync(), isFalse);
        expect(
          File(p.join(home, '.ssh', 'authorized_keys')).existsSync(),
          isFalse,
        );
        expect(Directory(p.join(other, '.brainiac')).existsSync(), isFalse);
      });

      test('only the folders turned on are written', () async {
        final third = p.join(home, 'progetti', 'terzo');
        Directory(third).createSync(recursive: true);
        roots = attachedRootsOf([other, third], writable: [other]);
        final w = await executor.execute(
          const AgentToolCall(
            tool: ToolType.writeFile,
            path: '@terzo/a.txt',
            content: 'x',
          ),
        );
        expect(w.ok, isFalse);
        expect(w.output, contains('read-only'));
        expect(File(p.join(third, 'a.txt')).existsSync(), isFalse);
      });

      test('plan mode writes nothing', () async {
        final planner = AgentToolExecutor(
          workspaceRoot: project,
          homeDir: () => home,
          attachedRoots: () => roots,
          readOnly: true,
          runCommand: (cmd) async => ProcessRunResult.ok('ran $cmd'),
        );
        final w = await planner.execute(
          const AgentToolCall(
            tool: ToolType.writeFile,
            path: '@altro/piano.txt',
            content: 'x',
          ),
        );
        expect(w.output, contains('PLAN'));
        expect(File(p.join(other, 'piano.txt')).existsSync(), isFalse);
      });

      test('the prompt block says where writing is on', () {
        final third = p.join(home, 'progetti', 'terzo');
        final block = attachedRootsPromptBlock(
          attachedRootsOf([other, third], writable: [other]),
        );
        expect(block, contains('@altro → $other (read and write)'));
        expect(block, contains('@terzo → $third (read-only)'));
        expect(block, contains('write_file'));
      });
    });

    test('detached mid-chat: the alias no longer reads', () async {
      roots = const [];
      final read = await executor.execute(
        const AgentToolCall(tool: ToolType.readFile, path: '@altro/README.md'),
      );
      expect(read.ok, isFalse);
    });

    test('the prompt block names every folder and says read-only', () {
      final block = attachedRootsPromptBlock(roots);
      expect(block, contains('@altro → $other (read-only)'));
      expect(block, contains('cannot write'));
      expect(attachedRootsPromptBlock(const []), isEmpty);
    });
  });

  test('writing is kept only for folders still attached', () {
    final meta = ChatSessionMeta(
      id: 's1',
      title: 'Chat',
      createdAt: DateTime(2026, 12, 3),
      attachedFolders: [other],
      writableFolders: [other],
    );
    final back = ChatSessionMeta.fromJson(meta.toJson());
    expect(back.writableFolders, [other]);
    expect(back.copyWith(attachedFolders: const []).writableFolders, isEmpty);
    expect(
      ChatSessionMeta.fromJson({
        'id': 'x',
        'title': 't',
        'createdAt': '2026-12-03',
        'attachedFolders': [other],
        'writableFolders': [other, '/altrove'],
      }).writableFolders,
      [other],
    );
  });

  test('a session keeps its attached folders through the index', () {
    final meta = ChatSessionMeta(
      id: 's1',
      title: 'Chat',
      createdAt: DateTime(2026, 12, 3),
      attachedFolders: [other, 'relativo'],
    );
    final back = ChatSessionMeta.fromJson(meta.toJson());
    expect(back.attachedFolders, [other]);
    expect(
      ChatSessionMeta.fromJson({
        'id': 'x',
        'title': 't',
        'createdAt': '2026-12-03',
      }).attachedFolders,
      isEmpty,
    );
  });
}
