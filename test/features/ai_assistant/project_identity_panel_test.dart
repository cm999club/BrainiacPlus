import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/core/services/project_kind.dart';
import 'package:brainiac_plus/core/services/project_manifest.dart';
import 'package:brainiac_plus/core/services/svg_to_png.dart';
import 'package:brainiac_plus/core/theme/app_icons.dart';
import 'package:brainiac_plus/core/theme/palette_suggest.dart';
import 'package:brainiac_plus/core/widgets/project_logo.dart';
import 'package:brainiac_plus/features/ai_assistant/research/context_field.dart';
import 'package:brainiac_plus/features/ai_assistant/research/context_field_store.dart';
import 'package:brainiac_plus/features/ai_assistant/research/context_proposal.dart';
import 'package:brainiac_plus/features/ai_assistant/services/project_identity_service.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/project/identity_palette_section.dart'
    show ContrastBadges;
import 'package:brainiac_plus/features/ai_assistant/widgets/project/project_identity_panel.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/project/research_button.dart';
import 'package:brainiac_plus/features/dashboard/providers/project_identity_provider.dart';
import 'package:desktop_drop/desktop_drop.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../../fixtures/logo/logo_fixtures.dart';

import '../../support/find_tooltip.dart';

/// A service that accepts a logo when asked and then cannot write it.
class _LogoWriteFails extends ProjectIdentityService {
  const _LogoWriteFails();

  @override
  Future<bool> saveLogo(
    String projectPath,
    Uint8List bytes, {
    required String fileName,
  }) async => false;
}

/// Plays `rsvg-convert`: records each call and, unless [fails], writes
/// [png] where `-o` says.
class _FakeRsvg implements ProcessRunner {
  final Uint8List png;
  final bool fails;
  final calls = <(String, List<String>)>[];

  _FakeRsvg(this.png, {this.fails = false});

  @override
  Future<ProcessRunResult> run(
    String executable,
    List<String> args, {
    Duration? timeout,
    Map<String, String>? environment,
  }) async {
    calls.add((executable, args));
    if (fails) return const ProcessRunResult.failed('rsvg: bad svg');
    File(args[args.indexOf('-o') + 1]).writeAsBytesSync(png);
    return const ProcessRunResult.ok('');
  }
}

/// A service whose logo write waits for [gate] before it starts.
class _SlowLogo extends ProjectIdentityService {
  final Completer<void> gate = Completer<void>();
  bool entered = false;

  _SlowLogo();

  @override
  Future<bool> saveLogo(
    String projectPath,
    Uint8List bytes, {
    required String fileName,
  }) async {
    entered = true;
    await gate.future;
    return super.saveLogo(projectPath, bytes, fileName: fileName);
  }
}

const _svg =
    '<svg xmlns="http://www.w3.org/2000/svg" width="10" height="10">'
    '<rect width="10" height="10"/></svg>';

void main() {
  late Directory root;
  late String proj;
  const service = ProjectIdentityService();

  /// What the panel tells the screen about its unsaved edits.
  late ValueNotifier<bool> dirty;

  setUp(() {
    root = Directory.systemTemp.createTempSync('identity_panel');
    proj = (Directory('${root.path}/palestra_pro')..createSync()).path;
    dirty = ValueNotifier(false);
  });
  tearDown(() {
    dirty.dispose();
    root.deleteSync(recursive: true);
  });

  ProjectIdentity identity({
    String name = 'Palestra Pro',
    String primary = '#000000',
    String tagline = '',
  }) => ProjectIdentity.defaults(
    name: name,
    primary: BrandColor(primary),
  ).copyWith(tagline: tagline);

  void seed([ProjectIdentity? id]) =>
      expect(service.save(proj, id ?? identity()), isTrue);

  /// The panel on a tall surface, so nothing is below the fold.
  Future<ProviderContainer> pump(
    WidgetTester t, {
    VoidCallback? onSaved,
    VoidCallback? onApply,
    Future<PickedLogo?> Function()? pickLogo,
    String? path,
    List<Override> overrides = const [],
  }) async {
    t.view.physicalSize = const Size(520, 3200);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    await t.pumpWidget(
      ProviderScope(
        overrides: overrides,
        child: MaterialApp(
          home: Scaffold(
            body: ProjectIdentityPanel(
              projectPath: path ?? proj,
              onSaved: onSaved,
              onApply: onApply,
              pickLogo: pickLogo,
              dirty: dirty,
            ),
          ),
        ),
      ),
    );
    return ProviderScope.containerOf(t.element(find.byType(Scaffold)));
  }

  Finder hex(String id) => find.descendant(
    of: find.byKey(Key('palette-$id')),
    matching: find.byKey(const Key('hex-input')),
  );

  String hexText(WidgetTester t, String id) =>
      t.widget<TextField>(hex(id)).controller!.text;

  Color? swatchOf(WidgetTester t, String id) {
    final box = t.widget<Container>(
      find.descendant(
        of: find.byKey(Key('palette-$id')),
        matching: find.byKey(const Key('hex-swatch')),
      ),
    );
    return (box.decoration as BoxDecoration?)?.color;
  }

  Future<void> type(WidgetTester t, String id, String value) async {
    await t.enterText(hex(id), value);
    await t.pump();
  }

  Finder saveButton() => find.byKey(const ValueKey('panel-save'));
  bool canSave(WidgetTester t) =>
      t.widget<FilledButton>(saveButton()).onPressed != null;
  Finder applyButton() => find.byKey(const Key('identity-apply'));
  bool canApply(WidgetTester t) =>
      t.widget<ButtonStyleButton>(applyButton()).onPressed != null;

  /// The public hook: what the panel reports to the screen.
  bool unsaved(WidgetTester t) => dirty.value;

  Future<void> ctrlS(WidgetTester t) async {
    await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await t.sendKeyEvent(LogicalKeyboardKey.keyS);
    await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
  }

  Future<void> save(WidgetTester t) async {
    await t.tap(saveButton());
    await t.pump();
    await t.pump();
  }

  String badge(WidgetTester t, String id) {
    final texts = find.descendant(
      of: find.byKey(Key('contrast-$id')),
      matching: find.byType(Text),
    );
    return t.widgetList<Text>(texts).map((w) => w.data).join(' ');
  }

  /// Lets real (engine) futures finish between pumps.
  Future<void> settle(WidgetTester t, bool Function() done) async {
    for (var i = 0; i < 150 && !done(); i++) {
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await t.pump();
    }
    await t.pump();
  }

  Future<Uint8List> png(WidgetTester t, int w, int h, {ui.Color? fill}) async =>
      (await t.runAsync(
        () => drawnPng(w, h, fill: fill ?? const ui.Color(0xFF336699)),
      ))!;

  File logoPng() => File('$proj/.brainiac/identity/logo.png');
  File logoSvg() => File('$proj/.brainiac/identity/logo.svg');

  group('the form', () {
    testWidgets('a project with no identity starts from defaults and may be '
        'saved as it is', (t) async {
      await pump(t);
      expect(find.text('Identità del progetto'), findsOneWidget);
      final header = find.byKey(const ValueKey('panel-header'));
      expect(
        find.descendant(of: header, matching: find.byIcon(AppIcons.palette)),
        findsOneWidget,
        reason: 'the shared header, with the Lucide palette',
      );
      expect(
        find.descendant(
          of: header,
          matching: find.text(
            'Come si chiama e come appare. Salvata in .brainiac/identity.json.',
          ),
        ),
        findsOneWidget,
      );
      expect(
        t
            .widget<TextField>(find.byKey(const Key('identity-name')))
            .controller!
            .text,
        'Palestra Pro',
        reason: 'the folder name, Title Case',
      );
      expect(hexText(t, 'primary'), '#6366F1');
      expect(canSave(t), isTrue, reason: 'nothing on disk yet');
      expect(find.byKey(const Key('palette-secondary')), findsOneWidget);
    });

    testWidgets('a saved identity fills the form, and Salva waits for an '
        'edit', (t) async {
      seed(identity(name: 'Gym', primary: '#112233', tagline: 'Su di giri'));
      await pump(t);
      expect(
        t
            .widget<TextField>(find.byKey(const Key('identity-name')))
            .controller!
            .text,
        'Gym',
      );
      expect(hexText(t, 'primary'), '#112233');
      expect(canSave(t), isFalse);
    });

    testWidgets('the sections are labelled', (t) async {
      await pump(t);
      for (final label in [
        'Nome',
        'Tagline',
        'Logo',
        'Palette',
        'Contrasto',
        'Schemi',
        'Font',
      ]) {
        expect(find.text(label), findsWidgets, reason: label);
      }
      expect(find.text('il file del font lo aggiungi tu'), findsOneWidget);
    });

    testWidgets('the tagline counts its characters out of 80', (t) async {
      await pump(t);
      await t.enterText(
        find.byKey(const Key('identity-tagline')),
        'Iscritti, abbo',
      );
      await t.pump();
      expect(find.text('14/80'), findsOneWidget);
      await t.enterText(
        find.byKey(const Key('identity-tagline')),
        '123456789012',
      );
      await t.pump();
      expect(find.text('12/80'), findsOneWidget);
    });

    testWidgets('the research button is not here', (t) async {
      await pump(t);
      expect(find.byType(ResearchButton), findsNothing);
    });

    testWidgets('an empty name cannot be saved', (t) async {
      seed();
      await pump(t);
      await t.enterText(find.byKey(const Key('identity-name')), '  ');
      await t.pump();
      expect(canSave(t), isFalse);
      await t.enterText(find.byKey(const Key('identity-name')), 'Nuovo');
      await t.pump();
      expect(canSave(t), isTrue);
    });
  });

  group('in its own window', () {
    testWidgets('fits the 480×620 panel without overflowing, and the save '
        'bar stays in view while the form scrolls', (t) async {
      seed();
      t.view.physicalSize = const Size(480, 620);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      await t.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Scaffold(
              body: ProjectIdentityPanel(projectPath: proj, onApply: () {}),
            ),
          ),
        ),
      );
      expect(t.takeException(), isNull);
      expect(saveButton(), findsOneWidget);
      expect(
        t.getBottomLeft(saveButton()).dy,
        lessThanOrEqualTo(620),
        reason: 'the bar is pinned under the scrolling form',
      );

      // Scroll the whole form: nothing overflows on the way.
      final form = find.byType(SingleChildScrollView).first;
      await t.drag(form, const Offset(0, -3000));
      await t.pump();
      expect(t.takeException(), isNull);
      expect(find.byKey(const Key('identity-font-mono')), findsOneWidget);
    });
  });

  group('the palette', () {
    testWidgets('typing #6366f1 in the primary field normalises it and moves '
        'the swatch', (t) async {
      seed();
      await pump(t);
      expect(swatchOf(t, 'primary'), BrandColor('#000000').color);

      await type(t, 'primary', '#6366f1');

      expect(hexText(t, 'primary'), '#6366F1');
      expect(swatchOf(t, 'primary'), BrandColor('#6366F1').color);
      expect(canSave(t), isTrue);
    });

    testWidgets('an invalid hex says «Colore non valido» and Salva stays '
        'disabled', (t) async {
      seed();
      await pump(t);
      await type(t, 'primary', '#63');
      expect(find.text('Colore non valido'), findsOneWidget);
      expect(canSave(t), isFalse);

      // Fixed: back to saveable.
      await type(t, 'primary', '#636363');
      expect(find.text('Colore non valido'), findsNothing);
      expect(canSave(t), isTrue);
    });

    testWidgets('secondary and accent may be left empty', (t) async {
      seed(identity().copyWith(secondary: BrandColor('#7C3AED')));
      await pump(t);
      expect(hexText(t, 'secondary'), '#7C3AED');
      await type(t, 'secondary', '');
      expect(find.text('Colore non valido'), findsNothing);
      await save(t);
      expect(service.load(proj)!.secondary, isNull);
    });

    testWidgets('«Suggerisci dal primario» fills the other colours', (t) async {
      seed(
        identity(primary: '#6366F1').copyWith(secondary: null, accent: null),
      );
      await pump(t);
      expect(hexText(t, 'secondary'), '');
      expect(canSave(t), isFalse);

      await t.tap(find.byKey(const Key('identity-suggest')));
      await t.pump();

      final want = suggestFromPrimary(identity(primary: '#6366F1'));
      expect(hexText(t, 'primary'), '#6366F1');
      expect(hexText(t, 'secondary'), want.secondary!.hex);
      expect(hexText(t, 'accent'), want.accent!.hex);
      expect(hexText(t, 'background-light'), want.background.light.hex);
      expect(hexText(t, 'background-dark'), want.background.dark.hex);
      expect(hexText(t, 'surface-light'), want.surface.light.hex);
      expect(hexText(t, 'surface-dark'), want.surface.dark.hex);
      expect(hexText(t, 'text-light'), want.text.light.hex);
      expect(hexText(t, 'text-dark'), want.text.dark.hex);
      expect(canSave(t), isTrue);

      await save(t);
      final saved = service.load(proj)!;
      expect(saved.secondary, want.secondary);
      expect(saved.text.dark, want.text.dark);
    });

    testWidgets('«Suggerisci» also clears a hex typed wrong', (t) async {
      seed();
      await pump(t);
      await type(t, 'primary', '#zz');
      expect(canSave(t), isFalse);
      expect(unsaved(t), isTrue);
      await t.tap(find.byKey(const Key('identity-suggest')));
      await t.pump();
      expect(find.text('Colore non valido'), findsNothing);
      expect(hexText(t, 'primary'), '#000000');
      // The suggestion is the palette that is saved: nothing is left to save,
      // and nothing is blocking either.
      expect(unsaved(t), isFalse);
      expect(canSave(t), isFalse);

      await type(t, 'primary', '#111111');
      expect(canSave(t), isTrue);
    });

    group('«Annulla» after «Suggerisci dal primario»', () {
      final undo = find.byKey(const Key('identity-suggest-undo'));

      testWidgets('puts the palette of before back in the draft, and only '
          'the palette', (t) async {
        final before = identity(
          primary: '#6366F1',
        ).copyWith(secondary: BrandColor('#112233'), accent: null);
        seed(before);
        await pump(t);
        expect(undo, findsNothing, reason: 'nothing to take back yet');
        await t.enterText(find.byKey(const Key('identity-name')), 'Gym');
        await t.pump();

        await t.tap(find.byKey(const Key('identity-suggest')));
        await t.pump();
        expect(hexText(t, 'secondary'), isNot('#112233'));
        expect(hexText(t, 'accent'), isNot(''));
        expect(undo, findsOneWidget);

        await t.tap(undo);
        await t.pump();
        expect(hexText(t, 'primary'), '#6366F1');
        expect(hexText(t, 'secondary'), '#112233');
        expect(hexText(t, 'accent'), '');
        for (final (id, color) in [
          ('background-light', before.background.light),
          ('background-dark', before.background.dark),
          ('surface-light', before.surface.light),
          ('surface-dark', before.surface.dark),
          ('text-light', before.text.light),
          ('text-dark', before.text.dark),
        ]) {
          expect(hexText(t, id), color.hex, reason: id);
        }
        expect(
          t
              .widget<TextField>(find.byKey(const Key('identity-name')))
              .controller!
              .text,
          'Gym',
          reason: 'an edit that is not the palette stays',
        );
        expect(undo, findsNothing, reason: 'taken back once');
        expect(unsaved(t), isTrue, reason: 'the name is still to save');

        await save(t);
        final saved = service.load(proj)!;
        expect(saved.name, 'Gym');
        expect(saved.secondary, BrandColor('#112233'));
        expect(saved.accent, isNull);
        expect(saved.text, before.text);
      });

      /// A palette the suggestion changes: the defaults already are the
      /// suggestion of their primary.
      ProjectIdentity ownPalette() => identity(
        primary: '#6366F1',
      ).copyWith(secondary: BrandColor('#112233'), accent: null);

      testWidgets('a suggestion taken back leaves nothing to save', (t) async {
        seed(ownPalette());
        await pump(t);
        await t.tap(find.byKey(const Key('identity-suggest')));
        await t.pump();
        expect(unsaved(t), isTrue);
        await t.tap(undo);
        await t.pump();
        expect(unsaved(t), isFalse);
        expect(canSave(t), isFalse);
      });

      testWidgets('a second click keeps the palette of before the first: '
          '«Annulla» still brings it back', (t) async {
        seed(ownPalette());
        await pump(t);
        final suggest = find.byKey(const Key('identity-suggest'));
        await t.tap(suggest);
        await t.pump();
        await t.tap(suggest);
        await t.pump();
        expect(undo, findsOneWidget);

        await t.tap(undo);
        await t.pump();
        expect(hexText(t, 'secondary'), '#112233');
        expect(hexText(t, 'accent'), '');
        expect(undo, findsNothing);
        expect(unsaved(t), isFalse, reason: 'the palette of the file is back');
      });

      testWidgets('is not offered when the suggestion changes nothing', (
        t,
      ) async {
        // The defaults already are the suggestion of their primary.
        seed();
        await pump(t);
        await t.tap(find.byKey(const Key('identity-suggest')));
        await t.pump();
        expect(undo, findsNothing);
        expect(unsaved(t), isFalse);
      });

      testWidgets('goes once the palette is edited after the suggestion: it '
          'never throws a later colour away', (t) async {
        seed(ownPalette());
        await pump(t);
        await t.tap(find.byKey(const Key('identity-suggest')));
        await t.pump();
        expect(undo, findsOneWidget);
        await type(t, 'accent', '#ABCDEF');
        expect(undo, findsNothing);
        expect(hexText(t, 'accent'), '#ABCDEF');
      });

      testWidgets('goes with a save: the suggestion is in the file', (t) async {
        seed(ownPalette());
        await pump(t);
        await t.tap(find.byKey(const Key('identity-suggest')));
        await t.pump();
        expect(undo, findsOneWidget);
        await save(t);
        expect(find.text('Salvato'), findsOneWidget);
        expect(undo, findsNothing);
      });
    });
  });

  group('the contrast', () {
    testWidgets('dark text on white is AAA, with its measured ratio', (
      t,
    ) async {
      seed(
        identity().copyWith(
          background: SchemePair(
            light: BrandColor('#FFFFFF'),
            dark: BrandColor('#000000'),
          ),
          text: SchemePair(
            light: BrandColor('#111827'),
            dark: BrandColor('#FFFFFF'),
          ),
        ),
      );
      await pump(t);
      final light = badge(t, 'light-background');
      expect(light, contains('AAA'));
      expect(light, contains(':1'));
    });

    testWidgets('#777777 on white fails, and says the real number', (t) async {
      seed();
      await pump(t);
      await type(t, 'text-light', '#777777');
      await type(t, 'background-light', '#FFFFFF');
      expect(badge(t, 'light-background'), contains('✗'));
      expect(badge(t, 'light-background'), contains('4.48:1'));
      expect(
        badge(t, 'light-background'),
        isNot(contains('AA')),
        reason: '4.478 is not 4.5',
      );
    });

    testWidgets('AA between 4.5 and 7', (t) async {
      seed();
      await pump(t);
      // #767676 on white is 4.54:1.
      await type(t, 'text-light', '#767676');
      await type(t, 'background-light', '#FFFFFF');
      expect(badge(t, 'light-background'), contains('AA'));
      expect(badge(t, 'light-background'), isNot(contains('AAA')));
      expect(badge(t, 'light-background'), contains('4.54:1'));
    });

    testWidgets('text on surface, light and dark, and the colour on the '
        'primary all have a badge', (t) async {
      seed();
      await pump(t);
      for (final id in [
        'light-background',
        'light-surface',
        'dark-background',
        'dark-surface',
        'primary',
      ]) {
        expect(find.byKey(Key('contrast-$id')), findsOneWidget, reason: id);
      }
    });

    testWidgets('on the indigo primary the white is shown as it is: 4.47:1 ✗', (
      t,
    ) async {
      seed(identity(primary: '#6366F1'));
      await pump(t);
      expect(badge(t, 'primary'), contains('4.47:1'));
      expect(badge(t, 'primary'), contains('✗'));
      expect(find.textContaining('bianco'), findsWidgets);
    });

    testWidgets('the badge follows the colour as it is typed', (t) async {
      seed();
      await pump(t);
      await type(t, 'primary', '#FFFFFF');
      // White would not be seen on it: black goes on white instead.
      expect(badge(t, 'primary'), contains('21.00:1'));
      expect(badge(t, 'primary'), contains('AAA'));
      expect(find.textContaining('nero'), findsWidgets);
    });

    testWidgets('a light-only identity does not show the dark pairs', (
      t,
    ) async {
      seed();
      await pump(t);
      await t.tap(find.text('Solo chiaro'));
      await t.pump();
      expect(find.byKey(const Key('contrast-dark-background')), findsNothing);
      expect(find.byKey(const Key('palette-background-dark')), findsNothing);
      expect(
        find.byKey(const Key('contrast-light-background')),
        findsOneWidget,
      );
    });
  });

  group('the ratio as shown', () {
    test('is rounded to two decimals', () {
      expect(ContrastBadges.formatRatio(21), '21.00');
      expect(ContrastBadges.formatRatio(4.4698), '4.47');
      expect(ContrastBadges.formatRatio(1), '1.00');
    });

    test('never rounds up to a threshold it did not reach', () {
      expect(ContrastBadges.formatRatio(4.4996), '4.49', reason: 'still ✗');
      expect(ContrastBadges.formatRatio(4.5), '4.50');
      expect(ContrastBadges.formatRatio(6.9996), '6.99', reason: 'still AA');
      expect(ContrastBadges.formatRatio(7), '7.00');
    });
  });

  group('schemes and fonts', () {
    testWidgets('the scheme is saved', (t) async {
      seed();
      await pump(t);
      await t.tap(find.text('Solo scuro'));
      await t.pump();
      await save(t);
      expect(service.load(proj)!.schemes, ColorSchemes.dark);
    });

    testWidgets('fonts are saved as family names', (t) async {
      seed();
      await pump(t);
      await t.enterText(
        find.byKey(const Key('identity-font-display')),
        'Inter',
      );
      await t.enterText(
        find.byKey(const Key('identity-font-mono')),
        '  Fira Code ',
      );
      await t.pump();
      await save(t);
      final fonts = service.load(proj)!.fonts;
      expect(fonts.display, 'Inter');
      expect(fonts.body, isNull);
      expect(fonts.mono, 'Fira Code');
    });

    testWidgets('a font name that could break generated code is refused', (
      t,
    ) async {
      seed();
      await pump(t);
      await t.enterText(
        find.byKey(const Key('identity-font-body')),
        "Inter'; drop",
      );
      await t.pump();
      expect(find.text('Nome non valido'), findsOneWidget);
      expect(canSave(t), isFalse);
    });
  });

  group('saving', () {
    testWidgets('Salva writes identity.json; then Applica is enabled', (
      t,
    ) async {
      var saved = 0;
      var applied = 0;
      await pump(t, onSaved: () => saved++, onApply: () => applied++);
      expect(find.text('Applica al progetto ▸'), findsOneWidget);
      expect(canApply(t), isFalse, reason: 'not saved yet');

      await t.enterText(find.byKey(const Key('identity-name')), 'Gym Pro');
      await t.pump();
      expect(canApply(t), isFalse, reason: 'unsaved edits');
      await save(t);

      final written = File('$proj/.brainiac/identity.json');
      expect(written.existsSync(), isTrue);
      expect(
        (jsonDecode(written.readAsStringSync()) as Map)['name'],
        'Gym Pro',
      );
      expect(find.text('Salvato'), findsOneWidget);
      expect(canSave(t), isFalse);
      expect(canApply(t), isTrue);
      expect(saved, 1);

      await t.tap(applyButton());
      expect(applied, 1);
    });

    testWidgets('hasUnsavedEdits: a pristine new project has none yet may be '
        'saved as it is; an edit is one, putting it back is not', (t) async {
      await pump(t);
      expect(unsaved(t), isFalse);
      expect(canSave(t), isTrue, reason: 'defaults may be saved as they are');

      await t.enterText(find.byKey(const Key('identity-name')), 'Gym Pro');
      await t.pump();
      expect(unsaved(t), isTrue);
      await t.enterText(find.byKey(const Key('identity-name')), 'Palestra Pro');
      await t.pump();
      expect(unsaved(t), isFalse, reason: 'back to what the form started as');
    });

    testWidgets('hasUnsavedEdits counts an invalid draft, which Salva '
        'refuses', (t) async {
      seed();
      await pump(t);
      expect(unsaved(t), isFalse);

      await type(t, 'primary', '#63');
      expect(canSave(t), isFalse);
      expect(unsaved(t), isTrue, reason: 'a typed colour is not on disk');

      await type(t, 'primary', '#000000');
      expect(unsaved(t), isFalse);

      await t.enterText(find.byKey(const Key('identity-name')), '');
      await t.pump();
      expect(canSave(t), isFalse);
      expect(unsaved(t), isTrue, reason: 'a cleared name is an edit');
    });

    testWidgets('hasUnsavedEdits is clear after a save and stays clear when '
        'a field is tapped', (t) async {
      seed();
      await pump(t);
      await t.enterText(find.byKey(const Key('identity-tagline')), 'Su');
      await t.pump();
      expect(unsaved(t), isTrue);
      await save(t);
      expect(unsaved(t), isFalse);

      await t.tap(find.byKey(const Key('identity-name')));
      await t.pump();
      expect(unsaved(t), isFalse);
      expect(find.text('Salvato'), findsOneWidget);
    });

    testWidgets('the dirty notifier flips on the first edit, once per change, '
        'and back on the save', (t) async {
      seed();
      await pump(t);
      final seen = <bool>[];
      dirty.addListener(() => seen.add(dirty.value));
      expect(dirty.value, isFalse);

      await t.tap(find.byKey(const Key('identity-name')));
      await t.pump();
      expect(seen, isEmpty, reason: 'focus is not an edit');

      await t.enterText(find.byKey(const Key('identity-name')), 'A');
      await t.pump();
      await t.enterText(find.byKey(const Key('identity-name')), 'AB');
      await t.pump();
      expect(seen, [true], reason: 'told once, not on every keystroke');

      await save(t);
      expect(seen, [true, false]);
      expect(dirty.value, isFalse);
    });

    testWidgets('is told in the keystroke itself: no frame between the edit '
        'and a close, nor between the save and the next one', (t) async {
      seed();
      await pump(t);
      await t.enterText(find.byKey(const Key('identity-name')), 'Gym Pro');
      expect(dirty.value, isTrue);

      await t.pump();
      await t.tap(saveButton());
      expect(dirty.value, isFalse);
    });

    testWidgets('an invalid draft is dirty for the screen too, though Salva '
        'refuses it', (t) async {
      seed();
      await pump(t);
      await type(t, 'primary', '#63');
      expect(canSave(t), isFalse);
      expect(dirty.value, isTrue);
    });

    testWidgets('a panel with no notifier works as before', (t) async {
      seed();
      t.view.physicalSize = const Size(520, 3200);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      await t.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Scaffold(body: ProjectIdentityPanel(projectPath: proj)),
          ),
        ),
      );
      await t.enterText(find.byKey(const Key('identity-name')), 'Nuovo');
      await t.pump();
      expect(canSave(t), isTrue);
    });

    testWidgets('Ctrl+S saves the form from a field', (t) async {
      var saved = 0;
      await pump(t, onSaved: () => saved++);
      await t.enterText(find.byKey(const Key('identity-name')), 'Gym Pro');
      await t.pump();

      await ctrlS(t);
      await t.pump();

      expect(service.load(proj)!.name, 'Gym Pro');
      expect(find.text('Salvato'), findsOneWidget);
      expect(saved, 1);
    });

    testWidgets('Ctrl+S does nothing while the form cannot be saved', (
      t,
    ) async {
      seed();
      await pump(t);
      await type(t, 'primary', '#63');
      expect(canSave(t), isFalse);

      await ctrlS(t);
      await t.pump();

      expect(service.load(proj)!.primary.hex, '#000000');
      expect(find.text('Salvato'), findsNothing);
    });

    testWidgets('Applica is enabled on an identity saved earlier, and hidden '
        'without a handler', (t) async {
      seed();
      await pump(t, onApply: () {});
      expect(canApply(t), isTrue);
    });

    testWidgets('no onApply, no button', (t) async {
      seed();
      await pump(t);
      expect(applyButton(), findsNothing);
    });

    testWidgets('editing again turns Applica off until the next save', (
      t,
    ) async {
      seed();
      await pump(t, onApply: () {});
      await t.enterText(find.byKey(const Key('identity-tagline')), 'Nuova');
      await t.pump();
      expect(canApply(t), isFalse);
      await save(t);
      expect(canApply(t), isTrue);
    });

    testWidgets('a save that cannot be written says so and does not call '
        'onSaved', (t) async {
      var saved = 0;
      File('$proj/.brainiac').writeAsStringSync('in the way');
      await pump(t, onSaved: () => saved++);
      await save(t);
      expect(
        find.text('Non sono riuscito a scrivere identity.json'),
        findsOneWidget,
      );
      expect(saved, 0);
      expect(canSave(t), isTrue, reason: 'the edits are still unsaved');
    });

    testWidgets('a save keeps the logo and the ledger the form does not '
        'show', (t) async {
      seed(
        identity().copyWith(
          applied: {'readme': 'abcd1234'},
          logo: const IdentityLogo(
            svg: 'identity/logo.svg',
            svgDigest: '0a0b0c0d',
          ),
        ),
      );
      await pump(t);
      await t.enterText(find.byKey(const Key('identity-tagline')), 'Su');
      await t.pump();
      await save(t);
      final saved = service.load(proj)!;
      expect(saved.applied, {'readme': 'abcd1234'});
      expect(saved.logo!.svg, 'identity/logo.svg');
      expect(saved.tagline, 'Su');
    });
  });

  group('an identity behind a symbolic link', () {
    /// A valid identity in a folder outside the project.
    String outside() {
      final elsewhere = Directory('${root.path}/elsewhere')..createSync();
      expect(service.save(elsewhere.path, identity(name: 'Altrove')), isTrue);
      return elsewhere.path;
    }

    Future<void> expectLinkSaid(WidgetTester t) async {
      expect(
        find.descendant(
          of: find.byKey(const Key('identity-corrupt')),
          matching: find.textContaining('collegamento simbolico'),
        ),
        findsOneWidget,
      );
      expect(find.textContaining('illeggibile'), findsNothing);
      expect(canSave(t), isFalse, reason: 'a save would fail');
      // An edit does not turn it on: the file still cannot be written.
      await t.enterText(find.byKey(const Key('identity-name')), 'Nuovo');
      await t.pump();
      expect(canSave(t), isFalse);
    }

    testWidgets('identity.json linked to a file outside: says why, and «Salva» '
        'stays off', (t) async {
      final elsewhere = outside();
      Directory('$proj/.brainiac').createSync();
      Link(
        '$proj/.brainiac/identity.json',
      ).createSync('$elsewhere/.brainiac/identity.json');
      await pump(t);
      await expectLinkSaid(t);
      expect(service.load(elsewhere)!.name, 'Altrove');
    });

    testWidgets('.brainiac linked to a folder outside: the same', (t) async {
      final elsewhere = outside();
      Link('$proj/.brainiac').createSync('$elsewhere/.brainiac');
      await pump(t);
      await expectLinkSaid(t);
    });
  });

  group('a file that is not an identity', () {
    void corrupt() {
      File('$proj/.brainiac/identity.json')
        ..createSync(recursive: true)
        ..writeAsStringSync('{"schema": 9, nonsense');
    }

    testWidgets('is said so, and counts like a new project: nothing to lose, '
        'yet Salva may overwrite it', (t) async {
      corrupt();
      await pump(t);
      expect(find.textContaining('identity.json illeggibile'), findsOneWidget);
      expect(unsaved(t), isFalse, reason: 'nobody typed anything');
      expect(canSave(t), isTrue, reason: 'the defaults may replace it');
    });

    testWidgets('an edit put back leaves the file saveable (M15): dirty goes '
        'away, Salva stays', (t) async {
      corrupt();
      await pump(t);
      final name = find.byKey(const Key('identity-name'));

      await t.enterText(name, 'Nuovo');
      await t.pump();
      expect(unsaved(t), isTrue);
      expect(canSave(t), isTrue);

      // The folder's own name: what the form started as.
      await t.enterText(name, 'Palestra Pro');
      await t.pump();
      expect(unsaved(t), isFalse, reason: 'back to the baseline');
      expect(canSave(t), isTrue, reason: 'still a file nobody can read');

      // While the draft is not valid there is nothing to write.
      await t.enterText(name, '');
      await t.pump();
      expect(unsaved(t), isTrue);
      expect(canSave(t), isFalse);

      await t.enterText(name, 'Palestra Pro');
      await t.pump();
      await save(t);
      expect(service.load(proj)!.name, 'Palestra Pro');
      expect(find.textContaining('identity.json illeggibile'), findsNothing);
    });

    testWidgets('saving rewrites it and the message goes away', (t) async {
      corrupt();
      await pump(t);
      await t.enterText(find.byKey(const Key('identity-name')), 'Nuovo');
      await t.pump();
      await save(t);
      expect(find.textContaining('identity.json illeggibile'), findsNothing);
      expect(service.load(proj)!.name, 'Nuovo');
    });

    testWidgets('a file that turns up corrupt later is noticed on reload', (
      t,
    ) async {
      final container = await pump(t);
      expect(find.textContaining('identity.json illeggibile'), findsNothing);
      corrupt();
      container.read(projectIdentityProvider(proj).notifier).reload();
      await t.pump();
      expect(find.textContaining('identity.json illeggibile'), findsOneWidget);
    });
  });

  group('when the file changes under the form', () {
    testWidgets('a form with no edits follows the file', (t) async {
      seed(identity(name: 'Uno'));
      final container = await pump(t);
      service.save(proj, identity(name: 'Due', primary: '#FF0000'));
      container.invalidate(projectIdentityProvider(proj));
      await t.pump();
      expect(
        t
            .widget<TextField>(find.byKey(const Key('identity-name')))
            .controller!
            .text,
        'Due',
      );
      expect(hexText(t, 'primary'), '#FF0000');
    });

    testWidgets('a form with edits is never reset: it says the file moved on', (
      t,
    ) async {
      seed(identity(name: 'Uno'));
      final container = await pump(t);
      await t.enterText(find.byKey(const Key('identity-name')), 'Mio nome');
      await t.pump();

      service.save(proj, identity(name: 'Altrui'));
      container.invalidate(projectIdentityProvider(proj));
      await t.pump();

      expect(
        t
            .widget<TextField>(find.byKey(const Key('identity-name')))
            .controller!
            .text,
        'Mio nome',
      );
      expect(find.byKey(const Key('identity-file-moved')), findsOneWidget);
      expect(canSave(t), isTrue);

      await save(t);
      expect(service.load(proj)!.name, 'Mio nome');
      expect(find.byKey(const Key('identity-file-moved')), findsNothing);
    });

    testWidgets('the notice goes once the form says what the file says, and '
        'not before', (t) async {
      final name = find.byKey(const Key('identity-name'));
      final moved = find.byKey(const Key('identity-file-moved'));
      seed(identity(name: 'Uno'));
      final container = await pump(t);
      await t.enterText(name, 'Mio nome');
      await t.pump();
      service.save(proj, identity(name: 'Altrui'));
      container.invalidate(projectIdentityProvider(proj));
      await t.pump();
      expect(moved, findsOneWidget);

      // Typed back to what the form started from: the file says something
      // else now, so that is still an edit to keep and to save.
      await t.enterText(name, 'Uno');
      await t.pump();
      expect(moved, findsOneWidget);
      expect(unsaved(t), isTrue);
      expect(canSave(t), isTrue);

      // What the file says: nothing is kept any more.
      await t.enterText(name, 'Altrui');
      await t.pump();
      expect(moved, findsNothing);
      expect(unsaved(t), isFalse);
      expect(canSave(t), isFalse);

      // A new edit is one against the file as it is: no notice.
      await t.enterText(name, 'Altro ancora');
      await t.pump();
      expect(moved, findsNothing);
      expect(canSave(t), isTrue);
    });

    testWidgets('a refresh that changes nothing leaves the edits and the '
        'notice alone (a run ended)', (t) async {
      seed(identity(name: 'Uno'));
      final container = await pump(t);
      await t.enterText(find.byKey(const Key('identity-name')), 'Mio nome');
      await t.pump();
      container.invalidate(projectIdentityProvider(proj));
      await t.pump();
      expect(find.byKey(const Key('identity-file-moved')), findsNothing);
      expect(
        t
            .widget<TextField>(find.byKey(const Key('identity-name')))
            .controller!
            .text,
        'Mio nome',
      );
    });

    testWidgets('after Salva the form is not reset by the refresh it asks '
        'for', (t) async {
      seed();
      late ProviderContainer container;
      container = await pump(
        t,
        onSaved: () => container.invalidate(projectIdentityProvider(proj)),
      );
      await t.enterText(find.byKey(const Key('identity-name')), 'Gym');
      await t.pump();
      await save(t);
      expect(find.text('Salvato'), findsOneWidget);
      expect(find.byKey(const Key('identity-file-moved')), findsNothing);
    });
  });

  group('the logo', () {
    testWidgets('«Scegli file…» through the picker: preview, warning under '
        '512 px, and the file is stored', (t) async {
      seed();
      final bytes = await png(t, 300, 300);
      await pump(t, pickLogo: () async => (bytes: bytes, name: 'logo.png'));
      expect(find.textContaining('< 512 px'), findsNothing);

      await t.tap(find.byKey(const Key('identity-pick-logo')));
      await t.pump();
      await settle(
        t,
        () => find.textContaining('< 512 px').evaluate().isNotEmpty,
      );

      expect(find.textContaining('< 512 px'), findsOneWidget);
      expect(logoPng().existsSync(), isTrue);
      expect(service.load(proj)!.logo!.width, 300);
      expect(find.byKey(const Key('identity-remove-logo')), findsOneWidget);
      expect(find.byType(ProjectLogo), findsOneWidget);
    });

    testWidgets('a big enough PNG raises no warning', (t) async {
      seed();
      final bytes = await png(t, 600, 600);
      await pump(t, pickLogo: () async => (bytes: bytes, name: 'logo.png'));
      await t.tap(find.byKey(const Key('identity-pick-logo')));
      await t.pump();
      await settle(t, () => logoPng().existsSync());
      await settle(
        t,
        () =>
            find.byKey(const Key('identity-remove-logo')).evaluate().isNotEmpty,
      );
      expect(find.textContaining('< 512 px'), findsNothing);
      expect(find.textContaining('SVG: serve anche un PNG'), findsNothing);
    });

    testWidgets('an SVG alone says a PNG is needed too, and shows a chip', (
      t,
    ) async {
      seed();
      await pump(
        t,
        pickLogo: () async =>
            (bytes: Uint8List.fromList(utf8.encode(_svg)), name: 'mark.SVG'),
      );
      await t.tap(find.byKey(const Key('identity-pick-logo')));
      await t.pump();
      await settle(
        t,
        () => find
            .textContaining('SVG: serve anche un PNG')
            .evaluate()
            .isNotEmpty,
      );
      expect(find.textContaining('SVG: serve anche un PNG'), findsOneWidget);
      expect(find.textContaining('SVG ·'), findsOneWidget);
      expect(logoSvg().readAsStringSync(), _svg);
      expect(logoPng().existsSync(), isFalse);
    });

    testWidgets('something that is not an image says «Formato non '
        'riconosciuto» and changes nothing', (t) async {
      seed();
      await pump(
        t,
        pickLogo: () async =>
            (bytes: Uint8List.fromList(utf8.encode('hello')), name: 'a.png'),
      );
      await t.tap(find.byKey(const Key('identity-pick-logo')));
      await t.pump();
      await settle(
        t,
        () => find.text('Formato non riconosciuto').evaluate().isNotEmpty,
      );
      expect(find.text('Formato non riconosciuto'), findsOneWidget);
      expect(service.load(proj)!.logo, isNull);
    });

    testWidgets('a picture over 40 megapixels says how big it may be, not '
        '«Formato non riconosciuto»', (t) async {
      seed();
      // A few bytes of PNG that declare 8192×8192 (67 MP).
      await pump(
        t,
        pickLogo: () async =>
            (bytes: craftedPngHeader(8192, 8192), name: 'big.png'),
      );
      await t.tap(find.byKey(const Key('identity-pick-logo')));
      await t.pump();
      await settle(
        t,
        () => find
            .byKey(const Key('identity-logo-message'))
            .evaluate()
            .isNotEmpty,
      );
      expect(
        find.text(
          'Immagine troppo grande: al massimo 40 megapixel, riducila sotto '
          '6000 px di lato',
        ),
        findsOneWidget,
      );
      expect(find.text('Formato non riconosciuto'), findsNothing);
      expect(service.load(proj)!.logo, isNull);
    });

    testWidgets('a picture whose PNG stays over 4 MB even at 512 px says so', (
      t,
    ) async {
      seed();
      // A cap no side can meet stands for a picture that detailed.
      await pump(
        t,
        pickLogo: () async => (bytes: noisyPalettePng(512), name: 'foto.png'),
        overrides: [
          projectIdentityServiceProvider.overrideWithValue(
            const ProjectIdentityService(maxStoredLogoBytes: 1024),
          ),
        ],
      );
      await t.tap(find.byKey(const Key('identity-pick-logo')));
      await t.pump();
      await settle(
        t,
        () => find
            .byKey(const Key('identity-logo-message'))
            .evaluate()
            .isNotEmpty,
      );
      expect(
        find.text(
          'Immagine troppo dettagliata: anche a 512 px il PNG supera i 4 MB',
        ),
        findsOneWidget,
      );
      expect(service.load(proj)!.logo, isNull);
    });

    group('on a project with no identity, a logo that is not one', () {
      Future<void> importing(
        WidgetTester t,
        Uint8List bytes,
        String name, {
        List<Override> overrides = const [],
      }) async {
        await pump(
          t,
          pickLogo: () async => (bytes: bytes, name: name),
          overrides: overrides,
        );
        await t.enterText(find.byKey(const Key('identity-name')), 'Subito');
        await t.pump();
        await t.tap(find.byKey(const Key('identity-pick-logo')));
        await t.pump();
      }

      Future<void> expectNothingNew(WidgetTester t) async {
        await settle(
          t,
          () => find.text('Formato non riconosciuto').evaluate().isNotEmpty,
        );
        expect(find.text('Formato non riconosciuto'), findsOneWidget);
        expect(File('$proj/.brainiac/identity.json').existsSync(), isFalse);
        expect(logoPng().existsSync(), isFalse);
        expect(logoSvg().existsSync(), isFalse);
        expect(Directory('$proj/.brainiac/identity').existsSync(), isFalse);
        // The form is as the user left it: edited, not saved.
        expect(find.text('Salvato'), findsNothing);
        expect(canSave(t), isTrue);
        expect(
          t
              .widget<TextField>(find.byKey(const Key('identity-name')))
              .controller!
              .text,
          'Subito',
        );
      }

      testWidgets('text in a .png leaves no identity.json behind', (t) async {
        await importing(t, Uint8List.fromList(utf8.encode('hello')), 'a.png');
        await expectNothingNew(t);
      });

      testWidgets('an .ico leaves no identity.json behind', (t) async {
        await importing(
          t,
          Uint8List.fromList([0, 0, 1, 0, 1, 0, 16, 16, 0, 0, 1, 0, 32, 0]),
          'favicon.ico',
        );
        await expectNothingNew(t);
      });

      testWidgets('a broken PNG leaves no identity.json behind', (t) async {
        final whole = await png(t, 40, 40);
        await importing(t, whole.sublist(0, 30), 'broken.png');
        await expectNothingNew(t);
      });

      testWidgets('a PNG named .svg leaves no identity.json behind', (t) async {
        await importing(t, await png(t, 40, 40), 'logo.svg');
        await expectNothingNew(t);
      });

      testWidgets('a valid PNG still saves the form and the logo', (t) async {
        final bytes = await png(t, 600, 600);
        await importing(t, bytes, 'logo.png');
        await settle(
          t,
          () => find
              .byKey(const Key('identity-remove-logo'))
              .evaluate()
              .isNotEmpty,
        );
        final saved = service.load(proj)!;
        expect(saved.name, 'Subito');
        expect(saved.logo!.png, 'identity/logo.png');
        expect(logoPng().existsSync(), isTrue);
        expect(find.text('Salvato'), findsOneWidget);
      });

      testWidgets('if the write fails after the check, the identity the import '
          'just made is taken away again', (t) async {
        final bytes = await png(t, 600, 600);
        await importing(
          t,
          bytes,
          'logo.png',
          overrides: [
            projectIdentityServiceProvider.overrideWithValue(
              const _LogoWriteFails(),
            ),
          ],
        );
        await settle(
          t,
          () => find
              .byKey(const Key('identity-logo-message'))
              .evaluate()
              .isNotEmpty,
        );
        expect(
          find.text('Non sono riuscito a salvare il logo'),
          findsOneWidget,
        );
        expect(File('$proj/.brainiac/identity.json').existsSync(), isFalse);
        expect(logoPng().existsSync(), isFalse);
        expect(find.text('Salvato'), findsNothing);
        expect(canSave(t), isTrue);
        expect(
          t
              .widget<TextField>(find.byKey(const Key('identity-name')))
              .controller!
              .text,
          'Subito',
        );
        expect(find.byKey(const Key('identity-file-moved')), findsNothing);
      });
    });

    testWidgets('a failed write does not take away an identity that was '
        'already there', (t) async {
      seed(identity(name: 'Uno'));
      final bytes = await png(t, 600, 600);
      await pump(
        t,
        pickLogo: () async => (bytes: bytes, name: 'logo.png'),
        overrides: [
          projectIdentityServiceProvider.overrideWithValue(
            const _LogoWriteFails(),
          ),
        ],
      );
      await t.tap(find.byKey(const Key('identity-pick-logo')));
      await t.pump();
      await settle(
        t,
        () => find
            .byKey(const Key('identity-logo-message'))
            .evaluate()
            .isNotEmpty,
      );
      expect(find.text('Non sono riuscito a salvare il logo'), findsOneWidget);
      expect(service.load(proj)!.name, 'Uno');
    });

    testWidgets('the hint says that the first logo also saves the form', (
      t,
    ) async {
      await pump(t);
      expect(
        find.textContaining(
          "Il logo si salva subito. Senza un'identità salvata, al primo logo "
          "viene salvato anche il modulo com'è.",
        ),
        findsOneWidget,
      );
    });

    testWidgets('cancelling the picker does nothing', (t) async {
      seed();
      await pump(t, pickLogo: () async => null);
      await t.tap(find.byKey(const Key('identity-pick-logo')));
      await t.pump();
      await t.pump();
      expect(find.text('Formato non riconosciuto'), findsNothing);
    });

    /// A saved identity with both a PNG and an SVG logo, on disk.
    Future<void> bothLogos(WidgetTester t) async {
      seed();
      final bytes = await png(t, 600, 600);
      expect(
        await t.runAsync(
          () => service.saveLogo(proj, bytes, fileName: 'logo.png'),
        ),
        isTrue,
      );
      expect(
        await t.runAsync(
          () => service.saveLogo(
            proj,
            Uint8List.fromList(utf8.encode(_svg)),
            fileName: 'm.svg',
          ),
        ),
        isTrue,
      );
      expect(logoPng().existsSync() && logoSvg().existsSync(), isTrue);
    }

    testWidgets('each format\'s chip takes away that file alone: at once '
        'while the other stays, after the question for the last', (t) async {
      await bothLogos(t);
      var saved = 0;
      await pump(t, onSaved: () => saved++);

      await t.tap(find.byKey(const Key('identity-remove-svg')));
      await t.pump();
      await t.pump();
      expect(find.text('Togliere il logo?'), findsNothing);
      expect(logoSvg().existsSync(), isFalse);
      expect(logoPng().existsSync(), isTrue);
      expect(service.load(proj)!.logo!.svg, isNull);
      expect(service.load(proj)!.logo!.png, 'identity/logo.png');
      expect(find.byKey(const Key('identity-remove-svg')), findsNothing);
      expect(saved, 1);

      // The PNG is the last format: the same question as «Rimuovi».
      await t.tap(find.byKey(const Key('identity-remove-png')));
      await t.pumpAndSettle();
      expect(find.text('Togliere il logo?'), findsOneWidget);
      await t.tap(find.byKey(const Key('logo-remove-confirm')));
      await t.pumpAndSettle();
      expect(logoPng().existsSync(), isFalse);
      expect(service.load(proj)!.logo, isNull);
      expect(find.byKey(const Key('identity-remove-logo')), findsNothing);
    });

    testWidgets('«Rimuovi» asks first: «Annulla» keeps both formats, '
        '«Rimuovi» takes both away', (t) async {
      await bothLogos(t);
      await pump(t);

      await t.tap(find.byKey(const Key('identity-remove-logo')));
      await t.pumpAndSettle();
      expect(find.text('Togliere il logo?'), findsOneWidget);
      await t.tap(find.byKey(const Key('logo-remove-cancel')));
      await t.pumpAndSettle();
      expect(logoPng().existsSync() && logoSvg().existsSync(), isTrue);
      expect(service.load(proj)!.logo?.png, isNotNull);

      await t.tap(find.byKey(const Key('identity-remove-logo')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('logo-remove-confirm')));
      await t.pumpAndSettle();
      expect(logoPng().existsSync(), isFalse);
      expect(logoSvg().existsSync(), isFalse);
      expect(service.load(proj)!.logo, isNull);
      expect(find.byKey(const Key('identity-remove-logo')), findsNothing);
    });

    testWidgets('a file dropped on the section is imported like a picked one', (
      t,
    ) async {
      seed();
      final bytes = await png(t, 300, 200);
      final dropped = File('${root.path}/dropped.png')..writeAsBytesSync(bytes);
      await pump(t);

      final target = t.widget<DropTarget>(find.byType(DropTarget));
      target.onDragDone!(
        DropDoneDetails(
          files: [DropItemFile(dropped.path)],
          localPosition: Offset.zero,
          globalPosition: Offset.zero,
        ),
      );
      await t.pump();
      await settle(
        t,
        () => find.textContaining('< 512 px').evaluate().isNotEmpty,
      );

      expect(find.textContaining('< 512 px'), findsOneWidget);
      expect(logoPng().existsSync(), isTrue);
    });

    testWidgets('a logo on a project with no identity yet saves the form '
        'first', (t) async {
      final bytes = await png(t, 600, 600);
      await pump(t, pickLogo: () async => (bytes: bytes, name: 'logo.png'));
      await t.enterText(find.byKey(const Key('identity-name')), 'Subito');
      await t.pump();

      await t.tap(find.byKey(const Key('identity-pick-logo')));
      await t.pump();
      await settle(
        t,
        () =>
            find.byKey(const Key('identity-remove-logo')).evaluate().isNotEmpty,
      );

      final saved = service.load(proj)!;
      expect(saved.name, 'Subito');
      expect(saved.logo!.png, 'identity/logo.png');
    });

    testWidgets('with a form edited and a saved identity, the logo goes to the '
        'disk at once and the edits wait', (t) async {
      seed(identity(name: 'Uno'));
      final bytes = await png(t, 600, 600);
      await pump(t, pickLogo: () async => (bytes: bytes, name: 'logo.png'));
      await t.enterText(find.byKey(const Key('identity-name')), 'Mio');
      await t.pump();

      await t.tap(find.byKey(const Key('identity-pick-logo')));
      await t.pump();
      await settle(
        t,
        () =>
            find.byKey(const Key('identity-remove-logo')).evaluate().isNotEmpty,
      );

      expect(service.load(proj)!.name, 'Uno', reason: 'edits are not saved');
      expect(service.load(proj)!.logo, isNotNull);
      expect(
        t
            .widget<TextField>(find.byKey(const Key('identity-name')))
            .controller!
            .text,
        'Mio',
      );
      expect(find.byKey(const Key('identity-file-moved')), findsNothing);
      expect(canSave(t), isTrue);
    });

    testWidgets('an unreadable identity file is not overwritten by a logo', (
      t,
    ) async {
      File('$proj/.brainiac/identity.json')
        ..createSync(recursive: true)
        ..writeAsStringSync('nonsense');
      final bytes = await png(t, 600, 600);
      await pump(t, pickLogo: () async => (bytes: bytes, name: 'logo.png'));
      await t.tap(find.byKey(const Key('identity-pick-logo')));
      await t.pump();
      const refusal =
          'identity.json illeggibile: salvalo prima di aggiungere il logo';
      await settle(t, () => find.text(refusal).evaluate().isNotEmpty);
      expect(
        File('$proj/.brainiac/identity.json').readAsStringSync(),
        'nonsense',
      );
      expect(logoPng().existsSync(), isFalse);
      // «Salva» is on from the start: there is nothing to edit first.
      expect(find.text(refusal), findsOneWidget);
    });
  });

  group('lengths counted as the file counts them', () {
    // A flag is one character on screen and two code points in the file:
    // the field's own limit counts the first, identity.json the second.
    const flag = '🇮🇹';

    testWidgets('a tagline of 80 on screen but 84 in the file says «Troppo '
        'lungo» and «Salva» stays off', (t) async {
      seed();
      await pump(t);
      await t.enterText(
        find.byKey(const Key('identity-tagline')),
        '${'a' * 76}${flag * 4}',
      );
      await t.pump();
      expect(find.text('Troppo lungo'), findsOneWidget);
      expect(canSave(t), isFalse);
      expect(
        find.text('Non sono riuscito a scrivere identity.json'),
        findsNothing,
      );
    });

    testWidgets('a name of 60 on screen but 64 in the file says «Troppo '
        'lungo» and «Salva» stays off', (t) async {
      seed();
      await pump(t);
      await t.enterText(
        find.byKey(const Key('identity-name')),
        '${'a' * 56}${flag * 4}',
      );
      await t.pump();
      expect(find.text('Troppo lungo'), findsOneWidget);
      expect(canSave(t), isFalse);
    });

    testWidgets('at the limit in the file it saves', (t) async {
      seed();
      await pump(t);
      await t.enterText(
        find.byKey(const Key('identity-tagline')),
        '${'a' * 72}${flag * 4}',
      );
      await t.pump();
      expect(find.text('Troppo lungo'), findsNothing);
      expect(canSave(t), isTrue);
      await save(t);
      expect(service.load(proj)!.tagline.runes.length, 80);
    });
  });

  group('a stack with no interface (spec §8)', () {
    const line =
        'Questo stack non ha un\'interfaccia: i colori valgono per il README '
        'e per l\'agente';
    Finder primary() => find.byKey(const Key('palette-primary'));
    Finder toggle() => find.byKey(const Key('identity-palette-toggle'));

    void manifest(String type, String recipe, ProjectKind kind) =>
        ProjectManifest(type: type, recipe: recipe, kind: kind).save(proj);

    testWidgets('an API: the palette is collapsed under one line, and «Apri '
        'comunque» opens it', (t) async {
      manifest('api', 'api.fastapi', ProjectKind.python);
      seed();
      await pump(t);
      expect(find.text(line), findsOneWidget);
      expect(primary(), findsNothing);
      expect(find.byKey(const Key('contrast-primary')), findsNothing);
      expect(find.text('Apri comunque'), findsOneWidget);

      await t.tap(toggle());
      await t.pump();
      expect(primary(), findsOneWidget);
      await type(t, 'primary', '#123456');
      expect(unsaved(t), isTrue);

      // It closes again; what was typed stays in the draft.
      await t.tap(toggle());
      await t.pump();
      expect(primary(), findsNothing);
      expect(unsaved(t), isTrue);
      await save(t);
      expect(service.load(proj)!.primary.hex, '#123456');
    });

    testWidgets('a bot and a CLI too', (t) async {
      for (final (type, recipe, kind) in [
        ('bot', 'bot.telegram', ProjectKind.python),
        ('cli', 'cli.rust', ProjectKind.rust),
      ]) {
        manifest(type, recipe, kind);
        // A panel opened anew: the stack is read when it opens.
        await t.pumpWidget(const SizedBox());
        await pump(t);
        expect(find.text(line), findsOneWidget, reason: recipe);
        expect(primary(), findsNothing, reason: recipe);
      }
    });

    testWidgets('a Flutter app keeps its palette open, with no such line', (
      t,
    ) async {
      manifest('mobile', 'mobile.flutter', ProjectKind.flutter);
      await pump(t);
      expect(find.text(line), findsNothing);
      expect(primary(), findsOneWidget);
    });

    testWidgets('a folder nobody recognises claims nothing: the palette is '
        'open', (t) async {
      await pump(t);
      expect(find.text(line), findsNothing);
      expect(primary(), findsOneWidget);
    });
  });

  group('«Converti in PNG» (rsvg-convert)', () {
    Finder convert() => find.byKey(const Key('identity-convert-svg'));

    /// A saved identity whose logo is an SVG alone.
    Future<void> svgOnly(WidgetTester t) async {
      seed();
      expect(
        await t.runAsync(
          () => service.saveLogo(
            proj,
            Uint8List.fromList(utf8.encode(_svg)),
            fileName: 'm.svg',
          ),
        ),
        isTrue,
      );
    }

    Override converter(ProcessRunner runner, {String? at}) => svgToPngProvider
        .overrideWithValue(SvgToPng(runner: runner, which: (_) => at));

    testWidgets('without rsvg-convert: no button, the note asks for a PNG of '
        '512 px', (t) async {
      await svgOnly(t);
      final runner = _FakeRsvg(Uint8List(0));
      await pump(t, overrides: [converter(runner)]);
      expect(convert(), findsNothing);
      expect(find.textContaining('PNG ≥ 512 px'), findsOneWidget);
      expect(runner.calls, isEmpty);
    });

    testWidgets('with it, an SVG-only logo is rendered to a 1024 px PNG and '
        'stored beside the SVG', (t) async {
      await svgOnly(t);
      final bytes = await png(t, 1024, 1024);
      final runner = _FakeRsvg(bytes);
      var saved = 0;
      await pump(
        t,
        onSaved: () => saved++,
        overrides: [converter(runner, at: '/opt/bin/rsvg-convert')],
      );
      expect(convert(), findsOneWidget);
      expect(find.text('Converti in PNG'), findsOneWidget);

      await t.tap(convert());
      await t.pump();
      await settle(t, () => convert().evaluate().isEmpty);

      final (exe, args) = runner.calls.single;
      expect(exe, '/opt/bin/rsvg-convert');
      expect(args.take(5), ['-w', '1024', '-h', '1024', '-a']);
      expect(args[5], '$proj/.brainiac/identity/logo.svg');
      expect(args[6], '-o');
      expect(p.isWithin(Directory.systemTemp.path, args[7]), isTrue);
      expect(File(args[7]).existsSync(), isFalse, reason: 'temp file gone');
      final logo = service.load(proj)!.logo!;
      expect(logo.png, 'identity/logo.png');
      expect(logo.width, 1024);
      expect(logo.svg, 'identity/logo.svg', reason: 'the SVG stays');
      expect(logoPng().existsSync(), isTrue);
      expect(saved, 1);
      expect(find.textContaining('PNG ≥ 512 px'), findsNothing);
    });

    testWidgets('a conversion that fails says so and stores nothing', (
      t,
    ) async {
      await svgOnly(t);
      await pump(
        t,
        overrides: [
          converter(_FakeRsvg(Uint8List(0), fails: true), at: '/x/rsvg'),
        ],
      );
      await t.tap(convert());
      await t.pump();
      await settle(
        t,
        () => find
            .byKey(const Key('identity-logo-message'))
            .evaluate()
            .isNotEmpty,
      );
      expect(
        find.text('Non sono riuscito a convertire l\'SVG in PNG'),
        findsOneWidget,
      );
      expect(logoPng().existsSync(), isFalse);
      expect(service.load(proj)!.logo!.png, isNull);
    });

    testWidgets('the PATH is looked at once per panel open, not per build', (
      t,
    ) async {
      await svgOnly(t);
      var looked = 0;
      await pump(
        t,
        overrides: [
          svgToPngProvider.overrideWithValue(
            SvgToPng(
              runner: _FakeRsvg(Uint8List(0)),
              which: (_) {
                looked++;
                return '/x/rsvg';
              },
            ),
          ),
        ],
      );
      await t.enterText(find.byKey(const Key('identity-name')), 'Altro');
      await t.pump();
      await t.enterText(find.byKey(const Key('identity-name')), 'Altro 2');
      await t.pump();
      expect(looked, 1);
    });
  });

  group('the logo while the panel closes, and what «Salva» keeps', () {
    testWidgets('closing the panel while a logo is written: the shared '
        'identity still learns of it, and onSaved is told', (t) async {
      seed();
      final bytes = await png(t, 600, 600);
      final slow = _SlowLogo();
      final container = ProviderContainer(
        overrides: [projectIdentityServiceProvider.overrideWithValue(slow)],
      );
      addTearDown(container.dispose);
      // The header and the Kit card keep the identity alive, as on the page.
      final keep = container.listen(projectIdentityProvider(proj), (_, _) {});
      addTearDown(keep.close);
      final show = ValueNotifier(true);
      addTearDown(show.dispose);
      var saved = 0;
      t.view.physicalSize = const Size(520, 3200);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      await t.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            home: Scaffold(
              body: ValueListenableBuilder<bool>(
                valueListenable: show,
                builder: (_, on, _) => on
                    ? ProjectIdentityPanel(
                        projectPath: proj,
                        onSaved: () => saved++,
                        pickLogo: () async => (bytes: bytes, name: 'logo.png'),
                      )
                    : const SizedBox(),
              ),
            ),
          ),
        ),
      );
      await t.tap(find.byKey(const Key('identity-pick-logo')));
      await t.pump();
      await settle(t, () => slow.entered);
      expect(slow.entered, isTrue);

      show.value = false;
      await t.pump();
      expect(find.byType(ProjectIdentityPanel), findsNothing);
      slow.gate.complete();
      await settle(
        t,
        () => container.read(projectIdentityProvider(proj))?.logo != null,
      );

      expect(logoPng().existsSync(), isTrue);
      expect(
        container.read(projectIdentityProvider(proj))?.logo?.png,
        'identity/logo.png',
      );
      expect(saved, 1);
    });

    testWidgets('«Salva» keeps the logo and the ledger on disk, even when the '
        'shared state is behind it', (t) async {
      seed();
      await pump(t);
      // Written behind the provider's back: a logo, and an Applica's ledger.
      expect(
        await t.runAsync(
          () => service.saveLogo(
            proj,
            Uint8List.fromList(utf8.encode(_svg)),
            fileName: 'm.svg',
          ),
        ),
        isTrue,
      );
      expect(
        service.save(
          proj,
          service.load(proj)!.copyWith(applied: const {'readme': 'abcd1234'}),
        ),
        isTrue,
      );

      await t.enterText(find.byKey(const Key('identity-name')), 'Gym');
      await t.pump();
      await save(t);

      final saved = service.load(proj)!;
      expect(saved.name, 'Gym');
      expect(saved.logo?.svg, 'identity/logo.svg');
      expect(saved.applied, const {'readme': 'abcd1234'});
    });
  });

  group('«Estrai dal logo»', () {
    testWidgets('is disabled without a PNG, with the reason', (t) async {
      seed();
      await pump(t);
      final button = t.widget<OutlinedButton>(
        find.byKey(const Key('identity-extract')),
      );
      expect(button.onPressed, isNull);
      expect(findTooltip('Serve un PNG'), findsOneWidget);
    });

    testWidgets('is disabled for an SVG alone', (t) async {
      seed();
      await t.runAsync(
        () => service.saveLogo(
          proj,
          Uint8List.fromList(utf8.encode(_svg)),
          fileName: 'm.svg',
        ),
      );
      await pump(t);
      expect(
        t
            .widget<OutlinedButton>(find.byKey(const Key('identity-extract')))
            .onPressed,
        isNull,
      );
    });

    testWidgets('takes the colours of the PNG', (t) async {
      seed(identity(primary: '#000000'));
      final bytes = await png(t, 600, 600, fill: const ui.Color(0xFFFF0000));
      await t.runAsync(
        () => service.saveLogo(proj, bytes, fileName: 'logo.png'),
      );
      await pump(t);
      final button = t.widget<OutlinedButton>(
        find.byKey(const Key('identity-extract')),
      );
      expect(button.onPressed, isNotNull);

      await t.tap(find.byKey(const Key('identity-extract')));
      await t.pump();
      await settle(t, () => hexText(t, 'primary') != '#000000');

      expect(hexText(t, 'primary'), '#FF0000');
      expect(canSave(t), isTrue);
    });

    testWidgets('a PNG behind a symbolic link is not read', (t) async {
      final bytes = await png(t, 64, 64, fill: const ui.Color(0xFFFF0000));
      final outside = File('${root.path}/elsewhere.png')
        ..writeAsBytesSync(bytes);
      seed(
        identity(primary: '#000000').copyWith(
          logo: const IdentityLogo(
            png: 'identity/logo.png',
            width: 64,
            height: 64,
          ),
        ),
      );
      Directory('$proj/.brainiac/identity').createSync(recursive: true);
      Link('$proj/.brainiac/identity/logo.png').createSync(outside.path);
      await pump(t);

      await t.tap(find.byKey(const Key('identity-extract')));
      await t.pump();
      await settle(
        t,
        () => find.text('Non riesco a leggere il logo').evaluate().isNotEmpty,
      );
      expect(hexText(t, 'primary'), '#000000');
    });
  });

  group('proposals', () {
    testWidgets('a waiting proposal for the identity shows the banner', (
      t,
    ) async {
      const ProjectProposalsService().save(
        proj,
        ContextProposal(
          id: 'prop-1',
          field: ContextField.identity,
          origin: ProposalOrigin.agent,
          createdAt: DateTime(2026, 10, 19, 12),
          baseContent: '',
          content: '{}',
          rationale: 'Più contrasto',
          sourceIds: const [],
        ),
      );
      await pump(t);
      expect(find.byKey(const Key('proposal-review')), findsOneWidget);
      expect(find.textContaining("dall'agente"), findsOneWidget);
    });

    testWidgets('no proposal, no banner', (t) async {
      await pump(t);
      expect(find.byKey(const Key('proposal-review')), findsNothing);
    });

    group('an identity the agent proposes through propose_update', () {
      /// What the executor stores: the whole identity, indented.
      void agentProposes(ProjectIdentity proposed, {String id = 'prop-1'}) {
        const store = ContextFieldStore();
        final content = store.identityToWrite(jsonEncode(proposed.toJson()))!;
        expect(
          const ProjectProposalsService().save(
            proj,
            ContextProposal(
              id: id,
              field: ContextField.identity,
              origin: ProposalOrigin.agent,
              createdAt: DateTime(2026, 10, 19, 12),
              baseContent: store.read(proj, ContextField.identity),
              content: content,
              rationale: 'Il blu è più leggibile',
              sourceIds: const [],
            ),
          ),
          isTrue,
        );
      }

      Future<void> review(WidgetTester t, String button) async {
        await t.tap(find.byKey(const Key('proposal-review')));
        await t.pumpAndSettle();
        await t.tap(find.byKey(Key(button)));
        await t.pumpAndSettle();
      }

      testWidgets('the review is a line diff of the JSON: only the changed '
          'lines are marked, the stamp is not one of them', (t) async {
        seed(identity(primary: '#000000'));
        agentProposes(identity(primary: '#1D4ED8'));
        await pump(t);

        await t.tap(find.byKey(const Key('proposal-review')));
        await t.pumpAndSettle();

        // The primary changes, and so do the colours derived from it: a few
        // lines, in a file of thirty. The rest is folded or grey.
        final removed = find.byKey(const Key('diff-removed'));
        final added = find.byKey(const Key('diff-added'));
        expect(
          find.descendant(
            of: removed,
            matching: find.textContaining('"primary": "#000000"'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: added,
            matching: find.textContaining('"primary": "#1D4ED8"'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: added,
            matching: find.textContaining('updatedAt'),
          ),
          findsNothing,
          reason: 'the stamp is the store\'s to refresh, not a change',
        );
        expect(
          find.descendant(
            of: removed,
            matching: find.textContaining('updatedAt'),
          ),
          findsNothing,
        );
        expect(removed.evaluate().length, lessThan(10));
        expect(added.evaluate().length, removed.evaluate().length);
        expect(find.textContaining('righe invariate'), findsWidgets);
        expect(find.text('Il blu è più leggibile'), findsOneWidget);
        // Looking changes nothing.
        expect(service.load(proj)!.primary.hex, '#000000');
      });

      testWidgets('Accetta writes identity.json through the store: the stamp '
          'is refreshed, the form follows, the banner goes', (t) async {
        seed(identity(primary: '#000000'));
        final oldStamp = service.load(proj)!.updatedAt!;
        // A proposal that carries a stamp of its own, from long ago.
        final stale = jsonEncode({
          ...identity(name: 'Palestra Plus', primary: '#1D4ED8').toJson(),
          'updatedAt': '2001-01-01T00:00:00Z',
        });
        const ProjectProposalsService().save(
          proj,
          ContextProposal(
            id: 'prop-1',
            field: ContextField.identity,
            origin: ProposalOrigin.agent,
            createdAt: DateTime(2026, 10, 19, 12),
            baseContent: const ContextFieldStore().read(
              proj,
              ContextField.identity,
            ),
            content: stale,
            rationale: 'r',
            sourceIds: const [],
          ),
        );
        var saved = 0;
        await pump(t, onSaved: () => saved++);
        expect(
          t
              .widget<TextField>(find.byKey(const Key('identity-name')))
              .controller!
              .text,
          'Palestra Pro',
        );

        await review(t, 'proposal-accept');

        final now = service.load(proj)!;
        expect(now.name, 'Palestra Plus');
        expect(now.primary.hex, '#1D4ED8');
        expect(
          now.updatedAt!.isAfter(oldStamp.subtract(const Duration(seconds: 1))),
          isTrue,
        );
        expect(now.updatedAt!.year, isNot(2001));
        expect(
          const ProjectProposalsService().forField(proj, ContextField.identity),
          isEmpty,
        );
        expect(find.byKey(const Key('proposal-review')), findsNothing);
        expect(saved, 1);
        // The panel reloaded through projectIdentityProvider.
        expect(
          t
              .widget<TextField>(find.byKey(const Key('identity-name')))
              .controller!
              .text,
          'Palestra Plus',
        );
        expect(hexText(t, 'primary'), '#1D4ED8');
        expect(canSave(t), isFalse, reason: 'the form is what is on disk');
      });

      testWidgets('Scarta leaves identity.json as it was', (t) async {
        seed(identity(primary: '#000000'));
        final before = File('$proj/.brainiac/identity.json').readAsStringSync();
        agentProposes(identity(primary: '#1D4ED8'));
        await pump(t);

        await review(t, 'proposal-discard');

        expect(
          File('$proj/.brainiac/identity.json').readAsStringSync(),
          before,
        );
        expect(find.byKey(const Key('proposal-review')), findsNothing);
      });

      testWidgets('a first identity can be proposed to a project that has '
          'none', (t) async {
        agentProposes(identity(name: 'Nuova', primary: '#1D4ED8'));
        await pump(t);

        await review(t, 'proposal-accept');

        expect(service.load(proj)!.name, 'Nuova');
        expect(service.isCorrupt(proj), isFalse);
        expect(hexText(t, 'primary'), '#1D4ED8');
      });

      testWidgets('accepting one over unsaved edits keeps the form\'s draft '
          'and says the file moved', (t) async {
        seed(identity(primary: '#000000'));
        agentProposes(identity(primary: '#1D4ED8'));
        await pump(t);
        await t.enterText(find.byKey(const Key('identity-name')), 'Bozza');
        await t.pump();

        await review(t, 'proposal-accept');

        expect(service.load(proj)!.primary.hex, '#1D4ED8');
        expect(find.byKey(const Key('identity-file-moved')), findsOneWidget);
        expect(
          t
              .widget<TextField>(find.byKey(const Key('identity-name')))
              .controller!
              .text,
          'Bozza',
        );
      });
    });
  });

  group('round D', () {
    Finder toggle() => find.byKey(const Key('identity-palette-toggle'));
    Finder notice() => find.byKey(const Key('identity-corrupt'));

    testWidgets('«Richiudi» with a half-typed colour leaves «Salva» working: '
        'the closed fields take their typing with them', (t) async {
      ProjectManifest(
        type: 'api',
        recipe: 'api.fastapi',
        kind: ProjectKind.python,
      ).save(proj);
      seed();
      await pump(t);
      await t.tap(toggle());
      await t.pump();
      await type(t, 'primary', '#12');
      expect(canSave(t), isFalse);

      await t.tap(toggle()); // «Richiudi»
      await t.pump();
      await t.enterText(find.byKey(const Key('identity-tagline')), 'Nuova');
      await t.pump();
      expect(canSave(t), isTrue);

      await t.tap(toggle()); // «Apri comunque» again
      await t.pump();
      expect(hexText(t, 'primary'), '#000000');
      await type(t, 'primary', '#123456');
      expect(canSave(t), isTrue);
      await save(t);
      expect(service.load(proj)!.primary.hex, '#123456');
      expect(service.load(proj)!.tagline, 'Nuova');
    });

    testWidgets('the × on the only logo format left asks what «Rimuovi» asks', (
      t,
    ) async {
      seed();
      expect(
        await t.runAsync(
          () => service.saveLogo(
            proj,
            Uint8List.fromList(utf8.encode(_svg)),
            fileName: 'm.svg',
          ),
        ),
        isTrue,
      );
      await pump(t);

      await t.tap(find.byKey(const Key('identity-remove-svg')));
      await t.pumpAndSettle();
      expect(find.text('Togliere il logo?'), findsOneWidget);
      await t.tap(find.byKey(const Key('logo-remove-cancel')));
      await t.pumpAndSettle();
      expect(logoSvg().existsSync(), isTrue);
      expect(service.load(proj)!.logo?.svg, 'identity/logo.svg');

      await t.tap(find.byKey(const Key('identity-remove-svg')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('logo-remove-confirm')));
      await t.pumpAndSettle();
      expect(logoSvg().existsSync(), isFalse);
      expect(service.load(proj)!.logo, isNull);
    });

    testWidgets('the tagline counter counts what the file counts', (t) async {
      seed();
      await pump(t);
      // 70 letters and 6 flags: 76 on screen, 82 in identity.json.
      await t.enterText(
        find.byKey(const Key('identity-tagline')),
        '${'a' * 70}${'🇮🇹' * 6}',
      );
      await t.pump();
      expect(find.text('Troppo lungo'), findsOneWidget);
      expect(find.text('82/80'), findsOneWidget);
      expect(find.text('76/80'), findsNothing);
    });

    group('the symbolic link the notice names', () {
      String outside() {
        final elsewhere = Directory('${root.path}/elsewhere')..createSync();
        expect(service.save(elsewhere.path, identity(name: 'Altrove')), isTrue);
        return elsewhere.path;
      }

      testWidgets('.brainiac is the link: replace it with a real folder', (
        t,
      ) async {
        final elsewhere = outside();
        Link('$proj/.brainiac').createSync('$elsewhere/.brainiac');
        await pump(t);
        final text = t
            .widgetList<Text>(
              find.descendant(of: notice(), matching: find.byType(Text)),
            )
            .map((w) => w.data ?? '')
            .join(' ');
        expect(text, contains('.brainiac è un collegamento simbolico'));
        expect(text, contains('cartella vera'));
        expect(text, isNot(contains('identity.json passa')));
      });

      testWidgets('identity.json is the link: replace it with a real file', (
        t,
      ) async {
        final elsewhere = outside();
        Directory('$proj/.brainiac').createSync();
        Link(
          '$proj/.brainiac/identity.json',
        ).createSync('$elsewhere/.brainiac/identity.json');
        await pump(t);
        final text = t
            .widgetList<Text>(
              find.descendant(of: notice(), matching: find.byType(Text)),
            )
            .map((w) => w.data ?? '')
            .join(' ');
        expect(
          text,
          contains('.brainiac/identity.json è un collegamento simbolico'),
        );
        expect(text, contains('file vero'));
        expect(text, isNot(contains('cartella vera')));
      });
    });
  });
}
