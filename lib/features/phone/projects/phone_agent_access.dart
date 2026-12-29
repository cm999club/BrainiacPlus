import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_icons.dart';
import '../../../core/widgets/cosmic/cosmic_backdrop.dart';
import '../../dashboard/widgets/hud/hud_contrast.dart';
import '../phone_messages.dart';
import '../phone_session_client.dart';
import 'phone_session_providers.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// Cosa può fare l'agente da questo telefono, come lo dice il computer
/// (`agent.access`).
class PhoneAccessState {
  /// «Può far lavorare l'agente» è acceso per questo telefono.
  final bool allowed;

  /// `chat`, `plan` o `agent`: la modalità del computer.
  final String mode;

  /// La domanda è sullo schermo del computer adesso.
  final bool asking;

  /// L'ultima domanda è finita senza un sì.
  final bool refused;

  const PhoneAccessState({
    required this.allowed,
    required this.mode,
    this.asking = false,
    this.refused = false,
  });

  factory PhoneAccessState.fromJson(Map<String, Object?> raw) =>
      PhoneAccessState(
        allowed: raw['allowed'] == true,
        mode: raw['mode']?.toString() ?? 'agent',
        asking: raw['asking'] == true,
        refused: raw['refused'] == true,
      );

  /// Quello che si scrive da qui fa lavorare l'agente.
  bool get works => allowed && mode == 'agent';
}

/// La persona ha chiuso l'invito: fino al prossimo avvio non torna.
final phoneAccessDismissedProvider = StateProvider<bool>((_) => false);

/// Perché da qui il Core parla soltanto, e il modo di cambiarlo: chiedere il
/// permesso al computer (il sì si dà là) o passare ad Agente. Non si vede
/// quando l'agente può già lavorare, né con un computer di prima.
class PhoneAgentAccess extends ConsumerStatefulWidget {
  /// Rimanda l'ultima richiesta, quando il permesso arriva mentre si guarda.
  /// Null: non c'è niente da rimandare.
  final VoidCallback? onResend;

  /// Si può chiudere (in chat, dove conversare può bastare).
  final bool dismissible;

  /// Lo stato appena letto; null con un computer che non lo dice.
  final ValueChanged<PhoneAccessState?>? onState;

  const PhoneAgentAccess({
    super.key,
    this.onResend,
    this.dismissible = false,
    this.onState,
  });

  @override
  ConsumerState<PhoneAgentAccess> createState() => _PhoneAgentAccessState();
}

class _PhoneAgentAccessState extends ConsumerState<PhoneAgentAccess> {
  PhoneAccessState? _state;
  StreamSubscription<PhoneEvent>? _events;
  var _calling = false;
  String? _error;

  /// È diventato possibile mentre si guardava: si propone di rimandare.
  var _justOpened = false;

  @override
  void initState() {
    super.initState();
    _events = ref.read(phoneSessionClientProvider).events.listen((e) {
      if (e.event == 'agent.access') unawaited(_read());
    });
    unawaited(_read());
  }

  @override
  void dispose() {
    _events?.cancel();
    super.dispose();
  }

  Future<void> _read() async {
    try {
      final raw = await ref
          .read(phoneSessionClientProvider)
          .call('agent.access');
      _take(raw);
    } on PhoneApiException catch (e) {
      if (mounted && e.code == 'unknownMethod') widget.onState?.call(null);
    }
  }

  void _take(Map<String, Object?> raw) {
    if (!mounted) return;
    final next = PhoneAccessState.fromJson(raw);
    setState(() {
      if (next.works) {
        if (_state != null && !_state!.works) _justOpened = true;
      } else {
        _justOpened = false;
      }
      _state = next;
      _error = null;
    });
    widget.onState?.call(next);
  }

  Future<void> _call(String method) async {
    if (_calling) return;
    setState(() {
      _calling = true;
      _error = null;
    });
    try {
      _take(await ref.read(phoneSessionClientProvider).call(method));
    } on PhoneApiException catch (e) {
      if (mounted) {
        setState(() => _error = phoneActionFailureText(e, context.l10n));
      }
    } finally {
      if (mounted) setState(() => _calling = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    // Tornato il collegamento, il permesso può essere cambiato.
    ref.listen(phoneLinkProvider.select((s) => s.connected), (was, up) {
      if (up && was != true) unawaited(_read());
    });
    final s = _state;
    if (s == null) return const SizedBox.shrink();
    final t = context.l10n;
    if (s.works) {
      final resend = widget.onResend;
      if (!_justOpened || resend == null) return const SizedBox.shrink();
      return _card(
        icon: AppIcons.check,
        tint: Neon.lilac,
        title: t.pacReadyTitle,
        body: t.pacReadyBody,
        action: t.pacResend,
        actionKey: 'phone.access.resend',
        onAction: () {
          setState(() => _justOpened = false);
          resend();
        },
        onClose: () => setState(() => _justOpened = false),
      );
    }
    if (s.allowed) {
      return _card(
        icon: AppIcons.ai,
        title: s.mode == 'plan' ? t.pacPlanTitle : t.pacChatTitle,
        body: t.pacModeBody,
        action: t.pacUseAgent,
        actionKey: 'phone.access.mode',
        onAction: () => _call('agent.mode'),
      );
    }
    if (s.asking) {
      return _card(waiting: true, title: t.pacWaitTitle, body: t.pacWaitBody);
    }
    if (widget.dismissible && ref.watch(phoneAccessDismissedProvider)) {
      return const SizedBox.shrink();
    }
    return _card(
      icon: AppIcons.lock,
      title: s.refused ? t.pacNoTitle : t.pacTitle,
      body: t.pacBody,
      action: s.refused ? t.pacAskAgain : t.pacAsk,
      actionKey: 'phone.access.ask',
      onAction: () => _call('agent.access.ask'),
      onClose: widget.dismissible
          ? () => ref.read(phoneAccessDismissedProvider.notifier).state = true
          : null,
    );
  }

  Widget _card({
    IconData? icon,
    Color tint = Neon.peach,
    bool waiting = false,
    required String title,
    required String body,
    String? action,
    String? actionKey,
    VoidCallback? onAction,
    VoidCallback? onClose,
  }) {
    final error = _error;
    return Semantics(
      container: true,
      liveRegion: true,
      child: Container(
        key: const ValueKey('phone.access'),
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        decoration: BoxDecoration(
          color: Neon.deep.withValues(alpha: 0.92),
          borderRadius: BorderRadius.circular(13),
          border: Border.all(color: tint.withValues(alpha: 0.45)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: waiting
                      ? SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: tint,
                          ),
                        )
                      : Icon(icon, size: 20, color: tint),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        error ?? body,
                        style: TextStyle(
                          fontSize: 13,
                          height: 1.35,
                          color: error == null
                              ? hudMuted(context, 0.8)
                              : Neon.peach,
                        ),
                      ),
                    ],
                  ),
                ),
                if (onClose != null)
                  SizedBox(
                    width: 40,
                    height: 40,
                    child: IconButton(
                      key: const ValueKey('phone.access.close'),
                      padding: EdgeInsets.zero,
                      tooltip: context.l10n.commonClose,
                      onPressed: onClose,
                      icon: const Icon(AppIcons.close, size: 18),
                      color: Colors.white70,
                    ),
                  ),
              ],
            ),
            if (action != null) ...[
              const SizedBox(height: 10),
              FilledButton(
                key: ValueKey<String>(actionKey ?? 'phone.access.action'),
                onPressed: _calling ? null : onAction,
                style: FilledButton.styleFrom(
                  backgroundColor: Neon.violet,
                  foregroundColor: Colors.white,
                  minimumSize: const Size.fromHeight(48),
                  shape: const RoundedRectangleBorder(
                    borderRadius: BorderRadius.all(Radius.circular(12)),
                  ),
                ),
                child: Text(action),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
