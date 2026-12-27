/// The files of «Salva versione»: search, filters, folders, and at the
/// bottom what stays out and why (spec 2026-12-27-save-version §2).
library;

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../../../../core/git_history/diff_model.dart';
import '../../../../../core/git_history/history_reader.dart';
import '../../../../../core/git_history/save_selection.dart';
import '../../../../../core/l10n/l10n.dart';
import '../../../../../core/theme/app_icons.dart';
import '../../../../../core/widgets/dialogs/room_dialog.dart';
import '../../../../ai_assistant/artifacts/chat_file_row.dart' show fileIconOf;
import '../../../widgets/hud/hud_theme.dart';
import '../history_style.dart';

/// What the ⋯ of a file or of a folder can do.
enum ChangeAction { preview, only, ignore, copyPath }

/// The word and the colour of what happened to a file. The colour is only
/// on the dot: the word is always there, and always readable.
({String word, Color color}) changeWords(
  WorkingChange c,
  AppLocalizations l10n,
) {
  if (c.unfollowed) {
    return (word: l10n.saveVKindUnfollowed, color: kTextFaint);
  }
  return switch (c.kind) {
    ChangeKind.added => (word: l10n.saveVKindNew, color: HudTheme.ok),
    ChangeKind.modified => (
      word: l10n.saveVKindModified,
      color: HudTheme.amber,
    ),
    ChangeKind.deleted => (word: l10n.saveVKindDeleted, color: HudTheme.danger),
    ChangeKind.renamed => (
      word: l10n.saveVKindRenamed,
      color: HudTheme.violetSoft,
    ),
    ChangeKind.conflict => (
      word: l10n.saveVKindConflict,
      color: HudTheme.danger,
    ),
  };
}

/// `+12 −3`, or nothing when git gave no numbers.
class LineCounts extends StatelessWidget {
  const LineCounts(this.stat, {super.key});
  final FileStat? stat;

  @override
  Widget build(BuildContext context) {
    final s = stat;
    if (s == null) return const SizedBox.shrink();
    if (s.binary) {
      return Text(
        context.l10n.historyBinary,
        style: TextStyle(color: kTextDim, fontSize: 12),
      );
    }
    const digits = [FontFeature.tabularFigures()];
    return Text.rich(
      TextSpan(
        children: [
          if ((s.added ?? 0) > 0)
            TextSpan(
              text: '+${s.added}',
              style: const TextStyle(color: HudTheme.ok),
            ),
          if ((s.added ?? 0) > 0 && (s.removed ?? 0) > 0)
            const TextSpan(text: '  '),
          if ((s.removed ?? 0) > 0)
            TextSpan(
              text: '−${s.removed}',
              style: const TextStyle(color: Color(0xFFFCA5A5)),
            ),
        ],
      ),
      style: const TextStyle(fontSize: 12, fontFeatures: digits),
    );
  }
}

class ChangeListView extends StatefulWidget {
  const ChangeListView({
    super.key,
    required this.selection,
    required this.stats,
    required this.stopFollowing,
    required this.onPut,
    required this.onStopFollowing,
    required this.onAction,
    required this.onFolderIgnore,
    this.enabled = true,
    this.shrink = false,
    this.searchFocus,
  });

  final SaveSelection selection;
  final Map<String, FileStat> stats;
  final bool stopFollowing;
  final void Function(Iterable<WorkingChange> which, bool inside) onPut;
  final ValueChanged<bool> onStopFollowing;

  /// [visible]: the files on the list as it is filtered now, so a preview
  /// can go to the next one.
  final void Function(
    WorkingChange change,
    ChangeAction action,
    List<WorkingChange> visible,
  )
  onAction;
  final ValueChanged<String> onFolderIgnore;
  final bool enabled;

  /// In a narrow window the list is part of a page that scrolls.
  final bool shrink;
  final FocusNode? searchFocus;

  @override
  State<ChangeListView> createState() => _ChangeListViewState();
}

class _ChangeListViewState extends State<ChangeListView> {
  final _search = TextEditingController();
  final _scroll = ScrollController();
  final _closed = <String>{};
  ChangeFilter _filter = ChangeFilter.all;

  @override
  void dispose() {
    _search.dispose();
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final all = widget.selection.changes;
    final visible = visibleChanges(all, filter: _filter, query: _search.text);
    final rows = saveRows(visible, closed: _closed);
    // The order on the screen, which is not git's.
    final order = [
      for (final r in saveRows(visible))
        if (r is FileRow) r.change,
    ];
    final list = visible.isEmpty
        ? Padding(
            padding: const EdgeInsets.all(24),
            child: Center(
              child: Text(
                all.isEmpty ? l10n.saveVNothing : l10n.saveVNoMatch,
                textAlign: TextAlign.center,
                style: TextStyle(color: kTextDim, fontSize: 13, height: 1.4),
              ),
            ),
          )
        : ListView.builder(
            controller: widget.shrink ? null : _scroll,
            shrinkWrap: widget.shrink,
            physics: widget.shrink
                ? const NeverScrollableScrollPhysics()
                : null,
            padding: const EdgeInsets.fromLTRB(6, 4, 10, 8),
            itemCount: rows.length,
            itemBuilder: (context, i) => switch (rows[i]) {
              final FolderRow r => _folder(r),
              final LeftOutRow r => _leftOut(r),
              FileRow(:final change) => _file(change, order),
            },
          );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: widget.shrink ? MainAxisSize.min : MainAxisSize.max,
      children: [
        _tools(all),
        _allRow(visible),
        Divider(height: 1, color: kLine),
        if (widget.shrink)
          list
        else
          Expanded(
            child: Scrollbar(controller: _scroll, child: list),
          ),
      ],
    );
  }

  Widget _tools(List<WorkingChange> all) {
    final l10n = context.l10n;
    int count(ChangeFilter f) => visibleChanges(all, filter: f).length;
    final names = {
      ChangeFilter.all: l10n.saveVFilterAll,
      ChangeFilter.modified: l10n.saveVFilterModified,
      ChangeFilter.added: l10n.saveVFilterNew,
      ChangeFilter.deleted: l10n.saveVFilterDeleted,
    };
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 12, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            key: const ValueKey('hist.save.search'),
            controller: _search,
            focusNode: widget.searchFocus,
            onChanged: (_) => setState(() {}),
            style: const TextStyle(color: kText, fontSize: 14),
            decoration: InputDecoration(
              isDense: true,
              hintText: l10n.saveVSearchHint,
              hintStyle: TextStyle(color: kTextDim),
              prefixIcon: Icon(AppIcons.search, size: 16, color: kTextDim),
              suffixIcon: _search.text.isEmpty
                  ? null
                  : IconButton(
                      key: const ValueKey('hist.save.search.clear'),
                      tooltip: l10n.saveVSearchClear,
                      icon: const Icon(AppIcons.close, size: 15),
                      onPressed: () => setState(_search.clear),
                    ),
              filled: true,
              fillColor: Colors.white.withValues(alpha: 0.05),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
                borderSide: BorderSide(color: kLine),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
                borderSide: BorderSide(color: kLine),
              ),
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final MapEntry(key: f, value: name) in names.entries)
                if (f == ChangeFilter.all || count(f) > 0)
                  roomChoiceChip(
                    key: ValueKey('hist.save.filter.${f.name}'),
                    label: '$name ${count(f)}',
                    selected: _filter == f,
                    onSelected: (_) => setState(() => _filter = f),
                  ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _tick(
    String key,
    bool? value,
    String label,
    ValueChanged<bool>? onChanged,
  ) => Semantics(
    label: label,
    child: SizedBox(
      width: 32,
      height: 32,
      child: Checkbox(
        key: ValueKey(key),
        tristate: true,
        value: value,
        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
        // A half ticked group goes all in; a whole one goes out.
        onChanged: onChanged == null || !widget.enabled
            ? null
            : (_) => onChanged(value != true),
      ),
    ),
  );

  Widget _allRow(List<WorkingChange> visible) {
    final l10n = context.l10n;
    final s = widget.selection;
    final mine = [
      for (final c in visible)
        if (!SaveSelection.leftOut(c)) c,
    ];
    final chosen = s.chosen;
    final lines = linesOf(chosen, widget.stats);
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 16, 6),
      child: Row(
        children: [
          _tick(
            'hist.save.all',
            s.stateOf(mine),
            l10n.saveVSelectAll,
            mine.isEmpty ? null : (v) => widget.onPut(mine, v),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              l10n.saveVCount(chosen.length, s.changes.length),
              key: const ValueKey('hist.save.count'),
              style: const TextStyle(
                color: kText,
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          LineCounts(
            FileStat(path: '', added: lines.added, removed: lines.removed),
          ),
        ],
      ),
    );
  }

  Widget _folder(FolderRow r) {
    final l10n = context.l10n;
    final name = r.folder.isEmpty ? l10n.saveVRootFolder : r.folder;
    return SizedBox(
      height: 34,
      child: Row(
        children: [
          _tick(
            'hist.save.folder.${r.folder}',
            widget.selection.stateOf(r.changes),
            name,
            (v) => widget.onPut(r.changes, v),
          ),
          Expanded(
            child: InkWell(
              key: ValueKey('hist.save.fold.${r.folder}'),
              borderRadius: BorderRadius.circular(8),
              onTap: () => setState(
                () =>
                    r.closed ? _closed.remove(r.folder) : _closed.add(r.folder),
              ),
              child: SizedBox(
                height: 34,
                child: Row(
                  children: [
                    const SizedBox(width: 4),
                    Icon(
                      r.closed ? AppIcons.chevronRight : AppIcons.chevronDown,
                      size: 14,
                      color: kTextDim,
                    ),
                    const SizedBox(width: 6),
                    Icon(AppIcons.folder, size: 14, color: kTextDim),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.75),
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      '${r.changes.length}',
                      style: TextStyle(color: kTextDim, fontSize: 12),
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (r.allNew && r.folder.isNotEmpty)
            RoomMenuButton<bool>(
              tooltip: l10n.saveVMore,
              entries: [
                RoomMenuEntry(
                  key: ValueKey('hist.save.ignoreFolder.${r.folder}'),
                  value: true,
                  icon: AppIcons.visibilityOff,
                  label: l10n.saveVIgnoreFolder,
                  hint: l10n.saveVIgnoreFolderHint,
                ),
              ],
              onSelected: (_) => widget.onFolderIgnore(r.folder),
              child: _dots('hist.save.folderMenu.${r.folder}'),
            ),
        ],
      ),
    );
  }

  Widget _dots(String key) => SizedBox(
    key: ValueKey(key),
    width: 30,
    height: 30,
    child: Icon(AppIcons.moreHorizontal, size: 16, color: kTextDim),
  );

  Widget _file(WorkingChange c, List<WorkingChange> order) {
    final l10n = context.l10n;
    final inside = widget.selection.isIn(c);
    final locked = SaveSelection.locked(c);
    final apart = SaveSelection.leftOut(c);
    final leaves = c.ignored && !c.secret && !inside && widget.stopFollowing;
    final (:word, :color) = changeWords(c, l10n);
    final name = p.posix.basename(c.path);
    final dir = p.posix.dirname(c.path);
    final ink = inside || leaves ? kText : Colors.white.withValues(alpha: 0.72);
    final why = c.secret
        ? l10n.historySecretNotSaved
        : c.kind == ChangeKind.conflict
        ? l10n.saveVConflictWhy
        : null;
    return SizedBox(
      height: 38,
      child: Row(
        children: [
          SizedBox(width: apart ? 0 : 18),
          if (locked)
            Tooltip(
              message: why,
              child: SizedBox(
                key: ValueKey('hist.save.locked.${c.path}'),
                width: 32,
                child: Icon(
                  c.secret ? AppIcons.lock : AppIcons.warning,
                  size: 15,
                  color: HudTheme.amber,
                ),
              ),
            )
          else
            _tick(
              'hist.save.file.${c.path}',
              inside,
              c.path,
              (v) => widget.onPut([c], v),
            ),
          Expanded(
            child: Tooltip(
              message: c.oldPath == null
                  ? c.path
                  : l10n.saveVRenamedFrom(c.oldPath!, c.path),
              waitDuration: const Duration(milliseconds: 600),
              child: InkWell(
                key: ValueKey('hist.save.open.${c.path}'),
                borderRadius: BorderRadius.circular(8),
                hoverColor: HudTheme.violet.withValues(alpha: 0.18),
                onTap: () => widget.onAction(c, ChangeAction.preview, order),
                child: SizedBox(
                  height: 36,
                  child: Row(
                    children: [
                      const SizedBox(width: 6),
                      Icon(fileIconOf(c.path), size: 15, color: kTextDim),
                      const SizedBox(width: 9),
                      Expanded(
                        child: Text.rich(
                          TextSpan(
                            children: [
                              TextSpan(
                                text: name,
                                style: TextStyle(
                                  color: ink,
                                  decoration: c.kind == ChangeKind.deleted
                                      ? TextDecoration.lineThrough
                                      : null,
                                ),
                              ),
                              if (apart && dir != '.')
                                TextSpan(
                                  text: '   $dir',
                                  style: TextStyle(
                                    color: kTextDim,
                                    fontSize: 12,
                                  ),
                                ),
                            ],
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 13.5),
                        ),
                      ),
                      const SizedBox(width: 10),
                      LineCounts(widget.stats[c.path]),
                      const SizedBox(width: 12),
                      Container(
                        width: 6,
                        height: 6,
                        decoration: BoxDecoration(
                          color: leaves ? HudTheme.violetSoft : color,
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 6),
                      SizedBox(
                        width: 84,
                        child: Text(
                          leaves ? l10n.saveVKindLeaves : word,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: kTextDim, fontSize: 12),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          RoomMenuButton<ChangeAction>(
            tooltip: l10n.saveVMore,
            entries: [
              RoomMenuEntry(
                key: ValueKey('hist.save.menu.preview.${c.path}'),
                value: ChangeAction.preview,
                icon: AppIcons.visibilityOn,
                label: l10n.saveVPreview,
              ),
              if (!locked)
                RoomMenuEntry(
                  key: ValueKey('hist.save.menu.only.${c.path}'),
                  value: ChangeAction.only,
                  icon: AppIcons.checkCircle,
                  label: l10n.saveVOnlyThis,
                ),
              RoomMenuEntry(
                key: ValueKey('hist.save.menu.copy.${c.path}'),
                value: ChangeAction.copyPath,
                icon: AppIcons.copy,
                label: l10n.saveVCopyPath,
              ),
              if (c.untracked)
                RoomMenuEntry(
                  key: ValueKey('hist.save.menu.ignore.${c.path}'),
                  value: ChangeAction.ignore,
                  icon: AppIcons.visibilityOff,
                  label: l10n.saveVIgnore,
                  hint: l10n.saveVIgnoreHint,
                  dividerBefore: true,
                ),
            ],
            onSelected: (a) => widget.onAction(c, a, order),
            child: _dots('hist.save.menu.${c.path}'),
          ),
        ],
      ),
    );
  }

  Widget _leftOut(LeftOutRow r) {
    final l10n = context.l10n;
    Widget note(String text) => Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Text(
        text,
        style: TextStyle(color: kTextDim, fontSize: 12.5, height: 1.35),
      ),
    );
    return Padding(
      key: const ValueKey('hist.save.leftOut'),
      padding: const EdgeInsets.fromLTRB(6, 14, 0, 6),
      child: Container(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.035),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: kLine),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              l10n.saveVLeftOut,
              style: const TextStyle(
                color: kText,
                fontSize: 13,
                fontWeight: FontWeight.w700,
              ),
            ),
            if (r.secrets.isNotEmpty) note(l10n.saveVSecretsWhy),
            if (r.ignored.isNotEmpty) ...[
              note(l10n.saveVIgnoredWhy(r.ignored.length)),
              const SizedBox(height: 6),
              InkWell(
                borderRadius: BorderRadius.circular(8),
                onTap: widget.enabled
                    ? () => widget.onStopFollowing(!widget.stopFollowing)
                    : null,
                child: Row(
                  children: [
                    SizedBox(
                      height: 30,
                      child: FittedBox(
                        child: Switch(
                          key: const ValueKey('hist.save.stopFollowing'),
                          value: widget.stopFollowing,
                          onChanged: widget.enabled
                              ? widget.onStopFollowing
                              : null,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        l10n.saveVStopFollowing,
                        style: const TextStyle(color: kText, fontSize: 13),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
