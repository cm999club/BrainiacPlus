import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../../../core/project_recipes/blood_files.dart';
import '../../../core/project_recipes/cinematic_scroll.dart';
import '../../../core/services/bookkeeping_io.dart';
import 'project_skills_service.dart';

/// «Libreria skill»: the most-installed agent skills on skills.sh with an
/// open licence (user's ask of 2026-12-14: «le 25 skill con rating più
/// alto … che abbiano licenza di utilizzo», ranked by installs: their
/// choice on the decision card).
///
/// How the list was made, so it can be redone:
/// - The skills.sh leaderboard on [kSkillLibraryRankedOn] (its home page
///   carries the top 600 with their installs).
/// - Kept, best first, only skills whose repository is on GitHub with an
///   open licence (MIT, Apache-2.0) and whose `SKILL.md` exists at the
///   pinned commit. Left out: sources off GitHub (open.feishu.cn, uizze.sh),
///   the Remotion skills (Remotion's own licence, paid for companies), a
///   Reddit automation skill (posting at scale against the site's terms),
///   the many copies of one «superpowers» set published under different
///   names, a skill that only sets up its author's collection, and one
///   no longer in its repository.
/// - Each skill is pinned: the commit, and the SHA-256 of its `SKILL.md`
///   there. Installing fetches that file from raw.githubusercontent.com,
///   checks the hash, and writes it as `.brainiac/skills/<id>.md`. A skill
///   with more files (references, scripts) gets a note with the link to
///   its folder: BrainiacPlus skills are one file.
const kSkillLibraryRankedOn = '2026-12-14';

class SkillLibraryEntry {
  /// The skill's id on skills.sh, also the name of the file it becomes.
  final String id;
  final String title;

  /// `owner/name` on GitHub.
  final String repo;

  /// The skill's folder in [repo].
  final String path;

  /// The commit the file is read at.
  final String commit;

  /// SHA-256 of `SKILL.md` at [commit], hex.
  final String sha256;

  /// Installs on skills.sh on [kSkillLibraryRankedOn].
  final int installs;
  final String license;

  /// Whether its folder has more than `SKILL.md`.
  final bool moreFiles;

  /// What it does, in Italian and in English (from its own description).
  final String it;
  final String en;

  const SkillLibraryEntry({
    required this.id,
    required this.title,
    required this.repo,
    required this.path,
    required this.commit,
    required this.sha256,
    required this.installs,
    required this.license,
    required this.moreFiles,
    required this.it,
    required this.en,
  });

  String descriptionFor(String languageCode) => languageCode == 'it' ? it : en;

  Uri get rawUri =>
      Uri.https('raw.githubusercontent.com', '/$repo/$commit/$path/SKILL.md');

  /// The skill's folder on GitHub at [commit].
  String get folderUrl => 'https://github.com/$repo/tree/$commit/$path';

  String get pageUrl => 'https://skills.sh/$repo/$id';
}

/// Turns a downloaded `SKILL.md` into a BrainiacPlus skill: its own
/// frontmatter (only `description`, on one line, the parser reads no YAML),
/// the body untouched, and a closing note with source, licence and, if the
/// skill has other files, where they are.
String skillFromLibrary(SkillLibraryEntry e, String source) {
  final text = source.replaceAll('\r\n', '\n');
  final lines = text.split('\n');
  var body = text;
  String? description;
  if (lines.isNotEmpty && lines.first.trimRight() == '---') {
    final close = lines.indexWhere((l) => l.trimRight() == '---', 1);
    if (close > 0) {
      description = _yamlDescription(lines.sublist(1, close));
      body = lines.sublist(close + 1).join('\n').trimLeft();
    }
  }
  var desc = (description == null || description.isEmpty) ? e.en : description;
  if (desc.length > 300) desc = '${desc.substring(0, 299)}…';
  final note = StringBuffer()
    ..writeln()
    ..writeln('---')
    ..writeln(
      'Da skills.sh: ${e.repo}, ${e.path} al commit '
      '${e.commit.substring(0, 7)}, licenza ${e.license}.',
    );
  if (e.moreFiles) {
    note.writeln(
      'Questa skill ha altri file (riferimenti, script) che qui non ci '
      'sono: ${e.folderUrl}',
    );
  }
  return '---\ndescription: $desc\n---\n\n${body.trimRight()}\n$note';
}

/// The `description` of a YAML frontmatter: plain, quoted, or folded
/// (`>` / `|`) over the indented lines after it.
String? _yamlDescription(List<String> lines) {
  for (var i = 0; i < lines.length; i++) {
    final l = lines[i];
    if (!l.startsWith('description:')) continue;
    var v = l.substring('description:'.length).trim();
    if (const {'>', '|', '>-', '|-', '>+', '|+'}.contains(v)) {
      final parts = <String>[];
      for (var j = i + 1; j < lines.length; j++) {
        final next = lines[j];
        if (next.isNotEmpty && !next.startsWith(' ')) break;
        if (next.trim().isNotEmpty) parts.add(next.trim());
      }
      v = parts.join(' ');
    } else if (v.length >= 2 &&
        ((v.startsWith('"') && v.endsWith('"')) ||
            (v.startsWith("'") && v.endsWith("'")))) {
      v = v.substring(1, v.length - 1);
    }
    return v.replaceAll(RegExp(r'\s+'), ' ').trim();
  }
  return null;
}

/// Writes BrainiacPlus's own «cinematic scroll» in the project at
/// [projectPath], the skill and the engine beside it: nothing to download.
/// False when a write was refused. The engine goes first: a skill that is
/// there names a file that is there.
bool installCinematicScroll(String projectPath) {
  try {
    final files = cinematicScrollSkillFiles.entries.toList().reversed;
    for (final f in files) {
      writeBookkeepingFile('$projectPath/${f.key}', f.value);
    }
    return true;
  } catch (_) {
    return false;
  }
}

/// Writes Blood's guide in the project at [projectPath]. False when the
/// write was refused.
bool installBloodSkill(String projectPath) {
  try {
    writeBookkeepingFile(
      '$projectPath/.brainiac/skills/$bloodSkillName.md',
      bloodSkill,
    );
    return true;
  } catch (_) {
    return false;
  }
}

enum SkillInstallOutcome {
  installed,

  /// Nothing came back (no network, or GitHub said no).
  offline,

  /// The file is not the one pinned: nothing written.
  hashMismatch,
  writeFailed,
}

/// Fetches [e] and writes it into the project. [fetch] returns the bytes
/// of a URL or null; the app passes an HTTP GET, the tests a map.
Future<SkillInstallOutcome> installLibrarySkill(
  SkillLibraryEntry e, {
  required String projectPath,
  required Future<List<int>?> Function(Uri) fetch,
  ProjectSkillsService service = const ProjectSkillsService(),
}) async {
  final List<int>? bytes;
  try {
    bytes = await fetch(e.rawUri);
  } catch (_) {
    return SkillInstallOutcome.offline;
  }
  if (bytes == null) return SkillInstallOutcome.offline;
  if (sha256.convert(bytes).toString() != e.sha256) {
    return SkillInstallOutcome.hashMismatch;
  }
  final String source;
  try {
    source = utf8.decode(bytes);
  } catch (_) {
    return SkillInstallOutcome.hashMismatch;
  }
  final outcome = service.save(projectPath, e.id, skillFromLibrary(e, source));
  return outcome == SkillSaveOutcome.saved
      ? SkillInstallOutcome.installed
      : SkillInstallOutcome.writeFailed;
}

/// Best first, by installs on skills.sh.
const kSkillLibrary = <SkillLibraryEntry>[
  SkillLibraryEntry(
    id: 'find-skills',
    title: 'Find Skills',
    repo: 'vercel-labs/skills',
    path: 'skills/find-skills',
    commit: '5a6667828c196eb777dd1dc55189464b6f08a333',
    sha256: 'c00eeea0e13e74fe4a9d84ba0a8542205a1b736d65f13134fe1a6647eb14976f',
    installs: 4805637,
    license: 'MIT',
    moreFiles: false,
    it: 'Trova e installa altre skill quando chiedi «c\'è una skill per…».',
    en: 'Helps users discover and install agent skills when they ask questions like "how do I do X", "find a skill for X", "is there a skill that can...",…',
  ),
  SkillLibraryEntry(
    id: 'agent-browser',
    title: 'agent-browser',
    repo: 'vercel-labs/agent-browser',
    path: 'skills/agent-browser',
    commit: 'd0f06133e8e30f699c6ac7d435e4dd04c899beea',
    sha256: '7d46deeb0101e84f8d70fd2e5cd18e3b6017edfb973607ff23e95e22c92ce73e',
    installs: 2033507,
    license: 'Apache-2.0',
    moreFiles: false,
    it: 'Guida il browser dalla riga di comando agent-browser: pagine, moduli, schermate.',
    en: 'Browser automation CLI for AI agents.',
  ),
  SkillLibraryEntry(
    id: 'design-mobile-apps',
    title: 'Design Mobile Apps',
    repo: 'designed-by-ai/skills',
    path: 'skills/design-mobile-apps',
    commit: 'f47b51b1bccec1eb6394709edd0230db0c32863f',
    sha256: '8e6819da7c911ab6eb453d171e01655402ef15ce8a01d0a505673205379f0eed',
    installs: 2002325,
    license: 'MIT',
    moreFiles: true,
    it: 'Disegna schermate di app con Sleek e le porta in React Native o HTML.',
    en: 'Design mobile app screens with Sleek, edit Sleek projects, and implement their designs in React Native or HTML.',
  ),
  SkillLibraryEntry(
    id: 'hyperframes-cli',
    title: 'HyperFrames CLI',
    repo: 'heygen-com/hyperframes',
    path: 'skills/hyperframes-cli',
    commit: 'f3cf3dc210e4e1a250c553be995f83b8e7723a25',
    sha256: '7bdfa9cb3f94dccd3b58138d7f02221970c69e0ff0a26418500068fe56d4ea1b',
    installs: 1932488,
    license: 'Apache-2.0',
    moreFiles: true,
    it: 'La CLI di HyperFrames: crea, controlla, anteprima e render dei video.',
    en: 'HyperFrames CLI - scaffold, check frames, edit timelines, preview, render, share and project history; read JSON and recover from failures.',
  ),
  SkillLibraryEntry(
    id: 'hyperframes',
    title: 'HyperFrames',
    repo: 'heygen-com/hyperframes',
    path: 'skills/hyperframes',
    commit: 'f3cf3dc210e4e1a250c553be995f83b8e7723a25',
    sha256: '9b14221e6cecc29fbaf8a84ca8cf90efd1f560fc0710b40cb5861e1aa6bcfba8',
    installs: 1906091,
    license: 'Apache-2.0',
    moreFiles: true,
    it: 'Video fatti in HTML con HyperFrames: spot, spiegoni, grafici, clip verticali.',
    en: 'Read first to make, edit, animate or render any video with HyperFrames (HTML rendered to video), including launch films, explainers, music videos,…',
  ),
  SkillLibraryEntry(
    id: 'media-use',
    title: 'Media Use',
    repo: 'heygen-com/hyperframes',
    path: 'skills/media-use',
    commit: 'f3cf3dc210e4e1a250c553be995f83b8e7723a25',
    sha256: 'c000156054dfac90cf6f23ca79c30fd50f6392b39675d2a59bc35a9cb76203ad',
    installs: 1807077,
    license: 'Apache-2.0',
    moreFiles: true,
    it: 'Musica, voci, immagini e video per un video HyperFrames, con HeyGen o strumenti locali.',
    en: 'Get or make any media for a HyperFrames video - music, sound effects, images, icons, logos, voiceover, avatar and generated video, transcripts,…',
  ),
  SkillLibraryEntry(
    id: 'grill-me',
    title: 'Grill Me',
    repo: 'mattpocock/skills',
    path: 'skills/productivity/grill-me',
    commit: 'dc4eb4d7e5e8c7a6720fb10d7823984ad11b49bf',
    sha256: 'caaf8b8de1684f96e26b28f3c29189db5c89cce4b73e1c93d86164f66ef88637',
    installs: 1713673,
    license: 'MIT',
    moreFiles: true,
    it: 'Un interrogatorio serrato per affinare un piano o un progetto.',
    en: 'A relentless interview to sharpen a plan or design.',
  ),
  SkillLibraryEntry(
    id: 'hyperframes-registry',
    title: 'HyperFrames Registry',
    repo: 'heygen-com/hyperframes',
    path: 'skills/hyperframes-registry',
    commit: 'f3cf3dc210e4e1a250c553be995f83b8e7723a25',
    sha256: 'dc17b1d44ad2cf992e5ab7e3edb83ce0d7ad847ebc660ec513b0c40e660abf09',
    installs: 1671289,
    license: 'Apache-2.0',
    moreFiles: true,
    it: 'Circa 450 blocchi pronti di HyperFrames: transizioni, titoli, sottotitoli, grafici.',
    en: 'About 450 ready-made HyperFrames blocks and components installed as editable source - transitions, overlays, titles, kinetic type, captions,…',
  ),
  SkillLibraryEntry(
    id: 'grill-with-docs',
    title: 'Grill With Docs',
    repo: 'mattpocock/skills',
    path: 'skills/engineering/grill-with-docs',
    commit: 'dc4eb4d7e5e8c7a6720fb10d7823984ad11b49bf',
    sha256: '7de372c13488f1ee96cc11cd8907b56b6809cc93eef776eeddd37de6b6cbe3fe',
    installs: 1453644,
    license: 'MIT',
    moreFiles: true,
    it: 'L\'interrogatorio sul piano, che intanto scrive ADR e glossario.',
    en: 'A relentless interview to sharpen a plan or design, which also creates docs (ADR\'s and glossary) as we go.',
  ),
  SkillLibraryEntry(
    id: 'improve-codebase-architecture',
    title: 'Improve Codebase Architecture',
    repo: 'mattpocock/skills',
    path: 'skills/engineering/improve-codebase-architecture',
    commit: 'dc4eb4d7e5e8c7a6720fb10d7823984ad11b49bf',
    sha256: '94c7082a62baa44c612e007c2f33d5a2b71a450ee80fe5d137c2bc69ef95fa26',
    installs: 1380516,
    license: 'MIT',
    moreFiles: true,
    it: 'Cerca dove approfondire i moduli del codice e ne fa un rapporto HTML.',
    en: 'Scan a codebase for deepening opportunities, present them as a visual HTML report, then grill through whichever one you pick.',
  ),
  SkillLibraryEntry(
    id: 'tdd',
    title: 'TDD',
    repo: 'mattpocock/skills',
    path: 'skills/engineering/tdd',
    commit: 'dc4eb4d7e5e8c7a6720fb10d7823984ad11b49bf',
    sha256: 'b180fc844c93498d5b159496f6b6a8c70c91fcf758119b3a1d3137d67c3c55de',
    installs: 1356582,
    license: 'MIT',
    moreFiles: true,
    it: 'Sviluppo guidato dai test: rosso, verde, rifattorizza.',
    en: 'Test-driven development.',
  ),
  SkillLibraryEntry(
    id: 'grilling',
    title: 'Grilling',
    repo: 'mattpocock/skills',
    path: 'skills/productivity/grilling',
    commit: 'dc4eb4d7e5e8c7a6720fb10d7823984ad11b49bf',
    sha256: 'f0596f6b01bf15857a2f237f1243cb70e38663d6bf44f13955c83fb0263ca5bb',
    installs: 1277079,
    license: 'MIT',
    moreFiles: true,
    it: 'Mette sotto torchio un\'idea o una decisione, domanda dopo domanda.',
    en: 'Grill the user relentlessly about a plan, decision, or idea.',
  ),
  SkillLibraryEntry(
    id: 'frontend-design',
    title: 'Frontend Design',
    repo: 'anthropics/skills',
    path: 'skills/frontend-design',
    commit: 'c82f95bc9d46711013adb11f692bcd915f559ce0',
    sha256: 'd91970639e9f5c37682ac7ab60094d35f1c7c1f38d731bd56396563aee10c1d3',
    installs: 1251618,
    license: 'Apache-2.0',
    moreFiles: true,
    it: 'Interfacce con un\'identità visiva precisa: direzione estetica, tipografia, scelte nette.',
    en: 'Guidance for distinctive, intentional visual design when building new UI or reshaping an existing one.',
  ),
  SkillLibraryEntry(
    id: 'handoff',
    title: 'Handoff',
    repo: 'mattpocock/skills',
    path: 'skills/productivity/handoff',
    commit: 'dc4eb4d7e5e8c7a6720fb10d7823984ad11b49bf',
    sha256: 'b6976f8159ee2d55c4810f955bbf6e16183c80ffcaff6f9627c0d7b6fa96fb05',
    installs: 1248743,
    license: 'MIT',
    moreFiles: true,
    it: 'Riassume la conversazione in un documento per l\'agente che continua.',
    en: 'Compact the current conversation into a handoff document for another agent to pick up.',
  ),
  SkillLibraryEntry(
    id: 'prototype',
    title: 'Prototype',
    repo: 'mattpocock/skills',
    path: 'skills/engineering/prototype',
    commit: 'dc4eb4d7e5e8c7a6720fb10d7823984ad11b49bf',
    sha256: '04a5df3294f0af9d45607555c356cb80853ae13c6e93cfa5eb7eb8f8e22aff7a',
    installs: 1189525,
    license: 'MIT',
    moreFiles: true,
    it: 'Un prototipo usa e getta per rispondere a una domanda di design.',
    en: 'Build a throwaway prototype to answer a design question.',
  ),
  SkillLibraryEntry(
    id: 'triage',
    title: 'Triage',
    repo: 'mattpocock/skills',
    path: 'skills/engineering/triage',
    commit: 'dc4eb4d7e5e8c7a6720fb10d7823984ad11b49bf',
    sha256: '917b0baf74be583e74f110857ed45df2766617f75c00baf61fd136d7af515edf',
    installs: 1174378,
    license: 'MIT',
    moreFiles: true,
    it: 'Smista issue e PR esterne, le verifica e scrive brief pronti per un agente.',
    en: 'Move issues and external PRs through a state machine of triage roles, categorise, verify, grill if needed, and write agent-ready briefs.',
  ),
  SkillLibraryEntry(
    id: 'domain-modeling',
    title: 'Domain Modeling',
    repo: 'mattpocock/skills',
    path: 'skills/engineering/domain-modeling',
    commit: 'dc4eb4d7e5e8c7a6720fb10d7823984ad11b49bf',
    sha256: 'd0ad21ef16c6d77ef309b24916c4a0fa38f54fed61b9ec07d31e6f26ac967092',
    installs: 1110462,
    license: 'MIT',
    moreFiles: true,
    it: 'Costruisce il modello di dominio del progetto: glossario e ADR.',
    en: 'Build and sharpen a project\'s domain model.',
  ),
  SkillLibraryEntry(
    id: 'codebase-design',
    title: 'Codebase Design',
    repo: 'mattpocock/skills',
    path: 'skills/engineering/codebase-design',
    commit: 'dc4eb4d7e5e8c7a6720fb10d7823984ad11b49bf',
    sha256: '2c20617f87ec8af6a434859f381b2f061a69b530444e74eb39e78bb016a6d1e2',
    installs: 1071046,
    license: 'MIT',
    moreFiles: true,
    it: 'Un lessico comune per progettare moduli profondi e interfacce.',
    en: 'Shared vocabulary for designing deep modules.',
  ),
  SkillLibraryEntry(
    id: 'teach',
    title: 'Teach',
    repo: 'mattpocock/skills',
    path: 'skills/productivity/teach',
    commit: 'dc4eb4d7e5e8c7a6720fb10d7823984ad11b49bf',
    sha256: '550482c2d674b085c9043b87bfdc14a8f2ec453c736119e7fcbb1e9332bffeba',
    installs: 1052593,
    license: 'MIT',
    moreFiles: true,
    it: 'Insegna un concetto o una tecnica nuova dentro il tuo progetto.',
    en: 'Teach the user a new skill or concept, within this workspace.',
  ),
  SkillLibraryEntry(
    id: 'diagnosing-bugs',
    title: 'Diagnosing Bugs',
    repo: 'mattpocock/skills',
    path: 'skills/engineering/diagnosing-bugs',
    commit: 'dc4eb4d7e5e8c7a6720fb10d7823984ad11b49bf',
    sha256: '849198df88cdb65fd0d97236604c1fca7ff2f22d2f705f9724a800d0266b118d',
    installs: 1043038,
    license: 'MIT',
    moreFiles: true,
    it: 'Un ciclo di diagnosi per bug difficili e cali di prestazioni.',
    en: 'Diagnosis loop for hard bugs and performance regressions.',
  ),
  SkillLibraryEntry(
    id: 'code-review',
    title: 'Code Review',
    repo: 'mattpocock/skills',
    path: 'skills/engineering/code-review',
    commit: 'dc4eb4d7e5e8c7a6720fb10d7823984ad11b49bf',
    sha256: '034f9ad06a221478f76139f907727782a4f30514142838136761c7b5446bb06d',
    installs: 1009443,
    license: 'MIT',
    moreFiles: true,
    it: 'Revisione delle modifiche: rispetto delle regole del repository e della specifica.',
    en: 'Review the changes since a fixed point (commit, branch, tag, or merge-base) along two axes: Standards (does the code follow this repo\'s documented…',
  ),
  SkillLibraryEntry(
    id: 'vercel-react-best-practices',
    title: 'React Best Practices',
    repo: 'vercel-labs/agent-skills',
    path: 'skills/react-best-practices',
    commit: '18e8440f8e9eebe072fe1617bf19af957e942a97',
    sha256: '0d00155e1626c715a89a7d006f46b388df2bbe955cf46f67ca05dce49babeec5',
    installs: 987729,
    license: 'MIT',
    moreFiles: true,
    it: 'Le regole di Vercel per prestazioni in React e Next.js.',
    en: 'React and Next.js performance optimization guidelines from Vercel Engineering.',
  ),
  SkillLibraryEntry(
    id: 'web-design-guidelines',
    title: 'Web Design Guidelines',
    repo: 'vercel-labs/agent-skills',
    path: 'skills/web-design-guidelines',
    commit: '18e8440f8e9eebe072fe1617bf19af957e942a97',
    sha256: '360b1240acfffa95e76373db9f837a1f28aba8f6d4c361e3d588be0eaefaa070',
    installs: 980549,
    license: 'MIT',
    moreFiles: true,
    it: 'Controlla un\'interfaccia web: accessibilità, UX, linee guida.',
    en: 'Review UI code for Web Interface Guidelines compliance.',
  ),
  SkillLibraryEntry(
    id: 'implement',
    title: 'Implement',
    repo: 'mattpocock/skills',
    path: 'skills/engineering/implement',
    commit: 'dc4eb4d7e5e8c7a6720fb10d7823984ad11b49bf',
    sha256: '2012221c05eab3e98073ef075d67e1e9b34c2319082c79f9048fac519925727c',
    installs: 971083,
    license: 'MIT',
    moreFiles: true,
    it: 'Realizza un lavoro a partire da una specifica o da ticket.',
    en: 'Implement a piece of work based on a spec or set of tickets.',
  ),
  SkillLibraryEntry(
    id: 'ask-matt',
    title: 'Ask Matt',
    repo: 'mattpocock/skills',
    path: 'skills/engineering/ask-matt',
    commit: 'dc4eb4d7e5e8c7a6720fb10d7823984ad11b49bf',
    sha256: 'e2256c5fe1e7a0e674eb7eb3fb5e0c70462d09cfd6ceb3dbe0afcaecc1cdbfbe',
    installs: 946233,
    license: 'MIT',
    moreFiles: true,
    it: 'Ti dice quale skill della raccolta di Matt Pocock usare.',
    en: 'Ask which skill or flow fits your situation.',
  ),
];
