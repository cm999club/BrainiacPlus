import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import 'package:brainiac_plus/core/l10n/l10n.dart';
import '../../../../core/theme/app_icons.dart';
import '../../../../core/widgets/glass/glass_kit.dart';
import '../../models/memory_doc.dart';
import '../../services/project_memory_service.dart';

/// How much of the memory the assistant reads. Over the limit it reads the
/// newest facts, and the meter says how many it leaves out.
class MemoryBudget extends StatelessWidget {
  final String text;
  const MemoryBudget({super.key, required this.text});

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    const max = ProjectMemoryService.maxInjectedChars;
    final memory = text.trim();
    final from = ProjectMemoryService.injectedFrom(memory);
    final left = MemoryDoc.parse(memory).notes.where((n) => n.offset < from);
    return GlassMeter(
      key: const ValueKey('memory.budget'),
      value: memory.length / max,
      tone: from > 0 ? GlassInk.warn : null,
      label: from > 0
          ? t.memOver(left.length)
          : memory.isEmpty
          ? t.memNothingYet
          : t.memAllRead,
      trailing: '${memory.length} / $max',
    );
  }
}

/// The facts as cards, newest first. A change gives [onChanged] the whole
/// file.
class MemoryNotesView extends StatefulWidget {
  final String text;
  final ValueChanged<String> onChanged;

  /// A fact taken away, with the file as it is without it.
  final void Function(MemoryNote note, String after) onRemoved;

  const MemoryNotesView({
    super.key,
    required this.text,
    required this.onChanged,
    required this.onRemoved,
  });

  @override
  State<MemoryNotesView> createState() => _MemoryNotesViewState();
}

class _MemoryNotesViewState extends State<MemoryNotesView> {
  final _search = TextEditingController();

  /// The first line of the fact open in the editor, and its text.
  int? _editing;
  final _editor = TextEditingController();

  static const _worthSearching = 8;

  @override
  void initState() {
    super.initState();
    _search.addListener(() => setState(() {}));
  }

  @override
  void didUpdateWidget(MemoryNotesView old) {
    super.didUpdateWidget(old);
    // Lines moved under the open editor: it belongs to no fact any more.
    if (old.text != widget.text) _editing = null;
  }

  @override
  void dispose() {
    _search.dispose();
    _editor.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final doc = MemoryDoc.parse(widget.text);
    if (doc.notes.isEmpty) {
      return GlassEmpty(
        icon: AppIcons.brain,
        title: t.memEmptyTitle,
        text: t.memEmptyBody,
      );
    }
    final searchable = doc.notes.length >= _worthSearching;
    final asked = searchable ? _search.text.trim().toLowerCase() : '';
    final shown = [
      for (final n in doc.notes.reversed)
        if ('${n.date ?? ''} ${n.text}'.toLowerCase().contains(asked)) n,
    ];
    // What the assistant reads is counted on the trimmed file.
    final lead = widget.text.length - widget.text.trimLeft().length;
    final from = ProjectMemoryService.injectedFrom(widget.text.trim());
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (searchable)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: GlassSearch(
              controller: _search,
              hint: t.memSearch,
              clearLabel: t.panelClearSearch,
            ),
          ),
        if (shown.isEmpty) Text(t.panelNoMatch),
        for (final n in shown)
          n.firstLine == _editing
              ? _edit(doc, n)
              : _note(doc, n, unread: n.offset - lead < from),
      ],
    );
  }

  Widget _note(MemoryDoc doc, MemoryNote n, {required bool unread}) {
    final t = context.l10n;
    void edit() => setState(() {
      _editing = n.firstLine;
      _editor.text = n.text;
    });
    return GlassTile(
      key: ValueKey('memory.note.${n.firstLine}'),
      onTap: edit,
      padding: const EdgeInsets.fromLTRB(14, 12, 4, 12),
      titleWidget: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(n.text, style: const TextStyle(fontSize: 13.5, height: 1.4)),
          if (n.date != null || unread) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                if (n.date case final date?) GlassPill(_day(date)),
                if (unread) GlassPill(t.memNotRead, color: GlassInk.warn),
              ],
            ),
          ],
        ],
      ),
      trailing: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            key: ValueKey('memory.edit.${n.firstLine}'),
            tooltip: t.commonEdit,
            icon: const Icon(AppIcons.edit, size: 16),
            onPressed: edit,
          ),
          IconButton(
            key: ValueKey('memory.delete.${n.firstLine}'),
            tooltip: t.commonDelete,
            icon: const Icon(AppIcons.delete, size: 16),
            onPressed: () => widget.onRemoved(n, doc.without(n)),
          ),
        ],
      ),
    );
  }

  String _day(String date) {
    final day = DateTime.tryParse(date);
    return day == null
        ? date
        : DateFormat.yMMMd(context.l10n.localeName).format(day);
  }

  Widget _edit(MemoryDoc doc, MemoryNote n) {
    final t = context.l10n;
    return GlassTile(
      selected: true,
      padding: const EdgeInsets.all(14),
      titleWidget: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            key: const ValueKey('memory.editor.text'),
            controller: _editor,
            autofocus: true,
            minLines: 2,
            maxLines: 8,
            style: const TextStyle(fontSize: 13.5, height: 1.4),
          ),
          const SizedBox(height: 12),
          Wrap(
            alignment: WrapAlignment.end,
            spacing: 8,
            runSpacing: 8,
            children: [
              TextButton(
                onPressed: () => setState(() => _editing = null),
                child: Text(t.commonCancel),
              ),
              OutlinedButton(
                key: const ValueKey('memory.editor.done'),
                onPressed: () {
                  setState(() => _editing = null);
                  widget.onChanged(doc.withText(n, _editor.text));
                },
                child: Text(t.rlDone),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
