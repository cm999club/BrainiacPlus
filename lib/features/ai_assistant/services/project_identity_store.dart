import 'dart:convert';
import 'dart:io';

import '../../../core/services/bookkeeping_io.dart';
import '../../../core/services/brand_apply/next_app_dir.dart';
import '../../../core/services/brand_apply/project_probe.dart'
    show FileProbe, projectPathHasLink, safeProjectPath;
import '../../../core/theme/contrast_math.dart';
import 'context_audience.dart';
import 'project_identity_model.dart';

/// Reads, writes and describes `.brainiac/identity.json`. Same defensive
/// synchronous IO as ProjectRulesService / ProjectDescriptionService: a read
/// degrades to null or empty, a write answers yes or no, nothing here
/// throws into the UI.
class ProjectIdentityStore {
  /// Cap on [identityBlock], in characters: it rides in every prompt.
  static const int maxBlockChars = 600;

  /// Replaces `DateTime.now` for the stamp [save] writes; tests inject it.
  final DateTime Function()? clock;

  const ProjectIdentityStore({this.clock});

  /// The identity file, relative to the project.
  static const String identityRel = '.brainiac/identity.json';

  /// The logo folder, relative to the project.
  static const String assetsRel = '.brainiac/identity';

  /// What [corruptReason] says of an identity behind a symbolic link.
  static const String linkReason = 'collegamento simbolico';

  /// `<project>/.brainiac/identity.json`: where the file is, for showing and
  /// testing. The store itself reads and writes it only through
  /// [identityPath], which refuses symbolic links.
  File file(String projectPath) => File('$projectPath/$identityRel');

  /// `<project>/.brainiac/identity`: the logo files. Like [file], a place to
  /// show; [assetPath] is the one the store uses.
  Directory assetsDir(String projectPath) =>
      Directory('$projectPath/$assetsRel');

  /// The absolute path of `identity.json`, or null when it must not be
  /// touched: `.brainiac`, or the file itself, is a symbolic link. A link in
  /// a project can point anywhere (git keeps them); reading or writing
  /// through it would leave the project, as the Kit's writer never does.
  String? identityPath(String projectPath) =>
      safeProjectPath(projectPath, identityRel);

  /// The absolute path of `identity/<name>`, or null when it must not be
  /// touched: a symbolic link at `.brainiac`, at `identity/` or at the file.
  String? assetPath(String projectPath, String name) =>
      safeProjectPath(projectPath, '$assetsRel/$name');

  /// The saved identity; null when there is none or the file cannot be
  /// understood (see [isCorrupt] to tell those two apart). A file behind a
  /// symbolic link cannot be understood: it is not read.
  ProjectIdentity? load(String projectPath) {
    try {
      final path = identityPath(projectPath);
      if (path == null) return null;
      // Reads and writes refuse the same set: nothing inside ~/.brainiac.
      if (isOffLimitsToReaders(path)) return null;
      if (FileSystemEntity.typeSync(path, followLinks: false) !=
          FileSystemEntityType.file) {
        return null;
      }
      return ProjectIdentity.tryFromJson(
        jsonDecode(File(path).readAsStringSync()),
      );
    } catch (_) {
      return null;
    }
  }

  /// Why `identity.json` is there but is not an identity the store reads:
  /// [linkReason] when it, or `.brainiac`, is a symbolic link; another short
  /// reason when it is a file that does not parse as one. Null when there is
  /// no file (or a readable identity).
  String? corruptReason(String projectPath) {
    try {
      if (projectPathHasLink(projectPath, identityRel)) return linkReason;
      final path = identityPath(projectPath);
      if (path == null) return null;
      if (FileSystemEntity.typeSync(path, followLinks: false) !=
          FileSystemEntityType.file) {
        return null;
      }
      return load(projectPath) == null ? 'non è un\'identità valida' : null;
    } catch (_) {
      return null;
    }
  }

  /// Which part of the identity's path is the symbolic link behind a
  /// [linkReason]: `.brainiac` (the folder) or `.brainiac/identity.json` (the
  /// file) — the shallowest, which is the one to replace; null when neither
  /// is a link.
  static String? linkedPart(String projectPath) {
    try {
      if (projectPathHasLink(projectPath, '.brainiac')) return '.brainiac';
      if (projectPathHasLink(projectPath, identityRel)) return identityRel;
    } catch (_) {
      // Unreadable: nothing to name.
    }
    return null;
  }

  /// The file exists but is not an identity — it does not parse as one, or it
  /// is behind a symbolic link ([corruptReason] says which): the panel says
  /// so instead of overwriting it, until the user saves.
  bool isCorrupt(String projectPath) => corruptReason(projectPath) != null;

  /// Writes [identity] with `updatedAt` set to now (UTC, whole seconds),
  /// creating `.brainiac/` if needed. False — and nothing written — when the
  /// identity would not read back (a name over the limit…), the folder
  /// cannot be written or the file is behind a symbolic link ([identityPath]),
  /// so the panel never says «Salvato» for a file that is not there.
  ///
  /// The text goes through `writeBookkeepingFile`: written and flushed to a
  /// temporary file of random name beside the file, then renamed over it, so
  /// a write that stops half way — a crash, a full disk — leaves the old
  /// identity as it was (or none, for a first save), never half of the new
  /// one. No fixed staging name exists for a planted link to take. A file
  /// that cannot be written in place (made read-only) is not replaced
  /// either, though a rename would not ask.
  bool save(String projectPath, ProjectIdentity identity) {
    try {
      final now = (clock ?? DateTime.now)().toUtc();
      final stamp = DateTime.utc(
        now.year,
        now.month,
        now.day,
        now.hour,
        now.minute,
        now.second,
      );
      final json = identity.copyWith(updatedAt: stamp).toJson();
      if (ProjectIdentity.tryFromJson(json) == null) return false;
      final path = identityPath(projectPath);
      if (path == null) return false;
      // The helper throws for a read-only file, as writing it in place would.
      writeBookkeepingFile(
        path,
        '${const JsonEncoder.withIndent('  ').convert(json)}\n',
      );
      return true;
    } catch (_) {
      return false;
    }
  }

  /// The file name a logo of [kind] has in `identity/`.
  static String fileNameOf(LogoKind kind) => switch (kind) {
    LogoKind.png => 'logo.png',
    LogoKind.svg => 'logo.svg',
  };

  /// Takes the logo away: with no [kind], both formats; with one, only that
  /// file and its path, size and digest in `identity.json`, the other format
  /// staying. Also clears the `.tmp` and `.bak` files an interrupted save
  /// could have left. True when what was asked for is gone — also for a
  /// project that never had it, whose identity is then not rewritten. False
  /// when the identity file is corrupt (left alone, files kept), a file to
  /// remove is behind a symbolic link (nothing touched, not even the JSON),
  /// or a write or delete fails.
  bool removeLogo(String projectPath, {LogoKind? kind}) {
    try {
      if (isCorrupt(projectPath)) return false;
      final targets = <String>[];
      for (final k in kind == null ? LogoKind.values : [kind]) {
        final name = fileNameOf(k);
        for (final file in [name, '$name.tmp', '$name.bak']) {
          final path = assetPath(projectPath, file);
          if (path == null) return false;
          targets.add(path);
        }
      }
      final identity = load(projectPath);
      final current = identity?.logo;
      if (identity != null && current != null) {
        final next = kind == null ? null : current.without(kind);
        if (next != current &&
            !save(projectPath, identity.copyWith(logo: next))) {
          return false;
        }
      }
      var allGone = true;
      for (final path in targets) {
        allGone = deleteQuietly(File(path)) && allGone;
      }
      return allGone;
    } catch (_) {
      return false;
    }
  }

  /// Puts [bytes] at `identity/<name>` of the project at [projectPath], then
  /// asks [commit] to record it. The old file is not overwritten but renamed
  /// to `.bak` while the new one is written through `writeBookkeepingBytes`
  /// (a private temporary folder, one descriptor, never through a link), so
  /// whatever fails — the write, [commit] answering false — the old file is
  /// renamed back, or the new one removed if there was none, and the answer
  /// is false. False with nothing touched when the target or the backup is
  /// behind a symbolic link ([assetPath]).
  static bool replaceFile(
    String projectPath,
    String name,
    List<int> bytes,
    bool Function() commit,
  ) {
    const store = ProjectIdentityStore();
    final targetPath = store.assetPath(projectPath, name);
    final strayPath = store.assetPath(projectPath, '$name.tmp');
    final backupPath = store.assetPath(projectPath, '$name.bak');
    if (targetPath == null || strayPath == null || backupPath == null) {
      return false;
    }
    final target = File(targetPath);
    final backup = File(backupPath);
    try {
      target.parent.createSync(recursive: true);
    } catch (_) {
      return false;
    }
    // Strays of an earlier crash would be mistaken for ours (the `.tmp` is
    // no longer written, only cleared).
    deleteQuietly(File(strayPath));
    deleteQuietly(backup);
    final hadPrevious = target.existsSync();
    try {
      if (hadPrevious) target.renameSync(backup.path);
      writeBookkeepingBytes(target.path, bytes);
      if (commit()) {
        deleteQuietly(backup);
        return true;
      }
    } catch (_) {
      // Fall through to the way back.
    }
    if (backup.existsSync()) {
      try {
        backup.renameSync(target.path);
      } catch (_) {
        // The new file stays: a logo, if not the one it was.
      }
    } else if (!hadPrevious) {
      deleteQuietly(target);
    }
    return false;
  }

  /// Deletes [file] if it is there; false only when it is still there after.
  static bool deleteQuietly(File file) {
    try {
      if (file.existsSync()) file.deleteSync();
      return true;
    } catch (_) {
      return false;
    }
  }

  /// The identity as the system prompt carries it (Kit spec §9), or an empty
  /// string when the project has none or its file is unreadable. At most
  /// [maxBlockChars] characters: past that the logo, then the fonts, are left
  /// out before anything is cut, and the last resort cuts at a word and ends
  /// in «…».
  ///
  /// A tokens file is named when the ledger holds its generator and the file
  /// is in the project: an entry left from a recipe swap (a Vite entry in a
  /// Flutter app), or a file deleted since, would send the agent to a file
  /// nobody keeps.
  ///
  /// The header says how the identity changes, as [audience] can do it: the
  /// app's chat and agent with `propose_update`, an MCP client — which has no
  /// such tool — by asking the user for the Identità panel. Only the header
  /// differs: it is as long for every reader, so the cap leaves out the same
  /// parts and every reader gets the same body.
  String identityBlock(
    String projectPath, {
    ContextAudience audience = ContextAudience.app,
  }) {
    final id = load(projectPath);
    if (id == null) return '';
    final probe = FileProbe(projectPath);
    final tokens = [
      for (final generator in identityTokenFiles.keys)
        if (id.applied.containsKey(generator))
          if (tokenFileOf(projectPath, generator) case final path?)
            if (probe.exists(path)) path,
    ];
    var block = '';
    for (final drop in const [
      <String>{},
      {'logo'},
      {'logo', 'fonts'},
    ]) {
      block = _compose(id, audience: audience, omit: drop, tokenFiles: tokens);
      if (block.length <= maxBlockChars) return block;
    }
    return _cut(block);
  }

  /// The file the tokens generator [generatorId] writes in the project at
  /// [projectPath], relative to it; null when it writes none (not a tokens
  /// generator, or a Next project on the Pages Router, for which the Kit
  /// generated nothing). Fixed per stack but for Next, whose `brand.css`
  /// sits beside `globals.css` in the App Router folder — `app/` in the root
  /// when the project has no `src/`, the same answer the generator gets.
  static String? tokenFileOf(String projectPath, String generatorId) {
    if (generatorId != 'next.tokens') return identityTokenFiles[generatorId];
    final dir = nextAppDir(FileProbe(projectPath));
    return dir == null ? null : '$dir/brand.css';
  }

  /// How the identity changes, as the reader of [identityBlock] can do it.
  /// Every phrase is 50 characters: a longer one would push its reader's
  /// block over [maxBlockChars] where the app's fits, and the cap would drop
  /// the logo (or the fonts) for that reader alone.
  static String _howToChange(ContextAudience audience) => switch (audience) {
    ContextAudience.app => 'propose changes with propose_update field=identity',
    ContextAudience.mcpClient =>
      'ask the user to edit it in BrainiacPlus › Identità',
  };

  static String _compose(
    ProjectIdentity id, {
    required ContextAudience audience,
    required Set<String> omit,
    required List<String> tokenFiles,
  }) {
    // One line, and no way out of the quotes: the name is the user's (or an
    // agent's proposal), the prompt is the model's.
    String oneLine(String s) =>
        s.replaceAll(RegExp(r'\s+'), ' ').trim().replaceAll('"', "'");

    final b = StringBuffer(
      'PROJECT IDENTITY (user-owned; ${_howToChange(audience)}, '
      'never write .brainiac/identity*): '
      'name "${oneLine(id.name)}"',
    );
    final tagline = oneLine(id.tagline);
    if (tagline.isNotEmpty) b.write(' — "$tagline"');
    b.write('.');

    final onPrimary = prefersWhiteOnRgb(id.primary.rgb) ? 'white' : 'black';
    final named = [
      'primary ${id.primary.hex} (on it: $onPrimary)',
      if (id.secondary != null) 'secondary ${id.secondary!.hex}',
      if (id.accent != null) 'accent ${id.accent!.hex}',
    ];
    String pair(String label, SchemePair p) => switch (id.schemes) {
      ColorSchemes.both => '$label light ${p.light.hex} / dark ${p.dark.hex}',
      ColorSchemes.light => '$label light ${p.light.hex}',
      ColorSchemes.dark => '$label dark ${p.dark.hex}',
    };
    b.write(
      ' Colors: ${named.join(', ')}; ${pair('background', id.background)}; '
      '${pair('surface', id.surface)}; ${pair('text', id.text)}.',
    );
    final schemes = switch (id.schemes) {
      ColorSchemes.both => 'light+dark',
      ColorSchemes.light => 'light only',
      ColorSchemes.dark => 'dark only',
    };
    b.write(' Schemes: $schemes.');

    if (!omit.contains('fonts') && !id.fonts.isEmpty) {
      final f = id.fonts;
      final families = [
        if (f.display != null) 'display ${f.display}',
        if (f.body != null) 'body ${f.body}',
        if (f.mono != null) 'mono ${f.mono}',
      ];
      b.write(' Fonts: ${families.join(', ')}.');
    }
    // Both files when both formats are there: the agent may need either.
    final logo = id.logo;
    final logoPaths = [
      ?logo?.png,
      ?logo?.svg,
    ].map((path) => '.brainiac/$path').join(', ');
    if (!omit.contains('logo') && logoPaths.isNotEmpty) {
      b.write(' Logo: $logoPaths.');
    }

    // [tokenFiles] holds only what the ledger says was written: the agent must
    // not go looking for files that are not there.
    String use(String path) =>
        path.endsWith('.dart') ? 'BrandTokens.*' : 'var(--brand-*)';
    final tokens = [
      for (final path in tokenFiles)
        '$path — use ${use(path)}, never hard-code colours',
    ];
    if (tokens.isNotEmpty) b.write(' Tokens: ${tokens.join('; ')}.');
    return b.toString();
  }

  /// [text] cut to [maxBlockChars] at a word boundary, ending in «…».
  static String _cut(String text) {
    var end = maxBlockChars - 1;
    // Do not split a surrogate pair.
    final last = text.codeUnitAt(end - 1);
    if (last >= 0xD800 && last <= 0xDBFF) end--;
    var space = text.lastIndexOf(' ', end);
    if (space <= 0) space = end;
    return '${text.substring(0, space).trimRight()}…';
  }
}
