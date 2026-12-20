import 'package:brainiac_plus/features/dashboard/widgets/hud/hud_contrast.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Future<BuildContext> contextWith(
    WidgetTester tester, {
    required bool highContrast,
  }) async {
    late BuildContext captured;
    await tester.pumpWidget(
      MediaQuery(
        data: MediaQueryData(highContrast: highContrast),
        child: Builder(
          builder: (context) {
            captured = context;
            return const SizedBox();
          },
        ),
      ),
    );
    return captured;
  }

  testWidgets('contrasto normale: il bianco traslucido di sempre', (
    tester,
  ) async {
    final context = await contextWith(tester, highContrast: false);
    expect(hudMuted(context, 0.65), Colors.white.withValues(alpha: 0.65));
    expect(hudHairline(context), Colors.white.withValues(alpha: 0.08));
  });

  testWidgets('contrasto alto di sistema: testo pieno e bordo netto', (
    tester,
  ) async {
    final context = await contextWith(tester, highContrast: true);
    expect(hudMuted(context, 0.65), Colors.white);
    expect(hudHairline(context), Colors.white.withValues(alpha: 0.6));
  });
}
