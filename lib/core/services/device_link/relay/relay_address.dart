import '../local_name.dart';
import 'relay_phone_bridge.dart';
import 'relay_protocol.dart';

/// L'indirizzo finto che, fra quelli del QR, sta per «il punto d'incontro».
///
/// Il telefono tiene i suoi indirizzi come `host:porta` e manda il token
/// solo a quelli del computer che l'ha dato (`tokenHosts`). Il ponte locale
/// verso il relay ha una porta diversa a ogni avvio dell'app, quindi nella
/// lista entra questo segnaposto (dominio `.invalid`: nessun risolutore lo
/// risolve mai) e diventa `127.0.0.1:<porta del ponte>` solo al momento di
/// collegarsi, in [resolveLinkAddress].
const relayMarkerHost = 'relay.brainiac.invalid';
const relayMarkerPort = 1;

bool isRelayMarker(String host, int port) =>
    host == relayMarkerHost && port == relayMarkerPort;

/// Il segnaposto della strada diretta (WebRTC), prima del punto
/// d'incontro: si prova quando una sessione è già su e può portare
/// l'offerta; altrimenti si passa oltre in un attimo.
const directMarkerHost = 'direct.brainiac.invalid';
const directMarkerPort = 1;

bool isDirectMarker(String host, int port) =>
    host == directMarkerHost && port == directMarkerPort;

/// La porta locale del ponte verso la strada diretta. La mette il telefono
/// (`features/phone/direct/`); null = nessuna strada diretta (il PC, i test).
Future<int?> Function()? directLinkLocalPort;

/// Il punto d'incontro del computer collegato a questo telefono, e il ponte
/// locale che ci porta. Uno solo per app: il telefono ha un computer solo.
class PhoneRelay {
  PhoneRelay._();

  static final instance = PhoneRelay._();

  RelayEndpoint? _endpoint;
  RelayPhoneBridge? _bridge;

  /// Il ponte di adesso, per chi vuole il motivo dell'ultimo errore.
  RelayPhoneBridge? get bridge => _bridge;

  RelayEndpoint? get endpoint => _endpoint;

  /// Cambiare stanza chiude il ponte di prima.
  set endpoint(RelayEndpoint? next) {
    if (next == _endpoint) return;
    _endpoint = next;
    final old = _bridge;
    _bridge = null;
    old?.stop();
  }

  /// La porta locale del ponte, aperto se serve. Null senza punto d'incontro.
  Future<int?> localPort() async {
    final endpoint = _endpoint;
    if (endpoint == null) return null;
    final bridge = _bridge ??= RelayPhoneBridge(endpoint);
    return bridge.start();
  }
}

/// Dove collegarsi davvero per [host]:[port]: il segnaposto diventa il
/// ponte locale, un nome `.local` l'indirizzo che la rete di casa dà per
/// lui; ogni altro indirizzo resta com'è. Null se il segnaposto non ha un
/// punto d'incontro dietro (la persona l'ha tolto) o se nessuno in casa
/// risponde a quel nome.
Future<({String host, int port})?> resolveLinkAddress(
  String host,
  int port, {
  PhoneRelay? relay,
  LocalNameCache? names,
}) async {
  if (isLocalName(host)) {
    final address = await (names ?? LocalNameCache.instance).resolve(host);
    return address == null ? null : (host: address, port: port);
  }
  if (isDirectMarker(host, port)) {
    final local = await directLinkLocalPort?.call();
    return local == null ? null : (host: '127.0.0.1', port: local);
  }
  if (!isRelayMarker(host, port)) return (host: host, port: port);
  final local = await (relay ?? PhoneRelay.instance).localPort();
  if (local == null) return null;
  return (host: '127.0.0.1', port: local);
}
