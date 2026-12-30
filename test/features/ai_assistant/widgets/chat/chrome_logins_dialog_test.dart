import 'dart:typed_data';

import 'package:brainiac_plus/core/browser/chrome_profiles.dart';
import 'package:brainiac_plus/core/webview/chrome_logins.dart';
import 'package:brainiac_plus/core/widgets/dialogs/room_dialog.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/chrome_logins_dialog.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets(
    'la scheda parte senza siti scelti e importa solo quelli spuntati',
    (tester) async {
      const profile = ChromeProfile(
        flavor: ChromeFlavor.chrome,
        directory: 'Default',
        name: 'Persona',
      );
      final channel = _Channel();
      tester.view.physicalSize = const Size(1200, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      ChromeLoginsImport? result;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () async {
                  result = await showRoomDialog<ChromeLoginsImport>(
                    context,
                    builder: (_) => ChromeLoginsDialog(
                      profiles: const [profile],
                      reader: _Reader(profile),
                      channel: channel,
                    ),
                  );
                },
                child: const Text('apri'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('apri'));
      await tester.pumpAndSettle();
      expect(find.text('github.com'), findsOneWidget);
      expect(find.text('google.com'), findsOneWidget);
      expect(
        tester
            .widget<CheckboxListTile>(
              find.byKey(const ValueKey('logins.site.github.com')),
            )
            .value,
        isFalse,
      );
      await tester.tap(find.byKey(const ValueKey('logins.site.github.com')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('logins.import')));
      await tester.pumpAndSettle();
      expect(channel.sites, {'github.com'});
      expect(result?.imported, 1);
    },
  );
}

class _Reader extends ChromeCookieReader {
  final ChromeProfile profile;
  const _Reader(this.profile);

  @override
  Future<ChromeCookieJar> read(ChromeProfile p) async => ChromeCookieJar(
    profile: profile,
    metaVersion: 24,
    rows: [
      for (final h in ['.github.com', '.google.com'])
        ChromeCookieRow(
          host: h,
          name: 'sid',
          path: '/',
          expires: 0,
          secure: true,
          httpOnly: true,
          sameSite: 1,
          encrypted: Uint8List(0),
        ),
    ],
  );
}

class _Channel extends BrowserLoginsChannel {
  Set<String>? sites;

  @override
  Future<ChromeLoginsImport> import(
    ChromeCookieJar jar,
    Set<String> sites, {
    DateTime? now,
  }) async {
    this.sites = sites;
    return ChromeLoginsImport(imported: sites.length, failed: 0);
  }
}
