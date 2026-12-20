// Who reads an attached image (spec 2026-11-20-images-settings, phase 3):
// one rule, in core, that Settings and the chat both read. The chat engine
// when it declares vision (unknown is text only) and the person keeps it;
// else the reader in Ollama; else nobody.
import 'package:brainiac_plus/core/model_catalog/image_route.dart';
import 'package:brainiac_plus/core/services/local_ai_presets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('imageRouteFor', () {
    test('an engine that reads, no reader: the engine', () {
      expect(
        imageRouteFor(
          chatSeesImages: true,
          useChatEngine: true,
          reader: '',
          chatEngine: LocalAiBackend.llamacpp,
        ),
        const ToChatEngine(),
      );
    });

    test('an engine that reads, kept for images: the engine, even with a '
        'reader', () {
      expect(
        imageRouteFor(
          chatSeesImages: true,
          useChatEngine: true,
          reader: 'gemma4:12b',
          chatEngine: LocalAiBackend.llamacpp,
        ),
        const ToChatEngine(),
      );
    });

    test('an engine that reads, switched off for images: the reader, '
        'out of the GPU sooner', () {
      expect(
        imageRouteFor(
          chatSeesImages: true,
          useChatEngine: false,
          reader: 'gemma4:12b',
          chatEngine: LocalAiBackend.ds4,
        ),
        const ToReader('gemma4:12b', keepAliveShort: true),
      );
    });

    test('switched off but no reader: still the engine, which reads', () {
      expect(
        imageRouteFor(
          chatSeesImages: true,
          useChatEngine: false,
          reader: '',
          chatEngine: LocalAiBackend.llamacpp,
        ),
        const ToChatEngine(),
      );
    });

    test('a text-only engine: the reader, whatever the switch says', () {
      for (final useChat in [true, false]) {
        expect(
          imageRouteFor(
            chatSeesImages: false,
            useChatEngine: useChat,
            reader: 'gemma4:12b',
            chatEngine: LocalAiBackend.ds4,
          ),
          const ToReader('gemma4:12b', keepAliveShort: true),
          reason: 'useChatEngine: $useChat',
        );
      }
    });

    test('Ollama answers the chat too: the reader keeps Ollama\'s own '
        'keep-alive', () {
      final route = imageRouteFor(
        chatSeesImages: false,
        useChatEngine: true,
        reader: 'gemma4:12b',
        chatEngine: LocalAiBackend.ollama,
      );
      expect(route, const ToReader('gemma4:12b', keepAliveShort: false));
    });

    test('a text-only engine and no reader: nobody', () {
      for (final useChat in [true, false]) {
        expect(
          imageRouteFor(
            chatSeesImages: false,
            useChatEngine: useChat,
            reader: '',
            chatEngine: LocalAiBackend.ds4,
          ),
          const NoReader(),
        );
      }
    });

    test('blanks around the reader do not count', () {
      expect(
        imageRouteFor(
          chatSeesImages: false,
          useChatEngine: true,
          reader: '  ',
          chatEngine: LocalAiBackend.ds4,
        ),
        const NoReader(),
      );
      expect(
        imageRouteFor(
          chatSeesImages: false,
          useChatEngine: true,
          reader: ' gemma4:12b ',
          chatEngine: LocalAiBackend.custom,
        ),
        const ToReader('gemma4:12b', keepAliveShort: true),
      );
    });
  });

  // Before a reader turn the chat asks Ollama about the reader, instead of
  // asking the main engine (the turn goes to Ollama alone): what
  // `POST /api/show` said of it, and `GET /api/version` when show said
  // nothing, tell an Ollama that is off from a model it no longer has.
  group('readerReadyFrom', () {
    test('a reader that declares vision is ready', () {
      expect(
        readerReadyFrom(
          show: {
            'capabilities': ['completion', 'vision'],
          },
          version: null,
        ),
        ReaderReady.ready,
      );
    });

    test('a reader that declares text only', () {
      expect(
        readerReadyFrom(
          show: {
            'capabilities': ['completion'],
          },
          version: null,
        ),
        ReaderReady.textOnly,
      );
      // An Ollama that lists no capabilities says nothing: text only.
      expect(
        readerReadyFrom(show: const {'details': {}}, version: null),
        ReaderReady.textOnly,
      );
    });

    test('Ollama answers but has no such model', () {
      expect(
        readerReadyFrom(show: null, version: '0.40.15'),
        ReaderReady.missing,
      );
    });

    test('Ollama does not answer', () {
      expect(readerReadyFrom(show: null, version: null), ReaderReady.off);
    });
  });
}
