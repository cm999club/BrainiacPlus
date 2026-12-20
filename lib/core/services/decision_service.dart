import 'package:dio/dio.dart';

/// Client for a local "System One" decision engine: Rizzo Flow
/// (`~/ai/rizzo-flow`, `rizzo serve`, native API `POST /v1/decisions`).
///
/// A decision engine does not write text. It reads a `state` (text or JSON)
/// and answers closed questions — yes/no, one of N options, a level on a
/// scale — with a probability for every candidate answer, read from one
/// forward pass of a small local model (~50 ms per decision on a GPU).
///
/// Contract for callers: [decide] returns `null` whenever the engine cannot
/// answer (server off, timeout, error status, malformed body). Every caller
/// keeps a deterministic fallback and uses the engine only to refine it. A
/// classifier may only ADD caution (ask the user, flag for review) — it never
/// relaxes a deterministic block such as CommandGuard or the MCP trust gate.
///
/// Loopback only, like every AI endpoint in this app: the constructor refuses
/// any other host, so the hosted Jev API can never be pointed at by mistake.
class DecisionService {
  static const defaultBaseUrl = 'http://127.0.0.1:8017';

  final String baseUrl;
  final Dio _dio;

  DecisionService({
    this.baseUrl = defaultBaseUrl,
    Duration timeout = const Duration(seconds: 10),
    Dio? dio,
  }) : _dio =
           dio ??
           Dio(
             BaseOptions(
               connectTimeout: const Duration(seconds: 1),
               sendTimeout: timeout,
               receiveTimeout: timeout,
             ),
           ) {
    if (!isLoopbackUrl(baseUrl)) {
      throw ArgumentError.value(
        baseUrl,
        'baseUrl',
        'the decision engine must run on this machine (loopback only)',
      );
    }
  }

  /// True when [url] points at 127.0.0.1, ::1 or localhost.
  static bool isLoopbackUrl(String url) {
    final host = Uri.tryParse(url)?.host;
    return host == '127.0.0.1' || host == 'localhost' || host == '::1';
  }

  /// What the engine says about itself (`GET /health`): which model, on
  /// which device. Null when it does not answer.
  Future<DecisionEngineHealth?> health() async {
    try {
      final response = await _dio.get<Object?>('$baseUrl/health');
      return DecisionEngineHealth.fromJson(response.data);
    } catch (_) {
      return null;
    }
  }

  /// Whether the engine is loaded and ready (`GET /health`).
  Future<bool> isAvailable() async {
    try {
      final response = await _dio.get<Map<String, dynamic>>('$baseUrl/health');
      return response.data?['status'] == 'ready';
    } catch (_) {
      return false;
    }
  }

  /// Asks every question in [questions] about [state] in one request, so the
  /// engine reads the state once and shares it across questions.
  ///
  /// [state] is a string or a JSON-encodable map/list. Returns the answers by
  /// question id, or `null` when the engine could not answer (see class doc).
  Future<Map<String, DecisionAnswer>?> decide({
    required Object state,
    required Map<String, DecisionQuestion> questions,
  }) async {
    // Built outside the try: a malformed question is a programming error
    // and throws, it is not an outage to hide behind null.
    final body = {
      'state': state,
      'questions': {
        for (final entry in questions.entries) entry.key: entry.value.toJson(),
      },
    };
    try {
      final response = await _dio.post<Map<String, dynamic>>(
        '$baseUrl/v1/decisions',
        data: body,
      );
      final answers = response.data?['answers'];
      if (answers is! Map<String, dynamic>) return null;
      final parsed = <String, DecisionAnswer>{};
      for (final id in questions.keys) {
        final raw = answers[id];
        if (raw is! Map<String, dynamic>) return null;
        parsed[id] = DecisionAnswer.fromJson(raw);
      }
      return parsed;
    } catch (_) {
      return null;
    }
  }
}

/// One closed question. [allowAbstain] lets the engine answer "cannot
/// determine" instead of guessing; turn it off only when a forced pick is
/// better than no answer.
sealed class DecisionQuestion {
  final String instructions;
  final bool allowAbstain;

  const DecisionQuestion(this.instructions, {this.allowAbstain = true});

  String get type;

  Map<String, dynamic> toJson() => {
    'type': type,
    'instructions': instructions,
    ..._fields(),
    if (!allowAbstain) 'policy': {'allow_abstain': false},
  };

  Map<String, dynamic> _fields();
}

/// Yes / no. Answer: [DecisionAnswer.boolValue].
class BooleanDecision extends DecisionQuestion {
  final String? trueDescription;
  final String? falseDescription;

  const BooleanDecision(
    super.instructions, {
    this.trueDescription,
    this.falseDescription,
    super.allowAbstain,
  });

  @override
  String get type => 'boolean';

  @override
  Map<String, dynamic> _fields() => {
    if (trueDescription != null) 'true_description': trueDescription,
    if (falseDescription != null) 'false_description': falseDescription,
  };
}

/// One of [options] (id → description). Answer: [DecisionAnswer.choice].
class ChoiceDecision extends DecisionQuestion {
  final Map<String, String> options;

  const ChoiceDecision(super.instructions, this.options, {super.allowAbstain});

  static final _id = RegExp(r'^[a-zA-Z0-9][a-zA-Z0-9_-]{0,63}$');

  @override
  String get type => 'choice';

  @override
  Map<String, dynamic> _fields() {
    if (options.length < 2) {
      throw ArgumentError.value(options, 'options', 'needs at least two');
    }
    for (final id in options.keys) {
      if (!_id.hasMatch(id)) {
        throw ArgumentError.value(id, 'option id', 'letters, digits, _ or -');
      }
    }
    return {
      'options': [
        for (final entry in options.entries)
          {'id': entry.key, 'description': entry.value},
      ],
    };
  }
}

/// A level on an ordered scale, low to high. Answer: [DecisionAnswer.score]
/// (probability-weighted level index) and [DecisionAnswer.normalizedScore].
class ScoreDecision extends DecisionQuestion {
  final List<String> levels;

  const ScoreDecision(super.instructions, this.levels, {super.allowAbstain});

  @override
  String get type => 'score';

  @override
  Map<String, dynamic> _fields() => {'levels': levels};
}

enum DecisionStatus { ok, insufficientEvidence, outOfRange, uncertain, unknown }

/// A typed answer. Probabilities are uncalibrated: compare them with each
/// other or with thresholds tuned on real data, never read them as "chance
/// of being right".
class DecisionAnswer {
  final DecisionStatus status;
  final Map<String, double> probabilities;
  final double topProbability;
  final Object? _value;
  final double? normalizedScore;

  const DecisionAnswer({
    required this.status,
    required this.probabilities,
    required this.topProbability,
    Object? value,
    this.normalizedScore,
  }) : _value = value;

  factory DecisionAnswer.fromJson(Map<String, dynamic> json) {
    final probabilities = {
      for (final entry in (json['probabilities'] as Map).entries)
        entry.key as String: (entry.value as num).toDouble(),
    };
    final uncertainty = json['uncertainty'];
    final top = uncertainty is Map && uncertainty['top_probability'] is num
        ? (uncertainty['top_probability'] as num).toDouble()
        : probabilities.values.fold<double>(0, (a, b) => a > b ? a : b);
    final Object? value = switch (json['type']) {
      'boolean' => json['value'] as bool?,
      'choice' => json['choice'] as String?,
      'score' => (json['score'] as num?)?.toDouble(),
      _ => null,
    };
    return DecisionAnswer(
      status: _status(json['status']),
      probabilities: probabilities,
      topProbability: top,
      value: value,
      normalizedScore: (json['normalized_score'] as num?)?.toDouble(),
    );
  }

  static DecisionStatus _status(Object? raw) => switch (raw) {
    'ok' => DecisionStatus.ok,
    'insufficient_evidence' => DecisionStatus.insufficientEvidence,
    'out_of_range' => DecisionStatus.outOfRange,
    'uncertain' => DecisionStatus.uncertain,
    _ => DecisionStatus.unknown,
  };

  /// The engine committed to an answer (it did not abstain).
  bool get isAccepted => status == DecisionStatus.ok;

  bool? get boolValue => _value is bool ? _value : null;
  String? get choice => _value is String ? _value : null;
  double? get score => _value is double ? _value : null;

  /// Probability of one candidate (`'true'`, an option id, a level index).
  double probabilityOf(String candidate) => probabilities[candidate] ?? 0;
}

/// Rizzo Flow's `/health`, the parts the settings show.
class DecisionEngineHealth {
  final bool ready;

  /// «Spark-X2.5-4B»: the model, without the publisher.
  final String? modelName;
  final String? precision;

  /// `gpu` or `cpu`.
  final String? device;

  /// `vulkan`, `rocm`, `cpu`…
  final String? backend;

  /// The GPU's own name, when it runs on one.
  final String? deviceName;
  final double? loadSeconds;

  const DecisionEngineHealth({
    required this.ready,
    this.modelName,
    this.precision,
    this.device,
    this.backend,
    this.deviceName,
    this.loadSeconds,
  });

  bool get onGpu => device == 'gpu';

  /// «AMD Radeon AI PRO R9700 (Vulkan)», or «CPU».
  String get where {
    if (!onGpu) return 'CPU';
    // The driver's suffix «(RADV GFX1201)» says nothing to the user.
    final name = (deviceName ?? 'GPU').replaceAll(RegExp(r'\s*\(.*\)$'), '');
    final api = switch (backend) {
      'vulkan' => 'Vulkan',
      'rocm' => 'ROCm',
      null => null,
      final other => other,
    };
    return api == null ? name : '$name ($api)';
  }

  /// Lenient: anything that is not a JSON object is no health.
  static DecisionEngineHealth? fromJson(Object? json) {
    if (json is! Map) return null;
    final model = json['model'] is Map ? json['model'] as Map : const {};
    String? str(Object? v) => v is String && v.isNotEmpty ? v : null;
    final source = str(model['source']);
    return DecisionEngineHealth(
      ready: json['status'] == 'ready',
      modelName: source?.split('/').last,
      precision: str(model['precision']),
      device: str(model['device']),
      backend: str(model['backend']),
      deviceName: str(model['device_name']),
      loadSeconds: (model['load_seconds'] as num?)?.toDouble(),
    );
  }
}
