import 'dart:io';

import 'package:brainiac_plus/features/dashboard/widgets/hud/hud_theme.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

/// Text on the HUD's indigo must stay readable: WCAG AA asks 4.5:1 for
/// small text. Dimmed coral (accent at 70%: 3.1:1) and white below 55%
/// (white38: 3.0:1) were everywhere and made labels vanish, so the floor
/// is enforced on the source, not left to taste.
///
/// Shadows are decoration, not text colour, and are skipped.
void main() {
  double contrast(Color fg, Color bg) {
    final a = Color.alphaBlend(fg, bg).computeLuminance();
    final b = bg.computeLuminance();
    final hi = a > b ? a : b;
    final lo = a > b ? b : a;
    return (hi + 0.05) / (lo + 0.05);
  }

  test('the text colours we allow pass AA on the HUD surfaces', () {
    for (final bg in [HudTheme.background, HudTheme.panel]) {
      expect(
        contrast(Colors.white.withValues(alpha: 0.55), bg),
        greaterThanOrEqualTo(4.5),
      );
      expect(contrast(HudTheme.accent, bg), greaterThanOrEqualTo(4.5));
    }
  });

  test('no TextStyle uses a colour below the readability floor', () {
    final styleCall = RegExp(r'(TextStyle\(|\.copyWith\()');
    final dimWhite = RegExp(r'Colors\.white\.withValues\(alpha:\s*(0?\.\d+)\)');
    final namedDimWhite = RegExp(r'Colors\.white(10|12|24|30|38)\b');
    final dimAccent = RegExp(r'accent\.withValues\(alpha:');

    final offenders = <String>[];
    final files = Directory('lib')
        .listSync(recursive: true)
        .whereType<File>()
        .where((f) => f.path.endsWith('.dart'));

    for (final file in files) {
      final source = file.readAsStringSync();
      for (final match in styleCall.allMatches(source)) {
        var i = match.end;
        var depth = 1;
        while (depth > 0 && i < source.length) {
          final ch = source[i];
          if (ch == '(') depth++;
          if (ch == ')') depth--;
          i++;
        }
        var body = source.substring(match.end, i);
        final shadows = body.indexOf('shadows:');
        if (shadows >= 0) body = body.substring(0, shadows);

        final line = '\n'.allMatches(source.substring(0, match.start)).length;
        final where = '${file.path}:${line + 1}';
        // Only the glyph colour counts: a faint backgroundColor behind
        // inline code is a surface, not text.
        bool isSurface(Match m) {
          final before = body.substring(0, m.start);
          final prop = RegExp(r'(\w+)\s*:[^:]*$').firstMatch(before);
          final name = prop?.group(1) ?? '';
          return name == 'backgroundColor' || name == 'decorationColor';
        }

        for (final m in dimWhite.allMatches(body)) {
          if (isSurface(m)) continue;
          if (double.parse(m.group(1)!) < 0.55) offenders.add('$where white');
        }
        if (namedDimWhite.hasMatch(body)) offenders.add('$where white<55');
        if (dimAccent.hasMatch(body)) offenders.add('$where dimmed accent');
      }
    }

    expect(offenders, isEmpty, reason: offenders.join('\n'));
  });
}
