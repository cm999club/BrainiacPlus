import 'dart:io';
import 'dart:ui' as ui;

import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:brainiac_plus/core/platform/dependencies.dart';
import 'package:brainiac_plus/core/platform/dependency_probe.dart';
import 'package:brainiac_plus/core/platform/host_os.dart';
import 'package:brainiac_plus/core/platform/package_service.dart';
import 'package:brainiac_plus/core/platform/system_installer.dart';
import 'package:brainiac_plus/core/platform/tool_download_installer.dart';
import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/core/services/toolchain_probe.dart';
import 'package:brainiac_plus/core/setup/io/setup_process.dart';
import 'package:brainiac_plus/core/theme/app_theme.dart';
import 'package:brainiac_plus/core/widgets/install/system_install_flow.dart';
import 'package:brainiac_plus/features/connections/dependencies/dependencies_providers.dart';
import 'package:brainiac_plus/features/connections/dependencies/dependencies_section.dart';
import 'package:brainiac_plus/features/connections/dependencies/dependency_words.dart';
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../support/png_fonts.dart';
import '../../../support/precache_images.dart';

const _frame = ValueKey('dep.frame');

/// The computer of the test: what is on it, and what an install adds.
class _Computer extends ToolchainProbe {
  _Computer(this.here) : super(env: const {});
  final Map<String, String> here;

  @override
  String? which(String binary) => here[binary];
}

class _Downloads extends ToolDownloadInstaller {
  _Downloads(this.computer, {this.versions = const {}})
    : super(home: '/home/x', arm: false);
  final _Computer computer;
  final Map<String, String> versions;
  final asked = <String>[];
  Future<void>? gate;

  @override
  String? versionHere(String id) => versions[id];

  @override
  Future<PackageActionResult> install(
    Iterable<String> ids, {
    void Function(double? done)? onProgress,
    SetupCancel? cancel,
  }) async {
    asked.addAll(ids);
    onProgress?.call(.4);
    await gate;
    if (ids.contains('node')) computer.here['npx'] = '/home/x/.local/bin/npx';
    if (ids.contains('uv')) computer.here['uvx'] = '/home/x/.local/bin/uvx';
    return const PackageActionResult(ok: true, message: 'Installati.');
  }
}

class _Runner implements ProcessRunner {
  final asked = <List<String>>[];

  @override
  Future<ProcessRunResult> run(
    String executable,
    List<String> args, {
    Duration? timeout,
    Map<String, String>? environment,
  }) async {
    asked.add([executable, ...args]);
    return const ProcessRunResult(exitCode: 0, stdout: '', stderr: '');
  }
}

void main() {
  final png = Platform.environment['DEPENDENCIES_PNG'];
  final apt = <List<String>>[];
  setUp(() {
    apt.clear();
    SharedPreferences.setMockInitialValues({});
  });

  Finder k(String key) => find.byKey(ValueKey(key));

  Future<(_Downloads, _Runner)> pump(
    WidgetTester tester, {
    HostOs os = HostOs.linux,
    Map<String, String>? here,
    Map<String, String> versions = const {},
    Set<String> files = const {'/usr/bin/apt-get', '/usr/bin/systemctl'},
    Size? size,
    Locale locale = const Locale('it'),
  }) async {
    if (png != null) await tester.runAsync(loadPngFonts);
    tester.view.physicalSize =
        size ?? Size(960, os == HostOs.linux ? 2660 : 2330);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final computer = _Computer({
      'git': '/usr/bin/git',
      'curl': '/usr/bin/curl',
      ...?here,
    });
    final downloads = _Downloads(computer, versions: versions);
    final runner = _Runner();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          hostOsProvider.overrideWithValue(os),
          toolchainProbeProvider.overrideWithValue(computer),
          systemInstallerProvider.overrideWithValue(
            SystemInstaller(
              os: os,
              runner: runner,
              environment: const {'LOCALAPPDATA': r'C:\u'},
              isFile: files.contains,
              downloads: downloads,
              docker: () async =>
                  const PackageActionResult(ok: true, message: 'Docker.'),
              ollama: () async =>
                  const PackageActionResult(ok: true, message: 'Ollama.'),
              apt: (names) async {
                apt.add(names);
                computer.here['bwrap'] = '/usr/bin/bwrap';
                computer.here['pw-record'] = '/usr/bin/pw-record';
                return const PackageActionResult(ok: true, message: 'apt ok.');
              },
            ),
          ),
          dependencyProbeProvider.overrideWith(
            (ref) => DependencyProbe(
              os: os,
              probe: computer,
              downloads: downloads,
              environment: const {},
              exists: (f) => f.startsWith('/Library/Developer'),
            ),
          ),
        ],
        child: RepaintBoundary(
          key: _frame,
          child: MaterialApp(
            theme: AppTheme.darkTheme,
            locale: locale,
            localizationsDelegates: const [
              AppLocalizations.delegate,
              ...GlobalMaterialLocalizations.delegates,
            ],
            supportedLocales: AppLocalizations.supportedLocales,
            debugShowCheckedModeBanner: false,
            home: const Scaffold(
              backgroundColor: Color(0xFF12101F),
              body: SingleChildScrollView(
                padding: EdgeInsets.all(20),
                child: DependenciesSection(),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return (downloads, runner);
  }

  Future<void> shot(WidgetTester tester, String name) async {
    if (png == null) return;
    await precacheShownImages(tester);
    await tester.runAsync(() async {
      final boundary = tester.renderObject<RenderRepaintBoundary>(
        find.byKey(_frame),
      );
      final image = await boundary.toImage(pixelRatio: 2);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      File('$png/$name.png').writeAsBytesSync(bytes!.buffer.asUint8List());
      image.dispose();
    });
  }

  testWidgets('says what is here and what is missing', (tester) async {
    await pump(tester);
    expect(k('dep.where.git'), findsOneWidget);
    expect(k('dep.install.git'), findsNothing);
    expect(k('dep.missing.node'), findsOneWidget);
    expect(find.text('Manca · Consigliato'), findsNWidgets(4));
    // A Mac's own engine is not a row here.
    expect(k('dep.row.mlx'), findsNothing);
    await shot(tester, 'dipendenze-linux');
  });

  testWidgets('one click installs the recommended ones, each its own way', (
    tester,
  ) async {
    final (downloads, _) = await pump(tester, size: const Size(960, 760));
    await tester.tap(k('dep.basics'));
    await tester.pumpAndSettle();
    final command = tester
        .widget<SelectableText>(k('sys-install.command'))
        .data!;
    expect(command, contains('sudo apt install bubblewrap pipewire-bin'));
    expect(command, contains('https://nodejs.org/dist/'));
    await shot(tester, 'dipendenze-conferma');
    expect(apt, isEmpty);

    await tester.tap(k('sys-install.confirm'));
    await tester.pumpAndSettle();
    expect(apt, [
      ['bubblewrap', 'pipewire-bin', 'pulseaudio-utils'],
    ]);
    expect(downloads.asked, ['node', 'uv']);
    // Looked at again, not taken on the installer's word.
    expect(k('dep.basics'), findsNothing);
    expect(k('dep.missing.node'), findsNothing);
    expect(
      tester.widget<SelectableText>(k('dep.note.basics')).data,
      contains('Installati.'),
    );
  });

  testWidgets('a download shows how far it is, and no other starts', (
    tester,
  ) async {
    final (downloads, _) = await pump(tester, size: const Size(960, 2660));
    final gate = Future<void>.delayed(const Duration(seconds: 2));
    downloads.gate = gate;
    await tester.tap(k('dep.install.uv'));
    await tester.pumpAndSettle();
    await tester.tap(k('sys-install.confirm'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));
    expect(tester.widget<LinearProgressIndicator>(k('dep.progress')).value, .4);
    await shot(tester, 'dipendenze-scarica');
    await tester.tap(k('dep.install.go'), warnIfMissed: false);
    await tester.pump();
    expect(k('sys-install.dialog'), findsNothing);
    await tester.pumpAndSettle(const Duration(seconds: 1));
    expect(downloads.asked, ['uv']);
  });

  testWidgets('installed but not seen yet: it says what to do', (tester) async {
    await pump(tester);
    await tester.tap(k('dep.install.go'));
    await tester.pumpAndSettle();
    await tester.tap(k('sys-install.confirm'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<SelectableText>(k('dep.note.go')).data,
      contains('chiudi e riapri'),
    );
  });

  testWidgets('an older one the app brought can be renewed', (tester) async {
    await pump(
      tester,
      here: {'go': '/home/x/.local/bin/go'},
      versions: {'go': '1.0'},
    );
    expect(find.text('Versione 1.0, messa da BrainiacPlus'), findsOneWidget);
    expect(k('dep.update.go'), findsOneWidget);
  });

  testWidgets('without its package manager the row says why', (tester) async {
    await pump(tester, files: const {});
    expect(
      tester.widget<Text>(k('dep.reason.bubblewrap')).data,
      contains('non usa apt'),
    );
    // What the app unpacks itself does not need one.
    expect(k('dep.reason.node'), findsNothing);
  });

  testWidgets('Windows: winget installs what is missing', (tester) async {
    final (_, runner) = await pump(
      tester,
      os: HostOs.windows,
      files: {r'C:\u\Microsoft\WindowsApps\winget.exe'},
    );
    await shot(tester, 'dipendenze-windows');
    await tester.tap(k('dep.install.lychee'));
    await tester.pumpAndSettle();
    await tester.tap(k('sys-install.confirm'));
    await tester.pumpAndSettle();
    expect(runner.asked.single, containsAll(['install', 'lycheeverse.lychee']));
  });

  testWidgets('macOS: Homebrew, and MLX', (tester) async {
    final (_, runner) = await pump(
      tester,
      os: HostOs.macos,
      files: {'/opt/homebrew/bin/brew'},
    );
    await shot(tester, 'dipendenze-mac');
    await tester.tap(k('dep.install.mlx'));
    await tester.pumpAndSettle();
    await tester.tap(k('sys-install.confirm'));
    await tester.pumpAndSettle();
    expect(runner.asked.single, [
      '/opt/homebrew/bin/brew',
      'install',
      'mlx-lm',
    ]);
  });

  for (final width in [360.0, 620.0]) {
    testWidgets('fits in ${width.toInt()} px, in every language', (
      tester,
    ) async {
      for (final locale in AppLocalizations.supportedLocales) {
        await pump(
          tester,
          size: Size(width, width < 400 ? 4120 : 3000),
          locale: locale,
        );
        expect(tester.takeException(), isNull, reason: '$locale');
        if (locale.languageCode == 'it' && width == 360) {
          await shot(tester, 'dipendenze-stretta');
        }
      }
    });
  }

  test('every program has its words in every language', () {
    for (final locale in AppLocalizations.supportedLocales) {
      final t = lookupAppLocalizations(locale);
      for (final d in kDependencies) {
        expect(dependencyUse(t, d.id), isNotEmpty, reason: '${d.id} $locale');
        if (locale.languageCode == 'it') {
          expect(dependencyUse(t, d.id), d.serves);
        }
      }
    }
  });
}
