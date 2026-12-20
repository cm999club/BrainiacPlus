import 'dart:async';

import 'package:brainiac_plus/core/theme/app_icons.dart';
import 'package:brainiac_plus/core/theme/colors.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/project/unsaved_edits.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/services/extended_settings_storage.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

/// A panel in miniature: [unsaved] is what the user has done to it, and it
/// builds and `setState`s like the six Kit panels.
class _Probe extends StatefulWidget {
  final ValueNotifier<bool>? dirty;
  final bool initiallyUnsaved;

  const _Probe({this.dirty, this.initiallyUnsaved = false});

  @override
  State<_Probe> createState() => _ProbeState();
}

class _ProbeState extends State<_Probe> with ReportsUnsavedEdits<_Probe> {
  late bool unsaved = widget.initiallyUnsaved;

  @override
  ValueNotifier<bool>? get unsavedEditsNotifier => widget.dirty;

  @override
  bool get hasUnsavedEdits => unsaved;

  /// An edit, the way a panel makes one: in an event handler, with setState.
  void set(bool value) => setState(() => unsaved = value);

  @override
  Widget build(BuildContext context) {
    reportUnsavedEdits(hasUnsavedEdits);
    return Text(unsaved ? 'unsaved' : 'saved');
  }
}

void main() {
  _ProbeState probe(WidgetTester t) =>
      t.state<_ProbeState>(find.byType(_Probe));

  group('ReportsUnsavedEdits', () {
    testWidgets('a panel nobody listens to reports to no one', (t) async {
      await t.pumpWidget(const MaterialApp(home: _Probe()));
      probe(t).set(true);
      await t.pump();
      expect(find.text('unsaved'), findsOneWidget);
    });

    testWidgets('an edit tells the notifier in the edit itself, before any '
        'frame', (t) async {
      final dirty = ValueNotifier(false);
      addTearDown(dirty.dispose);
      await t.pumpWidget(MaterialApp(home: _Probe(dirty: dirty)));

      probe(t).set(true);
      expect(
        dirty.value,
        isTrue,
        reason:
            'no pump: a close in this very '
            'frame must find it',
      );

      probe(t).set(false);
      expect(dirty.value, isFalse);
    });

    testWidgets('the notifier follows the panel, and is told only when the '
        'answer changes', (t) async {
      final dirty = ValueNotifier(false);
      addTearDown(dirty.dispose);
      final seen = <bool>[];
      dirty.addListener(() => seen.add(dirty.value));
      await t.pumpWidget(MaterialApp(home: _Probe(dirty: dirty)));
      expect(dirty.value, isFalse);
      expect(seen, isEmpty);

      probe(t).set(true);
      await t.pump();
      probe(t).set(true);
      await t.pump();
      expect(dirty.value, isTrue);
      expect(seen, [true], reason: 'a rebuild with the same answer is quiet');

      probe(t).set(false);
      await t.pump();
      expect(seen, [true, false]);
    });

    testWidgets('a listener that is a widget is told outside the build, so a '
        'rebuild from it throws nothing', (t) async {
      final dirty = ValueNotifier(false);
      addTearDown(dirty.dispose);
      await t.pumpWidget(
        MaterialApp(
          home: Column(
            children: [
              ValueListenableBuilder<bool>(
                valueListenable: dirty,
                builder: (_, value, _) => Text('screen sees $value'),
              ),
              _Probe(dirty: dirty),
            ],
          ),
        ),
      );
      probe(t).set(true);
      await t.pump();
      expect(t.takeException(), isNull);
      expect(find.text('screen sees true'), findsOneWidget);
    });

    testWidgets('a panel that opens unsaved tells the notifier by the end of '
        'its first frame, to a listener that is a widget too', (t) async {
      final dirty = ValueNotifier(false);
      addTearDown(dirty.dispose);
      await t.pumpWidget(
        MaterialApp(
          home: Column(
            children: [
              // Rebuilds from the notifier: it must not be told in the middle
              // of the build that is deciding the answer.
              ValueListenableBuilder<bool>(
                valueListenable: dirty,
                builder: (_, value, _) => Text('screen sees $value'),
              ),
              _Probe(dirty: dirty, initiallyUnsaved: true),
            ],
          ),
        ),
      );
      expect(t.takeException(), isNull);
      expect(dirty.value, isTrue);
      await t.pump();
      expect(find.text('screen sees true'), findsOneWidget);
    });

    testWidgets('another notifier is brought up to date by the next build', (
      t,
    ) async {
      final first = ValueNotifier(false);
      final second = ValueNotifier(false);
      addTearDown(first.dispose);
      addTearDown(second.dispose);
      await t.pumpWidget(
        MaterialApp(home: _Probe(dirty: first, initiallyUnsaved: true)),
      );
      expect(first.value, isTrue);

      await t.pumpWidget(
        MaterialApp(home: _Probe(dirty: second, initiallyUnsaved: true)),
      );
      expect(second.value, isTrue);
    });
  });

  group('unsavedPanelsMessage', () {
    test('one panel, two, three', () {
      expect(
        unsavedPanelsMessage(['Regole']),
        'Il pannello Regole ha modifiche non salvate.',
      );
      expect(
        unsavedPanelsMessage(['Regole', 'Memoria']),
        'I pannelli Regole e Memoria hanno modifiche non salvate.',
      );
      expect(
        unsavedPanelsMessage(['Identità', 'Regole', 'Skill']),
        'I pannelli Identità, Regole e Skill hanno modifiche non salvate.',
      );
    });
  });

  group('confirmDiscardEdits', () {
    Future<BuildContext> mount(WidgetTester t) async {
      late BuildContext context;
      await t.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (c) {
              context = c;
              return const SizedBox();
            },
          ),
        ),
      );
      return context;
    }

    testWidgets('says what is at stake and offers «Annulla» and «Scarta»', (
      t,
    ) async {
      final answer = confirmDiscardEdits(await mount(t), panels: ['Skill']);
      await t.pumpAndSettle();
      expect(find.text('Scartare le modifiche?'), findsOneWidget);
      expect(
        find.text('Il pannello Skill ha modifiche non salvate.'),
        findsOneWidget,
      );
      expect(find.text('Annulla'), findsOneWidget);
      expect(find.text('Scarta'), findsOneWidget);
      expect(find.byIcon(AppIcons.warning), findsOneWidget);

      await t.tap(find.byKey(const Key('discard-cancel')));
      await t.pumpAndSettle();
      expect(await answer, isFalse);
    });

    testWidgets('several panels are named together', (t) async {
      // The question answers when its dialog closes; here and below the
      // test only looks at the dialog.
      unawaited(
        confirmDiscardEdits(await mount(t), panels: ['Regole', 'Memoria']),
      );
      await t.pumpAndSettle();
      expect(
        find.text('I pannelli Regole e Memoria hanno modifiche non salvate.'),
        findsOneWidget,
      );
    });

    testWidgets('«Scarta» answers yes', (t) async {
      final answer = confirmDiscardEdits(await mount(t), panels: ['Regole']);
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('discard-confirm')));
      await t.pumpAndSettle();
      expect(await answer, isTrue);
    });

    testWidgets('a tap outside is a «no»', (t) async {
      final answer = confirmDiscardEdits(await mount(t), panels: ['Regole']);
      await t.pumpAndSettle();
      await t.tapAt(const Offset(2, 2));
      await t.pumpAndSettle();
      expect(find.text('Scartare le modifiche?'), findsNothing);
      expect(await answer, isFalse);
    });

    testWidgets('Esc is a «no»', (t) async {
      final answer = confirmDiscardEdits(await mount(t), panels: ['Regole']);
      await t.pumpAndSettle();
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.pumpAndSettle();
      expect(find.text('Scartare le modifiche?'), findsNothing);
      expect(await answer, isFalse);
    });

    testWidgets('«Scarta» is in the error colour, on the HUD frame', (t) async {
      unawaited(confirmDiscardEdits(await mount(t), panels: ['Regole']));
      await t.pumpAndSettle();
      final scarta = t.widget<FilledButton>(
        find.byKey(const Key('discard-confirm')),
      );
      expect(
        scarta.style?.backgroundColor?.resolve(const {}),
        AppColors.systemRed,
      );
      final frame = t.widget<Dialog>(find.byType(Dialog));
      expect(frame.shape, isA<RoundedRectangleBorder>());
    });

    testWidgets('a message of its own takes the place of the panels\' '
        'sentence, and «Scarta» still answers yes', (t) async {
      final answer = confirmDiscardEdits(
        await mount(t),
        message: 'L\'automazione ha modifiche non salvate.',
      );
      await t.pumpAndSettle();
      expect(find.text('Scartare le modifiche?'), findsOneWidget);
      expect(
        find.text('L\'automazione ha modifiche non salvate.'),
        findsOneWidget,
      );
      expect(find.textContaining('pannell'), findsNothing);

      await t.tap(find.byKey(const Key('discard-confirm')));
      await t.pumpAndSettle();
      expect(await answer, isTrue);
    });

    /// The question's fade, one frame (16 ms) after it was asked: 1 when it
    /// appears at once, less while it is still fading in.
    Future<double> fadeAfterOneFrame(WidgetTester t) async {
      await t.pump();
      await t.pump(const Duration(milliseconds: 16));
      final fades = t
          .widgetList<FadeTransition>(
            find.ancestor(
              of: find.text('Scartare le modifiche?'),
              matching: find.byType(FadeTransition),
            ),
          )
          .toList();
      expect(fades, isNotEmpty);
      return fades.map((f) => f.opacity.value).reduce((a, b) => a < b ? a : b);
    }

    testWidgets('with reduced motion the question appears at once, without '
        'the fade', (t) async {
      late BuildContext context;
      await t.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: true),
            child: child!,
          ),
          home: Builder(
            builder: (c) {
              context = c;
              return const SizedBox();
            },
          ),
        ),
      );
      unawaited(confirmDiscardEdits(context, panels: ['Regole']));
      expect(await fadeAfterOneFrame(t), 1);
      await t.pumpAndSettle();
    });

    testWidgets('with the app\'s power save on, the same', (t) async {
      late BuildContext context;
      await t.pumpWidget(
        ProviderScope(
          overrides: [
            extendedSettingsProvider.overrideWith(
              (ref) => _FixedSettings(
                const ExtendedAppSettings(powerSaveEnabled: true),
              ),
            ),
          ],
          child: MaterialApp(
            home: Builder(
              builder: (c) {
                context = c;
                return const SizedBox();
              },
            ),
          ),
        ),
      );
      unawaited(confirmDiscardEdits(context, panels: ['Regole']));
      expect(await fadeAfterOneFrame(t), 1);
      await t.pumpAndSettle();
    });

    testWidgets('otherwise it fades in like the other dialogs', (t) async {
      unawaited(confirmDiscardEdits(await mount(t), panels: ['Regole']));
      expect(await fadeAfterOneFrame(t), lessThan(1));
      await t.pumpAndSettle();
    });
  });
}

class _NullStorage extends ExtendedSettingsStorage {
  @override
  Future<ExtendedAppSettings?> load() async => null;
  @override
  Future<void> save(ExtendedAppSettings settings) async {}
}

/// Settings held at [initial]: nothing read from or written to disk.
class _FixedSettings extends ExtendedSettingsController {
  _FixedSettings(ExtendedAppSettings initial) : super(_NullStorage()) {
    state = initial;
  }
}
