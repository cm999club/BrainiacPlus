import 'dart:async';
import 'dart:io';

import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../../core/platform/system_open.dart';
import '../../../core/project_recipes/project_outcome.dart';
import '../../../core/theme/app_icons.dart';
import '../../../core/widgets/cosmic/cosmic_backdrop.dart';
import '../../../core/widgets/dated_file_image.dart';
import '../../../core/widgets/dialogs/room_dialog.dart';
import '../../../core/widgets/outcomes/outcome_art.dart';
import '../../../core/widgets/outcomes/outcome_words.dart';
import '../../craft_apps/craft_previews.dart';
import '../../craft_apps/widgets/craft_file_actions.dart';
import '../providers/project_creation_controller.dart' show copyMaterials;
import '../services/work_files.dart';
import 'hud/hud_theme.dart';
import 'new_project/materials_field.dart' show materialsPickerProvider;

/// Who reads the files of a project. A seam: a widget test cannot wait for
/// the disk.
final workFilesReaderProvider =
    Provider<Future<WorkFiles> Function(String root)>((ref) => readWorkFiles);

/// The still of a video, null when there is no ffmpeg.
final workVideoStillProvider = Provider<Future<String?> Function(String path)>(
  (ref) => videoFrame,
);

/// Opens a file or a folder with the system's app.
final workFileOpenerProvider = Provider<Future<bool> Function(String path)>(
  (ref) => openWithSystem,
);

/// «I tuoi file»: what is finished, what is being worked on and what the
/// person brought, as pictures. Files dropped anywhere on it go in the
/// project's `inbox/`.
class ProjectFilesPanel extends ConsumerStatefulWidget {
  final String projectPath;

  /// What is being made, for the head of the panel. Null = no head.
  final ProjectOutcome? outcome;

  /// Opens a text of the project in the page's own editor.
  final ValueChanged<String> onOpenText;

  const ProjectFilesPanel({
    super.key,
    required this.projectPath,
    required this.onOpenText,
    this.outcome,
  });

  /// How often the folders are read again: an app that saves a file, or the
  /// agent that writes one, says nothing to the page.
  static const refresh = Duration(seconds: 4);

  @override
  ConsumerState<ProjectFilesPanel> createState() => _ProjectFilesPanelState();
}

class _ProjectFilesPanelState extends ConsumerState<ProjectFilesPanel> {
  /// How many files a section shows before «Mostra tutti».
  static const _few = 9;

  WorkFiles? _files;
  Timer? _timer;
  bool _reading = false, _over = false, _busy = false;
  String? _problem;
  final Set<String> _whole = {};

  @override
  void initState() {
    super.initState();
    unawaited(_read());
    _timer = Timer.periodic(ProjectFilesPanel.refresh, (_) {
      final life = WidgetsBinding.instance.lifecycleState;
      if (life == AppLifecycleState.hidden ||
          life == AppLifecycleState.paused) {
        return;
      }
      unawaited(_read());
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _read() async {
    if (_reading) return;
    _reading = true;
    final next = await ref.read(workFilesReaderProvider)(widget.projectPath);
    _reading = false;
    if (!mounted || next.signature == _files?.signature) return;
    setState(() => _files = next);
  }

  Future<void> _add(List<String> paths) async {
    if (paths.isEmpty || _busy) return;
    setState(() {
      _busy = true;
      _problem = null;
    });
    final missed = await copyMaterials(paths, widget.projectPath);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _problem = missed.isEmpty
          ? null
          : context.l10n.pfNotCopied(missed.join(', '));
    });
    await _read();
  }

  Future<void> _pick() async {
    List<String> picked;
    try {
      picked = await ref.read(materialsPickerProvider)();
    } catch (_) {
      // No dialog on this system: dropping the files works.
      if (mounted) setState(() => _problem = context.l10n.npoFilesFailed);
      return;
    }
    await _add(picked);
  }

  void _open(String path) {
    switch (previewKindFor(path)) {
      case CraftPreviewKind.image when imagePreviewFits(path):
        unawaited(_showPicture(path));
      case _ when p.extension(path).toLowerCase() == '.svg':
        unawaited(_showPicture(path));
      case _ when _texts.contains(p.extension(path).toLowerCase()):
        widget.onOpenText(path);
      case _:
        unawaited(ref.read(workFileOpenerProvider)(path));
    }
  }

  static const _texts = {'.md', '.txt', '.csv', '.srt', '.vtt', '.json'};

  Future<void> _showPicture(String path) => showRoomDialog<void>(
    context,
    builder: (context) => RoomDialog(
      key: const ValueKey('files.picture'),
      title: p.basename(path),
      subtitle: p.relative(path, from: widget.projectPath),
      size: RoomDialogSize.wide,
      maxHeight: 680,
      body: [
        ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 480),
            child: InteractiveViewer(
              maxScale: 8,
              child: Center(
                child: _picture(
                  path,
                  BoxFit.contain,
                  null,
                  at: FileStat.statSync(path).modified,
                ),
              ),
            ),
          ),
        ),
      ],
      cancel: RoomAction(
        key: const ValueKey('files.picture.close'),
        label: context.l10n.commonClose,
        onPressed: () => Navigator.of(context).pop(),
      ),
      primary: RoomAction(
        key: const ValueKey('files.picture.open'),
        label: context.l10n.pfOpenOutside,
        icon: AppIcons.open,
        tone: RoomActionTone.primary,
        onPressed: () {
          Navigator.of(context).pop();
          unawaited(ref.read(workFileOpenerProvider)(path));
        },
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final files = _files;
    return DropTarget(
      onDragEntered: (_) => setState(() => _over = true),
      onDragExited: (_) => setState(() => _over = false),
      onDragDone: (details) {
        setState(() => _over = false);
        unawaited(
          _add([
            for (final f in details.files)
              if (f is! DropItemDirectory) f.path,
          ]),
        );
      },
      child: Material(
        key: const ValueKey('files.drop'),
        color: _over ? Neon.violet.withValues(alpha: 0.18) : Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(8),
          side: BorderSide(color: _over ? Neon.lilac : Colors.transparent),
        ),
        clipBehavior: Clip.antiAlias,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 14),
          children: [
            _head(t, files),
            if (_problem case final problem?)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  problem,
                  key: const ValueKey('files.problem'),
                  style: const TextStyle(color: HudTheme.amber, fontSize: 12),
                ),
              ),
            if (files != null && files.isEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 14),
                child: Text(
                  t.pfEmpty,
                  key: const ValueKey('files.empty'),
                  style: const TextStyle(
                    color: Colors.white70,
                    fontSize: 12.5,
                    height: 1.4,
                  ),
                ),
              ),
            if (files != null) ...[
              _section('done', t.pfDone, files.done, lit: true),
              _section('work', t.pfWork, files.inProgress),
              _section('given', t.pfGiven, files.given),
            ],
          ],
        ),
      ),
    );
  }

  Widget _head(AppLocalizations t, WorkFiles? files) {
    final outcome = widget.outcome;
    final delivery = outcome?.deliveryIn(t) ?? '';
    final brief = files?.brief;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (outcome != null) ...[
          Row(
            children: [
              SizedBox(
                width: 72,
                height: 45,
                child: OutcomeArtView(outcome: outcome),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      outcome.labelIn(t),
                      key: const ValueKey('files.outcome'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (delivery.isNotEmpty)
                      Text(
                        delivery,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white70,
                          fontSize: 12,
                          height: 1.35,
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
        ],
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            if (brief != null)
              _button(
                'files.brief',
                AppIcons.fileText,
                t.pfBrief,
                () => widget.onOpenText(brief),
              ),
            _button(
              'files.add',
              AppIcons.filePlus,
              _over ? t.npoMaterialsDrop : t.pfAdd,
              _busy ? null : _pick,
            ),
            _button(
              'files.folder',
              AppIcons.folderOpen,
              t.pfFolder,
              () => unawaited(
                ref.read(workFileOpenerProvider)(widget.projectPath),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _button(
    String key,
    IconData icon,
    String label,
    VoidCallback? onPressed,
  ) => TextButton.icon(
    key: ValueKey(key),
    onPressed: onPressed,
    style: TextButton.styleFrom(
      foregroundColor: Neon.lilac,
      backgroundColor: Neon.lilac.withValues(alpha: 0.08),
      side: BorderSide(color: Neon.lilac.withValues(alpha: 0.35)),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.all(Radius.circular(9)),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      visualDensity: VisualDensity.compact,
    ),
    icon: Icon(icon, size: 14),
    label: Text(label, style: const TextStyle(fontSize: 12.5)),
  );

  Widget _section(
    String id,
    String label,
    List<WorkFile> files, {
    bool lit = false,
  }) {
    if (files.isEmpty) return const SizedBox.shrink();
    final all = _whole.contains(id) || files.length <= _few;
    return Padding(
      key: ValueKey('files.section.$id'),
      padding: const EdgeInsets.only(top: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(
            header: true,
            child: Text(
              '$label · ${files.length}',
              style: TextStyle(
                color: lit ? HudTheme.ok : Colors.white70,
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              for (final f in all ? files : files.take(_few))
                _FileCard(
                  key: ValueKey('files.file.${f.path}'),
                  file: f,
                  onTap: () => _open(f.path),
                ),
            ],
          ),
          if (!all)
            TextButton(
              key: ValueKey('files.all.$id'),
              onPressed: () => setState(() => _whole.add(id)),
              child: Text(context.l10n.pfAll(files.length)),
            ),
        ],
      ),
    );
  }
}

/// A file as its picture, its name under it. The menu copies, shares and
/// shows it in its folder; dragged, it goes in another app.
class _FileCard extends StatelessWidget {
  static const _width = 116.0, _height = 78.0;

  final WorkFile file;
  final VoidCallback onTap;

  const _FileCard({super.key, required this.file, required this.onTap});

  @override
  Widget build(BuildContext context) => SizedBox(
    width: _width,
    child: Stack(
      children: [
        Tooltip(
          message: file.name,
          child: Semantics(
            button: true,
            label: file.name,
            excludeSemantics: true,
            child: InkWell(
              borderRadius: BorderRadius.circular(8),
              onTap: onTap,
              child: CraftFileDraggable(
                path: file.path,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: Container(
                        width: _width,
                        height: _height,
                        color: Neon.lilac.withValues(alpha: 0.12),
                        child: _FilePicture(file: file),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(4, 5, 4, 3),
                      child: Text(
                        file.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 12,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        Positioned(
          top: 2,
          right: 2,
          child: DecoratedBox(
            decoration: ShapeDecoration(
              color: Neon.night.withValues(alpha: 0.72),
              shape: const CircleBorder(),
            ),
            child: SizedBox.square(
              dimension: 28,
              child: IconButtonTheme(
                data: IconButtonThemeData(
                  style: IconButton.styleFrom(
                    padding: EdgeInsets.zero,
                    minimumSize: const Size.square(28),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                ),
                child: CraftFileMenu(path: file.path),
              ),
            ),
          ),
        ),
      ],
    ),
  );
}

class _FilePicture extends ConsumerStatefulWidget {
  final WorkFile file;
  const _FilePicture({required this.file});

  @override
  ConsumerState<_FilePicture> createState() => _FilePictureState();
}

class _FilePictureState extends ConsumerState<_FilePicture> {
  Future<String?>? _still;

  @override
  void initState() {
    super.initState();
    _ask();
  }

  @override
  void didUpdateWidget(covariant _FilePicture old) {
    super.didUpdateWidget(old);
    if (old.file.path == widget.file.path &&
        old.file.modified == widget.file.modified) {
      return;
    }
    // A video written again has another first frame.
    _ask();
  }

  void _ask() {
    _still = previewKindFor(widget.file.path) == CraftPreviewKind.video
        ? ref.read(workVideoStillProvider)(widget.file.path)
        : null;
  }

  @override
  Widget build(BuildContext context) {
    final f = widget.file;
    final sign = _sign(f.path);
    if (p.extension(f.path).toLowerCase() == '.svg') {
      return Padding(
        padding: const EdgeInsets.all(8),
        child: _picture(f.path, BoxFit.contain, sign, at: f.modified),
      );
    }
    return switch (previewKindFor(f.path)) {
      CraftPreviewKind.image =>
        f.bytes <= kPreviewMaxImageBytes
            ? _picture(
                f.path,
                BoxFit.cover,
                sign,
                width: _thumbWidth,
                at: f.modified,
              )
            : sign,
      CraftPreviewKind.video => FutureBuilder<String?>(
        future: _still,
        builder: (context, snap) {
          final still = snap.data;
          if (still == null) return sign;
          return Stack(
            fit: StackFit.expand,
            children: [
              _picture(
                still,
                BoxFit.cover,
                sign,
                width: _thumbWidth,
                at: f.modified,
              ),
              const Center(
                child: Icon(AppIcons.play, color: Colors.white, size: 26),
              ),
            ],
          );
        },
      ),
      CraftPreviewKind.other => sign,
    };
  }

  static Widget _sign(String path) {
    final ext = p.extension(path).toLowerCase();
    return Center(
      child: Icon(
        switch (ext) {
          '.mp4' ||
          '.mov' ||
          '.mkv' ||
          '.webm' ||
          '.avi' ||
          '.m4v' => AppIcons.fileVideo,
          '.mp3' || '.wav' || '.flac' || '.m4a' || '.ogg' => AppIcons.fileAudio,
          '.png' ||
          '.jpg' ||
          '.jpeg' ||
          '.webp' ||
          '.gif' ||
          '.bmp' ||
          '.svg' ||
          '.heic' => AppIcons.fileImage,
          '.pdf' || '.md' || '.txt' || '.docx' => AppIcons.fileText,
          _ => AppIcons.file,
        },
        color: Neon.lilac,
        size: 28,
      ),
    );
  }
}

/// How wide a thumbnail is kept in memory: two pixels for each one drawn.
const _thumbWidth = 260;

/// The picture at [path], as it was written [at]; [orElse] when it cannot be
/// read.
Widget _picture(
  String path,
  BoxFit fit,
  Widget? orElse, {
  int? width,
  DateTime? at,
}) {
  final other = orElse ?? const Icon(AppIcons.fileImage, color: Neon.lilac);
  if (p.extension(path).toLowerCase() == '.svg') {
    return SvgPicture.file(
      File(path),
      key: ValueKey(at),
      fit: fit,
      errorBuilder: (_, _, _) => other,
    );
  }
  return Image(
    image: ResizeImage.resizeIfNeeded(
      width,
      null,
      at == null ? FileImage(File(path)) : DatedFileImage(File(path), at),
    ),
    fit: fit,
    gaplessPlayback: true,
    errorBuilder: (_, _, _) => other,
  );
}
