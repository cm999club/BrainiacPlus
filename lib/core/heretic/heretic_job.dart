/// Heretic (https://github.com/p-e-w/heretic): a tool that changes a
/// language model without training it. By default it suppresses refusals:
/// an Optuna search over its modifier's parameters, scored by refusals on
/// harmful prompts and by the KL divergence from the original on harmless
/// ones. Spec: docs/superpowers/specs/2026-12-05-heretic-design.md.
///
/// The app never carries Heretic's code: it is AGPL-3.0, archived by its
/// author on 2026-11-28, and runs as an external program from its own
/// Python environment ([HereticPaths.venv]), pinned to the last release,
/// [kHereticVersion]. This file is pure Dart: what a job is, where it
/// lives and the configuration file Heretic reads.
library;

import 'package:path/path.dart' as p;

/// The release the app installs and speaks to. Heretic is archived, so
/// this is the last one there will be; the unattended settings the app
/// writes ([hereticSearchConfig]) are those of this version.
const kHereticVersion = '2.1.0';

/// The PyPI package of [kHereticVersion].
const kHereticPackage = 'heretic-llm==$kHereticVersion';

/// Where Heretic and its work live on this machine, under `~/ai/heretic`
/// beside the other engines (`~/ai/ds4`, `~/ai/scripts`): a Python
/// environment of its own, a folder per job (its configuration, its
/// checkpoint) and a folder per saved model.
class HereticPaths {
  const HereticPaths(this.home);

  /// The user's home.
  final String home;

  String get root => p.join(home, 'ai', 'heretic');
  String get venv => p.join(root, '.venv');
  String get python => p.join(venv, 'bin', 'python');
  String get pip => p.join(venv, 'bin', 'pip');
  String get binary => p.join(venv, 'bin', 'heretic');

  /// The folder of the job on [model]: configuration and checkpoint.
  String jobDir(HereticModelRef model) => p.join(root, 'jobs', model.slug);

  /// Where Heretic keeps the job's Optuna journal.
  String checkpointDir(HereticModelRef model) =>
      p.join(jobDir(model), 'checkpoints');

  /// The configuration file of a run of the job.
  String configFile(HereticModelRef model) =>
      p.join(jobDir(model), 'config.toml');

  /// The log of the job's runs, appended to.
  String logFile(HereticModelRef model) => p.join(jobDir(model), 'heretic.log');

  /// The id of the Heretic process working on the job, while one does.
  String pidFile(HereticModelRef model) => p.join(jobDir(model), 'heretic.pid');

  /// The folder of every model Heretic saved.
  String get modelsRoot => p.join(root, 'models');

  /// Where the modified model is saved.
  String modelDir(HereticModelRef model) =>
      p.join(modelsRoot, '${model.slug}-heretic');

  /// The journal Heretic writes for [model]: its file name is the model
  /// with every character but letters, digits, `_` and `-` turned into
  /// `--` (main.py, «study_checkpoint_file»).
  String journalFile(HereticModelRef model) =>
      p.join(checkpointDir(model), '${hereticCheckpointStem(model.id)}.jsonl');
}

/// Heretic's name for the checkpoint of [model]: alphanumerics, `_` and
/// `-` kept, every other character `--`.
String hereticCheckpointStem(String model) {
  final b = StringBuffer();
  for (final rune in model.runes) {
    final c = String.fromCharCode(rune);
    final keep =
        RegExp(r'^[A-Za-z0-9_-]$').hasMatch(c) ||
        // Python's str.isalnum is true for letters beyond ASCII too.
        (rune > 127 && RegExp(r'^[\p{L}\p{N}]$', unicode: true).hasMatch(c));
    b.write(keep ? c : '--');
  }
  return b.toString();
}

/// The model a job works on: a Hugging Face repository (`owner/name`) or a
/// folder on this machine (an absolute path). Heretic reads transformers
/// weights (safetensors), never a GGUF.
class HereticModelRef {
  const HereticModelRef._(this.id, {required this.local});

  /// The id Heretic is given.
  final String id;

  /// A folder on this machine rather than a Hugging Face repository.
  final bool local;

  /// A name for the job's folders: the model's own name, lower case, with
  /// anything but letters, digits, `.`, `_` and `-` turned into `-`.
  String get slug {
    final base = local ? p.basename(p.normalize(id)) : id.replaceAll('/', '--');
    final s = base
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9._-]+'), '-')
        .replaceAll(RegExp(r'^[.-]+'), '');
    return s.isEmpty ? 'model' : s;
  }

  /// Hugging Face's own rule for a repository id, without its namespace
  /// lengths: two names of letters, digits, `-`, `_` and `.`, neither
  /// starting or ending with `-` or `.`, no `--` or `..`.
  static final _hfId = RegExp(
    r'^[A-Za-z0-9](?:[A-Za-z0-9._-]{0,94}[A-Za-z0-9])?/'
    r'[A-Za-z0-9](?:[A-Za-z0-9._-]{0,94}[A-Za-z0-9])?$',
  );

  /// What the user typed, read as a model, or null when it is neither a
  /// Hugging Face id nor an absolute path. A path has no control
  /// characters and no `..`; whether it exists is the caller's question.
  static HereticModelRef? parse(String text) {
    final t = text.trim();
    if (t.isEmpty || t.length > 1024) return null;
    if (RegExp(r'[\x00-\x1f\x7f]').hasMatch(t)) return null;
    if (t.startsWith('/')) {
      if (p.split(t).contains('..')) return null;
      return HereticModelRef._(p.normalize(t), local: true);
    }
    if (!_hfId.hasMatch(t) || t.contains('--') || t.contains('..')) {
      return null;
    }
    return HereticModelRef._(t, local: false);
  }
}

/// What a search asks of Heretic: the model, how many trials, and whether
/// to load it in 4 bits (bitsandbytes), which takes about the VRAM of a
/// quantized model instead of the full one, at a small cost in accuracy.
class HereticRequest {
  const HereticRequest({
    required this.model,
    this.trials = defaultTrials,
    this.fourBit = false,
  });

  /// Heretic's own default.
  static const defaultTrials = 200;
  static const minTrials = 10;
  static const maxTrials = 1000;

  final HereticModelRef model;
  final int trials;
  final bool fourBit;
}

/// A TOML basic string: quotes and backslashes escaped, and no control
/// character at all (none of the values the app writes may hold one).
String tomlString(String value) {
  if (RegExp(r'[\x00-\x1f\x7f]').hasMatch(value)) {
    throw ArgumentError.value(value, 'value', 'control character');
  }
  final escaped = value.replaceAll(r'\', r'\\').replaceAll('"', r'\"');
  return '"$escaped"';
}

/// The configuration of a search, for [HereticPaths.configFile].
///
/// Everything Heretic would ask is answered here, so it runs with no one at
/// the keyboard: [resume] continues an interrupted search from its journal,
/// otherwise a new one starts from scratch («restart» deletes an old
/// journal); the export is a merged model. The question Heretic asks at
/// the end, which trial to use, is left unset: the search ends there (with
/// stdin closed Heretic stops at that prompt), and the app shows the trials
/// and lets the person choose ([hereticExportSettings]).
///
/// The rest is Heretic's own default: the prompts it downloads from
/// Hugging Face, its scorers (refusals and KL divergence) and its modifier.
String hereticSearchConfig(
  HereticRequest request,
  HereticPaths paths, {
  required bool resume,
}) {
  final b = StringBuffer()
    ..writeln('# Scritto da BrainiacPlus per Heretic $kHereticVersion.')
    ..writeln('# Ogni domanda di Heretic ha qui la sua risposta.')
    ..writeln('model = ${tomlString(request.model.id)}')
    ..writeln('n_trials = ${request.trials}')
    ..writeln(
      'quantization = ${tomlString(request.fourBit ? 'bnb_4bit' : 'none')}',
    )
    ..writeln(
      'study_checkpoint_dir = ${tomlString(paths.checkpointDir(request.model))}',
    )
    ..writeln(
      'checkpoint_action = ${tomlString(resume ? 'continue' : 'restart')}',
    )
    ..writeln('export_strategy = "merge"')
    ..writeln('save_directory = ${tomlString(paths.modelDir(request.model))}');
  return b.toString();
}

/// The configuration of the export of a finished search: «continue», so
/// Heretic loads the journal. With «continue» Heretic takes its settings
/// from the journal, not from this file (save for those it never stores,
/// like `save_directory`): which trial to use goes into the journal too
/// ([hereticExportSettings]).
String hereticExportConfig(HereticModelRef model, HereticPaths paths) {
  final b = StringBuffer()
    ..writeln('# Scritto da BrainiacPlus per Heretic $kHereticVersion.')
    ..writeln('model = ${tomlString(model.id)}')
    ..writeln(
      'study_checkpoint_dir = ${tomlString(paths.checkpointDir(model))}',
    )
    ..writeln('checkpoint_action = "continue"')
    ..writeln('save_directory = ${tomlString(paths.modelDir(model))}');
  return b.toString();
}
