import 'dart:io';
import 'dart:typed_data';

import 'package:brainiac_plus/features/workspace3d/data/capped_read.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory dir;

  setUp(() => dir = Directory.systemTemp.createTempSync('ws3d_capped_'));
  tearDown(() => dir.deleteSync(recursive: true));

  File fileOf(int length) {
    final file = File(p.join(dir.path, 'f.bin'));
    file.writeAsBytesSync(
      Uint8List.fromList(List.generate(length, (i) => i % 251)),
    );
    return file;
  }

  for (final (name, read) in <(String, Future<Uint8List> Function(File, int))>[
    ('readCappedSync', (f, max) async => readCappedSync(f, max)),
    ('readCapped', readCapped),
  ]) {
    group(name, () {
      test('sotto e esattamente al tetto: tutti i byte', () async {
        expect(await read(fileOf(10), 16), fileOf(10).readAsBytesSync());
        final at = fileOf(16);
        expect(await read(at, 16), at.readAsBytesSync());
        expect(await read(fileOf(0), 16), isEmpty);
      });

      test('un byte oltre il tetto: FileTooLargeException, che è una '
          'FormatException', () async {
        await expectLater(
          read(fileOf(17), 16),
          throwsA(
            isA<FileTooLargeException>()
                .having((e) => e.maxBytes, 'maxBytes', 16)
                .having((e) => e.message, 'message', 'più di 16 byte'),
          ),
        );
        await expectLater(
          read(fileOf(17), 16),
          throwsA(isA<FormatException>()),
        );
      });

      test('oltre il tetto di più blocchi di lettura', () async {
        const cap = 2 * 1024 * 1024;
        final at = fileOf(cap);
        expect((await read(at, cap)).length, cap);
        await expectLater(
          read(fileOf(cap + 1), cap),
          throwsA(
            isA<FileTooLargeException>().having(
              (e) => e.message,
              'message',
              'più di 2 MB',
            ),
          ),
        );
      });

      // Un file più lungo di quanto dice la sua lunghezza (come uno che
      // cresce dopo il controllo): conta quello che si legge, non lo stat.
      test(
        'un file che dice di pesare 0 e ne ha di più: si ferma al tetto',
        () async {
          final proc = File('/proc/self/maps');
          expect(proc.lengthSync(), 0);
          await expectLater(
            read(proc, 16),
            throwsA(isA<FileTooLargeException>()),
          );
        },
        skip: Platform.isLinux ? false : 'solo Linux ha /proc',
      );

      // Test di caratterizzazione: la crescita avviene prima della lettura,
      // non durante (una corsa vera non si riproduce in modo affidabile).
      // Fissa che il tetto vale per i byte letti, non per una lunghezza
      // controllata prima, come fa _pickGlb.
      test('un file che cresce dopo il primo controllo: si legge col tetto '
          'del momento', () async {
        final file = fileOf(8);
        expect(file.lengthSync(), lessThanOrEqualTo(16));
        // Cresce tra il controllo della lunghezza e la lettura.
        file.writeAsBytesSync(Uint8List(64), mode: FileMode.append);
        await expectLater(
          read(file, 16),
          throwsA(isA<FileTooLargeException>()),
        );
      });

      test('un file che non c\'è: FileSystemException', () async {
        await expectLater(
          read(File(p.join(dir.path, 'nessuno')), 16),
          throwsA(isA<FileSystemException>()),
        );
      });
    });
  }
}
