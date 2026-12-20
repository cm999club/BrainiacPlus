import 'dart:convert';
import 'dart:io';

import '../knowledge/graph_recorder.dart';
import '../models/answer_stats.dart';

/// One model answer in the usage ledger: what it consumed, never what it
/// cost. Prices are applied when shown, so changing the cloud reference
/// recomputes the whole history (see usage_pricing.dart).
class UsageRecord {
  /// When the generation ended.
  final DateTime at;

  /// chat | inline | background — the path that produced it.
  final String source;
  final String? project;
  final String? model;
  final int? promptTokens;
  final int completionTokens;

  /// [completionTokens] counted from streamed chunks, not reported.
  final bool estimated;
  final int durationMs;

  /// GPU energy over the generation window; null when not measurable.
  final double? energyWh;

  const UsageRecord({
    required this.at,
    required this.source,
    this.project,
    this.model,
    this.promptTokens,
    required this.completionTokens,
    this.estimated = false,
    required this.durationMs,
    this.energyWh,
  });

  /// A chat answer. Null when nothing was generated: a ledger row with no
  /// tokens would be a number made up.
  static UsageRecord? fromAnswer(
    AnswerStats stats, {
    required DateTime at,
    String? project,
    double? energyWh,
  }) {
    if (stats.outputTokens <= 0) return null;
    return UsageRecord(
      at: at,
      source: 'chat',
      project: project,
      model: (stats.model?.isEmpty ?? true) ? null : stats.model,
      promptTokens: stats.promptTokens,
      completionTokens: stats.outputTokens,
      estimated: stats.isEstimate,
      durationMs: stats.totalMs,
      energyWh: energyWh,
    );
  }

  /// An agent run (inline, background, team, automation), with its tokens
  /// summed over every model call. Null when the backend reported none.
  static UsageRecord? fromRun(RunMeta meta, {String? model, double? energyWh}) {
    final out = meta.completionTokens;
    if (out == null || out <= 0) return null;
    return UsageRecord(
      at: meta.startedAt.add(Duration(milliseconds: meta.durationMs)),
      source: meta.source,
      project: meta.project,
      model: (model?.isEmpty ?? true) ? null : model,
      promptTokens: meta.promptTokens,
      completionTokens: out,
      durationMs: meta.durationMs,
      energyWh: energyWh,
    );
  }

  Map<String, dynamic> toJson() => {
    'at': at.toIso8601String(),
    'source': source,
    'project': ?project,
    'model': ?model,
    'promptTokens': ?promptTokens,
    'completionTokens': completionTokens,
    if (estimated) 'estimated': true,
    'durationMs': durationMs,
    'energyWh': ?energyWh,
  };

  factory UsageRecord.fromJson(Map<String, dynamic> json) => UsageRecord(
    at: DateTime.parse(json['at'] as String),
    source: json['source'] as String,
    project: json['project'] as String?,
    model: json['model'] as String?,
    promptTokens: json['promptTokens'] as int?,
    completionTokens: json['completionTokens'] as int,
    estimated: json['estimated'] as bool? ?? false,
    durationMs: json['durationMs'] as int,
    energyWh: (json['energyWh'] as num?)?.toDouble(),
  );
}

abstract class UsageLedger {
  Future<void> append(UsageRecord record);
  Future<List<UsageRecord>> readAll();
}

/// One JSON object per line, append-only: a crash mid-write costs at most
/// the line being written, and a corrupt line is skipped, not fatal.
class JsonlUsageLedger implements UsageLedger {
  final Future<File> Function() _file;

  JsonlUsageLedger(this._file);

  @override
  Future<void> append(UsageRecord record) async {
    final file = await _file();
    await file.parent.create(recursive: true);
    await file.writeAsString(
      '${jsonEncode(record.toJson())}\n',
      mode: FileMode.append,
      flush: true,
    );
  }

  @override
  Future<List<UsageRecord>> readAll() async {
    final file = await _file();
    if (!await file.exists()) return const [];
    final records = <UsageRecord>[];
    for (final line in await file.readAsLines()) {
      if (line.trim().isEmpty) continue;
      try {
        records.add(
          UsageRecord.fromJson(jsonDecode(line) as Map<String, dynamic>),
        );
      } catch (_) {
        // A torn or hand-edited line: skip it, keep the rest of the history.
      }
    }
    return records;
  }
}
