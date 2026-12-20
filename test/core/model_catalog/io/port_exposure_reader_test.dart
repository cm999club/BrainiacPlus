import 'dart:io';

import 'package:brainiac_plus/core/model_catalog/io/port_exposure_reader.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

const _header =
    '  sl  local_address rem_address   st tx_queue rx_queue tr tm->when '
    'retrnsmt   uid  timeout inode';
const _everywhere =
    '   0: 00000000:1FFC 00000000:0000 0A 00000000:00000000 00:00000000 '
    '00000000  1000        0 4242 1 0000000000000000 100 0 0 10 0';

void main() {
  late Directory proc;

  setUp(() {
    proc = Directory.systemTemp.createTempSync('proc_');
    Directory(p.join(proc.path, 'net')).createSync();
  });

  tearDown(() => proc.deleteSync(recursive: true));

  test('reads net/tcp, even without net/tcp6', () async {
    File(
      p.join(proc.path, 'net', 'tcp'),
    ).writeAsStringSync('$_header\n$_everywhere\n');
    expect(await comfyListensEverywhere(8188, procRoot: proc.path), isTrue);
    expect(await comfyListensEverywhere(8189, procRoot: proc.path), isFalse);
  });

  test('missing files say no', () async {
    expect(await comfyListensEverywhere(8188, procRoot: proc.path), isFalse);
    expect(
      await comfyListensEverywhere(
        8188,
        procRoot: p.join(proc.path, 'nowhere'),
      ),
      isFalse,
    );
  });
}
