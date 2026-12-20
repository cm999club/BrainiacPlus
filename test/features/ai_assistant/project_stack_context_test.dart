import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/project_recipes/recipe.dart';
import 'package:brainiac_plus/core/services/project_kind.dart';
import 'package:brainiac_plus/core/services/project_manifest.dart';
import 'package:brainiac_plus/features/ai_assistant/services/project_context.dart';
import 'package:flutter_test/flutter_test.dart';

/// What the chat and the agent know about an EXISTING project's stack.
/// A project made by the wizard has its recipe's notes in rules.md; one
/// that already existed had nothing, and the agent guessed — `npm install`
/// in a pnpm project, `mvn` where only the wrapper works.
void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('stack_ctx'));
  tearDown(() => dir.deleteSync(recursive: true));

  test('a Next.js project with pnpm: the stack, its conventions, the '
      'package manager to use and the commands, in the context', () {
    File('${dir.path}/package.json').writeAsStringSync(
      jsonEncode({
        'dependencies': {'next': '16'},
        'scripts': {'dev': 'next dev', 'build': 'next build', 'lint': 'eslint'},
      }),
    );
    File('${dir.path}/pnpm-lock.yaml').writeAsStringSync('');

    final ctx = projectAssistantContext(dir.path);

    expect(ctx, contains('PROJECT STACK'));
    expect(ctx, contains('Next.js · pnpm'));
    expect(ctx, contains('App Router'));
    expect(ctx, contains('pnpm'));
    expect(ctx, contains('pnpm run lint && pnpm run build'));
    // Il server lo avvia l'app: l'agente non deve lanciarlo e restare
    // appeso.
    expect(ctx, contains('never run it'));
  });

  test('Spring Boot: the wrapper, never a global mvn', () {
    File('${dir.path}/pom.xml').writeAsStringSync(
      '<project><parent>spring-boot-starter-parent</parent></project>',
    );
    File('${dir.path}/mvnw').writeAsStringSync('#!/bin/sh');

    final ctx = projectAssistantContext(dir.path);

    expect(ctx, contains('Spring Boot (Maven)'));
    expect(ctx, contains('sh mvnw -q test'));
    expect(ctx, contains('never a global mvn'));
  });

  test('an existing Rust API: Axum, cargo add, the server it must not start '
      'and the real check', () {
    CargoChecks.useProbe(() => true);
    addTearDown(CargoChecks.useProbe);
    File('${dir.path}/Cargo.toml').writeAsStringSync(
      '[package]\nname = "api"\n\n[dependencies]\naxum = "0.8"\n',
    );

    final ctx = projectAssistantContext(dir.path);

    expect(ctx, contains('PROJECT STACK'));
    expect(ctx, contains('Rust (Axum)'));
    expect(ctx, contains('cargo add'));
    expect(ctx, contains('- run: `'));
    expect(ctx, contains('env PORT='));
    expect(ctx, contains('never run it'));
    expect(ctx, contains('- check: `$rustVerify`'));
  });

  test('a Rust project without clippy is told its check is the tests', () {
    CargoChecks.useProbe(() => false);
    addTearDown(CargoChecks.useProbe);
    File('${dir.path}/Cargo.toml').writeAsStringSync('[package]\nname="x"');
    Directory('${dir.path}/src').createSync();
    File('${dir.path}/src/lib.rs').writeAsStringSync('');

    final ctx = projectAssistantContext(dir.path);

    expect(ctx, contains('Crate Rust'));
    expect(ctx, contains('- check: `cargo test`'));
    expect(ctx, isNot(contains('- run:')));
  });

  test('an adopted project uses the commands in its manifest', () {
    File('${dir.path}/package.json').writeAsStringSync(
      jsonEncode({
        'devDependencies': {'vite': '7'},
        'scripts': {'dev': 'vite', 'build': 'vite build'},
      }),
    );
    const ProjectManifest(
      type: 'web',
      recipe: 'adopted.node.vite',
      kind: ProjectKind.node,
      shape: RunShape.server,
      port: 5142,
      run: 'npm run dev -- --port 5142',
      verify: 'npm run build',
    ).save(dir.path);

    final ctx = projectAssistantContext(dir.path);

    expect(ctx, contains('npm run dev -- --port 5142'));
  });

  test('a project made by the wizard already has its notes in rules.md: '
      'no second stack block', () {
    File('${dir.path}/package.json').writeAsStringSync(
      jsonEncode({
        'devDependencies': {'vite': '7'},
        'scripts': {'dev': 'vite', 'build': 'vite build'},
      }),
    );
    const ProjectManifest(
      type: 'web',
      recipe: 'web.vite-react',
      kind: ProjectKind.node,
    ).save(dir.path);

    expect(projectAssistantContext(dir.path), isNot(contains('PROJECT STACK')));
  });

  test('nothing recognised, nothing added', () {
    File('${dir.path}/go.mod').writeAsStringSync('module x');
    expect(projectAssistantContext(dir.path), isNot(contains('PROJECT STACK')));
  });
}
