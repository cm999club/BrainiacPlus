// Instagram on a real Windows machine (the windows-build workflow): the
// key's file, the video read and sent, the page and the chat's tool, on a
// made-up Instagram.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../support/instagram_suite.dart';

void main() => group(
  'Instagram on Windows',
  instagramSuite,
  skip: !Platform.isWindows ? 'only on Windows' : false,
);
