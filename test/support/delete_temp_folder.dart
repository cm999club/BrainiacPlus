import 'dart:io';

/// Deletes a test's temporary [folder].
///
/// On Windows a file still open cannot be deleted, and a picture on screen
/// may still be reading its own when the test ends: Flutter closes it a moment
/// later, or never once the test's clock has stopped. There a folder that
/// does not go is left to the system's temporary files; elsewhere a failure
/// stays a failure.
Future<void> deleteTempFolder(Directory folder) async {
  for (var tries = 0; ; tries++) {
    try {
      return folder.deleteSync(recursive: true);
    } on FileSystemException catch (e) {
      const sharingViolation = 32;
      if (!Platform.isWindows || e.osError?.errorCode != sharingViolation) {
        rethrow;
      }
      if (tries == 10) return;
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
  }
}
