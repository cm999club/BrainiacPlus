import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:brainiac_plus/core/platform/package_service.dart';
import 'package:brainiac_plus/core/project_recipes/app_type.dart';
import 'package:brainiac_plus/core/project_recipes/catalogue.dart';
import 'package:brainiac_plus/core/project_recipes/project_outcome.dart';
import 'package:brainiac_plus/core/services/toolchain_probe.dart';
import 'package:brainiac_plus/core/theme/app_icons.dart';
import 'package:brainiac_plus/core/theme/app_theme.dart';
import 'package:brainiac_plus/core/theme/colors.dart';
import 'package:brainiac_plus/core/theme/contrast.dart';
import 'package:brainiac_plus/core/theme/glass_chips.dart';
import 'package:brainiac_plus/features/activity/controllers/activity_log_controller.dart';
import 'package:brainiac_plus/features/activity/models/activity_entry.dart';
import 'package:brainiac_plus/features/activity/recent_activity_screen.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/knowledge_graph.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/knowledge_graph_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/screens/agent_runs_screen.dart';
import 'package:brainiac_plus/features/ai_assistant/usage/usage_ledger.dart';
import 'package:brainiac_plus/features/ai_assistant/usage/usage_providers.dart';
import 'package:brainiac_plus/features/ai_assistant/usage/usage_screen.dart';
import 'package:brainiac_plus/features/automation/controllers/automation_controller.dart';
import 'package:brainiac_plus/features/automation/controllers/automation_view_providers.dart';
import 'package:brainiac_plus/features/automation/services/automation_gate.dart';
import 'package:brainiac_plus/features/automation/widgets/automation_editor.dart';
import 'package:brainiac_plus/features/dashboard/controllers/projects_provider.dart';
import 'package:brainiac_plus/features/dashboard/services/project_architect.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/hud_theme.dart';
import 'package:brainiac_plus/features/dashboard/widgets/new_project/step_idea.dart';
import 'package:brainiac_plus/features/dashboard/widgets/new_project/step_plan.dart';
import 'package:brainiac_plus/features/settings/providers/llm_client_provider.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The chips outside Impostazioni, read off the pixels, in both themes.
///
/// The app follows the desktop (`ThemeMode.system`). Material 3 paints a
/// chip's own Material with `colorScheme.surface` first: the dusk glass in
/// the dark theme, near-white (242,242,247) in the light one. Left to the
/// defaults, a chosen chip was the violet `secondaryContainer` under the
/// black `onSecondaryContainer`, 3.7:1 in both themes, and a resting one a
/// white pill on the night of the plancia in the light theme; the screens
/// that had colours of their own laid white labels on that near-white.
///
/// These tests pump the real screens on the background each paints, render
/// them, and measure each label against the pixel under it (WCAG AA asks
/// 4.5:1 of text, 3:1 of an icon). The dark theme is the one the user sees:
/// a resting chip there paints what it painted on the code of 2026-10-25,
/// within 6 per channel, and keeps its label.

final _page = GlobalKey();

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

/// The colour a piece of text or an icon is drawn with, after every
/// inherited style.
Color _inkOf(WidgetTester t, Finder paragraph) =>
    t.renderObject<RenderParagraph>(paragraph).text.style!.color!;

/// The colour [paragraph] is painted with, as it reaches the screen: of the
/// pixels inside it, the one that stands apart most from [ground]. The test
/// font draws every glyph as a solid box, so that pixel is the ink at full
/// strength, after whatever the chip did to it — Material paints the label
/// and the avatar of a chip that is off at 38 %, over the colour they say.
Color _paintedInk(WidgetTester t, _Shot shot, Finder paragraph, Color ground) {
  final r = t.getRect(paragraph);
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

/// Of the pixels of the column through [chip]'s middle, around the top of
/// its shape, the one that stands apart most from [ground]: its outline.
Color _paintedEdge(WidgetTester t, _Shot shot, Finder chip, Color ground) {
  final r = _shapeOf(t, chip);
  var edge = ground;
  var most = 1.0;
  for (var y = r.top.floor() - 1; y <= r.top.ceil() + 1; y++) {
    final c = shot.at(Offset(r.center.dx, y.toDouble()));
    final ratio = contrastRatio(c, ground);
    if (ratio > most) {
      edge = c;
      most = ratio;
    }
  }
  return edge;
}

/// WCAG contrast of [ink], translucent or not, drawn on [ground].
double _contrast(Color ink, Color ground) =>
    contrastRatio(Color.alphaBlend(ink, ground), ground);

(int, int, int) _rgbOf(Color c) =>
    ((c.r * 255).round(), (c.g * 255).round(), (c.b * 255).round());

void _expectAtLeast(double ratio, Color ink, Color ground, String what) {
  expect(
    _contrast(ink, ground),
    greaterThanOrEqualTo(ratio),
    reason:
        '$what: ink $ink on ${_rgbOf(ground)} is '
        '${_contrast(ink, ground).toStringAsFixed(2)}:1',
  );
}

/// [painted] is [want], give or take the rounding of a render.
void _expectNear(Color painted, (int, int, int) want, String what) {
  final got = _rgbOf(painted);
  final ok =
      (got.$1 - want.$1).abs() <= 6 &&
      (got.$2 - want.$2).abs() <= 6 &&
      (got.$3 - want.$3).abs() <= 6;
  expect(ok, isTrue, reason: '$what: painted $got, expected about $want');
}

/// The app's own themes, as `ThemeMode.system` would pick them, and the
/// page rendered whole.
Widget _app(bool dark, Widget home, List<Override> overrides) => ProviderScope(
  overrides: overrides,
  child: MaterialApp(
    theme: AppTheme.lightTheme,
    darkTheme: AppTheme.darkTheme,
    themeMode: dark ? ThemeMode.dark : ThemeMode.light,
    home: RepaintBoundary(key: _page, child: home),
  ),
);

/// What the dark theme painted under a resting chip, measured on the code
/// of 2026-10-25: the chip's own Material in `colorScheme.surface`, the
/// dusk glass, and nothing on it. «Crea automazione» laid white 10 % on it
/// (63, 59, 98); its successor, the automation editor, keeps the bare glass
/// of GlassChipTheme and only softens the outline (white 35 %).
const _darkGlass = (42, 37, 80);

/// The chosen chip, wherever it is: coral 30 % on the glass, the chosen
/// chip of Impostazioni.
const _chosen = (103, 56, 79);

/// A resting chip in keyboard focus, in the dark theme: the theme's
/// focusColor, white 12 %, on the glass.
const _darkGlassFocused = (68, 64, 101);

/// The outline Material gave a chip that is off in the dark theme, measured
/// on its defaults: onSurface (white) at 12 %, which the chip draws twice —
/// its Ink and its Material both paint the shape's side — on the glass.
const _darkOffEdge = (91, 87, 120);

/// The most Material lets a chip that is off show: its label and avatar are
/// painted at 38 %, so even white on the glass is 3.34:1.
const _offCap = 3.3;

class _SeededGraph extends KnowledgeGraphController {
  _SeededGraph(KnowledgeGraph graph) : super() {
    state = graph;
  }
}

class _SeededActivityLog extends ActivityLogController {
  _SeededActivityLog(List<ActivityEntry> entries) {
    for (final e in entries.reversed) {
      log(e);
    }
  }
}

class _EmptyLedger implements UsageLedger {
  @override
  Future<void> append(UsageRecord record) async {}
  @override
  Future<List<UsageRecord>> readAll() async => [];
}

/// One screen that shows chips: how to pump it, and what its resting chips
/// were in the dark theme.
class _Site {
  const _Site({
    required this.name,
    required this.pump,
    required this.darkRest,
    required this.darkRestInk,
  });

  final String name;
  final Future<void> Function(WidgetTester t, bool dark) pump;

  /// The surface of a resting chip in the dark theme, before.
  final (int, int, int) darkRest;

  /// The label of a resting chip in the dark theme, before.
  final Color darkRestInk;
}

Future<void> _view(WidgetTester t, Size size) async {
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
}

Future<void> _pumpAgentRuns(WidgetTester t, bool dark) async {
  await _view(t, const Size(1280, 800));
  final g = KnowledgeGraph()
    ..upsertNode(
      GraphNode(
        id: 'task:a',
        type: NodeType.task,
        label: 'una esecuzione',
        props: {
          'outcome': 'failed',
          'startedAt': DateTime.utc(2026, 10, 24, 10).toIso8601String(),
          'durationMs': '4200',
          'source': 'inline',
        },
      ),
    );
  await t.pumpWidget(
    _app(dark, const AgentRunsScreen(), [
      knowledgeGraphProvider.overrideWith((ref) => _SeededGraph(g)),
    ]),
  );
  await t.pumpAndSettle();
}

/// [prices]: the stored usage settings; none is Sonnet 5.5, chosen.
Future<void> _pumpUsage(
  WidgetTester t,
  bool dark, {
  Map<String, Object>? prices,
}) async {
  SharedPreferences.setMockInitialValues({
    if (prices != null) 'usage_settings_v1': jsonEncode(prices),
  });
  await _view(t, const Size(1400, 1800));
  await t.pumpWidget(
    _app(dark, UsageScreen(now: () => DateTime(2026, 10, 25, 18)), [
      usageLedgerProvider.overrideWithValue(_EmptyLedger()),
    ]),
  );
  await t.pumpAndSettle();
}

Future<void> _pumpActivity(WidgetTester t, bool dark) async {
  await _view(t, const Size(1280, 800));
  ActivityEntry entry(ActivityType type) => ActivityEntry(
    type: type,
    title: 'Fatto',
    description: 'qualcosa',
    timestamp: DateTime(2026, 10, 25),
  );
  await t.pumpWidget(
    _app(dark, const RecentActivityScreen(), [
      activityLogProvider.overrideWith(
        (ref) => _SeededActivityLog([
          entry(ActivityType.terminal),
          entry(ActivityType.packages),
        ]),
      ),
    ]),
  );
  await t.pumpAndSettle();
}

/// The automation editor, opened empty to create one: the «Quando» chips,
/// «Ogni sera» chosen. (Its templates are quiet buttons now, not chips: ten
/// outlined pills above the instruction outweighed the field that counts.)
/// It wears the night in both themes (the app's dark theme holds inside
/// it), so its resting chips are GlassChipTheme's bare glass with a white
/// label — EditorChipTheme only softens the outline (white 35 %) and lays a
/// 20 % focus veil. The editor is drawn on the page here, not in its
/// dialog: the dialog would sit outside the boundary the test reads.
Future<void> _pumpAutomation(WidgetTester t, bool dark) async {
  await _view(t, const Size(1280, 1000));
  await t.pumpWidget(
    _app(
      dark,
      const Scaffold(
        backgroundColor: HudTheme.background,
        body: AutomationEditor(),
      ),
      [
        automationGateProvider.overrideWithValue(AutomationGate.open),
        automationClockProvider.overrideWith(
          (ref) => AutomationClock(
            now: () => DateTime(2026, 11, 3, 7),
            ticking: false,
          ),
        ),
        workspaceProjectsProvider.overrideWith((ref) async => const []),
      ],
    ),
  );
  await t.pumpAndSettle();
  await t.tap(find.byKey(const ValueKey('auto.editor.schedule.evening')));
  await t.pumpAndSettle();
}

/// «Il piano» of the new project wizard, as the narrow window shows it: on
/// the plancia's night. [picking] holds the folder picker open; [onPick]
/// hears each time it is asked for.
Future<void> _pumpStepPlan(
  WidgetTester t,
  bool dark, {
  Completer<String?>? picking,
  void Function()? onPick,
  IdeaResult? idea,
}) async {
  final root = Directory.systemTemp.createTempSync('chips');
  addTearDown(() => root.deleteSync(recursive: true));
  await _view(t, const Size(1400, 2400));
  await t.pumpWidget(
    _app(
      dark,
      Scaffold(
        backgroundColor: HudTheme.background,
        body: StepPlan(
          idea:
              idea ??
              IdeaResult(
                intent: 'bollette',
                proposal: ProjectProposal(
                  name: 'bollette',
                  type: AppType.api,
                  recipe: recipeById('api.fastapi')!,
                  recipeWasDefaulted: false,
                  description: 'Tiene le bollette',
                  features: const ['Elenco bollette'],
                ),
              ),
          onBack: () {},
          onCreate: (_) {},
        ),
      ),
      [
        creationRootsProvider.overrideWithValue([root.path, '/srv/progetti']),
        suggestedPortProvider.overrideWith((ref) async => 5101),
        llmAvailabilityProvider.overrideWith((ref) async => true),
        dockerCheckProvider.overrideWith(
          (ref) async => const ToolCheck('docker', ToolState.ok),
        ),
        recipeToolsProvider.overrideWith((ref, id) async => const []),
        // Nothing in a test reaches apt, polkit or a real file dialog.
        packageInstallerProvider.overrideWithValue(
          (names) async => const PackageActionResult(ok: true, message: 'ok'),
        ),
        rootPickerProvider.overrideWithValue(() {
          onPick?.call();
          return (picking ?? Completer<String?>()).future;
        }),
      ],
    ),
  );
  await t.pumpAndSettle();
  // The type and the folder are under «Altre opzioni», closed at first.
  final options = find.byKey(const ValueKey('np.options'));
  await t.ensureVisible(options);
  await t.tap(options);
  await t.pumpAndSettle();
}

final _sites = [
  const _Site(
    name: 'Esecuzioni degli agenti',
    pump: _pumpAgentRuns,
    darkRest: _darkGlass,
    darkRestInk: Colors.white,
  ),
  const _Site(
    name: 'Consumi e risparmio',
    pump: _pumpUsage,
    darkRest: _darkGlass,
    darkRestInk: Colors.white,
  ),
  _Site(
    name: 'Consumi e risparmio, prezzi a mano',
    pump: (t, dark) => _pumpUsage(t, dark, prices: {'presetId': 'custom'}),
    darkRest: _darkGlass,
    darkRestInk: Colors.white,
  ),
  // «Attività recenti» said white 70 % on a resting chip (and so did «Crea
  // automazione», gone with the old wizard); the others left the dark
  // theme's onSurfaceVariant, white.
  const _Site(
    name: 'Attività recenti',
    pump: _pumpActivity,
    darkRest: _darkGlass,
    darkRestInk: Colors.white70,
  ),
  // The editor that replaced it: «Quando» on the bare glass, white labels
  // (and, once «Altro…» does not understand, the phrases to tap).
  const _Site(
    name: 'Nuova automazione, «Quando»',
    pump: _pumpAutomation,
    darkRest: _darkGlass,
    darkRestInk: Colors.white,
  ),
  const _Site(
    name: 'Nuovo progetto, il piano',
    pump: _pumpStepPlan,
    darkRest: _darkGlass,
    darkRestInk: Colors.white,
  ),
  // The quick choices of a reel: format, length, tone.
  _Site(
    name: 'Nuovo progetto, le scelte',
    pump: (t, dark) => _pumpStepPlan(
      t,
      dark,
      idea: IdeaResult(intent: 'il pane', outcome: outcomeById('reel')),
    ),
    darkRest: _darkGlass,
    darkRestInk: Colors.white,
  ),
];

/// Every chip on the page.
final _anyChip = find.byWidgetPredicate(
  (w) => w is ChoiceChip || w is ActionChip || w is Chip,
);

bool _chosenOf(Widget chip) => chip is ChoiceChip && chip.selected;

bool _enabledOf(Widget chip) => switch (chip) {
  ChoiceChip(:final onSelected) => onSelected != null,
  ActionChip(:final onPressed) => onPressed != null,
  _ => true,
};

/// The chip as drawn: its rounded shape, without the tap target around it.
Rect _shapeOf(WidgetTester t, Finder chip) =>
    t.getRect(find.descendant(of: chip, matching: find.byType(Ink)).first);

/// A point of [chip]'s own surface: inside its rounded border, clear of its
/// label and of its avatar.
Offset _surfaceOf(WidgetTester t, Finder chip) {
  final r = _shapeOf(t, chip);
  return Offset(r.left + 4, r.center.dy);
}

/// The paragraphs of [chip]'s label: its Text widgets, not the icon glyph.
Finder _labelsOf(Finder chip) => find.descendant(
  of: chip,
  matching: find.descendant(
    of: find.byType(Text),
    matching: find.byType(RichText),
  ),
);

/// The glyph of [chip]'s avatar, if it has one.
Finder _avatarOf(Finder chip) => find.descendant(
  of: find.descendant(of: chip, matching: find.byType(Icon)),
  matching: find.byType(RichText),
);

/// Each chip on the page, one after the other.
Iterable<Finder> _chips() sync* {
  final n = _anyChip.evaluate().length;
  for (var i = 0; i < n; i++) {
    yield _anyChip.at(i);
  }
}

String _nameOf(WidgetTester t, Finder chip) => _labelsOf(chip)
    .evaluate()
    .map((e) => (e.renderObject! as RenderParagraph).text.toPlainText())
    .join(' ');

/// Every label of every chip on the page reads at 4.5:1 on its chip, and
/// every avatar at 3:1: as painted, not as said.
Future<void> _expectChipsRead(WidgetTester t, String where) async {
  final shot = await _shoot(t);
  expect(_anyChip, findsWidgets, reason: where);
  for (final chip in _chips()) {
    final name = '$where «${_nameOf(t, chip)}»';
    final ground = shot.at(_surfaceOf(t, chip));
    final labels = _labelsOf(chip);
    expect(labels, findsWidgets, reason: name);
    for (var i = 0; i < labels.evaluate().length; i++) {
      _expectAtLeast(
        wcagAaRatio,
        _paintedInk(t, shot, labels.at(i), ground),
        ground,
        name,
      );
    }
    final avatar = _avatarOf(chip);
    if (avatar.evaluate().isNotEmpty) {
      _expectAtLeast(
        3,
        _paintedInk(t, shot, avatar.first, ground),
        ground,
        '$name avatar',
      );
    }
  }
}

/// [chip] in keyboard focus, as a Tab would leave it.
Future<void> _focus(WidgetTester t, Finder chip) async {
  FocusManager.instance.highlightStrategy =
      FocusHighlightStrategy.alwaysTraditional;
  addTearDown(
    () => FocusManager.instance.highlightStrategy =
        FocusHighlightStrategy.automatic,
  );
  Focus.of(
    t.element(find.descendant(of: chip, matching: find.byType(Ink)).first),
  ).requestFocus();
  await t.pumpAndSettle();
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  for (final site in _sites) {
    for (final dark in [false, true]) {
      final theme = dark ? 'dark' : 'light';

      testWidgets('${site.name}: every chip reads on its own surface — '
          '$theme theme', (t) async {
        await site.pump(t, dark);
        await _expectChipsRead(t, site.name);
      });

      testWidgets('${site.name}: the chips wear the dusk glass, and a chosen '
          'one the coral of the others — $theme theme', (t) async {
        await site.pump(t, dark);
        final shot = await _shoot(t);
        var chosen = 0;
        for (final chip in _chips()) {
          final w = t.widget(chip);
          final name = '${site.name} «${_nameOf(t, chip)}»';
          final painted = shot.at(_surfaceOf(t, chip));
          if (_chosenOf(w)) {
            chosen++;
            _expectNear(painted, _chosen, '$name, chosen');
          } else if (_enabledOf(w)) {
            // Resting: in the light theme too, what the dark one paints.
            _expectNear(painted, site.darkRest, name);
          }
        }
        // «Prezzi a mano» chose none of the presets.
        if (!site.name.contains('a mano')) {
          expect(chosen, greaterThan(0), reason: site.name);
        }
      });
    }

    // The dark theme is the one the user sees: a resting chip keeps the
    // label it had.
    testWidgets('${site.name}: in the dark theme a resting chip keeps its '
        'label', (t) async {
      await site.pump(t, true);
      for (final chip in _chips()) {
        final w = t.widget(chip);
        if (_chosenOf(w) || !_enabledOf(w)) continue;
        final labels = _labelsOf(chip);
        for (var i = 0; i < labels.evaluate().length; i++) {
          expect(
            _inkOf(t, labels.at(i)),
            site.darkRestInk,
            reason: '${site.name} «${_nameOf(t, chip)}»',
          );
        }
      }
    });
  }

  for (final dark in [false, true]) {
    final theme = dark ? 'dark' : 'light';

    testWidgets('a hovered chip still reads — $theme theme', (t) async {
      await _pumpAgentRuns(t, dark);
      final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);

      for (final chip in _chips()) {
        await mouse.moveTo(t.getCenter(chip));
        await t.pumpAndSettle();
        final shot = await _shoot(t);
        final ground = shot.at(_surfaceOf(t, chip));
        final label = _labelsOf(chip).first;
        _expectAtLeast(
          wcagAaRatio,
          _paintedInk(t, shot, label, ground),
          ground,
          '«${_nameOf(t, chip)}» hovered',
        );
      }
    });

    // The InkWell of a chip with a colour of its own lays the theme's
    // focusColor on it: black 12 % in the light theme, which on the glass
    // does not show. The chips take the dark theme's, white 12 %.
    testWidgets('a chip in keyboard focus lights up as in the dark theme, and '
        'still reads — $theme theme', (t) async {
      await _pumpAgentRuns(t, dark);
      final chip = _chips().firstWhere((c) => !_chosenOf(t.widget(c)));
      await _focus(t, chip);

      final shot = await _shoot(t);
      final ground = shot.at(_surfaceOf(t, chip));
      _expectNear(ground, _darkGlassFocused, '«${_nameOf(t, chip)}» focused');
      _expectAtLeast(
        wcagAaRatio,
        _paintedInk(t, shot, _labelsOf(chip).first, ground),
        ground,
        '«${_nameOf(t, chip)}» focused',
      );
    });

    // While the folder dialog is open, «Altra cartella…» stays on: the
    // dialog opens one at a time all the same. Material paints the label
    // and avatar of a chip that is off at 38 %, and at 38 % no label reads
    // on the glass: 3.34:1 at most, white.
    testWidgets('«Altra cartella…», while the folder dialog is open, still '
        'reads, and a second tap opens no second dialog — $theme theme', (
      t,
    ) async {
      final picking = Completer<String?>();
      var picks = 0;
      await _pumpStepPlan(t, dark, picking: picking, onPick: () => picks++);
      final other = find.byKey(const ValueKey('np.rootPick'));
      await t.ensureVisible(other);
      await t.tap(other);
      await t.pumpAndSettle();
      await t.tap(other);
      await t.pumpAndSettle();
      expect(picks, 1);

      final shot = await _shoot(t);
      final ground = shot.at(_surfaceOf(t, other));
      _expectAtLeast(
        wcagAaRatio,
        _paintedInk(t, shot, _labelsOf(other).first, ground),
        ground,
        '«Altra cartella…» while picking',
      );
      _expectAtLeast(
        3,
        _paintedInk(t, shot, _avatarOf(other).first, ground),
        ground,
        '«Altra cartella…» while picking, its icon',
      );
      _expectNear(ground, _darkGlass, '«Altra cartella…» while picking');
      picking.complete(null);
      await t.pumpAndSettle();
    });

    // No chip of the app is off where it has to be read. One that is off
    // all the same gets the most Material leaves it: a white label (3.34:1
    // on the glass at 38 %), a white icon (an icon asks 3:1) and the faint
    // outline Material gave it, not the white one of a chip that can be
    // tapped.
    testWidgets('a chip that is off gets the most of its 38 %, and the faint '
        'outline — $theme theme', (t) async {
      await _view(t, const Size(800, 400));
      await t.pumpWidget(
        _app(
          dark,
          Scaffold(
            backgroundColor: HudTheme.background,
            body: Center(
              child: GlassChipTheme(
                child: Wrap(
                  spacing: 8,
                  children: [
                    ActionChip(
                      key: const ValueKey('off'),
                      avatar: const Icon(AppIcons.folderOpen, size: 15),
                      iconTheme: GlassChips.avatar(enabled: false),
                      label: const Text('Spento'),
                      onPressed: null,
                    ),
                    ActionChip(
                      key: const ValueKey('on'),
                      avatar: const Icon(AppIcons.folderOpen, size: 15),
                      iconTheme: GlassChips.avatar(),
                      label: const Text('Acceso'),
                      onPressed: () {},
                    ),
                  ],
                ),
              ),
            ),
          ),
          const [],
        ),
      );
      await t.pumpAndSettle();
      final off = find.byKey(const ValueKey('off'));
      final on = find.byKey(const ValueKey('on'));

      final shot = await _shoot(t);
      final ground = shot.at(_surfaceOf(t, off));
      _expectNear(ground, _darkGlass, 'a chip that is off');
      _expectAtLeast(
        _offCap,
        _paintedInk(t, shot, _labelsOf(off).first, ground),
        ground,
        'a chip that is off',
      );
      _expectAtLeast(
        3,
        _paintedInk(t, shot, _avatarOf(off).first, ground),
        ground,
        'a chip that is off, its icon',
      );
      _expectNear(
        _paintedEdge(t, shot, off, ground),
        _darkOffEdge,
        'a chip that is off, its outline',
      );
      _expectNear(_paintedEdge(t, shot, on, ground), (
        255,
        255,
        255,
      ), 'a chip that is on, its outline');
    });
  }

  // In the automation editor the coral is kept for what acts: six coral
  // glyphs on resting «Quando» chips, beside the chosen chip, the focused
  // field, the eyebrow and the primary, made the action colour mean
  // nothing. A resting glyph is the body white; the chosen one turns white.
  testWidgets('a resting «Quando» chip of the automation editor wears a '
      'white glyph, not the coral, and still reads at 3:1', (t) async {
    await _pumpAutomation(t, true);
    final morning = find.byKey(const ValueKey('auto.editor.schedule.morning'));
    final evening = find.byKey(const ValueKey('auto.editor.schedule.evening'));
    expect(
      _inkOf(t, _avatarOf(morning).first),
      Colors.white.withValues(alpha: 0.75),
    );
    expect(_inkOf(t, _avatarOf(evening).first), Colors.white);

    final shot = await _shoot(t);
    final ground = shot.at(_surfaceOf(t, morning));
    _expectAtLeast(
      3,
      _paintedInk(t, shot, _avatarOf(morning).first, ground),
      ground,
      '«Ogni mattina» at rest, its icon',
    );
  });

  testWidgets('the coral of the brand stays the icon of a resting type chip '
      'in the dark theme, and a chosen one turns white', (t) async {
    await _pumpStepPlan(t, true);
    await t.tap(find.byKey(const ValueKey('np.typeChange')));
    await t.pumpAndSettle();
    final type = find.byKey(const ValueKey('np.planType.mobile'));
    final chosen = find.byKey(const ValueKey('np.planType.api'));
    expect(_inkOf(t, _avatarOf(type).first), AppColors.brandCoral);
    expect(_inkOf(t, _avatarOf(chosen).first), Colors.white);
  });
}
