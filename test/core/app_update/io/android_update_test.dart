import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/app_update/app_update.dart';
import 'package:brainiac_plus/core/app_update/app_update_controller.dart';
import 'package:brainiac_plus/core/app_update/io/android_update.dart';
import 'package:brainiac_plus/core/app_update/io/app_updater.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Android finto: [refusal] è il codice con cui risponde.
class _Installer implements ApkInstaller {
  String? checkRefusal;
  String? installRefusal;
  final calls = <String>[];

  @override
  Future<bool> canInstall() async => true;

  @override
  Future<void> openInstallSettings() async {}

  @override
  Future<void> check(String path) async {
    calls.add('check');
    expect(File(path).readAsStringSync(), 'apk nuovo');
    if (checkRefusal case final code?) throw PlatformException(code: code);
  }

  @override
  Future<void> install(String path) async {
    calls.add('install');
    if (installRefusal case final code?) throw PlatformException(code: code);
  }
}

void main() {
  const asset = 'brainiac-plus-android-arm64.apk';
  late Directory cache;
  late HttpServer server;
  late _Installer installer;
  late AppUpdateController controller;
  late String sums;

  setUp(() async {
    cache = await Directory.systemTemp.createTemp('upd-apk');
    installer = _Installer();
    sums = '${sha256.convert(utf8.encode('apk nuovo'))}  $asset\n';
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((req) async {
      final path = req.uri.path;
      if (path.startsWith('/repos/')) {
        req.response.write(
          jsonEncode([
            {
              'tag_name': 'v2.2.2-beta.12',
              'prerelease': true,
              'body': 'Testo\n- una\n- due',
              'assets': [
                {'name': asset, 'size': 9},
                {'name': kSha256SumsAsset, 'size': 1},
              ],
            },
          ]),
        );
      } else {
        req.response.write(
          path.endsWith(kSha256SumsAsset) ? sums : 'apk nuovo',
        );
      }
      await req.response.close();
    });
    controller = AppUpdateController(
      backend: AndroidUpdateBackend(
        installer: installer,
        cacheDir: () async => cache,
        updater: (home) => AppUpdater(
          kind: InstallKind.androidApk,
          home: home,
          executable: '',
          currentVersion: '2.2.2-beta.10',
          route: (url) => Uri.parse(
            'http://127.0.0.1:${server.port}${url.path}?${url.query}',
          ),
        ),
      ),
      currentVersion: '2.2.2-beta.10',
      kind: InstallKind.androidApk,
    );
  });

  tearDown(() async {
    controller.dispose();
    await server.close(force: true);
    await cache.delete(recursive: true);
  });

  test('trova la beta con l\'APK, la controlla e la installa', () async {
    await controller.check();
    expect(controller.value.release?.tag, 'v2.2.2-beta.12');
    expect(controller.value.release?.changes, ['una', 'due']);
    expect(controller.value.release?.downloadBytes, 9);
    expect(await controller.apply(), isTrue);
    expect(installer.calls, ['check', 'install']);
  });

  test('un\'impronta diversa non arriva mai ad Android', () async {
    sums = '${'0' * 64}  $asset\n';
    await controller.check();
    expect(await controller.apply(), isFalse);
    expect(controller.value.phase, UpdatePhase.failed);
    expect(installer.calls, isEmpty);
  });

  test('un\'altra firma si ferma prima dell\'installazione', () async {
    installer.checkRefusal = 'signature';
    await controller.check();
    expect(await controller.apply(), isFalse);
    expect(controller.value.error, contains('altra chiave'));
    expect(installer.calls, ['check']);
  });

  test('annullare la conferma lascia l\'offerta, senza errore', () async {
    installer.installRefusal = 'aborted';
    await controller.check();
    expect(await controller.apply(), isFalse);
    expect(controller.value.phase, UpdatePhase.available);
    expect(controller.value.error, isNull);
  });

  test('l\'APK di un aggiornamento già fatto si toglie dalla cache', () async {
    final old = File('${cache.path}/.brainiac/updates/v2.2.2-beta.9/$asset')
      ..createSync(recursive: true);
    await controller.check();
    expect(old.existsSync(), isFalse);
  });
}
