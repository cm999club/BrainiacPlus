// The «Database» panel's program on a real Windows machine (the windows-build
// workflow), without Docker. Skipped elsewhere.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../support/supabase_check.dart';

void main() {
  group(
    'on a real Windows machine',
    supabaseCheck,
    skip: Platform.isWindows ? false : 'Windows only',
  );
}
