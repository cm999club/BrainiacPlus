import 'dart:io';

import 'package:brainiac_plus/core/project_recipes/app_type.dart';
import 'package:brainiac_plus/core/project_recipes/catalogue.dart';
import 'package:brainiac_plus/core/services/project_kind.dart';
import 'package:brainiac_plus/core/services/stack_logo.dart';
import 'package:brainiac_plus/core/services/toolchain_probe.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('every logo has its file, and every file its logo', () {
    final files = Directory(
      'assets/images/stack_logos',
    ).listSync().map((f) => f.path.replaceAll(r'\', '/')).toSet();
    expect(StackLogo.values.map((l) => l.asset).toSet(), files);
  });

  test('every stack has its logo, but the projects of files only', () {
    for (final r in recipeCatalogue) {
      // Assembly has no logo of its own.
      if (const {
        ProjectKind.generic,
        ProjectKind.unknown,
        ProjectKind.asm,
      }.contains(r.kind)) {
        continue;
      }
      expect(recipeLogo(r), isNotNull, reason: r.id);
    }
    expect(recipeLogo(recipeById('api.blood')!)!.label, 'Blood');
    expect(recipeLogo(recipesFor(AppType.web).first), isNotNull);
  });

  test('every logo is shown somewhere', () {
    final shown = {
      for (final r in recipeCatalogue) ?recipeLogo(r)?.asset,
      for (final k in ProjectKind.values) ?kindLogo(k)?.asset,
      for (final id in [
        for (final s in ToolSpec.all) s.id,
        'ffmpeg',
        'image.n8n',
        'image.searxng',
        'image.umami',
        'image.plausible',
        'openssl',
        'lmstudio',
      ])
        ?toolLogo(id)?.asset,
    };
    for (final logo in StackLogo.values) {
      expect(shown, contains(logo.asset), reason: logo.name);
    }
  });

  test('a program nobody drew has none', () {
    expect(toolLogo('unzip'), isNull);
    expect(toolLogo('mcp.filesystem')!.label, isNotEmpty);
  });
}
