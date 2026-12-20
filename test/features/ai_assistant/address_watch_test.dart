import 'package:brainiac_plus/core/services/device_pairing.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/ambient_listening_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const lan = ReachableAddress('192.168.1.10', ReachKind.lan);
  const tail = ReachableAddress('100.64.0.5', ReachKind.tailnet);

  test('sameReachableAddresses compares address, kind and order', () {
    expect(sameReachableAddresses([tail, lan], [tail, lan]), isTrue);
    expect(sameReachableAddresses([tail, lan], [lan, tail]), isFalse);
    expect(sameReachableAddresses([lan], [tail, lan]), isFalse);
    expect(
      sameReachableAddresses(
        [lan],
        [const ReachableAddress('192.168.1.10', ReachKind.tailnet)],
      ),
      isFalse,
    );
  });

  test('refreshes the addresses only when they change', () async {
    var current = [lan];
    var lookups = 0;
    final container = ProviderContainer(
      overrides: [
        addressLookupProvider.overrideWithValue(() async {
          lookups++;
          return current;
        }),
        addressPollIntervalProvider.overrideWithValue(
          const Duration(milliseconds: 20),
        ),
      ],
    );
    addTearDown(container.dispose);

    expect(await container.read(reachableAddressesProvider.future), [lan]);
    var rebuilds = 0;
    container.listen(
      audioBindAddressesProvider,
      (_, _) => rebuilds++,
      fireImmediately: false,
    );
    container.read(addressWatchProvider);

    // Unchanged: polled, but the receiver is not rebound.
    await Future<void>.delayed(const Duration(milliseconds: 90));
    expect(lookups, greaterThan(2));
    expect(rebuilds, 0);

    // Tailscale comes up: the receiver learns the new address.
    current = [tail, lan];
    await Future<void>.delayed(const Duration(milliseconds: 90));
    final bound = container
        .read(audioBindAddressesProvider)
        .map((a) => a.address);
    expect(bound, contains('100.64.0.5'));
    expect(rebuilds, greaterThan(0));
  });
}
