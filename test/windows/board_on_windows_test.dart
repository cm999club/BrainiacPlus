// The wide board and the person's own panels on a real Windows (the
// windows-build workflow): the same gestures and files as on Linux.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../features/dashboard/board/board_canvas_widget_test.dart' as board;

void main() => group(
  'the board on Windows',
  board.main,
  skip: !Platform.isWindows ? 'only on Windows' : false,
);
