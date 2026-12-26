// The «Database» panel's program on a real Mac machine (the macos-build
// workflow), without Docker. Skipped elsewhere.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../support/supabase_check.dart';

void main() {
  group(
    'on a real Mac machine',
    supabaseCheck,
    skip: Platform.isMacOS ? false : 'Mac only',
  );
}
