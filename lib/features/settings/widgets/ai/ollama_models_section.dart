import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/providers/ai_settings_providers.dart';
import '../../../../core/services/engine_live.dart';
import '../../../../core/services/local_ai_presets.dart';
import '../../../../core/services/ollama_admin.dart';
import '../../../../core/services/ollama_service_control.dart';
import '../../../../core/theme/app_icons.dart';
import '../../../../core/theme/colors.dart';
import '../../../../core/widgets/model_logo.dart';
import '../../../ai_assistant/services/agent_labels_it.dart';
import '../../../ai_assistant/services/agent_registry.dart';
import '../../../dashboard/widgets/hud/hud_theme.dart';
import '../../models/extended_settings.dart';
import '../../providers/engines_live_provider.dart';
import '../../providers/extended_settings_provider.dart';
import '../../providers/ollama_inventory_provider.dart';
import '../../providers/ollama_service_providers.dart';
import '../../providers/reading_status_provider.dart';
import '../../services/model_catalog.dart';
import '../../services/reading_status.dart';
import '../settings_text.dart';
import '../settings_warning.dart';
import 'capability_chip.dart';
import 'ollama_model_shop.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// What an installed model can be used for, from its row.
enum OllamaModelUse { chat, reserve, images }

/// What [model] is used for now, in the words of the row: «Chat» (only
/// when Ollama answers the chat), «Riserva» (only while the reserve is
/// on and is Ollama), «Immagini» (only while the images go to the reader
/// in Ollama, [imagesToReader]: a chat model that reads them stands in for
/// it), «Agente …».
List<String> ollamaModelRoles(
  String model,
  ExtendedAppSettings s,
  Map<String, String> agentNames, {
  bool imagesToReader = true,
  AppLocalizations? l10n,
}) {
  final t = l10n ?? italianL10n;
  bool same(String? other) {
    final o = other?.trim() ?? '';
    return o.isNotEmpty && ModelCatalog.isInstalled(o, {model});
  }

  final target = s.aiTarget;
  final roles = <String>[
    if (target.baseUrl == LocalAiPresets.ollamaBaseUrl && same(target.model))
      t.omRoleChat,
    if (s.aiFailoverEnabled &&
        target.fallbackBaseUrl == LocalAiPresets.ollamaBaseUrl &&
        same(target.fallbackModel))
      t.omRoleReserve,
    if (imagesToReader && same(s.ollamaVisionModel)) t.omRoleImages,
  ];
  for (final e in s.agentModelOverrides.entries) {
    if (e.value.backendId != LocalAiBackend.ollama.name) continue;
    final assigned = (e.value.model?.trim().isNotEmpty ?? false)
        ? e.value.model
        : s.ollamaModelName;
    if (same(assigned)) roles.add(t.omRoleAgent(agentNames[e.key] ?? e.key));
  }
  return roles;
}

/// «Modelli di Ollama»: what is on the disk, what is in memory, what each
/// model is and is for, and under them how to get a new one
/// ([OllamaModelShop]).
///
/// The tab showed Ollama's models only as names in a dropdown, and only
/// with Ollama as the engine: with Qwen in use, the models the reserve and
/// the images depend on were invisible, and a local alias named
/// «claude-3-5-sonnet-latest» passed for Anthropic's model.
class OllamaModelsSection extends ConsumerWidget {
  const OllamaModelsSection({super.key, this.registry});

  /// Injectable for tests; production uses the shared persona catalog.
  final AgentRegistry? registry;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _installed(context, ref),
        // Under the rows, or under the note that says why there are none,
        // whatever Ollama's state: finding a model is the way out of an
        // empty list, and down, the shop's «Scarica» says it waits.
        const SizedBox(height: 16),
        const OllamaModelShop(),
      ],
    );
  }

  /// What Ollama has, or why it cannot be said.
  Widget _installed(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(extendedSettingsProvider);
    final live = ref.watch(enginesLiveProvider).valueOrNull;
    final reading = context.l10n.omReading;

    // Whether Ollama answers comes from the engines' probe, the one the
    // engine cards read: the inventory has a round of its own (10 s), and
    // its «no answer» or a list read before a stop would contradict them.
    // «ollama serve» is no longer suggested: here Ollama is a system
    // service, and it would start a second one on the same port.
    if (live == null) return Text(reading, style: SettingsText.helper);
    if (!live.isUp(LocalAiBackend.ollama)) {
      // The unit tells a stopped Ollama from a missing one, read only
      // while it does not answer.
      return switch (ref.watch(ollamaUnitProvider).valueOrNull) {
        null => Text(reading, style: SettingsText.helper),
        OllamaUnit.present => Text(
          context.l10n.omStopped,
          style: SettingsText.helper,
        ),
        OllamaUnit.masked => const SettingsWarning(
          OllamaServiceControl.maskedNote,
        ),
        OllamaUnit.missing => Text(
          context.l10n.omDown,
          style: SettingsText.helper,
        ),
      };
    }
    final models = ref.watch(ollamaInventoryProvider).valueOrNull;
    // Up, and its list not read yet (or its round has not caught up).
    if (models == null) return Text(reading, style: SettingsText.helper);
    // How to get one is right below, in the shop.
    if (models.isEmpty) {
      return Text(context.l10n.omEmpty, style: SettingsText.helper);
    }

    final agentNames = {
      for (final a in (registry ?? AgentRegistry()).agents)
        a.id: agentLabelIt(a).$1,
    };
    // The one rule of who reads the images: with the chat model reading
    // them, the chosen reader waits, and is not «Immagini».
    final imagesToReader =
        ref.watch(readingStatusProvider).kind != ReadingKind.chatEngine;
    final disk = models.fold<int>(0, (t, m) => t + m.sizeBytes);
    final loaded = [
      for (final m in models)
        if (m.isLoaded) m,
    ];
    // Qwen or DS4 hold the GPU: a model loaded now would run partly on the
    // CPU. Said once, and «Carica» is not offered.
    final block = gpuBlockFor(
      LocalAiBackend.ollama,
      live,
      qwenModel: ref.watch(qwenSpecsModelProvider),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          '${models.length} ${models.length == 1 ? 'modello' : 'modelli'} · '
          '${gb(disk)} GB su disco · in memoria: '
          '${loaded.isEmpty ? 'nessuno' : loaded.map((m) => '${m.name} (${gb(m.loadedVramBytes ?? 0)} GB)').join(', ')}',
          style: SettingsText.helper,
        ),
        if (block != null) ...[
          const SizedBox(height: 8),
          SettingsWarning(block.message),
        ],
        const SizedBox(height: 10),
        for (final (i, m) in models.indexed) ...[
          if (i > 0) const SizedBox(height: 8),
          _ModelRow(
            key: ValueKey('ollama-model-${m.name}'),
            model: m,
            roles: ollamaModelRoles(
              m.name,
              settings,
              agentNames,
              imagesToReader: imagesToReader,
              l10n: context.l10n,
            ),
            chosenReader: ModelCatalog.isInstalled(
              settings.ollamaVisionModel.trim(),
              {m.name},
            ),
            canLoad: block == null,
            primaryIsOllama:
                LocalAiPresets.parse(settings.aiBackendPreset) ==
                LocalAiBackend.ollama,
          ),
        ],
      ],
    );
  }

  /// «18,8»: GiB with one Italian decimal.
  static String gb(int bytes) =>
      (bytes / (1 << 30)).toStringAsFixed(1).replaceAll('.', ',');
}

class _ModelRow extends ConsumerStatefulWidget {
  const _ModelRow({
    super.key,
    required this.model,
    required this.roles,
    required this.canLoad,
    required this.primaryIsOllama,
    this.chosenReader = false,
  });

  final OllamaInstalledModel model;
  final List<String> roles;
  final bool canLoad;
  final bool primaryIsOllama;

  /// The reader chosen for images, even while the chat model reads them:
  /// still kept from deletion, in its own words.
  final bool chosenReader;

  @override
  ConsumerState<_ModelRow> createState() => _ModelRowState();
}

class _ModelRowState extends ConsumerState<_ModelRow> {
  bool _busy = false;
  String? _message;
  bool _ok = true;

  OllamaInstalledModel get m => widget.model;

  /// «qwen3 · 32,8B · Q4_K_M · contesto 40k · denso · 18,8 GB».
  String get _facts => [
    ?m.family,
    if (m.parameterSize != null) m.parameterSize!.replaceAll('.', ','),
    ?m.quantization,
    if (m.contextLength != null)
      context.l10n.omContext('${m.contextLength! ~/ 1024}'),
    m.isMoE ? context.l10n.omMoe('${m.expertCount}') : context.l10n.omDense,
    '${OllamaModelsSection.gb(m.sizeBytes)} GB',
  ].join(' · ');

  static final _cloudName = RegExp(
    r'claude|gpt|gemini|sonnet|opus',
    caseSensitive: false,
  );

  @override
  Widget build(BuildContext context) {
    final roles = widget.roles;
    final deletable = roles.isEmpty && !widget.chosenReader;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.04),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: m.isLoaded
              ? HudTheme.ok.withValues(alpha: 0.5)
              : Colors.white.withValues(alpha: 0.1),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 6,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              // Logo and name together: the Wrap moves them as one.
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ModelMark(model: m.name, size: 20, gap: 8),
                  Flexible(
                    child: Text(
                      m.name,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
              for (final r in roles) CapabilityChip(r, AppColors.brandCoral),
              if (m.isLoaded)
                CapabilityChip(
                  context.l10n.omInMemory(
                    OllamaModelsSection.gb(m.loadedVramBytes!),
                    _until(),
                  ),
                  HudTheme.ok,
                ),
            ],
          ),
          const SizedBox(height: 4),
          Text(_facts, style: SettingsText.detail),
          if (m.usesTools || m.thinks || m.seesImages) ...[
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              children: [
                if (m.usesTools) CapabilityChip('strumenti', Colors.white70),
                if (m.thinks) CapabilityChip('ragionamento', Colors.white70),
                if (m.seesImages) CapabilityChip('immagini', Colors.white70),
              ],
            ),
          ],
          if (m.isAlias) ...[
            const SizedBox(height: 6),
            Text(
              '${context.l10n.omAliasOf('${m.parentModel}')}'
              '${_cloudName.hasMatch(m.name) ? context.l10n.omNotCloud : ''}',
              style: SettingsText.helper,
            ),
          ],
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              _useMenu(),
              if (m.isLoaded)
                _textAction(context.l10n.omUnload, AppIcons.stop, _unload)
              else if (widget.canLoad)
                _textAction(context.l10n.omLoad, AppIcons.play, _load),
              IconButton(
                tooltip: roles.isNotEmpty
                    ? context.l10n.omInUse(roles.join(', '))
                    : widget.chosenReader
                    ? context.l10n.omReaderChosen
                    : context.l10n.omDeleteDisk,
                onPressed: deletable && !_busy ? _delete : null,
                icon: Icon(
                  AppIcons.delete,
                  size: 16,
                  color: deletable
                      ? Colors.white70
                      : Colors.white.withValues(alpha: 0.3),
                ),
              ),
              if (_busy)
                const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
            ],
          ),
          if (_message != null)
            Text(
              _message!,
              style: TextStyle(
                fontSize: 12,
                color: _ok
                    ? Colors.white.withValues(alpha: 0.6)
                    : SettingsText.errorColor,
              ),
            ),
        ],
      ),
    );
  }

  String _until() {
    final u = m.loadedUntil?.toLocal();
    if (u == null) return '';
    String two(int n) => n.toString().padLeft(2, '0');
    return context.l10n.omUntil('${two(u.hour)}:${two(u.minute)}');
  }

  Widget _textAction(String label, IconData icon, VoidCallback onTap) =>
      TextButton.icon(
        onPressed: _busy ? null : onTap,
        icon: Icon(icon, size: 15),
        label: Text(label),
        style: TextButton.styleFrom(
          foregroundColor: Colors.white,
          visualDensity: VisualDensity.compact,
        ),
      );

  Widget _useMenu() {
    return PopupMenuButton<OllamaModelUse>(
      tooltip: context.l10n.omWhatFor,
      color: HudTheme.panel,
      onSelected: _use,
      itemBuilder: (context) => [
        PopupMenuItem(
          value: OllamaModelUse.chat,
          child: Text(
            widget.primaryIsOllama
                ? context.l10n.omRoleChat
                : context.l10n.omChatWhenOllama,
          ),
        ),
        PopupMenuItem(
          value: OllamaModelUse.reserve,
          enabled: !widget.primaryIsOllama,
          child: Text(
            widget.primaryIsOllama
                ? context.l10n.omReserveAlready
                : context.l10n.omRoleReserve,
          ),
        ),
        PopupMenuItem(
          value: OllamaModelUse.images,
          enabled: m.seesImages,
          child: Text(
            m.seesImages ? context.l10n.omRoleImages : context.l10n.omImagesNo,
          ),
        ),
      ],
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(AppIcons.check, size: 15, color: Colors.white),
            const SizedBox(width: 6),
            Text(
              context.l10n.omUseFor,
              style: TextStyle(color: Colors.white, fontSize: 13),
            ),
          ],
        ),
      ),
    );
  }

  void _use(OllamaModelUse use) {
    final s = ref.read(extendedSettingsProvider);
    final next = switch (use) {
      OllamaModelUse.chat => s.copyWith(ollamaModelName: m.name),
      OllamaModelUse.reserve => s.copyWith(
        aiFallbackBackend: LocalAiBackend.ollama.name,
        aiFallbackModel: m.name,
        aiFailoverEnabled: true,
      ),
      OllamaModelUse.images => s.copyWith(ollamaVisionModel: m.name),
    };
    ref.read(extendedSettingsProvider.notifier).setSettings(next);
  }

  Future<void> _run(
    Future<bool> Function() action,
    String ok,
    String ko,
  ) async {
    setState(() {
      _busy = true;
      _message = null;
    });
    final done = await action();
    if (!mounted) return;
    setState(() {
      _busy = false;
      _ok = done;
      _message = done ? ok : ko;
    });
    ref.invalidate(ollamaInventoryProvider);
    ref.invalidate(enginesLiveProvider);
    ref.invalidate(ollamaAvailableModelsProvider);
  }

  Future<void> _load() => _run(
    () => ref.read(ollamaAdminProvider).load(m.name),
    context.l10n.omLoaded,
    context.l10n.omNotLoaded,
  );

  Future<void> _unload() => _run(
    () => ref.read(ollamaAdminProvider).unload(m.name),
    context.l10n.omUnloaded,
    context.l10n.omNotUnloaded(m.name),
  );

  /// Deleting frees the disk and costs a new download: asked first, with
  /// how much and how to get it back.
  Future<void> _delete() async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(context.l10n.omDeleteQ(m.name)),
        content: Text(
          context.l10n.omDeleteBody(
            OllamaModelsSection.gb(m.sizeBytes),
            '${m.isAlias ? m.parentModel : m.name}',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(context.l10n.commonCancel),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(context.l10n.omDelete),
          ),
        ],
      ),
    );
    if (yes != true || !mounted) return;
    await _run(
      () => ref.read(ollamaAdminProvider).delete(m.name),
      context.l10n.omDeleted,
      context.l10n.omNotDeleted,
    );
  }
}
