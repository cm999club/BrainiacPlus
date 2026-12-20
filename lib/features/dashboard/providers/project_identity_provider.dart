import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../ai_assistant/services/project_identity_service.dart';

/// The service the identity providers read and write through; tests swap it
/// for one with a fixed clock.
final projectIdentityServiceProvider = Provider<ProjectIdentityService>(
  (ref) => const ProjectIdentityService(),
);

/// A project's identity (`.brainiac/identity.json`), read once when someone
/// starts watching and again only when told: [ProjectIdentityNotifier.reload]
/// or `ref.invalidate` after the project changed on disk, [save] after the
/// Kit wrote it. The argument is the project's absolute path.
///
/// Null state means no identity — or a file that is not one; the notifier's
/// [ProjectIdentityNotifier.isCorrupt] tells those two apart, and
/// [projectIdentityCorruptProvider] is the same answer for a widget to watch.
/// The header, the first-steps card and the panels watch the same state, so
/// a save shows everywhere at once; none of them reads the disk in `build`.
final projectIdentityProvider = NotifierProvider.autoDispose
    .family<ProjectIdentityNotifier, ProjectIdentity?, String>(
      ProjectIdentityNotifier.new,
    );

/// Whether `.brainiac/identity.json` of the project exists and is not an
/// identity, as of the last read: a panel says «illeggibile» instead of
/// showing an empty form that would overwrite it unawares. Changes exactly
/// when [ProjectIdentityNotifier.isCorrupt] does, also when the identity
/// itself stays null (a missing file that turned corrupt, and back).
final projectIdentityCorruptProvider = Provider.autoDispose
    .family<bool, String>((ref, path) {
      ref.watch(projectIdentityProvider(path));
      return ref.watch(projectIdentityProvider(path).notifier).isCorrupt;
    });

/// Why `identity.json` of the project is not an identity, as of the last
/// read ([ProjectIdentityStore.corruptReason]): [ProjectIdentityStore.linkReason]
/// when it, or `.brainiac`, is a symbolic link — which no save can fix —
/// else the file does not parse; null when it is not corrupt.
final projectIdentityCorruptReasonProvider = Provider.autoDispose
    .family<String?, String>((ref, path) {
      ref.watch(projectIdentityProvider(path));
      return ref.watch(projectIdentityProvider(path).notifier).corruptReason;
    });

/// Which part of the path is the symbolic link, when the reason is
/// [ProjectIdentityStore.linkReason] ([ProjectIdentityStore.linkedPart]):
/// `.brainiac` or `.brainiac/identity.json`; null otherwise.
final projectIdentityLinkedPartProvider = Provider.autoDispose
    .family<String?, String>((ref, path) {
      ref.watch(projectIdentityProvider(path));
      return ref.watch(projectIdentityProvider(path).notifier).linkedPart;
    });

class ProjectIdentityNotifier
    extends AutoDisposeFamilyNotifier<ProjectIdentity?, String> {
  String? _reason;
  String? _linkedPart;

  /// The last read changed [corruptReason]. Null to null is no change for
  /// Riverpod, so this is what lets [projectIdentityCorruptProvider] hear it.
  bool _corruptFlipped = false;

  ProjectIdentityService get _service =>
      ref.read(projectIdentityServiceProvider);

  @override
  ProjectIdentity? build(String arg) => _read();

  /// The file exists but is not an identity (as of the last read or save):
  /// a panel says so instead of showing an empty form that would overwrite
  /// it unawares.
  bool get isCorrupt => _reason != null;

  /// Why it is not, when [isCorrupt]: what the store's `corruptReason` says
  /// (a symbolic link, or a file that does not parse).
  String? get corruptReason => _reason;

  /// The link behind a [ProjectIdentityStore.linkReason], by the part of the
  /// path that is one: `.brainiac` or `.brainiac/identity.json`.
  String? get linkedPart => _linkedPart;

  ProjectIdentity? _read() {
    final identity = _service.load(arg);
    final reason = identity == null ? _service.corruptReason(arg) : null;
    final part = reason == ProjectIdentityStore.linkReason
        ? ProjectIdentityStore.linkedPart(arg)
        : null;
    _corruptFlipped = reason != _reason || part != _linkedPart;
    _reason = reason;
    _linkedPart = part;
    return identity;
  }

  @override
  bool updateShouldNotify(ProjectIdentity? previous, ProjectIdentity? next) =>
      _corruptFlipped || super.updateShouldNotify(previous, next);

  /// Reads the file again.
  void reload() => state = _read();

  /// Writes [identity] (stamped by the service) and, only when the file is
  /// there, takes what a reader gets back as the new state. False — and
  /// the state untouched — when it could not be written.
  Future<bool> save(ProjectIdentity identity) async {
    if (!_service.save(arg, identity)) return false;
    state = _read();
    return true;
  }
}
