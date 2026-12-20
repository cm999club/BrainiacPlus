import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'source_changes.dart';

/// The app's [SourceChanges]: the code editor and the agents say there
/// what they wrote, and a project's sources listen to read again
/// (`projectSourceGraphProvider`). Vive in un file a parte perché
/// `source_changes.dart` resti Dart puro, come lo scanner che usa.
final sourceChangesProvider = Provider<SourceChanges>((ref) => SourceChanges());
