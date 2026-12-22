import 'dart:io';

import 'package:multicast_dns/multicast_dns.dart';

import '../echo_link.dart';

/// An Echo that announces itself on the home network.
typedef FoundEcho = ({
  String name,
  String node,
  String host,
  int port,
  bool hasKey,
});

/// ESPHome's service type: hassmic announces itself as one.
const kEchoService = '_esphomelib._tcp.local';

/// The Echos in reach of this computer. Empty when none answers, and when
/// the system does not let the app ask (a network without multicast, a
/// guest Wi-Fi): the address can always be typed.
Future<List<FoundEcho>> findEchos({
  Duration timeout = const Duration(seconds: 3),
}) async {
  final client = MDnsClient(
    rawDatagramSocketFactory:
        (
          dynamic host,
          int port, {
          bool reuseAddress = true,
          bool reusePort = true,
          int ttl = 1,
        }) => RawDatagramSocket.bind(
          host,
          port,
          reuseAddress: reuseAddress,
          // Windows has no such option, and shares the port without it.
          reusePort: reusePort && !Platform.isWindows,
          ttl: ttl,
        ),
  );
  final found = <String, FoundEcho>{};
  try {
    await client.start(
      interfacesFactory: (type) async => [
        for (final i in await NetworkInterface.list(type: type))
          if (i.addresses.any(isHomeAddress)) i,
      ],
      onError: (Object _) {},
    );
    final names = await client
        .lookup<PtrResourceRecord>(
          ResourceRecordQuery.serverPointer(kEchoService),
          timeout: timeout,
        )
        .map((r) => r.domainName)
        .toSet();
    await Future.wait([
      for (final name in names)
        _read(client, name).then((e) {
          if (e != null) found['${e.host}:${e.port}'] = e;
        }),
    ]);
  } on Object {
    // Nothing found this way.
  } finally {
    client.stop();
  }
  return found.values.toList()..sort((a, b) => a.name.compareTo(b.name));
}

Future<FoundEcho?> _read(MDnsClient client, String name) async {
  const wait = Duration(seconds: 2);
  final texts = await client
      .lookup<TxtResourceRecord>(ResourceRecordQuery.text(name), timeout: wait)
      .map((r) => r.text)
      .toList();
  final txt = echoTxt(texts);
  // Other ESPHome devices (a lamp, a sensor) use the same service.
  if (txt['platform'] != 'hassmic') return null;
  final services = await client
      .lookup<SrvResourceRecord>(
        ResourceRecordQuery.service(name),
        timeout: wait,
      )
      .toList();
  for (final srv in services) {
    final addresses = await client
        .lookup<IPAddressResourceRecord>(
          ResourceRecordQuery.addressIPv4(srv.target),
          timeout: wait,
        )
        .map((r) => r.address)
        .toList();
    for (final address in addresses) {
      if (!isHomeAddress(address)) continue;
      final node = name.split('.').first;
      final friendly = txt['friendly_name'] ?? '';
      return (
        name: friendly.isEmpty ? node : friendly,
        node: node,
        host: address.address,
        port: srv.port,
        hasKey: txt.containsKey('api_encryption'),
      );
    }
  }
  return null;
}

/// The `name=value` lines of the TXT records in [texts].
Map<String, String> echoTxt(Iterable<String> texts) => {
  for (final text in texts)
    for (final line in text.split('\n'))
      if (line.indexOf('=') case final at when at > 0)
        line.substring(0, at): line.substring(at + 1).trim(),
};
