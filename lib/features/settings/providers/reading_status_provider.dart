import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../services/reading_status.dart';
import 'engines_live_provider.dart';
import 'extended_settings_provider.dart';
import 'ollama_inventory_provider.dart';

/// Who reads attached images now: the reader card's status line and the
/// «Immagini» row of «Instradamento» read this one rule
/// ([readingStatusOf]), the chat's own (`imageRouteFor`).
///
/// The chat engine reads them when it declares vision
/// ([chatEngineVisionProvider]; while it is being asked, and when it says
/// nothing, text only) and the person keeps it for images. Otherwise the
/// saved reader against Ollama's inventory (`/api/tags` with `/api/show`:
/// whether each model declares vision). Until Ollama's first answer the
/// saved reader is taken at its word: «non c'è più» or «spento» would flash
/// for a second and go. After it, no inventory means Ollama is off.
/// autoDispose, like the inventory: read only while a page shows it.
final readingStatusProvider = Provider.autoDispose<ReadingStatus>((ref) {
  final settings = ref.watch(extendedSettingsProvider);
  final reader = settings.ollamaVisionModel.trim();
  final chatSees =
      ref.watch(chatEngineVisionProvider).valueOrNull?.readsImages ?? false;
  final inventory = ref.watch(ollamaInventoryProvider);
  final List<({String name, bool seesImages})>? installed;
  if (!inventory.hasValue && !inventory.hasError) {
    installed = [(name: reader, seesImages: true)];
  } else {
    final models = inventory.valueOrNull;
    installed = models == null
        ? null
        : [for (final m in models) (name: m.name, seesImages: m.seesImages)];
  }
  final t = ref.watch(appL10nProvider);
  return readingStatusOf(
    reader: reader,
    installed: installed,
    l10n: t,
    chatModel: chatModelLabel(settings, t),
    chatSeesImages: chatSees,
    useChatEngine: settings.visionUseChatEngine,
  );
});
