// The wide board and the person's own panels on a real Mac (the
// macos-build workflow): the same gestures and files as on Linux.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../features/dashboard/board/board_canvas_widget_test.dart' as board;

void main() => group(
  'the board on Mac',
  board.main,
  skip: !Platform.isMacOS ? 'only on Mac' : false,
);
