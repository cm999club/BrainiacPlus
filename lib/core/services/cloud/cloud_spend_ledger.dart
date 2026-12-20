/// What the cloud engines really spent, one line per call (spec
/// 2026-11-20-cloud-engine-keys, §6.9): `~/.brainiac/cloud_spend.jsonl`,
/// only its owner's (0600), append-only like the usage ledger. No content
/// of the call ever goes in: when, which project, which model, the tokens
/// and the dollars at list price.
library;

import 'dart:convert';
import 'dart:io';

import 'cloud_engine_store.dart';
import 'cloud_prices.dart';
import 'cloud_provider.dart';
import '../trusted_tools.dart';

class CloudSpendRecord {
  const CloudSpendRecord({
    required this.at,
    required this.project,
    required this.provider,
    required this.model,
    required this.usage,
    required this.usd,
    this.estimated = false,
  });

  /// When the call ended.
  final DateTime at;

  /// The project's key ([CloudEngineStore.keyFor]).
  final String project;

  final CloudProviderId provider;

  /// The model that answered (after a refusal fallback, the fallback's).
  final String model;

  final CloudUsage usage;

  /// Dollars at list price.
  final double usd;

  /// The price or the output was estimated: an unknown model, or a stream
  /// that broke before its usage.
  final bool estimated;

  Map<String, Object?> toJson() => {
    'at': at.toIso8601String(),
    'project': project,
    'provider': provider.name,
    'model': model,
    'usage': usage.toJson(),
    'usd': usd,
    if (estimated) 'estimated': true,
  };

  factory CloudSpendRecord.fromJson(Map<String, dynamic> json) =>
      CloudSpendRecord(
        at: DateTime.parse(json['at'] as String),
        project: json['project'] as String,
        provider: CloudProviderId.values.byName(json['provider'] as String),
        model: json['model'] as String,
        usage: CloudUsage.fromJson(json['usage'] as Map),
        usd: (json['usd'] as num).toDouble(),
        estimated: json['estimated'] as bool? ?? false,
      );
}

abstract class CloudSpendLedger {
  Future<void> append(CloudSpendRecord record);
  Future<List<CloudSpendRecord>> readAll();
}

/// One JSON object per line: a crash mid-write costs at most that line,
/// and a torn line is skipped.
class JsonlCloudSpendLedger implements CloudSpendLedger {
  JsonlCloudSpendLedger(this._file);

  final Future<File> Function() _file;

  @override
  Future<void> append(CloudSpendRecord record) async {
    final file = await _file();
    final fresh = !await file.exists();
    await file.parent.create(recursive: true);
    if (fresh) {
      await file.create();
      await trustedChmod(file.path, '600');
    }
    await file.writeAsString(
      '${jsonEncode(record.toJson())}\n',
      mode: FileMode.append,
      flush: true,
    );
  }

  @override
  Future<List<CloudSpendRecord>> readAll() async {
    final file = await _file();
    if (!await file.exists()) return const [];
    final out = <CloudSpendRecord>[];
    // Bytes, not lines: a crash mid-write can stop inside a multi-byte
    // character, and a strict decoder would lose the whole history.
    final text = utf8.decode(await file.readAsBytes(), allowMalformed: true);
    for (final line in const LineSplitter().convert(text)) {
      if (line.trim().isEmpty) continue;
      try {
        out.add(
          CloudSpendRecord.fromJson(jsonDecode(line) as Map<String, dynamic>),
        );
      } catch (_) {
        // A torn or hand-edited line: the rest of the history stays.
      }
    }
    return out;
  }
}

/// What [projectPath] spent in the local calendar month of [now].
double monthToDateUsd(
  Iterable<CloudSpendRecord> records,
  String projectPath,
  DateTime now,
) {
  final key = CloudEngineStore.keyFor(projectPath);
  final from = DateTime(now.year, now.month);
  final to = startOfNextMonth(now);
  var sum = 0.0;
  for (final r in records) {
    final at = r.at.toLocal();
    if (at.isBefore(from) || !at.isBefore(to)) continue;
    if (CloudEngineStore.keyFor(r.project) != key) continue;
    sum += r.usd;
  }
  return sum;
}

/// The first instant of the month after [now]'s, local time.
DateTime startOfNextMonth(DateTime now) => DateTime(now.year, now.month + 1);

/// `yyyy-MM` of [now].
String monthKey(DateTime now) =>
    '${now.year.toString().padLeft(4, '0')}-'
    '${now.month.toString().padLeft(2, '0')}';

enum BudgetState { ok, warn, capReached }

/// Where [spentUsd] stands against [capUsd]: a warning from
/// [kCloudWarnShare] of it, the cap at it.
BudgetState budgetState({required double spentUsd, required double capUsd}) {
  if (spentUsd >= capUsd) return BudgetState.capReached;
  if (spentUsd >= kCloudWarnShare * capUsd) return BudgetState.warn;
  return BudgetState.ok;
}
