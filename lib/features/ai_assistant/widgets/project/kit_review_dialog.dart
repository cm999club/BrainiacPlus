import 'dart:math' as math;

import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/services/brand_apply/brand_generator.dart';
import '../../../../core/services/brand_apply/kit_review_rows.dart';
import '../../../../core/services/brand_apply/project_probe.dart'
    show FileProbe, readProjectBytes;
import '../../../../core/theme/app_icons.dart';
import '../../../../core/theme/colors.dart';
import '../../../../core/widgets/diff_view.dart';
import '../../../../core/utils/line_diff.dart' show DiffLine;
import '../../../dashboard/providers/brand_apply_provider.dart';
import '../../../dashboard/providers/project_identity_provider.dart';
import '../../../dashboard/widgets/hud/hud_panel.dart';
import '../../../dashboard/widgets/hud/hud_theme.dart';
import '../../services/project_identity_service.dart';

/// The review of «Applica»: every file the Kit would write, new, replaced or
/// removed, each with a tick, the diff or the icon on the right, and the
/// generators' notes at the bottom. Nothing is written until «Applica»; a
/// row the user unticks is left as it is.
///
/// [identity] is the identity the [plans] were made from: it labels the rows
/// and the ledger takes its fingerprints. Without it the dialog reads the
/// file.
///
/// Closes with the [KitApplyOutcome] of what was written — it writes through
/// [BrandApplyController], so the ledger and the code map are kept — or with
/// null when the user says «Annulla».
Future<KitApplyOutcome?> showKitReview(
  BuildContext context, {
  required String projectPath,
  required List<(BrandGenerator, KitProposal)> plans,
  ProjectIdentity? identity,
}) => showDialog<KitApplyOutcome>(
  context: context,
  barrierDismissible: false,
  builder: (_) => KitReviewDialog(
    projectPath: projectPath,
    plans: plans,
    identity: identity,
  ),
);

/// The hairline the HUD draws between its panels, and the frame of its
/// dialogs (the wizard's). Colours of lines, not of text: kept out of the
/// `TextStyle`s the readability guard reads.
Color get _hairline => HudTheme.accent.withValues(alpha: 0.14);
Color get _frame => HudTheme.accent.withValues(alpha: 0.35);

class KitReviewDialog extends ConsumerStatefulWidget {
  final String projectPath;
  final List<(BrandGenerator, KitProposal)> plans;
  final ProjectIdentity? identity;

  const KitReviewDialog({
    super.key,
    required this.projectPath,
    required this.plans,
    this.identity,
  });

  @override
  ConsumerState<KitReviewDialog> createState() => _KitReviewDialogState();
}

class _KitReviewDialogState extends ConsumerState<KitReviewDialog> {
  static const _mono = TextStyle(fontFamily: 'monospace', fontSize: 12);

  /// The identity the plans were made from, with its ledger.
  late final ProjectIdentity? _identity;
  late final List<KitRow> _rows;
  late final List<String> _notes;
  late final Set<int> _ticked;

  /// Every row is «identico» and no ledger entry has to catch up: the
  /// project is already in line, and the review says «Niente da scrivere»
  /// instead of listing files that would not change.
  late final bool _inLine;

  /// The row shown on the right.
  int? _current;
  bool _applying = false;
  String? _error;

  /// The diffs already made, by row.
  final Map<int, List<DiffLine>> _diffs = {};

  @override
  void initState() {
    super.initState();
    _identity =
        widget.identity ??
        ref.read(projectIdentityServiceProvider).load(widget.projectPath);
    _rows = kitRows(
      widget.plans,
      _identity,
      // Read once, here and not in build: an icon equal to the file on disk
      // is «identico».
      currentBytes: (rel) => readProjectBytes(widget.projectPath, rel),
    );
    // A note several generators report is one note.
    _notes = {
      for (final (_, proposal) in widget.plans) ...proposal.notes,
    }.toList();
    _ticked = {
      for (var i = 0; i < _rows.length; i++)
        if (_rows[i].tickedByDefault) i,
    };
    _inLine =
        _rows.every((r) => r.state == KitRowState.identical) &&
        _hints.inSync.isEmpty;
    _current = _rows.isEmpty || _inLine ? null : 0;
  }

  /// Whether row [i] will be written: ticked, and its partner ticked too.
  bool _on(int i) {
    final partner = _rows[i].partner;
    return _ticked.contains(i) &&
        (partner == null || _ticked.contains(partner));
  }

  int get _chosen => [
    for (var i = 0; i < _rows.length; i++)
      if (_on(i)) i,
  ].length;

  void _toggle(int i) => setState(() {
    if (!_ticked.remove(i)) _ticked.add(i);
  });

  /// What the ticks leave out, for the ledger; and the generators that had
  /// nothing to propose but a stale entry to bring back in line.
  KitLedgerHints get _hints =>
      kitLedgerHints(_rows, _ticked, plans: widget.plans, identity: _identity);

  /// Something to do: a row to write, or a generator whose files are already
  /// right and whose ledger entry only has to catch up.
  bool get _canApply => _chosen > 0 || _hints.inSync.isNotEmpty;

  Future<void> _apply() async {
    final selected = kitSelected(_rows, _ticked);
    var hints = _hints;
    if ((selected.isEmpty && hints.inSync.isEmpty) || _applying) return;
    // An «identico» row never reaches the writer: ask the disk again, and
    // keep the ledger of a generator whose file moved since the review opened.
    final probe = FileProbe(widget.projectPath);
    final stale = staleIdenticalRows(
      _rows,
      currentText: probe.read,
      currentBytes: probe.readBytes,
    );
    final staleIds = {for (final i in stale) _rows[i].generator.id};
    if (staleIds.isNotEmpty) {
      hints = (
        held: {...hints.held, ...staleIds},
        inSync: hints.inSync.difference(staleIds),
      );
    }
    final staleMessages = [
      for (final i in stale) context.l10n.kitStale(_rows[i].path),
    ];
    setState(() {
      _applying = true;
      _error = null;
    });
    try {
      final outcome = await ref
          .read(brandApplyControllerProvider)
          .apply(
            widget.projectPath,
            selected,
            notes: _notes,
            planned: _identity,
            held: hints.held,
            inSync: hints.inSync,
            reviewed: {for (final (g, _) in widget.plans) g.id},
          );
      if (!mounted) return;
      Navigator.of(context).pop(
        staleMessages.isEmpty
            ? outcome
            : KitApplyOutcome(
                written: outcome.written,
                removed: outcome.removed,
                failed: outcome.failed,
                messages: [...outcome.messages, ...staleMessages],
                notes: outcome.notes,
                recorded: outcome.recorded,
              ),
      );
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _applying = false;
        _error = context.l10n.kitApplyFailed;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final wide = size.width >= 760;
    return PopScope(
      canPop: !_applying,
      child: Dialog(
        backgroundColor: HudTheme.background,
        insetPadding: const EdgeInsets.all(24),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: _frame),
        ),
        clipBehavior: Clip.antiAlias,
        child: DefaultTextStyle(
          style: const TextStyle(
            color: AppColors.textPrimaryDark,
            fontSize: 13,
          ),
          child: SizedBox(
            width: math.min(980, size.width - 48),
            height: math.min(700, size.height - 48),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _header(),
                Expanded(
                  child: LayoutBuilder(
                    builder: (context, box) =>
                        _body(context, box.maxHeight, wide: wide, size: size),
                  ),
                ),
                _actions(),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // ── Pieces ───────────────────────────────────────────────────────────

  /// The least the wide layout keeps for the rows and the preview beside
  /// them before the notes give way.
  static const double _wideRowsMin = 120;

  /// The rows, the preview and the notes, in the [height] left between the
  /// header and the actions. On a short window what gives way is, first, the
  /// preview (down to nothing), then the notes (capped by what the rows
  /// leave), then the rows — so nothing overflows and «Applica» stays in
  /// sight. The text scale counts: large text makes the notes taller.
  Widget _body(
    BuildContext context,
    double height, {
    required bool wide,
    required Size size,
  }) {
    final scaler = MediaQuery.textScalerOf(context);
    final factor = scaler.scale(12) / 12;
    final n = _notes.length;
    // The box with the notes, its 6 px gap above included: as tall as they
    // need up to a cap, and never shorter than its own title and one line.
    final notesWanted = n == 0
        ? 0.0
        : 6 + factor * math.min(132, 62 + 18.0 * n);
    final double notesMin = math.min(
      notesWanted,
      6 + 29 + math.max(15, scaler.scale(11) * 1.4) + scaler.scale(12) * 1.4,
    );
    final double rowsMin = wide
        ? _wideRowsMin
        : math.max(140, size.height * 0.3);
    var notesH = math.min(notesWanted, math.max(0.0, height - rowsMin));
    if (notesH < notesMin) notesH = height >= notesMin ? notesMin : 0;

    final Widget rows;
    if (_rows.isEmpty || _inLine) {
      rows = _nothing();
    } else if (wide) {
      rows = Row(
        children: [
          SizedBox(width: 360, child: _list()),
          VerticalDivider(width: 1, color: _hairline),
          Expanded(child: _preview()),
        ],
      );
    } else {
      // The list keeps its height while it can; the preview has the rest.
      final listH = math.max(0.0, math.min(rowsMin, height - notesH));
      rows = Column(
        children: [
          SizedBox(height: listH, child: _list()),
          Expanded(
            child: LayoutBuilder(
              builder: (context, box) => box.maxHeight < 1
                  ? const SizedBox.shrink()
                  : Column(
                      children: [
                        Divider(height: 1, color: _hairline),
                        Expanded(child: _preview()),
                      ],
                    ),
            ),
          ),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(child: rows),
        if (notesH > 0) SizedBox(height: notesH, child: _notesBox()),
      ],
    );
  }

  Widget _header() => Padding(
    padding: const EdgeInsets.fromLTRB(18, 14, 18, 10),
    child: Row(
      children: [
        Icon(AppIcons.palette, size: 18, color: HudTheme.accent),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                context.l10n.kitTitle,
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
              ),
              SizedBox(height: 2),
              Text(
                context.l10n.kitSubtitle,
                style: TextStyle(
                  color: AppColors.textTertiaryDark,
                  fontSize: 11,
                ),
              ),
            ],
          ),
        ),
      ],
    ),
  );

  Widget _nothing() => Center(
    child: Padding(
      padding: EdgeInsets.all(24),
      child: Text(
        context.l10n.kitNothing,
        textAlign: TextAlign.center,
        style: TextStyle(color: AppColors.textSecondaryDark),
      ),
    ),
  );

  /// The rows, a title over each generator's.
  Widget _list() {
    final items = <Widget>[];
    int? group;
    for (var i = 0; i < _rows.length; i++) {
      final generator = _rows[i].generator;
      if (group == null || !identical(_rows[group].generator, generator)) {
        group = i;
        final count = _rows.where((r) => identical(r.generator, generator));
        items.add(_groupTitle(generator, count.length));
      }
      items.add(_rowTile(i));
    }
    return ListView(padding: const EdgeInsets.only(bottom: 8), children: items);
  }

  Widget _groupTitle(BrandGenerator generator, int count) => Padding(
    padding: const EdgeInsets.fromLTRB(14, 12, 14, 4),
    child: Text(
      context.l10n.kitGroupFiles(generator.label, count),
      style: TextStyle(
        color: HudTheme.accent,
        fontSize: 11,
        fontWeight: FontWeight.w700,
        letterSpacing: 0.6,
      ),
    ),
  );

  Widget _rowTile(int i) {
    final row = _rows[i];
    final partner = row.partner;
    final partnerOn = partner == null || _ticked.contains(partner);
    final on = _on(i);
    final selected = _current == i;
    // The long label of a «salto» does not fit beside the path: it goes under
    // it, with the whole width.
    final longLabel = row.state == KitRowState.skipped;
    return InkWell(
      key: ValueKey('kit-row:${row.path}'),
      onTap: () => setState(() => _current = i),
      child: Container(
        color: selected ? HudTheme.panel.withValues(alpha: 0.8) : null,
        padding: const EdgeInsets.fromLTRB(6, 2, 10, 2),
        child: Row(
          children: [
            Checkbox(
              key: ValueKey('kit-check:${row.path}'),
              value: on,
              visualDensity: VisualDensity.compact,
              activeColor: HudTheme.accent,
              checkColor: Colors.white,
              side: BorderSide(
                color: AppColors.textTertiaryDark.withValues(alpha: 0.8),
              ),
              onChanged: _applying || !partnerOn ? null : (_) => _toggle(i),
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    row.path,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: _mono.copyWith(
                      color: on
                          ? AppColors.textPrimaryDark
                          : AppColors.textTertiaryDark,
                    ),
                  ),
                  if (partner != null)
                    Text(
                      context.l10n.kitOnlyWith(
                        _rows[partner].path.split('/').last,
                      ),
                      style: TextStyle(
                        color: partnerOn
                            ? AppColors.textTertiaryDark
                            : HudTheme.amber,
                        fontSize: 10,
                      ),
                    ),
                  if (longLabel) ...[
                    const SizedBox(height: 3),
                    _stateChip(row),
                  ],
                ],
              ),
            ),
            if (!longLabel) ...[const SizedBox(width: 8), _stateChip(row)],
          ],
        ),
      ),
    );
  }

  Color _stateColor(KitRowState state) => switch (state) {
    KitRowState.added => HudTheme.ok,
    KitRowState.overwrite => HudTheme.indigo,
    KitRowState.skipped => HudTheme.amber,
    KitRowState.delete => HudTheme.danger,
    KitRowState.identical => HudTheme.violetSoft,
  };

  Widget _stateChip(KitRow row) {
    final color = _stateColor(row.state);
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 260),
      child: Container(
        key: ValueKey('kit-state:${row.path}'),
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.16),
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: color.withValues(alpha: 0.5)),
        ),
        child: Text(
          row.state.label,
          style: TextStyle(color: color, fontSize: 10, height: 1.2),
        ),
      ),
    );
  }

  /// The row on the right (or below, on a narrow window). Shorter than its
  /// own title it is not drawn at all: on a short window it is what gives
  /// way, down to nothing.
  Widget _preview() => LayoutBuilder(
    builder: (context, box) {
      final title = 16 + MediaQuery.textScalerOf(context).scale(12) * 1.6;
      return box.maxHeight < title
          ? const SizedBox.shrink()
          : _previewOf(_current);
    },
  );

  Widget _previewOf(int? i) {
    if (i == null) return const SizedBox.shrink();
    final row = _rows[i];
    final change = row.change;
    final Widget body;
    if (change.delete) {
      body = Padding(
        padding: const EdgeInsets.all(14),
        child: Text(context.l10n.kitDeleting(change.path), style: _mono),
      );
    } else if (change.isBinary) {
      body = _binaryPreview(change);
    } else {
      final lines = _diffs.putIfAbsent(
        i,
        () => textDiff(change.previous ?? '', change.text ?? ''),
      );
      body = SingleChildScrollView(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: DiffView(lines, key: ValueKey('kit-diff:$i')),
      );
    }
    return Column(
      key: const Key('kit-preview'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 6),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  change.path,
                  overflow: TextOverflow.ellipsis,
                  style: _mono.copyWith(fontWeight: FontWeight.w600),
                ),
              ),
            ],
          ),
        ),
        Expanded(child: body),
      ],
    );
  }

  Widget _binaryPreview(FileChange change) {
    final bytes = change.bytes!;
    final size = pngSize(bytes);
    final kb = math.max(1, (bytes.length + 1023) ~/ 1024);
    final label = size == null
        ? '$kb KB'
        : '${size.width}×${size.height} · $kb KB';
    // Scrolls: a short window leaves the icon less than its 128 px.
    return SingleChildScrollView(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: _mono),
          const SizedBox(height: 12),
          Container(
            key: const Key('kit-thumbnail'),
            width: 128,
            height: 128,
            decoration: BoxDecoration(
              color: HudTheme.panel,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: _hairline),
            ),
            child: Image.memory(
              bytes,
              fit: BoxFit.contain,
              errorBuilder: (_, _, _) =>
                  Icon(AppIcons.fileImage, color: AppColors.textTertiaryDark),
            ),
          ),
          if (change.existed) ...[
            const SizedBox(height: 10),
            Text(
              context.l10n.kitReplacesIcon,
              style: TextStyle(color: AppColors.textTertiaryDark, fontSize: 11),
            ),
          ],
        ],
      ),
    );
  }

  /// The notes, in the height [_body] gives them (the 6 px above included);
  /// what does not fit scrolls.
  Widget _notesBox() => Padding(
    padding: const EdgeInsets.fromLTRB(14, 6, 14, 0),
    child: HudPanel(
      key: const Key('kit-notes'),
      title: context.l10n.kitNotes,
      icon: AppIcons.info,
      dense: true,
      expandChild: true,
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final note in _notes)
              Padding(
                padding: const EdgeInsets.only(bottom: 3),
                child: Text(
                  note,
                  style: const TextStyle(
                    color: AppColors.textSecondaryDark,
                    fontSize: 12,
                  ),
                ),
              ),
          ],
        ),
      ),
    ),
  );

  Widget _actions() {
    final chosen = _chosen;
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 10, 18, 14),
      child: Row(
        children: [
          Expanded(
            child: _error != null
                ? Text(
                    _error!,
                    style: const TextStyle(
                      color: HudTheme.danger,
                      fontSize: 12,
                    ),
                  )
                : Text(
                    context.l10n.kitChosen('$chosen', '${_rows.length}'),
                    key: const Key('kit-chosen'),
                    style: const TextStyle(
                      color: AppColors.textTertiaryDark,
                      fontSize: 12,
                    ),
                  ),
          ),
          TextButton(
            key: const Key('kit-cancel'),
            onPressed: _applying ? null : () => Navigator.of(context).pop(),
            child: Text(context.l10n.commonCancel),
          ),
          const SizedBox(width: 8),
          FilledButton(
            key: const Key('kit-apply'),
            style: FilledButton.styleFrom(backgroundColor: HudTheme.accent),
            onPressed: !_canApply || _applying ? null : _apply,
            child: _applying
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : Text(context.l10n.commonApply),
          ),
        ],
      ),
    );
  }
}
