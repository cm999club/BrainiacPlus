// Guardia: l'aggiornamento da GitHub è solo dell'APK dei tester. Google Play
// vieta alle app di aggiornarsi da sé, quindi il permesso d'installare non
// deve mai entrare nel manifesto che finisce anche nella build per Play.
@TestOn('linux || mac-os')
library;

import 'dart:io';

import 'package:brainiac_plus/core/app_update/app_update.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const install = 'android.permission.REQUEST_INSTALL_PACKAGES';

  test('solo il manifesto dei tester chiede d\'installare', () {
    for (final f in Directory('android/app/src').listSync(recursive: true)) {
      if (f is! File || !f.path.endsWith('AndroidManifest.xml')) continue;
      expect(f.readAsStringSync(), isNot(contains(install)), reason: f.path);
    }
    expect(
      File('android/tester/AndroidManifest.xml').readAsStringSync(),
      contains(install),
    );
    expect(kAndroidTesterBuild, isFalse);
  });

  test('il workflow pubblica proprio il file che l\'app cerca', () {
    final name = InstallKind.androidApk.assetName!;
    expect(
      File('.github/workflows/beta-release.yml').readAsStringSync(),
      contains('build/dist/$name'),
    );
    expect(
      File('tool/packaging/android/build_tester_apk.sh').readAsStringSync(),
      contains('build/dist/$name'),
    );
  });

  test('il versionCode cresce come le versioni', () async {
    Future<int> code(String v) async {
      final r = await Process.run('bash', [
        'tool/packaging/android/version_code.sh',
        v,
      ]);
      expect(r.exitCode, 0, reason: '${r.stderr}');
      return int.parse('${r.stdout}'.trim());
    }

    const versions = [
      '2.2.2-beta.9',
      '2.2.2-beta.47',
      '2.2.2',
      '2.2.3-beta.48',
      '2.10.0',
      '3.0.0-beta.1',
    ];
    for (var i = 1; i < versions.length; i++) {
      expect(isNewerVersion(versions[i], versions[i - 1]), isTrue);
      expect(
        await code(versions[i]),
        greaterThan(await code(versions[i - 1])),
        reason: versions[i],
      );
    }
    final wrong = await Process.run('bash', [
      'tool/packaging/android/version_code.sh',
      '2.2',
    ]);
    expect(wrong.exitCode, isNot(0));
  });
}
