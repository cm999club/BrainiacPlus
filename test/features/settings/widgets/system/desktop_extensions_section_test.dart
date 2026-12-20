import 'package:brainiac_plus/core/services/desktop/gnome_extension.dart';
import 'package:brainiac_plus/features/settings/providers/desktop_extensions_provider.dart';
import 'package:brainiac_plus/features/settings/widgets/system/desktop_extensions_section.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _FakeExtension implements GnomeExtension {
  _FakeExtension(this.status, {this.failWith});

  GnomeExtensionStatus status;
  final String? failWith;
  final calls = <String>[];

  @override
  String get bundleDir => '/bundle';

  @override
  String get installDir => '/install';

  @override
  Future<GnomeExtensionStatus> read() async => status;

  @override
  Future<String?> install() async {
    calls.add('install');
    if (failWith != null) return failWith;
    status = const GnomeExtensionStatus(
      state: GnomeExtensionState.installed,
      enabled: true,
    );
    return null;
  }

  @override
  Future<String?> enable() async {
    calls.add('enable');
    status = const GnomeExtensionStatus(
      state: GnomeExtensionState.installed,
      enabled: true,
    );
    return null;
  }

  @override
  Future<String?> remove() async {
    calls.add('remove');
    status = const GnomeExtensionStatus(
      state: GnomeExtensionState.notInstalled,
    );
    return null;
  }
}

const _install = ValueKey('settings.extensions.gnome.install');
const _update = ValueKey('settings.extensions.gnome.update');
const _enable = ValueKey('settings.extensions.gnome.enable');
const _remove = ValueKey('settings.extensions.gnome.remove');

Future<_FakeExtension> _pump(
  WidgetTester tester,
  GnomeExtensionStatus status, {
  bool live = false,
  String? failWith,
}) async {
  await tester.binding.setSurfaceSize(const Size(900, 900));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  final fake = _FakeExtension(status, failWith: failWith);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        gnomeExtensionProvider.overrideWithValue(fake),
        gnomeExtensionLiveProvider.overrideWithValue(live),
      ],
      child: const MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(child: DesktopExtensionsSection()),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return fake;
}

void main() {
  testWidgets('without GNOME Shell: says so, no buttons', (tester) async {
    await _pump(
      tester,
      const GnomeExtensionStatus(state: GnomeExtensionState.unavailable),
    );
    expect(find.text('ESTENSIONI'), findsOneWidget);
    expect(find.byKey(_install), findsNothing);
    expect(find.byKey(_remove), findsNothing);
  });

  testWidgets('not installed: «Installa» installs, then waits for the login', (
    tester,
  ) async {
    final fake = await _pump(
      tester,
      const GnomeExtensionStatus(state: GnomeExtensionState.notInstalled),
    );
    expect(find.byKey(_remove), findsNothing);

    await tester.tap(find.byKey(_install));
    await tester.pumpAndSettle();

    expect(fake.calls, ['install']);
    expect(find.byKey(_install), findsNothing);
    expect(find.byKey(_remove), findsOneWidget);
    expect(find.textContaining('rientri'), findsOneWidget);
  });

  testWidgets('a failed install says why and keeps the button', (tester) async {
    await _pump(
      tester,
      const GnomeExtensionStatus(state: GnomeExtensionState.notInstalled),
      failWith: 'no space',
    );
    await tester.tap(find.byKey(_install));
    await tester.pumpAndSettle();
    expect(find.textContaining('no space'), findsOneWidget);
    expect(find.byKey(_install), findsOneWidget);
  });

  testWidgets('outdated: «Aggiorna» and «Togli»', (tester) async {
    final fake = await _pump(
      tester,
      const GnomeExtensionStatus(
        state: GnomeExtensionState.outdated,
        enabled: true,
      ),
      live: true,
    );
    expect(find.byKey(_remove), findsOneWidget);
    await tester.tap(find.byKey(_update));
    await tester.pumpAndSettle();
    expect(fake.calls, ['install']);
    expect(find.byKey(_update), findsNothing);
  });

  testWidgets('installed and in the bar: only «Togli»', (tester) async {
    final fake = await _pump(
      tester,
      const GnomeExtensionStatus(
        state: GnomeExtensionState.installed,
        enabled: true,
      ),
      live: true,
    );
    expect(find.byKey(_install), findsNothing);
    expect(find.byKey(_enable), findsNothing);
    expect(find.textContaining('rientri'), findsNothing);

    await tester.tap(find.byKey(_remove));
    await tester.pumpAndSettle();
    expect(fake.calls, ['remove']);
    expect(find.byKey(_install), findsOneWidget);
  });

  testWidgets('installed and switched off: «Accendi»', (tester) async {
    final fake = await _pump(
      tester,
      const GnomeExtensionStatus(state: GnomeExtensionState.installed),
    );
    await tester.tap(find.byKey(_enable));
    await tester.pumpAndSettle();
    expect(fake.calls, ['enable']);
    expect(find.byKey(_enable), findsNothing);
  });

  testWidgets('user extensions off in GNOME: the card says so', (tester) async {
    await _pump(
      tester,
      const GnomeExtensionStatus(
        state: GnomeExtensionState.installed,
        enabled: true,
        userExtensionsOff: true,
      ),
    );
    expect(
      find.byKey(const ValueKey('settings.extensions.gnome.userOff')),
      findsOneWidget,
    );
  });
}
