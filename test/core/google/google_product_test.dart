import 'dart:io';

import 'package:brainiac_plus/core/google/google_product.dart';
import 'package:brainiac_plus/core/google/google_remote_mcp.dart';
import 'package:brainiac_plus/core/google/google_workspace.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('every service has its own icon, and the folder no other file', () {
    final used = {
      for (final s in GoogleService.values) GoogleProduct.ofService(s),
      for (final s in GoogleRemoteService.values) GoogleProduct.ofRemote(s),
    };
    expect(used, GoogleProduct.values.toSet());
    expect(
      used,
      hasLength(
        GoogleService.values.length + GoogleRemoteService.values.length,
      ),
    );
    final files = Directory(
      'assets/images/google_apps',
    ).listSync().map((f) => f.path.replaceAll(r'\', '/')).toSet();
    expect(files, {for (final p in GoogleProduct.values) p.asset, kGoogleG});
    for (final f in files) {
      expect(File(f).readAsBytesSync().sublist(1, 4), 'PNG'.codeUnits);
    }
  });

  test('the notice says the icons are outside the licence', () {
    expect(File('NOTICE').readAsStringSync(), contains('google_apps'));
  });
}
