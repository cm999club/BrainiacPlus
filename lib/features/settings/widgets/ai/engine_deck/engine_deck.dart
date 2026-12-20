import 'dart:async';

import 'package:flutter/semantics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../core/services/local_ai_presets.dart';
import '../../../providers/engine_checks_provider.dart';
import '../../../providers/extended_settings_provider.dart';
import '../../../services/endpoint_validator.dart';
import '../../settings_focus.dart';
import '../../settings_group_header.dart';
import '../../settings_text.dart';
import 'engine_big_card.dart';
import 'engine_deck_wide_layout.dart';
import 'engine_small_card.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// The engines of the Motore page (spec 2026-11-21-engine-deck, §2 and
/// §10): a big card for the engine you look at, with who it is, its model
/// and its actions, and the three others small beside it.
///
/// It opens on the engine in use. The engine looked at lives only while
/// the page is open (nothing saved, no surprise at the next opening), and a
/// tap on a small card brings it up big without changing the engine in use
/// (the user's choice B): only «Usa questo motore» does that. The focus
/// moves to the new card's name and Orca hears «Ora guardi …»: on Linux
/// only explicit announcements reach it.
///
/// [wide] (a desktop tab of 1200 px or more): the big card about two thirds
/// wide, the three small ones in a column beside it, as tall as the big
/// card ([EngineDeckWideLayout]). Otherwise the big card across, then the
/// three in a row, one per row under 520 px.
///
/// The deck owns Personalizzato's address being typed: «Salva» validates
/// and saves it, and rewriting it forgets the error and the check of
/// before.
class EngineDeck extends ConsumerStatefulWidget {
  const EngineDeck({super.key, required this.wide, this.onShowOllamaModels});

  final bool wide;

  /// Brings «Modelli di Ollama» into view: «Tutti i modelli» in Ollama's
  /// card.
  final VoidCallback? onShowOllamaModels;

  /// Three in a row from here, in the narrow layout.
  static const _rowOfThree = 520.0;
  static const _gap = 12.0;

  /// A deck of a [big] card and its [small] ones, as this deck lays out
  /// its engines; the image engine's deck lays out ComfyUI's the same way
  /// (spec 2026-11-23-image-engine-deck, §6). [wide]: the column of small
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
  LocalAiBackend? _watched;

  late final _customAddress = TextEditingController(
    text: ref.read(extendedSettingsProvider).ollamaEndpoint ?? '',
  );

  /// Why the address typed was not saved, under the field.
  String? _addressError;

  /// The name of each big card, where the focus goes when it comes up: one
  /// node per engine, since the card going and the card coming are both
  /// there while they swap.
  final _headings = <LocalAiBackend, FocusNode>{};

  @override
  void dispose() {
    _customAddress.dispose();
    for (final node in _headings.values) {
      node.dispose();
    }
    super.dispose();
  }

  FocusNode _heading(LocalAiBackend e) => _headings[e] ??= FocusNode(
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
          inUse: LocalAiPresets.parse(s.aiBackendPreset),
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
        engine: watched,
        headingFocus: _heading(watched),
        customAddress: _customAddress,
        addressError: _addressError,
        onSaveAddress: _saveAddress,
        onAddressEdited: _addressEdited,
        onShowOllamaModels: widget.onShowOllamaModels,
      ),
    );
    final small = [
      for (final e in LocalAiBackend.values)
        if (e != watched)
          // Keyed by engine: a card's state (the last word of its GPU note)
          // stays with its engine when the deck moves the cards around.
          EngineSmallCard(
            key: ValueKey(e),
            engine: e,
            onWatch: () => _watch(e),
          ),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // «Quattro server su questa macchina» si leggeva falso accanto a
        // Claude, ChatGPT e Google: Personalizzato è l'indirizzo che scrivi.
        Text(
          context.l10n.edIntro,
          // On the page, like the line under the group's label: white in
          // the light theme, where white 60 % read at 2,6:1.
          style: SettingsText.helper.copyWith(
            color: SettingsGroupHeader.descriptionColorOf(context),
          ),
        ),
        const SizedBox(height: 12),
        // Tab: the big card's controls, then the small cards, in the order
        // of the code.
        SettingsTraversalGroup(
          child: EngineDeck.layout(wide: widget.wide, big: big, small: small),
        ),
      ],
    );
  }

  /// Brings [e] up big; the engine in use stays. The focus goes to its
  /// name once it is built, and Orca hears which engine it is two frames
  /// later, after the focus: a focus that moves interrupts what Orca says.
  void _watch(LocalAiBackend e) {
    setState(() => _watched = e);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _heading(e).requestFocus();
      _announceAfter(2, context.l10n.edNowWatching(LocalAiPresets.label(e)));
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
