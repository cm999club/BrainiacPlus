// Guardia: nei test si cerca un suggerimento con `findTooltip`
// (test/support/find_tooltip.dart), mai con `find.byTooltip` di
// flutter_test, che non conosce il Tooltip di `material_ui`.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('nessun test usa find.byTooltip', () {
    final needle = 'find.${'byTooltip'}(';
    final offenders = <String>[
      for (final entity in Directory('test').listSync(recursive: true))
        if (entity is File &&
            entity.path.endsWith('.dart') &&
            entity.readAsStringSync().contains(needle))
          entity.path,
    ];
    expect(offenders, isEmpty);
  });
}
