import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../core/services/engine_live.dart';
import '../../../../../core/services/local_ai_presets.dart';
import '../../../../../core/theme/app_icons.dart';
import '../../../../../core/widgets/model_logo.dart';
import '../../../providers/ds4_models_provider.dart';
import '../../../providers/engine_controller.dart';
import '../../../providers/engines_live_provider.dart';
import '../../../providers/extended_settings_provider.dart';
import '../../settings_card.dart';
import '../../settings_text.dart';
import '../engine_mark.dart';
import '../gpu_block_note.dart';
import 'engine_state.dart';
import 'engine_watermark.dart';

/// One of the three small cards beside the big one (spec
/// 2026-11-21-engine-deck, §2.2): the engine's logo, its name, its state,
/// its model in one line, «In uso» when the chat talks to it, and only the
/// urgent action when there is one (the GPU note: «Ferma Qwen», «Togli …
/// da Ollama»). Behind it all, on its right, its service's logo very large,
/// as a watermark the card's edge cuts ([EngineWatermark]).
///
/// A tap brings it to the big card ([onWatch]); it never changes the
/// engine in use, which only «Usa questo motore» does (the user's choice
/// B). For Orca the tappable part is one button that says the name, the
/// state and, for the engine in use, «in uso» («DwarfStar (DS4), acceso,
/// in uso»). The urgent action sits under it, never inside: a press on
/// «Ferma Qwen» is not a press on the card.
///
/// The state is the big card's, from the same sources: the controller's
/// activity first, then the engines' probe. Personalizzato is probed only
/// while in use with a saved address: a small card does not knock on an
/// address that may be off this machine.
class EngineSmallCard extends ConsumerStatefulWidget {
  const EngineSmallCard({
    super.key,
    required this.engine,
    required this.onWatch,
  });

  final LocalAiBackend engine;

  /// Asks the deck to show this engine in the big card.
  final VoidCallback onWatch;

  @override
  ConsumerState<EngineSmallCard> createState() => _EngineSmallCardState();
}

class _EngineSmallCardState extends ConsumerState<EngineSmallCard> {
  /// What the urgent action said last: kept, and shown, also once the block
  /// it freed is gone.
  String? _message;
  bool _messageOk = true;

  /// The tappable part's focus, so its one node for Orca says when it has
  /// it: the InkWell's own focus is under the excluded semantics.
  final _focus = FocusNode(debugLabel: 'engine-small');

  LocalAiBackend get _e => widget.engine;

  @override
  void initState() {
    super.initState();
    _focus.addListener(_focusChanged);
  }

  @override
  void dispose() {
    _focus
      ..removeListener(_focusChanged)
      ..dispose();
    super.dispose();
  }

  void _focusChanged() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final (:inUse, :hasAddress) = ref.watch(
      extendedSettingsProvider.select(
        (s) => (
          inUse: LocalAiPresets.parse(s.aiBackendPreset) == widget.engine,
          hasAddress: s.ollamaEndpoint?.trim().isNotEmpty ?? false,
        ),
      ),
    );
    final live = ref.watch(enginesLiveProvider).valueOrNull;
    final activity = ref.watch(
      engineControllerProvider.select((s) => s.activityOf(widget.engine)),
    );
    final custom = _e == LocalAiBackend.custom;
    final state = engineStateOf(
      _e,
      up: custom ? live?.up[_e] : live?.isUp(_e),
      activity: activity,
      probed: !custom || (inUse && hasAddress),
    );
    final qwenModel = ref.watch(qwenSpecsModelProvider);
    final block = live == null
        ? null
        : gpuBlockFor(_e, live, qwenModel: qwenModel);
    final label = LocalAiPresets.label(_e);

    return SettingsCard(
      padding: EdgeInsets.zero,
      // Also cuts the watermark where it goes past the card's edge.
      clipBehavior: Clip.antiAlias,
      child: Stack(
        fit: StackFit.passthrough,
        children: [
          // Behind everything: Orca never hears it, and a tap goes through
          // it to the card.
          Positioned.fill(child: EngineWatermark(engine: _e)),
          _content(
            state: state,
            inUse: inUse,
            label: label,
            model: _modelName(qwenModel.label),
            block: block,
          ),
        ],
      ),
    );
  }

  /// The tappable part, then the urgent action under it.
  ///
  /// In the deck's wide column the card is as tall as the deck gives it
  /// (EngineDeckWideLayout): the tappable part takes the room its content
  /// leaves, so a tap anywhere on the card brings it up, and the urgent
  /// action sits at the card's foot. Anywhere else the card is as tall as
  /// its content: a loose [Flexible] in a [MainAxisSize.min] column is
  /// both, where an Expanded would assert on a column of unbounded height.
  Widget _content({
    required EngineState state,
    required bool inUse,
    required String label,
    required String? model,
    required GpuBlock? block,
  }) {
    // Ollama beside a running Qwen is the normal state of this machine: the
    // note matters only when Ollama is the engine in use.
    final showBlock = block != null && (_e != LocalAiBackend.ollama || inUse);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Flexible(
          child: Semantics(
            button: true,
            focusable: true,
            focused: _focus.hasFocus,
            label:
                '$label, ${engineStateWord(state, context.l10n)}'
                '${inUse ? ', in uso' : ''}',
            onTap: widget.onWatch,
            excludeSemantics: true,
            child: InkWell(
              key: ValueKey('engine-small-${_e.name}'),
              focusNode: _focus,
              onTap: widget.onWatch,
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        EngineMark(engine: _e, size: 20, gap: 8),
                        // The name wraps, never cut: «DwarfStar (DS4)» on
                        // two lines reads, «DwarfStar (…» does not.
                        Expanded(
                          child: Text(
                            label,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 13.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                    // Under the name, so the name never moves when a pill
                    // comes; nothing at all, and no room kept, when there is
                    // neither a state to say nor «In uso».
                    if (state != EngineState.unprobed || inUse) ...[
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          // Scaled down rather than overflowing: with large
                          // text «Controllo…» is wider than a card of three
                          // in a row.
                          if (state != EngineState.unprobed)
                            FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: AlignmentDirectional.centerStart,
                              child: engineStatePill(state, context.l10n),
                            ),
                          if (inUse) const EngineInUseTag(),
                        ],
                      ),
                    ],
                    const SizedBox(height: 8),
                    _modelLine(model),
                  ],
                ),
              ),
            ),
          ),
        ),
        if (showBlock || _message != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (showBlock)
                  GpuBlockNote(
                    block: block,
                    emphasised: inUse,
                    onStart: () => setState(() => _message = null),
                    onResult: (result) {
                      if (!mounted) return;
                      setState(() {
                        _message = result.message;
                        _messageOk = result.ok;
                      });
                    },
                  ),
                if (_message != null) ...[
                  if (showBlock) const SizedBox(height: 6),
                  Text(
                    _message!,
                    style: TextStyle(
                      fontSize: 12,
                      height: 1.35,
                      color: _messageOk
                          ? Colors.white.withValues(alpha: 0.6)
                          : SettingsText.errorColor,
                    ),
                  ),
                ],
              ],
            ),
          ),
      ],
    );
  }

  /// The model of the engine, as its card names it: the one DS4 holds or
  /// loads next, the GGUF Qwen holds or loads next ([qwenLabel]), the one
  /// chosen for Ollama and for Personalizzato; null when none is chosen.
  String? _modelName(String qwenLabel) {
    String? chosen(String? name) {
      final n = name?.trim() ?? '';
      return n.isEmpty ? null : n;
    }

    return switch (_e) {
      LocalAiBackend.ds4 => ref.watch(ds4ShownModelProvider),
      LocalAiBackend.llamacpp => qwenLabel,
      LocalAiBackend.ollama => chosen(
        ref.watch(extendedSettingsProvider.select((s) => s.ollamaModelName)),
      ),
      LocalAiBackend.custom => chosen(
        ref.watch(extendedSettingsProvider.select((s) => s.customModelName)),
      ),
    };
  }

  /// The model in one line, cut with «…» and whole in its tooltip; its
  /// maker's logo beside it, the brain without a model or a known maker.
  Widget _modelLine(String? model) {
    final brain = Icon(
      AppIcons.brain,
      size: 13,
      color: Colors.white.withValues(alpha: 0.6),
    );
    final text = Text(
      model ?? 'nessun modello scelto',
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        color: Colors.white.withValues(alpha: 0.92),
        fontSize: 12,
        height: 1.3,
      ),
    );
    // Qwen's line names its GGUF by the menu's word («Normale»), which no
    // maker owns: the logo comes from the GGUF's model.
    final logoOf = _e == LocalAiBackend.llamacpp
        ? ref.watch(qwenSpecsModelProvider).modelName
        : model;
    return Row(
      children: [
        ModelMark(model: logoOf, size: 13, gap: 6, fallback: brain),
        Flexible(
          child: model == null ? text : Tooltip(message: model, child: text),
        ),
      ],
    );
  }
}
