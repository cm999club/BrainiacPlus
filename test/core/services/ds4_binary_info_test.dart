import 'dart:io';

import 'package:brainiac_plus/core/services/ds4_binary_info.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory dir;
  late File binary;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('ds4_bin_test');
    binary = File('${dir.path}/ds4-server')
      ..writeAsBytesSync(List.filled(2048, 0));
  });
  tearDown(() {
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });

  Ds4BinaryReader reader({List<String> running = const []}) =>
      Ds4BinaryReader(binaryPath: binary.path, runningExePaths: () => running);

  test('binario assente: lo dice, non inventa una dimensione', () {
    binary.deleteSync();
    final info = reader().read();

    expect(info.exists, isFalse);
    expect(info.label, contains('Nessun binario'));
    expect(info.warning, isNull);
  });

  test('binario presente e non in esecuzione: dimensione e data, nessun '
      'avvertimento', () {
    final info = reader().read();

    expect(info.exists, isTrue);
    expect(info.running, isFalse);
    expect(info.label, contains('MB'));
    expect(info.warning, isNull);
  });

  // I MB col punto, accanto ai GB con la virgola del resto della scheda.
  test('la dimensione ha la virgola decimale', () {
    final info = Ds4BinaryInfo(
      path: '/x/ds4-server',
      exists: true,
      sizeBytes: 9332000,
      modified: null,
      running: false,
      runningReplaced: false,
    );

    expect(info.label, startsWith('8,9 MB'));
  });

  test('processo vivo dallo stesso binario: in esecuzione, tutto in '
      'ordine', () {
    final info = reader(running: [binary.path]).read();

    expect(info.running, isTrue);
    expect(info.runningReplaced, isFalse);
    expect(info.warning, isNull);
  });

  test('REGRESSIONE (16 set): processo vivo da un binario sostituito — '
      '/proc dice «(deleted)» — va detto, perché al riavvio parte un '
      'altro binario', () {
    final info = reader(running: ['${binary.path} (deleted)']).read();

    expect(info.running, isTrue);
    expect(info.runningReplaced, isTrue);
    expect(info.warning, contains('Riavvialo'));
  });

  test('altri processi non c\'entrano', () {
    final info = reader(running: ['/usr/bin/bash', '/usr/bin/ollama']).read();

    expect(info.running, isFalse);
    expect(info.warning, isNull);
  });
}
