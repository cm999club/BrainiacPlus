// Instagram on a real Mac (the macos-build workflow): the key's file, the
// video read and sent, the page and the chat's tool, on a made-up Instagram.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../support/instagram_suite.dart';

void main() => group(
  'Instagram on Mac',
  instagramSuite,
  skip: !Platform.isMacOS ? 'only on Mac' : false,
);
