import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// The licences of what the app bundles itself, outside pub packages.
///
/// Flutter's licence page lists only what [LicenseRegistry] knows: pub
/// packages register on their own, a font or file shipped as an asset does
/// not. Inter's SIL OFL 1.1 asks that the licence travel with the font, so
/// it goes here too, next to the packages.
const kBundledLicenses = <({List<String> packages, String asset})>[
  (packages: ['Inter (rsms/inter 4.1)'], asset: 'assets/fonts/inter/OFL.txt'),
];

bool _registered = false;

/// Adds [kBundledLicenses] to [LicenseRegistry], once per run. Called before
/// the licence page opens; [load] is replaceable in tests.
void registerBundledLicenses({Future<String> Function(String asset)? load}) {
  if (_registered) return;
  _registered = true;
  final read = load ?? rootBundle.loadString;
  LicenseRegistry.addLicense(() async* {
    for (final l in kBundledLicenses) {
      yield LicenseEntryWithLineBreaks(l.packages, await read(l.asset));
    }
  });
}

/// Only for tests: forget that the licences were registered.
@visibleForTesting
void resetBundledLicensesForTest() => _registered = false;
