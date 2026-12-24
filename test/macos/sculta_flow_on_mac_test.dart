// The 3D project's flow on a real macOS machine (the macos-build workflow): its
// own Node, npm and paths. Rendering is not covered: the runner has no
// Blender.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../support/sculta_flow_check.dart';

void main() {
  test(
    'the 3D project models its scene',
    checkScultaFlow,
    skip: !Platform.isMacOS ? 'only on a Mac' : false,
    timeout: const Timeout(Duration(minutes: 3)),
  );
}
