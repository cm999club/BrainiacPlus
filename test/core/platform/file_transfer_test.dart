import 'dart:io';

import 'package:brainiac_plus/core/platform/file_transfer.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const _files = MethodChannel('brainiac/files');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_files, null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null);
  });

  test('copyPath puts the path on the clipboard as text', () async {
    final sent = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          sent.add(call);
          return null;
        });
    await FileTransfer.copyPath('/home/u/progetto/assets/logo.png');
    final clip = sent.singleWhere((c) => c.method == 'Clipboard.setData');
    expect((clip.arguments as Map)['text'], '/home/u/progetto/assets/logo.png');
  });

  test(
    'without the native runner the file calls answer false, never throw',
    () async {
      // Nessun gestore sul canale: su ogni sistema è il caso «runner assente».
      expect(await FileTransfer.copyFiles(['/tmp/a.png']), isFalse);
      expect(await FileTransfer.startDrag('/tmp/a.png'), isFalse);
    },
  );

  test('a refused native call answers false', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_files, (call) async {
          throw PlatformException(code: 'clipboard', message: 'no');
        });
    expect(await FileTransfer.copyFiles(['/tmp/a.png']), isFalse);
  });

  test(
    'copyFiles sends every path to copyFileUris on the files channel',
    () async {
      final sent = <MethodCall>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(_files, (call) async {
            sent.add(call);
            return true;
          });
      final ok = await FileTransfer.copyFiles(['/a/x.png', '/a/y.mp4']);
      expect(ok, isTrue);
      expect(sent.single.method, 'copyFileUris');
      expect((sent.single.arguments as Map)['paths'], ['/a/x.png', '/a/y.mp4']);
    },
    skip: !Platform.isLinux ? 'the files channel exists on Linux only' : null,
  );

  test('startDrag sends the absolute path on the files channel', () async {
    final sent = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_files, (call) async {
          sent.add(call);
          return true;
        });
    expect(await FileTransfer.startDrag('/a/x.png'), isTrue);
    expect(sent.single.method, 'startFileDrag');
    expect((sent.single.arguments as Map)['path'], '/a/x.png');
  }, skip: !Platform.isLinux ? 'the files channel exists on Linux only' : null);
}
