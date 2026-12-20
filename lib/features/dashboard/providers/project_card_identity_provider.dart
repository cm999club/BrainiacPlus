import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../ai_assistant/services/project_identity_service.dart';
import 'project_identity_provider.dart';

/// The identity a project card shows its logo from, read once per path off the
/// build.
///
/// [projectIdentityProvider] reads `identity.json` inside its own `build`, so
/// a card that watched it would read the disk in the frame that builds it.
/// This one reads in a Timer event (`Future(() => …)`): until it lands the
/// value is loading and the card draws the monogram, and a card that watches
/// it never touches the disk in `build`.
///
/// Cached per path and never disposed: read again only when told —
/// `refreshProjects` («Rileggi») invalidates the family, and closing a
/// project's page invalidates that one path (the Kit may have saved there) —
/// never by `rescanProjects`, which runs on every return to the window.
final projectCardIdentityProvider =
    FutureProvider.family<ProjectIdentity?, String>((ref, path) {
      // The service is taken now, not inside the event: an invalidation that
      // disposes this provider before the event runs must not find `ref` dead.
      final service = ref.read(projectIdentityServiceProvider);
      return Future(() => service.load(path));
    });
