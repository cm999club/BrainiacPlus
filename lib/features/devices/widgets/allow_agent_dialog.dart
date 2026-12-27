import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'package:brainiac_plus/core/l10n/l10n.dart';
import '../../../core/services/notification_service.dart' show navigatorKey;

/// «Consenti» a un telefono di far lavorare l'agente. La stessa domanda dal
/// pannello Telefoni e quando la chiede il telefono ([asked]).
class AllowAgentDialog extends StatelessWidget {
  final String name;

  /// L'ha chiesta il telefono: il dialogo compare da solo, quindi il fuoco
  /// sta su «Annulla» e un Invio che la persona stava per battere non
  /// consente niente.
  final bool asked;

  const AllowAgentDialog({super.key, required this.name, this.asked = false});

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    return AlertDialog(
      title: Text(asked ? t.ldvPhoneAsksQ(name) : t.ldvAllowAgentQ(name)),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460),
        child: Text(t.ldvAllowAgentBody),
      ),
      actions: [
        TextButton(
          key: const ValueKey('devices.agent.cancel'),
          autofocus: asked,
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(t.commonCancel),
        ),
        FilledButton(
          key: const ValueKey('devices.agent.confirm'),
          onPressed: () => Navigator.of(context).pop(true),
          child: Text(t.ldvAllow),
        ),
      ],
    );
  }
}

/// La domanda di un telefono, sopra qualunque pagina del computer. Senza
/// risposta entro [timeout] si chiude da sola e vale no.
Future<bool> askAllowAgent(String name, {required Duration timeout}) async {
  final navigator = navigatorKey.currentState;
  final context = navigatorKey.currentContext;
  if (navigator == null || context == null) return false;
  final route = DialogRoute<bool>(
    context: context,
    barrierDismissible: false,
    builder: (_) => AllowAgentDialog(name: name, asked: true),
  );
  final answer = navigator.push(route);
  final timer = Timer(timeout, () {
    if (route.isActive) navigator.removeRoute(route, false);
  });
  try {
    return await answer ?? false;
  } finally {
    timer.cancel();
  }
}
