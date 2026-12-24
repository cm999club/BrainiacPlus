import 'dart:async';

import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../core/google/data_portability.dart';
import '../../../../../core/services/service_logo.dart';
import '../../../../../core/theme/app_icons.dart';
import '../../../../../core/widgets/dialogs/room_dialog.dart';
import '../../../../../core/widgets/service_mark.dart';
import '../../../../connections/github_app_login.dart'
    show githubOpenUrlProvider;
import '../../../../connections/google/google_card.dart'
    show googleStepProvider, GoogleStep;
import '../../../../dashboard/widgets/hud/hud_theme.dart';
import '../../widgets/usage_panel.dart';
import '../expense.dart';
import '../expense_providers.dart';
import '../google_subscriptions.dart';
import 'expense_words.dart';

/// Where a person sees and cancels their own.
final kPlaySubscriptionsUrl = Uri.https(
  'play.google.com',
  '/store/account/subscriptions',
);
final kTakeoutUrl = Uri.https('takeout.google.com', '/');

/// The subscriptions paid through Google Play: asked to Google with the
/// person's own client, or read from a file of Google Takeout.
class GoogleSubscriptionsPanel extends ConsumerWidget {
  const GoogleSubscriptionsPanel({
    super.key,
    required this.imported,
    required this.onFile,
    required this.onFound,
  });

  /// How many of the expenses came from Google.
  final int imported;
  final VoidCallback onFile;
  final ValueChanged<List<GoogleSubscription>> onFound;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final state = ref.watch(googleImportProvider);
    final google = ref.read(googleImportProvider.notifier);
    final connected = ref.watch(googleStepProvider) != GoogleStep.noClient;
    void open(Uri url) => unawaited(ref.read(githubOpenUrlProvider)(url));
    final problem = state.problem;
    return UsagePanel(
      title: l.expGoogle,
      icon: AppIcons.repeat,
      trailing: const ServiceMark(logos: [ServiceLogo.google], size: 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            switch (state.step) {
              GoogleImportStep.signingIn => l.expGoogleSigning,
              GoogleImportStep.waiting => l.expGoogleWaiting,
              GoogleImportStep.ready => l.expGoogleReady(state.found.length),
              GoogleImportStep.error => _problem(l, problem!.problem),
              GoogleImportStep.idle =>
                imported > 0 ? l.expGoogleSome(imported) : l.expGoogleIntro,
            },
            key: const ValueKey('expenses.google.state'),
            style: UsageInk.body.copyWith(
              color: state.step == GoogleImportStep.error
                  ? HudTheme.amber
                  : null,
            ),
          ),
          if (problem?.detail case final d?) ...[
            const SizedBox(height: 4),
            Text(d, style: UsageInk.note),
          ],
          if (state.step == GoogleImportStep.idle) ...[
            const SizedBox(height: 6),
            Text(
              connected ? l.expGoogleNeeds : l.expGoogleNoClient,
              style: UsageInk.note,
            ),
          ],
          const SizedBox(height: 14),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (state.step == GoogleImportStep.ready)
                FilledButton(
                  key: const ValueKey('expenses.google.show'),
                  onPressed: () {
                    onFound(state.found);
                    google.done();
                  },
                  child: Text(l.expGoogleShow),
                )
              else if (state.step == GoogleImportStep.waiting) ...[
                OutlinedButton(
                  key: const ValueKey('expenses.google.look'),
                  onPressed: google.look,
                  child: Text(l.expGoogleLook),
                ),
                TextButton(
                  key: const ValueKey('expenses.google.cancel'),
                  onPressed: google.cancel,
                  child: Text(l.commonCancel),
                ),
              ] else if (connected)
                OutlinedButton(
                  key: const ValueKey('expenses.google.start'),
                  onPressed: state.step == GoogleImportStep.signingIn
                      ? null
                      : () => google.start(l.expGoogleBack),
                  child: Text(l.expGoogleAsk),
                ),
              if (state.step != GoogleImportStep.ready &&
                  state.step != GoogleImportStep.waiting)
                OutlinedButton.icon(
                  key: const ValueKey('expenses.google.file'),
                  onPressed: onFile,
                  icon: const Icon(AppIcons.upload, size: 15),
                  label: Text(l.expGoogleFile),
                ),
              if (problem?.problem == PortabilityProblem.apiOff)
                TextButton(
                  onPressed: () => open(kDataPortabilityEnableUrl),
                  child: Text(l.expGoogleEnable),
                ),
              TextButton(
                onPressed: () => open(kTakeoutUrl),
                child: Text(l.expGoogleTakeout),
              ),
              TextButton(
                onPressed: () => open(kPlaySubscriptionsUrl),
                child: Text(l.expGoogleManage),
              ),
            ],
          ),
        ],
      ),
    );
  }

  static String _problem(AppLocalizations l, PortabilityProblem p) =>
      switch (p) {
        PortabilityProblem.noClient => l.expGoogleNoClient,
        PortabilityProblem.refused => l.expGoogleRefused,
        PortabilityProblem.apiOff => l.expGoogleApiOff,
        PortabilityProblem.expired => l.expGoogleExpired,
        PortabilityProblem.failed => l.expGoogleFailed,
        PortabilityProblem.network => l.expGoogleNetwork,
      };
}

/// Which of the subscriptions found become expenses. The ones that are over
/// are there, not chosen.
class GoogleReviewDialog extends StatefulWidget {
  const GoogleReviewDialog({
    super.key,
    required this.found,
    required this.known,
    required this.now,
  });

  final List<GoogleSubscription> found;

  /// The expenses already imported, by [Expense.source].
  final Map<String, Expense> known;
  final DateTime now;

  @override
  State<GoogleReviewDialog> createState() => _GoogleReviewDialogState();
}

class _GoogleReviewDialogState extends State<GoogleReviewDialog> {
  late final _rows = [...widget.found]
    ..sort((a, b) {
      final (x, y) = (a.active(widget.now), b.active(widget.now));
      return x == y ? a.title.compareTo(b.title) : (x ? -1 : 1);
    });
  late final Set<String> _chosen = {
    for (final s in _rows)
      if (s.active(widget.now) || widget.known.containsKey(s.source)) s.source,
  };

  void _save() => Navigator.of(context).pop([
    for (final s in _rows)
      if (_chosen.contains(s.source))
        s.toExpense(
          id: newExpenseId(),
          now: widget.now,
          old: widget.known[s.source],
        ),
  ]);

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return RoomDialog(
      title: l.expGoogle,
      icon: AppIcons.repeat,
      size: RoomDialogSize.wide,
      body: [
        roomNote(_rows.isEmpty ? l.expGoogleNone : l.expGoogleChoose),
        for (final s in _rows)
          CheckboxListTile(
            key: ValueKey('expenses.google.pick.${s.title}'),
            controlAffinity: ListTileControlAffinity.leading,
            contentPadding: EdgeInsets.zero,
            dense: true,
            value: _chosen.contains(s.source),
            onChanged: (on) => setState(
              () => on ?? false
                  ? _chosen.add(s.source)
                  : _chosen.remove(s.source),
            ),
            title: Text(s.title, style: UsageInk.body),
            subtitle: Text(
              [
                s.amount == null
                    ? l.expNoPrice
                    : formatAmount(s.amount!, s.currency),
                if (s.every != null) recurrenceName(l, s.every),
                if (!s.active(widget.now))
                  l.expEnded
                else if (s.renews case final d?)
                  l.expRenews(expenseDay(context, d, widget.now)),
                if (widget.known.containsKey(s.source)) l.expUpdates,
              ].join(' · '),
              style: UsageInk.note,
            ),
          ),
      ],
      cancel: RoomAction(
        key: const ValueKey('expenses.google.review.cancel'),
        label: l.commonCancel,
        onPressed: () => Navigator.of(context).pop(),
      ),
      primary: RoomAction(
        key: const ValueKey('expenses.google.review.save'),
        label: l.expGoogleImport(_chosen.length),
        tone: RoomActionTone.primary,
        onPressed: _chosen.isEmpty ? null : _save,
      ),
    );
  }
}
