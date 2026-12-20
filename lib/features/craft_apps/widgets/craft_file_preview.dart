import 'dart:convert' show Utf8Decoder;
import 'dart:io';

import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../../core/theme/app_icons.dart';
import '../../../core/widgets/dialogs/room_dialog.dart';
import '../craft_colors.dart';
import '../craft_previews.dart';
import '../craft_suite.dart';
import 'craft_app_logo.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// Estensioni che l'anteprima mostra come testo.
const Set<String> kPreviewTextExtensions = {
  'md',
  'txt',
  'csv',
  'tsv',
  'json',
  'yaml',
  'yml',
  'html',
  'xml',
};

/// Quanto testo si legge per l'anteprima: l'inizio del file, non tutto.
const int kPreviewMaxTextBytes = 64 * 1024;

/// Che cosa mostra l'anteprima grande di [path].
enum CraftLargePreview { image, svg, video, text, none }

CraftLargePreview largePreviewFor(String path) {
  final ext = p.extension(path).toLowerCase();
  final bare = ext.length < 2 ? '' : ext.substring(1);
  if (bare == 'svg') return CraftLargePreview.svg;
  if (kPreviewTextExtensions.contains(bare)) return CraftLargePreview.text;
  return switch (previewKindFor(path)) {
    CraftPreviewKind.image => CraftLargePreview.image,
    CraftPreviewKind.video => CraftLargePreview.video,
    CraftPreviewKind.other => CraftLargePreview.none,
  };
}

/// L'anteprima di un file dentro BrainiacPlus, nel guscio dei dialoghi
/// ([RoomDialog]): l'immagine (con zoom), il disegno SVG, un fotogramma del
/// video, l'inizio di un testo; per gli altri formati il logo dell'app e il
/// rimando ad aprirlo lì. Esc, ✕ o «Chiudi» la chiudono; «Apri in NomeApp»
/// c'è solo se l'app è installata.
Future<void> showCraftFilePreview(
  BuildContext context, {
  required String path,
  required CraftApp app,
  VoidCallback? onOpen,
  Future<String?> Function(String path)? frameOf,
}) => showRoomDialog<void>(
  context,
  builder: (_) => CraftFilePreviewDialog(
    path: path,
    app: app,
    onOpen: onOpen,
    frameOf: frameOf,
  ),
);

/// Quanto è alta l'area di un'immagine o di un video nell'anteprima.
const double kPreviewMediaHeight = 440;

class CraftFilePreviewDialog extends StatelessWidget {
  const CraftFilePreviewDialog({
    super.key,
    required this.path,
    required this.app,
    this.onOpen,
    this.frameOf,
  });

  final String path;
  final CraftApp app;
  final VoidCallback? onOpen;

  /// Chi dà il fotogramma di un video; null in app ([videoFrame]).
  final Future<String?> Function(String path)? frameOf;

  @override
  Widget build(BuildContext context) {
    final stat = FileStat.statSync(path);
    final missing = stat.type == FileSystemEntityType.notFound;
    final open = onOpen;
    return RoomDialog(
      key: const ValueKey('craft.preview'),
      title: p.basename(path),
      subtitle: missing
          ? context.l10n.cafFileGoneTitle(app.name)
          : '${app.name} · ${formatPreviewBytes(stat.size)}',
      size: RoomDialogSize.wide,
      maxHeight: 640,
      closeKey: const ValueKey('craft.preview.close'),
      body: [
        DecoratedBox(
          decoration: BoxDecoration(
            color: Colors.black.withValues(alpha: 0.25),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: craftAppColor(app).withValues(alpha: 0.25),
            ),
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: missing
                ? _Note(app: app, text: context.l10n.cafFileGone)
                : _body(context, stat.size),
          ),
        ),
      ],
      cancel: RoomAction(
        key: const ValueKey('craft.preview.dismiss'),
        label: context.l10n.commonClose,
        onPressed: () => Navigator.of(context).pop(),
      ),
      primary: open == null
          ? null
          : RoomAction(
              key: const ValueKey('craft.preview.open'),
              label: context.l10n.cafOpenIn(app.name),
              icon: AppIcons.open,
              tone: RoomActionTone.primary,
              onPressed: () {
                Navigator.of(context).pop();
                open();
              },
            ),
    );
  }

  Widget _body(BuildContext context, int bytes) {
    final open = context.l10n.cafOpenToSee(app.name);
    switch (largePreviewFor(path)) {
      case CraftLargePreview.image:
        if (bytes > kPreviewMaxImageBytes) {
          return _Note(app: app, text: context.l10n.cafImageTooBig(open));
        }
        return InteractiveViewer(
          maxScale: 8,
          child: Center(
            child: Image.file(
              File(path),
              fit: BoxFit.contain,
              errorBuilder: (_, _, _) =>
                  _Note(app: app, text: context.l10n.cafCannotReadIt(open)),
            ),
          ),
        );
      case CraftLargePreview.svg:
        return SizedBox(
          height: kPreviewMediaHeight,
          child: InteractiveViewer(
            maxScale: 8,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: SvgPicture.file(
                File(path),
                fit: BoxFit.contain,
                errorBuilder: (_, _, _) =>
                    _Note(app: app, text: context.l10n.cafCannotRead(open)),
              ),
            ),
          ),
        );
      case CraftLargePreview.video:
        return FutureBuilder<String?>(
          future: (frameOf ?? videoFrame)(path),
          builder: (context, snap) {
            final frame = snap.data;
            if (snap.connectionState != ConnectionState.done) {
              return const Center(
                heightFactor: 3,
                child: CircularProgressIndicator(strokeWidth: 2),
              );
            }
            if (frame == null) {
              return _Note(app: app, text: context.l10n.cafNoFrame(open));
            }
            return Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  height: kPreviewMediaHeight - 40,
                  child: Image.file(File(frame), fit: BoxFit.contain),
                ),
                Padding(
                  padding: const EdgeInsets.all(8),
                  child: Text(
                    context.l10n.cafOneFrame(open),
                    style: const TextStyle(color: Colors.white60, fontSize: 12),
                  ),
                ),
              ],
            );
          },
        );
      case CraftLargePreview.text:
        // Il corpo del guscio scorre già: alto quanto il testo.
        return Align(
          alignment: Alignment.topLeft,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: SelectableText(
              readPreviewText(path),
              key: const ValueKey('craft.preview.text'),
              style: const TextStyle(
                color: Colors.white,
                fontFamily: 'monospace',
                fontSize: 12.5,
                height: 1.45,
              ),
            ),
          ),
        );
      case CraftLargePreview.none:
        return _Note(app: app, text: context.l10n.cafNoPreview(open));
    }
  }
}

class _Note extends StatelessWidget {
  const _Note({required this.app, required this.text});

  final CraftApp app;
  final String text;

  @override
  Widget build(BuildContext context) => Center(
    heightFactor: 1,
    child: Padding(
      padding: const EdgeInsets.all(32),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          CraftAppLogo(app: app, size: 56),
          const SizedBox(height: 14),
          Text(
            text,
            textAlign: TextAlign.center,
            style: const TextStyle(color: Colors.white70),
          ),
        ],
      ),
    ),
  );
}

/// L'inizio di un file di testo, al più [kPreviewMaxTextBytes]; i byte non
/// UTF-8 diventano «�». Tagliato, finisce con «…».
String readPreviewText(String path) {
  RandomAccessFile? raf;
  try {
    raf = File(path).openSync();
    final length = raf.lengthSync();
    final bytes = raf.readSync(kPreviewMaxTextBytes);
    final text = const Utf8Decoder(allowMalformed: true).convert(bytes);
    return length > kPreviewMaxTextBytes ? '$text\n…' : text;
  } on FileSystemException {
    return '';
  } finally {
    raf?.closeSync();
  }
}

/// «812 B», «4,2 KB», «3,1 MB»: la virgola italiana.
String formatPreviewBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  const units = ['KB', 'MB', 'GB'];
  var value = bytes / 1024;
  var unit = 0;
  while (value >= 1024 && unit < units.length - 1) {
    value /= 1024;
    unit++;
  }
  return '${value.toStringAsFixed(1).replaceAll('.', ',')} ${units[unit]}';
}
