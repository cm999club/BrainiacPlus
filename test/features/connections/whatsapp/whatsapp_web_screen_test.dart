import 'dart:async';
import 'dart:io';

import 'package:brainiac_plus/core/whatsapp/openwa_web.dart';
import 'package:brainiac_plus/core/widgets/bar/island_bar.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/hud_theme.dart';
import 'package:brainiac_plus/features/connections/whatsapp/whatsapp_providers.dart';
import 'package:brainiac_plus/features/connections/whatsapp/whatsapp_web_screen.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _FakeView implements OpenWaWebView {
  Uri? opened;
  late bool Function(String) allows;
  late void Function(String) loaded;
  late void Function(String) failed;
  final calls = <(String, Map<String, Object?>)>[];
  Object? answer = 'ok';
  int reloads = 0;

  @override
  Widget get view => const SizedBox(key: ValueKey('fake.view'));

  @override
  Future<void> open(
    Uri url, {
    required bool Function(String url) allows,
    required void Function(String url) onLoaded,
    required void Function(String reason) onError,
  }) async {
    opened = url;
    this.allows = allows;
    loaded = onLoaded;
    failed = onError;
  }

  @override
  Future<void> openHtml(
    String html, {
    required void Function(String reason) onError,
  }) async {}

  @override
  Future<Object?> callAsync(String body, Map<String, Object?> arguments) async {
    calls.add((body, arguments));
    return answer;
  }

  @override
  Future<void> reload() async => reloads++;
}

Future<_FakeView> _pump(WidgetTester tester, {String? key = 'o-key-1'}) async {
  final v = _FakeView();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [whatsappWebKeyProvider.overrideWithValue(() => key)],
      child: MaterialApp(home: WhatsappWebScreen(makeView: () => v)),
    ),
  );
  await tester.pump();
  return v;
}

void main() {
  testWidgets('opens the chats of the personal OpenWA, inside the app', (
    tester,
  ) async {
    final v = await _pump(tester);
    expect(v.opened.toString(), 'http://127.0.0.1:2790/chats');
    expect(find.byKey(const ValueKey('fake.view')), findsOneWidget);
    expect(find.text('Apri WhatsApp'), findsOneWidget);
  });

  testWidgets('only the OpenWA address may open', (tester) async {
    final v = await _pump(tester);
    expect(v.allows('http://127.0.0.1:2790/sessions'), isTrue);
    expect(v.allows('https://wa.me/39333'), isFalse);
    expect(v.allows('http://127.0.0.1:2785/chats'), isFalse);
  });

  testWidgets('signs in once, with the key as an argument', (tester) async {
    final v = await _pump(tester);
    v.loaded('http://127.0.0.1:2790/');
    await tester.pump();
    v.loaded('http://127.0.0.1:2790/chats');
    await tester.pump();
    expect(v.calls, hasLength(1));
    expect(v.calls.single.$1, kOpenWaSignInBody);
    expect(v.calls.single.$2, {'apiKey': 'o-key-1'});
    expect(find.byKey(const ValueKey('waweb.problem')), findsNothing);
  });

  testWidgets('a refused sign-in is said on top', (tester) async {
    final v = await _pump(tester);
    v.answer = 'accesso rifiutato: HTTP 401';
    v.loaded('http://127.0.0.1:2790/');
    await tester.pump();
    await tester.pump();
    expect(find.textContaining('HTTP 401'), findsOneWidget);
  });

  testWidgets('without a key the page asks by itself', (tester) async {
    final v = await _pump(tester, key: null);
    v.loaded('http://127.0.0.1:2790/');
    await tester.pump();
    expect(v.calls, isEmpty);
  });

  testWidgets('the bar is the window title bar, opaque, above the web view', (
    tester,
  ) async {
    await _pump(tester);
    // − □ × live in the Isola's row: a plain AppBar had none (user, 2026-12-14).
    expect(find.byType(IslandBar), findsOneWidget);
    final bar = tester.widget<ColoredBox>(find.byKey(const ValueKey('wa.bar')));
    expect(bar.color, HudTheme.background);
    expect(bar.color.a, 1.0);
    final scaffold = tester.widget<Scaffold>(find.byType(Scaffold));
    expect(scaffold.backgroundColor, HudTheme.background);
    // The web view starts below the bar, never under it.
    final barRect = tester.getRect(find.byKey(const ValueKey('wa.bar')));
    final viewRect = tester.getRect(find.byKey(const ValueKey('waweb.view')));
    expect(viewRect.top, greaterThanOrEqualTo(barRect.bottom));
  });

  testWidgets('the web view steps aside while a dialog is above the page', (
    tester,
  ) async {
    await _pump(tester);
    Offstage view() =>
        tester.widget<Offstage>(find.byKey(const ValueKey('waweb.view')));
    expect(view().offstage, isFalse);

    final ctx = tester.element(find.byKey(const ValueKey('waweb.view')));
    unawaited(
      showDialog<void>(
        context: ctx,
        builder: (_) => const AlertDialog(content: Text('sopra')),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('sopra'), findsOneWidget);
    expect(view().offstage, isTrue);

    Navigator.of(ctx).pop();
    await tester.pumpAndSettle();
    expect(view().offstage, isFalse);
  });

  test('the screen never reads a key file itself', () {
    final src = File(
      'lib/features/connections/whatsapp/whatsapp_web_screen.dart',
    ).readAsStringSync();
    expect(src, isNot(contains('readKey')));
    expect(src, isNot(contains('addScriptToExecuteOnDocumentCreated')));
  });
}
