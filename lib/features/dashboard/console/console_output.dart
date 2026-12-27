import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart' show SelectedContent;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/l10n/l10n.dart';
import '../widgets/first_steps_card.dart' show openUrlProvider;
import 'console_links.dart';
import 'console_log.dart';
import 'console_menu.dart';
import 'console_theme.dart';
import 'console_view.dart';

/// One line to show, with the name and the colour of who wrote it (null when
/// there is only one, or it is chosen already).
typedef ShownLine = ({ConsoleLine line, String? from, Color? color});

/// The lines of the console, the newest at the bottom.
///
/// It is written from the bottom up, so the end costs nothing to find. Who
/// scrolls up to read gets a page that stands still: the new lines wait, and
/// the button says how many they are.
class ConsoleOutput extends ConsumerStatefulWidget {
  final List<ShownLine> lines;

  /// Changes when the lines are of something else (another source, another
  /// start): then the view goes back to the end.
  final Object subject;

  /// Shown when there is no line.
  final String empty;

  /// The project's folder: the files named in a line are looked for there.
  final String root;
  final ValueChanged<String>? onOpenFile;

  /// What else can be done with the text under the mouse; [selected] is
  /// false when it is only the line, not a choice of the person.
  final List<ConsoleMenuItem?> Function(String text, bool selected)? actions;

  const ConsoleOutput({
    super.key,
    required this.lines,
    required this.subject,
    required this.empty,
    required this.root,
    this.onOpenFile,
    this.actions,
  });

  @override
  ConsumerState<ConsoleOutput> createState() => _ConsoleOutputState();
}

class _ConsoleOutputState extends ConsumerState<ConsoleOutput> {
  final _scroll = ScrollController();

  /// The page the person is reading, while it stands still.
  List<ShownLine>? _held;

  /// The files already looked for, so a repaint does not ask the disk again.
  final _files = <String, String?>{};

  String _selected = '';

  /// «Select all» means every line, not only the ones drawn just now.
  bool _everything = false;
  String? _underMouse;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
  }

  void _onScroll() {
    final atEnd = _scroll.offset <= 24;
    if (atEnd == (_held == null)) return;
    setState(() => _held = atEnd ? null : widget.lines);
  }

  @override
  void didUpdateWidget(ConsoleOutput old) {
    super.didUpdateWidget(old);
    if (old.subject == widget.subject) return;
    _files.clear();
    _selected = '';
    _everything = false;
    if (_held == null) return;
    _held = null;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) _scroll.jumpTo(0);
    });
  }

  void _toEnd() {
    _held = null;
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  String get _chosen => _everything
      ? (_held ?? widget.lines).map((l) => l.line.text).join('\n')
      : _selected.trimRight();

  void _copy() {
    final text = _chosen;
    if (text.isNotEmpty) copyFromConsole(context, text);
  }

  String? _fileOf(String mention) => widget.onOpenFile == null
      ? null
      : _files.putIfAbsent(mention, () => projectFile(widget.root, mention));

  /// The wheel with Ctrl (⌘ on a Mac), or two fingers on the touchpad.
  void _zoom(PointerSignalEvent event) {
    final keys = HardwareKeyboard.instance;
    final steps = switch (event) {
      PointerScrollEvent(:final scrollDelta)
          when (keys.isControlPressed || keys.isMetaPressed) &&
              scrollDelta.dy != 0 =>
        scrollDelta.dy < 0 ? 1 : -1,
      PointerScaleEvent(:final scale) when scale != 1 => scale > 1 ? 1 : -1,
      _ => 0,
    };
    if (steps == 0) return;
    GestureBinding.instance.pointerSignalResolver.register(
      event,
      (_) => ref.read(consoleViewProvider.notifier).resizeText(steps),
    );
  }

  Widget _menu(BuildContext context, SelectableRegionState region) {
    final t = context.l10n;
    final chosen = _chosen;
    final line = _underMouse?.trim() ?? '';
    final text = chosen.isNotEmpty ? chosen : line;
    final more = text.isEmpty
        ? const <ConsoleMenuItem?>[]
        : widget.actions?.call(text, chosen.isNotEmpty) ??
              const <ConsoleMenuItem?>[];
    return ConsoleSelectionMenu(
      anchors: region.contextMenuAnchors,
      close: region.hideToolbar,
      actions: [
        if (chosen.isNotEmpty)
          ConsoleMenuItem(Icons.copy, t.conCopy, _copy, keys: consoleKeys('C'))
        else if (line.isNotEmpty)
          ConsoleMenuItem(
            Icons.copy,
            t.conCopyLine,
            () => copyFromConsole(context, line),
          ),
        ConsoleMenuItem(Icons.select_all, t.conSelectAll, () {
          // It opens its menu again by itself: the choice is made already.
          region
            ..selectAll(SelectionChangedCause.toolbar)
            ..hideToolbar();
          _everything = true;
        }, keys: consoleKeys('A')),
        ...more,
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final view = ref.watch(consoleViewProvider);
    final lines = _held ?? widget.lines;
    if (lines.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Text(
            widget.empty,
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: ConsoleInk.dim,
              fontSize: 12.5,
              height: 1.5,
            ),
          ),
        ),
      );
    }
    final held = _held;
    final waiting = held == null || widget.lines.isEmpty
        ? 0
        : widget.lines.reversed
              .takeWhile((l) => l.line.seq > held.last.line.seq)
              .length;
    final roomy = MediaQuery.sizeOf(context).width > 560;
    return Stack(
      children: [
        Actions(
          actions: {
            SelectAllTextIntent: _Also<SelectAllTextIntent>(
              () => _everything = true,
            ),
            CopySelectionTextIntent: CallbackAction<CopySelectionTextIntent>(
              onInvoke: (_) => _copy(),
            ),
          },
          child: Listener(
            onPointerDown: (e) {
              if (e.buttons == kPrimaryButton) _everything = false;
            },
            child: SelectionArea(
              onSelectionChanged: (s) => _selected = s?.plainText ?? '',
              contextMenuBuilder: _menu,
              child: Align(
                alignment: Alignment.topLeft,
                child: Scrollbar(
                  controller: _scroll,
                  child: ListView.builder(
                    controller: _scroll,
                    reverse: true,
                    // A few lines start from the top, like in a terminal.
                    shrinkWrap: lines.length <= 80,
                    padding: const EdgeInsets.fromLTRB(8, 6, 10, 6),
                    itemCount: lines.length,
                    itemBuilder: (context, i) {
                      final l = lines[lines.length - 1 - i];
                      final before = i + 1 < lines.length
                          ? lines[lines.length - 2 - i].from
                          : null;
                      return _LineRow(
                        key: ValueKey(l.line.seq),
                        line: l.line,
                        // Said once, where it changes.
                        from: l.from == before ? null : l.from,
                        color: l.color,
                        size: view.textSize,
                        time: view.times && roomy,
                        fileOf: _fileOf,
                        onOpenFile: widget.onOpenFile,
                        onHover: (text) => _underMouse = text,
                      );
                    },
                  ),
                ),
              ),
            ),
          ),
        ),
        // Over the list, or the list would scroll before the text grows. It
        // takes nothing else: every other event goes through.
        Positioned.fill(
          child: Listener(
            behavior: HitTestBehavior.translucent,
            onPointerSignal: _zoom,
          ),
        ),
        if (_held != null)
          Positioned(
            right: 18,
            bottom: 8,
            child: FilledButton.icon(
              key: const ValueKey('console.toEnd'),
              style: FilledButton.styleFrom(
                backgroundColor: const Color(0xFF3A2470),
                foregroundColor: ConsoleInk.text,
                visualDensity: VisualDensity.compact,
              ),
              onPressed: () => setState(_toEnd),
              icon: const Icon(Icons.arrow_downward, size: 15),
              label: Text(
                waiting > 0
                    ? context.l10n.conNewLines(waiting)
                    : context.l10n.conToEnd,
                style: const TextStyle(fontSize: 12),
              ),
            ),
          ),
      ],
    );
  }
}

/// Does what the framework does for [T], and [also].
class _Also<T extends Intent> extends Action<T> {
  _Also(this.also);
  final VoidCallback also;

  @override
  Object? invoke(T intent) {
    final result = callingAction?.invoke(intent);
    also();
    return result;
  }
}

final _addressEnd = RegExp(r'[.,;:!?)\]}]+$');

/// The addresses first: «/src/App.tsx» inside one is not a file.
final _openable = RegExp('${consoleAddress.pattern}|${consoleFile.pattern}');

/// A line copied with its end: without it two lines selected together were
/// pasted as one.
class _LineSelection extends StaticSelectionContainerDelegate {
  @override
  SelectedContent? getSelectedContent() {
    final content = super.getSelectedContent();
    return content == null
        ? null
        : SelectedContent(plainText: '${content.plainText}\n');
  }
}

/// «14:39:07».
String clockLabel(DateTime at) => [
  at.hour,
  at.minute,
  at.second,
].map((n) => n.toString().padLeft(2, '0')).join(':');

class _LineRow extends ConsumerStatefulWidget {
  final ConsoleLine line;
  final String? from;
  final Color? color;
  final double size;
  final bool time;
  final String? Function(String mention) fileOf;
  final ValueChanged<String>? onOpenFile;
  final ValueChanged<String> onHover;

  const _LineRow({
    super.key,
    required this.line,
    required this.from,
    required this.color,
    required this.size,
    required this.time,
    required this.fileOf,
    required this.onOpenFile,
    required this.onHover,
  });

  @override
  ConsumerState<_LineRow> createState() => _LineRowState();
}

class _LineRowState extends ConsumerState<_LineRow> {
  final _taps = <TapGestureRecognizer>[];
  final _breaks = _LineSelection();
  bool _over = false;

  void _dropTaps() {
    for (final t in _taps) {
      t.dispose();
    }
    _taps.clear();
  }

  @override
  void dispose() {
    _dropTaps();
    _breaks.dispose();
    super.dispose();
  }

  List<InlineSpan> _spans(String text) {
    final spans = <InlineSpan>[];
    var at = 0;
    for (final m in _openable.allMatches(text)) {
      final found = m.group(0)!;
      final String shown;
      final VoidCallback open;
      final Color color;
      if (found.startsWith('http')) {
        shown = found.replaceFirst(_addressEnd, '');
        if (Uri.tryParse(shown)?.host.isEmpty ?? true) continue;
        open = () => ref.read(openUrlProvider)(shown);
        color = ConsoleInk.orange;
      } else {
        shown = found;
        final file = widget.fileOf(found);
        if (file == null) continue;
        open = () => widget.onOpenFile?.call(file);
        color = ConsoleInk.violet;
      }
      final tap = TapGestureRecognizer()..onTap = open;
      _taps.add(tap);
      spans
        ..add(TextSpan(text: text.substring(at, m.start)))
        ..add(
          TextSpan(
            text: shown,
            recognizer: tap,
            mouseCursor: SystemMouseCursors.click,
            style: TextStyle(
              color: color,
              decoration: TextDecoration.underline,
              decorationColor: color.withValues(alpha: 0.6),
            ),
          ),
        );
      at = m.start + shown.length;
    }
    spans.add(TextSpan(text: text.substring(at)));
    return spans;
  }

  @override
  Widget build(BuildContext context) {
    _dropTaps();
    final line = widget.line;
    final from = widget.from;
    final color = ConsoleInk.of(line.tone);
    // «$ npm install» has its own sign already: the mark takes its place.
    final text = line.tone == LineTone.command
        ? line.text.replaceFirst(RegExp(r'^[>$+]\s'), '')
        : line.text;
    // A tool that prints its own «✓» needs no second one.
    final sign = ConsoleInk.markOf(line.tone);
    final mark = sign == null || text.trimLeft().startsWith(RegExp('[✓✔✕✖✗▲⚠]'))
        ? ''
        : sign;
    final ink = ConsoleInk.mono.copyWith(color: color, fontSize: widget.size);
    final wash = switch (line.tone) {
      LineTone.error => ConsoleInk.error,
      LineTone.warning => ConsoleInk.warning,
      _ => null,
    };
    final row = MouseRegion(
      onEnter: (_) {
        widget.onHover(line.text);
        setState(() => _over = true);
      },
      onExit: (_) => setState(() => _over = false),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: _over
              ? ConsoleInk.violet.withValues(alpha: 0.09)
              : wash?.withValues(alpha: 0.07),
          borderRadius: BorderRadius.circular(4),
        ),
        child: Stack(
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SelectionContainer.disabled(
                  child: Row(
                    children: [
                      SizedBox(
                        width: 3,
                        height: widget.size * 1.45,
                        child: ColoredBox(
                          color:
                              wash ??
                              widget.color?.withValues(alpha: 0.6) ??
                              Colors.transparent,
                        ),
                      ),
                      const SizedBox(width: 7),
                      if (widget.time)
                        SizedBox(
                          width: widget.size * 5.6,
                          child: Text(
                            clockLabel(line.at),
                            maxLines: 1,
                            style: ink.copyWith(
                              color: _over ? ConsoleInk.dim : ConsoleInk.faint,
                              fontSize: widget.size - 1.5,
                              height: 1.45 * widget.size / (widget.size - 1.5),
                            ),
                          ),
                        ),
                      SizedBox(
                        width: widget.size * 1.4,
                        child: Text(mark, style: ink),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: SelectionContainer(
                    delegate: _breaks,
                    child: Text.rich(
                      TextSpan(
                        children: text.isEmpty
                            ? const [TextSpan(text: ' ')]
                            : _spans(text),
                      ),
                      style: ink,
                    ),
                  ),
                ),
              ],
            ),
            if (_over && text.trim().isNotEmpty)
              Positioned(
                right: 2,
                top: 0,
                child: SelectionContainer.disabled(
                  child: Tooltip(
                    message: context.l10n.conCopyLine,
                    child: InkWell(
                      onTap: () => copyFromConsole(context, line.text.trim()),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 5),
                        height: widget.size * 1.45,
                        color: ConsoleInk.raised,
                        child: const Icon(
                          Icons.copy,
                          size: 12,
                          color: ConsoleInk.violet,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
    if (from == null) return row;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SelectionContainer.disabled(
          child: Padding(
            padding: const EdgeInsets.only(left: 10, top: 6),
            child: Text(
              from,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: widget.color ?? ConsoleInk.violet,
                fontSize: 11,
                fontWeight: FontWeight.w700,
                height: 1.5,
              ),
            ),
          ),
        ),
        row,
      ],
    );
  }
}

/// Puts [text] on the clipboard and says so.
Future<void> copyFromConsole(BuildContext context, String text) async {
  final said = context.l10n.conCopied;
  final messenger = ScaffoldMessenger.maybeOf(context);
  await Clipboard.setData(ClipboardData(text: text));
  messenger?.showSnackBar(
    SnackBar(content: Text(said), duration: const Duration(seconds: 1)),
  );
}
