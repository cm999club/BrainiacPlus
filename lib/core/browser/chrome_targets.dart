/// Le schede di un Chrome viste dalla sua porta di debug (spec 2026-11-23
/// scheda col titolo enorme): `/json/list` per trovarle, `/json/close/<id>`
/// per chiuderne una dopo il sì della persona.
///
/// Solo sull'endpoint del Chrome di BrainiacPlus, che è nostro (DEV B+,
/// 2026-11-23): la porta è quella a cui si collega già il server del motore,
/// e una porta fuori da loopback non si usa.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'compact_page.dart' show maskSecretParams, stripBidi;
import 'snapshot_nodes.dart' show urlHost;

/// Chrome taglia il titolo che dà a `/json/list` a 4.096 caratteri
/// (misurato su Chrome 158, 2026-11-23): un titolo così lungo è tagliato, e
/// quello vero è almeno tanto.
const kChromeTitleCap = 4096;

/// Il massimo di `/json/list` che si legge: oltre, la lista non si usa. Gli
/// indirizzi stanno sotto i 2 MB ciascuno, i titoli sotto i 4.096 caratteri.
const kChromeTargetListMaxBytes = 4 << 20;

/// Il massimo di ogni richiesta alla porta di debug.
const kChromeTargetTimeout = Duration(seconds: 2);

/// Una scheda di Chrome (un target `page`). [id] serve solo per chiuderla e
/// non va mai al modello. [host] è da mostrare: ripulito e passato dalla
/// copertura dei segreti, vuoto per una pagina senza indirizzo. [huge]: il
/// titolo è tagliato da Chrome, quindi ha almeno [kChromeTitleCap]
/// caratteri.
final class ChromeTab {
  final String id;
  final String host;
  final bool huge;

  const ChromeTab({required this.id, required this.host, required this.huge});
}

/// Come finisce la chiusura di una scheda.
enum TabClose {
  /// Chrome la sta chiudendo.
  closed,

  /// Chrome non la conosce più: è già stata chiusa.
  gone,

  /// Nessuna risposta in tempo, un errore, o un id che non è di Chrome.
  failed,
}

/// Le schede (target `page`) del testo di `/json/list`. Un testo che non si
/// legge, o una voce senza id: niente. Le pagine delle estensioni, i service
/// worker e i riquadri non sono schede.
List<ChromeTab> chromeTabs(String list) {
  final Object? decoded;
  try {
    decoded = jsonDecode(list);
  } on FormatException {
    return const [];
  }
  if (decoded is! List) return const [];
  final tabs = <ChromeTab>[];
  for (final target in decoded) {
    if (target is! Map) continue;
    final id = target['id'];
    if (target['type'] != 'page' || id is! String || id.isEmpty) continue;
    final title = target['title'];
    final url = target['url'];
    tabs.add(
      ChromeTab(
        id: id,
        host: maskSecretParams(stripBidi(urlHost(url is String ? url : ''))),
        huge: title is String && title.length >= kChromeTitleCap,
      ),
    );
  }
  return tabs;
}

/// Il testo di `/json/list` di [endpoint], al massimo [maxBytes]; null se
/// [endpoint] non è di loopback, se la porta non risponde in [timeout], con
/// un errore o oltre il tetto.
Future<String?> fetchChromeTargetList(
  Uri endpoint, {
  int maxBytes = kChromeTargetListMaxBytes,
  Duration timeout = kChromeTargetTimeout,
}) async {
  if (!_loopback(endpoint)) return null;
  final client = HttpClient()..connectionTimeout = timeout;
  try {
    return await () async {
      final req = await client.getUrl(endpoint.resolve('/json/list'));
      req.followRedirects = false;
      final res = await req.close();
      if (res.statusCode != 200 || res.contentLength > maxBytes) return null;
      final bytes = BytesBuilder(copy: false);
      await for (final chunk in res) {
        if (bytes.length + chunk.length > maxBytes) return null;
        bytes.add(chunk);
      }
      return utf8.decode(bytes.takeBytes(), allowMalformed: true);
    }().timeout(timeout);
  } on Object {
    return null;
  } finally {
    client.close(force: true);
  }
}

/// Chiude la scheda [id] di [endpoint] (`/json/close/<id>`): solo un id
/// fatto come quelli di Chrome, e solo su loopback.
Future<TabClose> closeChromeTarget(
  Uri endpoint,
  String id, {
  Duration timeout = kChromeTargetTimeout,
}) async {
  if (!_loopback(endpoint) || !_targetId.hasMatch(id)) return TabClose.failed;
  final client = HttpClient()..connectionTimeout = timeout;
  try {
    return await () async {
      final req = await client.getUrl(endpoint.resolve('/json/close/$id'));
      req.followRedirects = false;
      final res = await req.close();
      await res.drain<void>();
      return switch (res.statusCode) {
        200 => TabClose.closed,
        404 => TabClose.gone,
        _ => TabClose.failed,
      };
    }().timeout(timeout);
  } on Object {
    return TabClose.failed;
  } finally {
    client.close(force: true);
  }
}

/// Gli id dei target di Chrome: esadecimali (32 cifre su Chrome 158).
final _targetId = RegExp(r'^[0-9A-Fa-f]{1,64}$');

bool _loopback(Uri endpoint) =>
    endpoint.scheme == 'http' &&
    (endpoint.host == 'localhost' ||
        (InternetAddress.tryParse(endpoint.host)?.isLoopback ?? false));
