import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../../core/graph/source_changes.dart';
import '../../../core/graph/source_changes_provider.dart';
import '../../../core/services/brand_apply/brand_generator.dart';
import '../../../core/services/brand_apply/generators.dart';
import '../../../core/services/brand_apply/kit_agent_brief.dart';
import '../../../core/services/brand_apply/kit_review_rows.dart';
import '../../../core/services/brand_apply/next_app_dir.dart';
import '../../../core/services/brand_apply/next_stylesheet.dart';
import '../../../core/services/brand_apply/project_file_writer.dart';
import '../../../core/services/brand_apply/project_probe.dart';
import '../../../core/services/logo_raster.dart';
import '../../../core/services/project_manifest.dart';
import '../../../core/services/stack_detector.dart';
import '../../ai_assistant/services/project_identity_service.dart';
import 'project_identity_provider.dart';

/// What «Applica» did, for the snackbar and for the agent's brief.
class KitApplyOutcome {
  /// The project-relative paths written (or removed), in the order they were.
  final List<String> written;

  /// The ones of [written] that were deletions.
  final List<String> removed;

  /// The paths that were not.
  final List<String> failed;

  /// What the user should read: one «percorso: motivo» for each of [failed],
  /// and anything else that did not go as planned (a ledger that could not
  /// be updated).
  final List<String> messages;

  /// What the generators did not do and why, from the plans reviewed.
  final List<String> notes;

  /// The generators whose entry in the identity's ledger was updated.
  final List<String> recorded;

  const KitApplyOutcome({
    this.written = const [],
    this.removed = const [],
    this.failed = const [],
    this.messages = const [],
    this.notes = const [],
    this.recorded = const [],
  });

  /// Every selected file was written.
  bool get ok => failed.isEmpty;
}

/// What the Kit proposes for a project: the identity it planned from, and the
/// proposals of the generators that apply, in review order. The review and the
/// ledger use that identity, not a fresh read of the file.
class KitPlan {
  final ProjectIdentity identity;
  final List<(BrandGenerator, KitProposal)> plans;

  const KitPlan({required this.identity, required this.plans});
}

/// A writer for the project at the given root; the seam tests use to make a
/// folder refuse.
typedef ProjectWriterFactory = ProjectFileWriter Function(String root);

/// Reads the logo of [identity]'s project, decoded; null when it has no PNG
/// or the file cannot be read.
typedef KitLogoLoader =
    Future<RasterLogo?> Function(String projectPath, ProjectIdentity identity);

/// The PNG logo stored under `.brainiac/` for [identity], decoded; null
/// without one, or when the file cannot be read, is over 4 MB or is behind a
/// symbolic link (`readProjectBytes`): the icons are then not made.
Future<RasterLogo?> readProjectLogo(
  String projectPath,
  ProjectIdentity identity,
) async {
  final png = identity.logo?.png;
  if (png == null) return null;
  final bytes = readProjectBytes(projectPath, '.brainiac/$png');
  if (bytes == null) return null;
  try {
    return await LogoRaster.decode(bytes);
  } catch (_) {
    return null;
  }
}

/// Plans the Kit's files for a project and carries out the ones the user has
/// reviewed.
///
/// [plan] asks every generator that applies for its proposal; [apply] writes
/// what was chosen through [ProjectFileWriter] and keeps the identity's
/// ledger (`applied`) honest:
///  - a generator is recorded — `applied[id]` set to the fingerprint of the
///    identity its files were made from — only when every change chosen for
///    it was written; one failure, or nothing chosen, leaves its old entry;
///  - a deletion tied to a file that replaces it (`favicon.ico` and the
///    `icon.png` that takes its place) is done after the writes, and only if
///    that file was written;
///  - every path written is announced to [sourceChanges], so the code map
///    reads the project again.
///
/// One apply at a time: while one runs, another writes nothing and says so.
class BrandApplyController {
  final ProjectIdentityService identities;
  final ProjectWriterFactory writerFor;
  final SourceChanges? sourceChanges;

  /// Called with the project's path after the ledger changed, so whoever
  /// holds the identity reads it again.
  final void Function(String projectPath)? onIdentityChanged;

  /// Called when [busy] changes, so the buttons that start an apply can show
  /// it.
  final void Function(bool busy)? onBusyChanged;

  /// Reads the logo of the project's identity for the generators that make
  /// icons.
  final KitLogoLoader _loadLogo;

  BrandApplyController({
    this.identities = const ProjectIdentityService(),
    this.writerFor = ProjectFileWriter.new,
    this.sourceChanges,
    this.onIdentityChanged,
    this.onBusyChanged,
    KitLogoLoader? loadLogo,
  }) : _loadLogo = loadLogo ?? readProjectLogo;

  bool _applying = false;
  bool _flowing = false;

  /// An apply is running, or a review is open.
  bool get busy => _applying || _flowing;

  void _set({bool? applying, bool? flowing}) {
    final before = busy;
    _applying = applying ?? _applying;
    _flowing = flowing ?? _flowing;
    if (busy != before) onBusyChanged?.call(busy);
  }

  /// Claims the whole flow (planning, review, apply); false when it is
  /// already taken. Pair every true with [end].
  bool tryBegin() {
    if (_flowing) return false;
    _set(flowing: true);
    return true;
  }

  void end() => _set(flowing: false);

  /// What every generator that applies to the project at [projectPath]
  /// proposes, in review order, with the identity it was planned from; null
  /// when the project has no identity.
  Future<KitPlan?> plan(String projectPath) async {
    final identity = identities.load(projectPath);
    if (identity == null) return null;
    final plans = await planBrandGenerators(
      brandGeneratorsFor(projectPath),
      GeneratorInputs(
        identity: identity,
        logo: await _loadLogo(projectPath, identity),
        probe: FileProbe(projectPath),
      ),
    );
    return KitPlan(identity: identity, plans: plans);
  }

  /// Writes the [selected] changes of the project at [projectPath].
  ///
  /// [planned] is the identity the plans were made from: the fingerprints of
  /// the ledger are its, so a project whose identity moved on while the
  /// review was open still shows as out of date. Without it, the identity on
  /// disk now. [notes] ride along into the outcome.
  ///
  /// The ledger entry of a generator moves when every change chosen for it
  /// was written and the review left nothing of it out that matters:
  /// [held] names the generators with a row left out that is not «identico»
  /// (a «salto» file the user keeps, a row they chose not to write), whose
  /// entry keeps its old value; [inSync] the generators with nothing chosen
  /// whose rows are all «identico», whose entry moves though nothing is
  /// written for them.
  ///
  /// [reviewed] names every generator the review had (applicable or not to
  /// what was chosen). When the ledger is written, the entries of the others
  /// are dropped: they are left from a stack the project no longer has (a
  /// recipe swapped), would stay stale for good and would feed the prompt's
  /// Tokens line with a file nobody keeps. Null keeps every entry.
  Future<KitApplyOutcome> apply(
    String projectPath,
    List<(BrandGenerator, List<FileChange>)> selected, {
    List<String> notes = const [],
    ProjectIdentity? planned,
    Set<String> held = const {},
    Set<String> inSync = const {},
    Set<String>? reviewed,
  }) async {
    if (_applying) {
      return KitApplyOutcome(
        messages: const [
          'Un\'applicazione è già in corso: non ho scritto nulla.',
        ],
        notes: notes,
      );
    }
    _set(applying: true);
    try {
      return await _apply(
        projectPath,
        selected,
        notes,
        planned,
        held,
        inSync,
        reviewed,
      );
    } finally {
      _set(applying: false);
    }
  }

  Future<KitApplyOutcome> _apply(
    String projectPath,
    List<(BrandGenerator, List<FileChange>)> selected,
    List<String> notes,
    ProjectIdentity? planned,
    Set<String> held,
    Set<String> inSync,
    Set<String>? reviewed,
  ) async {
    final all = [for (final (_, changes) in selected) ...changes];
    final writer = all.isEmpty ? null : writerFor(projectPath);

    // The writes first, then the deletions: a deletion that goes with a file
    // (favicon.ico and icon.png) waits to see that file written.
    final written = <String>[];
    final removed = <String>[];
    final failed = <String>[];
    final reasons = <String, String>{};
    if (writer != null) {
      final first = await writer.apply([
        for (final c in all)
          if (!c.delete) c,
      ]);
      written.addAll(first.written);
      failed.addAll(first.failed);
      reasons.addAll(first.reasons);
    }

    final deletions = <FileChange>[];
    for (final change in all) {
      if (!change.delete) continue;
      final partner = deletionPartner(change);
      if (partner != null && !written.contains(partner)) {
        failed.add(change.path);
        reasons[change.path] =
            'solo insieme a $partner, che non è stato scritto';
      } else {
        deletions.add(change);
      }
    }
    if (writer != null && deletions.isNotEmpty) {
      final second = await writer.apply(deletions);
      written.addAll(second.written);
      removed.addAll(second.written);
      failed.addAll(second.failed);
      reasons.addAll(second.reasons);
    }

    final messages = [
      for (final path in failed) '$path: ${reasons[path] ?? 'non scritto'}',
    ];

    final announce = sourceChanges;
    if (announce != null) {
      for (final path in written) {
        announce.wroteFile(p.join(projectPath, path));
      }
    }

    final done = written.toSet();
    final complete = <String>[
      for (final (generator, changes) in selected)
        if (changes.isNotEmpty &&
            changes.every((c) => done.contains(c.path)) &&
            !held.contains(generator.id))
          generator.id,
      for (final id in inSync)
        if (!held.contains(id)) id,
    ];
    final recorded = <String>[];
    if (complete.isNotEmpty) {
      final problem = _record(
        projectPath,
        complete,
        planned,
        recorded,
        reviewed: reviewed,
      );
      if (problem != null) messages.add(problem);
    }

    return KitApplyOutcome(
      written: written,
      removed: removed,
      failed: failed,
      messages: messages,
      notes: notes,
      recorded: recorded,
    );
  }

  /// Sets `applied[id]` for each of [ids] in the identity on disk and saves
  /// it — dropping, with [reviewed], the entries of generators the review did
  /// not have; fills [recorded] and returns null, or returns why it could not.
  String? _record(
    String projectPath,
    List<String> ids,
    ProjectIdentity? planned,
    List<String> recorded, {
    Set<String>? reviewed,
  }) {
    final current = identities.load(projectPath);
    if (current == null) {
      return 'identity.json non si legge: non ho aggiornato il registro '
          'delle applicazioni.';
    }
    final from = planned ?? current;
    final updated = current.copyWith(
      applied: {
        for (final entry in current.applied.entries)
          if (reviewed == null || reviewed.contains(entry.key))
            entry.key: entry.value,
        for (final id in ids) id: from.fingerprintFor(id),
      },
    );
    if (!identities.save(projectPath, updated)) {
      return 'Non sono riuscito a scrivere identity.json: il registro delle '
          'applicazioni non è aggiornato.';
    }
    recorded.addAll(ids);
    onIdentityChanged?.call(projectPath);
    return null;
  }

  /// What to ask the agent after an apply: the brief for the stack of the
  /// project at [projectPath], built from the generators in [plans] and what
  /// [outcome] wrote, removed, did not write and noted. Null when nothing
  /// was written (there is nothing of the Kit's to wire yet) or the stack has
  /// nothing to wire.
  ///
  /// The planned paths the brief gets are the ones in the project now: not a
  /// deletion (a leftover `favicon.svg` the review offered to remove, kept or
  /// not, is not the Kit's to link), not a new file the review left unticked.
  /// A Next project's App Router folder is [nextAppDir]'s, as for the
  /// generators and `identityBlock`; its Pages Router folder [nextPagesDir]'s.
  String? briefFor(
    String projectPath, {
    required List<(BrandGenerator, KitProposal)> plans,
    required KitApplyOutcome outcome,
  }) {
    if (outcome.written.isEmpty) return null;
    final identity = identities.load(projectPath);
    if (identity == null) return null;
    final manifest = ProjectManifest.load(projectPath);
    final probe = FileProbe(projectPath);
    final appDir = nextAppDir(probe);
    return kitAgentBrief(
      identity: identity,
      generatorIds: {for (final (g, _) in plans) g.id},
      stackId: manifest?.recipe ?? detectStack(projectPath)?.id,
      written: [
        for (final path in outcome.written)
          if (!outcome.removed.contains(path)) path,
      ],
      removed: outcome.removed,
      failures: [
        for (final message in outcome.messages)
          if (outcome.failed.any((path) => message.startsWith('$path:')))
            message,
      ],
      planned: [
        for (final (_, proposal) in plans)
          for (final change in proposal.changes)
            if (!change.delete && probe.exists(change.path)) change.path,
      ],
      notes: outcome.notes,
      nextAppDir: appDir,
      nextPagesDir: nextPagesDir(probe),
      nextStylesheet: appDir == null
          ? null
          : nextStylesheets(probe, appDir).primary,
    );
  }
}

/// The writer the controller uses; tests swap it for one that refuses.
final brandApplyWriterProvider = Provider<ProjectWriterFactory>(
  (ref) => ProjectFileWriter.new,
);

/// How the logo is read for the icon generators; tests swap it so a widget
/// test does not wait on real file IO.
final brandApplyLogoLoaderProvider = Provider<KitLogoLoader>(
  (ref) => readProjectLogo,
);

/// A flow or an apply is under way: the buttons that start one show it and
/// stay off, so a second click is not silently lost.
final brandApplyBusyProvider = StateProvider<bool>((ref) => false);

/// The Kit's planner and writer, one for the app: its busy flag is what
/// keeps the identity panel and the Kit card from applying at the same time.
final brandApplyControllerProvider = Provider<BrandApplyController>((ref) {
  return BrandApplyController(
    identities: ref.watch(projectIdentityServiceProvider),
    writerFor: ref.watch(brandApplyWriterProvider),
    loadLogo: ref.watch(brandApplyLogoLoaderProvider),
    sourceChanges: ref.watch(sourceChangesProvider),
    onIdentityChanged: (path) => ref.invalidate(projectIdentityProvider(path)),
    onBusyChanged: (busy) =>
        ref.read(brandApplyBusyProvider.notifier).state = busy,
  );
});
