import 'dart:convert';
import 'dart:io';

import '../../../core/services/brand_apply/project_probe.dart'
    show safeProjectPath;
import 'skill_catalog.dart';
import 'skill_frontmatter.dart';
import 'project_file_io.dart';

/// One reusable playbook of a project: name (the file's slug) + instructions.
/// [content] is the file as written; [meta] and [body] are its two halves.
class ProjectSkill {
  final String name;
  final String path;
  final String content;
  final SkillMeta meta;
  final String body;

  ProjectSkill._(this.name, this.path, this.content, this.meta, this.body);

  factory ProjectSkill({
    required String name,
    required String path,
    required String content,
  }) {
    final parsed = parseSkillFile(content);
    return ProjectSkill._(name, path, content, parsed.meta, parsed.body);
  }

  /// What the index and the `/` menu show.
  /// A closed frontmatter without a description falls back to the body:
  /// its `key: value` lines are not a description.
  String get description =>
      meta.description ??
      fallbackDescription(identical(meta, SkillMeta.none) ? content : body);
}

/// Reusable, named playbooks stored one-per-file in `.brainiac/skills/`.
/// The full text of a skill only enters the conversation when the user "uses"
/// it (composer prefill); the system prompt carries just a compact index so
/// the model knows what exists. Defensive sync IO like the sibling services.
/// Come è finito un salvataggio di una skill.
enum SkillSaveOutcome {
  saved,

  /// Il nome non produce uno slug utilizzabile (vuoto, o solo simboli).
  nameRefused,

  /// Lo slug andava bene, ma il file non si è potuto scrivere.
  writeFailed,
}

class ProjectSkillsService {
  /// Cap on the injected index — names and one-liners, never full bodies.
  static const int maxIndexChars = 1500;

  const ProjectSkillsService();

  Directory skillsDir(String projectPath) =>
      Directory('$projectPath/.brainiac/skills');

  /// File-safe skill name: lowercase, spaces to dashes, `[a-z0-9._-]` only.
  /// File names derive from THIS, never from free text.
  static String slugify(String name) {
    final lowered = name.trim().toLowerCase().replaceAll(RegExp(r'\s+'), '-');
    return lowered.replaceAll(RegExp(r'[^a-z0-9._-]'), '');
  }

  List<ProjectSkill> list(String projectPath) {
    try {
      final dir = skillsDir(projectPath);
      if (!dir.existsSync()) return const [];
      final skills = <ProjectSkill>[];
      for (final entry in dir.listSync()) {
        if (entry is! File || !entry.path.endsWith('.md')) continue;
        try {
          final name = entry.uri.pathSegments.last;
          final text = readProjectFileText(entry.path);
          if (text == null) continue;
          skills.add(
            ProjectSkill(
              name: name.substring(0, name.length - 3),
              path: entry.path,
              content: text,
            ),
          );
        } catch (_) {
          // Skip one unreadable skill rather than hiding them all.
        }
      }
      skills.sort((a, b) => a.name.compareTo(b.name));
      return skills;
    } catch (_) {
      return const [];
    }
  }

  String? readSkill(String projectPath, String name) {
    final slug = slugify(name);
    if (slug.isEmpty) return null;
    try {
      return readProjectFileText('${skillsDir(projectPath).path}/$slug.md');
    } catch (_) {
      return null;
    }
  }

  /// Saves the skill; false when [name] slugs down to nothing (nothing is
  /// written — the UI shows the refusal instead of inventing a name).
  /// Salva una skill. Il risultato distingue i due modi di non riuscire:
  /// un nome che non produce uno slug è colpa di chi scrive, un errore di
  /// scrittura no — e dirgli «nome non valido» lo manderebbe a correggere
  /// la cosa sbagliata.
  SkillSaveOutcome save(String projectPath, String name, String content) {
    final slug = slugify(name);
    if (slug.isEmpty) return SkillSaveOutcome.nameRefused;
    try {
      writeBookkeepingFile('${skillsDir(projectPath).path}/$slug.md', content);
      return SkillSaveOutcome.saved;
    } catch (_) {
      return SkillSaveOutcome.writeFailed;
    }
  }

  void delete(String projectPath, String name) {
    final slug = slugify(name);
    if (slug.isEmpty) return;
    try {
      final file = File('${skillsDir(projectPath).path}/$slug.md');
      if (file.existsSync()) file.deleteSync();
    } catch (_) {
      // ignore
    }
  }

  static const String skillsIndexHeader =
      'PROJECT SKILLS (load one with the skill tool when it fits; the user '
      'can type /name):';

  /// One line of the index: `- name: description[ — quando: when]`, with
  /// ` (argomenti: a, b)` for the arguments a prompt requires (so the first
  /// `skill` call can carry them) and ` (solo su richiesta)` for skills the
  /// model may not load.
  static String skillIndexLine({
    required String name,
    required String description,
    String? when,
    bool userOnly = false,
    List<String> arguments = const [],
  }) {
    final buf = StringBuffer('- $name: $description');
    if (when != null && when.isNotEmpty) buf.write(' — quando: $when');
    if (arguments.isNotEmpty) {
      buf.write(' (argomenti: ${arguments.join(', ')})');
    }
    if (userOnly) buf.write(' (solo su richiesta)');
    return buf.toString();
  }

  /// Quante skill il telefono riceve in un elenco: il resto non si legge.
  static const int maxPhoneListed = 100;

  /// Il telefono riceve al più questi byte di una skill (con il corpo: 8000
  /// caratteri, con l'elenco: solo la prima riga).
  static const int phoneReadBytesBody = 32768;
  static const int phoneReadBytesHead = 4096;

  /// Le skill per il telefono: il nome **esatto** del file (senza `.md`), i
  /// primi [readBytes] byte del testo, e se il file è più lungo. Mai un link,
  /// mai un file che non sia regolare: un link fuori dal progetto o un
  /// dispositivo non si legge. Una cartella che non è più una cartella, o che
  /// è un link, dà la lista vuota.
  List<SkillHead> headsFor(String projectPath, {required int readBytes}) {
    try {
      final dirPath = safeProjectPath(projectPath, '.brainiac/skills');
      if (dirPath == null) return const [];
      if (FileSystemEntity.typeSync(dirPath, followLinks: false) !=
          FileSystemEntityType.directory) {
        return const [];
      }
      final heads = <SkillHead>[];
      for (final entry in Directory(dirPath).listSync(followLinks: false)) {
        if (heads.length >= maxPhoneListed) break;
        final name = entry.uri.pathSegments.last;
        if (!name.endsWith('.md')) continue;
        if (FileSystemEntity.typeSync(entry.path, followLinks: false) !=
            FileSystemEntityType.file) {
          continue;
        }
        final head = _readHead(entry.path, readBytes);
        if (head == null) continue;
        heads.add(
          SkillHead(
            name: name.substring(0, name.length - 3),
            head: head.$1,
            truncated: head.$2,
          ),
        );
      }
      heads.sort((a, b) => a.name.compareTo(b.name));
      return heads;
    } catch (_) {
      return const [];
    }
  }

  /// La skill con questo nome esatto, come la lista del telefono la mostra: il
  /// nome è quello del file, non uno slug. Null se non c'è o non si può leggere.
  SkillHead? headNamed(String projectPath, String name) {
    for (final h in headsFor(projectPath, readBytes: phoneReadBytesBody)) {
      if (h.name == name) return h;
    }
    return null;
  }

  /// I primi [max] byte del file regolare [path], come testo, e se ce n'erano
  /// di più. Null se non si legge.
  static (String, bool)? _readHead(String path, int max) {
    RandomAccessFile? raf;
    try {
      final length = File(path).lengthSync();
      raf = File(path).openSync();
      final bytes = raf.readSync(length < max ? length : max);
      return (utf8.decode(bytes, allowMalformed: true), length > max);
    } catch (_) {
      return null;
    } finally {
      raf?.closeSync();
    }
  }

  /// Compact index for the system prompt: name + description (frontmatter,
  /// else the first non-empty line). The project's skills alone; the chat
  /// and the agent read [skillCatalogIndexBlock], which adds MCP prompts.
  String skillsIndexBlock(String projectPath) => skillCatalogIndexBlock(
    buildSkillCatalog(project: list(projectPath), prompts: const []),
  );
}

/// Una skill letta per il telefono: nome esatto, primi byte del testo, e se il
/// file continua oltre.
class SkillHead {
  final String name;
  final String head;
  final bool truncated;

  const SkillHead({
    required this.name,
    required this.head,
    required this.truncated,
  });
}
