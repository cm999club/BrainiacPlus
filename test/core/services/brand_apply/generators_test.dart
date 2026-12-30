import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/project_recipes/app_type.dart';
import 'package:brainiac_plus/core/services/brand_apply/brand_generator.dart';
import 'package:brainiac_plus/core/services/brand_apply/generators.dart';
import 'package:brainiac_plus/core/services/brand_apply/project_probe.dart';
import 'package:brainiac_plus/core/services/logo_raster.dart';
import 'package:brainiac_plus/core/services/project_kind.dart';
import 'package:brainiac_plus/core/services/project_manifest.dart';
import 'package:brainiac_plus/core/services/stack_detector.dart';
import 'package:brainiac_plus/features/ai_assistant/services/project_identity_service.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/painting.dart' show Color;
import 'package:flutter_test/flutter_test.dart';

import '../../../fixtures/logo/logo_fixtures.dart';
import 'brand_test_support.dart';

List<String> idsFor(String path) => [
  for (final g in brandGeneratorsFor(path)) g.id,
];

ProjectManifest manifest(
  String recipe, {
  ProjectKind kind = ProjectKind.flutter,
  List<String> targets = const [],
}) => ProjectManifest(
  type: 'mobile',
  recipe: recipe,
  kind: kind,
  targets: targets,
);

/// A generator that says what it is told to, for the planning helper.
class _Says extends BrandGenerator {
  final String name;
  final List<String> notes;
  final List<FileChange> changes;

  const _Says(this.name, this.notes, [this.changes = const []]);

  @override
  String get id => name;

  @override
  String get label => name;

  @override
  List<String> get consumes => const [];

  @override
  bool applies(
    ProjectProbe probe,
    ProjectManifest? manifest,
    DetectedStack? stack,
  ) => true;

  @override
  Future<KitProposal> plan(GeneratorInputs inputs) async =>
      KitProposal(changes: changes, notes: notes);
}

void main() {
  test('every generator has a label, one id, and an entry in the table', () {
    final all = allBrandGenerators;
    expect(all, isNotEmpty);
    for (final g in all) {
      expect(
        identityFieldsByGenerator.containsKey(g.id),
        isTrue,
        reason: '${g.id} is not in identityFieldsByGenerator',
      );
      expect(g.label, isNotEmpty, reason: g.id);
    }
    expect({for (final g in all) g.id}, hasLength(all.length));
  });

  // What a generator fingerprints must be what its files depend on: a field
  // it consumes that changes nothing makes it «stale» with nothing to write;
  // a field it does not consume that changes its files lets the ledger say
  // «applied» for files that are out of date. Each generator is planned on
  // the same project with the identity changed in one field at a time.
  group('consumes is what the files depend on', () {
    late RasterLogo raster;
    late RasterLogo otherRaster;
    setUpAll(() async {
      raster = (await LogoRaster.decode(await drawnPng(300, 100)))!;
      otherRaster = (await LogoRaster.decode(
        await drawnPng(300, 100, fill: const Color(0xFFCC2200)),
      ))!;
    });

    const svgPath = '.brainiac/identity/logo.svg';

    /// One project where every generator has something to write: a README,
    /// Android and web folders with a manifest, Next's App Router, the SVG.
    Map<String, String> project({String svg = '<svg id="a"/>'}) => {
      'README.md': '# App\n',
      'android/app/src/main/res/mipmap-hdpi/keep.txt': '',
      'web/manifest.json':
          '{"name":"app","short_name":"app","theme_color":"#000000",'
          '"background_color":"#000000","icons":[]}\n',
      'src/app/layout.tsx': '',
      'src/app/globals.css': '@import "tailwindcss";\n',
      svgPath: svg,
    };

    final base = palestra().copyWith(
      logo: const IdentityLogo(
        png: 'identity/logo.png',
        svg: 'identity/logo.svg',
        width: 300,
        height: 100,
        pngDigest: 'aaaaaaaa',
        svgDigest: 'cccccccc',
      ),
    );

    /// Each field changed alone: the identity, the decoded PNG and the
    /// project's files of the variant, and the fields the change touches (a
    /// new primary is a new colour too; a new PNG path is a new logo).
    final variants =
        <
          String,
          ({ProjectIdentity identity, bool otherLogo, Set<String> touches})
        >{
          'name': (
            identity: base.copyWith(name: 'Un Altro Nome'),
            otherLogo: false,
            touches: {'name'},
          ),
          'tagline': (
            identity: base.copyWith(tagline: 'Un\'altra frase'),
            otherLogo: false,
            touches: {'tagline'},
          ),
          'logo': (
            // Another picture in the same files: new digests, new size.
            identity: base.copyWith(
              logo: base.logo!.copyWith(
                width: 600,
                height: 200,
                pngDigest: 'bbbbbbbb',
                svgDigest: 'dddddddd',
              ),
            ),
            otherLogo: true,
            touches: {'logo'},
          ),
          'logoPng': (
            identity: base.copyWith(
              logo: base.logo!.copyWith(png: 'identity/other.png'),
            ),
            otherLogo: false,
            touches: {'logoPng', 'logo'},
          ),
          'colors': (
            // Every colour but the primary.
            identity: base.copyWith(
              secondary: hex('#123456'),
              accent: hex('#654321'),
              background: SchemePair(
                light: hex('#FAFAF0'),
                dark: hex('#101010'),
              ),
              surface: SchemePair(light: hex('#EEEEE0'), dark: hex('#202020')),
              text: SchemePair(light: hex('#000010'), dark: hex('#F0F0F0')),
            ),
            otherLogo: false,
            touches: {'colors'},
          ),
          'primary': (
            identity: base.copyWith(primary: hex('#0E7C3A')),
            otherLogo: false,
            touches: {'primary', 'colors'},
          ),
          'schemes': (
            identity: base.copyWith(schemes: ColorSchemes.light),
            otherLogo: false,
            touches: {'schemes'},
          ),
          'fonts': (
            identity: base.copyWith(
              fonts: const IdentityFonts(
                display: 'Lato',
                body: 'Merriweather',
                mono: 'Fira Code',
              ),
            ),
            otherLogo: false,
            touches: {'fonts'},
          ),
        };

    /// Everything a proposal would write, and its notes, as one comparable
    /// list.
    List<String> outputOf(KitProposal p) => [
      for (final c in p.changes)
        '${c.path} ${c.delete
            ? 'delete'
            : c.bytes != null
            ? base64Encode(c.bytes!)
            : c.text}',
      for (final n in p.notes) 'note $n',
    ];

    Future<List<String>> planned(
      BrandGenerator g,
      ProjectIdentity identity, {
      bool otherLogo = false,
    }) async => outputOf(
      await g.plan(
        GeneratorInputs(
          identity: identity,
          logo: otherLogo ? otherRaster : raster,
          probe: InMemoryProbe(
            project(svg: otherLogo ? '<svg id="b"/>' : '<svg id="a"/>'),
          ),
        ),
      ),
    );

    test('every field a generator consumes is one the variants know', () {
      for (final g in allBrandGenerators) {
        expect(variants.keys, containsAll(g.consumes), reason: g.id);
      }
    });

    for (final g in allBrandGenerators) {
      test('${g.id}: each field it consumes changes its files, and no other '
          'field does', () async {
        final before = await planned(g, base);
        expect(before, isNotEmpty, reason: '${g.id} has nothing to say');
        final unused = <String>{};
        final leaking = <String>{};
        for (final entry in variants.entries) {
          final field = entry.key;
          final v = entry.value;
          final changed = !listEquals(
            await planned(g, v.identity, otherLogo: v.otherLogo),
            before,
          );
          if (g.consumes.contains(field)) {
            if (!changed) unused.add(field);
          } else if (v.touches.intersection(g.consumes.toSet()).isEmpty) {
            if (changed) leaking.add(field);
          }
        }
        expect(
          unused,
          isEmpty,
          reason: '${g.id} consumes these fields, its files do not change',
        );
        expect(
          leaking,
          isEmpty,
          reason: '${g.id} does not consume these fields, its files change',
        );
      });
    }
  });

  test('the service\'s table and the registry name the same generators', () {
    final ids = {for (final g in allBrandGenerators) g.id};
    // A table entry with no generator would be a fingerprint nobody applies;
    // a generator with no entry would hash everything.
    expect(identityFieldsByGenerator.keys.toSet(), ids);
    // Every file the agent is told to use belongs to a registered generator.
    expect(ids, containsAll(identityTokenFiles.keys));
  });

  test('the README comes first, then Flutter, then the web generators', () {
    expect(allBrandGenerators.map((g) => g.id).toList(), [
      'readme',
      'flutter.theme',
      'flutter.icons',
      'vite.tokens',
      'vite.icons',
      'next.tokens',
      'next.icons',
      'astro.tokens',
      'astro.icons',
      'static.tokens',
      'static.icons',
      'wxt.icons',
    ]);
  });

  group('planBrandGenerators', () {
    final inputs = GeneratorInputs(
      identity: palestra(),
      logo: null,
      probe: InMemoryProbe({}),
    );
    const change = FileChange.text('a.txt', 'a');

    test('pairs each generator with its proposal, in order', () async {
      final plans = await planBrandGenerators(const [
        _Says('one', ['x'], [change]),
        _Says('two', []),
      ], inputs);
      expect(plans.map((p) => p.$1.id), ['one', 'two']);
      expect(plans[0].$2.changes, [change]);
      expect(plans[0].$2.notes, ['x']);
      expect(plans[1].$2.changes, isEmpty);
    });

    test('a note several generators say is kept once, by the first', () async {
      final plans = await planBrandGenerators(const [
        _Says('one', ['same', 'only one']),
        _Says('two', ['same', 'only two']),
        _Says('three', ['same']),
      ], inputs);
      expect(plans[0].$2.notes, ['same', 'only one']);
      expect(plans[1].$2.notes, ['only two']);
      expect(plans[2].$2.notes, isEmpty);
      // What was left out is still known: «three» did have something to say.
      expect(plans[0].$2.repeated, isEmpty);
      expect(plans[1].$2.repeated, ['same']);
      expect(plans[2].$2.repeated, ['same']);
    });

    test('a note repeated inside one proposal is kept once', () async {
      final plans = await planBrandGenerators(const [
        _Says('one', ['a', 'b', 'a', 'b', 'c']),
      ], inputs);
      expect(plans.single.$2.notes, ['a', 'b', 'c']);
    });

    test('notes that only look alike are all kept', () async {
      final plans = await planBrandGenerators(const [
        _Says('one', ['src è un collegamento', 'src/app è un collegamento']),
        _Says('two', ['src è un collegamento ']),
      ], inputs);
      expect(plans[0].$2.notes, hasLength(2));
      expect(plans[1].$2.notes, ['src è un collegamento ']);
    });

    test('no generators, no plans', () async {
      expect(await planBrandGenerators(const [], inputs), isEmpty);
    });
  });

  group('selectBrandGenerators (pure)', () {
    final probe = InMemoryProbe({});

    test('a library.dart project: the README only', () {
      final ids = selectBrandGenerators(
        probe,
        manifest('library.dart', kind: ProjectKind.dart),
        null,
      ).map((g) => g.id);
      expect(ids, ['readme']);
    });

    test('mobile.flutter: README, theme and icons', () {
      final ids = selectBrandGenerators(
        probe,
        manifest('mobile.flutter', targets: const ['android', 'linux']),
        null,
      ).map((g) => g.id);
      expect(ids, ['readme', 'flutter.theme', 'flutter.icons']);
    });

    test('nothing known about the project: the README', () {
      expect(selectBrandGenerators(probe, null, null).map((g) => g.id), [
        'readme',
      ]);
    });

    test('the web recipes: the README and their own generators', () {
      const expected = {
        'web.vite-react': ['readme', 'vite.tokens', 'vite.icons'],
        'fullstack.next': ['readme', 'next.tokens', 'next.icons'],
        'site.astro': ['readme', 'astro.tokens', 'astro.icons'],
        'site.static': ['readme', 'static.tokens', 'static.icons'],
        'site.scroll': ['readme', 'static.tokens', 'static.icons'],
        'extension.wxt': ['readme', 'wxt.icons'],
      };
      for (final entry in expected.entries) {
        final ids = selectBrandGenerators(
          probe,
          manifest(entry.key, kind: ProjectKind.node),
          null,
        ).map((g) => g.id);
        expect(ids, entry.value, reason: entry.key);
      }
    });

    test('an adopted web project: the generators of its stack', () {
      const expected = {
        'adopted.node.vite': ['readme', 'vite.tokens', 'vite.icons'],
        'adopted.node.next': ['readme', 'next.tokens', 'next.icons'],
        'adopted.node.astro': ['readme', 'astro.tokens', 'astro.icons'],
        'adopted.web.static': ['readme', 'static.tokens', 'static.icons'],
        'adopted.node.app': ['readme'],
        'adopted.node.nuxt': ['readme'],
      };
      for (final entry in expected.entries) {
        final ids = selectBrandGenerators(
          probe,
          manifest(entry.key, kind: ProjectKind.node),
          null,
        ).map((g) => g.id);
        expect(ids, entry.value, reason: entry.key);
      }
    });

    test('a detected web stack without a manifest', () {
      const expected = {
        'node.vite': ['readme', 'vite.tokens', 'vite.icons'],
        'node.next': ['readme', 'next.tokens', 'next.icons'],
        'node.astro': ['readme', 'astro.tokens', 'astro.icons'],
        'web.static': ['readme', 'static.tokens', 'static.icons'],
        'node.app': ['readme'],
      };
      for (final entry in expected.entries) {
        final stack = DetectedStack(
          id: entry.key,
          label: entry.key,
          kind: ProjectKind.node,
          type: AppType.web,
        );
        expect(
          selectBrandGenerators(probe, null, stack).map((g) => g.id),
          entry.value,
          reason: entry.key,
        );
      }
    });

    test('libraries and CLIs get the README only', () {
      for (final recipe in ['library.dart', 'library.rust', 'cli.rust']) {
        final ids = selectBrandGenerators(
          probe,
          manifest(recipe, kind: ProjectKind.rust),
          null,
        ).map((g) => g.id);
        expect(ids, ['readme'], reason: recipe);
      }
    });

    test('a detected Flutter app without a manifest', () {
      const stack = DetectedStack(
        id: 'flutter.app',
        label: 'Flutter',
        kind: ProjectKind.flutter,
        type: AppType.mobile,
        targets: ['android'],
      );
      expect(selectBrandGenerators(probe, null, stack).map((g) => g.id), [
        'readme',
        'flutter.theme',
        'flutter.icons',
      ]);
    });
  });

  group('kitStackHasNoInterface (spec §8: the palette collapsed)', () {
    bool noInterface(String recipe, ProjectKind kind) {
      final root = tempDir('noui');
      manifest(recipe, kind: kind).save(root.path);
      return kitStackHasNoInterface(root.path);
    }

    test('an API, a bot, a CLI, a library: only the README applies', () {
      expect(noInterface('api.fastapi', ProjectKind.python), isTrue);
      expect(noInterface('api.axum', ProjectKind.rust), isTrue);
      expect(noInterface('bot.telegram', ProjectKind.python), isTrue);
      expect(noInterface('cli.rust', ProjectKind.rust), isTrue);
      expect(noInterface('library.dart', ProjectKind.dart), isTrue);
    });

    test('an app with a palette file is not', () {
      expect(noInterface('mobile.flutter', ProjectKind.flutter), isFalse);
      expect(noInterface('web.vite-react', ProjectKind.node), isFalse);
      expect(noInterface('fullstack.next', ProjectKind.node), isFalse);
    });

    test('a Flutter app the Kit has no target for still has an interface', () {
      expect(noInterface('adopted.flutter.app', ProjectKind.flutter), isFalse);
    });

    test('a folder nobody recognises claims nothing', () {
      expect(kitStackHasNoInterface(tempDir('noui').path), isFalse);
    });

    test('the rest of the API, CLI and library recipes', () {
      expect(noInterface('api.go', ProjectKind.go), isTrue);
      expect(noInterface('api.spring-boot', ProjectKind.java), isTrue);
      expect(noInterface('cli.python', ProjectKind.python), isTrue);
      expect(noInterface('library.python', ProjectKind.python), isTrue);
      expect(noInterface('library.rust', ProjectKind.rust), isTrue);
    });

    // Decided by the recipe, not by «only the README applies»: plenty of
    // stacks with an interface get no colour file from the Kit.
    test('a stack with an interface the Kit has no file for keeps its '
        'palette', () {
      expect(noInterface('adopted.python.django', ProjectKind.python), isFalse);
      expect(noInterface('data.marimo', ProjectKind.python), isFalse);
      expect(noInterface('other.blank', ProjectKind.generic), isFalse);
      expect(noInterface('adopted.node.app', ProjectKind.node), isFalse);
    });

    // Spec §8: «o lo stack rilevato con quell'id» — a folder with no
    // manifest whose detected stack is an API server or a Rust crate.
    test('a detected API or Rust crate (no manifest) has no interface', () {
      final axum = tempDir('axum');
      File('${axum.path}/Cargo.toml').writeAsStringSync(
        '[package]\nname = "svc"\nversion = "0.1.0"\n\n'
        '[dependencies]\naxum = "0.8"\ntokio = { version = "1", '
        'features = ["full"] }\n',
      );
      File('${axum.path}/src/main.rs')
        ..createSync(recursive: true)
        ..writeAsStringSync('fn main() {}');
      expect(kitStackHasNoInterface(axum.path), isTrue);

      final lib = tempDir('rustlib');
      File('${lib.path}/Cargo.toml').writeAsStringSync(
        '[package]\nname = "crate_lib"\nversion = "0.1.0"\n\n[lib]\n',
      );
      File('${lib.path}/src/lib.rs')
        ..createSync(recursive: true)
        ..writeAsStringSync('pub fn one() -> u8 { 1 }');
      expect(kitStackHasNoInterface(lib.path), isTrue);
    });

    test('a detected Django site (no manifest) keeps its palette', () {
      final root = tempDir('django');
      File('${root.path}/manage.py').writeAsStringSync('#!/usr/bin/env python');
      File('${root.path}/requirements.txt').writeAsStringSync('Django==5.1\n');
      expect(kitStackHasNoInterface(root.path), isFalse);
    });

    test('an adopted create-react-app folder (no manifest) keeps its '
        'palette', () {
      final root = tempDir('cra');
      File('${root.path}/package.json').writeAsStringSync(
        '{"name":"cra","dependencies":{"react":"^18.2.0",'
        '"react-scripts":"5.0.1"},"scripts":{"start":"react-scripts start"}}',
      );
      File('${root.path}/public/index.html')
        ..createSync(recursive: true)
        ..writeAsStringSync('<!doctype html><div id="root"></div>');
      File('${root.path}/src/App.jsx')
        ..createSync(recursive: true)
        ..writeAsStringSync('export default function App() {}');
      expect(kitStackHasNoInterface(root.path), isFalse);
    });
  });

  group('brandGeneratorsFor (real folder)', () {
    test('a library.dart project gets the README only', () {
      final root = tempDir('gens');
      manifest('library.dart', kind: ProjectKind.dart).save(root.path);
      expect(idsFor(root.path), ['readme']);
    });

    test('a mobile.flutter project gets the Flutter generators', () {
      final root = tempDir('gens');
      manifest(
        'mobile.flutter',
        targets: const ['android', 'linux'],
      ).save(root.path);
      expect(idsFor(root.path), ['readme', 'flutter.theme', 'flutter.icons']);
    });

    test('an adopted Flutter app without targets gets the README only', () {
      final root = tempDir('gens');
      manifest('adopted.flutter.app').save(root.path);
      expect(idsFor(root.path), ['readme']);
    });

    test('no manifest: the stack on disk decides', () {
      final root = tempDir('gens');
      File('${root.path}/pubspec.yaml').writeAsStringSync(
        'name: demo\nflutter:\n  uses-material-design: true\n',
      );
      Directory('${root.path}/android').createSync();
      expect(idsFor(root.path), ['readme', 'flutter.theme', 'flutter.icons']);

      final plainDart = tempDir('gens');
      File('${plainDart.path}/pubspec.yaml').writeAsStringSync('name: demo\n');
      expect(idsFor(plainDart.path), ['readme']);
    });

    test('a web recipe project gets the web generators', () {
      final root = tempDir('gens');
      manifest('web.vite-react', kind: ProjectKind.node).save(root.path);
      expect(idsFor(root.path), ['readme', 'vite.tokens', 'vite.icons']);
      final wxt = tempDir('gens');
      manifest('extension.wxt', kind: ProjectKind.node).save(wxt.path);
      expect(idsFor(wxt.path), ['readme', 'wxt.icons']);
    });

    test('no manifest: a Vite, Next or static folder is recognised', () {
      final vite = tempDir('gens');
      File('${vite.path}/package.json').writeAsStringSync(
        '{"scripts":{"dev":"vite"},"devDependencies":{"vite":"^7.0.0"}}',
      );
      expect(idsFor(vite.path), ['readme', 'vite.tokens', 'vite.icons']);

      final next = tempDir('gens');
      File('${next.path}/package.json').writeAsStringSync(
        '{"scripts":{"dev":"next dev"},"dependencies":{"next":"^16.0.0"}}',
      );
      expect(idsFor(next.path), ['readme', 'next.tokens', 'next.icons']);

      final plain = tempDir('gens');
      File('${plain.path}/index.html').writeAsStringSync('<html></html>');
      expect(idsFor(plain.path), ['readme', 'static.tokens', 'static.icons']);
    });

    test('an empty or missing folder: the README', () {
      expect(idsFor(tempDir('gens').path), ['readme']);
      expect(idsFor('/nonexistent/kit-test-folder'), ['readme']);
    });

    test('the manifest wins over what is on disk', () {
      final root = tempDir('gens');
      File('${root.path}/pubspec.yaml').writeAsStringSync(
        'name: demo\nflutter:\n  uses-material-design: true\n',
      );
      Directory('${root.path}/android').createSync();
      manifest('library.dart', kind: ProjectKind.dart).save(root.path);
      expect(idsFor(root.path), ['readme']);
    });
  });
}
