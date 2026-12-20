import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/model_catalog/figures.dart';
import '../../../../core/model_catalog/fit.dart';
import '../../../../core/model_catalog/image_catalog.dart';
import '../../../../core/model_catalog/model_catalog_entry.dart';
import '../../../../core/services/ollama_admin.dart';
import '../../../../core/services/ollama_service_control.dart';
import '../../../../core/theme/app_icons.dart';
import '../../../../core/widgets/model_logo.dart';
import '../../../dashboard/widgets/hud/hud_theme.dart';
import '../../providers/extended_settings_provider.dart';
import '../../providers/machine_providers.dart';
import '../../providers/ollama_inventory_provider.dart';
import '../../providers/ollama_service_providers.dart';
import '../../providers/reader_vram_provider.dart';
import '../settings_text.dart';
import 'ollama_off_note.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// «Lettore in Ollama»: the reader of attached images, picked among the
/// models Ollama has and declares able to read (`/api/show` capabilities
/// with «vision»), plus «Nessuno».
///
/// A text-only model is never offered: the old free field took any name,
/// and a model that reads no image said «Installato». Each item says its
/// size and how it fits this machine now («gemma4:12b · 7,2 GB · ci sta
/// adesso»), by the catalog's rule and on what this machine measured of
/// it, as its row under «Consigliati» is; a reader the catalog does not
/// know is rated from what Ollama says it weighs. A pick writes the
/// setting and nothing else: no download, nothing loaded.
class ReaderPicker extends ConsumerWidget {
  const ReaderPicker({super.key, this.menuKey});

  /// Opens the menu from elsewhere («Scegline un altro»).
  final GlobalKey<PopupMenuButtonState<String>>? menuKey;

  /// The value of «Nessuno»: no reader.
  static const none = '';

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final reader = ref.watch(
      extendedSettingsProvider.select((s) => s.ollamaVisionModel.trim()),
    );
    final inventory = ref.watch(ollamaInventoryProvider);
    final profile = ref.watch(machineProfileProvider).valueOrNull;
    final now = ref.watch(gpuNowProvider);
    final software = ref.watch(softwareFactsProvider);
    // The measure replaces the estimate, as on the suggestion rows: one
    // model, one verdict in the card.
    final measures = ref.watch(readerVramProvider);
    final models = inventory.valueOrNull;
    // Ollama answered nothing: off. While it is first asked, no verdict.
    final off = (inventory.hasValue || inventory.hasError) && models == null;
    // How Ollama starts on this machine, read only when it is off: the
    // installation no longer starts a stopped ollama.service.
    final unit = off ? ref.watch(ollamaUnitProvider).valueOrNull : null;
    final readers = [
      for (final m in models ?? const <OllamaInstalledModel>[])
        if (m.seesImages) m,
    ];

    String label(OllamaInstalledModel m) {
      final head = '${m.name} · ${sizeGb(m.sizeBytes)} GB';
      final machine = profile;
      if (machine == null) return head;
      final entry =
          catalogEntryForTag(m.name) ??
          ModelCatalogEntry.installedReader(m.name, m.sizeBytes);
      final fit = fitOf(
        entry,
        machine,
        now,
        software: software,
        measuredVramBytes: measures[m.name]?.totalBytes,
        installed: true,
      );
      return '$head · ${fit.inline}';
    }

    // White on the menu's dark panel, in both themes: the light theme's
    // own text is dark.
    const item = TextStyle(color: Colors.white, fontSize: 13);
    final enabled = models != null;
    return MergeSemantics(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(context.l10n.rpReader, style: SettingsText.fieldLabel),
          const SizedBox(height: 6),
          PopupMenuButton<String>(
            key: menuKey,
            tooltip: context.l10n.rpChoose,
            color: HudTheme.panel,
            enabled: enabled,
            initialValue: reader,
            onSelected: (value) => _pick(ref, value),
            itemBuilder: (context) => [
              for (final m in readers)
                PopupMenuItem(
                  value: m.name,
                  child: Row(
                    children: [
                      ModelMark(model: m.name, size: 16, gap: 8),
                      Flexible(child: Text(label(m), style: item)),
                    ],
                  ),
                ),
              PopupMenuItem(
                value: none,
                child: Text(context.l10n.rpNone, style: item),
              ),
            ],
            child: _Shown(reader: reader, enabled: enabled),
          ),
          if (off) ...[
            const SizedBox(height: 6),
            Text(_offNote(unit, context.l10n), style: SettingsText.helper),
          ] else if (models != null && readers.isEmpty) ...[
            const SizedBox(height: 6),
            Text(context.l10n.rpNoReader, style: SettingsText.helper),
          ],
        ],
      ),
    );
  }

  void _pick(WidgetRef ref, String value) {
    final settings = ref.read(extendedSettingsProvider);
    if (settings.ollamaVisionModel.trim() == value) return;
    ref
        .read(extendedSettingsProvider.notifier)
        .setSettings(settings.copyWith(ollamaVisionModel: value));
  }

  /// Why the picker is off, and how Ollama starts on this machine
  /// ([ollamaOffNote], as the reader rows under it say it).
  static String _offNote(OllamaUnit? unit, AppLocalizations t) =>
      ollamaOffNote(unit, what: t.rpDontKnow, l10n: t);
}

/// The picker closed: the reader in use, with its logo, as a field.
class _Shown extends StatelessWidget {
  const _Shown({required this.reader, required this.enabled});

  final String reader;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final ink = enabled ? Colors.white : Colors.white.withValues(alpha: 0.6);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          if (reader.isNotEmpty) ModelMark(model: reader, size: 16, gap: 8),
          Expanded(
            child: Text(
              reader.isEmpty ? context.l10n.rpNone : reader,
              style: TextStyle(color: ink, fontSize: 13),
              overflow: TextOverflow.ellipsis,
            ),
          ),
          Icon(AppIcons.chevronDown, size: 16, color: ink),
        ],
      ),
    );
  }
}
