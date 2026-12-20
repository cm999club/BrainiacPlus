import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/features/ai_assistant/vault/vault_fingerprint.dart';
import 'package:brainiac_plus/features/ai_assistant/vault/vault_manifest.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

// F6 spec §8.1, §8.3 and §16 commit 5: the manifest proves what the app
// wrote, with three fingerprints per file; it is saved atomically, so an
// interrupted save leaves the old one whole; the journal records every
// write before its rename, so an interrupted export is picked up again.

late Directory root;

VaultManifest sample() => VaultManifest(
  memory: '/home/utente/.brainiac/knowledge_graph.json',
  preseeded: true,
  createdAt: DateTime.utc(2026, 10, 19, 9, 30),
  exportedAt: DateTime.utc(2026, 10, 19, 9, 31, 12),
  dirs: const ['esecuzioni', 'esecuzioni/2026-10', 'codice', 'codice/rete7'],
  scans: const {'/home/utente/agent_workspace/rete7': 47},
  entries: {
    'esecuzioni/2026-10/2026-10-11 18.12 rete7.md': entry(
      'run',
      'task:1791735173214',
      'a',
    ),
    'codice/rete7/lib/main.dart.md': entry(
      'file',
      'file:/home/utente/agent_workspace/rete7/lib/main.dart',
      'b',
      touched: true,
    ),
    'riepiloghi/2026-10-13.md': entry(
      'recap',
      'recap:2026-10-13',
      'c',
      runs: const ['task:1791842512345', 'task:1791842599999'],
    ),
    'progetti/vecchio.md': entry(
      'project',
      'project:/home/utente/vecchio',
      'd',
      gone: true,
    ),
  },
);

VaultEntry entry(
  String kind,
  String source,
  String seed, {
  bool gone = false,
  bool? touched,
  List<String>? runs,
}) => VaultEntry(
  kind: kind,
  source: source,
  raw: sha256Hex(utf8.encode('raw $seed')),
  content: sha256Hex(utf8.encode('content $seed')),
  own: sha256Hex(utf8.encode('own $seed')),
  gone: gone,
  touched: touched,
  runs: runs,
);

File manifestFile() =>
    File(p.join(root.path, '.brainiac-vault', 'manifest.json'));

void writeManifestText(String text) {
  manifestFile()
    ..parent.createSync(recursive: true)
    ..writeAsStringSync(text);
}

void main() {
  setUp(() {
    root = Directory.systemTemp.createTempSync('vault_manifest_test_');
  });
  tearDown(() => root.deleteSync(recursive: true));

  group('the manifest', () {
    test('round-trips through JSON', () {
      final m = sample();
      final again = VaultManifest.fromJson(
        jsonDecode(jsonEncode(m.toJson())) as Map<String, Object?>,
      );
      expect(jsonEncode(again.toJson()), jsonEncode(m.toJson()));
      expect(again.entries['riepiloghi/2026-10-13.md']!.runs, [
        'task:1791842512345',
        'task:1791842599999',
      ]);
      expect(again.entries['codice/rete7/lib/main.dart.md']!.touched, isTrue);
      expect(again.entries['progetti/vecchio.md']!.gone, isTrue);
      expect(again.scans['/home/utente/agent_workspace/rete7'], 47);
    });

    test('saved and read back, with the format of §8.1', () {
      saveVaultManifest(root.path, sample());
      final read = readVaultManifest(root.path);
      expect(read, isA<ManifestLoaded>());
      final m = (read as ManifestLoaded).manifest;
      expect(jsonEncode(m.toJson()), jsonEncode(sample().toJson()));
      final json = jsonDecode(manifestFile().readAsStringSync()) as Map;
      expect(json.keys.first, 'schema');
      expect(json['schema'], 1);
      expect(json['scans'], {
        '/home/utente/agent_workspace/rete7': {'files': 47},
      });
      final run =
          (json['entries']
              as Map)['esecuzioni/2026-10/2026-10-11 18.12 rete7.md'];
      expect(run, {
        'kind': 'run',
        'source': 'task:1791735173214',
        'raw': sha256Hex(utf8.encode('raw a')),
        'content': sha256Hex(utf8.encode('content a')),
        'own': sha256Hex(utf8.encode('own a')),
        'gone': false,
      });
      expect(json['createdAt'], '2026-10-19T09:30:00.000Z');
    });

    test('the same manifest saves to the same bytes', () {
      saveVaultManifest(root.path, sample());
      final first = manifestFile().readAsStringSync();
      saveVaultManifest(root.path, sample());
      expect(manifestFile().readAsStringSync(), first);
    });

    test('the code layer\'s verdicts: saved by path, without files when '
        'the scan failed; a manifest without them (the F6 as shipped) has '
        'none and writes none', () {
      const rete7 = '/home/utente/agent_workspace/rete7';
      const bp = '/home/utente/sviluppo/bp';
      final m = sample().copyWith(
        verdicts: const {
          bp: VaultCodeVerdict(inVault: false),
          rete7: VaultCodeVerdict(inVault: false, files: 2341),
        },
      );
      saveVaultManifest(root.path, m);
      final json = jsonDecode(manifestFile().readAsStringSync()) as Map;
      expect(json['verdicts'], {
        rete7: {'inVault': false, 'files': 2341},
        bp: {'inVault': false},
      });
      expect((json['verdicts'] as Map).keys, [rete7, bp]);
      final again = (readVaultManifest(root.path) as ManifestLoaded).manifest;
      expect(again.verdicts, m.verdicts);
      expect(again.copyWith(scans: const {}).verdicts, m.verdicts);

      saveVaultManifest(root.path, sample());
      final shipped = jsonDecode(manifestFile().readAsStringSync()) as Map;
      expect(shipped.containsKey('verdicts'), isFalse);
      expect(
        (readVaultManifest(root.path) as ManifestLoaded).manifest.verdicts,
        isEmpty,
      );

      for (final bad in <Object>[
        [],
        {rete7: true},
        {
          rete7: {'files': 3},
        },
        {
          rete7: {'inVault': 'sì'},
        },
        {
          rete7: {'inVault': true, 'files': '3'},
        },
      ]) {
        writeManifestText(jsonEncode(sample().toJson()..['verdicts'] = bad));
        expect(
          readVaultManifest(root.path),
          isA<ManifestUnreadable>(),
          reason: '$bad',
        );
      }
    });

    test('the version of its fingerprints: this build\'s when new, 1 when '
        'a manifest has none (the F6 as shipped); an entry an older one '
        'computed says so, and loses it with new fingerprints', () {
      expect(sample().fingerprints, vaultFingerprintVersion);
      saveVaultManifest(root.path, sample());
      final json = jsonDecode(manifestFile().readAsStringSync()) as Map;
      expect(json['fingerprints'], vaultFingerprintVersion);

      final shipped = sample().toJson()..remove('fingerprints');
      writeManifestText(jsonEncode(shipped));
      final old = (readVaultManifest(root.path) as ManifestLoaded).manifest;
      expect(old.fingerprints, 1);

      const path = 'esecuzioni/2026-10/2026-10-11 18.12 rete7.md';
      final marked = old.copyWith(
        entries: {
          ...old.entries,
          path: old.entries[path]!.copyWith(ownVersion: 1),
        },
      );
      saveVaultManifest(root.path, marked);
      final saved = jsonDecode(manifestFile().readAsStringSync()) as Map;
      expect(saved['fingerprints'], 1);
      expect((saved['entries'] as Map)[path]['ownVersion'], 1);
      expect(
        (saved['entries'] as Map)['riepiloghi/2026-10-13.md'],
        isNot(contains('ownVersion')),
      );
      final again = (readVaultManifest(root.path) as ManifestLoaded).manifest;
      final e = again.entries[path]!;
      expect(e.ownVersion, 1);
      expect(e.copyWith(gone: true).ownVersion, 1);
      expect(
        e.copyWith(fingerprints: fingerprintText('a.md', 'x')).ownVersion,
        isNull,
      );

      for (final bad in [0, -1, '2', 1.5]) {
        writeManifestText(
          jsonEncode(sample().toJson()..['fingerprints'] = bad),
        );
        expect(
          readVaultManifest(root.path),
          isA<ManifestUnreadable>(),
          reason: '$bad',
        );
      }
    });

    test('an entry takes new fingerprints and keeps the rest', () {
      final e = entry('file', 'file:/p/a.dart', 'x', touched: true);
      final f = fingerprintText('a.md', 'nuovo');
      final next = e.copyWith(fingerprints: f, gone: true);
      expect(next.fingerprints, f);
      expect(next.gone, isTrue);
      expect(next.touched, isTrue);
      expect(next.kind, 'file');
      expect(next.source, 'file:/p/a.dart');
    });

    test('missing is not unreadable', () {
      expect(readVaultManifest(root.path), isA<ManifestMissing>());
    });

    test('an unknown schema is unreadable, never an exception', () {
      final json = sample().toJson()..['schema'] = 2;
      writeManifestText(jsonEncode(json));
      final read = readVaultManifest(root.path);
      expect(read, isA<ManifestUnreadable>());
      expect((read as ManifestUnreadable).reason, contains('2'));
    });

    test('anything else that does not read is unreadable too', () {
      final bad = <String>[
        '',
        '{',
        '[]',
        'null',
        '{"schema": 1}',
        jsonEncode(sample().toJson()..['entries'] = []),
        jsonEncode(sample().toJson()..['createdAt'] = 'ieri'),
        jsonEncode(
          sample().toJson()
            ..['entries'] = {
              'a.md': {'kind': 'boh', 'source': 'x', 'raw': 'r'},
            },
        ),
        jsonEncode(
          sample().toJson()
            ..['entries'] = {
              'a.md': {
                'kind': 'run',
                'source': 'task:1',
                'raw': 'r',
                'content': 'c',
                'own': 'o',
                'gone': 'no',
              },
            },
        ),
      ];
      for (final text in bad) {
        writeManifestText(text);
        expect(
          readVaultManifest(root.path),
          isA<ManifestUnreadable>(),
          reason: text,
        );
      }
      // Not even a file.
      manifestFile().deleteSync();
      Directory(manifestFile().path).createSync();
      expect(readVaultManifest(root.path), isA<ManifestUnreadable>());
    });

    test('an interrupted save keeps the old manifest whole', () {
      saveVaultManifest(root.path, sample());
      final before = manifestFile().readAsStringSync();
      final next = sample().copyWith(
        exportedAt: DateTime.utc(2026, 10, 20),
        entries: const {},
      );
      expect(
        () => saveVaultManifest(
          root.path,
          next,
          beforeRename: () => throw const FileSystemException('crash'),
        ),
        throwsA(isA<FileSystemException>()),
      );
      expect(manifestFile().readAsStringSync(), before);
      final read = readVaultManifest(root.path) as ManifestLoaded;
      expect(read.manifest.entries, hasLength(4));
      // The half-written copy is left in tmp/, where the next export
      // empties it; it is never read as the manifest.
      final tmp = Directory(p.join(root.path, '.brainiac-vault', 'tmp'));
      expect(tmp.listSync(), isNotEmpty);
    });

    test('the app\'s records: the manifest, or — lost — the journal or tmp/; '
        'not the copies in backup/ alone, nor a folder of the user\'s', () {
      final vault = root.path;
      final hidden = p.join(vault, vaultHiddenDir);
      expect(holdsVaultRecords(vault), isFalse);
      Directory(p.join(vault, '.obsidian')).createSync();
      Directory(
        p.join(hidden, 'backup', '2026-10-19 10.00'),
      ).createSync(recursive: true);
      expect(holdsVaultRecords(vault), isFalse);

      saveVaultManifest(vault, sample());
      expect(holdsVaultRecords(vault), isTrue);
      writeManifestText('{"schema": 99}');
      expect(holdsVaultRecords(vault), isTrue, reason: 'unreadable');

      manifestFile().deleteSync();
      Directory(vaultTmpDir(vault)).deleteSync(recursive: true);
      VaultJournal(vault).truncate();
      expect(holdsVaultRecords(vault), isTrue, reason: 'the journal');
      File(VaultJournal(vault).path).deleteSync();
      Directory(vaultTmpDir(vault)).createSync();
      expect(holdsVaultRecords(vault), isTrue, reason: 'tmp/');
    });

    test('a torn copy in tmp/ is never taken for the manifest', () {
      saveVaultManifest(root.path, sample());
      final tmp = Directory(p.join(root.path, '.brainiac-vault', 'tmp'))
        ..createSync(recursive: true);
      File(p.join(tmp.path, 'manifest.json')).writeAsStringSync('{"sche');
      final read = readVaultManifest(root.path);
      expect(read, isA<ManifestLoaded>());
    });
  });

  group('the journal', () {
    VaultJournalEntry line(String path, String text, {String kind = 'run'}) {
      final f = fingerprintText(path, text);
      return VaultJournalEntry(
        path: path,
        kind: kind,
        source: 'task:$path',
        raw: f.raw,
        content: f.content,
        own: f.own,
      );
    }

    void put(String path, String text) {
      File(p.join(root.path, path))
        ..parent.createSync(recursive: true)
        ..writeAsStringSync(text);
    }

    test('lines are appended one per write, each whole', () {
      final journal = VaultJournal(root.path);
      journal.append(line('a.md', 'A'));
      journal.append(line('b.md', 'B'));
      final file = File(journal.path);
      final text = file.readAsStringSync();
      expect(text.endsWith('\n'), isTrue);
      final lines = const LineSplitter().convert(text);
      expect(lines, hasLength(2));
      for (final l in lines) {
        expect(jsonDecode(l), isA<Map<String, dynamic>>());
      }
      expect(journal.read().map((e) => e.path), ['a.md', 'b.md']);
    });

    test('a torn last line is skipped, the others read', () {
      final journal = VaultJournal(root.path);
      journal.append(line('a.md', 'A'));
      File(
        journal.path,
      ).writeAsStringSync('{"path":"b.md","ra', mode: FileMode.append);
      expect(journal.read().map((e) => e.path), ['a.md']);
    });

    test('a last line torn inside a letter that is not ASCII («à») is '
        'skipped too: the whole lines before it read', () {
      final journal = VaultJournal(root.path);
      journal.append(line('progetti/Città.md', 'A'));
      File(journal.path).writeAsBytesSync([
        ...utf8.encode('{"path":"progetti/Citt'),
        0xC3,
      ], mode: FileMode.append);
      expect(journal.read().map((e) => e.path), ['progetti/Città.md']);
    });

    test('a line appended after a torn one starts a line of its own: the '
        'torn tail never swallows it', () {
      final journal = VaultJournal(root.path);
      File(journal.path)
        ..parent.createSync(recursive: true)
        ..writeAsStringSync('{"path":"a.md","ra');
      journal.append(line('b.md', 'B'));
      journal.append(line('c.md', 'C'));
      expect(journal.read().map((e) => e.path), ['b.md', 'c.md']);
      expect(
        File(journal.path).readAsStringSync().split('\n'),
        hasLength(4),
        reason: 'the torn line, b, c and the end',
      );
    });

    test('replayed: a write whose file still has its bytes enters the '
        'manifest; one changed since does not', () {
      final journal = VaultJournal(root.path);
      final a = line('esecuzioni/a.md', 'A');
      final b = line('esecuzioni/b.md', 'B');
      final c = line('esecuzioni/c.md', 'C', kind: 'file');
      journal
        ..append(a)
        ..append(b)
        ..append(c);
      put('esecuzioni/a.md', 'A');
      put('esecuzioni/b.md', 'B cambiato dopo');
      put('esecuzioni/c.md', 'C');
      final base = sample().copyWith(
        entries: {
          'esecuzioni/c.md': entry(
            'file',
            'task:esecuzioni/c.md',
            'old',
            touched: true,
          ),
        },
      );
      final replayed = replayJournal(
        base,
        journal.read(),
        rawOnDisk: (path) => rawOfVaultFile(root.path, path),
      );
      expect(replayed.entries.keys, containsAll(['esecuzioni/a.md']));
      expect(replayed.entries.containsKey('esecuzioni/b.md'), isFalse);
      expect(replayed.entries['esecuzioni/a.md']!.raw, a.raw);
      expect(replayed.entries['esecuzioni/a.md']!.own, a.own);
      expect(replayed.entries['esecuzioni/a.md']!.gone, isFalse);
      // An entry it replaces keeps what the journal does not say.
      expect(replayed.entries['esecuzioni/c.md']!.raw, c.raw);
      expect(replayed.entries['esecuzioni/c.md']!.touched, isTrue);
    });

    test('the last line about a path wins', () {
      final journal = VaultJournal(root.path);
      journal
        ..append(line('a.md', 'uno'))
        ..append(line('a.md', 'due'));
      put('a.md', 'due');
      final replayed = replayJournal(
        sample().copyWith(entries: const {}),
        journal.read(),
        rawOnDisk: (path) => rawOfVaultFile(root.path, path),
      );
      expect(replayed.entries['a.md']!.raw, fingerprintText('a.md', 'due').raw);
    });

    test('truncated: nothing left to replay', () {
      final journal = VaultJournal(root.path);
      journal.append(line('a.md', 'A'));
      journal.truncate();
      expect(journal.read(), isEmpty);
      expect(File(journal.path).lengthSync(), 0);
    });

    test('a journal that is not there reads empty', () {
      expect(VaultJournal(root.path).read(), isEmpty);
    });

    test('rawOfVaultFile: the bytes\' SHA-256, or null', () {
      put('x.md', 'abc');
      expect(
        rawOfVaultFile(root.path, 'x.md'),
        'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad',
      );
      expect(rawOfVaultFile(root.path, 'nessuno.md'), isNull);
    });
  });
}
