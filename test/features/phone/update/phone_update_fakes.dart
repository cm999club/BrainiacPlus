import 'dart:async';
import 'dart:io';

import 'package:brainiac_plus/core/app_update/app_update.dart';
import 'package:brainiac_plus/core/app_update/app_update_controller.dart';
import 'package:brainiac_plus/core/app_update/io/android_update.dart';
import 'package:brainiac_plus/core/app_update/main_news.dart';
import 'package:brainiac_plus/features/phone/update/phone_update_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

const kFakeRelease = AppRelease(
  'v2.2.2-beta.48',
  downloadBytes: 83600000,
  changes: [
    'La chat del telefono mostra gli stessi box del computer',
    'Le domande dell’agente arrivano una alla volta',
    'Nuova sezione «Modelli»',
    'Le tabelle larghe si aprono a tutto schermo',
  ],
);

class FakeUpdateBackend implements UpdateBackend {
  FakeUpdateBackend({this.release, this.failure});

  AppRelease? release;
  Exception? failure;

  /// Tiene fermo lo scaricamento a [progress].
  Completer<File>? gate;
  double progress = 0.42;

  /// Tiene ferma l'installazione.
  Completer<void>? installGate;
  int checks = 0;
  int downloads = 0;

  @override
  Future<AppRelease?> latest(UpdateChannel channel) async {
    checks++;
    return release;
  }

  @override
  Future<MainNews?> mainNews(List<String> bases) async => null;

  @override
  Future<File> download(
    AppRelease release, {
    void Function(double? progress)? onProgress,
    bool Function()? isCancelled,
  }) {
    downloads++;
    onProgress?.call(progress);
    if (failure case final f?) return Future.error(f);
    return gate?.future ?? Future.value(File('nuovo.apk'));
  }

  @override
  Future<void> verify(AppRelease release, File file) async {}

  @override
  Future<void> install(AppRelease release, File file) =>
      installGate?.future ?? Future.value();

  @override
  Future<void> relaunchAfterExit() async {}
}

class FakeApkInstaller implements ApkInstaller {
  FakeApkInstaller({this.allowed = true});

  bool allowed;
  int settingsOpened = 0;

  @override
  Future<bool> canInstall() async => allowed;

  @override
  Future<void> openInstallSettings() async => settingsOpened++;

  @override
  Future<void> check(String path) async {}

  @override
  Future<void> install(String path) async {}
}

/// Gli aggiornamenti finti al posto di GitHub e di Android.
List<Override> phoneUpdateOverrides(
  FakeUpdateBackend backend,
  FakeApkInstaller installer, {
  bool tester = true,
}) => [
  phoneSelfUpdatesProvider.overrideWithValue(tester),
  apkInstallerProvider.overrideWithValue(installer),
  phoneUpdateControllerProvider.overrideWith((ref) {
    final c = AppUpdateController(
      backend: backend,
      currentVersion: '2.2.2-beta.46',
      kind: InstallKind.androidApk,
      firstCheck: const Duration(seconds: 3),
    )..setChannel(UpdateChannel.beta);
    if (tester) c.start();
    ref.onDispose(c.dispose);
    return c;
  }),
];
