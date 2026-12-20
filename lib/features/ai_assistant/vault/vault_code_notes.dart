import 'dart:io';

import 'package:path/path.dart' as p;

import '../../../core/graph/blast_radius.dart';
import '../../../core/graph/source_graph.dart';
import '../../../core/graph/source_graph_scanner.dart';
import '../knowledge/agent_run_info.dart';
import '../knowledge/run_touches.dart';
import '../models/run_tone.dart';
import '../services/outgoing_scrub.dart' show scrubOutgoing;
import '../services/project_description_service.dart';
import '../services/project_memory_service.dart';
import '../services/project_rules_service.dart';
import '../services/project_skills_service.dart';
import 'vault_names.dart';
import 'vault_privacy.dart';
import 'vault_run_note.dart';
import 'vault_text.dart';

// The notes of the files the runs touched and of the projects (F6 spec
// §4.2, §4.3). Pure Dart (D20): the export reads the disk in its isolate
// ([readVaultProjectDisk]) and renders here.
//
// Structure, never content: a file's note has its path, who wrote it, what
// it imports and who imports it, from the app's own scan (`SourceGraph`,
// `BlastIndex`) — never a byte of the file. A project's note has its
// description (written or accepted by the user, scrubbed and neutralised),
// its runs and files, a `file://` link to its memory (the text only behind
// «Memoria dei progetti»), its skills by name and a link to its rules.
// Nothing but what Bases and the graph query goes in the frontmatter: no
// lists of links, the body's links are enough for backlinks and the graph.

/// What the export read of one project's folder, in its isolate (§8.7).
class VaultProjectDisk {
  const VaultProjectDisk({
    required this.exists,
    this.scan,
    this.memoryFile,
    this.memoryText,
    this.rulesFile,
    this.skills = const [],
  });

  /// The folder is there.
  final bool exists;

  /// The app's scan of it, when it was scanned and could be read.
  final SourceGraph? scan;

  /// `.brainiac/memory.md`, absolute, when it exists.
  final String? memoryFile;

  /// Its text: read only with «Memoria dei progetti».
  final String? memoryText;

  /// The project's rules file, absolute, when it has one: a link, never
  /// the text (§11).
  final String? rulesFile;

  /// The names of its skills, sorted: never their text (§11).
  final List<String> skills;
}

/// Reads what the notes need of the project at [path]: whether it is
/// there, its scan when [scan], its memory file (the text only with
/// [memoryText]), its rules file and its skills' names; for the sandbox
/// ([rulesAndSkills] false) only the global memory. Never throws: what
/// cannot be read is left out.
VaultProjectDisk readVaultProjectDisk(
  String path, {
  bool scan = false,
  bool memoryText = false,
  bool rulesAndSkills = true,
}) {
  if (FileSystemEntity.typeSync(path) != FileSystemEntityType.directory) {
    return const VaultProjectDisk(exists: false);
  }
  SourceGraph? graph;
  if (scan) {
    try {
      graph = scanSourceGraphSync(path);
    } on FileSystemException {
      graph = null;
    }
  }
  const memory = ProjectMemoryService();
  final memoryPath = memory.canonicalFile(path).path;
  final hasMemory =
      FileSystemEntity.typeSync(memoryPath) == FileSystemEntityType.file;
  return VaultProjectDisk(
    exists: true,
    scan: graph,
    memoryFile: hasMemory ? memoryPath : null,
    memoryText: hasMemory && memoryText ? memory.read(path) : null,
    rulesFile: rulesAndSkills
        ? const ProjectRulesService().resolve(path).filePath
        : null,
    skills: rulesAndSkills
        ? [for (final s in const ProjectSkillsService().list(path)) s.name]
        : const [],
  );
}

// ── File notes ─────────────────────────────────────────────────────────

/// What a file's note says of it.
class VaultFileNote {
  const VaultFileNote({
    required this.shownPath,
    this.project,
    this.writes = const [],
    this.proposals = const [],
    this.scan,
    this.relativePath,
  });

  /// Its path as the note shows it: relative to its project, `~/…` outside
  /// every project, or as recorded for a legacy one.
  final String shownPath;

  /// Its project's note; null outside every project.
  final VaultRef? project;

  /// The runs' writes of it, in [RunTouches.all]'s order (by when the run
  /// ended): never a proposal.
  final List<RunTouch> writes;

  /// What Plan runs proposed for it.
  final List<RunTouch> proposals;

  /// Its project's scan, when the project was scanned.
  final SourceGraph? scan;

  /// Its path in [scan].
  final String? relativePath;
}

/// The links a note lists at most, then «e altri N» (§12).
const int vaultLinkListMax = 50;

/// What a file is for, as the frontmatter's `genere` says it: a scanned
/// file by its [SourceKind] — one gone from a scanned project by its path's
/// — and one the scan never lists (a `.yaml`) or that was not scanned
/// `altro`.
const Map<SourceKind, String> sourceKindWords = {
  SourceKind.code: 'codice',
  SourceKind.test: 'test',
  SourceKind.doc: 'documento',
  SourceKind.platform: 'piattaforma',
};

/// The word of a file that is not in a scan.
const String otherKindWord = 'altro';

/// The note of one file (§4.2). [run] gives the note of a run by its id,
/// [sibling] the note of another file of the same project by its path
/// there (unlinked when the plan does not write it).
String renderFileNote(
  VaultFileNote file, {
  required VaultRef Function(String runId) run,
  required VaultRef Function(String relativePath) sibling,
  WallClock wallClock = localWallClock,
}) {
  final scan = file.scan;
  final rel = file.relativePath;
  final index = scan == null || rel == null ? null : scan.indexOf(rel);
  final blast = scan == null || index == null ? null : BlastIndex.of(scan);
  final radius = blast == null || !blast.available
      ? null
      : blast.radiusOf(index!);
  // A file the scan would list, and did not, is gone from the folder (F4
  // spec §3.5): its kind is still its path's.
  final gone =
      scan != null &&
      rel != null &&
      index == null &&
      !scan.truncated &&
      sourceScanLists(rel);
  final kind = index != null
      ? sourceKindWords[scan!.kindOf(index)]!
      : gone
      ? sourceKindWords[classifySourcePath(rel, flutter: scan.flutter)]!
      : otherKindWord;

  final runs = <String>[];
  for (final w in file.writes) {
    if (!runs.contains(w.runId)) runs.add(w.runId);
  }
  // The run that ended last wins (F4 D16): the list is by end.
  final last = file.writes.isEmpty ? null : file.writes.last;
  final lastTone = last == null ? null : _toneOf(last);
  final lastEnd = last?.endedAt;

  final head = frontmatter({
    'tipo': 'file',
    'progetto': file.project?.property,
    'percorso': file.shownPath,
    'genere': kind,
    'esecuzioni': runs.length,
    'ultimo_esito': lastTone?.word,
    'ultima_scrittura': lastEnd == null ? null : wallClock(lastEnd),
    'importato_da': radius?.direct,
    'dipendenti': radius?.withinTwo,
    'tags': ['brainiac/file'],
  });

  final blocks = <String>[
    [
      mdText(file.shownPath),
      kind,
      if (file.project case final project?) project.link,
    ].join(' · '),
    if (gone) 'Non c\'è più nella cartella del progetto.',
  ];

  String touchLine(RunTouch t) =>
      '- ${run(t.runId).link} · ${mdText(_toneOf(t).text)}';

  if (file.writes.isNotEmpty) {
    // Most recent first, one line per run.
    final seen = <String>{};
    final lines = [
      for (final t in file.writes.reversed)
        if (seen.add(t.runId)) touchLine(t),
    ];
    blocks.add('## Scritto da\n${_capped(lines, 'altre')}');
  }
  if (file.proposals.isNotEmpty) {
    final seen = <String>{};
    final lines = [
      for (final t in file.proposals.reversed)
        if (seen.add(t.runId)) touchLine(t),
    ];
    blocks.add('## Proposto da (modalità Piano)\n${_capped(lines, 'altre')}');
  }

  if (scan != null && index != null) {
    final imports = <int>[
      for (var a = 0; a < scan.arcCount; a++)
        if (scan.importerOf(a) == index) scan.importedOf(a),
    ];
    if (imports.isNotEmpty) {
      blocks.add(
        '## Importa\n${_capped([for (final i in imports) '- ${sibling(scan.files[i]).link}'], 'altri')}',
      );
    }
    final importers = blast!.importersOf(index);
    if (importers.isNotEmpty) {
      blocks.add(
        '## Importato da\n${_capped([for (final i in importers) '- ${sibling(scan.files[i]).link}'], 'altri')}',
      );
    }
    final libraries = scan.librariesOf(index);
    if (libraries.isNotEmpty) {
      blocks.add(
        '## Librerie\n${_capped([for (final l in libraries) '- ${mdText(scan.libraries[l])}'], 'altre')}',
      );
    }
    if (radius != null && radius.cycleSize > 1) {
      blocks.add('È in un ciclo d\'import di ${radius.cycleSize} file.');
    }
  }

  return '$head\n${blocks.join('\n\n')}\n';
}

RunToneInfo _toneOf(RunTouch t) =>
    runToneOf(verdict: t.verdict, stopCode: t.stopCode, outcome: t.outcome);

/// [lines], at most [vaultLinkListMax] of them, then «- e [others] N».
String _capped(List<String> lines, String others) {
  if (lines.length <= vaultLinkListMax) return lines.join('\n');
  return [
    ...lines.take(vaultLinkListMax),
    '- e $others ${lines.length - vaultLinkListMax}',
  ].join('\n');
}

// ── Project notes ──────────────────────────────────────────────────────

/// What a project's note says of it.
class VaultProjectNote {
  const VaultProjectNote({
    required this.folder,
    this.sandbox = false,
    this.kind,
    this.description,
    this.disk,
    this.runs = const [],
    this.files = const [],
    this.codeInVault = false,
    this.scannedFiles,
    this.board,
  });

  /// Its folder, absolute.
  final String folder;

  /// The agents' sandbox: the global memory, no rules, no skills.
  final bool sandbox;

  /// What it is built with (`ProjectKind.displayName`).
  final String? kind;

  /// What the dashboard shows under its name.
  final String? description;

  /// What the export read of its folder; null when it was not read.
  final VaultProjectDisk? disk;

  /// Its runs, in any order.
  final List<AgentRunInfo> runs;

  /// The notes of the files its runs wrote, in the order to list them.
  final List<VaultRef> files;

  /// Its code layer is in the vault (§12).
  final bool codeInVault;

  /// The files of its last scan, when this export did not scan it (§8.5):
  /// otherwise [disk] has them.
  final int? scannedFiles;

  /// Its board (§6), when it has one.
  final VaultRef? board;
}

/// The first line of a sandbox's note: it has no description of its own.
const String sandboxFirstLine =
    'La cartella dove lavorano gli agenti quando nessun progetto è aperto.';

/// The first line of a project's note without a description.
const String noDescriptionLine =
    'Nessuna descrizione: la scrivi nella pagina del progetto.';

const int _descriptionMax = ProjectDescriptionService.maxChars;
const int _memoryMax = ProjectMemoryService.maxInjectedChars;

/// The note of one project, or of the sandbox (§4.3). [run] gives the
/// note of a run by its id.
String renderProjectNote(
  VaultProjectNote project, {
  required VaultRef Function(String runId) run,
  VaultNoteOptions options = const VaultNoteOptions(),
  WallClock wallClock = localWallClock,
  List<String> known = const [],
}) {
  final disk = project.disk;
  final projectPath = project.folder.isEmpty ? null : project.folder;
  final head = frontmatter({
    'tipo': 'progetto',
    'cartella': project.folder,
    'genere': project.kind,
    'esiste': disk?.exists,
    'esecuzioni': project.runs.length,
    'file_toccati': project.files.length,
    'codice_nel_vault': project.codeInVault,
    'file_scansionati': project.scannedFiles ?? disk?.scan?.fileCount,
    'tags': ['brainiac/progetto'],
  });

  final blocks = <String>[];

  // The first line of the description, as the dashboard's subtitle.
  final raw = project.description?.trim() ?? '';
  final description = raw.isEmpty || isTemplateDescription(raw)
      ? ''
      : scrubbedExcerpt(
          raw,
          _descriptionMax,
          known: known,
          projectPath: projectPath,
        );
  final first = firstLine(description);
  if (project.sandbox) {
    blocks.add(sandboxFirstLine);
  } else {
    blocks.add(first.isEmpty ? noDescriptionLine : mdText(first));
  }
  if (project.board case final board?) blocks.add('Board: ${board.link}');
  if (description.trim() != first) {
    blocks.add('## Descrizione\n${_paragraphs(description)}');
  }

  final runs = project.runs.toList()
    ..sort(
      (a, b) =>
          -compareRunsForNaming(a.startedAt, a.nodeId, b.startedAt, b.nodeId),
    );
  // Undated runs (legacy) after the dated ones, not before.
  final dated = [
    ...runs.where((r) => r.startedAt != null),
    ...runs.where((r) => r.startedAt == null),
  ];
  if (dated.isNotEmpty) {
    final lines = [
      for (final r in dated)
        '- ${run(r.nodeId).link} · ${mdText(runToneOfInfo(r).text)}',
    ];
    blocks.add('## Esecuzioni\n${_capped(lines, 'altre')}');
  }

  if (project.files.isNotEmpty) {
    blocks.add(
      '## File toccati\n${[for (final f in project.files) '- ${f.link}'].join('\n')}',
    );
  }

  if (disk?.memoryFile case final memoryFile?) {
    final section = StringBuffer(
      '## ${project.sandbox ? 'Memoria globale' : 'Memoria del progetto'}\n'
      '${fileLink('.brainiac/memory.md', memoryFile)}',
    );
    final text = disk!.memoryText;
    if (options.projectMemory && text != null && text.trim().isNotEmpty) {
      final lines = _memoryLines(text, known, projectPath);
      if (lines.isNotEmpty) {
        section.write(
          '\n%% brainiac:memoria %%\n${lines.join('\n')}\n%% brainiac:fine %%',
        );
      }
    }
    blocks.add(section.toString());
  }

  if (!project.sandbox) {
    final skills = disk?.skills ?? const <String>[];
    if (skills.isNotEmpty) {
      blocks.add(
        '## Skill\n${[for (final s in skills) '- ${mdText(s)}'].join('\n')}',
      );
    }
    if (disk?.rulesFile case final rules?) {
      final shown = p.isWithin(project.folder, rules)
          ? p.relative(rules, from: project.folder)
          : rules;
      blocks.add('## Regole\n${fileLink(shown, rules)}');
    }
  }

  return '$head\n${blocks.join('\n\n')}\n';
}

/// A Markdown link to a file outside the vault, `file://` and the path
/// percent-encoded, parentheses too so the link cannot end early (§3.4).
String fileLink(String text, String absolutePath) {
  final url = Uri.file(
    absolutePath,
    windows: false,
  ).toString().replaceAll('(', '%28').replaceAll(')', '%29');
  return '[${mdText(text)}]($url)';
}

/// [text]'s lines as Markdown: each neutralised, blank lines kept as the
/// breaks between paragraphs.
String _paragraphs(String text) {
  final out = <String>[];
  var blank = false;
  for (final line in text.split(RegExp(r'\r\n|\n|\r'))) {
    final t = mdText(line);
    if (t.isEmpty) {
      blank = out.isNotEmpty;
      continue;
    }
    if (blank) out.add('');
    blank = false;
    out.add(t);
  }
  return out.join('\n');
}

/// The project's memory as the opt-in shows it: scrubbed (as command
/// lines, which a memory can quote), at most 4,000 characters, one list
/// item per line that is not blank (its own `- ` or `* ` dropped),
/// «… (troncata)» when it was cut.
List<String> _memoryLines(
  String text,
  List<String> known,
  String? projectPath,
) {
  final scrubbed = scrubOutgoing(
    scrubSecrets(text, commandShapes: true),
    known: known,
    projectPath: projectPath,
  );
  final runes = scrubbed.runes.toList();
  final cut = runes.length > _memoryMax;
  final kept = cut ? String.fromCharCodes(runes.take(_memoryMax)) : scrubbed;
  final lines = [
    for (final line in kept.split(RegExp(r'\r\n|\n|\r')))
      if (mdText(line.trim().replaceFirst(RegExp(r'^[-*]\s+'), '')) case final t
          when t.isNotEmpty)
        '- $t',
  ];
  if (cut) lines.add('- … (troncata)');
  return lines;
}
