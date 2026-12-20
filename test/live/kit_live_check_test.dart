/// Project Kit, live check: the Kit applied to REAL projects, with the real
/// toolchains, on disk. Headless: no window of the app is opened (the GUI
/// half — launcher icons visible in `flutter run`, the favicon in `pnpm dev`
/// — is not driven here).
///
/// Skipped unless `KIT_LIVE=1`, so the normal suite ignores it:
///
///   KIT_LIVE=1 flutter test test/live/kit_live_check_test.dart
///
/// Optional: `KIT_LIVE_DIR=/some/scratch/folder` (default: a temp folder) is
/// where the three projects are made; `KIT_LIVE_KEEP=1` leaves them there
/// after the run.
///
/// It needs the network (pub.dev, the npm registry) and the toolchains: it
/// runs `flutter create` and `flutter analyze`; the Next test scaffolds the
/// catalogue's own `fullstack.next` recipe through the app's `ScaffoldRunner`
/// (that is `create-next-app` with npm — skipped, saying so, when `node` or
/// `npm` is missing) and the static test the `site.static` recipe. For each:
/// an identity («Palestra Pro») with a logo drawn with `dart:ui`, the Kit's own
/// plan → review rows → apply (`BrandApplyController`, the code «Applica»
/// runs), then what is on disk is checked, and a second plan must find every
/// row «identico» (idempotence).
@Tags(['live'])
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:brainiac_plus/core/project_recipes/catalogue.dart';
import 'package:brainiac_plus/core/project_recipes/plan_recipe.dart';
import 'package:brainiac_plus/core/services/brand_apply/brand_generator.dart';
import 'package:brainiac_plus/core/services/brand_apply/kit_review_rows.dart';
import 'package:brainiac_plus/core/services/brand_apply/project_probe.dart';
import 'package:brainiac_plus/core/services/project_manifest.dart';
import 'package:brainiac_plus/core/services/scaffold_runner.dart';
import 'package:brainiac_plus/core/services/tool_env.dart';
import 'package:brainiac_plus/features/ai_assistant/services/project_identity_service.dart';
import 'package:brainiac_plus/features/dashboard/providers/brand_apply_provider.dart';
import 'package:flutter_test/flutter_test.dart';

import '../fixtures/logo/logo_fixtures.dart';

const String _skipReason =
    'live check — KIT_LIVE=1 flutter test test/live/kit_live_check_test.dart';

const Timeout _long = Timeout(Duration(minutes: 25));

const String _readmeStart = '<!-- brainiac:brand start -->';
const String _readmeEnd = '<!-- brainiac:brand end -->';

const String _svgLogo =
    '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100">'
    '<circle cx="50" cy="50" r="42" fill="#6366F1"/>'
    '<circle cx="50" cy="50" r="16" fill="#FFFFFF"/></svg>';

/// What each phase took, printed at the end.
final List<String> _timings = [];

// ignore: avoid_print
void _log(String line) => print('KIT-LIVE $line');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final live = Platform.environment['KIT_LIVE'] == '1';

  group('Kit live check', skip: live ? null : _skipReason, () {
    late Directory base;
    late bool baseIsOurs;
    final made = <Directory>[];

    setUpAll(() {
      final given = Platform.environment['KIT_LIVE_DIR'] ?? '';
      baseIsOurs = given.isEmpty;
      base = baseIsOurs
          ? Directory.systemTemp.createTempSync('kit_live_')
          : (Directory(given)..createSync(recursive: true));
      _log('scratch folder: ${base.path}');
    });

    tearDownAll(() {
      for (final line in _timings) {
        _log(line);
      }
      if (Platform.environment['KIT_LIVE_KEEP'] == '1') {
        _log('kept: ${base.path}');
        return;
      }
      // Only what this run made: the base folder is the caller's unless the
      // run made it too.
      for (final dir in made) {
        try {
          if (dir.existsSync()) dir.deleteSync(recursive: true);
        } catch (e) {
          _log('could not remove ${dir.path}: $e');
        }
      }
      if (baseIsOurs) {
        try {
          base.deleteSync(recursive: true);
        } catch (_) {}
      }
    });

    /// A project folder of this run, free of leftovers of an earlier one.
    Directory project(String name) {
      final dir = Directory('${base.path}/$name');
      if (dir.existsSync()) dir.deleteSync(recursive: true);
      made.add(dir);
      return dir;
    }

    test(
      'Flutter app: flutter create → Applica → flutter analyze',
      timeout: _long,
      () async {
        final root = project('kit_live_flutter');
        final path = root.path;

        final create = await _timed(
          'flutter create',
          () => _run('flutter', [
            'create',
            '--platforms=linux,android,web',
            'kit_live_flutter',
          ], cwd: base.path),
        );
        expect(create.exitCode, 0, reason: _tail(create));

        await _setIdentity(path, withSvg: false);
        final controller = BrandApplyController();
        final first = await _applyKit(controller, path, 'flutter');
        _expectEveryGeneratorPlanned(first, {
          'readme',
          'flutter.theme',
          'flutter.icons',
        });

        // flutter.theme: the Kit's file, with its header, analyzes clean
        // inside a real project with flutter_lints.
        final tokens = File('$path/lib/brand/brand_tokens.dart');
        expect(tokens.existsSync(), isTrue);
        expect(tokens.readAsStringSync().split('\n').first, kitDartHeader);
        final analyze = await _timed(
          'flutter analyze',
          () => _run('flutter', ['analyze'], cwd: path),
        );
        expect(
          analyze.exitCode,
          0,
          reason: 'flutter analyze: ${_tail(analyze)}',
        );
        _log('flutter analyze: ${_lastLine(analyze)}');

        // README: the region on top, the project's own text kept under it.
        final readme = File('$path/README.md').readAsStringSync();
        expect(readme.startsWith(_readmeStart), isTrue, reason: readme);
        expect(readme, contains(_readmeEnd));
        expect(readme, contains('# Palestra Pro'));
        expect(readme, contains('# kit_live_flutter'));

        // The five launcher icons, decoded, at their densities.
        const densities = {
          'mdpi': 48,
          'hdpi': 72,
          'xhdpi': 96,
          'xxhdpi': 144,
          'xxxhdpi': 192,
        };
        for (final e in densities.entries) {
          final icon = await _png(
            '$path/android/app/src/main/res/mipmap-${e.key}/ic_launcher.png',
          );
          expect((icon.width, icon.height), (e.value, e.value), reason: e.key);
        }
        final launcher = await _png(
          '$path/android/app/src/main/res/mipmap-xxxhdpi/ic_launcher.png',
        );
        // The logo is a circle on transparent: the middle is the white dot,
        // the corner is still transparent.
        expect(pixelAt(launcher, 96, 96), 0xFFFFFFFF);
        expect(pixelAt(launcher, 1, 1) >>> 24, 0);

        // web/: favicon, the four manifest icons, the manifest keys.
        final favicon = await _png('$path/web/favicon.png');
        expect((favicon.width, favicon.height), (32, 32));
        for (final (file, side) in const [
          ('Icon-192.png', 192),
          ('Icon-512.png', 512),
          ('Icon-maskable-192.png', 192),
          ('Icon-maskable-512.png', 512),
        ]) {
          final icon = await _png('$path/web/icons/$file');
          expect((icon.width, icon.height), (side, side), reason: file);
        }
        final maskable = await _png('$path/web/icons/Icon-maskable-192.png');
        // Padded on the primary: the corner is the brand colour, opaque.
        expect(pixelAt(maskable, 1, 1), 0xFF6366F1);
        final manifest =
            jsonDecode(File('$path/web/manifest.json').readAsStringSync())
                as Map<String, dynamic>;
        expect(manifest['name'], 'Palestra Pro');
        expect(manifest['short_name'], 'Palestra Pro');
        expect(manifest['theme_color'], '#6366F1');
        expect(manifest['background_color'], '#6366F1');
        // Keys the Kit does not own are still there.
        expect(manifest.keys, containsAll(['start_url', 'display', 'icons']));

        // The ledger, and the second plan.
        _expectLedger(path, {'readme', 'flutter.theme', 'flutter.icons'});
        await _expectIdempotent(controller, path);
        final identityBlock = const ProjectIdentityService().identityBlock(
          path,
        );
        expect(identityBlock, contains('lib/brand/brand_tokens.dart'));
        expect(identityBlock.length, lessThanOrEqualTo(600));
      },
    );

    test(
      'Next.js app: fullstack.next recipe → Applica (and the CSS compiles)',
      timeout: _long,
      () async {
        if (!_has('node') || !_has('npm')) {
          markTestSkipped(
            'node or npm missing: the fullstack.next recipe (create-next-app '
            'with npm) was not run',
          );
          _timings.add('next: SKIPPED — node/npm not on PATH');
          return;
        }
        final root = project('kit_live_next');
        final path = root.path;
        await _scaffold(
          'fullstack.next',
          'kit_live_next',
          base.path,
          port: 5198,
        );

        await _setIdentity(path, withSvg: false);
        final controller = BrandApplyController();
        final iconBefore = File('$path/src/app/favicon.ico').existsSync();
        final first = await _applyKit(controller, path, 'next');
        _expectEveryGeneratorPlanned(first, {
          'readme',
          'next.tokens',
          'next.icons',
        });

        // brand.css: the header, and @theme inline only with Tailwind v4.
        final css = File('$path/src/app/brand.css').readAsStringSync();
        expect(css.split('\n').first, kitCssHeader);
        final globals = File('$path/src/app/globals.css').readAsStringSync();
        final v4 = RegExp(
          r'''^\s*@import\s+["']tailwindcss''',
          multiLine: true,
        ).hasMatch(globals);
        _log('next: globals.css Tailwind v4 = $v4');
        expect(css.contains('@theme inline'), v4);
        expect(css, contains('--brand-primary: #6366F1;'));

        final icon = await _png('$path/src/app/icon.png');
        expect((icon.width, icon.height), (512, 512));
        final apple = await _png('$path/src/app/apple-icon.png');
        expect((apple.width, apple.height), (180, 180));
        _log('next: favicon.ico existed before = $iconBefore');
        expect(File('$path/src/app/favicon.ico').existsSync(), isFalse);
        expect(
          first.outcome.removed,
          iconBefore ? contains('src/app/favicon.ico') : isEmpty,
        );

        final readme = File('$path/README.md').readAsStringSync();
        expect(readme.startsWith(_readmeStart), isTrue);
        _expectLedger(path, {'readme', 'next.tokens', 'next.icons'});
        await _expectIdempotent(controller, path);

        // What the agent's brief asks for, done by hand: import brand.css in
        // globals.css and use a utility. The build must compile the Kit's CSS
        // under the project's own Tailwind.
        if (v4) {
          File('$path/src/app/globals.css').writeAsStringSync(
            globals.replaceFirstMapped(
              RegExp(r'''@import\s+["']tailwindcss["'];?[^\n]*\n'''),
              (m) => '${m[0]}@import "./brand.css";\n',
            ),
          );
          expect(
            File('$path/src/app/globals.css').readAsStringSync(),
            contains('@import "./brand.css";'),
          );
          File('$path/src/app/page.tsx').writeAsStringSync(
            'export default function Home() {\n'
            '  return (\n'
            '    <main className="bg-brand-primary text-brand-on-primary '
            'p-8">Palestra Pro</main>\n'
            '  );\n'
            '}\n',
          );
          final build = await _timed(
            'next build (brand.css wired)',
            () => _run('npm', ['run', 'build'], cwd: path),
          );
          expect(build.exitCode, 0, reason: 'npm run build: ${_tail(build)}');
          final compiled = _compiledCss('$path/.next');
          expect(
            compiled,
            contains('bg-brand-primary'),
            reason: 'the utility from @theme inline is in the compiled CSS',
          );
          // The favicon, as far as a build can show it: the page Next
          // prerendered links the Kit's icons (and no favicon.ico), and the
          // route it serves for /icon.png is the Kit's file, byte for byte.
          final html = File(
            '$path/.next/server/app/index.html',
          ).readAsStringSync();
          expect(html, contains('rel="icon" href="/icon.png'));
          expect(
            html,
            contains('rel="apple-touch-icon" href="/apple-icon.png'),
          );
          expect(html, isNot(contains('favicon.ico')));
          expect(
            File('$path/.next/server/app/icon.png.body').readAsBytesSync(),
            File('$path/src/app/icon.png').readAsBytesSync(),
          );
        } else {
          _timings.add('next: build step skipped — globals.css is not v4');
        }
      },
    );

    test('Static site: site.static recipe → Applica', timeout: _long, () async {
      final root = project('kit_live_static');
      final path = root.path;
      await _scaffold('site.static', 'kit_live_static', base.path, port: 5197);

      await _setIdentity(path, withSvg: true);
      final controller = BrandApplyController();
      final first = await _applyKit(controller, path, 'static');
      final ids = first.plan.plans
          .where((p) => p.$2.changes.isNotEmpty)
          .map((p) => p.$1.id)
          .toSet();
      expect(ids, containsAll(['static.tokens', 'static.icons']));

      final css = File('$path/css/brand.css').readAsStringSync();
      expect(css.split('\n').first, kitCssHeader);
      expect(css, contains('--brand-primary: #6366F1;'));
      expect(css.contains('@theme'), isFalse);

      final favicon = await _png('$path/public/favicon.png');
      expect((favicon.width, favicon.height), (32, 32));
      expect(
        File('$path/public/favicon.svg').readAsStringSync(),
        _svgLogo,
        reason: 'the SVG is copied verbatim, never decoded',
      );
      expect(File('$path/public/favicon.ico').existsSync(), isFalse);
      expect(
        File('$path/.brainiac/identity/logo.svg').readAsStringSync(),
        _svgLogo,
      );

      _expectLedger(path, ids);
      await _expectIdempotent(controller, path);
    });
  });
}

// ---------------------------------------------------------------------------
// The Kit's own path: identity → plan → review rows → apply

/// What one «Applica» did.
class _Applied {
  final KitPlan plan;
  final List<KitRow> rows;
  final KitApplyOutcome outcome;

  const _Applied(this.plan, this.rows, this.outcome);
}

/// «Palestra Pro» with a logo drawn with dart:ui (1024 px, a coloured disc
/// with a white dot on transparent), saved by the service as the panel does;
/// with [withSvg] also an SVG logo.
Future<void> _setIdentity(String path, {required bool withSvg}) async {
  const service = ProjectIdentityService();
  final identity =
      ProjectIdentity.defaults(
        name: 'Palestra Pro',
        primary: BrandColor.tryParse('#6366F1')!,
      ).copyWith(
        tagline: 'Iscritti, abbonamenti, tornello',
        secondary: BrandColor.tryParse('#7C3AED')!,
        accent: BrandColor.tryParse('#FB923C')!,
        fonts: const IdentityFonts(display: 'Inter', body: 'Inter'),
      );
  expect(service.save(path, identity), isTrue, reason: 'identity.json');
  final png = await _circleLogo(1024);
  expect(png.length, greaterThan(100));
  expect(
    await service.saveLogo(path, png, fileName: 'logo.png'),
    isTrue,
    reason: 'saveLogo png',
  );
  if (withSvg) {
    expect(
      await service.saveLogo(
        path,
        Uint8List.fromList(utf8.encode(_svgLogo)),
        fileName: 'logo.svg',
      ),
      isTrue,
      reason: 'saveLogo svg',
    );
  }
  final saved = service.load(path)!;
  expect(saved.logo!.width, 1024);
  expect(saved.logo!.png, 'identity/logo.png');
}

/// Plans, labels the rows as the review dialog does, ticks what it ticks by
/// default, and applies — all rows, the dialog's defaults. Nothing may fail.
Future<_Applied> _applyKit(
  BrandApplyController controller,
  String path,
  String tag,
) async {
  final planWatch = Stopwatch()..start();
  final plan = await controller.plan(path);
  planWatch.stop();
  expect(plan, isNotNull, reason: 'the project has an identity');
  final rows = kitRows(
    plan!.plans,
    plan.identity,
    currentBytes: (rel) => readProjectBytes(path, rel),
  );
  expect(rows, isNotEmpty);
  final ticked = {
    for (var i = 0; i < rows.length; i++)
      if (rows[i].tickedByDefault) i,
  };
  final hints = kitLedgerHints(rows, ticked);
  final applyWatch = Stopwatch()..start();
  final outcome = await controller.apply(
    path,
    kitSelected(rows, ticked),
    planned: plan.identity,
    held: hints.held,
    inSync: hints.inSync,
    notes: [for (final (_, proposal) in plan.plans) ...proposal.notes],
  );
  applyWatch.stop();
  _timings.add(
    '$tag: plan ${planWatch.elapsedMilliseconds} ms, apply '
    '${applyWatch.elapsedMilliseconds} ms, ${rows.length} rows, '
    '${outcome.written.length} written, ${outcome.removed.length} removed',
  );
  _log(
    '$tag rows: ${rows.map((r) => '${r.path} [${r.state.label}]').join(', ')}',
  );
  for (final note in outcome.notes) {
    _log('$tag note: $note');
  }
  expect(outcome.failed, isEmpty, reason: outcome.messages.join('; '));
  expect(outcome.ok, isTrue);
  final brief = controller.briefFor(path, plans: plan.plans, outcome: outcome);
  _log('$tag brief: ${brief == null ? 'none' : '${brief.length} chars'}');
  return _Applied(plan, rows, outcome);
}

/// The generators that apply planned something, and exactly these applied.
void _expectEveryGeneratorPlanned(_Applied applied, Set<String> expected) {
  final planned = {for (final (g, _) in applied.plan.plans) g.id};
  expect(planned, expected);
  for (final (generator, proposal) in applied.plan.plans) {
    expect(
      proposal.changes,
      isNotEmpty,
      reason: '${generator.id} proposed nothing: ${proposal.notes.join(' | ')}',
    );
  }
}

/// The ledger has an entry for each of [ids], equal to the fingerprint of
/// the identity now.
void _expectLedger(String path, Set<String> ids) {
  final identity = const ProjectIdentityService().load(path)!;
  for (final id in ids) {
    expect(identity.applied[id], isNotNull, reason: 'ledger $id');
    expect(identity.applied[id], identity.fingerprintFor(id), reason: id);
  }
}

/// A second plan finds every row «identico»: nothing left to write.
Future<void> _expectIdempotent(
  BrandApplyController controller,
  String path,
) async {
  final plan = await controller.plan(path);
  final rows = kitRows(
    plan!.plans,
    plan.identity,
    currentBytes: (rel) => readProjectBytes(path, rel),
  );
  final other = [
    for (final r in rows)
      if (r.state != KitRowState.identical) '${r.path} (${r.state.label})',
  ];
  expect(other, isEmpty, reason: 'rows that would still change: $other');
  _log('idempotent: ${rows.length} rows, all identico');
}

// ---------------------------------------------------------------------------
// Real projects and processes

/// Scaffolds the catalogue recipe [recipeId] as [slug] under [root] with the
/// app's own `planRecipe` and `ScaffoldRunner`, then writes the manifest the
/// wizard writes.
Future<void> _scaffold(
  String recipeId,
  String slug,
  String root, {
  required int port,
}) async {
  final recipe = recipeById(recipeId)!;
  final plan = planRecipe(
    recipe,
    slug: slug,
    root: root,
    name: 'Palestra Pro',
    description: 'Iscritti, abbonamenti, tornello',
    port: recipe.needsPort ? port : null,
  );
  final watch = Stopwatch()..start();
  final outcome = await ScaffoldRunner().run(
    plan,
    onStepStart: (i) => _log('  \$ ${plan.steps[i].display}'),
  );
  watch.stop();
  _timings.add('scaffold $recipeId: ${watch.elapsed.inSeconds} s');
  expect(outcome.ok, isTrue, reason: outcome.message);
  Directory('${plan.targetPath}/.brainiac').createSync(recursive: true);
  ProjectManifest.fromPlan(plan).save(plan.targetPath);
}

/// The process environment of the app's own tool runs, minus what
/// `flutter test` sets for its tester.
Map<String, String> _env() =>
    {...toolEnv(), ...scaffoldQuietEnv}..remove('FLUTTER_TEST');

Future<ProcessResult> _run(
  String executable,
  List<String> args, {
  required String cwd,
}) => Process.run(
  executable,
  args,
  workingDirectory: cwd,
  environment: _env(),
  includeParentEnvironment: false,
).timeout(const Duration(minutes: 15));

bool _has(String tool) {
  final result = Process.runSync(
    'bash',
    ['-c', 'command -v $tool'],
    environment: _env(),
    includeParentEnvironment: false,
  );
  return result.exitCode == 0;
}

Future<T> _timed<T>(String label, Future<T> Function() run) async {
  final watch = Stopwatch()..start();
  final result = await run();
  watch.stop();
  _timings.add(
    '$label: ${(watch.elapsedMilliseconds / 1000).toStringAsFixed(1)} s',
  );
  return result;
}

String _tail(ProcessResult r) {
  final text = '${r.stdout}\n${r.stderr}'.trim();
  final lines = text.split('\n');
  return lines.skip(lines.length > 40 ? lines.length - 40 : 0).join('\n');
}

String _lastLine(ProcessResult r) {
  final lines = '${r.stdout}'.trim().split('\n');
  return lines.isEmpty ? '' : lines.last;
}

/// All the CSS Next compiled, joined.
String _compiledCss(String dotNext) {
  final out = StringBuffer();
  final dir = Directory(dotNext);
  if (!dir.existsSync()) return '';
  for (final entity in dir.listSync(recursive: true, followLinks: false)) {
    if (entity is File && entity.path.endsWith('.css')) {
      out.writeln(entity.readAsStringSync());
    }
  }
  return out.toString();
}

Future<({int width, int height, Uint8List rgba})> _png(String path) async {
  final file = File(path);
  expect(file.existsSync(), isTrue, reason: path);
  return decodedPng(file.readAsBytesSync());
}

/// A [side]×[side] logo: an indigo disc with a white dot, transparent around.
Future<Uint8List> _circleLogo(int side) async {
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  final centre = ui.Offset(side / 2, side / 2);
  canvas
    ..drawCircle(
      centre,
      side * 0.42,
      ui.Paint()..color = const ui.Color(0xFF6366F1),
    )
    ..drawCircle(
      centre,
      side * 0.16,
      ui.Paint()..color = const ui.Color(0xFFFFFFFF),
    );
  final picture = recorder.endRecording();
  final image = await picture.toImage(side, side);
  try {
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    return data!.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
  } finally {
    image.dispose();
    picture.dispose();
  }
}
