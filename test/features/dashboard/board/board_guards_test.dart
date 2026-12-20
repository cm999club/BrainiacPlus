// The board speaks one icon family and one text palette: Lucide from
// AppIcons, and no danger, indigo or violet as the colour of words on glass
// (3.77, 3.18 and 2.49:1). Tile titles read at AA on the tile's own glass.
import 'dart:io';

import 'package:brainiac_plus/core/theme/contrast.dart';
import 'package:brainiac_plus/features/dashboard/board/tile_frame.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/hud_theme.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final files =
      Directory('lib/features/dashboard/board')
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => f.path.endsWith('.dart'))
          .map((f) => f.path)
          .toList()
        ..sort();

  test('the guards see the grid and the tiles', () {
    expect(
      files,
      containsAll([
        'lib/features/dashboard/board/board_grid.dart',
        'lib/features/dashboard/board/tile_frame.dart',
        'lib/features/dashboard/board/tiles/core_tile.dart',
      ]),
    );
  });

  group('board files use AppIcons (Lucide)', () {
    // «AppIcons.» does not match: there is no word boundary inside it.
    final material = RegExp(r'\bIcons\.');
    for (final path in files) {
      test(path, () {
        final hits = [
          for (final (i, line) in File(path).readAsLinesSync().indexed)
            if (material.hasMatch(line)) '${i + 1}: ${line.trim()}',
        ];
        expect(hits, isEmpty);
      });
    }
  });

  group('board text is never danger, indigo or violet', () {
    final styleCall = RegExp(r'(TextStyle\(|\.copyWith\()');
    // A filled chip writes on its colour with `onColor(...)`: that is the
    // allowed way to use these hues near text.
    final forbidden = RegExp(
      r'(?<!onColor\()HudTheme\.(danger|indigo|violet)\b',
    );
    for (final path in files) {
      test(path, () {
        final source = File(path).readAsStringSync();
        final hits = <String>[];
        for (final match in styleCall.allMatches(source)) {
          var i = match.end;
          var depth = 1;
          while (depth > 0 && i < source.length) {
            final ch = source[i];
            if (ch == '(') depth++;
            if (ch == ')') depth--;
            i++;
          }
          final body = source.substring(match.end, i);
          if (forbidden.hasMatch(body)) {
            final line = '\n'.allMatches(source.substring(0, match.start));
            hits.add('${line.length + 1}: ${forbidden.firstMatch(body)![0]}');
          }
        }
        expect(hits, isEmpty);
      });
    }
  });

  test('tile titles read at AA on the glass', () {
    final glass = Color.alphaBlend(TileFrame.glassColor, HudTheme.background);
    expect(
      contrastRatio(Color.alphaBlend(TileFrame.titleColor, glass), glass),
      greaterThanOrEqualTo(wcagAaRatio),
    );
  });
}
