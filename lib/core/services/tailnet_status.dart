import 'dart:convert';
import 'dart:io';

/// Lo stato della tailnet, come lo racconta Tailscale stesso.
///
/// Serve a una promessa precisa: il QR di appaiamento porta un indirizzo
/// 100.x che vale «da ovunque nel mondo» — ma solo finché la tailnet è
/// davvero su e la chiave del nodo non è scaduta. Mostrare quell'indirizzo
/// senza sapere se funziona sarebbe la bugia più elegante dell'app.
class TailnetHealth {
  /// True quando questo computer è connesso alla tailnet adesso.
  final bool active;

  /// Il nome del nodo, come si vede dagli altri dispositivi.
  final String? selfName;

  /// Quando scade la chiave del nodo: alla scadenza il computer esce dalla
  /// tailnet e da fuori casa diventa irraggiungibile, senza preavviso.
  final DateTime? keyExpiry;

  /// Quanti altri dispositivi risultano online adesso.
  final int onlinePeers;

  /// Quanti dispositivi sono appaiati in tutto.
  final int totalPeers;

  const TailnetHealth({
    required this.active,
    this.selfName,
    this.keyExpiry,
    this.onlinePeers = 0,
    this.totalPeers = 0,
  });

  static const unavailable = TailnetHealth(active: false);

  /// Giorni che mancano alla scadenza; null quando non c'è scadenza.
  int? daysToExpiry({DateTime? now}) {
    final expiry = keyExpiry;
    if (expiry == null) return null;
    return expiry.difference(now ?? DateTime.now()).inDays;
  }

  /// True quando la scadenza è abbastanza vicina da meritare un avviso.
  ///
  /// Tre settimane: abbastanza presto da poterci fare qualcosa con calma,
  /// abbastanza tardi da non diventare un allarme che si impara a ignorare.
  bool expiringSoon({DateTime? now}) {
    final days = daysToExpiry(now: now);
    return days != null && days <= 21;
  }
}

/// Legge lo stato dal JSON di `tailscale status --json`.
///
/// Pura e separata dal processo: il formato è di qualcun altro e può
/// cambiare, quindi la lettura deve essere verificabile senza una tailnet.
TailnetHealth parseTailnetStatus(String raw) {
  try {
    final json = jsonDecode(raw);
    if (json is! Map<String, dynamic>) return TailnetHealth.unavailable;

    final self = json['Self'];
    final selfMap = self is Map<String, dynamic> ? self : const {};
    // BackendState è la verità sullo stato del tunnel: «Running» significa
    // connesso; «Stopped»/«NeedsLogin» significano che l'indirizzo 100.x
    // esiste nell'interfaccia ma non porta da nessuna parte.
    final state = json['BackendState']?.toString();
    final active = state == 'Running' && selfMap['Online'] == true;

    final peers = json['Peer'];
    var online = 0;
    var total = 0;
    if (peers is Map) {
      for (final peer in peers.values) {
        if (peer is! Map) continue;
        total++;
        if (peer['Online'] == true) online++;
      }
    }

    return TailnetHealth(
      active: active,
      selfName: selfMap['HostName']?.toString(),
      keyExpiry: DateTime.tryParse(selfMap['KeyExpiry']?.toString() ?? ''),
      onlinePeers: online,
      totalPeers: total,
    );
  } catch (_) {
    return TailnetHealth.unavailable;
  }
}

/// Chiede a Tailscale come sta. [run] è iniettabile per i test.
Future<TailnetHealth> readTailnetHealth({
  Future<ProcessResult> Function(String, List<String>)? run,
}) async {
  try {
    final result = await (run ?? Process.run)('tailscale', [
      'status',
      '--json',
    ]).timeout(const Duration(seconds: 4));
    if (result.exitCode != 0) return TailnetHealth.unavailable;
    return parseTailnetStatus(result.stdout.toString());
  } catch (_) {
    // Tailscale non installato, non nel PATH, o lento a rispondere: non è
    // un errore da mostrare, è semplicemente «nessuna tailnet».
    return TailnetHealth.unavailable;
  }
}
