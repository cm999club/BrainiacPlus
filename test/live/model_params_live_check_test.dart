/// «Parametri del modello», live check on a free GPU (spec
/// 2026-10-20-model-params, «Da verificare a GPU libera», task 8): what each
/// engine really does with the parameters the table says it takes — one test
/// per item of that list, each logging what it saw.
///
/// Skipped unless `MODEL_PARAMS_LIVE=1`, so the normal suite ignores it:
///
///   MODEL_PARAMS_LIVE=1 flutter test test/live/model_params_live_check_test.dart
///
/// The GPU runs one inference at a time, so every group refuses to start while
/// a live check of the agent runs (`pgrep -f project_agent_drive_test`), and
/// Qwen's and Ollama's also while a slot of llama-server is processing (with
/// Qwen down there is no slot to look at): it never waits and never retries,
/// it fails and says why. About 40 s of GPU on Qwen; on Ollama a
/// 32B model loads partly on the CPU (a minute or two, 16–48 tokens each
/// call) and is unloaded at the end, so the machine is left as it was.
///
/// Servers: llama-server on 127.0.0.1:8081 (`~/ai/scripts/qwenctl`), Ollama on
/// 127.0.0.1:11434 with `qwen3:32b` and a model without the thinking
/// capability, DS4 on 127.0.0.1:8000 (`~/ai/scripts/ds4ctl start`, which needs
/// Qwen stopped: the two do not share the GPU). Ollama and DS4, when not up,
/// skip their own group with the command that starts them; Qwen's group is the
/// check's base and fails when llama-server is down, naming its command.
///
/// Environment:
///
///   MODEL_PARAMS_LIVE_OUT=/some/dir  writes the raw replies there (`slots.json`,
///                                 `props.json`, `overflow_qwen.json`, …):
///                                 the fixture of the slots comes from here.
///   MODEL_PARAMS_LIVE_OLLAMA_MODEL / MODEL_PARAMS_LIVE_OLLAMA_PLAIN
///                                 the Ollama model that thinks (default
///                                 `qwen3:32b`) and the one that does not
///                                 (default `qwen2.5-coder:32b-instruct-q4_K_M`).
///
/// Every number goes to the log as `MODEL-PARAMS-LIVE …` and from there into
/// the design's «Esito».
// A cold Ollama model reads 20 GB first; the slowest tests set their own.
@Tags(['live'])
@Timeout(Duration(minutes: 10))
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/model_params/backend_caps.dart';
import 'package:brainiac_plus/core/model_params/model_params.dart';
import 'package:brainiac_plus/core/model_params/model_profile.dart';
import 'package:brainiac_plus/core/model_params/param_probe.dart';
import 'package:brainiac_plus/core/model_params/rejection.dart';
import 'package:brainiac_plus/core/model_params/request_mapper.dart';
import 'package:brainiac_plus/core/model_params/token_limit.dart';
import 'package:brainiac_plus/core/services/engine_live.dart';
import 'package:brainiac_plus/core/services/inference_activity.dart';
import 'package:brainiac_plus/core/services/local_ai_presets.dart';
import 'package:brainiac_plus/core/services/ollama_service.dart';
import 'package:brainiac_plus/core/services/probe_http.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/chat_scope.dart'
    show chatTaskRunningProvider;
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/engines_live_provider.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/services/extended_settings_storage.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/model_params/param_probe_panel.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'live_guards.dart';

const String _skipReason =
    'live check — MODEL_PARAMS_LIVE=1 flutter test '
    'test/live/model_params_live_check_test.dart';

const String _qwen = LocalAiPresets.llamacppBaseUrl;
const String _qwenModel = LocalAiPresets.llamacppModel;
const String _ollama = LocalAiPresets.ollamaBaseUrl;
const String _ds4 = LocalAiPresets.ds4BaseUrl;
const String _ds4Model = LocalAiPresets.ds4Model;

final String _ollamaThinks =
    Platform.environment['MODEL_PARAMS_LIVE_OLLAMA_MODEL'] ?? 'qwen3:32b';
final String _ollamaPlain =
    Platform.environment['MODEL_PARAMS_LIVE_OLLAMA_PLAIN'] ??
    'qwen2.5-coder:32b-instruct-q4_K_M';

// ignore: avoid_print
void _log(String line) => print('MODEL-PARAMS-LIVE $line');

// ---------------------------------------------------------------------------
// Small HTTP, over the real network.
// ---------------------------------------------------------------------------

class _Reply {
  _Reply(this.status, this.body, this.took);

  final int status;
  final String body;
  final Duration took;

  Object? get json {
    try {
      return jsonDecode(body);
    } on FormatException {
      return null;
    }
  }

  Map<String, Object?> get map => json is Map
      ? (json as Map).cast<String, Object?>()
      : const <String, Object?>{};

  @override
  String toString() => 'HTTP $status in ${took.inMilliseconds} ms';
}

Future<_Reply> _request(
  String method,
  String url, {
  Map<String, Object?>? body,
  Duration timeout = const Duration(minutes: 3),
}) async {
  final clock = Stopwatch()..start();
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
  try {
    final request = await client.openUrl(method, Uri.parse(url));
    if (body != null) {
      request.headers.contentType = ContentType.json;
      request.add(utf8.encode(jsonEncode(body)));
    }
    final response = await request.close().timeout(timeout);
    final text = await utf8.decoder.bind(response).join().timeout(timeout);
    return _Reply(response.statusCode, text, clock.elapsed);
  } finally {
    client.close(force: true);
  }
}

Future<Object?> _getJson(
  String url, {
  Duration timeout = const Duration(seconds: 5),
}) async {
  final reply = await _request('GET', url, timeout: timeout);
  if (reply.status != 200) throw HttpException('${reply.status} at $url');
  return jsonDecode(reply.body);
}

Future<_Reply> _post(
  String url,
  Map<String, Object?> body, {
  Duration timeout = const Duration(minutes: 3),
}) => _request('POST', url, body: body, timeout: timeout);

/// One chunk of a streamed answer and when it arrived.
class _Chunk {
  _Chunk(this.at, this.json);

  final Duration at;
  final Map<String, Object?> json;

  Map<String, Object?>? get _choice {
    final choices = json['choices'];
    return choices is List && choices.isNotEmpty && choices.first is Map
        ? (choices.first as Map).cast<String, Object?>()
        : null;
  }

  Map<String, Object?> get delta {
    final d = _choice?['delta'];
    return d is Map ? d.cast<String, Object?>() : const {};
  }

  /// `reasoning_content` (llama-server, DS4) or `reasoning` (Ollama).
  String get reasoning =>
      (delta['reasoning_content'] ?? delta['reasoning'] ?? '') as String;

  String get content => (delta['content'] ?? '') as String;

  String? get finish => _choice?['finish_reason'] as String?;

  Map<String, Object?>? get usage {
    final u = json['usage'];
    return u is Map ? u.cast<String, Object?>() : null;
  }
}

class _Streamed {
  _Streamed(this.status, this.errorBody, this.chunks, this.took, this.aborted);

  final int status;
  final String? errorBody;
  final List<_Chunk> chunks;
  final Duration took;

  /// The client closed the connection on purpose.
  final bool aborted;

  String get reasoning => chunks.map((c) => c.reasoning).join();
  String get content => chunks.map((c) => c.content).join();
  int get reasoningChunks => chunks.where((c) => c.reasoning.isNotEmpty).length;
  int get contentChunks => chunks.where((c) => c.content.isNotEmpty).length;
  String? get finish =>
      chunks.map((c) => c.finish).whereType<String>().lastOrNull;
  Map<String, Object?>? get usage =>
      chunks.map((c) => c.usage).whereType<Map<String, Object?>>().lastOrNull;
}

/// Streams a chat completion; with [abortAfter] the client closes the
/// connection that long after the first chunk, as «Ferma» does.
Future<_Streamed> _stream(
  String url,
  Map<String, Object?> body, {
  Duration? abortAfter,
  Duration timeout = const Duration(minutes: 3),
}) async {
  final clock = Stopwatch()..start();
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
  final chunks = <_Chunk>[];
  var aborted = false;
  try {
    final request = await client.postUrl(Uri.parse(url));
    request.headers.contentType = ContentType.json;
    request.add(utf8.encode(jsonEncode(body)));
    final response = await request.close().timeout(timeout);
    if (response.statusCode != 200) {
      final text = await utf8.decoder.bind(response).join();
      return _Streamed(
        response.statusCode,
        text,
        chunks,
        clock.elapsed,
        aborted,
      );
    }
    final lines = response
        .transform(utf8.decoder)
        .transform(const LineSplitter());
    Duration? firstAt;
    final done = Completer<void>();
    late StreamSubscription<String> sub;
    sub = lines.listen(
      (line) {
        if (!line.startsWith('data:')) return;
        final data = line.substring(5).trim();
        if (data.isEmpty || data == '[DONE]') return;
        try {
          final decoded = jsonDecode(data);
          if (decoded is Map) {
            chunks.add(_Chunk(clock.elapsed, decoded.cast<String, Object?>()));
          }
        } on FormatException {
          // A partial line: the next one carries the rest, never the stream.
        }
        firstAt ??= clock.elapsed;
        if (abortAfter != null && clock.elapsed - firstAt! >= abortAfter) {
          aborted = true;
          sub.cancel();
          client.close(force: true);
          if (!done.isCompleted) done.complete();
        }
      },
      onDone: () {
        if (!done.isCompleted) done.complete();
      },
      onError: (Object e) {
        if (!done.isCompleted) done.complete();
      },
    );
    await done.future.timeout(timeout);
    return _Streamed(200, null, chunks, clock.elapsed, aborted);
  } finally {
    client.close(force: true);
  }
}

// ---------------------------------------------------------------------------
// The record, and the guard.
// ---------------------------------------------------------------------------

Directory? get _out {
  final path = Platform.environment['MODEL_PARAMS_LIVE_OUT'];
  if (path == null || path.isEmpty) return null;
  return Directory(path)..createSync(recursive: true);
}

/// Keeps a raw reply for the fixtures and the «Esito» when
/// `MODEL_PARAMS_LIVE_OUT` is set.
void _keep(String name, Object? data) {
  final dir = _out;
  if (dir == null) return;
  File('${dir.path}/$name').writeAsStringSync(
    '${data is String ? data : const JsonEncoder.withIndent('  ').convert(data)}\n',
  );
}

/// No live check of the agent runs: the only guard DS4 needs, which is not
/// served by llama-server. Fails, never waits.
Future<void> _requireNoAgentRun() => requireNoAgentRun();

/// No slot of llama-server is processing; nothing to look at when Qwen is not
/// up. Fails, never waits.
Future<void> _requireQwenIdle() => requireQwenIdle(
  answers: () => _answers('$_qwen/health'),
  slots: () => _getJson('$_qwen/slots'),
);

/// The GPU is free: no live check of the agent, no slot processing. Fails,
/// never waits.
Future<void> _requireFreeGpu() async {
  await _requireNoAgentRun();
  await _requireQwenIdle();
}

/// How long until no slot of llama-server is processing, polled; null if
/// one still is after [within].
Future<Duration?> _idleAfter({
  Duration within = const Duration(seconds: 60),
}) async {
  final clock = Stopwatch()..start();
  while (clock.elapsed < within) {
    final slots = await _getJson('$_qwen/slots');
    if (slots is List &&
        !slots.any((s) => s is Map && s['is_processing'] == true)) {
      return clock.elapsed;
    }
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
  return null;
}

Future<bool> _answers(String url) async {
  try {
    final reply = await _request(
      'GET',
      url,
      timeout: const Duration(seconds: 3),
    );
    return reply.status == 200;
  } on Object {
    return false;
  }
}

/// A queue with nobody in it: the live check has already looked at the GPU.
class _FreeGate implements ProbeGate {
  @override
  bool get busy => false;

  @override
  Future<void> whenIdle({ProbeCancel? cancel}) async {}

  @override
  void enter() {}

  @override
  void leave() {}
}

/// The body one engine gets for [p], the chat's way: what `OllamaService`
/// sends once the transport has put `model` and `messages` in.
Map<String, Object?> _bodyFor(
  ModelParams p,
  Dialect dialect, {
  required String model,
  required String prompt,
  bool stream = false,
  LocalAiBackend? engine,
}) {
  final mapped = mapRequest(p, dialect, engine: engine, streaming: stream);
  return {
    'model': model,
    'messages': [
      {'role': 'user', 'content': prompt},
    ],
    'stream': stream,
    if (stream) 'stream_options': {'include_usage': true},
    ...mapped.body,
  };
}

/// A prompt of about [words] words, far past any context.
String _flood(int words) {
  final unit = StringBuffer();
  for (var i = 0; i < 200; i++) {
    unit.write('alfa bravo charlie delta echo foxtrot golf hotel india ');
  }
  final b = StringBuffer();
  for (var i = 0; i < words ~/ 2000; i++) {
    b.write(unit);
    b.write('\n');
  }
  b.write('Riassumi in una frase.');
  return b.toString();
}

// ---------------------------------------------------------------------------
// The panel of «Prova sul motore», on the real probe.
// ---------------------------------------------------------------------------

class _NoStorage extends ExtendedSettingsStorage {
  @override
  Future<ExtendedAppSettings?> load() async => null;
  @override
  Future<void> save(ExtendedAppSettings settings) async {}
}

class _Seed extends ExtendedSettingsController {
  _Seed(ExtendedAppSettings seed) : super(_NoStorage()) {
    state = seed;
  }
}

/// The panel as the Settings tab builds it: the real probe (Dio over the real
/// network), the real queue of the GPU, and only the settings seeded.
Widget _panelApp(ExtendedAppSettings settings) => ProviderScope(
  overrides: [
    extendedSettingsProvider.overrideWith((ref) => _Seed(settings)),
    enginesLiveProvider.overrideWith((ref) async => const EngineLive(up: {})),
    chatTaskRunningProvider.overrideWithValue(false),
  ],
  child: MaterialApp(
    theme: ThemeData.dark(),
    home: const Scaffold(body: SingleChildScrollView(child: ParamProbePanel())),
  ),
);

String _panelText(WidgetTester tester, String key) =>
    (tester.widget(find.byKey(Key(key))) as Text).data!;

/// Presses «Prova su …» on [card] and waits, in real time, for the result.
Future<void> _runPanelProbe(
  WidgetTester tester,
  ExtendedAppSettings settings,
  String card, {
  Duration within = const Duration(minutes: 3),
}) async {
  // The real network, not flutter_test's.
  HttpOverrides.global = null;
  tester.view.physicalSize = const Size(1100, 3000);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(_panelApp(settings));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
  final segment = find.descendant(
    of: find.byKey(const Key('probe-engine')),
    matching: find.textContaining(card),
  );
  await tester.tap(segment);
  await tester.pump();
  // The tap runs inside runAsync: the probe it starts lives in the real zone,
  // where a socket can complete (under the test's fake zone it never would).
  await tester.runAsync(() async {
    await tester.tap(find.byKey(const Key('probe-run')));
  });
  await tester.pump();
  final clock = Stopwatch()..start();
  while (find.byKey(const Key('probe-result')).evaluate().isEmpty &&
      clock.elapsed < within) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 200)),
    );
    await tester.pump();
  }
  await tester.pump();
  expect(
    find.byKey(const Key('probe-result')),
    findsOneWidget,
    reason: 'no result within $within',
  );
}

void main() {
  final live = Platform.environment['MODEL_PARAMS_LIVE'] == '1';

  group('model params live check', skip: live ? null : _skipReason, () {
    setUpAll(() {
      // The real network, not flutter_test's.
      HttpOverrides.global = null;
    });

    // ── Qwen · llama.cpp b11081 ──────────────────────────────────────────

    group('Qwen (llama.cpp)', () {
      setUpAll(() async {
        if (!await _answers('$_qwen/health')) {
          fail('llama-server is not up at $_qwen: ~/ai/scripts/qwenctl start');
        }
        await _requireFreeGpu();
      });

      test('GET /props: the real defaults and the context', () async {
        final props = await _getJson('$_qwen/props') as Map;
        _keep('props.json', {
          'default_generation_settings': props['default_generation_settings'],
          'total_slots': props['total_slots'],
          'model_alias': props['model_alias'],
        });
        final settings = props['default_generation_settings'] as Map;
        final params = settings['params'] as Map;
        _log(
          'props n_ctx=${settings['n_ctx']} total_slots=${props['total_slots']} '
          'temperature=${params['temperature']} top_k=${params['top_k']} '
          'top_p=${params['top_p']} min_p=${params['min_p']} '
          'repeat_penalty=${params['repeat_penalty']} '
          'repeat_last_n=${params['repeat_last_n']} '
          'samplers=${params['samplers']}',
        );
        // What the «Avanzato» note says of Qwen's defaults (GGUF).
        expect(settings['n_ctx'], isA<int>());
        expect(params['temperature'], 1.0);
        expect(params['top_k'], 20);
        expect(params['top_p'], closeTo(0.95, 1e-6));
      });

      test('«Prova»: /slots read back, every row the one sent', () async {
        const tuning = EngineTuning(
          topK: 37,
          minP: 0.07,
          typicalP: 0.95,
          repeatPenalty: 1.05,
          repeatLastN: 48,
          dryMultiplier: 0.4,
          dryBase: 1.8,
          dryAllowedLength: 3,
          dryPenaltyLastN: 96,
          xtcProbability: 0.1,
          xtcThreshold: 0.2,
          topNSigma: 2.0,
          dynatempRange: 0.2,
          dynatempExponent: 1.5,
        );
        const params = ModelParams(
          use: ModelUse.agentStep,
          thinking: ThinkingMode.off,
          answerTokens: TokenLimit.limited(1024),
          temperature: 0.31,
          topP: 0.91,
          seed: 4242,
          presencePenalty: 0.3,
          frequencyPenalty: 0.2,
          engines: {LocalAiBackend.llamacpp: tuning},
        );
        final probe = ParamProbe(http: DioProbeHttp(), slotsVerified: true);
        final report = await probe.run(
          params,
          Dialect.llamacpp,
          url: _qwen,
          model: _qwenModel,
          gate: _FreeGate(),
        );
        _keep('slots.json', report.slotsRaw);
        _keep('probe_sent_qwen.json', report.sent);
        _log(
          'probe qwen status=${report.status} took=${report.elapsed.inMilliseconds} ms '
          'tokens=${report.completionTokens} finish=${report.finishReason} '
          'length="${report.length}" reasoning="${report.reasoning}" '
          'params="${report.paramsVerdict}"',
        );
        for (final row in report.params ?? const <FieldVerdict>[]) {
          _log('probe qwen row $row');
        }
        final slots = report.slotsRaw;
        expect(slots, isA<List<dynamic>>(), reason: '/slots is a list');
        // The slot that answered is the one with the highest id_task.
        final answering = (slots as List)
            .whereType<Map<dynamic, dynamic>>()
            .where((s) => s['params'] is Map)
            .reduce(
              (a, b) =>
                  ((a['id_task'] as num?) ?? -1) >=
                      ((b['id_task'] as num?) ?? -1)
                  ? a
                  : b,
            );
        final held = answering['params'] as Map;
        _log(
          'slot id=${answering['id']} id_task=${answering['id_task']} '
          'n_predict=${held['n_predict']} max_tokens=${held['max_tokens']} '
          'seed=${held['seed']} top_k=${held['top_k']}',
        );
        expect(report.status, 200);
        expect(held['n_predict'], kProbeMaxTokens);
        expect(held['top_k'], 37);
        expect(report.params, isNotNull);
        final wrong = report.params!
            .where((r) => r.kind != VerdictKind.ok)
            .map((r) => r.text)
            .toList();
        expect(wrong, isEmpty, reason: 'rows that are not ✓: $wrong');
        expect(report.finishReason, 'length');
        expect(report.length.kind, VerdictKind.ok);
      });

      test('«Prova» with the reasoning on: the budget closes it', () async {
        const params = ModelParams(
          use: ModelUse.agentStep,
          thinking: ThinkingMode.on,
          answerTokens: TokenLimit.limited(8192),
          thinkingTokens: TokenLimit.limited(8192),
          temperature: 0.7,
        );
        final report = await ParamProbe(http: DioProbeHttp()).run(
          params,
          Dialect.llamacpp,
          url: _qwen,
          model: _qwenModel,
          gate: _FreeGate(),
        );
        _log(
          'probe qwen thinking-on status=${report.status} '
          'tokens=${report.completionTokens} finish=${report.finishReason} '
          'reasoned=${report.reasoned} answered=${report.answered} '
          'reasoning="${report.reasoning}" '
          'budget_sent=${report.sent['reasoning_budget_tokens']}',
        );
        expect(report.status, 200);
        expect(report.sent['reasoning_budget_tokens'], kProbeReasoningBudget);
      });

      test('reasoning_budget_tokens in a stream, with the MTP draft', () async {
        const budget = 24;
        const params = ModelParams(
          use: ModelUse.agentStep,
          thinking: ThinkingMode.on,
          answerTokens: TokenLimit.limited(64),
          thinkingTokens: TokenLimit.limited(budget),
          temperature: 0.7,
        );
        final body = _bodyFor(
          params,
          Dialect.llamacpp,
          model: _qwenModel,
          prompt:
              'Dimostra, passo per passo, che la radice quadrata di 2 è '
              'irrazionale.',
          stream: true,
        );
        _log(
          'budget request max_tokens=${body['max_tokens']} '
          'reasoning_budget_tokens=${body['reasoning_budget_tokens']}',
        );
        final r = await _stream('$_qwen/v1/chat/completions', body);
        final tokens = r.usage?['completion_tokens'];
        _log(
          'budget stream status=${r.status} took=${r.took.inMilliseconds} ms '
          'reasoning_chunks=${r.reasoningChunks} content_chunks=${r.contentChunks} '
          'completion_tokens=$tokens finish=${r.finish}',
        );
        expect(r.status, 200, reason: r.errorBody);
        expect(r.reasoningChunks, greaterThan(0));
        // It closes at the budget, with a few tokens of slack for the draft's
        // batches and the closing tag.
        expect(
          r.reasoningChunks,
          lessThanOrEqualTo(budget + 8),
          reason: 'the reasoning ran past its budget',
        );
        expect(
          r.contentChunks,
          greaterThan(0),
          reason: 'the answer did not start after the reasoning closed',
        );
      });

      test('reasoning_budget_message: where it arrives', () async {
        const marker = ' [FINE-DEL-RAGIONAMENTO] ';
        const params = ModelParams(
          use: ModelUse.agentStep,
          thinking: ThinkingMode.on,
          answerTokens: TokenLimit.limited(48),
          thinkingTokens: TokenLimit.limited(24),
          temperature: 0.7,
          engines: {
            LocalAiBackend.llamacpp: EngineTuning(
              reasoningBudgetMessage: marker,
            ),
          },
        );
        final body = _bodyFor(
          params,
          Dialect.llamacpp,
          model: _qwenModel,
          prompt: 'Dimostra, passo per passo, che esistono infiniti primi.',
          stream: true,
        );
        expect(body['reasoning_budget_message'], marker);
        final r = await _stream('$_qwen/v1/chat/completions', body);
        final inReasoning = r.reasoning.contains('FINE-DEL-RAGIONAMENTO');
        final inContent = r.content.contains('FINE-DEL-RAGIONAMENTO');
        final tail = r.reasoning.length > 80
            ? r.reasoning.substring(r.reasoning.length - 80)
            : r.reasoning;
        _log(
          'budget message status=${r.status} in_reasoning=$inReasoning '
          'in_content=$inContent reasoning_tail="${tail.replaceAll('\n', '↵')}" '
          'content_head="${r.content.substring(0, r.content.length.clamp(0, 60)).replaceAll('\n', '↵')}"',
        );
        expect(r.status, 200, reason: r.errorBody);
        // The marker is said before the reasoning closes: in the reasoning,
        // never in the answer.
        expect(inReasoning, isTrue);
        expect(inContent, isFalse);
      });

      test(
        't_max_predict_ms: when the server stops, and what it says',
        () async {
          const params = ModelParams(
            use: ModelUse.chatReply,
            thinking: ThinkingMode.off,
            temperature: 0.7,
            timeLimit: Duration(seconds: 2),
          );
          final body = _bodyFor(
            params,
            Dialect.llamacpp,
            model: _qwenModel,
            prompt:
                'Scrivi un racconto molto lungo, di almeno cinquemila parole, '
                'sulla storia di un faro.',
            stream: true,
          );
          expect(body['t_max_predict_ms'], 2000);
          expect(body.containsKey('max_tokens'), isFalse);
          final r = await _stream('$_qwen/v1/chat/completions', body);
          expect(r.status, 200, reason: r.errorBody);
          final firstToken = r.chunks
              .firstWhere((c) => c.content.isNotEmpty)
              .at;
          final lastToken = r.chunks.lastWhere((c) => c.content.isNotEmpty).at;
          _log(
            't_max_predict_ms=2000 stream: first token at '
            '${firstToken.inMilliseconds} ms, last at '
            '${lastToken.inMilliseconds} ms (generated for '
            '${(lastToken - firstToken).inMilliseconds} ms), request over at '
            '${r.took.inMilliseconds} ms, finish=${r.finish}, '
            'completion_tokens=${r.usage?['completion_tokens']}',
          );
          // Not the five thousand words: the server stopped on its own, within
          // a few seconds of the limit it counts from the first token.
          expect(
            (lastToken - firstToken).inMilliseconds,
            inInclusiveRange(1500, 6000),
          );
          expect(r.finish, isNotNull);
        },
      );

      test('t_max_predict_ms waits for a newline: a reply with none runs '
          'past it', () async {
        const params = ModelParams(
          use: ModelUse.chatReply,
          thinking: ThinkingMode.off,
          temperature: 0.7,
          answerTokens: TokenLimit.limited(400),
          timeLimit: Duration(seconds: 2),
        );
        final body = _bodyFor(
          params,
          Dialect.llamacpp,
          model: _qwenModel,
          prompt:
              'Scrivi, tutto su una sola riga e senza mai andare a capo, i '
              'numeri da 1 a 5000 separati da una virgola.',
          stream: true,
        );
        expect(body['t_max_predict_ms'], 2000);
        expect(body['max_tokens'], 400);
        final r = await _stream('$_qwen/v1/chat/completions', body);
        expect(r.status, 200, reason: r.errorBody);
        final firstToken = r.chunks.firstWhere((c) => c.content.isNotEmpty).at;
        final lastToken = r.chunks.lastWhere((c) => c.content.isNotEmpty).at;
        _log(
          't_max_predict_ms=2000 with no newline: generated for '
          '${(lastToken - firstToken).inMilliseconds} ms, finish=${r.finish}, '
          'completion_tokens=${r.usage?['completion_tokens']}, '
          'newlines in the reply=${'\n'.allMatches(r.content).length}',
        );
        expect(r.finish, isNotNull);
      });

      test('the client closing frees the slot (what Ferma and the time limit '
          'rely on)', () async {
        const params = ModelParams(
          use: ModelUse.chatReply,
          thinking: ThinkingMode.off,
          temperature: 0.7,
          answerTokens: TokenLimit.limited(1500),
        );
        final body = _bodyFor(
          params,
          Dialect.llamacpp,
          model: _qwenModel,
          prompt: 'Scrivi un racconto lungo sulla storia di un faro.',
          stream: true,
        );
        final r = await _stream(
          '$_qwen/v1/chat/completions',
          body,
          abortAfter: const Duration(milliseconds: 1500),
        );
        final idle = await _idleAfter();
        _log(
          'client closed after ${r.took.inMilliseconds} ms '
          '(${r.chunks.length} chunks): the slot was idle '
          '${idle == null ? 'NEVER within 60 s' : 'after ${idle.inMilliseconds} ms'}',
        );
        expect(r.aborted, isTrue);
        expect(idle, isNotNull, reason: 'llama-server kept generating');
        expect(idle!.inSeconds, lessThan(10));
      });

      test('the transport: a time limit ends the stream with what '
          'arrived and says time_limit', () async {
        final service = OllamaService(
          baseUrl: _qwen,
          model: _qwenModel,
          activity: InferenceActivity(),
        );
        const params = ModelParams(
          use: ModelUse.chatReply,
          thinking: ThinkingMode.off,
          temperature: 0.7,
          timeLimit: Duration(seconds: 3),
        );
        final clock = Stopwatch()..start();
        final text = await service.chatStream([
          ChatMessage(
            role: 'user',
            content:
                'Scrivi un racconto molto lungo, di almeno cinquemila '
                'parole, sulla storia di un faro.',
          ),
        ], params: params).join();
        _log(
          'transport time limit took=${clock.elapsed.inMilliseconds} ms '
          'chars=${text.length} finish=${service.lastFinishReason}',
        );
        expect(service.lastFinishReason, 'time_limit');
        expect(text, isNotEmpty);
        expect(clock.elapsed, lessThan(const Duration(seconds: 20)));
      });

      test('a real overflow: its body, and the transport reads it', () async {
        final prompt = _flood(150000);
        final body = <String, Object?>{
          'model': _qwenModel,
          'messages': [
            {'role': 'user', 'content': prompt},
          ],
          'stream': false,
          'max_tokens': 16,
        };
        final reply = await _post('$_qwen/v1/chat/completions', body);
        _keep('overflow_qwen.json', reply.body);
        final head = reply.body.length > 400
            ? reply.body.substring(0, 400)
            : reply.body;
        final verdict = classifyRejection(
          status: reply.status,
          body: reply.body,
          sent: const {},
        );
        _log(
          'overflow qwen $reply prompt_chars=${prompt.length} '
          'verdict=$verdict body="$head"',
        );
        expect(reply.status, 400);
        expect(verdict, isA<ContextOverflow>());
        final overflow = verdict as ContextOverflow;
        expect(overflow.contextTokens, isNotNull);
        expect(overflow.promptTokens, greaterThan(overflow.contextTokens!));

        // The same through the transport: no memory, an exception the runner
        // reads as «rejected» and trims.
        final service = OllamaService(
          baseUrl: _qwen,
          model: _qwenModel,
          activity: InferenceActivity(),
        );
        await expectLater(
          service.chat([
            ChatMessage(role: 'user', content: prompt),
          ], params: const ModelParams(use: ModelUse.agentStep)),
          throwsA(isA<OllamaContextOverflowException>()),
        );
      });
    });

    // ── Ollama 0.40.3 on /v1 ─────────────────────────────────────────────

    group('Ollama', () {
      var ready = false;

      setUpAll(() async {
        if (!await _answers('$_ollama/api/version')) {
          _log('ollama skipped: not up at $_ollama');
          return;
        }
        final tags = await _getJson('$_ollama/api/tags') as Map;
        final names = [
          for (final m in (tags['models'] as List)) (m as Map)['name'],
        ];
        if (!names.contains(_ollamaThinks)) {
          _log('ollama skipped: no $_ollamaThinks among $names');
          return;
        }
        await _requireFreeGpu();
        ready = true;
      });

      tearDownAll(() async {
        if (!await _answers('$_ollama/api/version')) return;
        // Leave the machine as found: nothing resident.
        for (final name in {_ollamaThinks, _ollamaPlain}) {
          try {
            await _post('$_ollama/api/generate', {
              'model': name,
              'keep_alive': 0,
            }, timeout: const Duration(seconds: 30));
          } on Object {
            // Not loaded, or gone: nothing to unload.
          }
        }
        final ps = await _getJson('$_ollama/api/ps') as Map;
        _log('ollama after unload: /api/ps models=${(ps['models'] as List)}');
      });

      void needOllama() {
        if (!ready) markTestSkipped('Ollama or $_ollamaThinks is not there');
      }

      test(
        'keep_alive on /v1, and what /api/ps reports for a loaded '
        'model',
        timeout: const Timeout(Duration(minutes: 8)),
        () async {
          needOllama();
          if (!ready) return;
          // Not 5 minutes (the default) nor 0: if /v1 honours the value the
          // entry expires in about two.
          final body = <String, Object?>{
            'model': _ollamaThinks,
            'messages': [
              {
                'role': 'user',
                'content': 'Rispondi con una sola parola: ciao.',
              },
            ],
            'stream': false,
            'max_tokens': 8,
            'keep_alive': '2m',
          };
          final sentAt = DateTime.now().toUtc();
          final reply = await _post(
            '$_ollama/v1/chat/completions',
            body,
            timeout: const Duration(minutes: 7),
          );
          _log('ollama load $reply');
          expect(reply.status, 200, reason: reply.body);
          final ps = await _getJson('$_ollama/api/ps') as Map;
          _keep('ollama_ps.json', ps);
          final models = (ps['models'] as List).cast<Map<dynamic, dynamic>>();
          final entry = models.firstWhere(
            (m) =>
                LocalAiPresets.sameOllamaModel('${m['name']}', _ollamaThinks),
            orElse: () => const {},
          );
          _log('ollama /api/ps keys=${entry.keys.toList()}');
          _log(
            'ollama /api/ps context_length=${entry['context_length']} '
            'size_vram=${entry['size_vram']} size=${entry['size']} '
            'expires_at=${entry['expires_at']}',
          );
          final expires = DateTime.tryParse('${entry['expires_at']}');
          if (expires != null) {
            final ahead = expires.toUtc().difference(sentAt);
            _log(
              'ollama keep_alive 2m: the entry expires in '
              '${ahead.inSeconds} s from the request '
              '(${ahead.inSeconds < 200 ? 'honoured' : 'ignored: the default 5 min'})',
            );
          }
          expect(
            entry,
            isNotEmpty,
            reason: 'the model is not listed by /api/ps',
          );
          expect(entry['context_length'], isA<int>());
        },
      );

      test(
        'reasoning_effort low / medium / high on a model that thinks',
        () async {
          needOllama();
          if (!ready) return;
          for (final effort in ['low', 'medium', 'high']) {
            final body = <String, Object?>{
              'model': _ollamaThinks,
              'messages': [
                {
                  'role': 'user',
                  'content': 'Quanto fa 17 per 23? Pensa prima di rispondere.',
                },
              ],
              'stream': false,
              'max_tokens': 48,
              'reasoning_effort': effort,
            };
            final reply = await _post(
              '$_ollama/v1/chat/completions',
              body,
              timeout: const Duration(minutes: 5),
            );
            final choice =
                ((reply.map['choices'] as List?)?.first as Map?) ?? {};
            final message = (choice['message'] as Map?) ?? {};
            final usage = reply.map['usage'] as Map?;
            _log(
              'ollama reasoning_effort=$effort $reply '
              'finish=${choice['finish_reason']} '
              'completion_tokens=${usage?['completion_tokens']} '
              'has_reasoning=${(message['reasoning'] ?? '').toString().isNotEmpty} '
              'has_content=${(message['content'] ?? '').toString().isNotEmpty}',
            );
            expect(reply.status, 200, reason: '$effort: ${reply.body}');
          }
        },
        timeout: const Timeout(Duration(minutes: 20)),
      );

      test('a model without the capability: the 400, and its text', () async {
        needOllama();
        if (!ready) return;
        final tags = await _getJson('$_ollama/api/tags') as Map;
        final names = [
          for (final m in (tags['models'] as List)) (m as Map)['name'],
        ];
        if (!names.contains(_ollamaPlain)) {
          markTestSkipped('no $_ollamaPlain in Ollama');
          return;
        }
        final body = <String, Object?>{
          'model': _ollamaPlain,
          'messages': [
            {'role': 'user', 'content': 'ciao'},
          ],
          'stream': false,
          'max_tokens': 8,
          'reasoning_effort': 'low',
        };
        final reply = await _post('$_ollama/v1/chat/completions', body);
        final mapped = mapRequest(
          ModelParams(
            use: ModelUse.agentStep,
            thinking: ThinkingMode.on,
            effort: ReasoningEffort.low,
            answerTokens: const TokenLimit.limited(8),
          ),
          Dialect.ollama,
        );
        final verdict = classifyRejection(
          status: reply.status,
          body: reply.body,
          sent: mapped.groups,
        );
        _log(
          'ollama without thinking $reply body="${reply.body}" '
          'verdict=$verdict',
        );
        expect(reply.status, 400);
        expect(verdict, isA<NamedParams>());
        expect((verdict as NamedParams).groups, contains(ParamGroup.thinking));
      });

      test(
        '«Prova» end to end on Ollama',
        timeout: const Timeout(Duration(minutes: 8)),
        () async {
          needOllama();
          if (!ready) return;
          const params = ModelParams(
            use: ModelUse.agentStep,
            thinking: ThinkingMode.on,
            answerTokens: TokenLimit.limited(8192),
            thinkingTokens: TokenLimit.limited(8192),
            temperature: 0.7,
            engines: {LocalAiBackend.ollama: EngineTuning(contextChars: 24000)},
          );
          final report = await ParamProbe(http: DioProbeHttp()).run(
            params,
            Dialect.ollama,
            url: _ollama,
            model: _ollamaThinks,
            gate: _FreeGate(),
          );
          _log(
            'probe ollama status=${report.status} '
            'tokens=${report.completionTokens} finish=${report.finishReason} '
            'length="${report.length}" reasoning="${report.reasoning}" '
            'params="${report.paramsVerdict}" context="${report.context}"',
          );
          expect(report.status, 200, reason: report.error);
          // The probe loads the model itself and reads /api/ps afterwards: the
          // line says the context in use, not that it could not be read.
          expect(report.context, contains('Contesto in uso'));
        },
      );
    });

    // ── DS4 ──────────────────────────────────────────────────────────────

    group('DS4', () {
      var up = false;
      // Whether DS4 stopped generating when the client closed (R9): the
      // overflow test only runs if it did, so a 100 000-token prefill is never
      // left behind.
      var stoppedOnClose = false;

      setUpAll(() async {
        up = await _answers('$_ds4/v1/models');
        if (!up) {
          _log(
            'ds4 skipped: not up at $_ds4 — stop Qwen first (one inference at '
            'a time on the GPU), then ~/ai/scripts/ds4ctl start',
          );
          return;
        }
        // Qwen is stopped for DS4 to run: no slots to look at, only the agent.
        await _requireNoAgentRun();
      });

      void needDs4() {
        if (!up) {
          markTestSkipped(
            'DS4 is not up: ~/ai/scripts/ds4ctl start (with Qwen stopped)',
          );
        }
      }

      test(
        '«Spento» really turns the reasoning off',
        timeout: const Timeout(Duration(minutes: 8)),
        () async {
          needDs4();
          if (!up) return;
          Future<(_Reply, Map<dynamic, dynamic>)> ask(ThinkingMode mode) async {
            final params = ModelParams(
              use: ModelUse.agentStep,
              thinking: mode,
              answerTokens: const TokenLimit.limited(64),
              thinkingTokens: const TokenLimit.limited(64),
            );
            final body = _bodyFor(
              params,
              Dialect.ds4,
              model: _ds4Model,
              prompt: 'Quanto fa 17 per 23? Rispondi con il solo numero.',
            );
            final reply = await _post(
              '$_ds4/v1/chat/completions',
              body,
              timeout: const Duration(minutes: 7),
            );
            final choice =
                ((reply.map['choices'] as List?)?.first as Map?) ?? {};
            return (reply, (choice['message'] as Map?) ?? {});
          }

          final (offReply, off) = await ask(ThinkingMode.off);
          final (onReply, on) = await ask(ThinkingMode.on);
          _log(
            'ds4 off: $offReply reasoning_chars='
            '${'${off['reasoning_content'] ?? ''}'.length} '
            'content="${off['content']}"',
          );
          _log(
            'ds4 on: $onReply reasoning_chars='
            '${'${on['reasoning_content'] ?? ''}'.length} '
            'content="${on['content']}"',
          );
          expect(offReply.status, 200, reason: offReply.body);
          expect(
            '${off['reasoning_content'] ?? ''}',
            isEmpty,
            reason: 'reasoning_effort:none + think:false did not turn it off',
          );
        },
      );

      test(
        'does it stop generating when the client closes? (R9)',
        timeout: const Timeout(Duration(minutes: 8)),
        () async {
          needDs4();
          if (!up) return;
          const params = ModelParams(
            use: ModelUse.agentStep,
            thinking: ThinkingMode.off,
            answerTokens: TokenLimit.limited(400),
          );
          final body = _bodyFor(
            params,
            Dialect.ds4,
            model: _ds4Model,
            prompt: 'Scrivi un racconto lungo sulla storia di un faro.',
            stream: true,
          );
          final first = await _stream(
            '$_ds4/v1/chat/completions',
            body,
            abortAfter: const Duration(seconds: 3),
            timeout: const Duration(minutes: 7),
          );
          _log(
            'ds4 close: streamed ${first.chunks.length} chunks, aborted='
            '${first.aborted} after ${first.took.inMilliseconds} ms',
          );
          // The next request: if DS4 went on generating the other 400 tokens
          // (≈ 3 min at 2.4 tok/s) this one waits for them.
          final next = await _post('$_ds4/v1/chat/completions', {
            'model': _ds4Model,
            'messages': [
              {'role': 'user', 'content': 'ok'},
            ],
            'stream': false,
            'max_tokens': 1,
          }, timeout: const Duration(minutes: 7));
          stoppedOnClose = next.took < const Duration(seconds: 45);
          _log(
            'ds4 close: the request after it took ${next.took.inMilliseconds} ms '
            '=> ${stoppedOnClose ? 'it STOPPED when the client closed' : 'it KEPT generating: the time limit, the repetition guard and Ferma leave the GPU busy'}',
          );
          expect(first.aborted, isTrue);
        },
      );

      test(
        'a JSON null: what DS4 does with it',
        timeout: const Timeout(Duration(minutes: 5)),
        () async {
          needDs4();
          if (!up) return;
          final reply = await _post('$_ds4/v1/chat/completions', {
            'model': _ds4Model,
            'messages': [
              {'role': 'user', 'content': 'ok'},
            ],
            'stream': false,
            'max_tokens': 1,
            'temperature': null,
          }, timeout: const Duration(minutes: 4));
          final head = reply.body.length > 300
              ? reply.body.substring(0, 300)
              : reply.body;
          _log('ds4 temperature:null $reply body="$head"');
        },
      );

      test(
        'an overflow: the body of «Prompt has …»',
        timeout: const Timeout(Duration(minutes: 5)),
        () async {
          needDs4();
          if (!up) return;
          if (!stoppedOnClose) {
            markTestSkipped(
              'DS4 did not stop when the client closed: a prompt past its '
              'context could leave a very long prefill behind',
            );
            return;
          }
          final reply = await _post('$_ds4/v1/chat/completions', {
            'model': _ds4Model,
            'messages': [
              {'role': 'user', 'content': _flood(300000)},
            ],
            'stream': false,
            'max_tokens': 1,
          }, timeout: const Duration(seconds: 60));
          _keep('overflow_ds4.json', reply.body);
          final verdict = classifyRejection(
            status: reply.status,
            body: reply.body,
            sent: const {},
          );
          _log(
            'ds4 overflow $reply verdict=$verdict '
            'body="${reply.body.substring(0, reply.body.length.clamp(0, 300))}"',
          );
          expect(reply.status, 400);
          expect(verdict, isA<ContextOverflow>());
        },
      );

      test(
        '«Prova» end to end on DS4',
        timeout: const Timeout(Duration(minutes: 8)),
        () async {
          needDs4();
          if (!up) return;
          const params = ModelParams(
            use: ModelUse.agentStep,
            thinking: ThinkingMode.off,
            answerTokens: TokenLimit.limited(8192),
            temperature: 0.7,
          );
          final report = await ParamProbe(http: DioProbeHttp()).run(
            params,
            Dialect.ds4,
            url: _ds4,
            model: _ds4Model,
            gate: _FreeGate(),
          );
          _log(
            'probe ds4 status=${report.status} tokens=${report.completionTokens} '
            'finish=${report.finishReason} length="${report.length}" '
            'reasoning="${report.reasoning}" params="${report.paramsVerdict}"',
          );
          expect(report.status, 200, reason: report.error);
        },
      );
    });

    // ── The panel, end to end ────────────────────────────────────────────

    group('the «Prova sul motore» panel on a real engine', () {
      testWidgets(
        'Qwen: the rows come back ✓, the cap and the reasoning budget '
        'are respected',
        (tester) async {
          await tester.runAsync(_requireFreeGpu);
          await _runPanelProbe(
            tester,
            const ExtendedAppSettings(aiBackendPreset: 'llamacpp'),
            'Qwen',
            within: const Duration(minutes: 2),
          );
          final summary = _panelText(tester, 'probe-summary');
          final length = _panelText(tester, 'probe-length');
          final reasoning = _panelText(tester, 'probe-reasoning');
          final params = _panelText(tester, 'probe-params');
          _log('panel qwen summary="$summary"');
          _log('panel qwen length="$length"');
          _log('panel qwen reasoning="$reasoning"');
          _log('panel qwen params="$params"');
          expect(summary, contains('HTTP 200'));
          expect(length, contains('rispettata'));
          expect(params, contains('temperature 0,7 ✓'));
          expect(params, contains('n_predict 16 ✓'));
          expect(params, isNot(contains('✗')));
          expect(find.byKey(const Key('probe-error')), findsNothing);
        },
      );

      testWidgets(
        'Ollama: the context in use and the cap',
        timeout: const Timeout(Duration(minutes: 8)),
        (tester) async {
          if (!(await tester.runAsync(
            () => _answers('$_ollama/api/version'),
          ))!) {
            markTestSkipped('Ollama is not up');
            return;
          }
          await tester.runAsync(_requireFreeGpu);
          try {
            await _runPanelProbe(
              tester,
              ExtendedAppSettings(
                aiBackendPreset: 'ollama',
                ollamaModelName: _ollamaThinks,
              ),
              'Ollama',
              within: const Duration(minutes: 6),
            );
            final summary = _panelText(tester, 'probe-summary');
            final length = _panelText(tester, 'probe-length');
            // The number has a no-break space between thousands.
            final context = _panelText(
              tester,
              'probe-context',
            ).replaceAll('\u00A0', ' ');
            _log('panel ollama summary="$summary"');
            _log('panel ollama length="$length"');
            _log('panel ollama context="$context"');
            expect(summary, contains('HTTP 200'));
            expect(length, contains('rispettata'));
            expect(context, contains('Contesto in uso: 32 768 token'));
          } finally {
            // Leave the machine as found: nothing resident.
            await tester.runAsync(() async {
              await _post('$_ollama/api/generate', {
                'model': _ollamaThinks,
                'keep_alive': 0,
              }, timeout: const Duration(seconds: 30));
            });
          }
        },
      );

      testWidgets(
        'DS4: nothing to read back, and the panel says so',
        timeout: const Timeout(Duration(minutes: 8)),
        (tester) async {
          if (!(await tester.runAsync(() => _answers('$_ds4/v1/models')))!) {
            markTestSkipped(
              'DS4 is not up: ~/ai/scripts/ds4ctl start (with Qwen stopped)',
            );
            return;
          }
          await tester.runAsync(_requireNoAgentRun);
          await _runPanelProbe(
            tester,
            const ExtendedAppSettings(aiBackendPreset: 'ds4'),
            'DS4',
            within: const Duration(minutes: 6),
          );
          final params = _panelText(tester, 'probe-params');
          _log('panel ds4 params="$params"');
          expect(params, contains('non verificabile'));
          expect(params, contains('DS4 non riporta i parametri'));
        },
      );
    });
  });
}
