import 'package:brainiac_plus/core/theme/graph_node_style.dart';
import 'package:brainiac_plus/core/theme/run_tone_style.dart';
import 'package:brainiac_plus/features/ai_assistant/models/run_tone.dart';
import 'package:brainiac_plus/features/ai_assistant/vault/vault_canvas.dart';
import 'package:brainiac_plus/features/ai_assistant/vault/vault_plan.dart';
import 'package:brainiac_plus/features/ai_assistant/vault/vault_run_note.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/hud_theme.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';

// F6 spec §6, §7 and §16 commit 14: the vault's colours are plain integers
// in pure Dart (D20); here, with Flutter, they are held to the app's own —
// a run looks the same on the board, in the graph and in the app.

int rgbOf(Color c) => c.toARGB32() & 0xFFFFFF;

void main() {
  test('the boards colour a run as RunToneStyle does', () {
    for (final tone in RunTone.values) {
      expect(
        runToneRgb[tone],
        rgbOf(RunToneStyle.of(tone).color),
        reason: '$tone',
      );
    }
    // The two tones without a verdict of their own share the neutral.
    expect(runToneRgb[RunTone.external], rgbOf(GraphNodeStyle.neutral));
    expect(runToneRgb[RunTone.unknown], rgbOf(GraphNodeStyle.neutral));
  });

  test('the graph colours tones, files, projects and recaps as the app', () {
    final groups = {
      for (final (query, rgb) in vaultGraphColourGroups) query: rgb,
    };
    for (final tone in RunTone.values) {
      expect(
        groups['tag:#brainiac/tono/${runToneWords[tone]}'],
        rgbOf(RunToneStyle.of(tone).color),
        reason: '$tone',
      );
    }
    expect(groups['tag:#brainiac/file'], rgbOf(HudTheme.indigo));
    expect(groups['tag:#brainiac/progetto'], rgbOf(HudTheme.accentGlow));
    expect(groups['tag:#brainiac/riepilogo'], rgbOf(HudTheme.violetSoft));
    expect(groups, hasLength(RunTone.values.length + 3));
    // The tones the board and the graph show are the same.
    expect(
      [
        for (final tone in RunTone.values)
          groups['tag:#brainiac/tono/${runToneWords[tone]}'],
      ],
      [for (final tone in RunTone.values) runToneRgb[tone]],
    );
    expect(HudTheme.ok, RunToneStyle.of(RunTone.passed).color);
    expect(HudTheme.amber, RunToneStyle.of(RunTone.attention).color);
    expect(HudTheme.danger, RunToneStyle.of(RunTone.failed).color);
  });
}
