// The 3D project's flow on a real Windows machine (the windows-build workflow): its
// own Node, npm and paths. Rendering is not covered: the runner has no
// Blender.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../support/sculta_flow_check.dart';

void main() {
  test(
    'the 3D project models its scene',
    checkScultaFlow,
    skip: !Platform.isWindows ? 'only on Windows' : false,
    timeout: const Timeout(Duration(minutes: 3)),
  );
}
