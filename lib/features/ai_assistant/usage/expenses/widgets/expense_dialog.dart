import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../core/theme/app_icons.dart';
import '../../../../../core/widgets/dialogs/room_dialog.dart';
import '../../../../dashboard/widgets/hud/hud_theme.dart';
import '../../usage_format.dart';
import '../../widgets/usage_panel.dart';
import '../bill_reader.dart';
import '../expense.dart';
import '../expense_providers.dart' show newExpenseId;
import 'expense_words.dart';

/// What the dialog gives back: the expense, and the price of the kWh when
/// the person wants it for the page's electricity.
typedef ExpenseDraft = ({Expense expense, double? tariff});

/// Writes a new expense, changes one ([old]), or checks what was read from a
/// bill ([reading], null inside means «not found») before it is saved.
class ExpenseDialog extends StatefulWidget {
  const ExpenseDialog({
    super.key,
    required this.now,
    this.kind = ExpenseKind.subscription,
    this.old,
    this.reading,
    this.fileName,
    this.warning,
    this.onOpenPdf,
  });

  final DateTime now;
  final ExpenseKind kind;
  final Expense? old;
  final BillReading? reading;

  /// The file [reading] comes from.
  final String? fileName;

  /// Why the fields are empty, or that this bill is already here.
  final String? warning;
  final VoidCallback? onOpenPdf;

  @override
  State<ExpenseDialog> createState() => _ExpenseDialogState();
}

class _ExpenseDialogState extends State<ExpenseDialog> {
  late final _old = widget.old;
  late final _reading = widget.reading;
  late ExpenseKind _kind =
      _old?.kind ?? (_reading != null ? ExpenseKind.bill : widget.kind);
  late ExpenseCategory _category =
      _old?.category ??
      _reading?.category ??
      (_kind == ExpenseKind.bill
          ? ExpenseCategory.electricity
          : _kind == ExpenseKind.subscription
          ? ExpenseCategory.software
          : ExpenseCategory.other);
  late Recurrence? _every = _old != null
      ? _old.every
      : _kind == ExpenseKind.subscription
      ? Recurrence.monthly
      : null;
  late DateTime? _date =
      _old?.date ??
      (_reading != null
          ? _reading.due
          : DateTime(widget.now.year, widget.now.month, widget.now.day));
  late bool _paid = _old?.paid ?? false;
  bool _useTariff = false;

  late final _name = TextEditingController(
    text: _old?.name ?? _reading?.supplier ?? '',
  );
  late final _amount = TextEditingController(
    text: _figure(_old?.amount ?? _reading?.total),
  );
  late final _kwh = TextEditingController(
    text: _figure(_old?.bill?.kwh ?? _reading?.kwh),
  );
  late final _tariff = TextEditingController(
    text: _figure(_old?.bill?.tariff ?? _reading?.tariff),
  );
  late final _number = TextEditingController(
    text: _old?.bill?.number ?? _reading?.number ?? '',
  );
  late final _note = TextEditingController(text: _old?.note ?? '');
  late final _fields = [_name, _amount, _kwh, _tariff, _number, _note];
  final _dirty = ValueNotifier(false);

  static String _figure(double? v) => v == null ? '' : formatPlain(v);

  @override
  void initState() {
    super.initState();
    for (final f in _fields) {
      f.addListener(() {
        _dirty.value = true;
        setState(() {});
      });
    }
  }

  @override
  void dispose() {
    for (final f in _fields) {
      f.dispose();
    }
    _dirty.dispose();
    super.dispose();
  }

  void _set(VoidCallback change) {
    _dirty.value = true;
    setState(change);
  }

  bool get _electric =>
      _kind == ExpenseKind.bill && _category == ExpenseCategory.electricity;

  double? get _tariffValue {
    final v = parsePlain(_tariff.text);
    return v == null || v <= 0 || v > 5 ? null : v;
  }

  void _save() {
    final amount = _money(_amount.text);
    final date = _date;
    final name = _name.text.trim();
    if (amount == null || date == null || name.isEmpty) return;
    final reading = _reading;
    final before = _old?.bill;
    final number = _number.text.trim();
    Navigator.of(context).pop<ExpenseDraft>((
      expense: Expense(
        id: _old?.id ?? newExpenseId(),
        kind: _kind,
        name: name,
        amount: amount,
        category: _category,
        currency: _old?.currency ?? 'EUR',
        date: date,
        every: _every,
        ended: _every == null ? null : _old?.ended,
        paid: _every == null && _paid,
        note: _note.text.trim(),
        source: _old?.source,
        bill: _kind != ExpenseKind.bill
            ? null
            : BillDetails(
                number: number.isEmpty ? null : number,
                issued: before?.issued ?? reading?.issued,
                from: before?.from ?? reading?.from,
                to: before?.to ?? reading?.to,
                kwh: _electric ? parsePlain(_kwh.text) : null,
                smc: _category == ExpenseCategory.gas
                    ? before?.smc ?? reading?.smc
                    : null,
                tariff: _electric ? _tariffValue : null,
                pdf: before?.pdf,
              ),
      ),
      tariff: _electric && _useTariff ? _tariffValue : null,
    ));
  }

  /// «1.234,56» or «12.5» as typed by hand.
  static double? _money(String text) =>
      parseItalian(text.trim()) ?? parsePlain(text);

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _date ?? widget.now,
      firstDate: DateTime(2000),
      lastDate: DateTime(widget.now.year + 20, 12, 31),
    );
    if (picked != null && mounted) _set(() => _date = picked);
  }

  Widget _gap(Widget child) =>
      Padding(padding: const EdgeInsets.only(bottom: 14), child: child);

  Widget _field(
    String key,
    TextEditingController controller,
    String label, {
    bool number = false,
    bool autofocus = false,
    String? error,
    String? helper,
    String? prefix,
    int lines = 1,
  }) => _gap(
    TextField(
      key: ValueKey('expense.$key'),
      controller: controller,
      autofocus: autofocus,
      maxLines: lines,
      minLines: 1,
      keyboardType: number
          ? const TextInputType.numberWithOptions(decimal: true)
          : null,
      onSubmitted: lines == 1 ? (_) => _save() : null,
      decoration: InputDecoration(
        labelText: label,
        errorText: error,
        helperText: helper,
        helperMaxLines: 3,
        prefixText: prefix,
        isDense: true,
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final amount = _money(_amount.text);
    final missing = _name.text.trim().isEmpty
        ? l.expNeedName
        : amount == null
        ? l.expNeedAmount
        : _date == null
        ? l.expNeedDate
        : null;
    final locale = Localizations.localeOf(context).toString();
    final reading = _reading;
    final title = _old != null
        ? l.expEdit
        : reading != null
        ? l.expCheckBill
        : l.expAdd;
    return RoomDialog(
      title: title,
      subtitle: widget.fileName,
      icon: reading != null ? AppIcons.bill : expenseIcon(_category),
      size: RoomDialogSize.wide,
      maxHeight: 720,
      dirty: _dirty,
      body: [
        if (widget.warning case final w?)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(AppIcons.warning, size: 16, color: HudTheme.amber),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    w,
                    key: const ValueKey('expense.warning'),
                    style: UsageInk.body,
                  ),
                ),
              ],
            ),
          )
        else if (reading != null)
          roomNote(l.expCheckBillBody),
        if (reading == null) ...[
          roomChips([
            for (final k in ExpenseKind.values)
              roomChoiceChip(
                key: ValueKey('expense.kind.${k.name}'),
                label: l.expKind(k.name),
                selected: _kind == k,
                onSelected: (_) => _set(() {
                  _kind = k;
                  if (_old == null) {
                    _every = k == ExpenseKind.subscription
                        ? _every ?? Recurrence.monthly
                        : null;
                  }
                }),
              ),
          ]),
          const SizedBox(height: 10),
        ],
        const SizedBox(height: 6),
        _field(
          'name',
          _name,
          _kind == ExpenseKind.bill ? l.expSupplier : l.expName,
          autofocus: _old == null && reading == null,
        ),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: _field(
                'amount',
                _amount,
                l.expAmount,
                number: true,
                prefix: (_old?.inEuro ?? true) ? '€ ' : '${_old!.currency} ',
                error: _amount.text.isNotEmpty && amount == null
                    ? l.usInvalid
                    : null,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _gap(
                InkWell(
                  key: const ValueKey('expense.date'),
                  borderRadius: BorderRadius.circular(4),
                  onTap: _pickDate,
                  child: InputDecorator(
                    isEmpty: _date == null,
                    decoration: InputDecoration(
                      labelText: _every != null
                          ? l.expDateRecurring
                          : _kind == ExpenseKind.bill
                          ? l.expDue
                          : l.expDate,
                      isDense: true,
                      suffixIcon: const Icon(AppIcons.schedule, size: 16),
                      suffixIconConstraints: const BoxConstraints(minWidth: 36),
                    ),
                    child: _date == null
                        ? null
                        : Text(DateFormat.yMMMd(locale).format(_date!)),
                  ),
                ),
              ),
            ),
          ],
        ),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: _gap(
                DropdownButtonFormField<ExpenseCategory>(
                  key: const ValueKey('expense.category'),
                  initialValue: _category,
                  isExpanded: true,
                  decoration: InputDecoration(
                    labelText: l.expCategoryLabel,
                    isDense: true,
                  ),
                  items: [
                    for (final c in ExpenseCategory.values)
                      DropdownMenuItem(
                        value: c,
                        child: Row(
                          children: [
                            Icon(expenseIcon(c), size: 16),
                            const SizedBox(width: 8),
                            Flexible(
                              child: Text(
                                l.expCategory(c.name),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                  onChanged: (c) => _set(() => _category = c ?? _category),
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _gap(
                DropdownButtonFormField<Recurrence?>(
                  // Rebuilt when the kind changes the choice from outside.
                  key: ValueKey('expense.every.${_kind.name}'),
                  initialValue: _every,
                  isExpanded: true,
                  decoration: InputDecoration(
                    labelText: l.expRepeats,
                    isDense: true,
                  ),
                  items: [
                    for (final r in [
                      null,
                      ...Recurrence.choices,
                      if (_every != null &&
                          !Recurrence.choices.contains(_every))
                        _every,
                    ])
                      DropdownMenuItem(
                        value: r,
                        child: Text(
                          recurrenceName(l, r),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                  onChanged: (r) => _set(() => _every = r),
                ),
              ),
            ),
          ],
        ),
        if (_electric) ...[
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: _field('kwh', _kwh, l.expKwh, number: true)),
              const SizedBox(width: 12),
              Expanded(
                child: _field('tariff', _tariff, l.expTariff, number: true),
              ),
            ],
          ),
          if (reading != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Text(
                reading.tariff == null
                    ? l.expTariffMissing
                    : reading.withTaxes
                    ? l.expTariffHow(formatPlain(reading.netPrice!))
                    : l.expTariffNoTaxes,
                key: const ValueKey('expense.tariff.how'),
                style: UsageInk.note,
              ),
            ),
          CheckboxListTile(
            key: const ValueKey('expense.useTariff'),
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            dense: true,
            value: _useTariff && _tariffValue != null,
            onChanged: _tariffValue == null
                ? null
                : (on) => _set(() => _useTariff = on ?? false),
            title: Text(l.expUseTariff, style: UsageInk.body),
          ),
          const SizedBox(height: 8),
        ],
        if (_kind == ExpenseKind.bill) _field('number', _number, l.expNumber),
        _field('note', _note, l.expNote, lines: 3),
        if (_every == null)
          CheckboxListTile(
            key: const ValueKey('expense.paid'),
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            dense: true,
            value: _paid,
            onChanged: (on) => _set(() => _paid = on ?? false),
            title: Text(l.expAlreadyPaid, style: UsageInk.body),
          ),
      ],
      leading: [
        if (widget.onOpenPdf case final open?)
          RoomAction(
            key: const ValueKey('expense.pdf'),
            label: l.expOpenPdf,
            icon: AppIcons.filePdf,
            onPressed: open,
          ),
      ],
      cancel: RoomAction(
        key: const ValueKey('expense.cancel'),
        label: l.commonCancel,
        onPressed: () => Navigator.of(context).pop(),
      ),
      primary: RoomAction(
        key: const ValueKey('expense.save'),
        label: l.commonSave,
        tone: RoomActionTone.primary,
        onPressed: missing == null ? _save : null,
        why: missing,
      ),
    );
  }
}
