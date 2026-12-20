// Attached images go to whoever really sees them (spec
// 2026-11-20-images-settings, phase 3): the chat engine when it declares
// vision, else the reader in Ollama, else nobody — and then the model is
// told, never handed bytes it cannot read. Agent mode, the background
// queue and the phone still send no image.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/model_catalog/image_route.dart';
import 'package:brainiac_plus/core/model_params/model_params.dart';
import 'package:brainiac_plus/core/model_params/model_profile.dart';
import 'package:brainiac_plus/core/services/local_ai_presets.dart';
import 'package:brainiac_plus/core/services/ollama_service.dart';
import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/ai_chat_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_mode.dart';
import 'package:brainiac_plus/features/ai_assistant/models/ai_message.dart';
import 'package:brainiac_plus/features/ai_assistant/models/chat_composition.dart';
import 'package:brainiac_plus/features/ai_assistant/models/unread_image.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_registry.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_response_parser.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_tool_executor.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agentic_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/services/ai_guardrails_service.dart';
import 'package:brainiac_plus/features/ai_assistant/services/ai_orchestrator_service.dart';
import 'package:brainiac_plus/features/ai_assistant/services/chat_history_store.dart';
import 'package:brainiac_plus/features/settings/providers/model_params_provider.dart';
import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter_test/flutter_test.dart';

/// A 1×1 PNG: small enough to travel as it is, no decoding.
final _onePixelPng = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8'
  'AAAAASUVORK5CYII=',
);

const _ds4 = 'http://127.0.0.1:8000';
const _ollama = 'http://127.0.0.1:11434';
const _qwen = 'http://127.0.0.1:8081';

/// One call to the model, as the chat made it.
class _Call {
  _Call(this.messages, this.params, this.modelOverride, this.baseUrlOverride);

  final List<ChatMessage> messages;
  final ModelParams params;
  final String? modelOverride;
  final String? baseUrlOverride;

  ChatMessage get lastUser => messages.lastWhere((m) => m.role == 'user');
}

/// The chat engine at an address, with a model: every stream answers «ok»
/// at once, and each call is kept with what it carried. [up]: what the
/// pre-send check of the main engine answers. [fails]: every stream fails
/// before its first chunk, and the non-streaming call after it too.
class _Engine extends OllamaService {
  _Engine(String baseUrl, String model, {this.up = true, this.fails = false})
    : super(baseUrl: baseUrl, model: model);

  bool up;
  bool fails;
  var availabilityChecks = 0;
  final streams = <_Call>[];
  final chats = <_Call>[];

  @override
  Future<bool> isAvailable() async => up;

  @override
  Future<bool> isAnyBackendAvailable() async {
    availabilityChecks++;
    return up;
  }

  @override
  Stream<String> chatStream(
    List<ChatMessage> messages, {
    ModelParams params = ModelParams.serverDefaults,
    CancelToken? cancelToken,
    String? modelOverride,
    String? baseUrlOverride,
  }) {
    streams.add(_Call(messages, params, modelOverride, baseUrlOverride));
    if (fails) {
      return Stream.error(const SocketException('Connection refused'));
    }
    return Stream.value('ok');
  }

  @override
  Future<String> chat(
    List<ChatMessage> messages, {
    ModelParams params = ModelParams.serverDefaults,
    CancelToken? cancelToken,
    String? modelOverride,
    String? baseUrlOverride,
  }) async {
    chats.add(_Call(messages, params, modelOverride, baseUrlOverride));
    if (fails) throw const SocketException('Connection refused');
    return 'ok';
  }
}

void main() {
  late Directory dir;
  late String png;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('chat_images_');
    png = '${dir.path}/schermata.png';
    File(png).writeAsBytesSync(_onePixelPng);
  });
  tearDown(() => dir.deleteSync(recursive: true));

  ChatAttachment image(String path) =>
      ChatAttachment(kind: AttachmentKind.image, value: path);

  /// The chat on [engine], with [reader] set in Ollama, the engine saying
  /// [sees] about images, and Ollama saying [checkReader] of the reader
  /// (null: nobody to ask).
  AiChatController chatOn(
    _Engine engine, {
    String reader = '',
    Future<bool> Function(String baseUrl, String model)? sees,
    bool useChatEngine = true,
    Duration visionProbeCap = const Duration(seconds: 3),
    Future<ReaderReady> Function(String model)? checkReader,
    Duration readerCheckCap = const Duration(seconds: 4),
    ModelParamsSource? modelParams,
    AgenticRunner? agentRunner,
    AgentMode Function()? agentMode,
    ChatHistoryStore? store,
  }) {
    final chat = AiChatController(
      engine,
      AiOrchestratorService(
        registry: AgentRegistry(),
        guardrails: AiGuardrailsService(),
      ),
      AgentResponseParser(),
      visionModel: () => reader,
      chatSeesImages: sees ?? (_, _) async => false,
      useChatEngineForImages: () => useChatEngine,
      visionProbeCap: visionProbeCap,
      checkReader: checkReader,
      readerCheckCap: readerCheckCap,
      modelParams: modelParams,
      agentRunner: agentRunner,
      agentMode: agentMode,
      historyStore: store,
      checkpointRoot: () => Directory('${dir.path}/checkpoints'),
    );
    addTearDown(chat.dispose);
    return chat;
  }

  test('DS4 reads text only: the image goes to the reader with keep_alive '
      '2m', () async {
    final engine = _Engine(_ds4, 'deepseek-v4-flash');
    final asked = <(String, String)>[];
    final chat = chatOn(
      engine,
      reader: 'gemma4:12b',
      sees: (url, model) async {
        asked.add((url, model));
        return false;
      },
    );

    await chat.sendComposed('cosa vedi?', attachments: [image(png)]);

    // The probe asks the chat engine, at its address, for its model.
    expect(asked, [(_ds4, 'deepseek-v4-flash')]);
    final call = engine.streams.single;
    expect(call.modelOverride, 'gemma4:12b');
    expect(call.baseUrlOverride, _ollama);
    expect(call.lastUser.imageDataUris, hasLength(1));
    expect(call.lastUser.imageDataUris.single, startsWith('data:image/png'));
    expect(call.params.tuningFor(LocalAiBackend.ollama).keepAlive, '2m');
    // The other engines' tuning is what the profiles say.
    expect(call.params.tuningFor(LocalAiBackend.ds4).keepAlive, isNull);
  });

  test('a user who unloads at once keeps 0', () async {
    final engine = _Engine(_ds4, 'deepseek-v4-flash');
    final chat = chatOn(
      engine,
      reader: 'gemma4:12b',
      modelParams: ModelParamsSource.fixed(
        ModelProfiles.defaults.withEngine(
          LocalAiBackend.ollama,
          const EngineTuning(keepAlive: '0'),
        ),
      ),
    );

    await chat.sendComposed('cosa vedi?', attachments: [image(png)]);

    final call = engine.streams.single;
    expect(call.modelOverride, 'gemma4:12b');
    expect(call.params.tuningFor(LocalAiBackend.ollama).keepAlive, '0');
  });

  test('Ollama as chat engine: keep_alive untouched', () async {
    final engine = _Engine(_ollama, 'qwen3:32b');
    final chat = chatOn(engine, reader: 'gemma4:12b');

    await chat.sendComposed('cosa vedi?', attachments: [image(png)]);

    final call = engine.streams.single;
    expect(call.modelOverride, 'gemma4:12b');
    expect(call.baseUrlOverride, _ollama);
    expect(call.lastUser.imageDataUris, hasLength(1));
    expect(call.params.tuningFor(LocalAiBackend.ollama).keepAlive, isNull);
  });

  test('an engine that declares vision reads the image itself', () async {
    final engine = _Engine(_qwen, 'qwen3.8-27b');
    final chat = chatOn(
      engine,
      reader: 'gemma4:12b',
      sees: (_, _) async => true,
    );

    await chat.sendComposed('cosa vedi?', attachments: [image(png)]);

    final call = engine.streams.single;
    // The primary, pinned: a failover never hands the image to a reserve
    // that did not declare vision.
    expect(call.modelOverride, 'qwen3.8-27b');
    expect(call.baseUrlOverride, _qwen);
    expect(call.lastUser.imageDataUris, hasLength(1));
    expect(call.params.tuningFor(LocalAiBackend.ollama).keepAlive, isNull);
  });

  test('the person keeps the reader for images: the reader reads', () async {
    final engine = _Engine(_qwen, 'qwen3.8-27b');
    final chat = chatOn(
      engine,
      reader: 'gemma4:12b',
      sees: (_, _) async => true,
      useChatEngine: false,
    );

    await chat.sendComposed('cosa vedi?', attachments: [image(png)]);

    final call = engine.streams.single;
    expect(call.modelOverride, 'gemma4:12b');
    expect(call.baseUrlOverride, _ollama);
    expect(call.params.tuningFor(LocalAiBackend.ollama).keepAlive, '2m');
  });

  // Spec 2026-11-20-cloud-engine-keys, §6.5: a project's cloud engine reads
  // the images itself, and the probe never asks the service (it would ask
  // without the key).
  test('a cloud engine reads the image itself, without a probe', () async {
    const anthropic = 'https://api.anthropic.com';
    final engine = _Engine(anthropic, 'claude-opus-5-5');
    var asked = 0;
    final chat = chatOn(
      engine,
      reader: 'gemma4:12b',
      sees: (_, _) async {
        asked++;
        return false;
      },
    );

    await chat.sendComposed('cosa vedi?', attachments: [image(png)]);

    final call = engine.streams.single;
    expect(asked, 0);
    expect(call.modelOverride, 'claude-opus-5-5');
    expect(call.baseUrlOverride, anthropic);
    expect(call.lastUser.imageDataUris, hasLength(1));
  });

  test('a cloud engine, and the person keeps the reader: the image stays '
      'home', () async {
    final engine = _Engine('https://api.openai.com', 'gpt-6.2-sol');
    final chat = chatOn(
      engine,
      reader: 'gemma4:12b',
      useChatEngine: false,
      checkReader: (_) async => ReaderReady.ready,
    );

    await chat.sendComposed('cosa vedi?', attachments: [image(png)]);

    final call = engine.streams.single;
    expect(call.modelOverride, 'gemma4:12b');
    expect(call.baseUrlOverride, _ollama);
  });

  test('a probe that never answers counts as text only', () async {
    final engine = _Engine(_qwen, 'qwen3.8-27b');
    final chat = chatOn(
      engine,
      reader: 'gemma4:12b',
      sees: (_, _) => Completer<bool>().future,
      visionProbeCap: const Duration(milliseconds: 50),
    );

    await chat.sendComposed('cosa vedi?', attachments: [image(png)]);

    final call = engine.streams.single;
    expect(call.modelOverride, 'gemma4:12b');
    expect(call.baseUrlOverride, _ollama);
  });

  test('a probe that fails counts as text only', () async {
    final engine = _Engine(_qwen, 'qwen3.8-27b');
    final chat = chatOn(
      engine,
      reader: 'gemma4:12b',
      sees: (_, _) async => throw const SocketException('refused'),
    );

    await chat.sendComposed('cosa vedi?', attachments: [image(png)]);

    expect(engine.streams.single.modelOverride, 'gemma4:12b');
  });

  test('no reader and a text-only engine: nothing leaves, the model is '
      'told', () async {
    final engine = _Engine(_ds4, 'deepseek-v4-flash');
    final chat = chatOn(engine);

    await chat.sendComposed('cosa vedi?', attachments: [image(png)]);

    final call = engine.streams.single;
    expect(call.lastUser.imageDataUris, isEmpty);
    expect(call.modelOverride, isNull);
    expect(call.baseUrlOverride, isNull);
    expect(
      call.lastUser.content,
      contains(
        "[NOTA: un'immagine allegata ma nessun modello le legge (si sceglie "
        'in Impostazioni → Motore → Leggere le immagini): la conosco solo per '
        'percorso]',
      ),
    );
  });

  test('two images and nobody reads them: the note counts them', () async {
    final second = '${dir.path}/seconda.png';
    File(second).writeAsBytesSync(_onePixelPng);
    final engine = _Engine(_ds4, 'deepseek-v4-flash');
    final chat = chatOn(engine);

    await chat.sendComposed(
      'cosa vedi?',
      attachments: [image(png), image(second)],
    );

    expect(
      engine.streams.single.lastUser.content,
      contains(
        '[NOTA: 2 immagini allegate ma nessun modello le legge (si sceglie '
        'in Impostazioni → Motore → Leggere le immagini): le conosco solo per '
        'percorso]',
      ),
    );
    expect(engine.streams.single.lastUser.imageDataUris, isEmpty);
  });

  test('a message without images asks the engine nothing about them', () async {
    final engine = _Engine(_ds4, 'deepseek-v4-flash');
    var probes = 0;
    final chat = chatOn(
      engine,
      reader: 'gemma4:12b',
      sees: (_, _) async {
        probes++;
        return false;
      },
    );

    await chat.sendComposed('ciao');

    expect(probes, 0);
    final call = engine.streams.single;
    expect(call.modelOverride, isNull);
    expect(call.baseUrlOverride, isNull);
    expect(call.params.tuningFor(LocalAiBackend.ollama).keepAlive, isNull);
  });

  test('Agent mode still sends no image', () async {
    final engine = _Engine(_qwen, 'qwen3.8-27b');
    var probes = 0;
    final runner = AgenticRunner(
      chat: (_, {signal}) async => const AgentChatReply(
        'Fatto.\n```tool\n{"tool":"done","summary":"guardato"}\n```',
      ),
      executor: AgentToolExecutor(
        workspaceRoot: dir.path,
        runCommand: (cmd) async => const ProcessRunResult.ok(''),
      ),
    );
    final chat = chatOn(
      engine,
      reader: 'gemma4:12b',
      sees: (_, _) async {
        probes++;
        return true;
      },
      agentRunner: runner,
      agentMode: () => AgentMode.agent,
    );
    expect(chat.agentEnabled, isTrue);

    await chat.sendComposed('guarda la schermata', attachments: [image(png)]);

    expect(probes, 0);
    expect(
      engine.streams.every(
        (c) => c.messages.every((m) => m.imageDataUris.isEmpty),
      ),
      isTrue,
    );
  });

  // A reader turn goes to Ollama alone: before it, the chat asks Ollama
  // about the reader instead of asking the main engine — a main engine
  // that is down must not stop it, one that is up does not prove the
  // reader. Its own error says which, and where to fix it.
  group('the pre-send check of the reader', () {
    test('Ollama off: the reader\'s own error, nothing streamed', () async {
      final engine = _Engine(_ds4, 'deepseek-v4-flash');
      final chat = chatOn(
        engine,
        reader: 'gemma4:12b',
        checkReader: (_) async => ReaderReady.off,
      );

      await chat.sendComposed('cosa vedi?', attachments: [image(png)]);

      final last = chat.state.messages.last;
      expect(last.isError, isTrue);
      expect(
        last.content,
        contains('**Il lettore gemma4:12b non risponde.** Ollama è spento.'),
      );
      expect(
        last.content,
        contains(
          '- Controllalo in Impostazioni → Motore → Leggere le immagini, poi '
          'premi **Riprova**.',
        ),
      );
      // The question stays, with its image.
      final asked = chat.state.messages[chat.state.messages.length - 2];
      expect(asked.role, 'user');
      expect(asked.filesPaths, [png]);
      expect(engine.streams, isEmpty);
      expect(engine.availabilityChecks, 0);
      expect(chat.state.isLoading, isFalse);
    });

    test('a reader Ollama no longer has', () async {
      final engine = _Engine(_ds4, 'deepseek-v4-flash');
      final chat = chatOn(
        engine,
        reader: 'gemma4:12b',
        checkReader: (_) async => ReaderReady.missing,
      );

      await chat.sendComposed('cosa vedi?', attachments: [image(png)]);

      final last = chat.state.messages.last;
      expect(last.isError, isTrue);
      expect(
        last.content,
        contains(
          '**Il lettore gemma4:12b non risponde.** Ollama non ha più questo '
          'modello.',
        ),
      );
      expect(engine.streams, isEmpty);
    });

    test('a text-only reader: the image stays home and the model is '
        'told', () async {
      final engine = _Engine(_ds4, 'deepseek-v4-flash');
      final chat = chatOn(
        engine,
        reader: 'qwen3:32b',
        checkReader: (_) async => ReaderReady.textOnly,
      );

      await chat.sendComposed('cosa vedi?', attachments: [image(png)]);

      final call = engine.streams.single;
      expect(call.modelOverride, isNull);
      expect(call.baseUrlOverride, isNull);
      expect(call.lastUser.imageDataUris, isEmpty);
      expect(
        call.lastUser.content,
        contains(
          "[NOTA: un'immagine allegata ma il lettore qwen3:32b legge solo "
          'testo (si cambia in Impostazioni → Motore → Leggere le immagini): '
          'la conosco solo per percorso]',
        ),
      );
      // The turn is the chat engine's: its own check, as for nobody.
      expect(engine.availabilityChecks, 1);
      expect(call.params.tuningFor(LocalAiBackend.ollama).keepAlive, isNull);
    });

    test('a text-only reader and two images: the note counts them', () async {
      final second = '${dir.path}/seconda.png';
      File(second).writeAsBytesSync(_onePixelPng);
      final engine = _Engine(_ds4, 'deepseek-v4-flash');
      final chat = chatOn(
        engine,
        reader: 'qwen3:32b',
        checkReader: (_) async => ReaderReady.textOnly,
      );

      await chat.sendComposed(
        'cosa vedi?',
        attachments: [image(png), image(second)],
      );

      expect(
        engine.streams.single.lastUser.content,
        contains(
          '[NOTA: 2 immagini allegate ma il lettore qwen3:32b legge solo '
          'testo (si cambia in Impostazioni → Motore → Leggere le immagini): '
          'le conosco solo per percorso]',
        ),
      );
    });

    test('a ready reader answers even with the main engine down', () async {
      final engine = _Engine(_ds4, 'deepseek-v4-flash', up: false);
      final asked = <String>[];
      final chat = chatOn(
        engine,
        reader: 'gemma4:12b',
        checkReader: (model) async {
          asked.add(model);
          return ReaderReady.ready;
        },
      );

      await chat.sendComposed('cosa vedi?', attachments: [image(png)]);

      expect(asked, ['gemma4:12b']);
      expect(engine.availabilityChecks, 0);
      final call = engine.streams.single;
      expect(call.modelOverride, 'gemma4:12b');
      expect(call.baseUrlOverride, _ollama);
      expect(call.lastUser.imageDataUris, hasLength(1));
      expect(chat.state.messages.last.isError, isFalse);
    });

    test('the chat engine route needs no reader check', () async {
      final engine = _Engine(_qwen, 'qwen3.8-27b');
      var checks = 0;
      final chat = chatOn(
        engine,
        reader: 'gemma4:12b',
        sees: (_, _) async => true,
        checkReader: (_) async {
          checks++;
          return ReaderReady.off;
        },
      );

      await chat.sendComposed('cosa vedi?', attachments: [image(png)]);

      expect(checks, 0);
      expect(engine.availabilityChecks, 1);
      expect(engine.streams.single.modelOverride, 'qwen3.8-27b');
    });

    test('nobody reads: no reader check either', () async {
      final engine = _Engine(_ds4, 'deepseek-v4-flash');
      var checks = 0;
      final chat = chatOn(
        engine,
        checkReader: (_) async {
          checks++;
          return ReaderReady.ready;
        },
      );

      await chat.sendComposed('cosa vedi?', attachments: [image(png)]);

      expect(checks, 0);
      expect(engine.availabilityChecks, 1);
    });

    test('a reader that fails names itself', () async {
      final engine = _Engine(_ds4, 'deepseek-v4-flash', fails: true);
      final chat = chatOn(
        engine,
        reader: 'gemma4:12b',
        checkReader: (_) async => ReaderReady.ready,
      );

      await chat.sendComposed('cosa vedi?', attachments: [image(png)]);

      expect(engine.streams.single.modelOverride, 'gemma4:12b');
      expect(engine.chats.single.modelOverride, 'gemma4:12b');
      final last = chat.state.messages.last;
      expect(last.isError, isTrue);
      expect(
        last.content,
        contains(
          '- Il lettore delle immagini: **gemma4:12b** in Ollama '
          '(`http://127.0.0.1:11434`)\n'
          '- Controllalo in Impostazioni → Motore → Leggere le immagini, poi '
          'premi **Riprova**.',
        ),
      );
      // Not the main engine's help: DS4 did not take this turn.
      expect(last.content, isNot(contains('Motore scelto')));
      expect(last.content, isNot(contains('DwarfStar')));
    });

    test('a reader check that hangs counts as off', () async {
      final engine = _Engine(_ds4, 'deepseek-v4-flash');
      final chat = chatOn(
        engine,
        reader: 'gemma4:12b',
        checkReader: (_) => Completer<ReaderReady>().future,
        readerCheckCap: const Duration(milliseconds: 50),
      );

      await chat.sendComposed('cosa vedi?', attachments: [image(png)]);

      expect(
        chat.state.messages.last.content,
        contains('**Il lettore gemma4:12b non risponde.** Ollama è spento.'),
      );
      expect(engine.streams, isEmpty);
    });

    test('Riprova sends the image again', () async {
      final engine = _Engine(_ds4, 'deepseek-v4-flash');
      var ready = ReaderReady.off;
      final chat = chatOn(
        engine,
        reader: 'gemma4:12b',
        checkReader: (_) async => ready,
      );
      await chat.sendComposed('cosa vedi?', attachments: [image(png)]);
      expect(chat.state.messages.last.isError, isTrue);
      expect(engine.streams, isEmpty);

      ready = ReaderReady.ready;
      await chat.retryLast();

      final call = engine.streams.single;
      expect(call.modelOverride, 'gemma4:12b');
      expect(call.lastUser.imageDataUris, [
        'data:image/png;base64,${base64Encode(_onePixelPng)}',
      ]);
      // The question once, with its image, then the answer.
      final users = chat.state.messages.where((m) => m.role == 'user');
      expect(users, hasLength(1));
      expect(users.single.filesPaths, [png]);
      expect(chat.state.messages.last.isError, isFalse);
    });
  });

  // The question keeps which of its images no model read, and why: the
  // chat shows a chip under each (the model gets the note).
  group('the question says which images were not read', () {
    AiMessage question(AiChatController chat) =>
        chat.state.messages.lastWhere((m) => m.role == 'user');

    test('nobody reads: noReader', () async {
      final chat = chatOn(_Engine(_ds4, 'deepseek-v4-flash'));
      await chat.sendComposed('cosa vedi?', attachments: [image(png)]);
      expect(question(chat).unreadImages, {png: UnreadImageReason.noReader});
    });

    test('a text-only reader: readerTextOnly', () async {
      final chat = chatOn(
        _Engine(_ds4, 'deepseek-v4-flash'),
        reader: 'qwen3:32b',
        checkReader: (_) async => ReaderReady.textOnly,
      );
      await chat.sendComposed('cosa vedi?', attachments: [image(png)]);
      expect(question(chat).unreadImages, {
        png: UnreadImageReason.readerTextOnly,
      });
    });

    test('a HEIC attached: format, whoever reads', () async {
      final engine = _Engine(_qwen, 'qwen3.8-27b');
      final chat = chatOn(engine, sees: (_, _) async => true);
      await chat.sendComposed(
        'cosa vedi?',
        attachments: [image(png), image('${dir.path}/foto.heic')],
      );
      expect(question(chat).unreadImages, {
        '${dir.path}/foto.heic': UnreadImageReason.format,
      });
      // The PNG went to the engine that reads; the note names the HEIC.
      final call = engine.streams.single;
      expect(call.lastUser.imageDataUris, hasLength(1));
      expect(call.lastUser.content, contains('${dir.path}/foto.heic'));
    });

    test('the chat engine reads the PNG: nothing unread', () async {
      final chat = chatOn(
        _Engine(_qwen, 'qwen3.8-27b'),
        sees: (_, _) async => true,
      );
      await chat.sendComposed('cosa vedi?', attachments: [image(png)]);
      expect(question(chat).unreadImages, isNull);
    });

    test('a ready reader reads it: nothing unread', () async {
      final chat = chatOn(
        _Engine(_ds4, 'deepseek-v4-flash'),
        reader: 'gemma4:12b',
        checkReader: (_) async => ReaderReady.ready,
      );
      await chat.sendComposed('cosa vedi?', attachments: [image(png)]);
      expect(question(chat).unreadImages, isNull);
    });

    test('the reasons survive the history store', () async {
      final store = JsonFileChatHistoryStore(
        () async => File('${dir.path}/chat.json'),
      );
      final chat = chatOn(_Engine(_ds4, 'deepseek-v4-flash'), store: store);
      await chat.restored;

      await chat.sendComposed('cosa vedi?', attachments: [image(png)]);

      final saved = await store.load();
      final asked = saved.lastWhere((m) => m.role == 'user');
      expect(asked.unreadImages, {png: UnreadImageReason.noReader});
      expect(asked.filesPaths, [png]);
    });
  });
}
