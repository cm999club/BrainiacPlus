import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../../core/l10n/l10n.dart';
import '../../../core/webview/embedded_web_view.dart';
import '../../ai_assistant/artifacts/chat_file_view.dart';
import '../board/board_layout.dart' show BoardTile;
import '../board/board_packing.dart' show kBoardGap, kRowUnit;
import '../board/tile_registry.dart';
import '../layout/custom_panels.dart';
import '../widgets/hud/hud_theme.dart';

/// The icon of a kind of panel, on a project's page and on the board.
IconData customPanelIcon(CustomPanelKind k) => switch (k) {
  CustomPanelKind.note => Icons.sticky_note_2_outlined,
  CustomPanelKind.document => Icons.description_outlined,
  CustomPanelKind.folder => Icons.folder_outlined,
  CustomPanelKind.html => Icons.dashboard_customize_outlined,
  CustomPanelKind.web => Icons.public,
  CustomPanelKind.list => Icons.checklist,
  CustomPanelKind.buttons => Icons.smart_button_outlined,
  CustomPanelKind.widget => Icons.widgets_outlined,
};

/// What a person's own panel shows (spec
/// 2026-12-16-project-layout-custom-panels-design, §2). The frame around it
/// — title bar, handles, pin — is the page's.
class CustomPanelView extends StatelessWidget {
  final CustomPanel panel;
  final String projectPath;

  /// A file of a folder panel was picked.
  final ValueChanged<String>? onOpenFile;

  /// Tests hand in a fake; null = WebKit.
  final EmbeddedWebView Function()? makeView;

  /// A button of a buttons panel was pressed.
  final ValueChanged<PanelButton>? onButton;

  /// The project commands this project has (Avvia · Compila · Test): the
  /// others show off, with why.
  final Set<PanelButtonAction> available;

  const CustomPanelView({
    super.key,
    required this.panel,
    required this.projectPath,
    this.onOpenFile,
    this.makeView,
    this.onButton,
    this.available = const {
      PanelButtonAction.run,
      PanelButtonAction.build,
      PanelButtonAction.test,
      PanelButtonAction.ask,
    },
  });

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    if (panel.kind == CustomPanelKind.web) {
      final url = webUrlOf(panel.url);
      if (url == null) return _Notice(t.cpRefused);
      return _WebPanel(url: url, makeView: makeView);
    }
    if (panel.kind == CustomPanelKind.buttons) {
      return ButtonsPanelView(
        buttons: panel.buttons,
        available: available,
        onButton: onButton,
      );
    }
    if (panel.kind == CustomPanelKind.widget) {
      return BoardWidgetPanelView(panelId: panel.id, tileType: panel.tile!);
    }
    final rel = panel.path!;
    final full = resolvePanelPath(
      projectPath,
      rel,
      mustExist:
          panel.kind != CustomPanelKind.html &&
          panel.kind != CustomPanelKind.list,
    );
    if (full == null) {
      final missing =
          relativePathRefusal(rel) == null &&
          !File(p.join(projectPath, rel)).existsSync() &&
          !Directory(p.join(projectPath, rel)).existsSync();
      if (panel.kind == CustomPanelKind.note && missing) {
        return _MissingNote(projectPath: projectPath, rel: rel);
      }
      return _Notice(missing ? t.cpMissing(rel) : t.cpRefused);
    }
    return switch (panel.kind) {
      CustomPanelKind.note || CustomPanelKind.document => ChatFileView(
        key: ValueKey('cp-file-$full'),
        path: full,
      ),
      CustomPanelKind.folder => _FolderPanel(dir: full, onOpenFile: onOpenFile),
      CustomPanelKind.html => HtmlPanelView(
        path: full,
        rel: rel,
        brief: panel.brief,
        makeView: makeView,
      ),
      CustomPanelKind.list => ChecklistPanelView(
        key: ValueKey('cp-list-$full'),
        projectPath: projectPath,
        rel: rel,
      ),
      CustomPanelKind.web ||
      CustomPanelKind.buttons ||
      CustomPanelKind.widget => const SizedBox.shrink(),
    };
  }
}

class _Notice extends StatelessWidget {
  final String text;
  final Widget? action;
  const _Notice(this.text, {this.action});

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            text,
            textAlign: TextAlign.center,
            style: const TextStyle(color: Colors.white70, fontSize: 13),
          ),
          if (action != null) ...[const SizedBox(height: 10), action!],
        ],
      ),
    ),
  );
}

class _MissingNote extends StatefulWidget {
  final String projectPath;
  final String rel;
  const _MissingNote({required this.projectPath, required this.rel});

  @override
  State<_MissingNote> createState() => _MissingNoteState();
}

class _MissingNoteState extends State<_MissingNote> {
  String? _created;

  void _create() {
    final full = p.join(widget.projectPath, widget.rel);
    try {
      File(full).createSync(recursive: true, exclusive: true);
    } catch (_) {
      // Already there, or not writable: read below says which.
    }
    setState(() => _created = resolvePanelPath(widget.projectPath, widget.rel));
  }

  @override
  Widget build(BuildContext context) {
    final created = _created;
    if (created != null) return ChatFileView(path: created);
    return _Notice(
      context.l10n.cpMissing(widget.rel),
      action: FilledButton(
        key: const ValueKey('cp-create-note'),
        onPressed: _create,
        child: Text(context.l10n.cpCreateNote),
      ),
    );
  }
}

/// A page is a view of the system laid over the app's window: a dialog, a
/// menu or another page would open underneath it. While something is over
/// this route the page steps out; it keeps its place and its scroll.
class _UnderRoute extends StatelessWidget {
  final Widget child;
  const _UnderRoute({required this.child});

  @override
  Widget build(BuildContext context) =>
      ModalRoute.of(context)?.isCurrent ?? true
      ? child
      : const Center(
          child: Icon(Icons.public, size: 34, color: Colors.white24),
        );
}

/// An HTML page of the project, drawn with no address and a content
/// security policy that forbids every connection ([isolatedPanelHtml]):
/// the page sees only itself. Read again when the file changes, so the
/// agent's next version shows up by itself; «in costruzione» until the
/// file exists.
class HtmlPanelView extends StatefulWidget {
  final String path;
  final String rel;
  final String? brief;
  final EmbeddedWebView Function()? makeView;
  final Duration poll;

  const HtmlPanelView({
    super.key,
    required this.path,
    required this.rel,
    this.brief,
    this.makeView,
    this.poll = const Duration(seconds: 2),
  });

  @override
  State<HtmlPanelView> createState() => _HtmlPanelViewState();
}

class _HtmlPanelViewState extends State<HtmlPanelView> {
  EmbeddedWebView? _view;
  DateTime? _stamp;
  int? _size;
  String? _error;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _check();
    _timer = Timer.periodic(widget.poll, (_) => _check());
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _check() {
    final f = File(widget.path);
    FileStat st;
    try {
      st = f.statSync();
    } catch (_) {
      return;
    }
    if (st.type != FileSystemEntityType.file) {
      if (_stamp != null && mounted) setState(() => _stamp = null);
      return;
    }
    if (st.modified == _stamp && st.size == _size) return;
    _stamp = st.modified;
    _size = st.size;
    String html;
    try {
      // A dashboard, not a dump: a few MB at most.
      if (st.size > 8 * 1024 * 1024) {
        if (mounted) setState(() => _error = context.l10n.cpTooBig);
        return;
      }
      html = f.readAsStringSync();
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
      return;
    }
    final view = _view ??= (widget.makeView ?? WebviewAllEmbeddedView.new)();
    view.openHtml(
      isolatedPanelHtml(html),
      onError: (r) {
        if (mounted) setState(() => _error = r);
      },
    );
    if (mounted) setState(() => _error = null);
  }

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    if (_stamp == null) {
      return _Notice(
        widget.brief == null
            ? t.cpMissing(widget.rel)
            : t.cpBuilding(widget.rel),
        action: widget.brief == null
            ? null
            : const SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
      );
    }
    if (_error != null) return _Notice(t.cpPageError(_error!));
    return ClipRRect(
      borderRadius: const BorderRadius.vertical(bottom: Radius.circular(12)),
      child: _UnderRoute(child: _view!.view),
    );
  }
}

class _WebPanel extends StatefulWidget {
  final Uri url;
  final EmbeddedWebView Function()? makeView;
  const _WebPanel({required this.url, this.makeView});

  @override
  State<_WebPanel> createState() => _WebPanelState();
}

class _WebPanelState extends State<_WebPanel> {
  late final EmbeddedWebView _view =
      (widget.makeView ?? WebviewAllEmbeddedView.new)();
  String? _error;

  @override
  void initState() {
    super.initState();
    _view.open(
      widget.url,
      // The panel stays on its site: a link elsewhere does not open here.
      allows: (u) {
        final to = Uri.tryParse(u);
        return to != null &&
            to.scheme == widget.url.scheme &&
            to.host == widget.url.host &&
            to.port == widget.url.port;
      },
      onLoaded: (_) {},
      onError: (r) {
        if (mounted) setState(() => _error = r);
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_error != null) return _Notice(context.l10n.cpPageError(_error!));
    return ClipRRect(
      borderRadius: const BorderRadius.vertical(bottom: Radius.circular(12)),
      child: _UnderRoute(child: _view.view),
    );
  }
}

/// A folder in thumbnails: images drawn small, other files as their name.
/// Hidden files and links are left out.
class _FolderPanel extends StatelessWidget {
  final String dir;
  final ValueChanged<String>? onOpenFile;
  const _FolderPanel({required this.dir, this.onOpenFile});

  static const _images = {'.png', '.jpg', '.jpeg', '.gif', '.webp', '.bmp'};

  @override
  Widget build(BuildContext context) {
    List<FileSystemEntity> items;
    try {
      items =
          Directory(dir)
              .listSync(followLinks: false)
              .where((e) => !p.basename(e.path).startsWith('.'))
              .where((e) => e is File || e is Directory)
              .toList()
            ..sort(
              (a, b) => p
                  .basename(a.path)
                  .toLowerCase()
                  .compareTo(p.basename(b.path).toLowerCase()),
            );
    } catch (_) {
      items = const [];
    }
    if (items.isEmpty) return _Notice(context.l10n.cpEmptyFolder);
    return GridView.extent(
      padding: const EdgeInsets.all(12),
      maxCrossAxisExtent: 112,
      mainAxisSpacing: 10,
      crossAxisSpacing: 10,
      childAspectRatio: 0.82,
      children: [
        for (final e in items.take(400))
          _Thumb(
            path: e.path,
            isDir: e is Directory,
            isImage: _images.contains(p.extension(e.path).toLowerCase()),
            onTap: e is File && onOpenFile != null
                ? () => onOpenFile!(e.path)
                : null,
          ),
      ],
    );
  }
}

class _Thumb extends StatelessWidget {
  final String path;
  final bool isDir, isImage;
  final VoidCallback? onTap;
  const _Thumb({
    required this.path,
    required this.isDir,
    required this.isImage,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final name = p.basename(path);
    final thumb = isImage
        ? Image.file(
            File(path),
            cacheWidth: 192,
            fit: BoxFit.cover,
            errorBuilder: (_, _, _) => _icon(Icons.broken_image_outlined),
          )
        : _icon(
            isDir ? Icons.folder_outlined : Icons.insert_drive_file_outlined,
          );
    return Semantics(
      button: onTap != null,
      label: name,
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(4),
          child: Column(
            children: [
              Expanded(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: SizedBox.expand(child: thumb),
                ),
              ),
              const SizedBox(height: 6),
              Text(
                name,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white, fontSize: 12),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _icon(IconData i) => ColoredBox(
    color: HudTheme.panel,
    child: Icon(i, color: HudTheme.violetSoft, size: 34),
  );
}

/// A list with ticks: the `- [ ]` lines of a Markdown file of the project.
/// A tick or a new line is written to the file at once; the file is read
/// again when it changes, so what the agent ticks shows up by itself.
class ChecklistPanelView extends StatefulWidget {
  final String projectPath;
  final String rel;
  final Duration poll;

  const ChecklistPanelView({
    super.key,
    required this.projectPath,
    required this.rel,
    this.poll = const Duration(seconds: 2),
  });

  @override
  State<ChecklistPanelView> createState() => _ChecklistPanelViewState();
}

class _ChecklistPanelViewState extends State<ChecklistPanelView> {
  final _add = TextEditingController();
  String _md = '';
  DateTime? _stamp;
  String? _error;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _read();
    _timer = Timer.periodic(widget.poll, (_) => _read());
  }

  @override
  void dispose() {
    _timer?.cancel();
    _add.dispose();
    super.dispose();
  }

  String? get _path =>
      resolvePanelPath(widget.projectPath, widget.rel, mustExist: false);

  void _read() {
    final path = _path;
    if (path == null) return;
    try {
      final f = File(path);
      if (!f.existsSync()) return;
      final st = f.statSync();
      if (st.modified == _stamp) return;
      final md = f.readAsStringSync();
      if (!mounted) return;
      setState(() {
        _stamp = st.modified;
        _md = md;
        _error = null;
      });
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    }
  }

  void _write(String next) {
    try {
      // The folder first, then the path again: a link planted on the way
      // out of the project is caught once the folder exists.
      final first = _path;
      if (first == null) throw const FileSystemException('refused');
      Directory(p.dirname(first)).createSync(recursive: true);
      final path = _path;
      if (path == null) throw const FileSystemException('refused');
      final f = File(path)..writeAsStringSync(next);
      setState(() {
        _md = next;
        _stamp = f.statSync().modified;
        _error = null;
      });
    } catch (e) {
      setState(() => _error = context.l10n.cpRefused);
    }
  }

  void _submit() {
    final next = withChecklistItem(_md, _add.text);
    if (next == _md) return;
    _add.clear();
    _write(next);
  }

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final items = checklistOf(_md);
    final done = items.where((i) => i.done).length;
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (items.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 4, 8, 4),
              child: Text(
                t.cpListDone(done, items.length),
                style: const TextStyle(color: Colors.white60, fontSize: 12),
              ),
            ),
          Expanded(
            child: items.isEmpty
                ? _Notice(t.cpListEmpty)
                : ListView(
                    children: [
                      for (final i in items)
                        CheckboxListTile(
                          key: ValueKey('cp-item-${i.line}'),
                          dense: true,
                          controlAffinity: ListTileControlAffinity.leading,
                          value: i.done,
                          onChanged: (_) =>
                              _write(toggledChecklist(_md, i.line)),
                          title: Text(
                            i.text,
                            style: TextStyle(
                              color: i.done ? Colors.white54 : Colors.white,
                              fontSize: 13,
                              decoration: i.done
                                  ? TextDecoration.lineThrough
                                  : null,
                            ),
                          ),
                        ),
                    ],
                  ),
          ),
          if (_error != null)
            Text(
              _error!,
              style: const TextStyle(color: HudTheme.amber, fontSize: 12),
            ),
          TextField(
            key: const ValueKey('cp-list-add'),
            controller: _add,
            onSubmitted: (_) => _submit(),
            style: const TextStyle(color: Colors.white, fontSize: 13),
            decoration: InputDecoration(
              isDense: true,
              hintText: t.cpListAdd,
              border: const OutlineInputBorder(),
              suffixIcon: IconButton(
                tooltip: t.cpListAdd,
                icon: const Icon(Icons.add, size: 18),
                onPressed: _submit,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Buttons: the project's commands and phrases for the agent.
class ButtonsPanelView extends StatelessWidget {
  final List<PanelButton> buttons;
  final Set<PanelButtonAction> available;
  final ValueChanged<PanelButton>? onButton;

  const ButtonsPanelView({
    super.key,
    required this.buttons,
    required this.available,
    this.onButton,
  });

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    String label(PanelButton b) => switch (b.action) {
      PanelButtonAction.run => t.pdRun,
      PanelButtonAction.build => t.pdBuild,
      PanelButtonAction.test => t.pdTest,
      PanelButtonAction.ask => b.text,
    };
    IconData icon(PanelButtonAction a) => switch (a) {
      PanelButtonAction.run => Icons.play_arrow_rounded,
      PanelButtonAction.build => Icons.build_outlined,
      PanelButtonAction.test => Icons.science_outlined,
      PanelButtonAction.ask => Icons.chat_bubble_outline,
    };
    return SingleChildScrollView(
      padding: const EdgeInsets.all(12),
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final (i, b) in buttons.indexed)
            Tooltip(
              message: available.contains(b.action)
                  ? (b.action == PanelButtonAction.ask ? t.cpAskTip : '')
                  : t.cpNoCommand,
              child: FilledButton.tonalIcon(
                key: ValueKey('cp-button-$i'),
                onPressed: available.contains(b.action) && onButton != null
                    ? () => onButton!(b)
                    : null,
                icon: Icon(icon(b.action), size: 18),
                label: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 260),
                  child: Text(
                    label(b),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// A widget of the board, live, at the smallest size it holds and scaled
/// to the panel (like the panels on the walls of the 3D room).
class BoardWidgetPanelView extends ConsumerWidget {
  final String panelId;
  final String tileType;

  const BoardWidgetPanelView({
    super.key,
    required this.panelId,
    required this.tileType,
  });

  static const double _lane = 300;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final type = ref.watch(tileRegistryProvider).byId(tileType);
    if (type == null) return _Notice(context.l10n.cpUnknownWidget);
    final span = type.minSpan;
    return Padding(
      padding: const EdgeInsets.all(8),
      child: FittedBox(
        child: SizedBox(
          width: _lane * span.w + kBoardGap * (span.w - 1),
          height: kRowUnit * span.h + kBoardGap * (span.h - 1),
          child: type.builder(
            context,
            BoardTile(id: 'project-$panelId', type: type.id, span: span),
          ),
        ),
      ),
    );
  }
}
