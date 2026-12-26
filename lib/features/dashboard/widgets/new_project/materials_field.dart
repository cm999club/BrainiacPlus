import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../../../core/theme/app_icons.dart';
import '../../../../core/theme/glass_chips.dart';
import '../../../../core/widgets/cosmic/cosmic_backdrop.dart';
import '../hud/hud_theme.dart';

/// How «Scegli i file…» asks for files: the system dialog, several at once;
/// empty when the user dismisses it. A seam so tests never open a real one.
final materialsPickerProvider = Provider<Future<List<String>> Function()>(
  (ref) => () async {
    final picked = await FilePicker.platform.pickFiles(allowMultiple: true);
    return [for (final f in picked?.files ?? const <PlatformFile>[]) ?f.path];
  },
);

/// «Hai già del materiale?»: photos, videos, texts and logos to start from,
/// dropped here or chosen. Only their paths are kept until the project is
/// created: then they are copied in its `inbox/`.
class MaterialsField extends ConsumerStatefulWidget {
  final List<String> files;
  final ValueChanged<List<String>> onChanged;

  const MaterialsField({
    super.key,
    required this.files,
    required this.onChanged,
  });

  @override
  ConsumerState<MaterialsField> createState() => _MaterialsFieldState();
}

class _MaterialsFieldState extends ConsumerState<MaterialsField> {
  bool _over = false;
  bool _picking = false;
  bool _failed = false;

  void _add(Iterable<String> paths) {
    final next = [
      ...widget.files,
      for (final path in paths)
        if (path.isNotEmpty && !widget.files.contains(path)) path,
    ];
    if (next.length != widget.files.length) widget.onChanged(next);
  }

  Future<void> _pick() async {
    if (_picking) return;
    _picking = true;
    List<String> picked = const [];
    var failed = false;
    try {
      picked = await ref.read(materialsPickerProvider)();
    } catch (_) {
      // No dialog on this system (no zenity, no portal): dropping works.
      failed = true;
    }
    _picking = false;
    if (!mounted) return;
    setState(() => _failed = failed);
    _add(picked);
  }

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    return DropTarget(
      onDragEntered: (_) => setState(() => _over = true),
      onDragExited: (_) => setState(() => _over = false),
      onDragDone: (details) {
        setState(() => _over = false);
        _add([
          for (final f in details.files)
            if (f is! DropItemDirectory) f.path,
        ]);
      },
      child: Container(
        key: const ValueKey('np.materials'),
        width: double.infinity,
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: Color.alphaBlend(
            _over
                ? Neon.violet.withValues(alpha: 0.24)
                : Neon.lilac.withValues(alpha: 0.07),
            Neon.night,
          ),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: _over ? Neon.lilac : Colors.white.withValues(alpha: 0.14),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 12,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  _over ? t.npoMaterialsDrop : t.npoMaterialsHint,
                  style: const TextStyle(color: Colors.white70, fontSize: 12.5),
                ),
                OutlinedButton.icon(
                  key: const ValueKey('np.materialsPick'),
                  onPressed: _pick,
                  icon: const Icon(AppIcons.folderOpen, size: 15),
                  label: Text(t.npoAddFiles),
                ),
              ],
            ),
            if (_failed)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  t.npoFilesFailed,
                  key: const ValueKey('np.materialsError'),
                  style: const TextStyle(color: HudTheme.amber, fontSize: 12),
                ),
              ),
            if (widget.files.isNotEmpty) ...[
              const SizedBox(height: 10),
              GlassChipTheme(
                child: Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final (i, path) in widget.files.indexed)
                      InputChip(
                        key: ValueKey('np.material.$i'),
                        avatar: Icon(_iconOf(path), size: 15),
                        iconTheme: GlassChips.avatar(),
                        label: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 220),
                          child: Text(
                            p.basename(path),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        deleteButtonTooltipMessage: t.npoRemoveFile(
                          p.basename(path),
                        ),
                        onDeleted: () => widget.onChanged([
                          for (final f in widget.files)
                            if (f != path) f,
                        ]),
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

  static IconData _iconOf(String path) =>
      switch (p.extension(path).toLowerCase()) {
        '.png' ||
        '.jpg' ||
        '.jpeg' ||
        '.webp' ||
        '.gif' ||
        '.heic' ||
        '.svg' => AppIcons.fileImage,
        '.mp4' || '.mov' || '.mkv' || '.webm' || '.avi' => AppIcons.fileVideo,
        '.mp3' || '.wav' || '.flac' || '.m4a' || '.ogg' => AppIcons.fileAudio,
        _ => AppIcons.file,
      };
}
