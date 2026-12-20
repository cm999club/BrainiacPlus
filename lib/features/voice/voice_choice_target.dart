/// A question on screen that the voice key may answer by **choosing** an
/// option, never by sending (O2, spec 2026-11-12 «Il giro O2»): the Scheda
/// of an office agent that stopped to ask sets it while it shows one
/// single question and is on top, and clears it when it goes or the
/// question changes. Resuming stays a click (or Ctrl+Invio).
///
/// *Scelta di Claude su delega (2026-11-13):* only Ctrl+M reaches it (the
/// router), never the ambient ear: that one stays conversation.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../ai_assistant/models/interaction.dart';

class VoiceChoiceTarget {
  /// The question on screen.
  final InteractionRequest request;

  /// Puts the spoken choice in the draft of [request]: nothing more.
  final void Function(InteractionAnswer answer) fill;

  const VoiceChoiceTarget({required this.request, required this.fill});
}

/// The question the voice may choose for now; null: none on screen.
final voiceChoiceTargetProvider = StateProvider<VoiceChoiceTarget?>(
  (_) => null,
);
