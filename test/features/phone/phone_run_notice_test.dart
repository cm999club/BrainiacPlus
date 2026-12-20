import 'package:brainiac_plus/features/phone/phone_run_notice.dart';
import 'package:brainiac_plus/features/phone/projects/phone_session_providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'projects/phone_session_fakes.dart';

void main() {
  testWidgets('il PC finisce una risposta: il telefono lo dice una volta', (
    tester,
  ) async {
    final client = FakeSessionClient();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [phoneSessionClientProvider.overrideWithValue(client)],
        child: MaterialApp(
          home: Scaffold(body: PhoneRunNotice(child: const SizedBox())),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('Il PC ha finito una risposta.'), findsNothing);

    client.push('chat.done', {'project': null, 'sessionId': 'b'});
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Il PC ha finito una risposta.'), findsOneWidget);
  });

  testWidgets('gli altri eventi non fanno rumore', (tester) async {
    final client = FakeSessionClient();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [phoneSessionClientProvider.overrideWithValue(client)],
        child: MaterialApp(
          home: Scaffold(body: PhoneRunNotice(child: const SizedBox())),
        ),
      ),
    );
    await tester.pump();
    client.push('busy', {'running': true});
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Il PC ha finito una risposta.'), findsNothing);
  });
}
