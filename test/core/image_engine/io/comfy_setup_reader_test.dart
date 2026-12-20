// readComfySetup (spec 2026-11-23-image-engine-deck, §7.2): what ~/ai says
// of how ComfyUI runs, read from a home of the test's own: this machine's
// compose and start script (fixtures, the user's name taken out), the
// script without its pull, the folders of custom_nodes. Never ~/ai, and
// nothing written: the temp home is the same after every read.
import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/image_engine/io/comfy_setup_reader.dart';
import 'package:flutter_test/flutter_test.dart';

String _fixture(String name) =>
    File('test/fixtures/image_engine/$name').readAsStringSync();

/// A FIFO at [path], made with mkfifo: false where this system cannot.
bool _fifo(String path) {
  try {
    return Process.runSync('mkfifo', [path]).exitCode == 0;
  } on ProcessException {
    return false;
  }
}

/// This machine's start script with its update taken out: the line that
/// pulls ComfyUI's code from GitHub at every start.
String _withoutPull(String script) => [
  for (final line in script.split('\n'))
    if (!line.contains('git -C /comfyui pull')) line,
].join('\n');

void main() {
  late Directory home;

  setUp(() => home = Directory.systemTemp.createTempSync('comfy_setup_'));
  tearDown(() => home.deleteSync(recursive: true));

  void put(String rel, String text) => (File(
    '${home.path}/$rel',
  )..createSync(recursive: true)).writeAsStringSync(text);

  void folder(String rel) =>
      Directory('${home.path}/$rel').createSync(recursive: true);

  /// Every path under the temp home, with its type, size and time: what a
  /// read must leave as it found.
  Map<String, String> snapshot() => {
    for (final e in home.listSync(recursive: true, followLinks: false))
      e.path: () {
        final s = e.statSync();
        return '${s.type} ${s.size} ${s.modified.microsecondsSinceEpoch}';
      }(),
  };

  /// This machine's ~/ai, as far as the card reads it.
  void thisMachine({String? script}) {
    put('ai/compose/comfy.yml', _fixture('comfy.yml'));
    put(
      'ai/scripts/comfyui_entrypoint.sh',
      script ?? _fixture('comfyui_entrypoint.sh'),
    );
    folder('ai/comfyui-app/custom_nodes/ComfyUI-Manager');
    folder('ai/comfyui-app/custom_nodes/ComfyUI-GGUF');
    folder('ai/comfyui-app/custom_nodes/__pycache__');
    put('ai/comfyui-app/custom_nodes/websocket_image_save.py', '# nodo\n');
    put('ai/comfyui-app/custom_nodes/example_node.py.example', '# es.\n');
  }

  group('readComfySetup', () {
    test('this machine: where the images go, the update at every start, '
        'the folders of custom_nodes', () async {
      thisMachine();
      final setup = await readComfySetup(home: home.path);
      expect(setup.outputsPath, '${home.path}/ai/outputs');
      expect(setup.updatesOnStart, isTrue);
      // Folders only: not the files beside them, not Python's cache.
      expect(setup.customNodeFolders, ['ComfyUI-GGUF', 'ComfyUI-Manager']);
    });

    test('a script without the pull does not update ComfyUI', () async {
      thisMachine(script: _withoutPull(_fixture('comfyui_entrypoint.sh')));
      expect((await readComfySetup(home: home.path)).updatesOnStart, isFalse);
    });

    test('the pull only counts when the compose runs that script', () async {
      thisMachine();
      put(
        'ai/compose/comfy.yml',
        _fixture('comfy.yml').replaceFirst(
          'command: ["bash", "/opt/scripts/comfyui_entrypoint.sh"]',
          'command: ["python", "main.py", "--listen", "127.0.0.1"]',
        ),
      );
      expect((await readComfySetup(home: home.path)).updatesOnStart, isFalse);
    });

    test('a pull left in a comment does not count', () async {
      thisMachine(
        script: _fixture(
          'comfyui_entrypoint.sh',
        ).replaceFirst('git -C /comfyui pull', '# git -C /comfyui pull'),
      );
      expect((await readComfySetup(home: home.path)).updatesOnStart, isFalse);
    });

    test('nothing there: the defaults', () async {
      final setup = await readComfySetup(home: home.path);
      expect(setup.updatesOnStart, isFalse);
      expect(setup.outputsPath, isNull);
      expect(setup.customNodeFolders, isEmpty);
    });

    test('each missing file gives its own default', () async {
      thisMachine();
      File('${home.path}/ai/scripts/comfyui_entrypoint.sh').deleteSync();
      final noScript = await readComfySetup(home: home.path);
      expect(noScript.updatesOnStart, isFalse);
      expect(noScript.outputsPath, '${home.path}/ai/outputs');
      expect(noScript.customNodeFolders, ['ComfyUI-GGUF', 'ComfyUI-Manager']);

      File('${home.path}/ai/compose/comfy.yml').deleteSync();
      final noCompose = await readComfySetup(home: home.path);
      expect(noCompose.outputsPath, isNull);
      expect(noCompose.updatesOnStart, isFalse);
      expect(noCompose.customNodeFolders, ['ComfyUI-GGUF', 'ComfyUI-Manager']);
    });

    test('no home, or a relative one: nothing is read', () async {
      expect((await readComfySetup(home: '')).outputsPath, isNull);
      expect((await readComfySetup(home: 'ai')).customNodeFolders, isEmpty);
    });

    test('a link in custom_nodes counts by its name, whatever it leads to: '
        'no target is looked at (ComfyUI loads linked packs too)', () async {
      thisMachine();
      folder('elsewhere/ComfyUI-KJNodes');
      put('elsewhere/notes.txt', 'x');
      Link(
        '${home.path}/ai/comfyui-app/custom_nodes/ComfyUI-KJNodes',
      ).createSync('${home.path}/elsewhere/ComfyUI-KJNodes');
      Link(
        '${home.path}/ai/comfyui-app/custom_nodes/notes',
      ).createSync('${home.path}/elsewhere/notes.txt');
      Link(
        '${home.path}/ai/comfyui-app/custom_nodes/nowhere',
      ).createSync('${home.path}/elsewhere/gone');
      expect((await readComfySetup(home: home.path)).customNodeFolders, [
        'ComfyUI-GGUF',
        'ComfyUI-KJNodes',
        'ComfyUI-Manager',
        'notes',
        'nowhere',
      ]);
    });

    test('custom_nodes that is itself a link: nothing is listed', () async {
      thisMachine();
      folder('elsewhere/custom_nodes/ComfyUI-KJNodes');
      Directory(
        '${home.path}/ai/comfyui-app/custom_nodes',
      ).deleteSync(recursive: true);
      Link(
        '${home.path}/ai/comfyui-app/custom_nodes',
      ).createSync('${home.path}/elsewhere/custom_nodes');
      expect(
        (await readComfySetup(home: home.path)).customNodeFolders,
        isEmpty,
      );
    });

    test(
      'a comfy.yml or a start script that is a link: the defaults',
      () async {
        thisMachine();
        put('elsewhere/comfy.yml', _fixture('comfy.yml'));
        File('${home.path}/ai/compose/comfy.yml').deleteSync();
        Link(
          '${home.path}/ai/compose/comfy.yml',
        ).createSync('${home.path}/elsewhere/comfy.yml');
        final linkedCompose = await readComfySetup(home: home.path);
        expect(linkedCompose.outputsPath, isNull);
        expect(linkedCompose.updatesOnStart, isFalse);

        // The compose a file again: a put would write through the link.
        Link('${home.path}/ai/compose/comfy.yml').deleteSync();
        thisMachine();
        put('elsewhere/start.sh', _fixture('comfyui_entrypoint.sh'));
        File('${home.path}/ai/scripts/comfyui_entrypoint.sh').deleteSync();
        Link(
          '${home.path}/ai/scripts/comfyui_entrypoint.sh',
        ).createSync('${home.path}/elsewhere/start.sh');
        final linkedScript = await readComfySetup(home: home.path);
        expect(linkedScript.updatesOnStart, isFalse);
        expect(linkedScript.outputsPath, '${home.path}/ai/outputs');
      },
    );

    test(
      'a link on the way under ~/ai: the files past it are not read',
      () async {
        thisMachine();
        Directory(
          '${home.path}/ai/compose',
        ).renameSync('${home.path}/compose-real');
        Link('${home.path}/ai/compose').createSync('${home.path}/compose-real');
        final setup = await readComfySetup(home: home.path);
        expect(setup.outputsPath, isNull);
        expect(setup.updatesOnStart, isFalse);
        // The rest of ~/ai is still read.
        expect(setup.customNodeFolders, ['ComfyUI-GGUF', 'ComfyUI-Manager']);
      },
    );

    test('a FIFO in place of comfy.yml, or a script linked to one: the '
        'defaults, without waiting for a writer', () async {
      thisMachine();
      final compose = '${home.path}/ai/compose/comfy.yml';
      File(compose).deleteSync();
      if (!_fifo(compose)) {
        markTestSkipped('mkfifo non c\'è su questa macchina');
        return;
      }
      _fifo('${home.path}/elsewhere-pipe');
      File('${home.path}/ai/scripts/comfyui_entrypoint.sh').deleteSync();
      Link(
        '${home.path}/ai/scripts/comfyui_entrypoint.sh',
      ).createSync('${home.path}/elsewhere-pipe');
      final setup = await readComfySetup(
        home: home.path,
      ).timeout(const Duration(seconds: 5));
      expect(setup.outputsPath, isNull);
      expect(setup.updatesOnStart, isFalse);
      expect(setup.customNodeFolders, ['ComfyUI-GGUF', 'ComfyUI-Manager']);
    }, timeout: const Timeout(Duration(seconds: 20)));

    test('the cap: 256 KB are read, one byte more is not', () async {
      String padded(String text, int size) {
        final pad = size - utf8.encode(text).length - 3;
        return '$text\n#${'x' * pad}\n';
      }

      thisMachine();
      put('ai/compose/comfy.yml', padded(_fixture('comfy.yml'), 256 * 1024));
      expect(
        File('${home.path}/ai/compose/comfy.yml').lengthSync(),
        256 * 1024,
      );
      expect(
        (await readComfySetup(home: home.path)).outputsPath,
        '${home.path}/ai/outputs',
      );

      put(
        'ai/compose/comfy.yml',
        padded(_fixture('comfy.yml'), 256 * 1024 + 1),
      );
      final over = await readComfySetup(home: home.path);
      expect(over.outputsPath, isNull);
      expect(over.updatesOnStart, isFalse);

      // The start script has the same cap.
      put('ai/compose/comfy.yml', _fixture('comfy.yml'));
      put(
        'ai/scripts/comfyui_entrypoint.sh',
        padded(_fixture('comfyui_entrypoint.sh'), 256 * 1024 + 1),
      );
      expect((await readComfySetup(home: home.path)).updatesOnStart, isFalse);
    });

    test('nothing is ever written: the temp home is unchanged', () async {
      thisMachine();
      final before = snapshot();
      await readComfySetup(home: home.path);
      expect(snapshot(), before);
      // Also with nothing there: no folder is made.
      final empty = Directory.systemTemp.createTempSync('comfy_setup_empty_');
      addTearDown(() => empty.deleteSync(recursive: true));
      await readComfySetup(home: empty.path);
      expect(empty.listSync(recursive: true), isEmpty);
    });
  });

  group('composeOutputsPath', () {
    test('the comfy.yml of this machine gives ~/ai/outputs', () {
      expect(
        composeOutputsPath(_fixture('comfy.yml'), home: '/home/tester'),
        '/home/tester/ai/outputs',
      );
    });

    test(r'$HOME, ~, quotes, a mode and a trailing slash', () {
      String? out(String volume) => composeOutputsPath(
        'services:\n  comfyui:\n    volumes:\n      $volume\n',
        home: '/home/tester',
      );
      expect(out(r'- $HOME/out:/comfyui/output'), '/home/tester/out');
      expect(out('- ~/out:/comfyui/output:rw'), '/home/tester/out');
      expect(out(r'- "${HOME}/out:/comfyui/output/"'), '/home/tester/out');
      expect(out("- '/srv/comfy/out:/comfyui/output:z'"), '/srv/comfy/out');
    });

    test('a relative folder is the compose folder\'s', () {
      expect(
        composeOutputsPath(
          'services:\n  comfyui:\n    volumes:\n      - ../outputs:/comfyui/output\n',
          home: '/home/tester',
        ),
        '/home/tester/ai/outputs',
      );
    });

    test('no volume on /comfyui/output, another variable, or a comment: '
        'unknown', () {
      String? out(String volume) => composeOutputsPath(
        'services:\n  comfyui:\n    volumes:\n      $volume\n',
        home: '/home/tester',
      );
      expect(out(r'- ${HOME}/ai/models:/comfyui/models'), isNull);
      expect(out(r'- ${DATA}/out:/comfyui/output'), isNull);
      expect(out(r'- $HOMEDIR/out:/comfyui/output'), isNull);
      expect(out(r'# - ${HOME}/out:/comfyui/output'), isNull);
    });
  });

  group('composeRunsEntrypoint', () {
    test('the command of this machine names the script', () {
      expect(composeRunsEntrypoint(_fixture('comfy.yml')), isTrue);
    });

    test('a command as a block list names it too', () {
      expect(
        composeRunsEntrypoint(
          'services:\n'
          '  comfyui:\n'
          '    command:\n'
          '      - bash\n'
          '      - /opt/scripts/comfyui_entrypoint.sh\n'
          '    restart: unless-stopped\n',
        ),
        isTrue,
      );
    });

    test('the script named only in a comment, or after the command, does '
        'not count', () {
      expect(
        composeRunsEntrypoint(
          'services:\n'
          '  comfyui:\n'
          '    # command: ["bash", "/opt/scripts/comfyui_entrypoint.sh"]\n'
          '    command: ["python", "main.py"]\n'
          '    environment:\n'
          '      - NOTE=comfyui_entrypoint.sh\n',
        ),
        isFalse,
      );
    });
  });
}
