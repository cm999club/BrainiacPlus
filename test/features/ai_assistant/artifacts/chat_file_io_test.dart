import 'dart:io';

import 'package:brainiac_plus/core/services/bookkeeping_io.dart';
import 'package:brainiac_plus/features/ai_assistant/artifacts/chat_file_io.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory home;
  final original = appHomeDir;

  setUp(() {
    home = Directory.systemTemp.createTempSync('chatfile_home_');
    appHomeDir = () => home.path;
  });

  tearDown(() {
    appHomeDir = original;
    home.deleteSync(recursive: true);
  });

  group('resolveChatPath', () {
    test('un percorso assoluto resta com\'è, normalizzato', () {
      expect(resolveChatPath('/a/b/../c.dart'), '/a/c.dart');
    });

    test('un relativo si legge dal progetto della chat', () {
      expect(
        resolveChatPath('lib/main.dart', base: '/home/x/proj'),
        '/home/x/proj/lib/main.dart',
      );
    });

    test('senza progetto un relativo non si apre', () {
      expect(resolveChatPath('lib/main.dart'), isNull);
      expect(resolveChatPath('  '), isNull);
    });

    test('un relativo che esce dal progetto non si apre', () {
      expect(resolveChatPath('../../etc/passwd', base: '/home/x/proj'), isNull);
    });
  });

  group('loadChatFile', () {
    test('legge il testo con misura e data', () {
      final f = File('${home.path}/note.md')..writeAsStringSync('# Ciao\n');
      final load = loadChatFile(f.path);
      expect(load, isA<ChatFileText>());
      load as ChatFileText;
      expect(load.text, '# Ciao\n');
      expect(load.bytes, 7);
    });

    test('un file che non c\'è lo dice', () {
      final load = loadChatFile('${home.path}/niente.txt');
      expect((load as ChatFileUnavailable).problem, ChatFileProblem.missing);
    });

    test('un binario non si apre come testo', () {
      final f = File('${home.path}/img.bin')..writeAsBytesSync([1, 0, 2, 3]);
      final load = loadChatFile(f.path);
      expect((load as ChatFileUnavailable).problem, ChatFileProblem.binary);
    });

    test('un file troppo grande dice quanto pesa', () {
      final f = File('${home.path}/big.txt')..writeAsStringSync('x' * 100);
      final load = loadChatFile(f.path, maxBytes: 10);
      load as ChatFileUnavailable;
      expect(load.problem, ChatFileProblem.tooBig);
      expect(load.bytes, 100);
    });

    test('niente dentro ~/.brainiac, nemmeno attraverso un link', () {
      Directory('${home.path}/.brainiac/gateway').createSync(recursive: true);
      final secret = File('${home.path}/.brainiac/gateway/claude-code.token')
        ..writeAsStringSync('bpgw_segreto');
      final link = Link('${home.path}/AGENTS.md')..createSync(secret.path);
      for (final path in [secret.path, link.path]) {
        final load = loadChatFile(path);
        expect(
          (load as ChatFileUnavailable).problem,
          ChatFileProblem.refused,
          reason: path,
        );
      }
    });
  });

  group('saveChatFile', () {
    test('scrive e dice la nuova data', () {
      final f = File('${home.path}/a.txt')..writeAsStringSync('uno');
      final read = loadChatFile(f.path) as ChatFileText;
      final r = saveChatFile(f.path, 'due', readAt: read.modified);
      expect(r.outcome, ChatFileSaveOutcome.saved);
      expect(f.readAsStringSync(), 'due');
      expect(r.modified, isNotNull);
    });

    test('non scrive sopra un cambiamento fatto da altri, salvo conferma', () {
      final f = File('${home.path}/a.txt')..writeAsStringSync('uno');
      final read = loadChatFile(f.path) as ChatFileText;
      // Qualcuno (l'agente, un editor) lo cambia dopo.
      f.writeAsStringSync('dell\'agente');
      f.setLastModifiedSync(read.modified.add(const Duration(seconds: 5)));
      final r = saveChatFile(f.path, 'mio', readAt: read.modified);
      expect(r.outcome, ChatFileSaveOutcome.changedOnDisk);
      expect(f.readAsStringSync(), 'dell\'agente');
      final forced = saveChatFile(
        f.path,
        'mio',
        readAt: read.modified,
        overwrite: true,
      );
      expect(forced.outcome, ChatFileSaveOutcome.saved);
      expect(f.readAsStringSync(), 'mio');
    });

    test('mai dentro ~/.brainiac', () {
      Directory('${home.path}/.brainiac').createSync();
      final f = File('${home.path}/.brainiac/approvals.json')
        ..writeAsStringSync('{}');
      final r = saveChatFile(f.path, '{"x":1}');
      expect(r.outcome, ChatFileSaveOutcome.refused);
      expect(f.readAsStringSync(), '{}');
    });
  });

  test('humanBytes e languageOfPath', () {
    expect(humanBytes(512), '512 B');
    expect(humanBytes(2048), '2,0 KB');
    expect(languageOfPath('/x/README.md'), 'md');
    expect(languageOfPath('/x/a.py'), 'python');
    expect(languageOfPath('/x/Makefile'), isNull);
  });
}
