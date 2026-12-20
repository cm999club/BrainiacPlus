// Who reads an attached image, in one rule (spec 2026-11-20-images-settings,
// «Leggere le immagini»): the status line of the reader card and the
// «Immagini» row of «Instradamento → Chi risponde» say the same thing, in
// the same words.
import 'package:brainiac_plus/core/services/engine_vision.dart';
import 'package:brainiac_plus/core/services/local_ai_presets.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/services/reading_status.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('readingStatusOf', () {
    test('no reader: nobody, and the image travels as a path', () {
      final s = readingStatusOf(
        reader: '',
        installed: const [],
        chatModel: 'DeepSeek V4 Flash',
        chatSeesImages: false,
      );
      expect(s.kind, ReadingKind.none);
      expect(
        s.sentence,
        "Adesso nessuno: un'immagine allegata arriva al modello solo come "
        'percorso.',
      );
      expect(s.amber, isTrue);
      expect(s.routeValue, 'Nessuno: le immagini arrivano solo come percorso');
      expect(s.routeWarning, isNull);
      expect(s.routeModel, isNull);
      expect(s.reader, isNull);
    });

    test('a reader Ollama has, that reads: it answers, not the chat model', () {
      final s = readingStatusOf(
        reader: 'gemma4:12b',
        installed: const [(name: 'gemma4:12b', seesImages: true)],
        chatModel: 'DeepSeek V4 Flash',
        chatSeesImages: false,
      );
      expect(s.kind, ReadingKind.reader);
      expect(s.reader, 'gemma4:12b');
      expect(
        s.sentence,
        "Le legge gemma4:12b in Ollama. Con un'immagine allegata risponde "
        'lui, non DeepSeek V4 Flash.',
      );
      expect(s.amber, isFalse);
      expect(s.routeValue, 'Ollama · gemma4:12b');
      expect(s.routeModel, 'gemma4:12b');
      expect(s.routeWarning, isNull);
    });

    test('the reader is the chat model itself: no «non …»', () {
      final s = readingStatusOf(
        reader: 'gemma4:12b',
        installed: const [(name: 'gemma4:12b', seesImages: true)],
        chatModel: 'gemma4:12b',
        chatSeesImages: false,
      );
      expect(s.sentence, 'Le legge gemma4:12b in Ollama.');
    });

    test('a saved reader gone from Ollama', () {
      final s = readingStatusOf(
        reader: 'gemma4:12b',
        installed: const [],
        chatModel: 'DeepSeek V4 Flash',
        chatSeesImages: false,
      );
      expect(s.kind, ReadingKind.readerMissing);
      expect(s.sentence, "gemma4:12b non c'è più in Ollama.");
      expect(s.amber, isTrue);
      expect(s.routeValue, 'Ollama · gemma4:12b');
      expect(s.routeModel, 'gemma4:12b');
      expect(s.routeWarning, 'Ollama non ha questo modello');
    });

    test('a saved reader that reads only text', () {
      final s = readingStatusOf(
        reader: 'qwen3:32b',
        installed: const [(name: 'qwen3:32b', seesImages: false)],
        chatModel: 'DeepSeek V4 Flash',
        chatSeesImages: false,
      );
      expect(s.kind, ReadingKind.readerTextOnly);
      expect(
        s.sentence,
        'qwen3:32b legge solo testo: le immagini non gli '
        'arrivano.',
      );
      expect(s.amber, isTrue);
      expect(s.routeWarning, 'Legge solo testo');
    });

    test('Ollama off: who would read, and that it cannot now', () {
      final s = readingStatusOf(
        reader: 'gemma4:12b',
        installed: null,
        chatModel: 'DeepSeek V4 Flash',
        chatSeesImages: false,
      );
      expect(s.kind, ReadingKind.readerOllamaOff);
      expect(s.sentence, 'Le legge gemma4:12b in Ollama, che adesso è spento.');
      expect(s.amber, isTrue);
      expect(s.routeWarning, 'Ollama è spento');
    });

    test('a name with «:latest» is the model Ollama lists without it', () {
      final s = readingStatusOf(
        reader: 'gemma4:12b:latest',
        installed: const [(name: 'gemma4:12b', seesImages: true)],
        chatModel: 'DeepSeek V4 Flash',
        chatSeesImages: false,
      );
      expect(s.kind, ReadingKind.reader);
      final bare = readingStatusOf(
        reader: 'llava',
        installed: const [(name: 'llava:latest', seesImages: true)],
        chatModel: 'DeepSeek V4 Flash',
        chatSeesImages: false,
      );
      expect(bare.kind, ReadingKind.reader);
    });

    test('blanks around the saved name do not count', () {
      final s = readingStatusOf(
        reader: '  ',
        installed: const [],
        chatModel: 'DeepSeek V4 Flash',
        chatSeesImages: false,
      );
      expect(s.kind, ReadingKind.none);
    });

    // Phase 3: an engine that declares it reads images reads them itself,
    // the rule the chat follows (core/model_catalog/image_route.dart).
    test('a chat engine that reads: it reads, no second model', () {
      for (final reader in ['', 'gemma4:12b']) {
        final s = readingStatusOf(
          reader: reader,
          installed: const [(name: 'gemma4:12b', seesImages: true)],
          chatModel: 'Qwen3.8 27B',
          chatSeesImages: true,
        );
        expect(s.kind, ReadingKind.chatEngine, reason: reader);
        expect(
          s.sentence,
          'Le legge Qwen3.8 27B, il modello di chat: nessun secondo modello '
          'nella GPU.',
        );
        expect(s.amber, isFalse);
        expect(s.routeValue, 'Qwen3.8 27B, il modello di chat');
        expect(s.routeModel, 'Qwen3.8 27B');
        expect(s.routeWarning, isNull);
      }
    });

    test('a chat model with no name is not named twice', () {
      // Personalizzato with no model chosen, whose only /v1/models entry
      // declares images: chatModelLabel falls back to «il modello di chat».
      final s = readingStatusOf(
        reader: '',
        installed: const [],
        chatModel: chatModelLabel(
          const ExtendedAppSettings(aiBackendPreset: 'custom'),
        ),
        chatSeesImages: true,
      );
      expect(
        s.sentence,
        'Le legge il modello di chat: nessun secondo modello nella GPU.',
      );
      expect(s.routeValue, 'il modello di chat');
    });

    test('a chat engine that reads, kept off images: the reader reads', () {
      final s = readingStatusOf(
        reader: 'gemma4:12b',
        installed: const [(name: 'gemma4:12b', seesImages: true)],
        chatModel: 'Qwen3.8 27B',
        chatSeesImages: true,
        useChatEngine: false,
      );
      expect(s.kind, ReadingKind.reader);
      expect(s.routeValue, 'Ollama · gemma4:12b');
      // Off with no reader: still the engine, which reads.
      expect(
        readingStatusOf(
          reader: '',
          installed: const [],
          chatModel: 'Qwen3.8 27B',
          chatSeesImages: true,
          useChatEngine: false,
        ).kind,
        ReadingKind.chatEngine,
      );
    });

    test('Ollama off does not matter when the chat engine reads', () {
      final s = readingStatusOf(
        reader: 'gemma4:12b',
        installed: null,
        chatModel: 'Qwen3.8 27B',
        chatSeesImages: true,
      );
      expect(s.kind, ReadingKind.chatEngine);
    });
  });

  group('chatModelLabel', () {
    test('DS4 names its model', () {
      expect(
        chatModelLabel(const ExtendedAppSettings(aiBackendPreset: 'ds4')),
        'DeepSeek V4 Flash',
      );
    });

    test('Qwen names its GGUF as a person reads it', () {
      expect(
        chatModelLabel(
          const ExtendedAppSettings(
            aiBackendPreset: 'llamacpp',
            qwenModel: 'normale',
          ),
        ),
        'Qwen3.8 27B',
      );
    });

    test('Ollama and Personalizzato name the model chosen', () {
      expect(
        chatModelLabel(
          const ExtendedAppSettings(
            aiBackendPreset: 'ollama',
            ollamaModelName: 'qwen3:32b',
          ),
        ),
        'qwen3:32b',
      );
      expect(
        chatModelLabel(
          const ExtendedAppSettings(
            aiBackendPreset: 'custom',
            customModelName: 'gpt-oss:20b',
          ),
        ),
        'gpt-oss:20b',
      );
    });

    test('chatModelLabel: Personalizzato names its own model', () {
      expect(
        chatModelLabel(
          const ExtendedAppSettings(
            aiBackendPreset: 'custom',
            ollamaModelName: 'qwen3:32b',
            customModelName: 'gpt-oss:20b',
          ),
        ),
        'gpt-oss:20b',
      );
    });

    test('no model chosen: «il modello di chat»', () {
      expect(
        chatModelLabel(const ExtendedAppSettings(aiBackendPreset: 'ollama')),
        'il modello di chat',
      );
      expect(
        chatModelLabel(
          const ExtendedAppSettings(
            aiBackendPreset: 'ollama',
            ollamaModelName: '  ',
          ),
        ),
        'il modello di chat',
      );
    });
  });

  // What the chat engine says of itself, from its own signal (Ollama's
  // capabilities, llama.cpp's /props, a /v1/models entry): unknown counts
  // as text only, and an engine that is off is not guessed at.
  group('capabilityLine', () {
    const yes = EngineVision(true, VisionEvidence.inputModalities);
    const no = EngineVision(false, VisionEvidence.inputModalities);

    test('declared: who said it', () {
      final line = capabilityLine(
        yes,
        engine: LocalAiBackend.ollama,
        model: 'gemma4:12b',
        engineUp: true,
      );
      expect(line.text, 'gemma4:12b: legge le immagini (lo dichiara Ollama)');
      expect(line.chip, 'Legge immagini');
      expect(line.reads, isTrue);
      final ds4 = capabilityLine(
        no,
        engine: LocalAiBackend.ds4,
        model: 'DeepSeek V4 Flash',
        engineUp: true,
      );
      expect(ds4.text, 'DeepSeek V4 Flash: solo testo (lo dichiara DS4)');
      expect(ds4.chip, 'Solo testo');
      expect(ds4.reads, isFalse);
      expect(
        capabilityLine(
          no,
          engine: LocalAiBackend.custom,
          model: 'gpt-oss:20b',
          engineUp: true,
        ).text,
        'gpt-oss:20b: solo testo (lo dichiara il server)',
      );
    });

    test('llama.cpp without a projector says why it reads only text', () {
      final line = capabilityLine(
        const EngineVision(false, VisionEvidence.llamaProps),
        engine: LocalAiBackend.llamacpp,
        model: 'Qwen3.8 27B',
        engineUp: true,
      );
      expect(
        line.text,
        'Qwen3.8 27B: solo testo, llama.cpp non ha caricato un proiettore '
        'delle immagini',
      );
      expect(line.chip, 'Solo testo');
    });

    test('unknown and up: text only, and why', () {
      final line = capabilityLine(
        EngineVision.unknown,
        engine: LocalAiBackend.ds4,
        model: 'DeepSeek V4 Flash',
        engineUp: true,
      );
      expect(
        line.text,
        'DeepSeek V4 Flash: non dice se legge le immagini, quindi solo testo',
      );
      expect(line.chip, 'Solo testo');
    });

    test('down: no guess, no chip', () {
      final line = capabilityLine(
        EngineVision.unknown,
        engine: LocalAiBackend.ds4,
        model: 'DeepSeek V4 Flash',
        engineUp: false,
      );
      expect(
        line.text,
        'DeepSeek V4 Flash: spento, non so se legge le immagini',
      );
      expect(line.chip, isNull);
    });

    test('who declares it', () {
      expect(declaredBy(LocalAiBackend.ds4), 'DS4');
      expect(declaredBy(LocalAiBackend.llamacpp), 'llama.cpp');
      expect(declaredBy(LocalAiBackend.ollama), 'Ollama');
      expect(declaredBy(LocalAiBackend.custom), 'il server');
    });
  });
}
