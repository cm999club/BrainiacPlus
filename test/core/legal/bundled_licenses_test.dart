import 'dart:io';

import 'package:brainiac_plus/core/legal/bundled_licenses.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('ogni licenza in bundle esiste ed è dichiarata fra gli asset', () {
    final pubspec = File('pubspec.yaml').readAsStringSync();
    for (final l in kBundledLicenses) {
      expect(File(l.asset).existsSync(), isTrue, reason: l.asset);
      expect(pubspec, contains(l.asset), reason: '${l.asset} in pubspec');
    }
  });

  test('la licenza di Inter arriva nel LicenseRegistry', () async {
    resetBundledLicensesForTest();
    registerBundledLicenses(load: (a) async => File(a).readAsStringSync());
    final entries = await LicenseRegistry.licenses.toList();
    final inter = entries.where(
      (e) => e.packages.any((p) => p.startsWith('Inter')),
    );
    expect(inter, hasLength(1));
    final text = inter.single.paragraphs.map((p) => p.text).join('\n');
    expect(text, contains('SIL OPEN FONT LICENSE'));
  });
}
