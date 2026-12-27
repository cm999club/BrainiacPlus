import 'dart:async';

import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../core/google/data_portability.dart';
import '../../../../../core/google/gmail_receipts.dart';
import '../../../../../core/services/service_logo.dart';
import '../../../../../core/theme/app_icons.dart';
import '../../../../../core/widgets/dialogs/room_dialog.dart';
import '../../../../../core/widgets/service_mark.dart';
import '../../../../connections/connections_screen.dart';
import '../../../../connections/github_app_login.dart'
    show githubOpenUrlProvider;
import '../../../../connections/google/google_card.dart'
    show googleStepProvider, GoogleStep;
import '../../../../dashboard/widgets/hud/hud_theme.dart';
import '../../widgets/usage_panel.dart';
import '../expense.dart';
import '../expense_providers.dart';
import '../google_subscriptions.dart';
import '../play_receipts.dart';
import 'expense_words.dart';

/// Where a person sees and cancels their own.
final kPlaySubscriptionsUrl = Uri.https(
  'play.google.com',
  '/store/account/subscriptions',
);
final kTakeoutUrl = Uri.https('takeout.google.com', '/');

/// The subscriptions paid through Google Play. The way in is the Google
/// connection the person already has: it reads the receipts in Gmail. The
/// export, by file or with a sign-in of its own, stays under «Altri modi».
class GoogleSubscriptionsPanel extends ConsumerStatefulWidget {
  const GoogleSubscriptionsPanel({
    super.key,
    required this.imported,
    required this.onReceipts,
    required this.onFile,
    required this.onFound,
  });

  /// How many of the expenses came from Google.
  final int imported;
  final VoidCallback onReceipts;
  final VoidCallback onFile;
  final ValueChanged<List<GoogleSubscription>> onFound;

  @override
  ConsumerState<GoogleSubscriptionsPanel> createState() =>
      _GoogleSubscriptionsPanelState();
}

class _GoogleSubscriptionsPanelState
    extends ConsumerState<GoogleSubscriptionsPanel> {
  bool _more = false;

  Future<void> _connect() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ConnectionsScreen(section: ConnectionsSection.google),
      ),
    );
    if (mounted) ref.invalidate(googleStepProvider);
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final step = ref.watch(googleStepProvider);
    final ready = step == GoogleStep.ready;
    final receipts = ref.watch(playReceiptsProvider);
    final export = ref.watch(googleImportProvider);
    void open(Uri url) => unawaited(ref.read(githubOpenUrlProvider)(url));
    final problem = ready ? receipts.problem : null;
    // An export under way, or its answer, is never left behind a button.
    final busy = export.step != GoogleImportStep.idle;
    final more = _more || busy;
    return UsagePanel(
      title: l.expGoogle,
      icon: AppIcons.repeat,
      trailing: const ServiceMark(logos: [ServiceLogo.google], size: 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            _state(l, ready, receipts),
            key: const ValueKey('expenses.google.receipts.state'),
            style: UsageInk.body.copyWith(
              color: problem == null ? null : HudTheme.amber,
            ),
          ),
          if (receipts.reading) ...[
            const SizedBox(height: 10),
            LinearProgressIndicator(
              value: receipts.total == 0
                  ? null
                  : receipts.done / receipts.total,
              minHeight: 3,
              borderRadius: BorderRadius.circular(2),
            ),
          ],
          if (receipts.last case PlayReading(
            :final unread,
          ) when unread > 0) ...[
            const SizedBox(height: 6),
            Text(
              l.expReceiptsUnread(unread),
              key: const ValueKey('expenses.google.receipts.unread'),
              style: UsageInk.note.copyWith(color: HudTheme.amber),
            ),
          ],
          const SizedBox(height: 6),
          Text(
            ready ? l.expReceiptsPrivacy : l.expReceiptsConnect,
            style: UsageInk.note,
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (!ready || _needsConnections(problem))
                FilledButton(
                  key: const ValueKey('expenses.google.connect'),
                  onPressed: () => unawaited(_connect()),
                  child: Text(
                    ready ? l.expReceiptsFix : l.expReceiptsConnectButton,
                  ),
                ),
              if (ready && !_needsConnections(problem))
                FilledButton.icon(
                  key: const ValueKey('expenses.google.receipts'),
                  onPressed: receipts.reading ? null : widget.onReceipts,
                  icon: Icon(
                    widget.imported > 0 ? AppIcons.refresh : AppIcons.search,
                    size: 15,
                  ),
                  label: Text(
                    widget.imported > 0
                        ? l.expReceiptsUpdate
                        : l.expReceiptsRead,
                  ),
                )
              else if (ready)
                OutlinedButton(
                  key: const ValueKey('expenses.google.receipts'),
                  onPressed: receipts.reading ? null : widget.onReceipts,
                  child: Text(l.commonRetry),
                ),
              TextButton(
                key: const ValueKey('expenses.google.manage'),
                onPressed: () => open(kPlaySubscriptionsUrl),
                child: Text(l.expGoogleManage),
              ),
              if (!busy)
                TextButton(
                  key: const ValueKey('expenses.google.more'),
                  onPressed: () => setState(() => _more = !_more),
                  child: Text(more ? l.expReceiptsLess : l.expReceiptsMore),
                ),
            ],
          ),
          if (more) ...[
            const Divider(height: 28),
            _ExportWays(
              connected: step != GoogleStep.noClient,
              onFile: widget.onFile,
              onFound: widget.onFound,
            ),
          ],
        ],
      ),
    );
  }

  String _state(AppLocalizations l, bool ready, PlayReceiptsState s) {
    if (ready) {
      if (s.reading) {
        return s.total == 0
            ? l.expReceiptsLooking
            : l.expReceiptsReading(s.done, s.total);
      }
      if (s.problem case final p?) {
        return switch (p) {
          GmailProblem.expired => l.expReceiptsExpired,
          GmailProblem.clientRejected => l.expReceiptsClient,
          GmailProblem.apiOff => l.expReceiptsApiOff,
          GmailProblem.noPermission => l.expReceiptsNoPermission,
          GmailProblem.offline => l.expGoogleNetwork,
        };
      }
      if (s.last case final last?) {
        return last.found.isEmpty
            ? l.expReceiptsNone
            : l.expReceiptsFound(last.found.length);
      }
    }
    return widget.imported > 0
        ? l.expGoogleSome(widget.imported)
        : l.expGoogleIntro;
  }

  /// What is put right in Connessioni → Google, not by trying again.
  static bool _needsConnections(GmailProblem? p) =>
      p != null && p != GmailProblem.offline;
}

/// The list that Google exports: from a file of Google Takeout, or asked
/// with a sign-in of its own and the person's own client.
class _ExportWays extends ConsumerWidget {
  const _ExportWays({
    required this.connected,
    required this.onFile,
    required this.onFound,
  });

  final bool connected;
  final VoidCallback onFile;
  final ValueChanged<List<GoogleSubscription>> onFound;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final state = ref.watch(googleImportProvider);
    final google = ref.read(googleImportProvider.notifier);
    void open(Uri url) => unawaited(ref.read(githubOpenUrlProvider)(url));
    final problem = state.problem;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          switch (state.step) {
            GoogleImportStep.signingIn => l.expGoogleSigning,
            GoogleImportStep.waiting => l.expGoogleWaiting,
            GoogleImportStep.ready => l.expGoogleReady(state.found.length),
            GoogleImportStep.error => _problem(l, problem!.problem),
            GoogleImportStep.idle =>
              connected ? l.expGoogleNeeds : l.expGoogleNoClient,
          },
          key: const ValueKey('expenses.google.state'),
          style: switch (state.step) {
            GoogleImportStep.idle => UsageInk.note,
            GoogleImportStep.error => UsageInk.body.copyWith(
              color: HudTheme.amber,
            ),
            _ => UsageInk.body,
          },
        ),
        if (problem?.detail case final d?) ...[
          const SizedBox(height: 4),
          Text(d, style: UsageInk.note),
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
          ],
        ),
      ],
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
