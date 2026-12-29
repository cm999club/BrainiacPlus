import 'package:brainiac_plus/core/network/internet_status.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const channel = InternetStatusNotifier.runnerChannel;

  /// Il runner dice un cambio.
  Future<void> changed(WidgetTester tester, Object? state) async {
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      channel.name,
      channel.codec.encodeMethodCall(MethodCall('changed', state)),
      null,
    );
  }

  Future<ProviderContainer> start(
    WidgetTester tester,
    Future<Object?> Function() answer,
  ) async {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      channel,
      (call) => answer(),
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        null,
      ),
    );
    final container = ProviderContainer(
      overrides: [internetChannelProvider.overrideWithValue(channel)],
    );
    addTearDown(container.dispose);
    container.listen(internetStatusProvider, (_, _) {});
    await tester.pump();
    return container;
  }

  testWidgets('com\'è adesso, poi i cambi; una caduta si dice dopo un '
      'secondo, il ritorno subito', (tester) async {
    final c = await start(tester, () async => 'online');
    expect(c.read(internetStatusProvider), InternetStatus.online);

    await changed(tester, 'limited');
    expect(c.read(internetStatusProvider), InternetStatus.online);
    await tester.pump(kInternetDropAfter);
    expect(c.read(internetStatusProvider), InternetStatus.limited);

    // Già rosso: il motivo cambia subito.
    await changed(tester, 'offline');
    expect(c.read(internetStatusProvider), InternetStatus.offline);
    await changed(tester, 'connected');
    expect(c.read(internetStatusProvider), InternetStatus.connected);
  });

  testWidgets('un passaggio da un Wi-Fi all\'altro non è una caduta', (
    tester,
  ) async {
    final c = await start(tester, () async => 'online');
    final seen = <InternetStatus>[];
    c.listen(internetStatusProvider, (_, s) => seen.add(s));
    await changed(tester, 'offline');
    await tester.pump(const Duration(milliseconds: 600));
    await changed(tester, 'online');
    await tester.pump(const Duration(seconds: 5));
    expect(seen, isEmpty);
  });

  testWidgets('chi non lo sa dire lascia «sconosciuto»', (tester) async {
    for (final answer in <Future<Object?> Function()>[
      () async => null,
      () async => 'boh',
      () async => throw MissingPluginException(),
      () async => throw PlatformException(code: 'no'),
    ]) {
      final c = await start(tester, answer);
      expect(c.read(internetStatusProvider), InternetStatus.unknown);
    }
  });
}
