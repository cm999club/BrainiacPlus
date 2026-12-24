/// What the person can decide about a project's cloud spend without going
/// to the project: its cap, and working locally until the month ends. The
/// same choice the chat's cap card writes (`cloud_engines.json`).
library;

import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../../../core/services/cloud/cloud_engine_store.dart';
import '../../../../core/services/cloud/cloud_errors.dart' show formatUsd;
import '../../../../core/services/cloud/cloud_spend_ledger.dart';
import '../../../../core/services/notification_service.dart';
import '../../../../core/widgets/dialogs/room_dialog.dart';
import '../../../settings/providers/cloud_engine_providers.dart';
import '../usage_format.dart';
import '../usage_insights.dart';

/// Through the container, never a `ref`: it can run after a dialog closed
/// over a page that is gone.
void _write(
  ProviderContainer container,
  AppLocalizations l,
  String project,
  ProjectCloudEngine Function(ProjectCloudEngine) change,
) {
  final engine = container.read(cloudEnginesProvider)[project];
  if (engine == null) return;
  if (!container
      .read(cloudEnginesProvider.notifier)
      .set(project, change(engine))) {
    showGlobalSnack(l.usSaveFailed, isError: true);
    return;
  }
  // The chat's «tetto raggiunto» card asked exactly this.
  container.read(cloudCapNoticesProvider.notifier).clear(project);
}

void cloudLocalThisMonth(BuildContext context, String project, DateTime now) =>
    _write(
      ProviderScope.containerOf(context, listen: false),
      context.l10n,
      project,
      (e) => e.copyWith(localUntil: startOfNextMonth(now)),
    );

void cloudBackNow(BuildContext context, String project) => _write(
  ProviderScope.containerOf(context, listen: false),
  context.l10n,
  project,
  (e) => e.copyWith(clearLocalUntil: true),
);

Future<void> changeCloudCap(BuildContext context, CloudBudget budget) async {
  final container = ProviderScope.containerOf(context, listen: false);
  final l = context.l10n;
  final cap = await showRoomDialog<double>(
    context,
    builder: (_) => _CapDialog(
      project: p.basename(budget.project),
      capUsd: budget.engine!.capUsd,
      spentUsd: budget.monthUsd,
    ),
  );
  if (cap == null) return;
  _write(container, l, budget.project, (e) => e.copyWith(capUsd: cap));
}

/// Any cap above zero, also under what was already spent: that is a way to
/// stop, and the dialog says so before it is saved.
class _CapDialog extends StatefulWidget {
  const _CapDialog({
    required this.project,
    required this.capUsd,
    required this.spentUsd,
  });

  final String project;
  final double capUsd;
  final double spentUsd;

  @override
  State<_CapDialog> createState() => _CapDialogState();
}

class _CapDialogState extends State<_CapDialog> {
  late final _cap = TextEditingController(text: formatPlain(widget.capUsd));

  @override
  void dispose() {
    _cap.dispose();
    super.dispose();
  }

  double? get _value {
    final v = parsePlain(_cap.text);
    return v == null || v <= 0 ? null : v;
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final value = _value;
    void save() {
      if (value != null) Navigator.of(context).pop(value);
    }

    final spent = formatUsd(widget.spentUsd);
    return RoomDialog(
      title: l.usCapTitle(widget.project),
      size: RoomDialogSize.compact,
      body: [
        TextField(
          key: const ValueKey('usage.cap.field'),
          controller: _cap,
          autofocus: true,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          onChanged: (_) => setState(() {}),
          onSubmitted: (_) => save(),
          decoration: InputDecoration(
            labelText: l.cloudCapLabel,
            helperMaxLines: 3,
            helperText: value != null && value <= widget.spentUsd
                ? l.usCapStops(spent)
                : l.usCapSpent(spent),
          ),
        ),
      ],
      cancel: RoomAction(
        key: const ValueKey('usage.cap.cancel'),
        label: l.commonCancel,
        onPressed: () => Navigator.of(context).pop(),
      ),
      primary: RoomAction(
        key: const ValueKey('usage.cap.save'),
        label: l.commonSave,
        tone: RoomActionTone.primary,
        onPressed: value == null ? null : save,
        why: value == null ? l.engineCapInvalid : null,
      ),
    );
  }
}
