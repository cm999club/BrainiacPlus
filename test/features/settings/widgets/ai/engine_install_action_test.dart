import 'package:brainiac_plus/core/platform/host_os_kind.dart';
import 'package:brainiac_plus/core/platform/system_installer.dart';
import 'package:brainiac_plus/core/services/engine_family.dart';
import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/core/theme/app_theme.dart';
import 'package:brainiac_plus/core/widgets/install/system_install_flow.dart';
import 'package:brainiac_plus/features/dashboard/controllers/system_metrics_provider.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/engines_live_provider.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/services/extended_settings_storage.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/mac_engine_section.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _NullStorage extends ExtendedSettingsStorage {
  @override
  Future<ExtendedAppSettings?> load() async => null;
  @override
  Future<void> save(ExtendedAppSettings settings) async {}
}

class _FixedSettings extends ExtendedSettingsController {
  _FixedSettings() : super(_NullStorage()) {
    state = const ExtendedAppSettings();
  }
}

class _Runner implements ProcessRunner {
  final calls = <List<String>>[];
  @override
  Future<ProcessRunResult> run(
    String executable,
    List<String> args, {
    Duration? timeout,
    Map<String, String>? environment,
  }) async {
    calls.add([executable, ...args]);
    return const ProcessRunResult.ok('ok');
  }
}

Future<void> _pump(
  WidgetTester tester, {
  required EngineFamily family,
  required bool windows,
  required SystemInstaller installer,
  int totalMB = 16384,
}) async {
  tester.view.physicalSize = const Size(1400, 1600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        extendedSettingsProvider.overrideWith((ref) => _FixedSettings()),
        enginesLiveProvider.overrideWith((ref) => throw StateError('down')),
        macLlamaServerProvider.overrideWith((ref) => null),
        macMlxServerProvider.overrideWith((ref) => null),
        lmStudioServerProvider.overrideWith((ref) => null),
        systemInstallerProvider.overrideWithValue(installer),
        systemMetricsProvider.overrideWith(
          (ref) => SystemMetricsNotifier.withoutPolling(
            SystemMetrics.initial().copyWith(totalMemoryMB: totalMB),
          ),
        ),
      ],
      child: MaterialApp(
        theme: AppTheme.darkTheme,
        home: Scaffold(
          body: SingleChildScrollView(
            child: MacEngineSection(family: family, windows: windows),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
}

/// The busy wheel spins while the dialog is open: no pumpAndSettle.
Future<void> _step(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
  await tester.pump(const Duration(milliseconds: 400));
}

void main() {
  const brew = '/opt/homebrew/bin/brew';

  testWidgets('Mac: Ollama installs with Homebrew after the command is '
      'shown and confirmed', (tester) async {
    final runner = _Runner();
    await _pump(
      tester,
      family: EngineFamily.ollama,
      windows: false,
      installer: SystemInstaller(
        os: HostOs.macos,
        runner: runner,
        environment: const {},
        isFile: (p) => p == brew,
      ),
    );
    expect(find.text('Installa con Homebrew'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('engine.mac.ollama.install')));
    await _step(tester);
    expect(find.text('brew install --cask ollama-app'), findsOneWidget);
    expect(runner.calls, isEmpty);
    await tester.tap(find.byKey(const ValueKey('sys-install.confirm')));
    await _step(tester);
    expect(runner.calls, [
      [brew, 'install', '--cask', 'ollama-app'],
    ]);
  });

  testWidgets('Mac: «Annulla» runs nothing', (tester) async {
    final runner = _Runner();
    await _pump(
      tester,
      family: EngineFamily.custom,
      windows: false,
      installer: SystemInstaller(
        os: HostOs.macos,
        runner: runner,
        environment: const {},
        isFile: (p) => p == brew,
      ),
    );
    await tester.tap(find.byKey(const ValueKey('engine.mac.llamacpp.install')));
    await _step(tester);
    expect(find.text('brew install llama.cpp'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('sys-install.cancel')));
    await _step(tester);
    expect(runner.calls, isEmpty);
  });

  testWidgets('Mac without Homebrew: the click says where to get it', (
    tester,
  ) async {
    final runner = _Runner();
    await _pump(
      tester,
      family: EngineFamily.ollama,
      windows: false,
      installer: SystemInstaller(
        os: HostOs.macos,
        runner: runner,
        environment: const {},
        isFile: (_) => false,
      ),
    );
    await tester.tap(find.byKey(const ValueKey('engine.mac.ollama.install')));
    await tester.pump();
    expect(find.textContaining('brew.sh'), findsOneWidget);
    expect(runner.calls, isEmpty);
    await tester.pump(const Duration(seconds: 9));
  });

  testWidgets('Windows: the same rows install with winget', (tester) async {
    final runner = _Runner();
    const winget = r'C:\L\Microsoft\WindowsApps\winget.exe';
    await _pump(
      tester,
      family: EngineFamily.custom,
      windows: true,
      installer: SystemInstaller(
        os: HostOs.windows,
        runner: runner,
        environment: const {'LOCALAPPDATA': r'C:\L'},
        isFile: (p) => p == winget,
      ),
    );
    // llama.cpp and LM Studio: Ollama has its own page.
    expect(find.text('Installa con winget'), findsNWidgets(2));
    await tester.tap(find.byKey(const ValueKey('engine.mac.llamacpp.install')));
    await _step(tester);
    await tester.tap(find.byKey(const ValueKey('sys-install.confirm')));
    await _step(tester);
    expect(runner.calls.single.sublist(0, 4), [
      winget,
      'install',
      '--id',
      'ggml.llamacpp',
    ]);
  });

  SystemInstaller mac() => SystemInstaller(
    os: HostOs.macos,
    runner: _Runner(),
    environment: const {},
    isFile: (_) => false,
  );

  testWidgets('Mac with 16 GB: DwarfStar says it does not fit, no commands', (
    tester,
  ) async {
    await _pump(
      tester,
      family: EngineFamily.ds4,
      windows: false,
      installer: mac(),
    );
    expect(find.byKey(const ValueKey('engine.mac.ds4')), findsOneWidget);
    expect(find.textContaining('almeno 64 GB'), findsOneWidget);
    expect(find.textContaining('download_model.sh'), findsNothing);
    expect(find.byKey(const ValueKey('engine.mac.ds4.page')), findsOneWidget);
  });

  testWidgets('Mac with 128 GB: DwarfStar shows how to build and start it', (
    tester,
  ) async {
    await _pump(
      tester,
      family: EngineFamily.ds4,
      windows: false,
      installer: mac(),
      totalMB: 131072,
    );
    expect(find.textContaining('./download_model.sh ds4f-q2'), findsOneWidget);
    expect(find.textContaining('almeno 64 GB'), findsNothing);
    await _pump(
      tester,
      family: EngineFamily.custom,
      windows: false,
      installer: mac(),
      totalMB: 131072,
    );
    expect(find.byKey(const ValueKey('engine.mac.mlx')), findsOneWidget);
    expect(find.textContaining('mlx_lm.server --model'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('engine.mac.mlx.install')),
      findsOneWidget,
    );
  });

  testWidgets('Windows: no DwarfStar row', (tester) async {
    await _pump(
      tester,
      family: EngineFamily.custom,
      windows: true,
      installer: SystemInstaller(
        os: HostOs.windows,
        runner: _Runner(),
        environment: const {},
        isFile: (_) => false,
      ),
    );
    expect(find.byKey(const ValueKey('engine.mac.ds4')), findsNothing);
    expect(find.byKey(const ValueKey('engine.mac.mlx')), findsNothing);
    expect(find.byKey(const ValueKey('engine.mac.lmstudio')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('engine.mac.lmstudio.get')),
      findsOneWidget,
    );
  });
}
