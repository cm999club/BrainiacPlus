import 'dart:async';
import 'dart:io';

import 'package:multicast_dns/multicast_dns.dart';

/// Il nome di casa del computer, `<nome>.local`: in casa il telefono lo
/// ritrova anche quando il router gli dà un altro indirizzo.
///
/// Lo annuncia Avahi, il servizio mDNS che Ubuntu ha già acceso: l'app non
/// annuncia niente da sé. Un nome falso non porta a niente di peggio di un
/// indirizzo sbagliato: il telefono riconosce il computer dall'impronta del
/// certificato, mai dal nome.
bool isLocalName(String host) {
  final lower = host.toLowerCase();
  return lower.endsWith('.local') && lower.length > '.local'.length;
}

/// `<hostname>.local` se Avahi è acceso e il nome è un'etichetta DNS
/// semplice; altrimenti null (il QR resta coi soli indirizzi).
String? localNameOfThisMachine({
  String? hostname,
  bool Function()? avahiRunning,
}) {
  final running =
      (avahiRunning ??
      () =>
          File('/run/avahi-daemon/socket').existsSync() ||
          File('/var/run/avahi-daemon/socket').existsSync())();
  if (!running) return null;
  final name = (hostname ?? Platform.localHostname).toLowerCase();
  // Avahi annuncia solo la prima etichetta del nome della macchina.
  final label = name.split('.').first;
  if (!RegExp(r'^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$').hasMatch(label)) {
    return null;
  }
  if (label == 'localhost') return null;
  return '$label.local';
}

/// Cerca un indirizzo per un nome. Iniettabile nei test.
typedef LocalNameLookup = Future<String?> Function(String name);

/// L'indirizzo IPv4 di [name] chiesto alla rete di casa con mDNS, o null
/// se nessuno risponde entro [timeout].
///
/// La domanda chiede una risposta unicast (bit QU): su Android arriva
/// senza il «multicast lock», che chiederebbe un permesso in più.
Future<String?> lookupLocalName(
  String name, {
  Duration timeout = const Duration(seconds: 2),
  MDnsClient? client,
}) async {
  client ??= MDnsClient();
  try {
    // Un invio rifiutato (rete mobile, permessi) arriva come errore dello
    // stream del socket, fuori da questo try: vuol dire «nessuno risponde».
    await client.start(onError: (Object _) {});
    final answers = client.lookup<IPAddressResourceRecord>(
      ResourceRecordQuery.addressIPv4(name, isMulticast: false),
      timeout: timeout,
    );
    // Il flusso si chiude da sé al termine; questo è il tetto se non lo fa.
    final bounded = answers.timeout(timeout + const Duration(seconds: 1));
    await for (final record in bounded) {
      final address = record.address;
      if (address.type == InternetAddressType.IPv4 && !address.isLoopback) {
        return address.address;
      }
    }
    return null;
  } on Object {
    // Nessuna rete, la porta 5353 rifiutata, un pacchetto storto: per il
    // telefono vuol dire solo «questo indirizzo non risponde».
    return null;
  } finally {
    client.stop();
  }
}

/// Le risposte recenti: in un giro di tentativi lo stesso nome si chiede
/// una volta sola, e un indirizzo nuovo arriva al massimo dopo un minuto.
class LocalNameCache {
  LocalNameCache({LocalNameLookup? lookup, DateTime Function()? now})
    : _lookup = lookup ?? lookupLocalName,
      _now = now ?? DateTime.now;

  static final instance = LocalNameCache();

  static const ttl = Duration(minutes: 1);

  final LocalNameLookup _lookup;
  final DateTime Function() _now;
  final _found = <String, ({String address, DateTime at})>{};
  final _pending = <String, Future<String?>>{};

  Future<String?> resolve(String name) {
    final key = name.toLowerCase();
    final hit = _found[key];
    if (hit != null && _now().difference(hit.at) < ttl) {
      return Future.value(hit.address);
    }
    return _pending[key] ??= _lookup(key)
        .then((address) {
          if (address != null) {
            _found[key] = (address: address, at: _now());
          } else {
            _found.remove(key);
          }
          return address;
        })
        .whenComplete(() {
          // Un corpo a blocco: `=> _pending.remove(key)` renderebbe questo
          // stesso future, e whenComplete lo aspetterebbe per sempre.
          _pending.remove(key);
        });
  }
}
