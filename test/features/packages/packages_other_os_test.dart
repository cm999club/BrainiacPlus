// The Packages page outside Linux: Homebrew's packages on a Mac, the reason
// where nothing can be listed.
import 'package:brainiac_plus/core/platform/homebrew_packages.dart';
import 'package:brainiac_plus/core/platform/host_os.dart';
import 'package:brainiac_plus/core/platform/package_service.dart';
import 'package:brainiac_plus/core/theme/app_theme.dart';
import 'package:brainiac_plus/features/packages/controllers/package_controller.dart';
import 'package:brainiac_plus/features/packages/packages_screen.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Mac extends PackageService {
  _Mac({this.reason});

  final String? reason;
  final removed = <String>[];

  @override
  String? get unavailableReason => reason;

  @override
  Future<List<PackageInfo>> listInstalled() async => [
    if (reason == null) ...[
      PackageInfo(
        name: 'ollama-app',
        title: 'Ollama',
        version: '0.30.0',
        isInstalled: true,
        isApp: true,
        source: kBrewCaskSource,
      ),
      PackageInfo(
        name: 'jq',
        version: '1.8',
        isInstalled: true,
        source: kBrewFormulaSource,
      ),
    ],
  ];

  @override
  Future<PackageActionResult> removePackage(String name, String source) async {
    removed.add('$source:$name');
    return const PackageActionResult(ok: true, message: 'fatto');
  }
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<void> pump(
    WidgetTester tester,
    HostOs os,
    PackageService service, {
    ThemeData? theme,
  }) => tester
      .pumpWidget(
        ProviderScope(
          overrides: [
            hostOsProvider.overrideWithValue(os),
            packageProvider.overrideWith(
              (ref) => PackageController(packageService: service),
            ),
          ],
          child: MaterialApp(theme: theme, home: const PackagesScreen()),
        ),
      )
      .then((_) => tester.pumpAndSettle());

  testWidgets('«Solo app» has no white under it in the light theme', (
    tester,
  ) async {
    await pump(tester, HostOs.macos, _Mac(), theme: AppTheme.lightTheme);
    final under = tester.widget<Material>(
      find
          .descendant(
            of: find.byKey(const ValueKey('packages-apps-only')),
            matching: find.byType(Material),
          )
          .first,
    );
    final context = tester.element(
      find.byKey(const ValueKey('packages-apps-only')),
    );
    expect((under.color ?? Theme.of(context).canvasColor).a, 0);
    // The app's own label too, on the violet page.
    final label = tester.widget<RichText>(
      find.descendant(of: find.text('App'), matching: find.byType(RichText)),
    );
    expect(label.text.style!.color!.computeLuminance(), greaterThan(0.5));
  });

  testWidgets('a Mac: no Linux tabs, apps first, tools on request', (
    tester,
  ) async {
    await pump(tester, HostOs.macos, _Mac());
    for (final name in ['Debian', 'Snap', 'Flatpak', 'ArtCraft']) {
      expect(find.text(name), findsNothing);
    }
    expect(find.text('Ollama'), findsOneWidget);
    expect(find.text('jq'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('packages-apps-only')));
    await tester.pumpAndSettle();
    expect(find.text('jq'), findsOneWidget);
    expect(find.text('Strumento'), findsOneWidget);
  });

  testWidgets('a Mac asks before it removes', (tester) async {
    final service = _Mac();
    await pump(tester, HostOs.macos, service);
    Future<void> askRemoval() async {
      await tester.tap(find.text('Ollama'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Rimuovi'));
      await tester.pumpAndSettle();
      expect(find.text('Rimuovere Ollama?'), findsOneWidget);
    }

    await askRemoval();
    await tester.tap(find.text('Annulla'));
    await tester.pumpAndSettle();
    expect(service.removed, isEmpty);

    await askRemoval();
    await tester.tap(find.byKey(const ValueKey('packages-remove-confirm')));
    await tester.pumpAndSettle();
    expect(service.removed, ['cask:ollama-app']);
  });

  testWidgets('nothing to list: the reason, not «no packages»', (tester) async {
    await pump(tester, HostOs.windows, _Mac(reason: 'Solo altrove.'));
    expect(find.text('Solo altrove.'), findsOneWidget);
    expect(find.text('Debian'), findsNothing);
  });
}
