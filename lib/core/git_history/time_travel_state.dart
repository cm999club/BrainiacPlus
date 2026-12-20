/// The state of «Prova questa versione» (spec 2026-11-10 §6.3), kept in
/// `<git dir>/brainiac/time_travel.json`: inside `.git`, so it never ends
/// up in a commit and survives a restart of the app.
library;

import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'git_dir.dart';

const String kTimeTravelFile = 'time_travel.json';

class TimeTravelState {
  const TimeTravelState({
    required this.branch,
    required this.headSha,
    required this.trialSha,
    required this.at,
    this.stashSha,
  });

  /// The branch to go back to.
  final String branch;

  /// Where that branch was when the trial started.
  final String headSha;

  /// The version being tried.
  final String trialSha;

  /// The stash holding the changes that were not saved, if there were any.
  final String? stashSha;
  final DateTime at;

  Map<String, dynamic> toJson() => {
    'branch': branch,
    'headSha': headSha,
    'trialSha': trialSha,
    'stashSha': stashSha,
    'at': at.toIso8601String(),
  };

  factory TimeTravelState.fromJson(Map<String, dynamic> json) =>
      TimeTravelState(
        branch: json['branch'] as String,
        headSha: json['headSha'] as String,
        trialSha: json['trialSha'] as String,
        stashSha: json['stashSha'] as String?,
        at: DateTime.parse(json['at'] as String),
      );
}

/// The state file of the repository whose root is [projectPath], or null
/// when [projectPath] is not a repository root.
String? timeTravelFile(String projectPath) {
  final gitDir = gitDirAt(projectPath);
  return gitDir == null ? null : p.join(brainiacDir(gitDir), kTimeTravelFile);
}

/// The trial in progress for [projectPath], or null. Synchronous and
/// without processes: the agent's tool guard calls it on every tool call.
TimeTravelState? readTimeTravelSync(String projectPath) {
  try {
    final path = timeTravelFile(projectPath);
    if (path == null) return null;
    final f = File(path);
    if (!f.existsSync()) return null;
    return TimeTravelState.fromJson(
      jsonDecode(f.readAsStringSync()) as Map<String, dynamic>,
    );
  } catch (_) {
    return null;
  }
}

const List<String> _months = [
  'gen',
  'feb',
  'mar',
  'apr',
  'mag',
  'giu',
  'lug',
  'ago',
  'set',
  'ott',
  'nov',
  'dic',
];

/// `3 nov, 09:05`: how the history names a moment in its sentences.
String shortMoment(DateTime t) =>
    '${t.day} ${_months[t.month - 1]}, '
    '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
