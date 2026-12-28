import 'dart:async';

import '../../../core/services/device_link/linked_device.dart';
import '../../ai_assistant/models/agent_mode.dart';
import 'phone_session_api.dart';

/// Quanto la domanda aspetta sullo schermo del computer: il tempo di
/// arrivarci da un'altra stanza.
const kAgentAccessAskTimeout = Duration(minutes: 10);

/// Dopo un «no» lo stesso telefono non richiede subito: una domanda che
/// ricompare finisce confermata per stanchezza.
const kAgentAccessCooldown = Duration(minutes: 1);

/// Mostra sul computer la domanda per [device]; vero solo con un clic su
/// «Consenti».
typedef AskAgentAccess = Future<bool> Function(LinkedDevice device);

/// «Può far lavorare l'agente», chiesto dal telefono (2026-12-27).
///
/// Il telefono chiede soltanto: il permesso lo dà un clic sul computer,
/// come dal pannello Telefoni, e chi invia lo rilegge a ogni messaggio.
/// Una domanda per volta in tutto il computer.
class PhoneAgentAccess {
  PhoneAgentAccess({
    required this.device,
    required this.ask,
    required this.allow,
    required this.mode,
    required this.setAgentMode,
    required this.changed,
    DateTime Function()? clock,
  }) : _now = clock ?? DateTime.now;

  /// Il dispositivo con questo id adesso, o null se non è più collegato.
  final LinkedDevice? Function(String id) device;
  final AskAgentAccess ask;
  final Future<void> Function(String id) allow;
  final AgentMode Function() mode;
  final void Function() setAgentMode;

  /// Qualcosa è cambiato: i telefoni rileggono.
  final void Function() changed;
  final DateTime Function() _now;

  String? _asking;
  final _refusedAt = <String, DateTime>{};

  Map<String, Object?> state(String deviceId) => {
    'allowed': _allowed(deviceId),
    'mode': mode().name,
    'asking': _asking == deviceId,
    'refused': _refusedAt.containsKey(deviceId),
  };

  bool _allowed(String id) => device(id)?.canRunAgent == true;

  Map<String, Object?> handle(String method, String deviceId) {
    switch (method) {
      case 'agent.access':
        break;
      case 'agent.access.ask':
        _begin(deviceId);
      case 'agent.mode':
        // Dal telefono si accende solo «Agente», e solo col permesso: è
        // quello che il permesso promette.
        if (!_allowed(deviceId)) {
          throw const PhoneApiError(
            'refused',
            'Prima serve il permesso di far lavorare l\'agente, dal computer.',
          );
        }
        if (mode() != AgentMode.agent) {
          setAgentMode();
          changed();
        }
      default:
        throw PhoneApiError('unknownMethod', method);
    }
    return state(deviceId);
  }

  void _begin(String id) {
    final who = device(id);
    if (who == null || who.legacy) {
      throw const PhoneApiError(
        'refused',
        'Questo telefono va ricollegato dal computer.',
      );
    }
    if (who.canRunAgent || _asking == id) return;
    if (_asking != null) {
      throw const PhoneApiError(
        'busy',
        'Sul computer c\'è già la domanda di un altro telefono.',
      );
    }
    final no = _refusedAt[id];
    if (no != null && _now().difference(no) < kAgentAccessCooldown) {
      throw const PhoneApiError(
        'refused',
        'Sul computer hanno appena detto di no: riprova fra un minuto.',
      );
    }
    _refusedAt.remove(id);
    _asking = id;
    changed();
    unawaited(_wait(who));
  }

  Future<void> _wait(LinkedDevice who) async {
    var yes = false;
    try {
      yes = await ask(who);
      // Scollegato, o ricollegato con un altro token, mentre si aspettava:
      // quel sì non era per lui.
      if (yes && device(who.id)?.token == who.token) {
        await allow(who.id);
      }
    } catch (_) {
      yes = false;
    } finally {
      _asking = null;
      if (!yes) _refusedAt[who.id] = _now();
      changed();
    }
  }
}
