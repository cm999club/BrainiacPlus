// Post-merge review vault-1: the vault's two writers, the copy and the key,
// never open a path a second time to write or to change its mode. They go
// through replaceFileSafely, whose temporary file is created, written and
// flushed by one descriptor, with its mode from the first moment.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final path in [
    'lib/core/services/env_vault/env_vault.dart',
    'lib/core/services/env_vault/env_vault_key_store.dart',
  ]) {
    test('$path writes only through replaceFileSafely', () {
      final code = File(path).readAsStringSync();
      for (final byPath in [
        'writeAsString',
        'writeAsBytes',
        'openSync(',
        'openWrite(',
        'createSync(exclusive',
        "'chmod', ['6",
      ]) {
        expect(code, isNot(contains(byPath)), reason: byPath);
      }
      expect(code, contains('replaceFileSafely('));
    });
  }

  // Reviews of 7a8aa9c6 and 90b28ea0: the .gitignore next to the copy is
  // read and appended only through descriptors that refuse a link.
  test('the .gitignore is read and written only without following a link', () {
    final code = File(
      'lib/core/services/env_vault/vault_git_ops.dart',
    ).readAsStringSync();
    for (final byPath in [
      'writeAsString',
      'readAsString',
      'openSync(',
      'openWrite(',
      'replaceFileSafely(',
    ]) {
      expect(code, isNot(contains(byPath)), reason: byPath);
    }
    expect(code, contains('readFileNoFollow('));
    expect(code, contains('appendFileNoFollow('));
  });
}
