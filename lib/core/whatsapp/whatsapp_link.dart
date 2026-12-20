import '../image_engine/io/comfy_container.dart' show ContainerVerdict;
import 'io/openwa_container.dart';
import 'openwa_client.dart';
import 'whatsapp_store.dart';

/// Where the personal WhatsApp is, step by step, for the card in
/// «Connessioni» (spec 2026-12-10-whatsapp-personale-design, phase F0).
enum WhatsappStep {
  /// No docker binary on this machine.
  noDocker,

  /// Docker is there but does not answer (permission, daemon off).
  dockerUnavailable,

  /// The container was never created from `~/ai/compose/whatsapp.yml`.
  containerMissing,

  /// A container `openwa-personale` that is not from our compose file.
  notOurs,

  /// Ours, stopped.
  stopped,

  /// Ours, running, OpenWA not answering yet.
  starting,

  /// OpenWA answers, but the admin key is missing or refused.
  noAdminKey,

  /// Everything ready, no session linked yet: «Collega».
  notLinked,

  /// The session is getting ready (created, initializing).
  preparing,

  /// The code to scan is on screen.
  qr,

  /// The phone scanned it; WhatsApp is finishing.
  authenticating,

  /// Linked.
  ready,

  /// Was linked; the phone unlinked it or the connection fell.
  disconnected,

  /// OpenWA says the session failed or needs an action.
  failed,
}

/// What the card shows.
class WhatsappLinkState {
  const WhatsappLinkState(
    this.step, {
    this.phone,
    this.pushName,
    this.qr,
    this.message,
    this.details = const [],
  });

  final WhatsappStep step;
  final String? phone;
  final String? pushName;
  final WaQr? qr;

  /// Why, for the steps that have a reason (Docker, OpenWA, the session).
  final String? message;

  /// What was read, line by line, for «Dettagli» under the card: the
  /// container, OpenWA's health, the session's own status and last error,
  /// the request that failed. Never a key.
  final List<String> details;

  /// Whether the card should ask again soon by itself: the steps that
  /// change without the person (a container starting, a code that expires,
  /// a phone that is finishing).
  bool get moving =>
      step == WhatsappStep.starting ||
      step == WhatsappStep.preparing ||
      step == WhatsappStep.qr ||
      step == WhatsappStep.authenticating;
}

/// Reads and drives the link. Every piece is injected: the container door,
/// the store of keys, and how a client is made for a key.
class WhatsappLink {
  WhatsappLink({
    required this.container,
    required this.store,
    required this.clientFor,
  });

  final OpenWaContainerControl container;
  final WhatsappStore store;
  final OpenWaClient Function(String apiKey) clientFor;

  static const viewerKeyName = 'brainiacplus-lettura';
  static const operatorKeyName = 'brainiacplus-invio';

  /// Where things are now. Never throws: a failure is a step with a message,
  /// and every state carries what was read in [WhatsappLinkState.details].
  Future<WhatsappLinkState> read() async {
    final d = <String>[];
    final s = await _read(d);
    return WhatsappLinkState(
      s.step,
      phone: s.phone,
      pushName: s.pushName,
      qr: s.qr,
      message: s.message,
      details: d,
    );
  }

  Future<WhatsappLinkState> _read(List<String> d) async {
    final lookup = await container.inspect();
    final running = lookup.info == null
        ? ''
        : (lookup.running ? ', acceso' : ', fermo');
    final why = lookup.reason == null ? '' : ' (${lookup.reason})';
    d.add(
      'Container ${OpenWaContainerControl.containerName}: '
      '${lookup.verdict.name}$running$why',
    );
    switch (lookup.verdict) {
      case ContainerVerdict.noDocker:
        return WhatsappLinkState(WhatsappStep.noDocker, message: lookup.reason);
      case ContainerVerdict.dockerUnavailable:
        return WhatsappLinkState(
          WhatsappStep.dockerUnavailable,
          message: lookup.reason,
        );
      case ContainerVerdict.missing:
        return const WhatsappLinkState(WhatsappStep.containerMissing);
      case ContainerVerdict.notOurs:
        return const WhatsappLinkState(
          WhatsappStep.notOurs,
          message: OpenWaContainerControl.notOursMessage,
        );
      case ContainerVerdict.ours:
        break;
    }
    if (!lookup.running) return const WhatsappLinkState(WhatsappStep.stopped);

    final admin = store.readKey(WhatsappStore.adminKeyFile);
    final client = clientFor(admin ?? '');
    try {
      final healthy = await client.healthy();
      d.add(
        'OpenWA su ${client.base}: ${healthy ? 'risponde' : 'non risponde'}',
      );
      if (!healthy) return const WhatsappLinkState(WhatsappStep.starting);
      if (admin == null) {
        d.add('Chiave admin: manca in ~/.brainiac/whatsapp');
        return const WhatsappLinkState(WhatsappStep.noAdminKey);
      }
      final id = store.readSessionId();
      if (id == null) {
        d.add('Sessione: nessuna salvata');
        return const WhatsappLinkState(WhatsappStep.notLinked);
      }
      final WaSession s;
      try {
        s = await client.session(id);
      } on OpenWaException catch (e) {
        d.add(e.debugLine);
        if (e.statusCode == 401) {
          return WhatsappLinkState(WhatsappStep.noAdminKey, message: e.message);
        }
        if (e.statusCode == 404) {
          return const WhatsappLinkState(WhatsappStep.notLinked);
        }
        rethrow;
      }
      d.add(
        'Sessione ${s.name.isEmpty ? id : s.name} ($id): ${s.statusRaw}'
        '${s.lastError == null ? '' : ' · ultimo errore: ${s.lastError}'}',
      );
      return await _stateOf(client, s);
    } on OpenWaException catch (e) {
      if (d.isEmpty || d.last != e.debugLine) d.add(e.debugLine);
      return WhatsappLinkState(WhatsappStep.failed, message: e.message);
    } finally {
      client.close();
    }
  }

  Future<WhatsappLinkState> _stateOf(OpenWaClient client, WaSession s) async {
    switch (s.status) {
      case WaSessionStatus.ready:
        return WhatsappLinkState(
          WhatsappStep.ready,
          phone: s.phone,
          pushName: s.pushName,
        );
      case WaSessionStatus.qrReady:
        try {
          final qr = await client.qr(s.id);
          if (qr.pngBytes != null) {
            return WhatsappLinkState(WhatsappStep.qr, qr: qr);
          }
        } on OpenWaException {
          // The code expired between the two calls: the next read has it.
        }
        return const WhatsappLinkState(WhatsappStep.preparing);
      case WaSessionStatus.authenticating:
        return const WhatsappLinkState(WhatsappStep.authenticating);
      case WaSessionStatus.created:
      case WaSessionStatus.initializing:
        return const WhatsappLinkState(WhatsappStep.preparing);
      case WaSessionStatus.disconnected:
        return WhatsappLinkState(
          WhatsappStep.disconnected,
          message: s.lastError,
        );
      case WaSessionStatus.actionRequired:
      case WaSessionStatus.failed:
      case WaSessionStatus.unknown:
        return WhatsappLinkState(WhatsappStep.failed, message: s.lastError);
    }
  }

  /// «Collega»: the personal session (found by name, or made), its id in
  /// the store, the reading and sending keys limited to it, then started.
  /// Throws [OpenWaException] with a message for the person.
  Future<void> link({void Function(String line)? onStep}) async {
    void log(String line) => onStep?.call(line);
    final admin = store.readKey(WhatsappStore.adminKeyFile);
    if (admin == null) {
      throw const OpenWaException('Manca la chiave admin di OpenWA.');
    }
    final client = clientFor(admin);
    try {
      var id = store.readSessionId();
      if (id != null) {
        try {
          await client.session(id);
        } on OpenWaException catch (e) {
          if (e.statusCode != 404) rethrow;
          id = null;
        }
      }
      if (id == null) {
        final existing = (await client.listSessions())
            .where((s) => s.name == kWhatsappSessionName)
            .toList();
        id = existing.isNotEmpty
            ? existing.first.id
            : (await client.createSession(kWhatsappSessionName)).id;
        log(
          existing.isNotEmpty
              ? 'Sessione «$kWhatsappSessionName» trovata: $id'
              : 'Sessione «$kWhatsappSessionName» creata: $id',
        );
        await store.writeSessionId(id);
      }
      if (store.readKey(WhatsappStore.viewerKeyFile) == null) {
        final k = await client.createApiKey(
          name: viewerKeyName,
          role: 'viewer',
          allowedSessions: [id],
        );
        await store.writeKey(WhatsappStore.viewerKeyFile, k.apiKey);
        log('Chiave di lettura creata');
      }
      if (store.readKey(WhatsappStore.operatorKeyFile) == null) {
        final k = await client.createApiKey(
          name: operatorKeyName,
          role: 'operator',
          allowedSessions: [id],
        );
        await store.writeKey(WhatsappStore.operatorKeyFile, k.apiKey);
        log('Chiave d\'invio creata');
      }
      await _start(client, id, log);
    } on OpenWaException catch (e) {
      log(e.debugLine);
      rethrow;
    } finally {
      client.close();
    }
  }

  /// Starts the session so that a new code or the reconnection comes.
  ///
  /// OpenWA keeps the engine of a session that the phone dropped
  /// (`disconnected`) and answers `400 Session is already started` to a
  /// start: the «Collega di nuovo» that failed on 2026-12-14. So a session
  /// that is down is stopped first, and a start refused that way gets one
  /// stop and one more start. A session already starting, or with its code
  /// on screen, is left as it is.
  Future<void> _start(
    OpenWaClient client,
    String id,
    void Function(String) log,
  ) async {
    final s = await client.session(id);
    log('Sessione $id: ${s.statusRaw}');
    switch (s.status) {
      case WaSessionStatus.ready:
      case WaSessionStatus.qrReady:
      case WaSessionStatus.authenticating:
      case WaSessionStatus.initializing:
        log('Già in corso: niente da riavviare.');
        return;
      case WaSessionStatus.disconnected:
      case WaSessionStatus.failed:
      case WaSessionStatus.actionRequired:
        await _stopQuietly(client, id, log);
      case WaSessionStatus.created:
      case WaSessionStatus.unknown:
        break;
    }
    try {
      await client.startSession(id);
      log('POST start: partita');
    } on OpenWaException catch (e) {
      if (!e.alreadyStarted) rethrow;
      log(e.debugLine);
      if ((e.raw ?? e.message).contains('starting')) return;
      await _stopQuietly(client, id, log);
      await client.startSession(id);
      log('POST start dopo lo stop: partita');
    }
  }

  /// A stop that may find nothing to stop: only a refused key stops the
  /// action, the rest goes on to the start, which says the real reason.
  Future<void> _stopQuietly(
    OpenWaClient client,
    String id,
    void Function(String) log,
  ) async {
    try {
      await client.stopSession(id);
      log('POST stop: fermata');
    } on OpenWaException catch (e) {
      log(e.debugLine);
      if (e.statusCode == 401 || e.statusCode == 403) rethrow;
    }
  }
}
