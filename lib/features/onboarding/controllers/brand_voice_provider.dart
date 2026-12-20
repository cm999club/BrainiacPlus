import 'dart:io';

import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/services/brand_voice_player.dart';
import '../../ai_assistant/widgets/chat/ai_chat_panel.dart'
    show voiceOutputServiceProvider;

/// Bram's recorded phrases. Silent under `flutter test`: a widget test that
/// opens the wizard must not talk through the developer's speakers.
final brandVoicePlayerProvider = Provider<BrandVoicePlayer>((ref) {
  final underTest = Platform.environment['FLUTTER_TEST'] == 'true';
  final player = BrandVoicePlayer(
    load: (path) async => (await rootBundle.load(path)).buffer.asUint8List(),
    coreSpeaking: () => ref.read(voiceOutputServiceProvider).isSpeaking,
    players: underTest ? const [] : null,
  );
  ref.onDispose(player.stop);
  return player;
});
