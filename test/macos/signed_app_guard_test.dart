// Guardia: l'app per Mac firmata gira col «hardened runtime», che chiude ciò
// che l'app non dichiara. Una dimenticanza non si vede compilando: si vede sul
// Mac di chi la scarica, col microfono muto o il Cestino che non risponde.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  String read(String path) => File(path).readAsStringSync();

  /// Le chiavi accese, nell'ordine in cui stanno nel file.
  Set<String> granted(String path) => {
    for (final m in RegExp(
      r'<key>([^<]+)</key>\s*<true/>',
    ).allMatches(read(path)))
      m[1]!,
  };

  const entitlements = 'macos/Runner/Release.entitlements';
  const sign = 'tool/packaging/macos/sign_and_notarize.sh';
  const workflow = '.github/workflows/beta-release.yml';

  test('ogni permesso della firma ha la sua frase', () {
    final info = read('macos/Runner/Info.plist');
    const phrase = {
      'com.apple.security.device.audio-input': 'NSMicrophoneUsageDescription',
      'com.apple.security.automation.apple-events':
          'NSAppleEventsUsageDescription',
    };
    expect(granted(entitlements), containsAll(phrase.keys));
    for (final key in phrase.values) {
      expect(info, contains('<key>$key</key>'));
    }
  });

  test('niente permessi che indeboliscono il runtime', () {
    // Aprirebbero l'app a codice di altri; oggi non ne serve nessuno.
    expect(
      granted(entitlements).where((k) => k.contains('security.cs.')),
      isEmpty,
    );
  });

  test('si firma col runtime e si pubblica solo dopo il sì di Apple', () {
    final code = read(sign);
    expect(code, contains('--options runtime'));
    expect(code, contains(entitlements));
    final steps = [
      'notarytool submit',
      '!= Accepted',
      'stapler staple',
      'spctl --assess',
      r'"$app" "$out"',
    ].map(code.indexOf).toList();
    expect(steps, everyElement(isNonNegative));
    expect(steps, orderedEquals([...steps]..sort()));
  });

  test('il nome del file dice se è firmata', () {
    final text = read(workflow);
    expect(
      text,
      contains(
        'sign_and_notarize.sh BrainiacPlus.app '
        'release/brainiac-plus-macos.zip',
      ),
    );
    expect(
      text,
      contains(
        '--keepParent BrainiacPlus.app '
        'release/brainiac-plus-macos-unsigned.zip',
      ),
    );
    expect(read('README.md'), contains('brainiac-plus-macos.zip'));
  });

  test('il certificato si legge solo dal main', () {
    expect(
      read(workflow),
      contains(
        r"environment: ${{ github.ref == 'refs/heads/main' && "
        r"'mac-signing' || '' }}",
      ),
    );
    final setup = read('tool/packaging/macos/setup_signing_key.sh');
    expect(setup, contains('--env mac-signing'));
    expect(setup, contains('-f name=main'));
    // Un valore fra gli argomenti si leggerebbe nell'elenco dei processi.
    expect(setup, isNot(contains('--body')));
  });
}
