import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../core/services/local_ai_presets.dart';
import '../../../../../core/theme/app_icons.dart';
import '../../../../../core/widgets/model_logo.dart';
import '../../../providers/ds4_models_provider.dart';
import '../../../providers/ds4_providers.dart';
import '../../../providers/engine_controller.dart';
import '../../../providers/engines_live_provider.dart';
import '../../../providers/extended_settings_provider.dart';
import '../../settings_card.dart';
import '../engine_mark.dart';
import 'engine_card_actions.dart';
import 'engine_info.dart';
import 'engine_model_section.dart';
import 'engine_state.dart';

/// The big card of the engine deck: the engine you look at (spec
/// 2026-11-21-engine-deck, §2.1), which is not always the engine in use —
/// only «Usa questo motore» changes that (the user's choice B).
///
/// From the top: who it is (its service's logo, its name, its model, its
/// state and «In uso»), then [EngineInfo], then its model
/// ([EngineModelSection]), then its actions and what they said
/// ([EngineCardActions]). Its state is the small cards',
/// from the same sources: the controller's activity first, then the
/// engines' probe; Personalizzato, which the engines' probe asks only while
/// in use, is asked at its saved address while you look at it
/// (`customEngineLiveProvider`).
///
/// [headingFocus] is the focus the deck moves to the name when another
/// engine comes up big: Tab then goes on to the card's controls. The rest
/// is the page's, handed to the model section ([EngineModelSection]):
/// Personalizzato's address being typed and how it is saved, and the way
/// to «Modelli di Ollama».
class EngineBigCard extends ConsumerStatefulWidget {
  const EngineBigCard({
    super.key,
    required this.engine,
    this.headingFocus,
    this.customAddress,
    this.addressError,
    this.onSaveAddress,
    this.onAddressEdited,
    this.onShowOllamaModels,
  });

  final LocalAiBackend engine;
  final FocusNode? headingFocus;
  final TextEditingController? customAddress;
  final String? addressError;
  final VoidCallback? onSaveAddress;
  final VoidCallback? onAddressEdited;
  final VoidCallback? onShowOllamaModels;

  @override
  ConsumerState<EngineBigCard> createState() => _EngineBigCardState();
}

class _EngineBigCardState extends ConsumerState<EngineBigCard> {
  @override
  void initState() {
    super.initState();
    if (widget.engine == LocalAiBackend.ds4) _readDs4BinaryAgain();
  }

  @override
  void didUpdateWidget(EngineBigCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.engine == LocalAiBackend.ds4 &&
        oldWidget.engine != LocalAiBackend.ds4) {
      _readDs4BinaryAgain();
    }
  }

  /// Who the DS4 binary is is not kept: a rebuild changes it under the
  /// running server, and the provider (not autoDispose) would say the one
  /// of the first time the card came up. From the container, as
  /// `EngineLogLinkRow` does.
  void _readDs4BinaryAgain() {
    final container = ProviderScope.containerOf(context, listen: false);
    if (!container.read(ds4ControlAvailableProvider)) return;
    container.invalidate(ds4BinaryInfoProvider);
  }

  LocalAiBackend get _e => widget.engine;

  @override
  Widget build(BuildContext context) {
    final inUse = ref.watch(
      extendedSettingsProvider.select(
        (s) => LocalAiPresets.parse(s.aiBackendPreset) == widget.engine,
      ),
    );
    final activity = ref.watch(
      engineControllerProvider.select((s) => s.activityOf(widget.engine)),
    );
    final bool? up;
    var probed = true;
    if (_e == LocalAiBackend.custom) {
      probed = ref.watch(
        extendedSettingsProvider.select(
          (s) => s.ollamaEndpoint?.trim().isNotEmpty ?? false,
        ),
      );
      up = probed ? ref.watch(customEngineLiveProvider).valueOrNull : null;
    } else {
      up = ref.watch(
        enginesLiveProvider.select((l) => l.valueOrNull?.isUp(widget.engine)),
      );
    }
    final state = engineStateOf(_e, up: up, activity: activity, probed: probed);

    return SettingsCard(
      key: ValueKey('engine-big-${_e.name}'),
      emphasis: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Il logo ufficiale del servizio, il più grande dell'app: è la
              // card del motore. Il modello ha il suo nella riga sotto.
              EngineMark(engine: _e, size: 40, gap: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _title(),
                    const SizedBox(height: 3),
                    _modelLine(_model()),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  if (state != EngineState.unprobed)
                    engineStatePill(state, context.l10n),
                  if (state != EngineState.unprobed && inUse)
                    const SizedBox(height: 6),
                  if (inUse) const EngineInUseTag(),
                ],
              ),
            ],
          ),
          const SizedBox(height: 14),
          EngineInfo(engine: _e),
          const SizedBox(height: 16),
          EngineModelSection(
            engine: _e,
            customAddress: widget.customAddress,
            addressError: widget.addressError,
            onSaveAddress: widget.onSaveAddress,
            onAddressEdited: widget.onAddressEdited,
            onShowOllamaModels: widget.onShowOllamaModels,
          ),
          const SizedBox(height: 16),
          EngineCardActions(engine: _e, customAddress: widget.customAddress),
        ],
      ),
    );
  }

  /// The engine's name, a heading for Orca, and where the deck puts the
  /// focus when this engine comes up big: out of Tab's way.
  Widget _title() {
    Widget title = Semantics(
      header: true,
      child: Text(
        LocalAiPresets.label(_e),
        style: const TextStyle(
          color: Colors.white,
          fontSize: 18,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
    final focus = widget.headingFocus;
    if (focus != null) {
      title = Focus(focusNode: focus, skipTraversal: true, child: title);
    }
    return title;
  }

  /// The model the engine answers with: the one DS4 holds (it may have
  /// been started from a terminal with another) or loads next, the GGUF
  /// Qwen holds or loads next, the one chosen for Ollama and for
  /// Personalizzato; null when none is chosen.
  String? _model() {
    String? chosen(String? name) {
      final n = name?.trim() ?? '';
      return n.isEmpty ? null : n;
    }

    return switch (_e) {
      LocalAiBackend.ds4 => ref.watch(ds4ShownModelProvider),
      LocalAiBackend.llamacpp => ref.watch(qwenSpecsModelProvider).modelName,
      LocalAiBackend.ollama => chosen(
        ref.watch(extendedSettingsProvider.select((s) => s.ollamaModelName)),
      ),
      LocalAiBackend.custom => chosen(
        ref.watch(extendedSettingsProvider.select((s) => s.customModelName)),
      ),
    };
  }

  /// The model on a line of its own: long GGUF names are cut, and whole in
  /// the tooltip. Its maker's logo beside it; without a model or a known
  /// maker the brain, so the name starts in one place for every model
  /// (drawing nothing moved it 20 px left).
  Widget _modelLine(String? model) {
    final line = Text(
      model ?? 'nessun modello scelto',
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: const TextStyle(
        color: Colors.white70,
        fontSize: 12,
        fontFamily: 'monospace',
      ),
    );
    return Row(
      key: const ValueKey('engine-big.model'),
      children: [
        ModelMark(
          model: model,
          size: 14,
          gap: 6,
          fallback: Icon(
            AppIcons.brain,
            size: 14,
            color: Colors.white.withValues(alpha: 0.6),
          ),
        ),
        Flexible(
          child: model == null ? line : Tooltip(message: model, child: line),
        ),
      ],
    );
  }
}
