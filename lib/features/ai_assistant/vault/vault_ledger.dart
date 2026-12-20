import 'dart:convert';
import 'dart:io';

// The usage ledger, read the way the app reads it (F6 spec §4.4, D20).
// Pure Dart: `usage_ledger.dart` reaches Flutter through the recorder, so
// the vault has its own reader of the same lines, and a Flutter test keeps
// the two in step (vault_ledger_compat_test.dart).
//
// The ledger is one per machine, not one per memory (§1.1): the recaps take
// only its chat answers from it; the runs' tokens and energy come from the
// memory.

/// One line of `usage_ledger.jsonl`: one model answer, what it consumed.
/// The fields of the app's `UsageRecord`, with the same rules.
class LedgerRow {
  const LedgerRow({
    required this.at,
    required this.source,
    required this.completionTokens,
    required this.durationMs,
    this.project,
    this.model,
    this.promptTokens,
    this.estimated = false,
    this.energyWh,
  });

  /// When the generation ended.
  final DateTime at;

  /// chat | inline | background.
  final String source;
  final String? project;
  final String? model;
  final int? promptTokens;
  final int completionTokens;
  final bool estimated;
  final int durationMs;
  final double? energyWh;

  /// A chat answer: the only rows a recap counts (§4.4).
  bool get isChat => source == 'chat';
}

/// The row [line] holds, or null for a blank, torn or hand-edited line —
/// exactly the lines the app's reader skips.
LedgerRow? parseLedgerLine(String line) {
  if (line.trim().isEmpty) return null;
  final Object? json;
  try {
    json = jsonDecode(line);
  } on FormatException {
    return null;
  }
  if (json is! Map<String, dynamic>) return null;
  final at = json['at'];
  final source = json['source'];
  final completion = json['completionTokens'];
  final duration = json['durationMs'];
  final project = json['project'];
  final model = json['model'];
  final prompt = json['promptTokens'];
  final estimated = json['estimated'];
  final energy = json['energyWh'];
  if (at is! String ||
      source is! String ||
      completion is! int ||
      duration is! int ||
      project is! String? ||
      model is! String? ||
      prompt is! int? ||
      estimated is! bool? ||
      energy is! num?) {
    return null;
  }
  final when = DateTime.tryParse(at);
  if (when == null) return null;
  return LedgerRow(
    at: when,
    source: source,
    project: project,
    model: model,
    promptTokens: prompt,
    completionTokens: completion,
    estimated: estimated ?? false,
    durationMs: duration,
    energyWh: energy?.toDouble(),
  );
}

/// Every row of the ledger at [path], in order; none when it is not there
/// or cannot be read. Lines that do not read are skipped, as the app skips
/// them.
List<LedgerRow> readLedgerRows(String path) {
  final List<String> lines;
  try {
    lines = utf8
        .decode(File(path).readAsBytesSync(), allowMalformed: true)
        .split('\n');
  } on FileSystemException {
    return const [];
  }
  return [for (final line in lines) ?parseLedgerLine(line)];
}
