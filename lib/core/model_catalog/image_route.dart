/// Who reads an image attached to a chat message (spec
/// 2026-11-20-images-settings, phase 3): one rule, in core, so the Settings
/// status line, the «Immagini» row of «Instradamento» and the chat itself
/// never disagree.
///
/// The chat engine reads it when it declares that its model reads images
/// (Ollama's capabilities, llama.cpp's `/props`, a `/v1/models` entry) and
/// the person keeps it for images; an engine that says nothing reads text
/// only. Otherwise the reader set in Ollama; otherwise nobody, and the
/// model is told the image is there only as a path.
///
/// Pure Dart.
library;

import '../services/engine_vision.dart';
import '../services/local_ai_presets.dart';

/// Where the images of a message go.
sealed class ImageRoute {
  const ImageRoute();
}

/// To the chat engine itself, the primary only: a failover never hands an
/// image to a reserve that did not declare vision.
final class ToChatEngine extends ImageRoute {
  const ToChatEngine();

  @override
  bool operator ==(Object other) => other is ToChatEngine;

  @override
  int get hashCode => (ToChatEngine).hashCode;

  @override
  String toString() => 'ToChatEngine()';
}

/// To [model], the reader in Ollama. [keepAliveShort]: another engine
/// answers the chat, so the reader should leave the GPU soon after its
/// turn (`ParamLimits.readerKeepAlive`).
final class ToReader extends ImageRoute {
  const ToReader(this.model, {required this.keepAliveShort});

  final String model;
  final bool keepAliveShort;

  @override
  bool operator ==(Object other) =>
      other is ToReader &&
      other.model == model &&
      other.keepAliveShort == keepAliveShort;

  @override
  int get hashCode => Object.hash(model, keepAliveShort);

  @override
  String toString() => 'ToReader($model, keepAliveShort: $keepAliveShort)';
}

/// Nobody reads them: no image bytes leave.
final class NoReader extends ImageRoute {
  const NoReader();

  @override
  bool operator ==(Object other) => other is NoReader;

  @override
  int get hashCode => (NoReader).hashCode;

  @override
  String toString() => 'NoReader()';
}

/// The route of a message's images. [chatSeesImages]: the chat engine
/// declared that its model reads images (unknown counts as no).
/// [useChatEngine]: the person keeps the chat engine for images when it
/// reads them (Settings, «Leggi con il modello di chat»). [reader]: the
/// reader saved for Ollama, '' for none. [chatEngine]: the engine of the
/// chat, which decides whether the reader leaves the GPU sooner.
ImageRoute imageRouteFor({
  required bool chatSeesImages,
  required bool useChatEngine,
  required String reader,
  required LocalAiBackend chatEngine,
}) {
  final name = reader.trim();
  if (chatSeesImages && (useChatEngine || name.isEmpty)) {
    return const ToChatEngine();
  }
  if (name.isNotEmpty) {
    return ToReader(name, keepAliveShort: chatEngine != LocalAiBackend.ollama);
  }
  return const NoReader();
}

/// Whether the reader can take a [ToReader] turn, which goes to Ollama
/// alone: the chat asks this instead of whether the main engine answers.
enum ReaderReady {
  /// In Ollama, and it declares that it reads images.
  ready,

  /// Ollama does not answer.
  off,

  /// Ollama answers, and does not have the model.
  missing,

  /// In Ollama, and it declares text only (or says nothing: text only).
  textOnly,
}

/// The reader's state from what Ollama said: [show] is its `POST
/// /api/show` (null when Ollama did not answer it, or had no such model),
/// [version] its `GET /api/version` (null when it did not answer), asked
/// only when [show] said nothing.
ReaderReady readerReadyFrom({required Object? show, required String? version}) {
  if (show == null) {
    return version == null ? ReaderReady.off : ReaderReady.missing;
  }
  return EngineVision.fromOllamaShow(show).readsImages
      ? ReaderReady.ready
      : ReaderReady.textOnly;
}
