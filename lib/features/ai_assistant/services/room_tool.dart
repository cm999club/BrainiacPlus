import 'package:flutter_riverpod/flutter_riverpod.dart';

/// What the `workspace3d` tool reaches: the room the person is looking at
/// in Workspace V.3D. The AI area never imports the room (guard in
/// `test/features/workspace3d/office_guards_test.dart`): the room hands
/// this over through [roomDeskProvider].
abstract interface class RoomDesk {
  /// The room as the model reads it: space, objects, what is left, and how
  /// a proposal is written.
  Future<String> describe();

  /// Sets a proposal aside for the person to review in the room. Nothing
  /// in the room changes. [opsJson] is the model's JSON array of ops,
  /// [model] the engine and model of the run.
  Future<({bool ok, String text})> propose({
    required String opsJson,
    required String rationale,
    required String model,
  });
}

/// The room's desk, when the room exists in this build; null otherwise,
/// and the tool is not offered.
final roomDeskProvider = StateProvider<RoomDesk?>((ref) => null);
