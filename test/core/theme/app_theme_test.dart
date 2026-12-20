import 'package:brainiac_plus/core/theme/app_theme.dart';
import 'package:brainiac_plus/core/theme/colors.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('one switch style: white thumb on coral when on, both themes', () {
    for (final theme in [AppTheme.darkTheme, AppTheme.lightTheme]) {
      final sw = theme.switchTheme;
      expect(sw.thumbColor!.resolve({WidgetState.selected}), Colors.white);
      expect(
        sw.trackColor!.resolve({WidgetState.selected}),
        AppColors.brandCoral,
      );
      expect(
        sw.thumbColor!.resolve({}),
        isNot(Colors.black),
        reason: 'the off thumb must stay visible on a dark track',
      );
    }
  });
}
