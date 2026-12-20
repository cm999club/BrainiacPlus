import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/features/ai_assistant/research/project_research_link.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory tmp;
  const service = ProjectResearchLinkService();

  setUp(() => tmp = Directory.systemTemp.createTempSync('research-link'));
  tearDown(() => tmp.deleteSync(recursive: true));

  File file() => File('${tmp.path}/.brainiac/research.json');

  const link = ResearchLink(
    notebookId: 'nb-1',
    notebookTitle: 'BrainiacPlus · app',
  );

  test('a project with no file is not linked', () {
    expect(service.read(tmp.path), isNull);
  });

  test('save writes {notebookId, notebookTitle} and read gives it back', () {
    expect(service.save(tmp.path, link), isTrue);

    expect(jsonDecode(file().readAsStringSync()), {
      'notebookId': 'nb-1',
      'notebookTitle': 'BrainiacPlus · app',
    });
    final back = service.read(tmp.path)!;
    expect(back.notebookId, 'nb-1');
    expect(back.notebookTitle, 'BrainiacPlus · app');
  });

  test('linking again replaces the link', () {
    service.save(tmp.path, link);
    service.save(
      tmp.path,
      const ResearchLink(notebookId: 'nb-2', notebookTitle: 'Altro'),
    );

    expect(service.read(tmp.path)!.notebookId, 'nb-2');
  });

  test('a corrupt file reads as not linked and is left alone', () {
    file().createSync(recursive: true);
    file().writeAsStringSync('{not json');

    expect(service.read(tmp.path), isNull);
    expect(file().readAsStringSync(), '{not json');
  });

  test('a file without a notebook id reads as not linked', () {
    file().createSync(recursive: true);
    file().writeAsStringSync('{"notebookTitle": "x"}');
    expect(service.read(tmp.path), isNull);

    file().writeAsStringSync('{"notebookId": "", "notebookTitle": "x"}');
    expect(service.read(tmp.path), isNull);

    file().writeAsStringSync('["nb-1"]');
    expect(service.read(tmp.path), isNull);
  });

  test('an id that is not a notebook id reads as not linked, whatever the '
      'file says', () {
    file().createSync(recursive: true);
    for (final bad in [
      '--profile=x',
      '-n',
      'nb 1',
      'nb;rm',
      '../x',
      'a' * 129,
    ]) {
      file().writeAsStringSync(
        jsonEncode({'notebookId': bad, 'notebookTitle': 'x'}),
      );
      expect(service.read(tmp.path), isNull, reason: bad);
    }
    file().writeAsStringSync(
      jsonEncode({
        'notebookId': '11111111-1111-4111-8111-111111111111',
        'notebookTitle': 'x',
      }),
    );
    expect(
      service.read(tmp.path)!.notebookId,
      '11111111-1111-4111-8111-111111111111',
    );
  });

  test('save refuses an id that is not one', () {
    expect(
      service.save(
        tmp.path,
        const ResearchLink(notebookId: '--profile=x', notebookTitle: 't'),
      ),
      isFalse,
    );
    expect(file().existsSync(), isFalse);
  });

  test('a missing title is an empty one', () {
    file().createSync(recursive: true);
    file().writeAsStringSync('{"notebookId": "nb-1"}');

    expect(service.read(tmp.path)!.notebookTitle, '');
  });

  test('clear removes the link, and is fine when there is none', () {
    service.save(tmp.path, link);

    expect(service.clear(tmp.path), isTrue);
    expect(file().existsSync(), isFalse);
    expect(service.read(tmp.path), isNull);
    expect(service.clear(tmp.path), isTrue);
  });

  group('the last research run', () {
    const run = {
      'kind': 'noSources',
      'message':
          'Nessuna fonte utile: 1 ricerca, 0 risultati, 0 pagine '
          'lette, 0 note',
    };

    test('is recorded beside the link, which stays as it is', () {
      service.save(tmp.path, link);
      expect(service.recordRun(tmp.path, run), isTrue);

      expect(jsonDecode(file().readAsStringSync()), {
        'notebookId': 'nb-1',
        'notebookTitle': 'BrainiacPlus · app',
        'lastRun': run,
      });
      expect(service.read(tmp.path)!.notebookId, 'nb-1');
      expect(service.lastRun(tmp.path), run);
    });

    test('on a project that is not linked it does not link it', () {
      expect(service.recordRun(tmp.path, run), isTrue);
      expect(jsonDecode(file().readAsStringSync()), {'lastRun': run});
      expect(service.read(tmp.path), isNull);
    });

    test('a new run replaces the last one', () {
      service.recordRun(tmp.path, run);
      service.recordRun(tmp.path, const {'kind': 'proposed'});
      expect(service.lastRun(tmp.path), {'kind': 'proposed'});
    });

    test('linking keeps it', () {
      service.recordRun(tmp.path, run);
      service.save(tmp.path, link);
      expect(service.lastRun(tmp.path), run);
    });

    test('unlinking keeps it, and the project reads as not linked', () {
      service.save(tmp.path, link);
      service.recordRun(tmp.path, run);
      expect(service.clear(tmp.path), isTrue);
      expect(jsonDecode(file().readAsStringSync()), {'lastRun': run});
      expect(service.read(tmp.path), isNull);
    });

    test('a corrupt file is left alone', () {
      file().createSync(recursive: true);
      file().writeAsStringSync('{not json');
      expect(service.recordRun(tmp.path, run), isFalse);
      expect(file().readAsStringSync(), '{not json');
      expect(service.lastRun(tmp.path), isNull);
    });

    test('a project folder that does not exist is not made', () {
      final gone = '${tmp.path}/gone';
      expect(service.recordRun(gone, run), isFalse);
      expect(Directory(gone).existsSync(), isFalse);
    });
  });

  test('save reports a write that failed', () {
    // A file where the project folder should be: .brainiac cannot be made.
    final blocker = File('${tmp.path}/not-a-folder')..writeAsStringSync('x');

    expect(service.save('${blocker.path}/project', link), isFalse);
  });
}
