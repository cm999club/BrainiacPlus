import 'dart:io';

import 'package:brainiac_plus/features/phone/phone_tool_host.dart';
import 'package:brainiac_plus/features/phone/projects/phone_session_providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('la sessione del telefono risponde alle richieste del desktop con '
      'gli strumenti della sua cartella', () async {
    final root = await Directory.systemTemp.createTemp('phone_wiring_');
    addTearDown(() => root.delete(recursive: true));
    final c = ProviderContainer(
      overrides: [
        phoneToolHostProvider.overrideWithValue(
          PhoneToolHost(root: () async => root),
        ),
      ],
    );
    addTearDown(c.dispose);

    final handler = c.read(phoneSessionClientProvider).requestHandler;
    expect(handler, isNotNull);
    final info = await handler!('phone.info', {});
    expect(info['workspace'], contains('cartella privata'));
  });
}
