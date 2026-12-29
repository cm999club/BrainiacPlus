import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../core/services/engine_family.dart';
import '../../../../../core/services/local_ai_presets.dart';
import '../../../providers/ds4_providers.dart';
import '../../../providers/extended_settings_provider.dart';
import '../../settings_card.dart';
import '../engine_mark.dart';
import '../mac_engine_section.dart';
import 'engine_card_actions.dart';
import 'engine_info.dart';
import 'engine_model_section.dart';
import 'engine_state.dart';
import 'engine_tile.dart';
import 'ollama_family_models.dart';

/// The engine you look at (spec 2026-12-28-engines-two-steps), which is not
/// always the engine in use (the user's choice B, 2026-11-21).
///
/// Its name and state, then two sides: the model to choose
/// ([EngineModelSection]) and the server that runs it, with what is in its
/// way ([EngineInfo]) and its buttons ([EngineCardActions]). One under the
/// other when narrow, the model first; and with Qwen in Ollama's list, whose
/// two groups take the whole width.
///
/// Ollama has two servers behind it, its own and Qwen's: this side shows the
/// one that answers ([shownBackendOf]), the other has its buttons in the
/// list. On a Mac and on Windows the app starts no engine: there the side
/// says how each is installed ([MacEngineSection]).
///
/// [headingFocus] is the focus the deck moves to the name when another
/// engine comes up: Tab then goes on to the card's controls. The rest is
/// the page's, handed to the model section: Personalizzato's address being
/// typed and how it is saved, and the way to «Modelli di Ollama».
class EngineBigCard extends ConsumerStatefulWidget {
  const EngineBigCard({
    super.key,
    required this.family,
    this.headingFocus,
    this.customAddress,
    this.addressError,
    this.onSaveAddress,
    this.onAddressEdited,
    this.onShowOllamaModels,
  });

  final EngineFamily family;
  final FocusNode? headingFocus;
  final TextEditingController? customAddress;
  final String? addressError;
  final VoidCallback? onSaveAddress;
  final VoidCallback? onAddressEdited;
  final VoidCallback? onShowOllamaModels;

  /// Two sides from here.
  static const twoSides = OllamaFamilyModels.sideBySide;

  @override
  ConsumerState<EngineBigCard> createState() => _EngineBigCardState();
}

class _EngineBigCardState extends ConsumerState<EngineBigCard> {
  @override
  void initState() {
    super.initState();
    if (widget.family == EngineFamily.ds4) _readDs4BinaryAgain();
  }

  @override
  void didUpdateWidget(EngineBigCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.family == EngineFamily.ds4 &&
        oldWidget.family != EngineFamily.ds4) {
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

  @override
  Widget build(BuildContext context) {
    final family = widget.family;
    final engine = shownBackendOf(ref, family);
    final inUse = ref.watch(
      extendedSettingsProvider.select(
        (s) => LocalAiPresets.parse(s.aiBackendPreset) == engine,
      ),
    );
    final state = watchEngineState(ref, engine);
    final elsewhere = engineServicesElsewhere;

    final model = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        EngineStep(
          number: 2,
          title: family == EngineFamily.custom
              ? context.l10n.efStepServer
              : context.l10n.efStepModel,
        ),
        const SizedBox(height: 12),
        EngineModelSection(
          engine: engine,
          customAddress: widget.customAddress,
          addressError: widget.addressError,
          onSaveAddress: widget.onSaveAddress,
          onAddressEdited: widget.onAddressEdited,
          onShowOllamaModels: widget.onShowOllamaModels,
        ),
      ],
    );
    final actions = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (elsewhere) ...[
          MacEngineSection(
            family: family,
            windows: defaultTargetPlatform == TargetPlatform.windows,
          ),
          const SizedBox(height: 14),
        ],
        EngineCardActions(
          engine: engine,
          customAddress: widget.customAddress,
          // In Ollama's list a tap on a model is the «Usa».
          offerUse: family != EngineFamily.ollama,
          service: !elsewhere,
        ),
      ],
    );
    final info = EngineInfo(engine: engine, service: !elsewhere);
    final server = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [actions, const SizedBox(height: 14), info],
    );
    // Two groups of models fill the width: the server goes under them.
    final modelsAcross =
        family == EngineFamily.ollama && ref.watch(qwenOfferedProvider);
    // DS4 without its script has nothing to choose here.
    final chooses =
        family != EngineFamily.ds4 || ref.watch(ds4ControlAvailableProvider);

    return SettingsCard(
      key: ValueKey('engine-big-${family.name}'),
      emphasis: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              EngineMark(
                engine: family == EngineFamily.ollama
                    ? LocalAiBackend.ollama
                    : engine,
                size: 40,
                gap: 12,
                stagger: EngineMark.cardStagger,
              ),
              Expanded(child: _title()),
              const SizedBox(width: 8),
              Expanded(
                child: Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  alignment: WrapAlignment.end,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if (state != EngineState.unprobed)
                      engineStatePill(state, context.l10n),
                    if (inUse) const EngineInUseTag(),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),
          LayoutBuilder(
            builder: (context, constraints) {
              if (!chooses) return server;
              if (constraints.maxWidth < EngineBigCard.twoSides) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [model, const SizedBox(height: 20), server],
                );
              }
              if (modelsAcross) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    model,
                    const SizedBox(height: 20),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(child: actions),
                        const SizedBox(width: 24),
                        Expanded(child: info),
                      ],
                    ),
                  ],
                );
              }
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(flex: 58, child: model),
                  const SizedBox(width: 24),
                  Expanded(flex: 42, child: server),
                ],
              );
            },
          ),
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
        widget.family.label,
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
}
