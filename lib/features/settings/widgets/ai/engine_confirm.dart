import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/services/close_reminder.dart';
import '../../../../core/services/local_ai_presets.dart';
import '../../models/extended_settings.dart';
import 'model_params/model_params_text.dart' show engineShortName;

/// Asks before a stop, a restart or a model change of an engine (spec
/// 2026-11-21-engine-deck, §5.2).
///
/// The dialog has [title], then — each present one on its own line —
/// [lead], one `• label — state` line per item of [work], and [note]. The
/// actions are «Annulla» and [confirmLabel]; true only when the person
/// pressed [confirmLabel]: «Annulla», Esc or a tap outside answer false.
/// One dialog for every engine button, so they all name the work the same
/// way.
Future<bool> confirmEngineAction(
  BuildContext context, {
  required String title,
  String? lead,
  List<RunningWorkItem> work = const [],
  required String confirmLabel,
  String? note,
}) async {
  final lines = <String>[
    ?lead,
    for (final w in work) '• ${w.label} — ${w.state}',
    ?note,
  ];
  final ok = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(title),
      content: lines.isEmpty ? null : Text(lines.join('\n')),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(context.l10n.commonCancel),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(true),
          child: Text(confirmLabel),
        ),
      ],
    ),
  );
  return ok == true;
}

/// Whether [engine] may be stopped now — or, with [restart], restarted —
/// asking first where §5.2 says so. True when nothing needs asking or the
/// person confirmed.
///
/// - DS4 and Qwen ask only when [work], the work on that engine, is not
///   empty, and name it: a question at every stop would be one more click
///   for nothing.
/// - Ollama always asks: the password dialog follows, and it is the
///   default reserve. Without work it says what stopping costs in its role
///   (in use, the reserve, or neither); a restart, that it is silent for a
///   few seconds.
///
/// The engine card's buttons, the model menus' restarts and the reserve in
/// «Instradamento» ask through here. A GPU note stops only DS4 or Qwen and
/// reads no settings: it applies the same rule with [confirmEngineAction].
Future<bool> confirmEngineStop(
  BuildContext context, {
  required LocalAiBackend engine,
  required List<RunningWorkItem> work,
  required ExtendedAppSettings settings,
  bool restart = false,
}) {
  final t = context.l10n;
  final name = engineShortName(engine, t);
  final title = restart ? t.ecRestartQ(name) : t.ecStopQ(name);
  final confirmLabel = restart ? t.ecRestart : t.ecStop;
  final lead = work.isEmpty
      ? null
      : restart
      ? t.ecRestartLead(name)
      : t.ecStopLead(name);
  if (engine != LocalAiBackend.ollama) {
    if (work.isEmpty) return Future.value(true);
    return confirmEngineAction(
      context,
      title: title,
      lead: lead,
      work: work,
      confirmLabel: confirmLabel,
    );
  }
  return confirmEngineAction(
    context,
    title: title,
    lead: lead ?? _ollamaCost(restart: restart, settings: settings, t: t),
    work: work,
    confirmLabel: confirmLabel,
    note: t.ecPassword,
  );
}

/// What stopping or restarting Ollama costs when nothing runs on it: a
/// restart is a few silent seconds; a stop moves the chat to Ollama's own
/// reserve when Ollama is the engine in use (DS4 by default; whether it
/// answers is not known here, so it says «se risponde»), or ends it with
/// the passage to the reserve turned off; it removes the safety net when
/// Ollama is the reserve. Null when it is neither.
String? _ollamaCost({
  required bool restart,
  required ExtendedAppSettings settings,
  required AppLocalizations t,
}) {
  if (restart) return t.ecOllamaSilent;
  if (LocalAiPresets.parse(settings.aiBackendPreset) == LocalAiBackend.ollama) {
    final ownReserve = settings.aiTarget.fallbackBaseUrl;
    if (settings.aiFailoverEnabled && ownReserve != null) {
      final other = engineShortName(
        LocalAiPresets.backendForUrl(ownReserve),
        t,
      );
      return t.ecOllamaToOther(other);
    }
    return t.ecOllamaStopsChat;
  }
  final reserveUrl = settings.aiTarget.fallbackBaseUrl ?? '';
  if (settings.aiFailoverEnabled &&
      LocalAiPresets.backendForUrl(reserveUrl) == LocalAiBackend.ollama) {
    return t.ecOllamaReserve;
  }
  return null;
}
