import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_icons.dart';
import '../../../core/widgets/cosmic/cosmic_backdrop.dart';
import '../../../core/window/page_title.dart';
import '../../dashboard/widgets/hud/hud_contrast.dart';
import '../../dashboard/widgets/hud/hud_theme.dart';
import 'phone_uploads.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// Sceglie i file sul telefono e li mette in fila per [project]; poi apre
/// l'elenco degli invii. Niente si manda senza una scelta della persona.
Future<void> pickAndSendToProject(
  BuildContext context,
  WidgetRef ref, {
  required String project,
  required String projectName,
}) async {
  final List<({String path, String name, int size})> files;
  try {
    files = await ref.read(phoneFilePickerProvider)();
  } catch (_) {
    if (!context.mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(context.l10n.pupCantOpen)));
    return;
  }
  if (files.isEmpty || !context.mounted) return;
  ref.read(phoneUploadsProvider.notifier).add(project, projectName, files);
  await Navigator.of(
    context,
  ).push(MaterialPageRoute<void>(builder: (_) => const PhoneUploadsScreen()));
}

/// Gli invii del telefono: cosa sta andando al computer, cosa è arrivato e
/// dove, cosa si è fermato e perché.
class PhoneUploadsScreen extends ConsumerWidget {
  const PhoneUploadsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final items = ref.watch(phoneUploadsProvider);
    final controller = ref.read(phoneUploadsProvider.notifier);
    final anyFinished = items.any((i) => !i.active);
    return Scaffold(
      backgroundColor: Neon.night,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        foregroundColor: Colors.white,
        title: PageTitle.inAppBar(child: Text(context.l10n.pupTitle)),
        actions: [
          if (anyFinished)
            TextButton(
              key: const ValueKey('phone.uploads.clear'),
              onPressed: controller.clearFinished,
              style: TextButton.styleFrom(foregroundColor: Neon.peach),
              child: Text(context.l10n.pupClear),
            ),
        ],
      ),
      body: CosmicBackdrop(
        focus: const Alignment(0.2, -0.9),
        child: items.isEmpty
            ? Center(
                child: Padding(
                  padding: const EdgeInsets.all(28),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const NeonIconBadge(
                        icon: AppIcons.upload,
                        color: Neon.orange,
                        size: 52,
                      ),
                      const SizedBox(height: 16),
                      Text(
                        context.l10n.pupNone,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          color: Colors.white70,
                          fontSize: 15,
                        ),
                      ),
                    ],
                  ),
                ),
              )
            : ListView(
                key: const ValueKey('phone.uploads.list'),
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(4, 4, 4, 8),
                    child: Text(
                      context.l10n.pupKeepOpen,
                      style: TextStyle(
                        fontSize: 13,
                        height: 1.35,
                        color: hudMuted(context, 0.65),
                      ),
                    ),
                  ),
                  for (final item in items.reversed)
                    _UploadTile(item: item, controller: controller),
                ],
              ),
      ),
    );
  }
}

class _UploadTile extends StatelessWidget {
  final PhoneUploadItem item;
  final PhoneUploadsController controller;

  const _UploadTile({required this.item, required this.controller});

  @override
  Widget build(BuildContext context) {
    final (String line, Color color) = switch (item.status) {
      PhoneUploadStatus.waiting => (
        item.error ?? context.l10n.pupQueued(phoneBytesLabel(item.size)),
        hudMuted(context, 0.65),
      ),
      PhoneUploadStatus.sending => (
        '${context.l10n.pupProgress(phoneBytesLabel(item.confirmed), phoneBytesLabel(item.size))} '
            '· ${(item.fraction * 100).floor()} %',
        hudMuted(context, 0.75),
      ),
      PhoneUploadStatus.done => (
        context.l10n.pupArrived(item.projectName, item.savedAs ?? 'inbox'),
        HudTheme.ok,
      ),
      PhoneUploadStatus.failed => (
        item.error ?? context.l10n.pupFailed,
        Colors.orangeAccent,
      ),
    };
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Semantics(
        container: true,
        label: '${item.name}. $line',
        child: NeonGlass(
          radius: 18,
          fill: 0.08,
          padding: const EdgeInsets.fromLTRB(12, 12, 4, 12),
          child: Row(
            children: [
              // Che file è, a colpo d'occhio; spunta verde quando è arrivato.
              NeonIconBadge(
                icon: item.status == PhoneUploadStatus.done
                    ? AppIcons.check
                    : _kindIcon(item.name),
                color: switch (item.status) {
                  PhoneUploadStatus.done => const Color(0xFF16A34A),
                  PhoneUploadStatus.failed => Neon.coral,
                  _ => Neon.violet,
                },
                size: 34,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: ExcludeSemantics(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        item.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 6),
                      if (item.active)
                        LinearProgressIndicator(
                          value: item.status == PhoneUploadStatus.sending
                              ? item.fraction
                              : null,
                          minHeight: 5,
                          borderRadius: BorderRadius.circular(3),
                          color: Neon.orange,
                          backgroundColor: Colors.white12,
                        ),
                      const SizedBox(height: 6),
                      Text(
                        line,
                        style: TextStyle(
                          fontSize: 13,
                          height: 1.3,
                          color: color,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              if (item.active)
                IconButton(
                  key: ValueKey('phone.uploads.stop.${item.id}'),
                  tooltip: context.l10n.commonStop,
                  icon: const Icon(AppIcons.close, size: 20),
                  onPressed: () => controller.stop(item.id),
                ),
              if (item.status == PhoneUploadStatus.failed)
                IconButton(
                  key: ValueKey('phone.uploads.retry.${item.id}'),
                  tooltip: context.l10n.commonRetry,
                  icon: const Icon(AppIcons.refresh, size: 20),
                  onPressed: () => controller.retry(item.id),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// L'icona del tipo di file, dall'estensione.
IconData _kindIcon(String name) {
  final dot = name.lastIndexOf('.');
  final ext = dot < 0 ? '' : name.substring(dot + 1).toLowerCase();
  return switch (ext) {
    'mp4' || 'mov' || 'mkv' || 'webm' || 'avi' || '3gp' => AppIcons.fileVideo,
    'jpg' ||
    'jpeg' ||
    'png' ||
    'heic' ||
    'heif' ||
    'webp' ||
    'gif' => AppIcons.fileImage,
    'mp3' || 'wav' || 'm4a' || 'ogg' || 'flac' || 'aac' => AppIcons.fileAudio,
    'pdf' => AppIcons.filePdf,
    'md' || 'txt' || 'doc' || 'docx' => AppIcons.fileText,
    'zip' || 'rar' || '7z' || 'tar' || 'gz' => AppIcons.fileArchive,
    _ => AppIcons.file,
  };
}
