import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// What the Windows installer promises, read from its files: `windows-build`
/// builds it and tries it for real (tool/packaging/windows/try_setup.ps1).
void main() {
  String read(String path) => File(path).readAsStringSync();
  final setup = read('tool/packaging/windows/brainiac-plus.iss');

  test("Microsoft's C++ runtime travels with the app, zip included", () {
    final cmake = read('windows/CMakeLists.txt');
    expect(cmake, contains('include(InstallRequiredSystemLibraries)'));
    expect(
      cmake,
      contains(r'install(PROGRAMS ${CMAKE_INSTALL_SYSTEM_RUNTIME_LIBS}'),
    );
  });

  test('an update finds the version already there, with no password', () {
    // Another AppId would leave two apps on the PC of who updates.
    expect(setup, contains('AppId={{7B1E3C52-6B0C-4E0B-9C1D-9A9E5D2C7F41}'));
    expect(setup, contains('PrivilegesRequired=lowest'));
    expect(
      setup,
      contains('OutputBaseFilename=brainiac-plus-windows-x64-setup'),
    );
  });

  test('removing the app leaves what is the person\'s', () {
    final removed = setup.split('[UninstallDelete]')[1].split('[Code]')[0];
    final names = RegExp('Name: "([^"]+)"').allMatches(removed);
    expect(names.map((m) => m[1]), [r'{app}\brainiac_plus.exe.WebView2']);
  });

  test('every message exists in every language of the installer', () {
    final languages = RegExp(
      r'^Name: "(\w+)"; MessagesFile',
      multiLine: true,
    ).allMatches(setup).map((m) => m[1]!).toList();
    final messages = RegExp(
      r'^(\w+)\.(\w+)=',
      multiLine: true,
    ).allMatches(setup).map((m) => (m[1]!, m[2]!)).toSet();
    expect(languages, ['en', 'it', 'es', 'pt']);
    for (final key in messages.map((m) => m.$2).toSet()) {
      for (final l in languages) {
        expect(messages, contains((l, key)));
      }
    }
  });
}
