import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/services/local_ai_presets.dart';
import '../../../../core/services/qwen_model.dart';
import '../../../../core/theme/app_icons.dart';
import '../../providers/engine_controller.dart';
import '../../providers/engines_live_provider.dart';
import '../../providers/extended_settings_provider.dart';
import '../../providers/local_server_providers.dart';
import '../settings_text.dart';
import 'engine_confirm.dart';
import 'engine_model_menu.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// The GGUF Qwen loads, as a large menu in the engine card.
///
/// The user asked on 2026-11-20 for «un dropdown moderno che cambia il
/// modello disponibile, con tutte le specifiche nel dropdown, bello grosso»,
/// with icons on the details, grouped, and the models' official logos.
/// Closed, it shows the GGUF that is loaded (from `/props`) or, with Qwen
/// off, the one that starts next. Open, one card per [QwenModel] with every
/// spec. Picking one saves it; with Qwen up holding another GGUF it
/// restarts Qwen with the pick through the engine controller (its wait and
/// its lock), asking first when Qwen has work. While the controller acts
/// on Qwen the menu stays shut and says what it is doing. Design:
/// `docs/superpowers/specs/2026-11-20-qwen-gguf-choice-design.md`, and
/// `2026-11-21-engine-deck-design.md` §6.2.
class QwenModelDropdown extends ConsumerStatefulWidget {
  const QwenModelDropdown({super.key});

  @override
  ConsumerState<QwenModelDropdown> createState() => _QwenModelDropdownState();
}

/// A [QwenModel] as the shared menu draws it: logo, credits, and its specs
/// in three groups — Memoria, Prestazioni, Comportamento.
EngineModelEntry _entryOf(QwenModel model, AppLocalizations t) =>
    EngineModelEntry(
      id: model.name,
      title: model.label,
      line: model.summary,
      maker: model.credits.first.$1,
      badge: model.badge,
      credits: model.credits,
      groups: [
        EngineModelGroup(t.emMemory, [
          EngineModelSpec(AppIcons.disk, t.emFile, model.fileSize),
          EngineModelSpec(AppIcons.gpu, t.emVram, model.vram),
          EngineModelSpec(AppIcons.contextWindow, t.emContext, model.context),
          EngineModelSpec(
            AppIcons.quantization,
            t.emQuantization,
            model.quantization,
          ),
        ]),
        EngineModelGroup(t.emPerformance, [
          EngineModelSpec(
            AppIcons.zap,
            t.emSpeed,
            model.speed,
            note: model.speedMeasured,
          ),
          EngineModelSpec(AppIcons.draftTokens, t.emMtpDraft, model.mtpDraft),
        ]),
        EngineModelGroup(t.emBehaviour, [
          EngineModelSpec(
            model.refuses ? AppIcons.shieldCheck : AppIcons.shieldOff,
            t.emRefusals,
            model.refusals,
          ),
          EngineModelSpec(AppIcons.license, t.emLicense, model.license),
          if (model.provenance != null)
            EngineModelSpec(
              AppIcons.provenance,
              t.emProvenance,
              model.provenance!,
            ),
        ]),
      ],
    );

class _QwenModelDropdownState extends ConsumerState<QwenModelDropdown> {
  final _menu = MenuController();
  final _triggerFocus = FocusNode(debugLabel: 'qwen-model.trigger');
  QwenModel? _target;
  String? _message;
  bool _messageOk = true;

  @override
  void initState() {
    super.initState();
    // Orca hears a focused control by its semantics flag: rebuild when the
    // keyboard focus comes or goes.
    _triggerFocus.addListener(_onFocus);
  }

  void _onFocus() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _triggerFocus.removeListener(_onFocus);
    _triggerFocus.dispose();
    super.dispose();
  }

  /// Saves [model] and, when Qwen is up holding another GGUF, restarts it
  /// with [model] through the controller: stop, wait until the old
  /// llama-server is gone, start (the controller reads the saved GGUF at
  /// the start). It asks first only when Qwen has work: a task in a tool
  /// step — in background or in the chat — or a research between two notes
  /// has no open call, but its next one would hit a Qwen that is down, and
  /// the rule of the work per engine ([engineRunningWorkProvider]) counts
  /// it. «Annulla» saves nothing. Nothing happens while the controller
  /// already acts on Qwen.
  Future<void> _pick(QwenModel model, String? loadedPath) async {
    const engine = LocalAiBackend.llamacpp;
    if (ref.read(engineControllerProvider).activityOf(engine) != null) return;
    final up = ref.read(enginesLiveProvider).valueOrNull?.isUp(engine) ?? false;
    final loaded = QwenModel.fromModelPath(loadedPath);
    final running = up && loadedPath != null;
    final restart = running && loaded != model;
    if (restart) {
      final go = await confirmEngineStop(
        context,
        engine: engine,
        work: ref.read(engineRunningWorkProvider)(engine),
        settings: ref.read(extendedSettingsProvider),
        restart: true,
      );
      if (!go || !mounted) return;
    }
    final settings = ref.read(extendedSettingsProvider);
    if (settings.qwenModel != model.name) {
      await ref
          .read(extendedSettingsProvider.notifier)
          .setSettings(settings.copyWith(qwenModel: model.name));
    }
    if (!restart || !mounted) return;
    await _restart(model);
  }

  Future<void> _restart(QwenModel model) async {
    const engine = LocalAiBackend.llamacpp;
    final controller = ref.read(engineControllerProvider.notifier);
    setState(() {
      _target = model;
      _message = context.l10n.emRestartingQwen(model.label);
      _messageOk = true;
    });
    final r = await controller.restart(engine);
    if (!mounted) return;
    // The outcome is the controller's last, which EngineOutcomeLine shows
    // beside the engine's buttons. One it did not keep — refused before
    // any door, another action having started meanwhile — is said here.
    final kept = identical(
      ref.read(engineControllerProvider).lastOf(engine),
      r,
    );
    setState(() {
      _target = null;
      _message = r.ok
          ? null
          : '${kept ? '' : '${r.message} '}'
                '${context.l10n.emChoiceKept('Qwen')}';
      _messageOk = kept || r.ok;
    });
  }

  void _toggle() {
    final busy = ref
        .read(engineControllerProvider)
        .activityOf(LocalAiBackend.llamacpp);
    if (busy != null) return;
    _menu.isOpen ? _menu.close() : _menu.open();
  }

  @override
  Widget build(BuildContext context) {
    final chosen = QwenModel.parse(
      ref.watch(extendedSettingsProvider.select((s) => s.qwenModel)),
    );
    final isOnline = ref.watch(
      enginesLiveProvider.select(
        (live) => live.valueOrNull?.isUp(LocalAiBackend.llamacpp) ?? false,
      ),
    );
    final loadedPath = isOnline
        ? ref.watch(qwenLoadedModelProvider).valueOrNull
        : null;
    final loaded = QwenModel.fromModelPath(loadedPath);
    final activity = ref.watch(
      engineControllerProvider.select(
        (s) => s.activityOf(LocalAiBackend.llamacpp)?.labelIn(context.l10n),
      ),
    );

    final EngineModelSlot slot;
    final QwenModel? shown;
    if (activity != null) {
      slot = EngineModelSlot.busy;
      shown = _target ?? chosen;
    } else if (!isOnline) {
      slot = EngineModelSlot.nextStart;
      shown = chosen;
    } else if (loadedPath == null) {
      slot = EngineModelSlot.unknown;
      shown = chosen;
    } else {
      slot = EngineModelSlot.loaded;
      shown = loaded; // null: a GGUF outside the list, from a terminal
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        LayoutBuilder(
          builder: (context, constraints) {
            final width = constraints.maxWidth;
            return MenuAnchor(
              controller: _menu,
              childFocusNode: _triggerFocus,
              alignmentOffset: const Offset(0, 6),
              style: engineModelMenuStyle(width),
              menuChildren: [
                for (final model in QwenModel.values)
                  MenuItemButton(
                    key: ValueKey('qwen-model.item.${model.name}'),
                    onPressed: () => _pick(model, loadedPath),
                    style: engineModelItemStyle(),
                    child: SizedBox(
                      width: width - 40,
                      child: EngineModelCard(
                        entry: _entryOf(model, context.l10n),
                        width: width - 40,
                        loaded:
                            slot == EngineModelSlot.loaded && model == loaded,
                        chosen: model == shown,
                        hint: switch (slot) {
                          EngineModelSlot.loaded when model != loaded =>
                            context.l10n.emPickRestartsQwen,
                          _ => null,
                        },
                        nextStart:
                            slot == EngineModelSlot.nextStart &&
                            model == chosen,
                      ),
                    ),
                  ),
              ],
              builder: (context, controller, _) => EngineModelTrigger(
                focusNode: _triggerFocus,
                focused: _triggerFocus.hasFocus,
                keyPrefix: 'qwen-model',
                semanticsName: context.l10n.emQwenModel,
                entry: shown == null ? null : _entryOf(shown, context.l10n),
                fileName: loadedPath?.split('/').last,
                slot: slot,
                activity: activity,
                open: controller.isOpen,
                onTap: _toggle,
              ),
            );
          },
        ),
        if (_message != null) ...[
          const SizedBox(height: 8),
          SelectableText(
            _message!,
            style: TextStyle(
              color: _messageOk
                  ? Colors.white.withValues(alpha: 0.6)
                  : SettingsText.errorColor,
              fontSize: 12,
              height: 1.4,
            ),
          ),
        ],
      ],
    );
  }
}
