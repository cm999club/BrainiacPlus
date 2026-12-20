import 'package:brainiac_plus/core/l10n/l10n.dart';
import '../../../core/model_catalog/image_route.dart';
import '../../../core/services/ds4_model.dart';
import '../../../core/services/engine_vision.dart';
import '../../../core/services/local_ai_presets.dart';
import '../../../core/services/qwen_model.dart';
import '../models/extended_settings.dart';
import 'model_catalog.dart';

/// Who reads an attached image now: the chat engine, the reader in Ollama,
/// or nobody ([imageRouteFor], the rule the chat follows).
enum ReadingKind {
  /// No reader: the model gets the image's path only.
  none,

  /// The chat engine declares that its model reads images, and reads them:
  /// no second model in the GPU.
  chatEngine,

  /// The reader in Ollama, installed and declaring vision.
  reader,

  /// The saved reader is no longer in Ollama.
  readerMissing,

  /// The saved reader is in Ollama, but declares text only.
  readerTextOnly,

  /// The saved reader is set, and Ollama does not answer.
  readerOllamaOff,
}

/// Who reads attached images, in the words of the reader card's status
/// line and of the «Immagini» row of «Instradamento → Chi risponde»: one
/// rule, so the two never disagree (spec 2026-11-20-images-settings,
/// «Leggere le immagini»).
class ReadingStatus {
  const ReadingStatus({
    required this.kind,
    this.reader,
    required this.sentence,
    required this.amber,
    required this.routeValue,
    this.routeWarning,
    this.routeModel,
  });

  final ReadingKind kind;

  /// The saved reader; null when none is set.
  final String? reader;

  /// The card's status line.
  final String sentence;

  /// Something to fix or to know before counting on it.
  final bool amber;

  /// The value of the «Immagini» row.
  final String routeValue;

  /// The warning under that row, when there is one.
  final String? routeWarning;

  /// The model the row names, for its logo.
  final String? routeModel;
}

/// The status for [reader] (the saved name, '' for none) against what
/// Ollama has installed ([installed]: name and whether it declares vision;
/// null when Ollama does not answer), with [chatModel] the model the chat
/// answers with otherwise ([chatModelLabel]). [chatSeesImages]: the chat
/// engine declared that its model reads images; [useChatEngine]: the person
/// keeps it for images (`visionUseChatEngine`). Who reads comes from
/// [imageRouteFor], as in the chat.
ReadingStatus readingStatusOf({
  required String reader,
  required List<({String name, bool seesImages})>? installed,
  required String chatModel,
  required bool chatSeesImages,
  bool useChatEngine = true,
  AppLocalizations? l10n,
}) {
  final t = l10n ?? italianL10n;
  final name = reader.trim();
  final route = imageRouteFor(
    chatSeesImages: chatSeesImages,
    useChatEngine: useChatEngine,
    reader: name,
    // How long the reader stays in Ollama is the chat's business, not the
    // status line's.
    chatEngine: LocalAiBackend.custom,
  );
  switch (route) {
    case ToChatEngine():
      // A chat model with no name is already «il modello di chat».
      final who = chatModel == unnamedChatModel || chatModel == t.rsUnnamed
          ? chatModel
          : t.rsWho(chatModel);
      return ReadingStatus(
        kind: ReadingKind.chatEngine,
        reader: name.isEmpty ? null : name,
        sentence: t.rsChatReads(who),
        amber: false,
        routeValue: who,
        routeModel: chatModel,
      );
    case NoReader():
      return ReadingStatus(
        kind: ReadingKind.none,
        sentence: t.rsNoneSentence,
        amber: true,
        routeValue: t.rsNoneRoute,
      );
    case ToReader():
      break;
  }
  final routeValue = '${LocalAiPresets.label(LocalAiBackend.ollama)} · $name';
  if (installed == null) {
    return ReadingStatus(
      kind: ReadingKind.readerOllamaOff,
      reader: name,
      sentence: t.rsOllamaOffSentence(name),
      amber: true,
      routeValue: routeValue,
      routeWarning: t.ooOff,
      routeModel: name,
    );
  }
  ({String name, bool seesImages})? found;
  for (final m in installed) {
    // Ollama's own rule: «llava» is the «llava:latest» it lists.
    if (ModelCatalog.isInstalled(name, {m.name})) {
      found = m;
      break;
    }
  }
  if (found == null) {
    return ReadingStatus(
      kind: ReadingKind.readerMissing,
      reader: name,
      sentence: t.rsMissingSentence(name),
      amber: true,
      routeValue: routeValue,
      routeWarning: t.rsMissingRoute,
      routeModel: name,
    );
  }
  if (!found.seesImages) {
    return ReadingStatus(
      kind: ReadingKind.readerTextOnly,
      reader: name,
      sentence: t.rsTextOnlySentence(name),
      amber: true,
      routeValue: routeValue,
      routeWarning: t.rsTextOnly,
      routeModel: name,
    );
  }
  return ReadingStatus(
    kind: ReadingKind.reader,
    reader: name,
    sentence: chatModel == name
        ? t.rsReaderSentence(name)
        : t.rsReaderOther(name, chatModel),
    amber: false,
    routeValue: routeValue,
    routeModel: name,
  );
}

/// What [chatModelLabel] says when no model is chosen.
const unnamedChatModel = 'il modello di chat';

/// The model the chat answers with, as a person reads it: «DeepSeek V4
/// Flash», «Qwen3.8 27B», the Ollama or Personalizzato model chosen, or
/// [unnamedChatModel] when none is.
String chatModelLabel(ExtendedAppSettings s, [AppLocalizations? l10n]) {
  final unnamed = (l10n ?? italianL10n).rsUnnamed;
  switch (LocalAiPresets.parse(s.aiBackendPreset)) {
    case LocalAiBackend.ds4:
      return Ds4Model.fromServerId(s.ds4ModelId)?.label ?? 'DeepSeek V4 Flash';
    case LocalAiBackend.llamacpp:
      return QwenModel.parse(s.qwenModel).modelName.replaceAll('-', ' ');
    case LocalAiBackend.ollama:
      return _chosenOrUnnamed(s.ollamaModelName, unnamed);
    case LocalAiBackend.custom:
      // Its own field since 2026-11-21: before, Ollama's.
      return _chosenOrUnnamed(s.customModelName, unnamed);
  }
}

String _chosenOrUnnamed(String? model, String unnamed) {
  final name = model?.trim() ?? '';
  return name.isEmpty ? unnamed : name;
}

/// Who says whether the chat engine reads images, in a sentence: «DS4»,
/// «llama.cpp», «Ollama», «il server» (Personalizzato).
String declaredBy(LocalAiBackend engine, [AppLocalizations? l10n]) =>
    switch (engine) {
      LocalAiBackend.ds4 => 'DS4',
      LocalAiBackend.llamacpp => 'llama.cpp',
      LocalAiBackend.ollama => 'Ollama',
      LocalAiBackend.custom => (l10n ?? italianL10n).rsServer,
    };

/// What the chat engine says of itself about images, from its own signal
/// (spec 2026-11-20-images-settings, «Leggere le immagini»): the line under
/// the status, and its chip («Legge immagini», «Solo testo»; none while the
/// engine is off). Unknown counts as text only, and is said as such; an
/// engine that is off is not guessed at. [reads] is true only when it
/// declared it reads.
({String text, String? chip, bool reads}) capabilityLine(
  EngineVision vision, {
  required LocalAiBackend engine,
  required String model,
  required bool engineUp,
  AppLocalizations? l10n,
}) {
  final t = l10n ?? italianL10n;
  final who = declaredBy(engine, t);
  switch (vision.declared) {
    case true:
      return (text: t.rsReads(model, who), chip: t.rsReadsChip, reads: true);
    case false:
      return (
        text: engine == LocalAiBackend.llamacpp
            ? t.rsNoProjector(model)
            : t.rsTextDeclared(model, who),
        chip: t.rsTextChip,
        reads: false,
      );
    case null:
      return engineUp
          ? (text: t.rsUnknown(model), chip: t.rsTextChip, reads: false)
          : (text: t.rsEngineOff(model), chip: null, reads: false);
  }
}
