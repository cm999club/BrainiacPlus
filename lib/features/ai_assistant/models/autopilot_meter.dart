/// How close a background task's round came to the autopilot's ceilings:
/// segments, active minutes, generated tokens and the steps of the current
/// segment, each next to its ceiling. The Scheda draws it as bars.
///
/// Pure Dart. It belongs to one round: the ledger starts over at every
/// resume, as it does today.
library;

class AutopilotMeter {
  final int segments;
  final int maxSegments;

  /// Seconds of real work in this round (the ledger's active time).
  final int activeSeconds;
  final int maxMinutes;

  /// Null: the engine does not report its tokens. Never 0 for «unknown».
  final int? generatedTokens;
  final int maxGeneratedTokens;

  /// Steps of the segment running now.
  final int segmentSteps;
  final int maxSegmentSteps;

  /// When these numbers were read.
  final DateTime at;

  const AutopilotMeter({
    required this.segments,
    required this.maxSegments,
    required this.activeSeconds,
    required this.maxMinutes,
    required this.generatedTokens,
    required this.maxGeneratedTokens,
    required this.segmentSteps,
    required this.maxSegmentSteps,
    required this.at,
  });

  /// One more step in the current segment.
  AutopilotMeter withStep() => AutopilotMeter(
    segments: segments,
    maxSegments: maxSegments,
    activeSeconds: activeSeconds,
    maxMinutes: maxMinutes,
    generatedTokens: generatedTokens,
    maxGeneratedTokens: maxGeneratedTokens,
    segmentSteps: segmentSteps + 1,
    maxSegmentSteps: maxSegmentSteps,
    at: at,
  );

  Map<String, Object?> toJson() => {
    'segments': segments,
    'maxSegments': maxSegments,
    'activeSeconds': activeSeconds,
    'maxMinutes': maxMinutes,
    'generatedTokens': ?generatedTokens,
    'maxGeneratedTokens': maxGeneratedTokens,
    'segmentSteps': segmentSteps,
    'maxSegmentSteps': maxSegmentSteps,
    'at': at.toUtc().toIso8601String(),
  };

  /// Null for anything that is not a meter this build can read: a meter is
  /// worked out again at every round, so one that does not read is just
  /// not shown.
  static AutopilotMeter? fromJson(Object? json) {
    if (json is! Map) return null;
    int? n(String key) {
      final v = json[key];
      return v is num ? v.toInt() : null;
    }

    final rawAt = json['at'];
    final at = rawAt is String ? DateTime.tryParse(rawAt) : null;
    final segments = n('segments'), maxSegments = n('maxSegments');
    final active = n('activeSeconds'), maxMinutes = n('maxMinutes');
    final maxTokens = n('maxGeneratedTokens');
    final steps = n('segmentSteps'), maxSteps = n('maxSegmentSteps');
    if (at == null ||
        segments == null ||
        maxSegments == null ||
        active == null ||
        maxMinutes == null ||
        maxTokens == null ||
        steps == null ||
        maxSteps == null) {
      return null;
    }
    return AutopilotMeter(
      segments: segments,
      maxSegments: maxSegments,
      activeSeconds: active,
      maxMinutes: maxMinutes,
      generatedTokens: n('generatedTokens'),
      maxGeneratedTokens: maxTokens,
      segmentSteps: steps,
      maxSegmentSteps: maxSteps,
      at: at.toUtc(),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is AutopilotMeter &&
      other.segments == segments &&
      other.maxSegments == maxSegments &&
      other.activeSeconds == activeSeconds &&
      other.maxMinutes == maxMinutes &&
      other.generatedTokens == generatedTokens &&
      other.maxGeneratedTokens == maxGeneratedTokens &&
      other.segmentSteps == segmentSteps &&
      other.maxSegmentSteps == maxSegmentSteps &&
      other.at.isAtSameMomentAs(at);

  @override
  int get hashCode => Object.hash(
    segments,
    maxSegments,
    activeSeconds,
    maxMinutes,
    generatedTokens,
    maxGeneratedTokens,
    segmentSteps,
    maxSegmentSteps,
    at.millisecondsSinceEpoch,
  );

  @override
  String toString() => 'AutopilotMeter(${toJson()})';
}
