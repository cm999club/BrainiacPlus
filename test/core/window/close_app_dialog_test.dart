import 'package:brainiac_plus/core/app_update/app_update.dart';
import 'package:brainiac_plus/core/window/close_app_dialog.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  Future<void> pump(
    WidgetTester tester,
    CloseAppDialog dialog, {
    double textScale = 1,
  }) async {
    await tester.binding.setSurfaceSize(const Size(900, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(
            size: const Size(900, 800),
            textScaler: TextScaler.linear(textScale),
          ),
          child: Scaffold(body: Center(child: dialog)),
        ),
      ),
    );
    await tester.pump();
  }

  group('the three buttons', () {
    testWidgets('in a row when they fit: Annulla left, tray right', (
      tester,
    ) async {
      // The test font is far wider than a real one: half size is about the
      // width of the app's font.
      await pump(tester, const CloseAppDialog(), textScale: 0.5);
      final cancel = tester.getCenter(find.byKey(CloseAppDialog.cancelKey));
      final quit = tester.getCenter(find.byKey(CloseAppDialog.quitKey));
      final hide = tester.getCenter(find.byKey(CloseAppDialog.hideKey));
      expect(cancel.dy, closeTo(hide.dy, 1));
      expect(quit.dy, closeTo(hide.dy, 1));
      expect(cancel.dx, lessThan(quit.dx));
      expect(quit.dx, lessThan(hide.dx));
      expect(tester.takeException(), isNull);
    });

    testWidgets('stacked and all as wide when they do not: tray on top', (
      tester,
    ) async {
      await pump(tester, const CloseAppDialog());
      final cancel = tester.getRect(find.byKey(CloseAppDialog.cancelKey));
      final quit = tester.getRect(find.byKey(CloseAppDialog.quitKey));
      final hide = tester.getRect(find.byKey(CloseAppDialog.hideKey));
      expect(hide.top, lessThan(quit.top));
      expect(quit.top, lessThan(cancel.top));
      expect(quit.width, closeTo(hide.width, 1));
      expect(cancel.width, closeTo(hide.width, 1));
      expect(tester.takeException(), isNull);
    });
  });

  group('the update card', () {
    const release = AppRelease('v2.2.0');

    testWidgets('a .tar.gz install needs no password', (tester) async {
      await pump(
        tester,
        const CloseAppDialog(
          update: AppUpdateState(
            phase: UpdatePhase.available,
            release: release,
            kind: InstallKind.userTarball,
          ),
          currentVersion: '2.1.0',
        ),
      );
      expect(find.textContaining('senza password'), findsOneWidget);
    });

    testWidgets('downloading shows the percentage and a bar', (tester) async {
      await pump(
        tester,
        const CloseAppDialog(
          update: AppUpdateState(
            phase: UpdatePhase.downloading,
            release: release,
            kind: InstallKind.deb,
            progress: 0.42,
          ),
          currentVersion: '2.1.0',
        ),
      );
      expect(find.text('Scarico la 2.2.0… 42 %'), findsOneWidget);
      expect(
        tester
            .widget<LinearProgressIndicator>(
              find.byType(LinearProgressIndicator),
            )
            .value,
        0.42,
      );
      expect(find.byKey(CloseAppDialog.updateKey), findsNothing);
    });

    testWidgets('installing a .deb asks for the system password', (
      tester,
    ) async {
      await pump(
        tester,
        const CloseAppDialog(
          update: AppUpdateState(
            phase: UpdatePhase.installing,
            release: release,
            kind: InstallKind.deb,
          ),
        ),
      );
      expect(
        find.text('Installo: conferma con la password del sistema.'),
        findsOneWidget,
      );
    });

    testWidgets('«none» draws no card', (tester) async {
      await pump(
        tester,
        const CloseAppDialog(update: AppUpdateState(release: release)),
      );
      expect(find.byKey(CloseAppDialog.updateCardKey), findsNothing);
      expect(find.text('SE ESCI'), findsOneWidget);
    });
  });
}
