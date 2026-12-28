import 'dart:async';
import 'dart:io' show ProcessResult;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:brainiac_plus/features/onboarding/providers/setup_installs_provider.dart';
import 'package:brainiac_plus/core/setup/setup_plan.dart';
import 'package:brainiac_plus/core/platform/host_os_kind.dart';
import 'package:brainiac_plus/core/model_catalog/figures.dart';
import 'package:brainiac_plus/core/model_catalog/image_catalog.dart';
import 'package:brainiac_plus/core/model_catalog/machine_profile.dart';
import 'package:brainiac_plus/core/model_params/model_profile.dart';
import 'package:brainiac_plus/core/providers/ai_settings_providers.dart';
import 'package:brainiac_plus/core/providers/linux_desktop_integration_provider.dart';
import 'package:brainiac_plus/core/services/ds4_control_service.dart';
import 'package:brainiac_plus/core/services/engine_live.dart';
import 'package:brainiac_plus/core/services/hardware_detection_service.dart';
import 'package:brainiac_plus/core/services/inference_telemetry_service.dart';
import 'package:brainiac_plus/core/services/linux_desktop_integration.dart';
import 'package:brainiac_plus/core/services/local_ai_presets.dart';
import 'package:brainiac_plus/core/services/model_suggestions_service.dart';
import 'package:brainiac_plus/core/services/ollama_admin.dart';
import 'package:brainiac_plus/core/services/ollama_pull.dart';
import 'package:brainiac_plus/core/services/local_server_control.dart';
import 'package:brainiac_plus/core/services/ollama_service.dart';
import 'package:brainiac_plus/core/services/ollama_service_control.dart';
import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/core/services/qwen_model.dart';
import 'package:brainiac_plus/core/model_params/token_limit.dart';
import 'package:brainiac_plus/core/services/device_pairing.dart' as pairing;
import 'package:brainiac_plus/core/services/tailnet_status.dart';
import 'package:brainiac_plus/core/services/voice_input_service.dart';
import 'package:brainiac_plus/core/services/voice_output_service.dart';
import 'package:brainiac_plus/core/theme/app_theme.dart';
import 'package:brainiac_plus/core/theme/colors.dart';
import 'package:brainiac_plus/core/theme/contrast.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/ambient_listening_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/voice_capture_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/observability/metrics_providers.dart';
import 'package:brainiac_plus/features/ai_assistant/research/notebooklm_client.dart';
import 'package:brainiac_plus/features/ai_assistant/research/research_providers.dart';
import 'package:brainiac_plus/features/ai_assistant/vault/vault_settings.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/hud_theme.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/decision_engine_providers.dart';
import 'package:brainiac_plus/features/settings/providers/ds4_models_provider.dart';
import 'package:brainiac_plus/features/settings/providers/ds4_providers.dart';
import 'package:brainiac_plus/features/settings/providers/engines_live_provider.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/providers/llm_client_provider.dart';
import 'package:brainiac_plus/features/settings/providers/image_engine_providers.dart';
import 'package:brainiac_plus/features/settings/providers/image_models_providers.dart';
import 'package:brainiac_plus/features/settings/providers/image_suggestions_provider.dart';
import 'package:brainiac_plus/features/settings/providers/local_server_providers.dart';
import 'package:brainiac_plus/features/settings/providers/ollama_inventory_provider.dart';
import 'package:brainiac_plus/features/settings/providers/voice_status_provider.dart';
import 'package:brainiac_plus/features/settings/screens/tabs/agent_tab.dart';
import 'package:brainiac_plus/features/settings/screens/tabs/devices_tab.dart';
import 'package:brainiac_plus/features/settings/screens/tabs/system_tab.dart';
import 'package:brainiac_plus/features/settings/screens/tabs/tools_tab.dart';
import 'package:brainiac_plus/features/settings/screens/tabs/voice_tab.dart';
import 'package:brainiac_plus/features/settings/services/extended_settings_storage.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/ds4_log_panel.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/engine_deck/engine_deck.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/qwen_model_dropdown.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/reader_suggestions.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/reading_images_section.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/image_engine/image_engine_deck.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/image_engine/image_engine_small_card.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/machine_strip.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/recipe_rows.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/model_params/param_controls.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/ollama_model_shop.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/routing_section.dart';
import 'package:brainiac_plus/features/settings/widgets/settings_card.dart';
import 'package:brainiac_plus/features/settings/widgets/settings_group_header.dart';
import 'package:brainiac_plus/features/settings/widgets/settings_section_label.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/model_catalog/machine_fixtures.dart';
import '../../support/engine_control_fakes.dart';
import 'images_fakes.dart';

/// The settings in the light theme, read off the pixels.
///
/// The app follows the desktop (`ThemeMode.system`): a light desktop gets
/// [AppTheme.lightTheme], under which the settings screen paints its own
/// indigo-to-violet gradient where the dark theme paints the night. A tour
/// of Impostazioni in the light theme found text that did not read: these
/// tests pump the real widgets on that gradient, in both themes, render
/// them, and measure the colour actually painted under each piece of text.
/// WCAG AA asks 4.5:1 for text of this size. The dark theme is the one the
/// user sees, so what it painted before is pinned too: within 6 per channel.

class _NullStorage extends ExtendedSettingsStorage {
  @override
  Future<ExtendedAppSettings?> load() async => null;
  @override
  Future<void> save(ExtendedAppSettings settings) async {}
}

class _Seed extends ExtendedSettingsController {
  _Seed(ExtendedAppSettings settings) : super(_NullStorage()) {
    state = settings;
  }
}

/// No outcome of the autostart yet: Sistema writes no file from a test.
class _NoAutostart extends LinuxAutostartController {
  _NoAutostart() : super(LinuxDesktopIntegration(), isLinux: true);
}

/// No real rizzoctl from the Agente tab's decision engine card.
class _NoProcess implements ProcessRunner {
  @override
  Future<ProcessRunResult> run(
    String e,
    List<String> a, {
    Duration? timeout,
    Map<String, String>? environment,
  }) async => const ProcessRunResult(exitCode: 0, stdout: '', stderr: '');
}

final _page = GlobalKey();

/// The settings page as the app shows it: the app's own themes (light or
/// dark, as `ThemeMode.system` would pick), the gradient the settings screen
/// paints under everything, window-sized, and [child] on it. The image
/// engine's doors are [image] (by default `imageFakes()`: no docker, no
/// ComfyUI): a page varies them there, never in [overrides].
Future<void> _pumpPage(
  WidgetTester t, {
  required bool dark,
  required Widget child,
  List<Override> overrides = const [],
  List<Override>? image,
  ExtendedAppSettings settings = const ExtendedAppSettings(
    aiBackendPreset: 'llamacpp',
  ),
  Size size = const Size(1280, 800),
  bool settle = true,
  // `ollama.service`: absent, a machine where Ollama is still to install.
  OllamaUnit? unit = OllamaUnit.missing,
}) async {
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(
    ProviderScope(
      overrides: [
        extendedSettingsProvider.overrideWith((ref) => _Seed(settings)),
        // No systemctl, pkexec or /proc of this machine.
        ...engineMachineFakes(unit: unit),
        // No docker process, no ComfyUI.
        ...image ?? imageFakes(),
        // The engine's 15 s poll: no socket and no timer left behind.
        backendStatusProvider.overrideWith(
          (ref) async => (primary: false, fallback: null),
        ),
        ...overrides,
      ],
      child: MaterialApp(
        theme: AppTheme.lightTheme,
        darkTheme: AppTheme.darkTheme,
        themeMode: dark ? ThemeMode.dark : ThemeMode.light,
        home: Scaffold(
          body: RepaintBoundary(
            key: _page,
            // The same call as ModernSettingsScreen: the brightness of the
            // theme in use picks the gradient.
            child: Builder(
              builder: (context) => Container(
                decoration: AppTheme.backgroundGradient(
                  Theme.of(context).brightness == Brightness.dark,
                ),
                child: child,
              ),
            ),
          ),
        ),
      ),
    ),
  );
  if (settle) {
    await t.pumpAndSettle();
  } else {
    await t.pump();
    await t.pump();
  }
}

/// The page as painted, read pixel by pixel.
class _Shot {
  _Shot(this._bytes, this._width);

  final ByteData _bytes;
  final int _width;

  Color at(Offset p) {
    final i = (p.dy.floor() * _width + p.dx.floor()) * 4;
    return Color.fromARGB(
      _bytes.getUint8(i + 3),
      _bytes.getUint8(i),
      _bytes.getUint8(i + 1),
      _bytes.getUint8(i + 2),
    );
  }
}

Future<_Shot> _shoot(WidgetTester t) async {
  final boundary = t.renderObject<RenderRepaintBoundary>(find.byKey(_page));
  late _Shot shot;
  await t.runAsync(() async {
    final image = await boundary.toImage();
    final bytes = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    shot = _Shot(bytes!, image.width);
    image.dispose();
  });
  return shot;
}

/// The colour a piece of text is drawn with, after every inherited style.
Color _inkOf(WidgetTester t, Finder text) =>
    t.renderObject<RenderParagraph>(text).text.style!.color!;

/// The colour an icon is drawn with.
Color _iconInk(WidgetTester t, Finder icon) =>
    _inkOf(t, find.descendant(of: icon, matching: find.byType(RichText)).first);

/// The colour [text] is painted with, as it reaches the screen: of the
/// pixels inside it, the one that stands apart most from [ground]. The test
/// font draws every glyph as a solid box, so that pixel is the ink at full
/// strength, after whatever its widget did to it — Material paints the label
/// of a chip that is off at 38 %, over the colour it says.
Color _paintedInk(WidgetTester t, _Shot shot, Finder text, Color ground) {
  final r = t.getRect(text);
  var ink = ground;
  var most = 1.0;
  for (var y = r.top.ceil(); y < r.bottom.floor(); y++) {
    for (var x = r.left.ceil(); x < r.right.floor(); x++) {
      final c = shot.at(Offset(x.toDouble(), y.toDouble()));
      final ratio = contrastRatio(c, ground);
      if (ratio > most) {
        ink = c;
        most = ratio;
      }
    }
  }
  return ink;
}

/// WCAG contrast of [ink], translucent or not, drawn on [ground].
double _contrast(Color ink, Color ground) =>
    contrastRatio(Color.alphaBlend(ink, ground), ground);

(int, int, int) _rgbOf(Color c) =>
    ((c.r * 255).round(), (c.g * 255).round(), (c.b * 255).round());

String _rgb(Color c) => '${_rgbOf(c)}';

/// [painted] is [want], give or take the rounding of a render.
void _expectNear(
  Color painted,
  (int, int, int) want,
  String what, {
  int within = 6,
}) {
  final got = _rgbOf(painted);
  final ok =
      (got.$1 - want.$1).abs() <= within &&
      (got.$2 - want.$2).abs() <= within &&
      (got.$3 - want.$3).abs() <= within;
  expect(ok, isTrue, reason: '$what: painted $got, expected about $want');
}

void _expectReads(Color ink, Color ground, String what) {
  expect(
    _contrast(ink, ground),
    greaterThanOrEqualTo(wcagAaRatio),
    reason:
        '$what: ink $ink on ${_rgb(ground)} is '
        '${_contrast(ink, ground).toStringAsFixed(2)}:1',
  );
}

// ---------------------------------------------------------------------------
// «Parametri del modello»: the chips.
// ---------------------------------------------------------------------------

/// What the dark theme painted under the chips before they had colours of
/// their own, measured on the code of 2026-10-23. Material 3 paints a chip's
/// own Material with `colorScheme.surface` (the dusk glass in the dark
/// theme, near-white in the light one: 243,243,247 under «Nessun limite»)
/// and the chip's colours went on top, translucent.
const _darkQuiet = (55, 50, 90); // white 6 % on the glass
const _darkChosen = (103, 56, 79); // coral 30 % on the glass
const _darkQuietHovered = (63, 58, 96); // and the hover's white 4 %
const _darkChosenHovered = (109, 64, 86);
const _darkQuietFocused = (79, 75, 110); // and keyboard focus, white 12 %
const _darkChosenFocused = (121, 80, 100);

/// One of each chip of «Parametri del modello», chosen and not, in a
/// settings card.
Widget _chips() => Align(
  alignment: Alignment.topLeft,
  child: Padding(
    padding: const EdgeInsets.all(24),
    child: SizedBox(
      width: 900,
      child: SettingsCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TokenStepper(
              id: 'reply',
              value: const TokenLimit.limited(1024),
              min: 64,
              onChanged: (_) {},
            ),
            const SizedBox(height: 8),
            TokenStepper(
              id: 'think',
              value: TokenLimit.unlimited,
              min: 256,
              onChanged: (_) {},
            ),
            const SizedBox(height: 8),
            DurationChips(
              id: 'time',
              value: const Duration(minutes: 5),
              options: const [
                Duration(seconds: 90),
                Duration(minutes: 5),
                Duration(minutes: 15),
                Duration(minutes: 30),
                Duration(hours: 1),
                Duration(hours: 2),
              ],
              allowNone: false,
              onChanged: (_) {},
            ),
            const SizedBox(height: 8),
            SeedField(id: 'seed-fixed', value: 42, onChanged: (_) {}),
            const SizedBox(height: 8),
            SeedField(id: 'seed-none', value: null, onChanged: (_) {}),
            const SizedBox(height: 8),
            ParamSlider(
              id: 'temp',
              value: 0.7,
              range: const NumRange(0, 2),
              step: 0.05,
              onChanged: (_) {},
            ),
            const SizedBox(height: 8),
            ParamSlider(
              id: 'topp',
              value: null,
              range: const NumRange(0, 1),
              step: 0.05,
              onChanged: (_) {},
            ),
            const SizedBox(height: 8),
            CharsStepper(
              id: 'chars',
              value: 8000,
              min: 1000,
              max: 64000,
              defaultValue: 16000,
              onChanged: (_) {},
            ),
            const SizedBox(height: 8),
            CharsStepper(
              id: 'chars-default',
              value: 16000,
              min: 1000,
              max: 64000,
              defaultValue: 16000,
              onChanged: (_) {},
            ),
            const SizedBox(height: 8),
            StopWordsField(
              id: 'stop',
              words: const ['FINE'],
              onChanged: (_) {},
            ),
          ],
        ),
      ),
    ),
  ),
);

/// Every chip [_chips] shows, and whether it is the chosen one. A tap on
/// the chosen «Casuale», «Predefinito del server» or «Predefinito (…)»
/// changes nothing.
const _chipCases = [
  ('reply-unlimited', false), // «Nessun limite»
  ('think-unlimited', true),
  ('time-90', false),
  ('time-300', true),
  ('time-900', false),
  ('time-1800', false),
  ('time-3600', false),
  ('time-7200', false),
  ('time-other', false), // «Altro…»
  ('seed-fixed-random', false), // «Casuale»
  ('seed-none-random', true),
  ('temp-default', false), // «Predefinito del server»
  ('topp-default', true),
  ('chars-default', false), // «Predefinito (16k)»
  ('chars-default-default', true),
];

/// A point of [chip]'s own surface: inside its rounded border, clear of its
/// label.
Offset _surfaceOf(WidgetTester t, Finder chip) {
  final r = t.getRect(chip);
  return Offset(r.left + 4, r.center.dy);
}

// ---------------------------------------------------------------------------
// «Voce»: the tools checklist, the dropdowns, the section labels.
// ---------------------------------------------------------------------------

/// What the dark theme drew the checklist rows with, measured on the code of
/// 2026-10-23: the dark theme's bodyMedium, inherited through the card's
/// Material. The light theme's is 0xFF3C3C43, 1.3:1 on the card.
const _darkRowInk = Color(0xFFEBEBF5);

/// Every voice tool present, one microphone: the tab as most people see it.
const _voice = VoiceStatus(
  input: VoiceTooling(
    recorder: '/usr/bin/pw-record',
    whisper: '/w/whisper-cli',
    model: '/w/ggml-small.bin',
  ),
  output: TtsTooling(
    piper: '/p/piper',
    voice: '/p/paola.onnx',
    player: '/usr/bin/pw-play',
  ),
  mic: MicDiagnosis(
    health: MicHealth.ok,
    sources: [AudioSource(id: 'mic', label: 'Cuffie', isMonitor: false)],
  ),
);

/// whisper.cpp not built, piper not installed, and no audio source at all:
/// the tab when something is missing, which is exactly when its checklist,
/// the hints under it and «Sorgente» have to be read.
const _voiceMissing = VoiceStatus(
  input: VoiceTooling(
    recorder: '/usr/bin/pw-record',
    model: '/w/ggml-small.bin',
  ),
  output: TtsTooling(voice: '/p/paola.onnx', player: '/usr/bin/pw-play'),
  mic: MicDiagnosis(health: MicHealth.none, sources: []),
);

/// No process, socket or timer of the real machine; the tools as [status]
/// says.
List<Override> _voiceOverrides(VoiceStatus status) => [
  voiceStatusProvider.overrideWith((ref) async => status),
  voiceStatusRefreshProvider.overrideWithValue(const Duration(days: 1)),
  phoneClientProvider.overrideWith((ref) => Stream.value(null)),
  tailnetHealthProvider.overrideWith(
    (ref) async => const TailnetHealth(
      active: true,
      selfName: 'Nebula',
      onlinePeers: 1,
      totalPeers: 2,
    ),
  ),
  reachableAddressesProvider.overrideWith(
    (ref) async => const [
      pairing.ReachableAddress('192.168.0.103', pairing.ReachKind.lan),
    ],
  ),
];

/// The tab at the top of the page. In the app it starts 185 px lower, under
/// the bar, the title and the tabs: here every label sits nearer the
/// gradient's indigo start, the hardest place for white on it.
Future<void> _pumpVoice(
  WidgetTester t, {
  required bool dark,
  VoiceStatus status = _voice,
}) => _pumpPage(
  t,
  dark: dark,
  child: const VoiceTab(),
  overrides: [
    ..._voiceOverrides(status),
    // A Mac the kit does not cover: there the hints are in words.
    setupFactsProvider.overrideWith(
      (ref) async => const SetupFacts(os: HostOs.macos),
    ),
  ],
);

/// The point just left of [text]: the gap before it, the ground it is on.
Offset _leftOf(WidgetTester t, Finder text) {
  final r = t.getRect(text);
  return Offset(r.left - 3, r.center.dy);
}

/// The colour a [SelectableText] is drawn with: it paints through an
/// [EditableText], not a paragraph, with the style it merged.
Color _editableInk(WidgetTester t, Finder text) =>
    t.widget<EditableText>(text).style.color!;

/// Scrolls [what] to the middle of the page and renders it. The tab's list
/// builds lazily: first scroll until [what] exists, then centre it.
Future<_Shot> _shootAt(WidgetTester t, Finder what) async {
  await t.scrollUntilVisible(
    what,
    300,
    scrollable: find.byType(Scrollable).first,
  );
  await Scrollable.ensureVisible(t.element(what), alignment: 0.5);
  await t.pumpAndSettle();
  return _shoot(t);
}

/// The row of the checklist that says [label].
Finder _rowOf(String label) =>
    find.ancestor(of: find.text(label), matching: find.byType(Row)).first;

// ---------------------------------------------------------------------------
// Impostazioni → AI: the chevrons of «Instradamento» and the model menu.
// ---------------------------------------------------------------------------

/// A client that never reaches a server: «Instradamento» asks the reserve
/// whether it answers, and here it always does.
class _QuietClient extends OllamaService {
  _QuietClient(String url) : super(baseUrl: url);

  @override
  Future<GenerationProbe> probeGeneration({
    Duration timeout = const Duration(seconds: 120),
    String? modelOverride,
  }) async => GenerationProbe.ok(
    model: modelOverride ?? '',
    elapsed: const Duration(milliseconds: 800),
  );
}

/// What Ollama lists: two models.
Future<List<OllamaModel>> _ollamaLists(Ref ref, String url) async => [
  for (final n in ['qwen3:32b', 'mistral:7b'])
    OllamaModel(name: n, modifiedAt: DateTime(2026, 10, 1)),
];

/// [section] in a settings card, as the AI tab shows it, high on the page.
Widget _inCard(Widget section) => SingleChildScrollView(
  child: Padding(
    padding: const EdgeInsets.all(24),
    child: SizedBox(width: 900, child: SettingsCard(child: section)),
  ),
);

/// «Instradamento» with Qwen in use and Ollama up: the reserve hop shows
/// both its menus, «Motore di riserva» and «Modello per Ollama».
Future<void> _pumpRouting(WidgetTester t, {required bool dark}) => _pumpPage(
  t,
  dark: dark,
  size: const Size(1280, 1400),
  settle: false,
  child: _inCard(const RoutingSection()),
  overrides: [
    enginesLiveProvider.overrideWith(
      (ref) async => const EngineLive(
        up: {
          LocalAiBackend.ollama: true,
          LocalAiBackend.ds4: false,
          LocalAiBackend.llamacpp: true,
        },
      ),
    ),
    ollamaAvailableModelsProvider.overrideWith(_ollamaLists),
    ollamaServiceFactoryProvider.overrideWithValue(_QuietClient.new),
  ],
);

/// The catalog of Ollama's models, in «Modelli di Ollama»: its menu.
Future<void> _pumpModelShop(WidgetTester t, {required bool dark}) => _pumpPage(
  t,
  dark: dark,
  size: const Size(1280, 1400),
  settle: false,
  settings: const ExtendedAppSettings(
    aiBackendPreset: 'ollama',
    ollamaModelName: 'qwen3:32b',
  ),
  child: _inCard(const OllamaModelShop()),
  overrides: [
    recommendedModelsProvider.overrideWith((ref) async => const []),
    allRatedModelsProvider.overrideWith(
      (ref) async => [
        OllamaModelInfo(
          name: 'mistral:7b',
          displayName: 'Mistral 7B',
          description: 'un modello',
          tags: const ['test'],
          rating: ModelRecommendationRating.optimal,
          reason: 'ci sta',
        ),
      ],
    ),
    ollamaAdminProvider.overrideWithValue(fakeOllamaAdmin(models: const [])),
    ollamaInventoryRefreshProvider.overrideWithValue(null),
    enginesLiveProvider.overrideWith(
      (ref) async => const EngineLive(up: {LocalAiBackend.ollama: true}),
    ),
  ],
);

/// Qwen's metrics, as the engine picker's own test reads them: its speed
/// row says «dal vivo».
final _qwenMetrics = InferenceTelemetryService.parse(
  'llamacpp:prompt_tokens_total 43796\n'
  'llamacpp:prompt_seconds_total 48.07\n'
  'llamacpp:tokens_predicted_total 90321\n'
  'llamacpp:tokens_predicted_seconds_total 1888.43\n',
);

/// The engine deck where the Motore tab draws it, on the page, with
/// something to read on every card: Qwen in use with its live speed, DS4
/// kept off by Qwen, and Personalizzato on the Go backend's port. No
/// process, no server.
///
/// 185 px down, under the bar, the title and the tab strip, as the app
/// draws a tab (see [_pumpVoice]): in the indigo corner above, where the
/// app draws no tab, white reads at 4,47:1 and no light ink does better
/// (`SettingsSectionLabel.colorOf`).
Future<void> _pumpEngines(WidgetTester t, {required bool dark}) {
  final ds4 = Ds4ControlService(
    runner: _NoProcess(),
    home: '/home/u',
    isLinux: true,
    pathExists: (_) => true,
    probeModels: () async => null,
    gpuHolder: () async => null,
    modelsJson: () async => null,
  );
  final servers = LocalServerControl(
    runner: _NoProcess(),
    home: '/home/u',
    isLinux: true,
    pathExists: (_) => true,
  );
  return _pumpPage(
    t,
    dark: dark,
    size: const Size(1280, 1600),
    settle: false,
    settings: const ExtendedAppSettings(
      aiBackendPreset: 'llamacpp',
      ollamaModelName: 'mistral-24b',
      ollamaEndpoint: 'http://localhost:8080',
    ),
    child: const SingleChildScrollView(
      child: Padding(
        padding: EdgeInsets.only(top: 185),
        child: Padding(
          padding: EdgeInsets.all(24),
          child: EngineDeck(wide: true),
        ),
      ),
    ),
    overrides: [
      enginesLiveProvider.overrideWith(
        (ref) async => EngineLive(
          up: const {
            LocalAiBackend.ollama: true,
            LocalAiBackend.ds4: false,
            LocalAiBackend.llamacpp: true,
          },
          qwen: _qwenMetrics,
        ),
      ),
      engineControlProvider.overrideWithValue(
        EngineControl(
          ds4: ds4,
          servers: servers,
          probe: EngineProbe(getJson: (_) async => null),
        ),
      ),
      // What the deck reads beyond the tiles: the same scripts its
      // controller holds, and Ollama's inventory.
      ds4ControlServiceProvider.overrideWithValue(ds4),
      localServerControlProvider.overrideWithValue(servers),
      ollamaAdminProvider.overrideWithValue(fakeOllamaAdmin(models: const [])),
      ollamaInventoryRefreshProvider.overrideWithValue(null),
      engineProbeProvider.overrideWithValue(
        EngineProbe(getJson: (_) async => null),
      ),
      ds4LoadedModelProvider.overrideWith((ref) async => null),
      ollamaAvailableModelsProvider.overrideWith(
        (ref, url) async => [
          OllamaModel(name: 'qwen3:32b', modifiedAt: DateTime(2026, 10, 1)),
        ],
      ),
    ],
  );
}

/// Every chevron on the page shows at 3:1 on the field it sits in (WCAG asks
/// 3:1 of a control's graphics) and, in the dark theme, is the white 70 %
/// DropdownButton always drew there.
Future<void> _expectChevronsShow(
  WidgetTester t, {
  required bool dark,
  required int count,
}) async {
  final shot = await _shoot(t);
  final chevrons = find.byIcon(Icons.arrow_drop_down);
  expect(chevrons, findsNWidgets(count));
  for (var i = 0; i < count; i++) {
    final chevron = chevrons.at(i);
    final ink = _iconInk(t, chevron);
    // Right of the icon: the field's own padding, its fill on the card.
    final r = t.getRect(chevron);
    final ground = shot.at(Offset(r.right + 3, r.center.dy));
    expect(
      _contrast(ink, ground),
      greaterThanOrEqualTo(3.0),
      reason:
          'chevron $i: $ink on ${_rgb(ground)} is '
          '${_contrast(ink, ground).toStringAsFixed(2)}:1',
    );
    if (dark) expect(ink, Colors.white70, reason: 'chevron $i');
  }
}

// ---------------------------------------------------------------------------
// Text that says no colour of its own.
// ---------------------------------------------------------------------------

/// The microphone that «Prova microfono» records: it hears «ciao».
class _HearsCiao extends VoiceInputService {
  _HearsCiao() : super(home: '/fake');

  bool _rec = false;

  @override
  bool get isRecording => _rec;

  @override
  Future<MicDiagnosis> diagnose() async => _voice.mic;

  @override
  Future<bool> startRecording({String? deviceId}) async => _rec = true;

  @override
  Future<String?> stopAndTranscribe({String language = 'it'}) async {
    _rec = false;
    return 'ciao';
  }

  @override
  Future<void> cancel() async => _rec = false;
}

/// [text] reads on the pixel just left of it and, in the dark theme, is
/// still the colour it inherited there: the dark theme's bodyMedium.
void _expectDefaultInk(
  WidgetTester t,
  _Shot shot,
  Finder text, {
  required bool dark,
  required String what,
}) {
  expect(text, findsOneWidget, reason: what);
  final ink = _inkOf(t, text);
  _expectReads(ink, shot.at(_leftOf(t, text)), what);
  if (dark) expect(ink, AppColors.textSecondaryDark, reason: what);
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  for (final dark in [false, true]) {
    final theme = dark ? 'dark' : 'light';

    testWidgets('every chip of «Parametri del modello» reads at 4.5:1 on its '
        'own surface — $theme theme', (t) async {
      await _pumpPage(t, dark: dark, child: _chips());
      final shot = await _shoot(t);

      // As painted: Material paints the label of a chip that is off at
      // 38 %, which no colour survives on the glass (3.34:1 at most).
      for (final (key, _) in _chipCases) {
        final chip = find.byKey(Key(key));
        final label = find.descendant(of: chip, matching: find.byType(Text));
        final ground = shot.at(_surfaceOf(t, chip));
        _expectReads(_paintedInk(t, shot, label.first, ground), ground, key);
      }
    });

    testWidgets('a hovered chip still reads, and lights up as it did in the '
        'dark theme — $theme theme', (t) async {
      await _pumpPage(t, dark: dark, child: _chips());
      final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);

      for (final (key, chosen) in [
        ('reply-unlimited', false),
        ('think-unlimited', true),
      ]) {
        final chip = find.byKey(Key(key));
        await mouse.moveTo(t.getCenter(chip));
        await t.pumpAndSettle();
        final shot = await _shoot(t);
        final ground = shot.at(_surfaceOf(t, chip));
        _expectReads(
          _paintedInk(
            t,
            shot,
            find.descendant(of: chip, matching: find.byType(Text)),
            ground,
          ),
          ground,
          '$key hovered',
        );
        if (dark) {
          _expectNear(
            ground,
            chosen ? _darkChosenHovered : _darkQuietHovered,
            '$key hovered',
          );
        }
      }
    });

    // The InkWell of a chip with a colour of its own lays the theme's
    // focusColor on it: black 12 % in the light theme, which on the glass
    // does not show. The chips take the dark theme's, white 12 %.
    testWidgets('a chip in keyboard focus lights up as in the dark theme, and '
        'still reads — $theme theme', (t) async {
      await _pumpPage(t, dark: dark, child: _chips());
      FocusManager.instance.highlightStrategy =
          FocusHighlightStrategy.alwaysTraditional;
      addTearDown(
        () => FocusManager.instance.highlightStrategy =
            FocusHighlightStrategy.automatic,
      );

      for (final (key, chosen) in [
        ('reply-unlimited', false),
        ('think-unlimited', true),
      ]) {
        final chip = find.byKey(Key(key));
        Focus.of(
          t.element(find.descendant(of: chip, matching: find.byType(Ink))),
        ).requestFocus();
        await t.pumpAndSettle();
        final shot = await _shoot(t);
        final ground = shot.at(_surfaceOf(t, chip));
        _expectNear(
          ground,
          chosen ? _darkChosenFocused : _darkQuietFocused,
          '$key focused',
        );
        _expectReads(
          _paintedInk(
            t,
            shot,
            find.descendant(of: chip, matching: find.byType(Text)),
            ground,
          ),
          ground,
          '$key focused',
        );
      }
    });

    // The stop word is an InputChip: the same Material under it, so in the
    // light theme a near-white pill with a black outline among dark glass
    // chips. It read (black on near-white), but it was the one light thing
    // in the card.
    testWidgets('the stop word chip reads and wears the glass of the other '
        'chips — $theme theme', (t) async {
      await _pumpPage(t, dark: dark, child: _chips());
      final shot = await _shoot(t);
      final chip = find.byKey(const Key('stop-chip-FINE'));
      final ground = shot.at(_surfaceOf(t, chip));

      _expectReads(_inkOf(t, find.text('FINE')), ground, 'stop word');
      _expectNear(ground, _darkQuiet, 'stop word chip');
      // Label, the × that removes it, and its outline: white, as the dark
      // theme drew them (onSurface and outlineVariant of ColorScheme.dark).
      expect(_inkOf(t, find.text('FINE')), Colors.white);
      expect(
        _iconInk(t, find.descendant(of: chip, matching: find.byType(Icon))),
        Colors.white,
      );
      final edge = t.getRect(chip);
      _expectNear(shot.at(Offset(edge.left + 0.5, edge.center.dy)), (
        255,
        255,
        255,
      ), 'stop word chip outline');
    });
  }

  for (final dark in [false, true]) {
    final theme = dark ? 'dark' : 'light';

    testWidgets('the Voce tools checklist reads on its card — $theme theme', (
      t,
    ) async {
      await _pumpVoice(t, dark: dark);
      await Scrollable.ensureVisible(
        t.element(find.text('Modello di riconoscimento')),
        alignment: 0.5,
      );
      await t.pumpAndSettle();
      final shot = await _shoot(t);

      for (final row in [
        'Registrazione audio (pw-record)',
        'Riconoscimento vocale (whisper.cpp)',
        'Modello di riconoscimento',
      ]) {
        final text = find.text(row);
        final ink = _inkOf(t, text);
        _expectReads(ink, shot.at(_leftOf(t, text)), row);
        if (dark) expect(ink, _darkRowInk, reason: row);
      }
      final present = find.text('presente').first;
      _expectReads(
        _inkOf(t, present),
        shot.at(_leftOf(t, present)),
        'presente',
      );
    });

    // The chevron is not text: WCAG asks 3:1 of a control's graphics. In the
    // light theme DropdownButton draws it grey 700 (97,97,97), 1.1:1 on the
    // field; the dark theme's white 70 % is what NullableChoice's menu
    // already draws in Impostazioni → AI.
    testWidgets('the chevrons of «Sorgente» and «Lingua parlata» show — '
        '$theme theme', (t) async {
      await _pumpVoice(t, dark: dark);
      await Scrollable.ensureVisible(
        t.element(find.text('Lingua parlata')),
        alignment: 0.5,
      );
      await t.pumpAndSettle();
      final shot = await _shoot(t);

      final chevrons = find.byIcon(Icons.arrow_drop_down);
      expect(chevrons, findsNWidgets(2));
      for (var i = 0; i < 2; i++) {
        final chevron = chevrons.at(i);
        final ink = _iconInk(t, chevron);
        // Right of the icon: the field's own padding, its fill on the card.
        final r = t.getRect(chevron);
        final ground = shot.at(Offset(r.right + 3, r.center.dy));
        expect(
          _contrast(ink, ground),
          greaterThanOrEqualTo(3.0),
          reason:
              'chevron $i: $ink on ${_rgb(ground)} is '
              '${_contrast(ink, ground).toStringAsFixed(2)}:1',
        );
        if (dark) expect(ink, Colors.white70);
      }
    });

    // The first group of Voce is a SettingsGroupHeader: its label and the
    // line under it, both on the page.
    testWidgets('a section label reads on the page — $theme theme', (t) async {
      await _pumpVoice(t, dark: dark);
      final shot = await _shoot(t);

      final header = t.widget<SettingsGroupHeader>(
        find.byType(SettingsGroupHeader).first,
      );
      expect(header.label, 'QUELLO CHE ENTRA');
      final label = find.text(header.label);
      final ink = _inkOf(t, label);
      _expectReads(ink, shot.at(_leftOf(t, label)), 'QUELLO CHE ENTRA');
      if (dark) expect(ink, HudTheme.accent);
      final line = find.text(header.description);
      _expectReads(_inkOf(t, line), shot.at(_leftOf(t, line)), 'its line');
    });

    // «manca» took the danger red of the plancia, #EF4444: on the light
    // card (the glass at 50 % on indigo-violet) 2.1-2.4:1, and its ✗ below
    // the 3:1 a graphic needs. The test above sees only «presente».
    testWidgets('a missing tool reads in the Voce checklist — $theme theme', (
      t,
    ) async {
      await _pumpVoice(t, dark: dark, status: _voiceMissing);
      const label = 'Riconoscimento vocale (Handy o whisper.cpp)';
      final shot = await _shootAt(t, find.text(label));

      final row = _rowOf(label);
      final missing = find.descendant(of: row, matching: find.text('manca'));
      final cross = find.descendant(of: row, matching: find.byType(Icon));
      expect(missing, findsOneWidget);
      final wordInk = _inkOf(t, missing);
      final crossInk = _iconInk(t, cross);
      final crossGround = shot.at(_leftOf(t, cross));
      expect(
        _contrast(crossInk, crossGround),
        greaterThanOrEqualTo(3.0),
        reason:
            '✗: $crossInk on ${_rgb(crossGround)} is '
            '${_contrast(crossInk, crossGround).toStringAsFixed(2)}:1',
      );
      if (dark) {
        // Left as it was: the plancia's red, word and ✗.
        expect(wordInk, HudTheme.danger);
        expect(crossInk, HudTheme.danger);
      } else {
        _expectReads(wordInk, shot.at(_leftOf(t, missing)), 'manca');
      }
    });

    // The hints under the checklists are SelectableText with a size and no
    // colour: the card's Material hands them the theme's bodyMedium, the
    // light theme's dark grey 0xFF3C3C43, 1.3:1 on the card.
    testWidgets('the hints under the checklists read on their card — '
        '$theme theme', (t) async {
      await _pumpVoice(t, dark: dark, status: _voiceMissing);

      for (final hint in [
        _voiceMissing.input.missingHint,
        _voiceMissing.output.missingHint,
      ]) {
        final text = find.text(hint);
        final shot = await _shootAt(t, text);
        expect(text, findsOneWidget);
        final ink = _editableInk(t, text);
        _expectReads(ink, shot.at(_leftOf(t, text)), hint);
        // The dark theme's bodyMedium, what it inherited there.
        if (dark) expect(ink, AppColors.textSecondaryDark, reason: hint);
      }
    });

    testWidgets('with no audio source, «Microfono» says so readably — '
        '$theme theme', (t) async {
      await _pumpVoice(t, dark: dark, status: _voiceMissing);
      final text = find.text('Il sistema non espone nessuna sorgente audio.');
      final shot = await _shootAt(t, text);

      final ink = _inkOf(t, text);
      _expectReads(ink, shot.at(_leftOf(t, text)), 'no audio source');
      if (dark) expect(ink, AppColors.textSecondaryDark);
    });
  }

  for (final dark in [false, true]) {
    final theme = dark ? 'dark' : 'light';

    // DropdownButton draws its chevron grey 700 (97,97,97) in a light
    // theme: about 1.1:1 on the field. Voce already says white 70 %.
    testWidgets('the chevrons of «Instradamento» show — $theme theme', (
      t,
    ) async {
      await _pumpRouting(t, dark: dark);
      await _expectChevronsShow(t, dark: dark, count: 2);
    });

    testWidgets('the chevron of the catalog menu shows — $theme theme', (
      t,
    ) async {
      await _pumpModelShop(t, dark: dark);
      await _expectChevronsShow(t, dark: dark, count: 1);
    });

    // A Text with no colour takes the bodyMedium of the card's Material:
    // in the dark theme 0xFFEBEBF5, in the light one 0xFF3C3C43, the dark
    // grey of white pages, about 1.3:1 on the card.
    testWidgets('a text with no colour of its own reads on a settings card — '
        '$theme theme', (t) async {
      await _pumpPage(
        t,
        dark: dark,
        child: const Padding(
          padding: EdgeInsets.all(24),
          child: SizedBox(
            width: 600,
            child: SettingsCard(child: Text('Una riga senza colore')),
          ),
        ),
      );
      final shot = await _shoot(t);
      final text = find.text('Una riga senza colore');
      _expectDefaultInk(t, shot, text, dark: dark, what: 'card text');
      // And the size the card always gave it.
      expect(t.renderObject<RenderParagraph>(text).text.style!.fontSize, 15);
    });

    // The keys of «Come si parla al Core» left the tab for a dialog: they
    // are measured there, on the dialog's panel, in both themes
    // (widgets/voice/voice_commands_dialog_test.dart).

    testWidgets('«Ho sentito…» reads after «Prova microfono» — $theme theme', (
      t,
    ) async {
      await _pumpPage(
        t,
        dark: dark,
        child: const VoiceTab(),
        overrides: [
          ..._voiceOverrides(_voice),
          voiceInputServiceProvider.overrideWithValue(_HearsCiao()),
        ],
      );
      final button = find.textContaining('Prova microfono');
      await _shootAt(t, button);
      await t.tap(button);
      await t.pump();
      await t.pump(const Duration(seconds: 4));
      await t.pump();
      final heard = find.text('Ho sentito: «ciao»');
      final shot = await _shootAt(t, heard);
      _expectDefaultInk(t, shot, heard, dark: dark, what: 'Ho sentito');
    });

    // The headline of Voce is not a card: a panel tinted with the colour of
    // the state, on the page. Its title and the lines under it said no
    // colour either, and took the page's bodyMedium.
    testWidgets('the headline of Voce reads — $theme theme', (t) async {
      await _pumpVoice(t, dark: dark, status: _voiceMissing);
      final shot = await _shoot(t);
      for (final line in [
        _voiceMissing.headline,
        'Manca qualcosa per l\'ascolto: vedi «Trascrizione».',
        'Manca qualcosa per la voce del Core: vedi «Voce del Core».',
      ]) {
        _expectDefaultInk(t, shot, find.text(line), dark: dark, what: line);
      }
    });

    testWidgets('the headline of Voce reads when all is ready — $theme theme', (
      t,
    ) async {
      await _pumpVoice(t, dark: dark);
      final shot = await _shoot(t);
      _expectDefaultInk(
        t,
        shot,
        find.text(_voice.headline),
        dark: dark,
        what: _voice.headline,
      );
    });
  }

  // ---------------------------------------------------------------------------
  // The tabs born from the new settings layout: Agente, Strumenti, Telefoni.
  // Their first group label sits at the top of the tab, as on Motore and
  // Sistema.
  // ---------------------------------------------------------------------------

  /// [tab] where the app draws it: 185 px down, under the bar, the title and
  /// the tab strip (see [_pumpVoice]), not in the indigo corner.
  Widget asInTheApp(Widget tab) =>
      Padding(padding: const EdgeInsets.only(top: 185), child: tab);

  final newTabs = <(String, Widget, List<Override>, String)>[
    (
      'Agente',
      const AgentTab(),
      [
        decisionEngineAvailableProvider.overrideWith((ref) async => false),
        localServerControlProvider.overrideWithValue(
          LocalServerControl(
            runner: _NoProcess(),
            home: '/home/tester',
            isLinux: true,
            pathExists: (_) => false,
          ),
        ),
        ollamaAvailableModelsProvider.overrideWith(
          (ref, url) async => const <OllamaModel>[],
        ),
      ],
      'AUTONOMIA',
    ),
    (
      'Strumenti',
      const ToolsTab(),
      [
        notebookLmClientProvider.overrideWithValue(
          NotebookLmClient(run: (_, _) async => ProcessResult(1, 0, '[]', '')),
        ),
        searxngProbeProvider.overrideWithValue((_) async => false),
        vaultSupportedProvider.overrideWithValue(false),
      ],
      'WEB',
    ),
    // Telefoni has its groups with their line (SettingsGroupHeader): its
    // own test is below, with Sistema.
  ];

  for (final dark in [false, true]) {
    final theme = dark ? 'dark' : 'light';

    for (final (name, tab, overrides, first) in newTabs) {
      testWidgets('$name: its first group label reads on the page — $theme '
          'theme', (t) async {
        await _pumpPage(
          t,
          dark: dark,
          size: const Size(1280, 1200),
          settle: false,
          child: asInTheApp(tab),
          overrides: overrides,
        );
        final shot = await _shoot(t);

        // Il primo occhiello: da solo, o di un'intestazione di gruppo con la
        // sua frase (Agente, Strumenti), che viene prima.
        final label = find
            .descendant(
              of: find
                  .byWidgetPredicate(
                    (w) =>
                        w is SettingsSectionLabel || w is SettingsGroupHeader,
                  )
                  .first,
              matching: find.byType(Text),
            )
            .first;
        expect(t.widget<Text>(label).data, first);
        final ink = _inkOf(t, label);
        _expectReads(ink, shot.at(_leftOf(t, label)), first);
        if (dark) expect(ink, HudTheme.accent);
      });
    }
  }

  // Telefoni and Sistema: the first group is a SettingsGroupHeader, its
  // label and the line under it on the page, where the app draws the tab.
  final groupedTabs = <(String, Widget, List<Override>, String)>[
    (
      'Telefoni',
      const DevicesTab(),
      _voiceOverrides(_voice),
      'TELEFONI COLLEGATI',
    ),
    (
      'Sistema',
      const SystemTab(),
      [
        linuxAutostartControllerProvider.overrideWith((ref) => _NoAutostart()),
        hardwareInfoProvider.overrideWith(
          (ref) async => HardwareInfo(
            totalMemoryMB: 16384,
            cpuCores: 8,
            cpuModel: 'test-cpu',
            osName: 'linux',
            osVersion: 'test',
          ),
        ),
        stackProberProvider.overrideWithValue((_) async => false),
        // Sistema si costruisce intera (settingsWholeTabCache): anche la
        // riga «Registro del motore», che con DS4 o Qwen sonderebbe il
        // motore vero.
        backendLiveStatusProvider.overrideWith(
          (ref) async => BackendLiveStatus.online,
        ),
      ],
      'ASPETTO',
    ),
  ];

  for (final dark in [false, true]) {
    final theme = dark ? 'dark' : 'light';

    for (final (name, tab, overrides, first) in groupedTabs) {
      testWidgets('$name: its first group and its line read on the page — '
          '$theme theme', (t) async {
        await _pumpPage(
          t,
          dark: dark,
          size: const Size(1280, 1200),
          settle: false,
          child: asInTheApp(tab),
          overrides: overrides,
        );
        final shot = await _shoot(t);

        final header = t.widget<SettingsGroupHeader>(
          find.byType(SettingsGroupHeader).first,
        );
        expect(header.label, first);
        final label = find.text(header.label);
        final ink = _inkOf(t, label);
        _expectReads(ink, shot.at(_leftOf(t, label)), first);
        if (dark) expect(ink, HudTheme.accent);
        final line = find.text(header.description);
        _expectReads(
          _inkOf(t, line),
          shot.at(_leftOf(t, line)),
          header.description,
        );
      });
    }
  }

  testWidgets('in the dark theme the chips paint what they painted before', (
    t,
  ) async {
    await _pumpPage(t, dark: true, child: _chips());
    final shot = await _shoot(t);

    for (final (key, chosen) in _chipCases) {
      _expectNear(
        shot.at(_surfaceOf(t, find.byKey(Key(key)))),
        chosen ? _darkChosen : _darkQuiet,
        key,
      );
    }
  });

  // Motore → Immagini e la pagina del registro del motore: le scelte a
  // segmenti senza colori loro prendevano le etichette del tema chiaro, nere
  // sul vetro viola della card: «Problemi (0)», spento, a 1,4:1 (e la scelta
  // Nessuno/ComfyUI di «Creare immagini», che col motore delle immagini non
  // c'è più, a 1,8:1). Le altre scelte a segmenti delle impostazioni hanno
  // il bianco al 70 %; spento, il bianco al 38 % del tema scuro: 3:1, per
  // un'etichetta che non si può scegliere.
  for (final dark in [false, true]) {
    final theme = dark ? 'dark' : 'light';

    // The GGUF menu of Qwen (2026-11-20): closed it sits on the engine card,
    // open its panel is the dark glass of the cards, 0.97 opaque, in both
    // themes. The open panel lives in the Overlay, outside the page this
    // file photographs: its ground is the panel over the worst page there
    // is, white.
    testWidgets('the Qwen model menu reads on its card and on its panel — '
        '$theme theme', (t) async {
      await _pumpPage(
        t,
        dark: dark,
        size: const Size(1280, 1400),
        overrides: [
          // Qwen up, as the menu reads it: the engines' probe. The menu is
          // only opened, so no start, stop or restart needs a fake door.
          enginesLiveProvider.overrideWith(
            (ref) async =>
                const EngineLive(up: {LocalAiBackend.llamacpp: true}),
          ),
          qwenLoadedModelProvider.overrideWith(
            (ref) async => '/m/Qwen3.8-27B-UD-Q4_K_XL.gguf',
          ),
          localServerControlProvider.overrideWithValue(
            LocalServerControl(
              runner: _NoProcess(),
              home: '/home/u',
              isLinux: true,
              pathExists: (_) => true,
            ),
          ),
        ],
        child: _inCard(const QwenModelDropdown()),
      );
      final shot = await _shoot(t);
      for (final text in [
        find.text('Normale'),
        find.text(QwenModel.normale.summary),
        find.text('Caricato'),
      ]) {
        final ground = shot.at(_leftOf(t, text));
        _expectReads(_paintedInk(t, shot, text, ground), ground, '$text');
      }

      await t.tap(find.byKey(const ValueKey('qwen-model.trigger')));
      await t.pumpAndSettle();
      final panel = t
          .widgetList<Material>(
            find.ancestor(
              of: find.text('Memoria').first,
              matching: find.byType(Material),
            ),
          )
          .map((m) => m.color)
          .whereType<Color>()
          .firstWhere((c) => c.a > 0.5);
      final ground = Color.alphaBlend(panel, Colors.white);
      for (final text in [
        find.text('Abliterated'),
        find.text('Memoria').first,
        find.text('abliterato da huihui-ai'),
        find.text('messo a punto, fuso e quantizzato da DavidAU'),
        // Abliterated and Turbo both say it, beside the loaded normale.
        find.text('Sceglierlo riavvia Qwen con questo GGUF').first,
      ]) {
        _expectReads(_inkOf(t, text), ground, '$text');
      }
      // A spec row: its label in the dim ink, its value in white.
      final row = t.renderObject<RenderParagraph>(
        find.textContaining('20,7 GB', findRichText: true).first,
      );
      final spans = <TextSpan>[];
      row.text.visitChildren((span) {
        if (span is TextSpan && (span.text ?? '').isNotEmpty) spans.add(span);
        return true;
      });
      expect(spans.map((s) => s.text), ['File ', '20,7 GB']);
      for (final span in spans) {
        _expectReads(span.style!.color!, ground, '«${span.text}»');
      }
    });

    // The deck stands on the page, not in a card: its intro reads on the
    // gradient, and its cards have the settings glass. In the light theme
    // white at 3 % on the violet gradient left the old tiles' text at 2–3:1.
    testWidgets('the engine deck reads on the page — $theme theme', (t) async {
      await _pumpEngines(t, dark: dark);
      await t.pump();
      await t.pump();
      final shot = await _shoot(t);

      Finder small(String engine, String name) => find.descendant(
        of: find.byKey(ValueKey('engine-small-$engine')),
        matching: find.text(name),
      );
      for (final text in [
        find.textContaining('Quattro motori'),
        find.text('Dove vive'),
        find.textContaining('Come funziona'),
        find.text('dal vivo'),
        find.text('In uso'),
        small('ollama', 'Ollama'),
        small('ds4', 'DwarfStar (DS4)'),
        small('custom', 'Personalizzato'),
      ]) {
        expect(text, findsOneWidget);
        _expectReads(_inkOf(t, text), shot.at(_leftOf(t, text)), '$text');
      }
    });

    // The image engine's deck where the Motore tab draws it, on the page
    // (spec 2026-11-23-image-engine-deck, §6): ComfyUI in use and on, its
    // big card, and the three small cards with their summaries over their
    // watermarks, ComfyUI-GGUF's urgent line among them. The watermarks are
    // ink: they only darken the card under the text.
    testWidgets('the image engine deck reads on the page — $theme theme', (
      t,
    ) async {
      await _pumpPage(
        t,
        dark: dark,
        size: const Size(1280, 1800),
        settle: false,
        settings: const ExtendedAppSettings(
          imageBackend: ExtendedAppSettings.imageBackendComfyui,
        ),
        overrides: [
          ...imagesFakes(
            folderIndex: deckIndex,
            comfyStats: comfyOnThisMachine,
            // ComfyUI-GGUF does not load: its loader lists nothing.
            comfyLoaders: loadersWithoutGguf,
          ),
          recipeStatesProvider.overrideWithValue(const AsyncValue.data([])),
          suggestionsClockProvider.overrideWithValue(() => deckNow),
          imageModelsFolderProvider.overrideWithValue((
            path: '/home/tester/ai/models/comfyui',
            home: '/home/tester',
          )),
        ],
        image: imageFakes(
          live: const ComfyLive(
            answers: true,
            stats: comfyOnThisMachine,
            queue: (running: 0, pending: 0),
          ),
          docker: FakeComfyContainerControl(lookup: ourComfyContainer()),
          setup: comfySetupOnThisMachine,
          deck: deckReads(gguf: false),
        ),
        child: const SingleChildScrollView(
          child: Padding(
            padding: EdgeInsets.only(top: 185),
            child: Padding(
              padding: EdgeInsets.all(24),
              child: ImageEngineDeck(wide: true),
            ),
          ),
        ),
      );
      for (var i = 0; i < 4; i++) {
        await t.pump(const Duration(milliseconds: 10));
      }
      final shot = await _shoot(t);

      Finder small(ImageDeckDoor door, String text) => find.descendant(
        of: find.byKey(ValueKey('image.deck.${door.name}')),
        matching: find.text(text),
      );
      for (final text in [
        // The big card.
        find.text('ComfyUI'),
        find.text('Dove vive'),
        find.text('Ricetta per la app'),
        // «Funzioni».
        small(ImageDeckDoor.functions, 'Funzioni'),
        small(ImageDeckDoor.functions, '12 pronte'),
        small(ImageDeckDoor.functions, 'su 219 in ComfyUI'),
        small(ImageDeckDoor.functions, 'Da testo a immagine'),
        small(ImageDeckDoor.functions, '4 / 31'),
        small(ImageDeckDoor.functions, 'ComfyUI-GGUF non si carica'),
        // «Modelli».
        small(ImageDeckDoor.models, 'Modelli'),
        small(ImageDeckDoor.models, '100,0 GB sul disco · 25 file'),
        small(ImageDeckDoor.models, 'Modelli completi'),
        small(ImageDeckDoor.models, '40,0 GB'),
        small(ImageDeckDoor.models, 'Liberi 1,8 TB'),
        // «Consigliati».
        small(ImageDeckDoor.suggestions, 'Consigliati'),
        small(ImageDeckDoor.suggestions, 'Flux.2 Klein 4B: Text to Image'),
        small(ImageDeckDoor.suggestions, '7,5 GB'),
        small(
          ImageDeckDoor.suggestions,
          'Hugging Face e Hugging Bay: alle 10:32',
        ),
      ]) {
        expect(text, findsOneWidget, reason: '$text');
        _expectReads(_inkOf(t, text), shot.at(_leftOf(t, text)), '$text');
      }
      // A pill's words on the pill's own fill.
      for (final words in [
        'Ci sta adesso',
        'Adesso lento: in parte sulla CPU',
      ]) {
        final pill = small(ImageDeckDoor.suggestions, words).first;
        final ground = shot.at(_leftOf(t, pill));
        _expectReads(_paintedInk(t, shot, pill, ground), ground, words);
      }
    });

    // The app's recipes, on the page «Funzioni» now, with ComfyUI on as on
    // this machine: a ready recipe's headline and FLUX.1 dev's «non
    // commerciale» chip on their rows.
    testWidgets('the recipes read on their rows — $theme theme', (t) async {
      await _pumpPage(
        t,
        dark: dark,
        size: const Size(1280, 3200),
        settings: const ExtendedAppSettings(
          imageBackend: ExtendedAppSettings.imageBackendComfyui,
        ),
        overrides: imagesFakes(
          comfyStats: comfyOnThisMachine,
          comfyLoaders: loadersOnThisMachine,
        ),
        child: _inCard(const RecipeRows()),
      );
      final shot = await _shoot(t);

      for (final (what, text) in [
        ('«Pronta»', find.text('Pronta · 6,5 GB')),
        ('«Mancano»', find.text("Mancano 2 file · 19 GB (il VAE c'è già)")),
      ]) {
        expect(text, findsOneWidget, reason: what);
        _expectReads(_inkOf(t, text), shot.at(_leftOf(t, text)), what);
      }
      // The chip's words on the chip's own fill.
      final chip = find.text('non commerciale');
      expect(chip, findsOneWidget);
      final ground = shot.at(_leftOf(t, chip));
      _expectReads(_paintedInk(t, shot, chip, ground), ground, 'chip');
    });

    // The machine strip sits on the page, under the IMMAGINI header of the
    // right column, outside any card: its line and its «Dettagli» on the
    // gradient, as the header's line under it.
    testWidgets('the machine line reads on the page — $theme theme', (t) async {
      await _pumpPage(
        t,
        dark: dark,
        settle: false,
        overrides: imagesFakes(now: nowDs4At22),
        child: const Padding(
          padding: EdgeInsets.only(left: 710, top: 420),
          child: SizedBox(width: 520, child: MachineStrip()),
        ),
      );
      final shot = await _shoot(t);

      final line = find.byKey(const ValueKey('images.machine.line'));
      expect(line, findsOneWidget);
      _expectReads(_inkOf(t, line), shot.at(_leftOf(t, line)), 'machine line');
      final details = find.text('Dettagli');
      final ground = shot.at(_leftOf(t, details));
      _expectReads(_paintedInk(t, shot, details, ground), ground, '«Dettagli»');
    });

    // «Leggere le immagini» with no reader: its status line is amber on the
    // card, the warning it is.
    testWidgets('the amber status line reads on its card — $theme theme', (
      t,
    ) async {
      await _pumpPage(
        t,
        dark: dark,
        size: const Size(1280, 1400),
        settings: const ExtendedAppSettings(aiBackendPreset: 'ds4'),
        overrides: [
          ollamaAdminProvider.overrideWithValue(fakeOllamaAdmin(models: [])),
          ollamaInventoryRefreshProvider.overrideWithValue(null),
          enginesLiveProvider.overrideWith(
            (ref) async => const EngineLive(up: {LocalAiBackend.ds4: true}),
          ),
          ...imagesFakes(software: ollamaOn),
        ],
        child: _inCard(const ReadingImagesSection()),
      );
      final shot = await _shoot(t);

      final status = find.text(
        "Adesso nessuno: un'immagine allegata arriva al modello solo come "
        'percorso.',
      );
      expect(status, findsOneWidget);
      expect(_inkOf(t, status), HudTheme.amber);
      _expectReads(_inkOf(t, status), shot.at(_leftOf(t, status)), 'status');
    });

    // «Consigliati per questa macchina» with DS4 holding the GPU and «Mostra
    // tutti» open: a pill of each tone (fits, slow or at rest, does not
    // suit) on its row, and the line under a row.
    testWidgets('the three pill tones read on their row — $theme theme', (
      t,
    ) async {
      await _pumpPage(
        t,
        dark: dark,
        size: const Size(1280, 2400),
        settings: const ExtendedAppSettings(aiBackendPreset: 'ds4'),
        overrides: [
          ollamaAdminProvider.overrideWithValue(fakeOllamaAdmin(models: [])),
          ollamaInventoryRefreshProvider.overrideWithValue(null),
          ...imagesFakes(now: nowDs4At22, software: ollamaOn),
        ],
        child: _inCard(const ReaderSuggestions()),
      );
      await t.tap(find.text('Mostra tutti (7)'));
      await t.pumpAndSettle();
      final shot = await _shoot(t);

      for (final words in [
        'Ci sta adesso accanto a DS4',
        'Adesso lento: in parte sulla CPU',
        'Ci sta a motore fermo',
        "La licenza non vale per chi vive nell'UE",
      ]) {
        final text = find.text(words).first;
        // Inside the pill, before its words: its own fill on the row.
        final ground = shot.at(_leftOf(t, text));
        _expectReads(_paintedInk(t, shot, text, ground), ground, words);
      }
      // The small print of a row, on the row's own white.
      for (final line in [
        find.textContaining("Nell'archivio di Ollama").first,
        find.text('Uso generale · Leggero').first,
      ]) {
        _expectReads(_inkOf(t, line), shot.at(_leftOf(t, line)), '$line');
      }
    });

    // Why a row's download waits, in amber on the row's own white.
    testWidgets('a row says why it waits, readably — $theme theme', (t) async {
      await _pumpPage(
        t,
        dark: dark,
        size: const Size(1280, 2400),
        settings: const ExtendedAppSettings(aiBackendPreset: 'ds4'),
        overrides: [
          ollamaAdminProvider.overrideWithValue(fakeOllamaAdmin()),
          ollamaInventoryRefreshProvider.overrideWithValue(null),
          ...imagesFakes(software: const SoftwareFacts()),
        ],
        child: _inCard(const ReaderSuggestions()),
      );
      final shot = await _shoot(t);

      // No ollama.service on this page's machine (_pumpPage's unit).
      final why = find
          .text(
            'Ollama non risponde. Avvialo come l\'hai installato, o '
            'installalo da «Installazione di Ollama».',
          )
          .first;
      _expectReads(_inkOf(t, why), shot.at(_leftOf(t, why)), 'blocker');
    });

    // A reader in use and a download that failed, on their rows.
    testWidgets('«In uso» and a failure read on their row — $theme theme', (
      t,
    ) async {
      final reader = catalogEntryById('qwen3-vl-4b')!;
      final ocr = catalogEntryById('glm-ocr-q8')!;
      await _pumpPage(
        t,
        dark: dark,
        size: const Size(1280, 2400),
        settings: const ExtendedAppSettings(
          aiBackendPreset: 'ds4',
          ollamaVisionModel: 'qwen3-vl:4b',
        ),
        overrides: [
          ollamaAdminProvider.overrideWithValue(
            fakeOllamaAdmin(
              models: [
                OllamaInstalledModel(
                  name: reader.ollamaTag!,
                  sizeBytes: reader.downloadBytes,
                  capabilities: const ['completion', 'vision'],
                ),
              ],
            ),
          ),
          ollamaInventoryRefreshProvider.overrideWithValue(null),
          ...imagesFakes(
            now: nowDs4At22,
            software: ollamaOn,
            pullClient: FakeOllamaPullClient(
              answer: const PullFailed(
                'Ollama non risponde su 127.0.0.1:11434',
              ),
            ),
          ),
        ],
        child: _inCard(const ReaderSuggestions()),
      );
      await t.tap(find.text('Scarica · ${sizeGb(ocr.downloadBytes)} GB'));
      await t.pumpAndSettle();
      final shot = await _shoot(t);

      for (final text in [
        find.text('In uso'),
        find.text(
          'Scaricamento interrotto: Ollama non risponde su 127.0.0.1:11434.',
        ),
      ]) {
        expect(text, findsOneWidget);
        _expectReads(_inkOf(t, text), shot.at(_leftOf(t, text)), '$text');
      }
    });

    testWidgets('with no video card, its sentence reads on the page — $theme '
        'theme', (t) async {
      await _pumpPage(
        t,
        dark: dark,
        settle: false,
        overrides: imagesFakes(profile: noGpu, now: null),
        child: const Padding(
          padding: EdgeInsets.only(left: 710, top: 420),
          child: SizedBox(width: 520, child: MachineStrip()),
        ),
      );
      final shot = await _shoot(t);

      final sentence = find.textContaining('Nessuna scheda video:');
      expect(sentence, findsOneWidget);
      _expectReads(
        _inkOf(t, sentence),
        shot.at(_leftOf(t, sentence)),
        'no video card',
      );
    });

    testWidgets('«Problemi (0)», off, still shows on the log card — $theme '
        'theme', (t) async {
      await _pumpPage(
        t,
        dark: dark,
        settle: false,
        child: SingleChildScrollView(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: SizedBox(
              width: 900,
              child: Ds4LogPanel(
                refreshEvery: const Duration(hours: 1),
                readLog: (_) async => 'srv  main: server is listening',
              ),
            ),
          ),
        ),
        overrides: [
          enginesLiveProvider.overrideWith(
            (ref) async => const EngineLive(up: {LocalAiBackend.ds4: true}),
          ),
        ],
      );
      final shot = await _shoot(t);

      final label = find.text('Problemi (0)');
      expect(label, findsOneWidget);
      final ground = shot.at(_leftOf(t, label));
      final ink = _paintedInk(t, shot, label, ground);
      expect(
        _contrast(ink, ground),
        greaterThanOrEqualTo(3.0),
        reason:
            '«Problemi (0)»: $ink on ${_rgb(ground)} is '
            '${_contrast(ink, ground).toStringAsFixed(2)}:1',
      );
    });
  }

  // ---------------------------------------------------------------------------
  // Strumenti → «Browser»: the two engines of the browser.
  // ---------------------------------------------------------------------------

  // Its SegmentedButton said no colour, so Material painted the choice that
  // is off with the theme's onSurface: near-black in the light theme,
  // «Chrome DevTools» at 1.8:1 on the violet glass; and the chosen one, in
  // both themes, dark on violet at 3.7:1. It wears the colours of the other
  // choices of the settings now («Dove gira», «Prudenza»): white 70 % when
  // off, white on coral when chosen.
  for (final dark in [false, true]) {
    final theme = dark ? 'dark' : 'light';

    testWidgets('the engines of «Browser» read on their card — $theme theme', (
      t,
    ) async {
      await _pumpPage(
        t,
        dark: dark,
        size: const Size(1280, 1200),
        settle: false,
        child: asInTheApp(const ToolsTab()),
        overrides: [
          notebookLmClientProvider.overrideWithValue(
            NotebookLmClient(
              run: (_, _) async => ProcessResult(1, 0, '[]', ''),
            ),
          ),
          searxngProbeProvider.overrideWithValue((_) async => false),
          vaultSupportedProvider.overrideWithValue(false),
        ],
      );
      final shot = await _shoot(t);

      // Playwright is the default: the chosen one.
      for (final label in ['Playwright', 'Chrome DevTools']) {
        final text = find.text(label);
        expect(text, findsOneWidget, reason: label);
        // The segment's own fill, in the gap before the label.
        final ground = shot.at(_leftOf(t, text));
        _expectReads(_paintedInk(t, shot, text, ground), ground, label);
      }
      // The chosen engine on the coral of every chosen thing in the
      // settings, as the chips paint it.
      if (dark) {
        _expectNear(
          shot.at(_leftOf(t, find.text('Playwright'))),
          _darkChosen,
          'Playwright, chosen',
        );
      }
    });
  }
}
