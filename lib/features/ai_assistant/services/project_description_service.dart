import 'dart:convert';
import 'dart:io';
import 'project_file_io.dart';

/// What the project generators write as the description when nobody gives
/// one (`flutter create`, `dart create`): not a description, so it must not
/// lead every prompt. Matched exactly, after trimming.
const _templateDescriptions = <String>{
  'A new Flutter project.',
  'A new Flutter package project.',
  'A new Flutter plugin project.',
  'A new Flutter module project.',
  'A sample command-line application.',
  'A starting point for Dart libraries or applications.',
};

/// A YAML block-scalar header (`>`, `|`, `>-`, `|+`, `>2`…): the text is on
/// the following lines, which this one-line reader does not follow.
final _blockScalar = RegExp(r'^[>|][+\-0-9]*$');

/// The description a project's manifest declares: `pubspec.yaml` first, then
/// `package.json`. Trimmed; null when there is no manifest, no description,
/// the manifest cannot be read, or the description is a generator's stock
/// text (see [_templateDescriptions]).
///
/// Detection is by file presence, not by project kind: a Flutter, Dart or
/// Node project answers exactly as before, and anything else that ships one
/// of the two manifests now answers too.
String? manifestDescription(String projectPath) {
  return _pubspecDescription(File('$projectPath/pubspec.yaml')) ??
      _packageJsonDescription(File('$projectPath/package.json'));
}

String? _pubspecDescription(File pubspec) {
  try {
    if (!pubspec.existsSync()) return null;
    for (final line in pubspec.readAsLinesSync()) {
      // The UNtrimmed line: only a top-level key counts, an indented
      // `description:` belongs to some dependency or section.
      final match = RegExp(r'^description:\s*(.+)$').firstMatch(line);
      if (match == null) continue;
      var value = match.group(1)!.trim();
      if (_blockScalar.hasMatch(value)) return null;
      // Strip a single pair of surrounding quotes, if present.
      if (value.length >= 2 &&
          (value.startsWith('"') && value.endsWith('"') ||
              value.startsWith("'") && value.endsWith("'"))) {
        value = value.substring(1, value.length - 1).trim();
      }
      return _real(value);
    }
  } catch (_) {
    // Unreadable manifest: no description, never a crash.
  }
  return null;
}

String? _packageJsonDescription(File packageJson) {
  try {
    if (!packageJson.existsSync()) return null;
    final decoded = jsonDecode(packageJson.readAsStringSync());
    if (decoded is Map<String, dynamic>) {
      final d = decoded['description'];
      if (d is String) return _real(d.trim());
    }
  } catch (_) {
    // Malformed JSON: no description, never a crash.
  }
  return null;
}

/// [value] unless it is empty or a generator's stock text.
String? _real(String value) =>
    value.isEmpty || _templateDescriptions.contains(value) ? null : value;

/// Whether [text] is a generator's stock description (`flutter create`,
/// `dart create`), wherever it was found: the F6 vault counts it as none.
bool isTemplateDescription(String text) =>
    _templateDescriptions.contains(text.trim());

/// A project's resolved description and where it came from.
class ProjectDescription {
  final String text;

  /// True when [text] was borrowed from `pubspec.yaml` / `package.json`
  /// because the project has no `.brainiac/description.md` of its own.
  final bool fromManifest;

  const ProjectDescription({required this.text, required this.fromManifest});
}

/// Resolves, reads and writes a project's description — one or two sentences
/// on what the project IS, injected as the first block of every chat and
/// agent run. Canonical file: `.brainiac/description.md`; the manifest's
/// description is only a fallback so existing projects start with something.
/// Same defensive-sync-IO contract as ProjectRulesService: reads degrade to
/// empty, a write answers yes or no, nothing here ever throws into the UI.
class ProjectDescriptionService {
  /// Cap on the description, in the editor and in the prompt: it is a
  /// description, not a README, and it rides in every prompt.
  static const int maxChars = 1200;

  const ProjectDescriptionService();

  /// The file this project's description is saved to.
  File canonicalFile(String projectPath) =>
      File('$projectPath/.brainiac/description.md');

  /// The canonical file when it exists (even blank: saving an empty text is
  /// how the user clears the description, and the manifest's must not come
  /// back), else the manifest's, else empty.
  ProjectDescription resolve(String projectPath) {
    try {
      final file = canonicalFile(projectPath);
      final text = readProjectFileText(file.path);
      if (text != null) {
        return ProjectDescription(text: text, fromManifest: false);
      }
    } catch (_) {
      // Unreadable — fall back to the manifest.
    }
    final manifest = manifestDescription(projectPath);
    return ProjectDescription(
      text: manifest ?? '',
      fromManifest: manifest != null,
    );
  }

  String read(String projectPath) => resolve(projectPath).text;

  /// Writes [content] to `.brainiac/description.md`, creating the directory
  /// if needed. Says whether the write succeeded, so the panel never shows
  /// «Saved» for a file that was not written.
  bool save(String projectPath, String content) {
    try {
      writeBookkeepingFile(canonicalFile(projectPath).path, content);
      return true;
    } catch (_) {
      return false;
    }
  }

  /// The description formatted for the system prompt, or an empty string when
  /// the project has none. Capped at [maxChars].
  String descriptionBlock(String projectPath) {
    final text = read(projectPath).trim();
    if (text.isEmpty) return '';
    final capped = text.length > maxChars
        ? '${text.substring(0, maxChars)}…'
        : text;
    return 'PROJECT DESCRIPTION: $capped';
  }
}
