import 'package:material_ui/material_ui.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../dashboard/providers/brand_apply_provider.dart';
import '../../controllers/ai_chat_controller.dart' show composerPrefillProvider;
import 'kit_review_dialog.dart';

/// How many failure lines the snackbar shows before «e altri N».
const int _maxMessages = 3;

/// «Applica al progetto»: plans what the Kit can write for the project at
/// [projectPath], opens the review, and — once the user has applied — says
/// what was written and offers «Collega con l'agente», which drops the brief
/// for the project's stack in the chat composer (the user reads it and sends
/// it: nothing runs by itself).
///
/// The one flow behind both entry points, the identity panel's button and the
/// Kit card's «Riapplica». One at a time: while a review is open or an apply
/// runs, another call returns at once (and both buttons show it:
/// [brandApplyBusyProvider]). [onApplied] is called after an apply,
/// whatever it wrote, so the Kit card reads its files again.
Future<void> applyKitToProject(
  BuildContext context, {
  required String projectPath,
  VoidCallback? onApplied,
}) async {
  // The container outlives the screen the snackbar's action is pressed from.
  final container = ProviderScope.containerOf(context, listen: false);
  final controller = container.read(brandApplyControllerProvider);
  if (!controller.tryBegin()) return;
  try {
    final plan = await controller.plan(projectPath);
    if (!context.mounted) return;
    if (plan == null) {
      _say(context, context.l10n.kitNoIdentity);
      return;
    }
    final outcome = await showKitReview(
      context,
      projectPath: projectPath,
      plans: plan.plans,
      identity: plan.identity,
    );
    if (outcome == null) return;
    onApplied?.call();
    if (!context.mounted) return;
    final brief = controller.briefFor(
      projectPath,
      plans: plan.plans,
      outcome: outcome,
    );
    _report(context, container, outcome, brief);
  } finally {
    controller.end();
  }
}

void _say(BuildContext context, String message) => ScaffoldMessenger.maybeOf(
  context,
)?.showSnackBar(SnackBar(content: Text(message)));

/// «7 file scritti», «2 file scritti · 1 cancellato», «1 file scritto · 2 non
/// scritti», and under it why. A deletion is in [KitApplyOutcome.written]
/// too: it is counted as removed, not as written. An apply that touched no
/// file but brought the ledger in line (the files were already right) says
/// «Nessun file scritto: registro aggiornato»: the Kit card's «Identità
/// modificata, non applicata» going away is its doing.
void _report(
  BuildContext context,
  ProviderContainer container,
  KitApplyOutcome outcome,
  String? brief,
) {
  final t = context.l10n;
  final removed = outcome.removed.length;
  final done = outcome.written.length - removed;
  final failed = outcome.failed.length;
  final head = StringBuffer(
    done == 0
        ? outcome.written.isEmpty && outcome.recorded.isNotEmpty
              ? t.kitNoneWrittenLedger
              : t.kitNoneWritten
        : t.kitWritten(done),
  );
  if (removed > 0) {
    head.write(' · ${t.kitRemoved(removed)}');
  }
  if (failed > 0) {
    head.write(' · ${t.kitFailed(failed)}');
  }
  final shown = outcome.messages.take(_maxMessages).toList();
  final more = outcome.messages.length - shown.length;
  if (more > 0) shown.add(t.kitMore(more));

  ScaffoldMessenger.maybeOf(context)?.showSnackBar(
    SnackBar(
      duration: const Duration(seconds: 20),
      showCloseIcon: true,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(head.toString()),
          for (final line in shown)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(line, style: const TextStyle(fontSize: 12)),
            ),
        ],
      ),
      action: brief == null
          ? null
          : SnackBarAction(
              label: t.kitLinkAgent,
              onPressed: () =>
                  container.read(composerPrefillProvider.notifier).state =
                      brief,
            ),
    ),
  );
}
