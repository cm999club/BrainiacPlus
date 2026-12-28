import 'dart:async';

import 'package:flutter/semantics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../core/services/engine_family.dart';
import '../../../../../core/services/local_ai_presets.dart';
import '../../../providers/engine_checks_provider.dart';
import '../../../providers/extended_settings_provider.dart';
import '../../../services/endpoint_validator.dart';
import '../../settings_focus.dart';
import '../../settings_card.dart';
import 'engine_answering_line.dart';
import 'engine_big_card.dart';
import 'engine_deck_wide_layout.dart';
import 'engine_tile.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// The engines of the Motore page, in two steps (spec
/// 2026-12-28-engines-two-steps): who answers now, then which engine, then
/// which model.
///
/// The first card says who answers and holds the engines, always all there
/// and always in the same place ([EngineTile]): Ollama, DwarfStar,
/// Personalizzato. Qwen is a model of Ollama's list, not a fourth engine.
/// The second card is the engine you look at ([EngineBigCard]).
///
/// It opens on the engine in use. The one looked at lives only while the
/// page is open, and a tap on a tile changes nothing but what is shown (the
/// user's choice B, 2026-11-21): a model, or «Usa questo motore», changes
/// who answers. The focus moves to the new card's name and Orca hears «Ora
/// guardi …»: on Linux only explicit announcements reach it.
///
/// The deck owns Personalizzato's address being typed: «Salva» validates
/// and saves it, and rewriting it forgets the error and the check of
/// before.
class EngineDeck extends ConsumerStatefulWidget {
  const EngineDeck({super.key, this.onShowOllamaModels});

  /// Brings «Modelli di Ollama» into view: «Scarica altri modelli» in
  /// Ollama's card.
  final VoidCallback? onShowOllamaModels;

  /// Three in a row from here, in the narrow layout.
  static const _rowOfThree = 520.0;
  static const _gap = 12.0;

  /// A deck of a [big] card and its [small] ones, as ComfyUI's is laid out
  /// (spec 2026-11-23-image-engine-deck, §6); the engines had the same shape
  /// until 2026-12-28. [wide]: the column of small
  /// cards as tall as the big card, its cards sharing the height
  /// ([EngineDeckWideLayout]). Otherwise the big card across, then the
  /// small ones in a row as tall as the tallest, one per row under 520 px.
  static Widget layout({
    required bool wide,
    required Widget big,
    required List<Widget> small,
  }) => wide
      ? EngineDeckWideLayout(big: big, small: small, gap: 16, spacing: _gap)
      : _narrow(big, small);

  static Widget _narrow(Widget big, List<Widget> small) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      big,
      const SizedBox(height: _gap),
      LayoutBuilder(
        builder: (context, constraints) {
          if (constraints.maxWidth < _rowOfThree) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final (i, card) in small.indexed) ...[
                  if (i > 0) const SizedBox(height: _gap),
                  card,
                ],
              ],
            );
          }
          // As tall as the tallest: the three read as a row.
          return IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final (i, card) in small.indexed) ...[
                  if (i > 0) const SizedBox(width: _gap),
                  Expanded(child: card),
                ],
              ],
            ),
          );
        },
      ),
    ],
  );

  @override
  ConsumerState<EngineDeck> createState() => _EngineDeckState();
}

class _EngineDeckState extends ConsumerState<EngineDeck> {
  /// The engine looked at; null is the engine in use.
  EngineFamily? _watched;

  late final _customAddress = TextEditingController(
    text: ref.read(extendedSettingsProvider).ollamaEndpoint ?? '',
  );

  /// Why the address typed was not saved, under the field.
  String? _addressError;

  /// The name of each big card, where the focus goes when it comes up: one
  /// node per engine, since the card going and the card coming are both
  /// there while they swap.
  final _headings = <EngineFamily, FocusNode>{};

  @override
  void dispose() {
    _customAddress.dispose();
    for (final node in _headings.values) {
      node.dispose();
    }
    super.dispose();
  }

  FocusNode _heading(EngineFamily e) => _headings[e] ??= FocusNode(
    debugLabel: 'engine-big-${e.name}.heading',
    skipTraversal: true,
  );

  @override
  Widget build(BuildContext context) {
    // The address saved from elsewhere («Dimentica l'indirizzo», another
    // page): the field shows it, unless it already does.
    ref.listen(extendedSettingsProvider.select((s) => s.ollamaEndpoint), (
      _,
      saved,
    ) {
      final now = saved ?? '';
      if (now != _customAddress.text) _customAddress.text = now;
    });
    final (:inUse, :powerSave) = ref.watch(
      extendedSettingsProvider.select(
        (s) => (
          inUse: EngineFamily.of(LocalAiPresets.parse(s.aiBackendPreset)),
          powerSave: s.powerSaveEnabled,
        ),
      ),
    );
    final watched = _watched ?? inUse;
    final reduced = MediaQuery.disableAnimationsOf(context) || powerSave;

    final big = AnimatedSwitcher(
      duration: reduced ? Duration.zero : const Duration(milliseconds: 180),
      // From the top: a taller card going must not center the one coming.
      layoutBuilder: (current, previous) => Stack(
        alignment: Alignment.topCenter,
        children: [...previous, ?current],
      ),
      child: EngineBigCard(
        key: ValueKey(watched),
        family: watched,
        headingFocus: _heading(watched),
        customAddress: _customAddress,
        addressError: _addressError,
        onSaveAddress: _saveAddress,
        onAddressEdited: _addressEdited,
        onShowOllamaModels: widget.onShowOllamaModels,
      ),
    );
    final tiles = [
      for (final f in engineFamiliesHere(inUse))
        EngineTile(family: f, watched: f == watched, onWatch: () => _watch(f)),
    ];

    // Tab: the engines, then the card's controls, in the order of the code.
    return SettingsTraversalGroup(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SettingsCard(
            key: const ValueKey('engine-step-engine'),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const EngineAnsweringLine(),
                const SizedBox(height: 18),
                EngineStep(number: 1, title: context.l10n.efStepEngine),
                const SizedBox(height: 10),
                _tiles(tiles),
              ],
            ),
          ),
          const SizedBox(height: EngineDeck._gap),
          big,
        ],
      ),
    );
  }

  /// The engines in a row as tall as the tallest, one per row when narrow.
  Widget _tiles(List<Widget> tiles) => LayoutBuilder(
    builder: (context, constraints) {
      if (constraints.maxWidth <
          MediaQuery.textScalerOf(context).scale(200) * tiles.length) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final (i, tile) in tiles.indexed) ...[
              if (i > 0) const SizedBox(height: 8),
              tile,
            ],
          ],
        );
      }
      return IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final (i, tile) in tiles.indexed) ...[
              if (i > 0) const SizedBox(width: EngineDeck._gap),
              Expanded(child: tile),
            ],
          ],
        ),
      );
    },
  );

  /// Brings [e] up big; the engine in use stays. The focus goes to its
  /// name once it is built, and Orca hears which engine it is two frames
  /// later, after the focus: a focus that moves interrupts what Orca says.
  void _watch(EngineFamily e) {
    setState(() => _watched = e);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _heading(e).requestFocus();
      _announceAfter(2, context.l10n.edNowWatching(e.label));
    });
  }

  /// Says [text] to the screen reader at the end of the frame [frames] from
  /// now; nothing if the deck is gone by then. Each wait asks for its frame:
  /// without, the announcement would wait for the next gesture.
  void _announceAfter(int frames, String text) {
    final binding = WidgetsBinding.instance;
    binding.addPostFrameCallback((_) {
      if (!mounted) return;
      if (frames > 1) {
        _announceAfter(frames - 1, text);
        return;
      }
      final view = View.maybeOf(context);
      if (view == null) return;
      unawaited(
        SemanticsService.sendAnnouncement(view, text, TextDirection.ltr),
      );
    });
    binding.ensureVisualUpdate();
  }

  /// «Salva» of Personalizzato's address: validated, normalized in the
  /// field, and saved alone (the model is chosen apart). An empty field
  /// forgets the address.
  void _saveAddress() {
    final validation = EndpointValidator().validate(
      _customAddress.text,
      context.l10n,
    );
    if (!validation.isValid) {
      setState(
        () => _addressError = context.l10n.edBadAddress('${validation.error}'),
      );
      return;
    }
    final normalized = validation.normalized;
    if (normalized != null) _customAddress.text = normalized;
    final settings = ref.read(extendedSettingsProvider);
    ref
        .read(extendedSettingsProvider.notifier)
        .setSettings(
          normalized == null
              ? settings.copyWith(clearCustomEndpoint: true)
              : settings.copyWith(ollamaEndpoint: normalized),
        );
    setState(() => _addressError = null);
    ref.read(engineChecksProvider.notifier).forget(LocalAiBackend.custom);
  }

  /// Rewritten, the address's error and its check no longer hold.
  void _addressEdited() {
    if (_addressError != null) setState(() => _addressError = null);
    ref.read(engineChecksProvider.notifier).forget(LocalAiBackend.custom);
  }
}
