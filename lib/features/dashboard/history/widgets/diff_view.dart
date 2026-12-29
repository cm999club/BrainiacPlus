/// The diff as IntelliJ shows it (spec 2026-11-10 §2.3): side by side or
/// unified, changed words marked, equal lines folded, a change map, ▲ ▼
/// between blocks, «✦ Spiega» on each block and questions underneath.
library;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/widgets/bar/island_bar.dart';
import '../../../../core/git_history/ai_context.dart';
import '../../../../core/git_history/diff_model.dart';
import '../../../../core/git_history/diff_rows.dart';
import '../../../../core/theme/app_icons.dart';
import '../../widgets/hud/hud_theme.dart';
import '../history_explainer.dart';
import '../history_providers.dart';
import 'ask_panel.dart';
import 'diff_change_map.dart';
import 'history_style.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

enum DiffMode { side, unified }

const double _kRow = 22;

class DiffScreen extends ConsumerStatefulWidget {
  const DiffScreen({
    super.key,
    required this.projectPath,
    required this.title,
    required this.from,
    required this.to,
    required this.files,
    this.initialFile = 0,
    this.sha7 = '',
    this.askFirst = false,
    this.preloaded,
  });

  final String projectPath;
  final String title;
  final String from;
  final String to;
  final List<FileStat> files;
  final int initialFile;
  final String sha7;

  /// Open with the questions focused («Chiedi all'AI»).
  final bool askFirst;

  /// Diffs already in hand (a set-aside change): nothing is read from git
  /// and «confrontato con» is hidden.
  final List<FileDiff>? preloaded;

  @override
  ConsumerState<DiffScreen> createState() => _DiffScreenState();
}

class _DiffScreenState extends ConsumerState<DiffScreen> {
  late int _file = widget.initialFile.clamp(0, _files.length - 1);
  late String _from = widget.from;
  DiffMode _mode = DiffMode.side;
  final _diffs = <String, FileDiff?>{};
  List<DiffRow> _rows = const [];
  List<DiffRow> _full = const [];
  int _block = 0;
  final _explain = <int, ExplainNotifier>{};
  final _scroll = ScrollController();
  final _askFocus = FocusNode();
  final _keys = FocusNode();
  late List<FileStat> _statsOverride = const [];

  /// Bumped by every [_load]: an answer for an older load is dropped, so
  /// the last file, mode or comparison asked for is the one on screen.
  int _loadGen = 0;

  /// The [_loadGen] of the diff on screen. While it lags behind, the rows
  /// shown are not the ones asked for and «Spiega» does nothing.
  int _shownGen = 0;

  /// Same for [_compareWith]: only the last commit chosen is applied.
  int _compareGen = 0;

  List<FileStat> get _files => _statsOverride.isNotEmpty
      ? _statsOverride
      : widget.preloaded != null
      ? [
          for (final d in widget.preloaded!)
            FileStat(path: d.path, added: 0, removed: 0),
        ]
      : widget.files;

  FileStat get _stat => _files[_file];
  String _keyOf(FileStat s) => '$_from|${widget.to}|${s.path}';

  @override
  void initState() {
    super.initState();
    _load();
    if (widget.askFirst) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _askFocus.requestFocus(),
      );
    }
  }

  @override
  void dispose() {
    for (final n in _explain.values) {
      n.dispose();
    }
    _scroll.dispose();
    _askFocus.dispose();
    _keys.dispose();
    super.dispose();
  }

  Future<FileDiff?> _diffOf(FileStat s) async {
    final pre = widget.preloaded;
    if (pre != null) return pre.where((d) => d.path == s.path).firstOrNull;
    final k = _keyOf(s);
    if (_diffs.containsKey(k)) return _diffs[k];
    final d = await ref
        .read(historyReaderProvider)
        .fileDiff(widget.projectPath, _from, widget.to, s);
    _diffs[k] = d;
    return d;
  }

  /// Reads the diff of the current file and shows it. If another load
  /// starts before this one answers, this answer is dropped.
  Future<void> _load() async {
    final gen = ++_loadGen;
    final d = await _diffOf(_stat);
    if (!mounted || gen != _loadGen) return;
    setState(() {
      _shownGen = gen;
      _full = d == null
          ? const []
          : _mode == DiffMode.side
          ? sideBySide(d.hunks)
          : unifiedRows(d.hunks);
      _rows = foldEqual(_full);
      _block = 0;
      for (final n in _explain.values) {
        n.dispose();
      }
      _explain.clear();
    });
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  void _openFile(int i) {
    if (i < 0 || i >= _files.length || i == _file) return;
    setState(() => _file = i);
    _load();
  }

  void _setMode(DiffMode m) {
    if (m == _mode) return;
    setState(() => _mode = m);
    _load();
  }

  /// Compares [widget.to] with [from]. A later choice wins over an earlier
  /// one still being read. The file open when the answer lands stays open
  /// if it is in the new comparison; otherwise the first file opens.
  Future<void> _compareWith(String from) async {
    final gen = ++_compareGen;
    final files = await ref
        .read(historyReaderProvider)
        .files(widget.projectPath, from, widget.to);
    if (!mounted || gen != _compareGen) return;
    final open = _stat.path;
    final keep = files.indexWhere((f) => f.path == open);
    setState(() {
      _from = from;
      _statsOverride = files;
      _file = keep < 0 ? 0 : keep;
    });
    await _load();
  }

  List<int> get _starts => blockStarts(_rows);

  void _goBlock(int b) {
    final starts = _starts;
    if (starts.isEmpty) return;
    final target = b.clamp(0, starts.length - 1);
    setState(() => _block = target);
    if (_scroll.hasClients) {
      final y = (starts[target] * _kRow - 80).clamp(
        0.0,
        _scroll.position.maxScrollExtent,
      );
      _scroll.animateTo(
        y,
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOut,
      );
    }
  }

  String _blockText(int block) {
    final out = StringBuffer();
    for (final r in _full.whereType<LineRow>().where((r) => r.block == block)) {
      if (r.left != null && r.left!.kind == LineKind.removed) {
        out.writeln('-${r.left!.text}');
      }
      if (r.right != null && r.right!.kind == LineKind.added) {
        out.writeln('+${r.right!.text}');
      }
    }
    return out.toString();
  }

  Future<String> _context() async {
    final d = await _diffOf(_stat);
    return buildDiffContext(
      subject: widget.title,
      stats: _files,
      diffs: [?d],
      totalFiles: 1,
      focus: _stat.path,
      prefer: {
        if (d != null)
          for (var i = 0; i < d.hunks.length; i++) (d.path, i),
      },
    ).text;
  }

  /// Explains [block] of the diff on screen; inert while another diff is
  /// being loaded.
  Future<void> _explainBlock(int block) async {
    if (_shownGen != _loadGen) return;
    final n = _explain.putIfAbsent(block, () {
      final notifier = ExplainNotifier();
      notifier.addListener((_) {
        if (mounted) setState(() {});
      });
      return notifier;
    });
    if (n.current.busy) return;
    final gen = _loadGen;
    final context = await _context();
    // A load started or answered meanwhile: [n] may be disposed and the
    // block belongs to another diff.
    if (!mounted || gen != _loadGen || !identical(_explain[block], n)) return;
    final explainer = ref.read(historyExplainerProvider);
    await n.run(
      (cancel) => explainer.explainBlock(
        context,
        _blockText(block),
        cancelToken: cancel,
      ),
    );
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent e) {
    if (e is! KeyDownEvent && e is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final k = e.logicalKey;
    if (k == LogicalKeyboardKey.escape) {
      Navigator.of(context).maybePop();
      return KeyEventResult.handled;
    }
    if (_askFocus.hasFocus) return KeyEventResult.ignored;
    if (k == LogicalKeyboardKey.arrowDown) {
      _goBlock(_block + 1);
    } else if (k == LogicalKeyboardKey.arrowUp) {
      _goBlock(_block - 1);
    } else if (k == LogicalKeyboardKey.arrowRight) {
      _openFile(_file + 1);
    } else if (k == LogicalKeyboardKey.arrowLeft) {
      _openFile(_file - 1);
    } else if (k == LogicalKeyboardKey.keyA) {
      _askFocus.requestFocus();
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final starts = _starts;
    return Scaffold(
      backgroundColor: HudTheme.background,
      body: Focus(
        focusNode: _keys,
        autofocus: true,
        onKeyEvent: _onKey,
        child: SafeArea(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              IslandBar(
                title: widget.sha7.isEmpty
                    ? widget.title
                    : context.l10n.historyChangesOf(widget.sha7, widget.title),
                leading: const Icon(AppIcons.gitBranch),
              ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _tools(starts.length),
                      const SizedBox(height: 10),
                      Expanded(
                        child: Container(
                          decoration: BoxDecoration(
                            color: kSurface,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: kLine),
                          ),
                          clipBehavior: Clip.antiAlias,
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Expanded(child: _body()),
                              Padding(
                                padding: const EdgeInsets.all(6),
                                child: DiffChangeMap(
                                  rows: _rows,
                                  current: _block,
                                  onBlock: _goBlock,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 10),
                      AskPanel(
                        contextText: _context,
                        sha7: widget.sha7,
                        path: _stat.path,
                        focusNode: _askFocus,
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// The files, and beside them what the diff can do; on a narrow window one
  /// row each.
  Widget _tools(int blocks) => LayoutBuilder(
    builder: (context, box) {
      final views = _views(blocks);
      return box.maxWidth >= 1100
          ? Row(
              children: [
                Expanded(child: _fileTabs()),
                const SizedBox(width: 12),
                views,
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Align(alignment: Alignment.centerRight, child: views),
                const SizedBox(height: 6),
                _fileTabs(),
              ],
            );
    },
  );

  Widget _views(int blocks) {
    final commits = widget.preloaded == null
        ? ref.watch(historyPageProvider(widget.projectPath)).commits
        : const [];
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (commits.isNotEmpty)
          PopupMenuButton<String>(
            key: const ValueKey('hist.diff.compare'),
            tooltip: context.l10n.historyCompareTooltip,
            onSelected: _compareWith,
            itemBuilder: (_) => [
              for (final c in commits.take(50))
                if (c.sha != widget.to)
                  PopupMenuItem(
                    value: c.sha,
                    child: Text('${c.short} · ${c.subject}'),
                  ),
            ],
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Text(
                context.l10n.historyComparedWith(
                  _from.length > 7 ? _from.substring(0, 7) : _from,
                ),
                style: TextStyle(color: kTextDim),
              ),
            ),
          ),
        const SizedBox(width: 8),
        ChoiceChip(
          key: const ValueKey('hist.diff.mode.side'),
          label: Text(context.l10n.historySideBySide),
          selected: _mode == DiffMode.side,
          onSelected: (_) => _setMode(DiffMode.side),
        ),
        const SizedBox(width: 4),
        ChoiceChip(
          key: const ValueKey('hist.diff.mode.unified'),
          label: Text(context.l10n.historyUnified),
          selected: _mode == DiffMode.unified,
          onSelected: (_) => _setMode(DiffMode.unified),
        ),
        const SizedBox(width: 12),
        Text(
          blocks == 0
              ? context.l10n.historyNoBlocks
              : context.l10n.historyBlockOf('${_block + 1}', '$blocks'),
          style: TextStyle(color: kTextDim),
        ),
        IconButton(
          key: const ValueKey('hist.diff.prev'),
          tooltip: context.l10n.historyPrevBlock,
          onPressed: _block > 0 ? () => _goBlock(_block - 1) : null,
          icon: const Icon(AppIcons.arrowUp),
          color: Colors.white,
        ),
        IconButton(
          key: const ValueKey('hist.diff.next'),
          tooltip: context.l10n.historyNextBlock,
          onPressed: _block + 1 < blocks ? () => _goBlock(_block + 1) : null,
          icon: const Icon(AppIcons.arrowDown),
          color: Colors.white,
        ),
      ],
    );
  }

  Widget _fileTabs() => SizedBox(
    height: 36,
    child: ListView.separated(
      scrollDirection: Axis.horizontal,
      itemCount: _files.length,
      separatorBuilder: (_, _) => const SizedBox(width: 6),
      itemBuilder: (_, i) {
        final f = _files[i];
        final on = i == _file;
        return InkWell(
          key: ValueKey('hist.diff.file.$i'),
          onTap: () => _openFile(i),
          borderRadius: BorderRadius.circular(8),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(
              color: on ? HudTheme.accent.withValues(alpha: 0.14) : null,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                color: on ? HudTheme.accent.withValues(alpha: 0.5) : kLine,
              ),
            ),
            child: Row(
              children: [
                Text(
                  f.path,
                  style: TextStyle(
                    color: on ? kText : kTextDim,
                    fontFamily: 'monospace',
                    fontSize: 12,
                  ),
                ),
                const SizedBox(width: 8),
                ChangeBar(added: f.added, removed: f.removed),
              ],
            ),
          ),
        );
      },
    ),
  );

  Widget _body() {
    final d = widget.preloaded != null
        ? widget.preloaded!.where((x) => x.path == _stat.path).firstOrNull
        : _diffs[_keyOf(_stat)];
    if (d != null && d.binary) {
      return _note(context.l10n.historyBinaryFile);
    }
    if (d != null && d.tooBig) {
      return _note(
        context.l10n.historyFileTooBig(
          '${(_stat.added ?? 0) + (_stat.removed ?? 0)}',
        ),
      );
    }
    if (_rows.isEmpty) {
      return _note(
        d == null
            ? context.l10n.historyReadingFile
            : context.l10n.historyNoLinesChanged,
      );
    }
    final items = <Widget>[];
    var folds = 0;
    final starts = _starts.toSet();
    for (var i = 0; i < _rows.length; i++) {
      final r = _rows[i];
      if (r is FoldRow) {
        final k = folds++;
        items.add(
          InkWell(
            key: ValueKey('hist.diff.fold.$k'),
            onTap: () => setState(() => _rows = unfold(_rows, r, _full)),
            child: Container(
              height: 26,
              alignment: Alignment.center,
              color: HudTheme.indigo.withValues(alpha: 0.08),
              child: Text(
                context.l10n.historySameLines('${r.hidden}'),
                style: TextStyle(color: kTextDim, fontSize: 12),
              ),
            ),
          ),
        );
        continue;
      }
      final row = r as LineRow;
      items.add(
        _mode == DiffMode.side
            ? _sideRow(i, row, starts.contains(i))
            : _unifiedRow(i, row, starts.contains(i)),
      );
      final next = i + 1 < _rows.length ? _rows[i + 1] : null;
      final lastOfBlock =
          !row.isContext && (next is! LineRow || next.block != row.block);
      final n = _explain[row.block];
      if (lastOfBlock && n != null && n.current.status != ExplainStatus.idle) {
        items.add(_explanation(row.block, n.current));
      }
    }
    return ListView(controller: _scroll, children: items);
  }

  Widget _note(String text) => Center(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Text(text, style: TextStyle(color: kTextDim)),
    ),
  );

  Widget _explainButton(int block) => Tooltip(
    message: context.l10n.historyExplainBlockTooltip,
    child: InkWell(
      key: ValueKey('hist.diff.explain.$block'),
      onTap: () => _explainBlock(block),
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: 6),
        child: Text(
          context.l10n.historyExplain,
          style: TextStyle(color: HudTheme.accent, fontSize: 11),
        ),
      ),
    ),
  );

  Widget _explanation(int block, ExplainState s) => Container(
    margin: const EdgeInsets.fromLTRB(40, 4, 12, 8),
    padding: const EdgeInsets.all(10),
    decoration: BoxDecoration(
      color: HudTheme.accent.withValues(alpha: 0.07),
      borderRadius: BorderRadius.circular(8),
      border: Border.all(color: HudTheme.accent.withValues(alpha: 0.3)),
    ),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Text(
            s.status == ExplainStatus.failed
                ? (s.error ?? '')
                : s.text.isEmpty
                ? context.l10n.historyThinking
                : s.text,
            style: const TextStyle(color: kText, height: 1.4),
          ),
        ),
        if (s.busy)
          TextButton(
            onPressed: () => _explain[block]?.stop(),
            child: Text(context.l10n.commonStop),
          ),
      ],
    ),
  );

  Widget _cell(
    DiffLine? line,
    List<WordRange> words, {
    required bool left,
    Key? key,
  }) {
    final kind = line?.kind;
    final bg = switch (kind) {
      LineKind.added => HudTheme.ok.withValues(alpha: 0.10),
      LineKind.removed => HudTheme.danger.withValues(alpha: 0.10),
      LineKind.context => Colors.transparent,
      null => Colors.white.withValues(alpha: 0.02),
    };
    final mark = switch (kind) {
      LineKind.added => HudTheme.ok.withValues(alpha: 0.35),
      LineKind.removed => HudTheme.danger.withValues(alpha: 0.35),
      _ => null,
    };
    final no = left ? line?.oldNo : line?.newNo;
    final text = shownLineText(line?.text ?? '');
    final spans = <TextSpan>[];
    var at = 0;
    for (final w in kind == LineKind.context ? const <WordRange>[] : words) {
      if (w.start > at) spans.add(TextSpan(text: text.substring(at, w.start)));
      spans.add(
        TextSpan(
          text: text.substring(w.start, w.end),
          style: TextStyle(backgroundColor: mark),
        ),
      );
      at = w.end;
    }
    if (at < text.length) spans.add(TextSpan(text: text.substring(at)));
    return Container(
      key: key,
      height: _kRow,
      color: bg,
      child: Row(
        children: [
          SizedBox(
            width: 44,
            child: Text(
              no?.toString() ?? '',
              textAlign: TextAlign.right,
              style: TextStyle(
                color: kTextFaint,
                fontFamily: 'monospace',
                fontSize: 12,
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: RichText(
              maxLines: 1,
              overflow: TextOverflow.clip,
              softWrap: false,
              text: TextSpan(
                style: const TextStyle(
                  color: kText,
                  fontFamily: 'monospace',
                  fontSize: 12.5,
                ),
                children: spans,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _sideRow(int i, LineRow r, bool start) => Row(
    children: [
      Expanded(
        child: _cell(
          r.left?.kind == LineKind.added ? null : r.left,
          r.leftWords,
          left: true,
          key: ValueKey('hist.diff.left.$i'),
        ),
      ),
      Container(width: 1, height: _kRow, color: kLine),
      Expanded(
        child: _cell(
          r.right?.kind == LineKind.removed ? null : r.right,
          r.rightWords,
          left: false,
        ),
      ),
      SizedBox(width: 64, child: start ? _explainButton(r.block) : null),
    ],
  );

  Widget _unifiedRow(int i, LineRow r, bool start) {
    final line = r.left?.kind == LineKind.removed ? r.left : r.right ?? r.left;
    final words = r.left?.kind == LineKind.removed ? r.leftWords : r.rightWords;
    return Row(
      children: [
        Expanded(
          child: _cell(
            line,
            words,
            left: line?.kind == LineKind.removed,
            key: ValueKey('hist.diff.unified.$i'),
          ),
        ),
        SizedBox(width: 64, child: start ? _explainButton(r.block) : null),
      ],
    );
  }
}
