import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../core/services/local_ai_presets.dart';
import '../../../../../core/services/local_server_control.dart';
import '../../../../../core/services/ollama_admin.dart';
import '../../../../../core/services/qwen_model.dart';
import '../../../../../core/theme/app_icons.dart';
import '../../../../../core/widgets/glass/glass_kit.dart';
import '../../../../../core/widgets/heading_semantics.dart';
import '../../../../../core/widgets/model_logo.dart';
import '../../../../dashboard/widgets/hud/hud_theme.dart';
import '../../../providers/engine_controller.dart';
import '../../../providers/engines_live_provider.dart';
import '../../../providers/extended_settings_provider.dart';
import '../../../providers/local_server_providers.dart';
import '../../../providers/ollama_inventory_provider.dart';
import '../../../services/model_catalog.dart';
import '../../settings_action.dart';
import '../../settings_text.dart';
import '../engine_confirm.dart';
import '../engine_lifecycle_actions.dart';
import '../engine_model_menu.dart';
import 'engine_state.dart';

/// Whether this computer has Qwen to offer in Ollama's list: `qwenctl` is
/// there, or Qwen is in use or answers all the same (started by hand).
final qwenOfferedProvider = Provider.autoDispose<bool>((ref) {
  if (ref.watch(localServerControlProvider).isAvailable(LocalServer.qwen)) {
    return true;
  }
  final inUse = ref.watch(
    extendedSettingsProvider.select(
      (s) => LocalAiPresets.parse(s.aiBackendPreset) == LocalAiBackend.llamacpp,
    ),
  );
  return inUse ||
      ref.watch(
        enginesLiveProvider.select(
          (l) => l.valueOrNull?.isUp(LocalAiBackend.llamacpp) ?? false,
        ),
      );
});

/// Ollama's models, Qwen among them: one row per model, and a tap makes it
/// the one that answers (the user, 2026-12-28: «deve esserci Ollama, e poi
/// da lì si configura il modello che tu vuoi»).
///
/// Two groups, because two programs run them: the Qwen GGUFs of `qwenctl`
/// (llama.cpp), only where they are ([qwenOfferedProvider]), and what Ollama
/// has downloaded. A tap saves the model and its server together, so nobody
/// has to know there are two. It starts nothing that is off; a Qwen up with
/// another GGUF is restarted with the one picked, as its old menu did.
///
/// [shown] is the server whose buttons are beside the list
/// (`EngineCardActions`); the other's are under its own group's title.
class OllamaFamilyModels extends ConsumerStatefulWidget {
  const OllamaFamilyModels({
    super.key,
    required this.shown,
    this.onShowOllamaModels,
  });

  final LocalAiBackend shown;

  /// Brings «Modelli di Ollama» into view, where models are downloaded.
  final VoidCallback? onShowOllamaModels;

  /// The two groups one beside the other from here.
  static const sideBySide = 860.0;

  @override
  ConsumerState<OllamaFamilyModels> createState() => _OllamaFamilyModelsState();
}

class _OllamaFamilyModelsState extends ConsumerState<OllamaFamilyModels> {
  /// Longer lists fold: the rest is one tap away.
  static const _few = 5;

  QwenModel? _openDetails;
  bool _all = false;
  String? _message;
  bool _messageOk = true;

  @override
  Widget build(BuildContext context) {
    final ollama = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: _ollamaGroup(context),
    );
    if (!ref.watch(qwenOfferedProvider)) return ollama;
    final qwen = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: _qwenGroup(context),
    );
    return LayoutBuilder(
      builder: (context, constraints) =>
          constraints.maxWidth < OllamaFamilyModels.sideBySide
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [qwen, const SizedBox(height: 14), ollama],
            )
          : Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: qwen),
                const SizedBox(width: 24),
                Expanded(child: ollama),
              ],
            ),
    );
  }

  // ── Qwen ────────────────────────────────────────────────────────────

  List<Widget> _qwenGroup(BuildContext context) {
    const engine = LocalAiBackend.llamacpp;
    final l10n = context.l10n;
    final (:inUse, :chosen) = ref.watch(
      extendedSettingsProvider.select(
        (s) => (
          inUse: LocalAiPresets.parse(s.aiBackendPreset) == engine,
          chosen: QwenModel.parse(s.qwenModel),
        ),
      ),
    );
    final up = ref.watch(
      enginesLiveProvider.select((l) => l.valueOrNull?.isUp(engine) ?? false),
    );
    final path = up ? ref.watch(qwenLoadedModelProvider).valueOrNull : null;
    final loaded = QwenModel.fromModelPath(path);
    final busy = ref.watch(
      engineControllerProvider.select((s) => s.activityOf(engine) != null),
    );
    // What answers: the GGUF held, or with Qwen off the one it starts with.
    // Null for a file outside the list, started from a terminal.
    final current = path == null || busy ? chosen : loaded;
    // Without its script nothing can load another: only what is there.
    final models =
        ref.watch(localServerControlProvider).isAvailable(LocalServer.qwen)
        ? QwenModel.values
        : [?current];
    return [
      _GroupTitle(title: 'Qwen', engine: engine, shown: widget.shown == engine),
      Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Text(l10n.efQwenNote, style: SettingsText.helper),
      ),
      if (path != null && loaded == null)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Text(
            l10n.efOutside(path.split('/').last),
            key: const ValueKey('qwen-model.outside'),
            style: SettingsText.helper,
          ),
        ),
      for (final m in models)
        EngineModelRow(
          key: ValueKey('qwen-model.item.${m.name}'),
          title: m.listName,
          subtitle: '${m.fileSize} · ${m.speed}',
          leading: ModelLogo(
            maker: m.credits.first.$1,
            badge: m.badge,
            size: 34,
          ),
          inUse: inUse && m == current,
          pill: m == loaded
              ? l10n.mmLoaded
              : m == chosen && inUse
              ? l10n.mmNextStart
              : null,
          onUse: busy ? null : () => _useQwen(m, path),
          detailsOpen: _openDetails == m,
          onDetails: () =>
              setState(() => _openDetails = _openDetails == m ? null : m),
          details: EngineModelSpecs(groups: qwenModelGroups(m, l10n)),
        ),
      if (_message != null)
        Text(
          _message!,
          key: const ValueKey('qwen-model.message'),
          style: SettingsText.helper.copyWith(
            color: _messageOk ? null : SettingsText.errorColor,
          ),
        ),
    ];
  }

  /// Makes [m] the model that answers. Asks once, and only when something is
  /// at stake: a restart while Qwen works, or a change of server while
  /// anything does.
  Future<void> _useQwen(QwenModel m, String? path) async {
    const engine = LocalAiBackend.llamacpp;
    if (ref.read(engineControllerProvider).activityOf(engine) != null) return;
    // The container, not the ref: the page may close while the dialog is
    // open, and the choice confirmed still counts.
    final container = ProviderScope.containerOf(context, listen: false);
    final settings = container.read(extendedSettingsProvider);
    final up = container.read(enginesLiveProvider).valueOrNull?.isUp(engine);
    final restart =
        up == true && path != null && QwenModel.fromModelPath(path) != m;
    final work = container.read(engineRunningWorkProvider)(engine);
    if (restart && work.isNotEmpty) {
      final go = await confirmEngineStop(
        context,
        engine: engine,
        work: work,
        settings: settings,
        restart: true,
      );
      if (!go) return;
    } else if (!await _mayChangeTo(engine, m.listName)) {
      return;
    }
    await container
        .read(extendedSettingsProvider.notifier)
        .setSettings(
          container
              .read(extendedSettingsProvider)
              .copyWith(aiBackendPreset: engine.name, qwenModel: m.name),
        );
    if (!restart) return;
    if (mounted) {
      setState(() {
        _message = context.l10n.emRestartingQwen(m.listName);
        _messageOk = true;
      });
    }
    final result = await container
        .read(engineControllerProvider.notifier)
        .restart(engine);
    if (!mounted) return;
    // What the controller kept is said beside the buttons; a refusal before
    // any door is said here.
    final kept = identical(
      ref.read(engineControllerProvider).lastOf(engine),
      result,
    );
    setState(() {
      _message = result.ok
          ? null
          : '${kept ? '' : '${result.message} '}'
                '${context.l10n.emChoiceKept('Qwen')}';
      _messageOk = kept || result.ok;
    });
  }

  /// Whether the requests may move to [engine]: yes when they go there
  /// already or nothing runs, otherwise what the person says.
  Future<bool> _mayChangeTo(LocalAiBackend engine, String name) async {
    final inUse = LocalAiPresets.parse(
      ref.read(extendedSettingsProvider).aiBackendPreset,
    );
    if (inUse == engine) return true;
    final work = ref.read(allRunningWorkProvider)();
    if (work.isEmpty) return true;
    return confirmEngineAction(
      context,
      title: context.l10n.ecaUseQ(name),
      lead: context.l10n.ecaUseLead(name),
      work: work,
      confirmLabel: context.l10n.ecaUse,
    );
  }

  // ── Ollama ──────────────────────────────────────────────────────────

  /// Every installed model but an embedding one: a model whose capabilities
  /// Ollama gave and that lacks «completion». An empty list means Ollama
  /// said nothing (an older Ollama, a failed `/api/show`): it stays.
  static bool _mayChat(OllamaInstalledModel m) =>
      m.capabilities.isEmpty || m.capabilities.contains('completion');

  List<Widget> _ollamaGroup(BuildContext context) {
    const engine = LocalAiBackend.ollama;
    final l10n = context.l10n;
    final up = ref.watch(
      enginesLiveProvider.select((l) => l.valueOrNull?.isUp(engine)),
    );
    final installed = ref.watch(ollamaInventoryProvider).valueOrNull;
    final (:inUse, :saved) = ref.watch(
      extendedSettingsProvider.select(
        (s) => (
          inUse: LocalAiPresets.parse(s.aiBackendPreset) == engine,
          saved: s.ollamaModelName?.trim() ?? '',
        ),
      ),
    );
    final read = up == true && installed != null;
    final all = installed ?? const <OllamaInstalledModel>[];
    // The saved one as Ollama lists it: «qwen3» is «qwen3:latest».
    bool isSaved(String n) =>
        saved.isNotEmpty && ModelCatalog.isInstalled(saved, {n});
    final models = !read
        ? const <OllamaInstalledModel>[]
        : [
            for (final m in all)
              if (_mayChat(m) || isSaved(m.name)) m,
          ];
    // The chosen one first: folded or not, it is there.
    final sorted = [
      ...models.where((m) => isSaved(m.name)),
      ...models.where((m) => !isSaved(m.name)),
    ];
    final missing = saved.isNotEmpty && !models.any((m) => isSaved(m.name));
    final fold = !_all && sorted.length > _few + 1;
    final note = up == false
        ? l10n.emOllamaDown
        : !read
        ? l10n.emReadingOllama
        : models.isEmpty
        ? l10n.emNoChatModel
        : null;
    final more = widget.onShowOllamaModels;
    return [
      _GroupTitle(
        title: l10n.efInstalled,
        engine: engine,
        shown: widget.shown == engine,
      ),
      // Off, the model chosen is still known: it can be used all the same.
      if (missing)
        EngineModelRow(
          key: ValueKey('ollama-model.item.$saved'),
          title: read ? l10n.emNotInstalled(saved) : saved,
          leading: _ollamaLogo(saved),
          inUse: inUse,
          onUse: () => _useOllama(saved),
        ),
      for (final m in fold ? sorted.take(_few) : sorted)
        EngineModelRow(
          key: ValueKey('ollama-model.item.${m.name}'),
          title: m.name,
          subtitle: [
            _gb(m.sizeBytes),
            ?m.parameterSize,
            ?m.quantization,
          ].join(' · '),
          leading: _ollamaLogo(m.name),
          inUse: inUse && isSaved(m.name),
          pill: m.isLoaded ? l10n.mmLoaded : null,
          onUse: () => _useOllama(m.name),
        ),
      if (note != null)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Text(note, style: SettingsText.helper),
        ),
      Wrap(
        spacing: 8,
        children: [
          if (fold)
            SettingsAction(
              key: const ValueKey('ollama-model.all'),
              label: l10n.efShowAll(sorted.length),
              icon: AppIcons.chevronDown,
              weight: ActionWeight.quiet,
              onPressed: () => setState(() => _all = true),
            ),
          if (more != null)
            SettingsAction(
              key: const ValueKey('engine.allModels'),
              label: l10n.efGetMore,
              icon: AppIcons.download,
              weight: ActionWeight.quiet,
              onPressed: more,
            ),
        ],
      ),
    ];
  }

  Widget _ollamaLogo(String name) => SizedBox.square(
    dimension: 34,
    child: Center(
      child: ModelMark(
        model: name,
        size: 30,
        fallback: const Icon(AppIcons.brain, size: 24, color: Colors.white70),
      ),
    ),
  );

  Future<void> _useOllama(String name) async {
    final container = ProviderScope.containerOf(context, listen: false);
    if (!await _mayChangeTo(LocalAiBackend.ollama, name)) return;
    await container
        .read(extendedSettingsProvider.notifier)
        .setSettings(
          container
              .read(extendedSettingsProvider)
              .copyWith(
                aiBackendPreset: LocalAiBackend.ollama.name,
                ollamaModelName: name,
              ),
        );
  }

  static String _gb(int bytes) =>
      '${(bytes / 1e9).toStringAsFixed(1).replaceAll('.', ',')} GB';
}

/// A group's name with the state of the program that runs it and, when its
/// buttons are not beside the list, those buttons.
class _GroupTitle extends ConsumerWidget {
  const _GroupTitle({
    required this.title,
    required this.engine,
    required this.shown,
  });

  final String title;
  final LocalAiBackend engine;
  final bool shown;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final up = ref.watch(
      enginesLiveProvider.select((l) => l.valueOrNull?.isUp(engine)),
    );
    final activity = ref.watch(
      engineControllerProvider.select((s) => s.activityOf(engine)),
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 10,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              HeadingSemantics(
                level: 3,
                child: Text(
                  title,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              engineStatePill(
                engineStateOf(engine, up: up, activity: activity),
                context.l10n,
              ),
              if (!shown) EngineLifecycleActions(engine: engine),
            ],
          ),
          if (!shown) EngineOutcomeLine(engine: engine),
        ],
      ),
    );
  }
}

/// A model of an engine: a tap makes it the one that answers.
class EngineModelRow extends StatelessWidget {
  const EngineModelRow({
    super.key,
    required this.title,
    required this.leading,
    required this.inUse,
    required this.onUse,
    this.subtitle,
    this.pill,
    this.details,
    this.detailsOpen = false,
    this.onDetails,
  });

  final String title;
  final String? subtitle;
  final Widget leading;
  final bool inUse;

  /// «Caricato», «Al prossimo avvio».
  final String? pill;

  /// Null: it cannot be chosen now.
  final VoidCallback? onUse;
  final Widget? details;
  final bool detailsOpen;
  final VoidCallback? onDetails;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    // Loaded with another one chosen for the next start: a tap goes back.
    final tap = inUse && pill != l10n.mmNextStart ? null : onUse;
    return LayoutBuilder(
      builder: (context, constraints) {
        // Narrow, or with large text, the words go under the name: beside
        // it they would leave it no room.
        final under =
            constraints.maxWidth < MediaQuery.textScalerOf(context).scale(440);
        final words = Wrap(
          spacing: 8,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (pill != null) EngineModelPill(label: pill!),
            if (inUse)
              const EngineInUseTag()
            else
              Text(
                l10n.ecaUse,
                style: TextStyle(
                  color: Colors.white.withValues(
                    alpha: onUse == null ? .5 : .95,
                  ),
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
          ],
        );
        final open = detailsOpen ? details : null;
        return GlassTile(
          title: title,
          subtitle: subtitle,
          leading: leading,
          selected: inUse,
          tone: HudTheme.accent,
          onTap: tap,
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (!under) words,
              if (onDetails != null)
                IconButton(
                  tooltip: l10n.efDetailsOf(title),
                  visualDensity: VisualDensity.compact,
                  onPressed: onDetails,
                  icon: Icon(
                    detailsOpen ? AppIcons.chevronUp : AppIcons.info,
                    size: 17,
                    color: Colors.white70,
                  ),
                )
              else
                const SizedBox(width: 6),
            ],
          ),
          body: !under && open == null
              ? null
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (under)
                      Padding(
                        padding: const EdgeInsets.only(left: 46, top: 6),
                        child: words,
                      ),
                    if (open != null)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(0, 12, 4, 4),
                        child: open,
                      ),
                  ],
                ),
        );
      },
    );
  }
}

/// Every fact of a Qwen GGUF, in three groups (the user's «tutte le
/// specifiche», 2026-11-20): behind the row's «i».
List<EngineModelGroup> qwenModelGroups(QwenModel m, AppLocalizations t) => [
  EngineModelGroup(t.emMemory, [
    EngineModelSpec(AppIcons.disk, t.emFile, m.fileSize),
    EngineModelSpec(AppIcons.gpu, t.emVram, m.vram),
    EngineModelSpec(AppIcons.contextWindow, t.emContext, m.context),
    EngineModelSpec(AppIcons.quantization, t.emQuantization, m.quantization),
  ]),
  EngineModelGroup(t.emPerformance, [
    EngineModelSpec(AppIcons.zap, t.emSpeed, m.speed, note: m.speedMeasured),
    EngineModelSpec(AppIcons.draftTokens, t.emMtpDraft, m.mtpDraft),
  ]),
  EngineModelGroup(t.emBehaviour, [
    EngineModelSpec(
      m.refuses ? AppIcons.shieldCheck : AppIcons.shieldOff,
      t.emRefusals,
      m.refusals,
    ),
    EngineModelSpec(AppIcons.license, t.emLicense, m.license),
    EngineModelSpec(
      AppIcons.provenance,
      t.emProvenance,
      [for (final (_, what) in m.credits) what, ?m.provenance].join(' · '),
    ),
  ]),
];
