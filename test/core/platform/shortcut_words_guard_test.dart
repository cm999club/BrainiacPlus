// Guard: a text of the interface that names a shortcut («Ctrl+N») passes
// through `withKeys` where it is used, so a Mac reads «⌘N».
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Shown on the phone about the computer's keyboard, which the phone does
/// not know: it stays as written.
const _otherKeyboard = {'pnpDesktopOnly'};

void main() {
  test('every text with a shortcut goes through withKeys', () {
    final keys = <String>{};
    for (final file in Directory('lib/l10n').listSync().whereType<File>()) {
      if (!file.path.endsWith('.arb')) continue;
      final words = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
      words.forEach((key, value) {
        if (value is String && value.contains('Ctrl+')) keys.add(key);
      });
    }
    keys.removeAll(_otherKeyboard);
    expect(keys, isNotEmpty);

    // `l10n.key`, or `t.key(…)` with one level of nested parentheses.
    final use = RegExp(
      '\\.(${keys.join('|')})\\b'
      r'(?:\((?:[^()]|\([^()]*\))*\))?(\s*\.withKeys\b)?',
    );
    final bare = <String>[];
    for (final file in Directory('lib').listSync(recursive: true)) {
      if (file is! File || !file.path.endsWith('.dart')) continue;
      if (file.path.contains('lib/l10n/')) continue;
      for (final match in use.allMatches(file.readAsStringSync())) {
        if (match[2] == null) bare.add('${file.path}: ${match[1]}');
      }
    }
    expect(bare, isEmpty, reason: 'add .withKeys (primary_shortcut.dart)');
  });
}
