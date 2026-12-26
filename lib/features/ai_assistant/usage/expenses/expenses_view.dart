import 'dart:async';
import 'dart:typed_data';

import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/pdf/pdf_text.dart';
import '../../../../core/platform/system_open.dart';
import '../../../../core/services/notification_service.dart';
import '../../../../core/theme/app_icons.dart';
import '../../../../core/widgets/dialogs/room_dialog.dart';
import '../../../dashboard/widgets/hud/hud_theme.dart';
import '../../../settings/providers/cloud_engine_providers.dart';
import '../usage_providers.dart';
import '../widgets/usage_panel.dart';
import 'bill_reader.dart';
import 'expense.dart';
import 'expense_figures.dart';
import 'expense_providers.dart';
import 'expense_store.dart';
import 'google_subscriptions.dart';
import 'widgets/expense_dialog.dart';
import 'widgets/expense_panels.dart';
import 'widgets/google_subscriptions_panel.dart';

/// Opens the copy of a bill with the system's reader, a seam for the tests.
final openBillProvider = Provider<Future<bool> Function(String path)>(
  (_) => openWithSystem,
);

/// «Le mie spese»: the person's bills, subscriptions and other expenses; or,
/// with [income], «Le mie entrate». Kept only on this computer.
class ExpensesView extends ConsumerStatefulWidget {
  const ExpensesView({super.key, required this.now, this.income = false});

  final DateTime now;
  final bool income;

  @override
  ConsumerState<ExpensesView> createState() => _ExpensesViewState();
}

class _ExpensesViewState extends ConsumerState<ExpensesView> {
  bool _dragging = false;

  /// The file being read; null when nothing is.
  String? _reading;

  DateTime get now => widget.now;

  void _failed() => showGlobalSnack(context.l10n.expNotSaved, isError: true);

  Future<bool> _save(List<Expense> changed) async {
    final ok = await ref.read(expensesProvider.notifier).save(changed);
    if (!ok && mounted) _failed();
    return ok;
  }

  void _applyTariff(double? tariff) {
    if (tariff == null) return;
    final notifier = ref.read(usageSettingsProvider.notifier);
    unawaited(
      notifier.update(
        ref.read(usageSettingsProvider).copyWith(eurPerKwh: tariff),
      ),
    );
  }

  Future<void> _add() async {
    final draft = await showRoomDialog<ExpenseDraft>(
      context,
      builder: (_) => ExpenseDialog(
        now: now,
        kind: widget.income ? ExpenseKind.salary : ExpenseKind.subscription,
      ),
    );
    if (draft == null || !mounted) return;
    if (await _save([draft.expense])) _applyTariff(draft.tariff);
  }

  Future<void> _edit(Expense e) async {
    final hasPdf = e.bill?.pdf != null;
    final draft = await showRoomDialog<ExpenseDraft>(
      context,
      builder: (_) => ExpenseDialog(
        now: now,
        old: e,
        onOpenPdf: hasPdf ? () => _openPdf(e) : null,
      ),
    );
    if (draft == null || !mounted) return;
    if (await _save([draft.expense])) _applyTariff(draft.tariff);
  }

  Future<void> _openPdf(Expense e) async {
    final path = ref.read(expenseStoreProvider).billPath(e.bill!.pdf!);
    final ok = path != null && await ref.read(openBillProvider)(path);
    if (!ok && mounted) {
      showGlobalSnack(context.l10n.expPdfGone, isError: true);
    }
  }

  Future<void> _pickBills() async {
    final files = await _pick(const ['pdf'], many: true);
    for (final f in files) {
      if (!mounted) return;
      await _bill(f);
    }
  }

  Future<void> _pickGoogle() async {
    final files = await _pick(const ['zip', 'json']);
    if (files.isNotEmpty && mounted) await _googleFile(files.first);
  }

  Future<List<PickedFile>> _pick(
    List<String> extensions, {
    bool many = false,
  }) async {
    try {
      return await ref.read(pickFilesProvider)(extensions, many);
    } on Object {
      if (mounted) {
        showGlobalSnack(context.l10n.expCannotRead, isError: true);
      }
      return const [];
    }
  }

  Future<void> _drop(DropDoneDetails details) async {
    setState(() => _dragging = false);
    var other = false;
    for (final item in details.files) {
      final name = item.name.toLowerCase();
      final google = name.endsWith('.zip') || name.endsWith('.json');
      if (!google && !name.endsWith('.pdf')) {
        other = true;
        continue;
      }
      final PickedFile file;
      try {
        file = await readPicked(item.path);
      } on Object {
        if (mounted) {
          showGlobalSnack(context.l10n.expCannotRead, isError: true);
        }
        continue;
      }
      if (!mounted) return;
      await (google ? _googleFile(file) : _bill(file));
      if (!mounted) return;
    }
    if (other && mounted) {
      showGlobalSnack(context.l10n.expDropWhat, isError: true);
    }
  }

  /// Reads a bill, shows what it found, saves what the person confirms.
  Future<void> _bill(PickedFile file) async {
    if (_reading != null) return;
    final l = context.l10n;
    setState(() => _reading = file.name);
    var reading = const BillReading();
    String? warning;
    var keep = true;
    try {
      final text = await ref.read(billTextProvider)(file.bytes);
      reading = readBill(text);
      if (text.empty) {
        warning = l.expBillScan;
      } else if (reading.empty) {
        warning = l.expBillUnknown;
      }
    } on PdfTextException catch (e) {
      warning = switch (e.problem) {
        PdfProblem.protected => l.expBillProtected,
        PdfProblem.tooBig => l.expBillTooBig,
        PdfProblem.slow || PdfProblem.unreadable => l.expBillUnreadable,
      };
      // Not a PDF at all is not worth a copy.
      keep = e.problem == PdfProblem.protected;
    } finally {
      if (mounted) setState(() => _reading = null);
    }
    if (!mounted) return;
    if (!keep) return showGlobalSnack(warning!, isError: true);

    final name = ExpenseStore.billName(file.bytes);
    final same = ref
        .read(expensesProvider)
        .expenses
        .where(
          (e) =>
              e.bill?.pdf == name ||
              (reading.number != null &&
                  e.bill?.number == reading.number &&
                  e.name == reading.supplier),
        )
        .firstOrNull;
    if (same != null) warning = l.expBillAgain(same.name);
    final draft = await showRoomDialog<ExpenseDraft>(
      context,
      barrierDismissible: false,
      builder: (_) => ExpenseDialog(
        now: now,
        reading: reading,
        fileName: file.name,
        warning: warning,
      ),
    );
    if (draft == null || !mounted) return;
    await _saveBill(draft, file.bytes);
  }

  Future<void> _saveBill(ExpenseDraft draft, Uint8List pdf) async {
    String? copy;
    try {
      copy = await ref.read(expenseStoreProvider).saveBill(pdf);
    } on Object {
      // The figures are worth saving even without the copy.
    }
    final b = draft.expense.bill!;
    final saved = await _save([
      draft.expense.copyWith(
        bill: BillDetails(
          number: b.number,
          issued: b.issued,
          from: b.from,
          to: b.to,
          kwh: b.kwh,
          smc: b.smc,
          tariff: b.tariff,
          pdf: copy,
        ),
      ),
    ]);
    if (!saved) return;
    _applyTariff(draft.tariff);
    if (copy == null && mounted) {
      showGlobalSnack(context.l10n.expNoCopy, isError: true);
    }
  }

  Future<void> _googleFile(PickedFile file) async {
    final List<GoogleSubscription> found;
    try {
      found = readGoogleExport(file.bytes);
    } on Object {
      return showGlobalSnack(context.l10n.expGoogleBadFile, isError: true);
    }
    await _review(found);
  }

  Future<void> _receipts() async {
    final reading = await ref.read(playReceiptsProvider.notifier).read(now);
    if (reading == null || reading.found.isEmpty || !mounted) return;
    // Meanwhile the person may have opened something else over the page.
    if (ModalRoute.of(context)?.isCurrent == false) return;
    await _review(reading.found);
  }

  Future<void> _review(List<GoogleSubscription> found) async {
    final chosen = await showRoomDialog<List<Expense>>(
      context,
      builder: (_) => GoogleReviewDialog(
        found: found,
        known: {
          for (final e in ref.read(expensesProvider).expenses) ?e.source: e,
        },
        now: now,
      ),
    );
    if (chosen != null && mounted) await _save(chosen);
  }

  Future<void> _remove(Expense e) async {
    final l = context.l10n;
    final sure = await roomConfirm(
      context,
      title: l.expRemoveTitle(roomName(e.name)),
      body: e.bill?.pdf != null
          ? l.expRemoveBill
          : widget.income
          ? l.incRemoveBody
          : l.expRemoveBody,
      keepLabel: l.commonCancel,
      go: RoomAction(
        key: const ValueKey('expense.remove.go'),
        label: l.expRemove,
        icon: AppIcons.delete,
        tone: RoomActionTone.danger,
        onPressed: () {},
      ),
    );
    if (!sure || !mounted) return;
    if (!await ref.read(expensesProvider.notifier).remove(e) && mounted) {
      _failed();
    }
  }

  void _togglePaid(Expense e) => unawaited(_save([e.copyWith(paid: !e.paid)]));

  void _toggleEnd(Expense e) => unawaited(
    _save([
      e.next(now) == null
          ? e.copyWith(reopen: true)
          : e.copyWith(ended: DateTime(now.year, now.month, now.day - 1)),
    ]),
  );

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final state = ref.watch(expensesProvider);
    final income = widget.income;
    final expenses = [
      for (final e in state.expenses)
        if (e.kind.isIncome == income) e,
    ];
    final others = [
      for (final e in state.expenses)
        if (e.kind.isIncome != income) e,
    ];
    final figures = ExpenseFigures.of(expenses, now);
    final other = ExpenseFigures.of(others, now);
    final month = DateTime(now.year, now.month);
    final cloud = ref
        .watch(cloudSpendRecordsProvider)
        .where((r) => !r.at.isBefore(month))
        .fold(0.0, (t, r) => t + r.usd);
    final busy = _reading != null || state.readOnly || !state.loaded;
    final google = GoogleSubscriptionsPanel(
      imported: expenses.where((e) => e.source != null).length,
      onReceipts: _receipts,
      onFile: _pickGoogle,
      onFound: _review,
    );
    return DropTarget(
      enable: !busy && !income,
      onDragEntered: (_) => setState(() => _dragging = true),
      onDragExited: (_) => setState(() => _dragging = false),
      onDragDone: _drop,
      child: Container(
        foregroundDecoration: _dragging
            ? BoxDecoration(
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: HudTheme.violetSoft, width: 2),
              )
            : null,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              spacing: 10,
              runSpacing: 10,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (income)
                  FilledButton.icon(
                    key: const ValueKey('expenses.add'),
                    onPressed: busy ? null : _add,
                    icon: const Icon(AppIcons.add, size: 16),
                    label: Text(l.incAdd),
                  )
                else ...[
                  FilledButton.icon(
                    key: const ValueKey('expenses.upload'),
                    onPressed: busy ? null : _pickBills,
                    icon: const Icon(AppIcons.upload, size: 16),
                    label: Text(l.expUpload),
                  ),
                  OutlinedButton.icon(
                    key: const ValueKey('expenses.add'),
                    onPressed: busy ? null : _add,
                    icon: const Icon(AppIcons.add, size: 16),
                    label: Text(l.expAdd),
                  ),
                  Text(
                    _reading == null ? l.expDropHint : l.expReading(_reading!),
                    key: const ValueKey('expenses.hint'),
                    style: UsageInk.note,
                  ),
                ],
              ],
            ),
            if (state.readOnly || state.damaged) ...[
              const SizedBox(height: 12),
              Text(
                state.readOnly ? l.expReadOnly : l.expDamaged,
                key: const ValueKey('expenses.file.problem'),
                style: UsageInk.body.copyWith(color: HudTheme.amber),
              ),
            ],
            const SizedBox(height: 16),
            if (state.loaded && expenses.isEmpty) ...[
              _Empty(income: income),
              if (!income) ...[const SizedBox(height: 16), google],
            ] else ...[
              ExpenseHero(
                figures: figures,
                now: now,
                cloudUsd: income ? 0 : cloud,
                income: income,
              ),
              // With one side only, «what is left» would be a wrong figure.
              if (others.isNotEmpty) ...[
                const SizedBox(height: 16),
                BalancePanel(
                  income: income ? figures : other,
                  spending: income ? other : figures,
                  now: now,
                ),
              ],
              const SizedBox(height: 16),
              LayoutBuilder(
                builder: (context, c) {
                  final main = [
                    ExpenseMonths(
                      figures: figures,
                      now: now,
                      kinds: income
                          ? ExpenseKind.earning
                          : ExpenseKind.spending,
                    ),
                    const SizedBox(height: 16),
                    ExpenseList(
                      income: income,
                      expenses: expenses,
                      now: now,
                      onOpen: _edit,
                      onPaid: _togglePaid,
                      onEnd: _toggleEnd,
                      onRemove: _remove,
                      onOpenPdf: _openPdf,
                    ),
                  ];
                  final side = [
                    ExpenseUpcoming(
                      income: income,
                      figures: figures,
                      now: now,
                      onPaid: _togglePaid,
                    ),
                    if (!income && figures.categories.isNotEmpty) ...[
                      const SizedBox(height: 16),
                      ExpenseCategories(figures: figures, now: now),
                    ],
                    if (!income) ...[const SizedBox(height: 16), google],
                  ];
                  if (c.maxWidth < 1000) {
                    return Column(
                      children: [
                        side.first,
                        const SizedBox(height: 16),
                        ...main,
                        ...side.skip(1),
                      ],
                    );
                  }
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        flex: 8,
                        child: FocusTraversalGroup(
                          child: Column(children: main),
                        ),
                      ),
                      const SizedBox(width: 16),
                      Expanded(
                        flex: 5,
                        child: FocusTraversalGroup(
                          child: Column(children: side),
                        ),
                      ),
                    ],
                  );
                },
              ),
            ],
            const SizedBox(height: 16),
            Text(l.expPrivate, style: UsageInk.note),
          ],
        ),
      ),
    );
  }
}

class _Empty extends StatelessWidget {
  const _Empty({required this.income});

  final bool income;

  @override
  Widget build(BuildContext context) => UsagePanel(
    padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 40),
    child: Column(
      children: [
        Icon(
          income ? AppIcons.salary : AppIcons.bill,
          size: 44,
          color: HudTheme.violetSoft,
        ),
        const SizedBox(height: 14),
        Text(
          income ? context.l10n.incEmpty : context.l10n.expEmpty,
          textAlign: TextAlign.center,
          style: TextStyle(
            color: UsageInk.strong,
            fontSize: 20,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 6),
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: Text(
            income ? context.l10n.incEmptyBody : context.l10n.expEmptyBody,
            textAlign: TextAlign.center,
            style: UsageInk.body.copyWith(color: UsageInk.soft),
          ),
        ),
      ],
    ),
  );
}
