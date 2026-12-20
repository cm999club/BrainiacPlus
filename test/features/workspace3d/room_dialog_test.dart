// Il guscio unico dei dialoghi della stanza (piano 2026-11-13, task 1):
// focus iniziale e ordine del Tab, la guardia delle bozze, Ctrl+Invio,
// l'annuncio per Orca, le misure, le conferme, i menu e i chip.
import 'dart:async';

import 'package:brainiac_plus/core/navigation/leave_guards.dart';
import 'package:brainiac_plus/core/theme/app_icons.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/hud_theme.dart';
import 'package:brainiac_plus/features/workspace3d/widgets/room_dialog.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/find_tooltip.dart';

/// Quello che il dialogo ha restituito, e quante volte si è chiuso.
class _Outcome {
  Object? result;
  int closed = 0;
}

void main() {
  const panel = ValueKey('workspace3d.panel');
  const close = ValueKey('workspace3d.panel.close');

  void sized(WidgetTester tester, Size size) {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
  }

  /// Una pagina con «Apri», che apre il dialogo di [builder].
  Future<_Outcome> host(
    WidgetTester tester,
    WidgetBuilder builder, {
    Size size = const Size(1000, 700),
    bool still = false,
  }) async {
    sized(tester, size);
    final out = _Outcome();
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: still),
          child: child!,
        ),
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: TextButton(
                key: const ValueKey('open'),
                onPressed: () async {
                  out.result = await showRoomDialog<Object>(
                    context,
                    builder: builder,
                  );
                  out.closed++;
                },
                child: const Text('Apri'),
              ),
            ),
          ),
        ),
      ),
    );
    return out;
  }

  Future<void> open(WidgetTester tester) async {
    await tester.tap(find.byKey(const ValueKey('open')));
    await tester.pumpAndSettle();
  }

  /// Vero se il focus è su [key] o dentro di lui.
  bool focusedIn(WidgetTester tester, Key key) {
    final ctx = FocusManager.instance.primaryFocus?.context;
    if (ctx == null) return false;
    final target = tester.element(find.byKey(key));
    if (ctx == target) return true;
    var inside = false;
    ctx.visitAncestorElements((e) {
      if (e == target) {
        inside = true;
        return false;
      }
      return true;
    });
    return inside;
  }

  Future<void> ctrlEnter(WidgetTester tester) async {
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
  }

  /// Due chip, «Annulla» e «Applica»: il dialogo tipo.
  Widget chooser(
    BuildContext context, {
    String title = 'Colore di «Cubo»',
    ValueListenable<bool>? dirty,
    FocusNode? initialFocus,
    FocusNode? secondNode,
    bool canApply = true,
  }) => RoomDialog(
    title: title,
    dirty: dirty,
    initialFocus: initialFocus,
    body: [
      roomChoiceChip(
        key: const ValueKey('chip.a'),
        label: 'viola',
        selected: false,
        onSelected: (_) {},
      ),
      roomChoiceChip(
        key: const ValueKey('chip.b'),
        label: 'indaco',
        selected: true,
        focusNode: secondNode,
        onSelected: (_) {},
      ),
    ],
    cancel: RoomAction(
      key: const ValueKey('cancel'),
      label: 'Annulla',
      onPressed: () => Navigator.of(context).pop(),
    ),
    primary: RoomAction(
      key: const ValueKey('go'),
      label: 'Applica',
      icon: AppIcons.check,
      tone: RoomActionTone.primary,
      why: canApply ? null : 'Scegli prima un valore',
      onPressed: canApply ? () => Navigator.of(context).pop('go') : null,
    ),
  );

  for (final size in const [Size(1000, 700), Size(1440, 900)]) {
    group('a ${size.width.round()} × ${size.height.round()}', () {
      testWidgets('focus: parte dal primo chip del corpo, poi Tab: corpo → '
          'Annulla → primaria → ✕', (tester) async {
        await host(tester, (c) => chooser(c), size: size);
        await open(tester);
        expect(focusedIn(tester, const ValueKey('chip.a')), isTrue);
        for (final next in const [
          ValueKey('chip.b'),
          ValueKey('cancel'),
          ValueKey('go'),
          close,
        ]) {
          await tester.sendKeyEvent(LogicalKeyboardKey.tab);
          await tester.pump();
          expect(focusedIn(tester, next), isTrue, reason: '$next');
        }
      });

      testWidgets('focus: con initialFocus parte da lì', (tester) async {
        final node = FocusNode();
        addTearDown(node.dispose);
        await host(
          tester,
          (c) => chooser(c, initialFocus: node, secondNode: node),
          size: size,
        );
        await open(tester);
        expect(focusedIn(tester, const ValueKey('chip.b')), isTrue);
      });

      testWidgets('misure: il riquadro sta nella finestra, la riga delle '
          'azioni è in vista e il corpo ha la barra', (tester) async {
        await host(
          tester,
          (c) => RoomDialog(
            title: 'Elenco',
            body: [
              for (var i = 0; i < 30; i++)
                ListTile(title: Text('Riga $i'), onTap: () {}),
            ],
            cancel: RoomAction(
              key: const ValueKey('cancel'),
              label: 'Annulla',
              onPressed: () => Navigator.of(c).pop(),
            ),
            primary: RoomAction(
              key: const ValueKey('go'),
              label: 'Fatto',
              icon: AppIcons.check,
              tone: RoomActionTone.primary,
              onPressed: () => Navigator.of(c).pop('go'),
            ),
          ),
          size: size,
        );
        await open(tester);
        final box = tester.getRect(find.byKey(panel));
        expect(box.height, lessThanOrEqualTo(size.height - 80));
        expect(box.width, 440);
        expect(
          tester.getRect(find.byKey(const ValueKey('go'))).bottom,
          lessThanOrEqualTo(size.height),
        );
        expect(
          find.descendant(
            of: find.byKey(panel),
            matching: find.byType(Scrollbar),
          ),
          findsWidgets,
        );
      });
    });
  }

  group('bozze', () {
    testWidgets('con modifiche Esc chiede; «Annulla» lì tiene il dialogo; '
        '«Scarta» lo chiude una volta sola', (tester) async {
      final dirty = ValueNotifier(true);
      addTearDown(dirty.dispose);
      final out = await host(tester, (c) => chooser(c, dirty: dirty));
      await open(tester);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.text('Scartare le modifiche?'), findsOneWidget);
      await tester.tap(find.byKey(const Key('discard-cancel')));
      await tester.pumpAndSettle();
      expect(find.text('Scartare le modifiche?'), findsNothing);
      expect(find.byKey(panel), findsOneWidget);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('discard-confirm')));
      await tester.pumpAndSettle();
      expect(find.byKey(panel), findsNothing);
      expect(find.text('Scartare le modifiche?'), findsNothing);
      // La pagina sotto c'è ancora: niente pop di troppo.
      expect(find.byKey(const ValueKey('open')), findsOneWidget);
      expect(out.closed, 1);
      expect(out.result, isNull);
    });

    testWidgets('con modifiche il clic fuori e ✕ fanno la stessa domanda', (
      tester,
    ) async {
      final dirty = ValueNotifier(true);
      addTearDown(dirty.dispose);
      await host(tester, (c) => chooser(c, dirty: dirty));
      await open(tester);

      await tester.tapAt(const Offset(4, 4));
      await tester.pumpAndSettle();
      expect(find.text('Scartare le modifiche?'), findsOneWidget);
      await tester.tap(find.byKey(const Key('discard-cancel')));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(close));
      await tester.pumpAndSettle();
      expect(find.text('Scartare le modifiche?'), findsOneWidget);
      await tester.tap(find.byKey(const Key('discard-cancel')));
      await tester.pumpAndSettle();
      expect(find.byKey(panel), findsOneWidget);
    });

    testWidgets('«Annulla» e la primaria non chiedono mai', (tester) async {
      final dirty = ValueNotifier(true);
      addTearDown(dirty.dispose);
      final out = await host(tester, (c) => chooser(c, dirty: dirty));
      await open(tester);
      await tester.tap(find.byKey(const ValueKey('cancel')));
      await tester.pumpAndSettle();
      expect(find.text('Scartare le modifiche?'), findsNothing);
      expect(find.byKey(panel), findsNothing);
      expect(out.closed, 1);

      await open(tester);
      await tester.tap(find.byKey(const ValueKey('go')));
      await tester.pumpAndSettle();
      expect(find.text('Scartare le modifiche?'), findsNothing);
      expect(out.result, 'go');
      expect(out.closed, 2);
    });

    testWidgets('«Scartare le modifiche?» è una conferma della stanza: ✕, '
        '«Annulla» bianco col focus, «Scarta» col bordo rosso, e Orca la '
        'sente', (tester) async {
      final heard = <String>[];
      tester.binding.defaultBinaryMessenger
          .setMockDecodedMessageHandler<Object?>(SystemChannels.accessibility, (
            message,
          ) async {
            final m = message! as Map;
            if (m['type'] == 'announce') {
              heard.add((m['data'] as Map)['message'] as String);
            }
            return null;
          });
      addTearDown(
        () => tester.binding.defaultBinaryMessenger
            .setMockDecodedMessageHandler<Object?>(
              SystemChannels.accessibility,
              null,
            ),
      );
      final dirty = ValueNotifier(true);
      addTearDown(dirty.dispose);
      await host(tester, (c) => chooser(c, dirty: dirty));
      await open(tester);
      heard.clear();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      final question = find.byKey(const ValueKey('workspace3d.discard'));
      expect(question, findsOneWidget);
      expect(heard, ['Scartare le modifiche? Esc chiude.']);
      expect(focusedIn(tester, const Key('discard-cancel')), isTrue);
      expect(
        find.descendant(of: question, matching: find.byKey(close)),
        findsOneWidget,
      );
      final keep = tester.widget<TextButton>(
        find.descendant(
          of: find.byKey(const Key('discard-cancel')),
          matching: find.byType(TextButton),
        ),
      );
      expect(keep.style?.foregroundColor?.resolve({}), isNot(HudTheme.accent));
      expect(keep.style?.foregroundColor?.resolve({})?.r, closeTo(1, 0.01));
      final drop = tester.widget<ButtonStyleButton>(
        find
            .descendant(
              of: find.byKey(const Key('discard-confirm')),
              matching: find.byWidgetPredicate((w) => w is ButtonStyleButton),
            )
            .first,
      );
      expect(drop.style?.side?.resolve({})?.color, HudTheme.danger);
      // Invio sulla rinuncia tiene il dialogo.
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(question, findsNothing);
      expect(find.byKey(panel), findsOneWidget);
    });

    testWidgets('un salto da qualunque parte (LeaveGuards) chiede anche lui; '
        'senza modifiche lascia andare', (tester) async {
      final dirty = ValueNotifier(true);
      addTearDown(dirty.dispose);
      final container = ProviderContainer();
      addTearDown(container.dispose);
      sized(tester, const Size(1000, 700));
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  key: const ValueKey('open'),
                  onPressed: () => showRoomDialog<Object>(
                    context,
                    builder: (c) => chooser(c, dirty: dirty),
                  ),
                  child: const Text('Apri'),
                ),
              ),
            ),
          ),
        ),
      );
      await open(tester);
      final guards = container.read(leaveGuardsProvider);
      expect(guards.isEmpty, isFalse);
      bool? answer;
      unawaited(guards.mayLeave().then((v) => answer = v));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('workspace3d.discard')), findsOneWidget);
      await tester.tap(find.byKey(const Key('discard-cancel')));
      await tester.pumpAndSettle();
      expect(answer, isFalse);
      expect(find.byKey(panel), findsOneWidget);

      dirty.value = false;
      expect(await guards.mayLeave(), isTrue);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('workspace3d.discard')), findsNothing);

      // Chiuso il dialogo, la guardia se ne va con lui.
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byKey(panel), findsNothing);
      expect(guards.isEmpty, isTrue);
    });

    testWidgets('bloccato (un lavoro in corso): Esc, ✕ e il clic fuori non '
        'chiudono e non chiedono', (tester) async {
      // Senza modifiche: Esc chiuderebbe subito, se non fosse bloccato.
      final dirty = ValueNotifier(false);
      addTearDown(dirty.dispose);
      final out = await host(
        tester,
        (c) => RoomDialog(
          title: 'Rinomina «Cubo»',
          dirty: dirty,
          locked: true,
          body: const [Text('corpo')],
        ),
      );
      await open(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(4, 4));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(close), warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(find.byKey(panel), findsOneWidget);
      expect(find.text('Scartare le modifiche?'), findsNothing);
      expect(out.closed, 0);
    });

    testWidgets('roomClose chiude il suo dialogo anche con una domanda '
        'sopra, e la domanda resta', (tester) async {
      late BuildContext inner;
      final out = await host(tester, (c) {
        inner = c;
        return const RoomDialog(title: 'Rinomina «Cubo»', body: [Text('x')]);
      });
      await open(tester);
      unawaited(roomConfirmDiscard(inner, message: 'Il nome va perso.'));
      await tester.pumpAndSettle();
      roomClose<Object>(inner, 'Libri');
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(out.result, 'Libri');
      expect(out.closed, 1);
      expect(find.byKey(const ValueKey('workspace3d.discard')), findsOneWidget);
    });

    testWidgets('senza modifiche Esc chiude subito', (tester) async {
      final dirty = ValueNotifier(false);
      addTearDown(dirty.dispose);
      final out = await host(tester, (c) => chooser(c, dirty: dirty));
      await open(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.text('Scartare le modifiche?'), findsNothing);
      expect(find.byKey(panel), findsNothing);
      expect(out.closed, 1);
    });
  });

  group('Ctrl+Invio', () {
    testWidgets('con la primaria accesa la preme', (tester) async {
      final out = await host(tester, (c) => chooser(c));
      await open(tester);
      await ctrlEnter(tester);
      expect(find.byKey(panel), findsNothing);
      expect(out.result, 'go');
    });

    testWidgets('con la primaria spenta niente, e il pulsante dice perché', (
      tester,
    ) async {
      final out = await host(tester, (c) => chooser(c, canApply: false));
      await open(tester);
      await ctrlEnter(tester);
      expect(find.byKey(panel), findsOneWidget);
      expect(out.closed, 0);
      expect(findTooltip('Scegli prima un valore'), findsOneWidget);
    });

    testWidgets('una primaria che toglie non si preme con Ctrl+Invio', (
      tester,
    ) async {
      var pressed = 0;
      final out = await host(
        tester,
        (c) => RoomDialog(
          title: 'Scritta di «Cubo»',
          // Un controllo col focus: Ctrl+Invio arriva al guscio da qui.
          body: [TextButton(onPressed: () {}, child: const Text('corpo'))],
          primary: RoomAction(
            key: const ValueKey('go'),
            label: 'Togli',
            tone: RoomActionTone.danger,
            onPressed: () => pressed++,
          ),
        ),
      );
      await open(tester);
      expect(FocusManager.instance.primaryFocus?.context?.widget, isNotNull);
      await ctrlEnter(tester);
      expect(pressed, 0);
      expect(out.closed, 0);
    });

    testWidgets('una conferma non si conferma con Ctrl+Invio neanche quando '
        'non toglie niente', (tester) async {
      sized(tester, const Size(1000, 700));
      final answers = <bool>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                key: const ValueKey('open'),
                onPressed: () async => answers.add(
                  await roomConfirm(
                    context,
                    title: 'Mettere 4 postazioni?',
                    body: 'Una per agente.',
                    go: RoomAction(
                      key: const ValueKey('go'),
                      label: 'Metti',
                      tone: RoomActionTone.primary,
                      onPressed: () {},
                    ),
                  ),
                ),
                child: const Text('Apri'),
              ),
            ),
          ),
        ),
      );
      await open(tester);
      await ctrlEnter(tester);
      expect(answers, isEmpty);
      expect(find.byKey(panel), findsOneWidget);
    });

    testWidgets('Invio da solo su un chip non chiude', (tester) async {
      final out = await host(tester, (c) => chooser(c));
      await open(tester);
      expect(focusedIn(tester, const ValueKey('chip.a')), isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.byKey(panel), findsOneWidget);
      expect(out.closed, 0);
    });
  });

  testWidgets('annuncio: «‹titolo›. Esc chiude.» una volta sola, anche se '
      'il contenuto si ricostruisce', (tester) async {
    final heard = <String>[];
    tester.binding.defaultBinaryMessenger.setMockDecodedMessageHandler<Object?>(
      SystemChannels.accessibility,
      (message) async {
        final m = message! as Map;
        if (m['type'] == 'announce') {
          heard.add((m['data'] as Map)['message'] as String);
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger
          .setMockDecodedMessageHandler<Object?>(
            SystemChannels.accessibility,
            null,
          ),
    );
    var count = 0;
    await host(
      tester,
      (c) => StatefulBuilder(
        builder: (context, setState) => RoomDialog(
          title: 'Avvisi',
          body: [
            TextButton(
              key: const ValueKey('again'),
              onPressed: () => setState(() => count++),
              child: Text('Ancora $count'),
            ),
          ],
        ),
      ),
    );
    await open(tester);
    for (var i = 0; i < 3; i++) {
      await tester.tap(find.byKey(const ValueKey('again')));
      await tester.pumpAndSettle();
    }
    expect(count, 3);
    expect(heard, ['Avvisi. Esc chiude.']);
  });

  group('misure', () {
    testWidgets('«wide» in una finestra di 480 px è largo 448', (tester) async {
      await host(
        tester,
        (c) => const RoomDialog(
          title: 'Corpo di «Revisore»',
          size: RoomDialogSize.wide,
          body: [Text('figura')],
        ),
        size: const Size(480, 700),
      );
      await open(tester);
      expect(tester.getSize(find.byKey(panel)).width, 448);
    });

    testWidgets('un titolo di 300 caratteri sta in due righe', (tester) async {
      final title = 'Nome lungo ' * 27 + 'fine';
      await host(
        tester,
        (c) => RoomDialog(title: title, body: const [Text('corpo')]),
      );
      await open(tester);
      final text = tester.widget<Text>(find.text(title));
      expect(text.maxLines, 2);
      expect(text.overflow, TextOverflow.ellipsis);
      final paragraph = tester.renderObject<RenderParagraph>(find.text(title));
      expect(paragraph.didExceedMaxLines, isTrue);
      expect(paragraph.size.height, lessThan(17 * 1.5 * 2 + 1));
    });

    test('roomName accorcia a 40 caratteri con «…»', () {
      final long = 'a' * 60;
      final short = roomName(long);
      expect(short.length, 40);
      expect(short.endsWith('…'), isTrue);
      expect(roomName('Cubo'), 'Cubo');
      expect(roomName('b' * 40), 'b' * 40);
    });
  });

  group('roomConfirm', () {
    /// Una pagina con «Apri» che chiede [roomConfirm].
    Future<List<bool>> pumpConfirm(
      WidgetTester tester, {
      bool still = false,
    }) async {
      sized(tester, const Size(1000, 700));
      final answers = <bool>[];
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: still),
            child: child!,
          ),
          home: Scaffold(
            body: Builder(
              builder: (context) => Center(
                child: TextButton(
                  key: const ValueKey('open'),
                  onPressed: () async => answers.add(
                    await roomConfirm(
                      context,
                      title: 'Svuotare la stanza?',
                      body: 'Tolgo 3 oggetti; le postazioni restano.',
                      go: RoomAction(
                        key: const ValueKey('go'),
                        label: 'Svuota',
                        icon: AppIcons.roomClear,
                        tone: RoomActionTone.danger,
                        onPressed: () {},
                      ),
                    ),
                  ),
                  child: const Text('Apri'),
                ),
              ),
            ),
          ),
        ),
      );
      return answers;
    }

    testWidgets('focus su «Annulla»: Invio → no; «Svuota» → sì; Esc → no', (
      tester,
    ) async {
      final answers = await pumpConfirm(tester);
      await open(tester);
      expect(
        focusedIn(tester, const ValueKey('workspace3d.confirm.keep')),
        isTrue,
      );
      expect(find.text('Annulla'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(answers, [false]);

      await open(tester);
      await tester.tap(find.byKey(const ValueKey('go')));
      await tester.pumpAndSettle();
      expect(answers, [false, true]);

      await open(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(answers, [false, true, false]);
    });

    testWidgets('il pulsante che toglie: bordo e segno rossi, parole '
        'bianche (il bianco sul rosso pieno sta a 3,76:1)', (tester) async {
      await pumpConfirm(tester);
      await open(tester);
      final button = tester.widget<ButtonStyleButton>(
        find
            .descendant(
              of: find.byKey(const ValueKey('go')),
              matching: find.byWidgetPredicate((w) => w is ButtonStyleButton),
            )
            .first,
      );
      final fill = button.style?.backgroundColor?.resolve({});
      expect(fill == null || fill.a == 0, isTrue, reason: '$fill');
      expect(button.style?.foregroundColor?.resolve({}), Colors.white);
      expect(button.style?.side?.resolve({})?.color, HudTheme.danger);
      final glyph = tester.widget<Icon>(
        find.descendant(
          of: find.byKey(const ValueKey('go')),
          matching: find.byIcon(AppIcons.roomClear),
        ),
      );
      expect(glyph.color, HudTheme.danger);
      expect(
        find.descendant(
          of: find.byKey(panel),
          matching: find.byIcon(AppIcons.warning),
        ),
        findsOneWidget,
      );
    });

    testWidgets('Ctrl+Invio non conferma: il focus è su «Annulla» perché '
        'un tasto non tolga niente per sbaglio', (tester) async {
      final answers = await pumpConfirm(tester);
      await open(tester);
      await ctrlEnter(tester);
      expect(find.byKey(panel), findsOneWidget);
      expect(answers, isEmpty);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.numpadEnter);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
      expect(answers, isEmpty);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(answers, [false]);
    });

    testWidgets('con «riduci movimento» si apre senza dissolvenza', (
      tester,
    ) async {
      await pumpConfirm(tester, still: true);
      await tester.tap(find.byKey(const ValueKey('open')));
      await tester.pump();
      await tester.pump();
      final route = ModalRoute.of(tester.element(find.byKey(panel)))!;
      expect(route.animation!.status, AnimationStatus.completed);
    });

    testWidgets('senza, la dissolvenza c\'è', (tester) async {
      await pumpConfirm(tester);
      await tester.tap(find.byKey(const ValueKey('open')));
      await tester.pump();
      await tester.pump();
      final route = ModalRoute.of(tester.element(find.byKey(panel)))!;
      expect(route.animation!.status, isNot(AnimationStatus.completed));
      await tester.pumpAndSettle();
    });
  });

  group('RoomMenuButton', () {
    testWidgets('sopra: il menu finisce sopra il pulsante; la scelta di '
        'oggi ha la spunta e lo dice; la scorciatoia non si legge', (
      tester,
    ) async {
      sized(tester, const Size(1000, 700));
      final handle = tester.ensureSemantics();
      String? picked;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Align(
              alignment: Alignment.bottomCenter,
              child: Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: RoomMenuButton<String>(
                  key: const ValueKey('menu'),
                  side: RoomMenuSide.above,
                  current: 'b',
                  tooltip: 'Vista',
                  onSelected: (v) => picked = v,
                  entries: const [
                    RoomMenuEntry(
                      key: ValueKey('m.a'),
                      value: 'a',
                      label: 'Ingresso',
                      icon: AppIcons.check,
                      shortcut: '1',
                    ),
                    RoomMenuEntry(
                      key: ValueKey('m.b'),
                      value: 'b',
                      label: 'Dall\'alto',
                      shortcut: '2',
                      checked: true,
                    ),
                    RoomMenuEntry(
                      key: ValueKey('m.c'),
                      value: 'c',
                      label: 'Duplica',
                      shortcut: 'Ctrl+D',
                      dividerBefore: true,
                      danger: true,
                    ),
                  ],
                  child: const Padding(
                    padding: EdgeInsets.all(8),
                    child: Text('Vista'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      final button = tester.getRect(find.byKey(const ValueKey('menu')));
      await tester.tap(find.byKey(const ValueKey('menu')));
      await tester.pumpAndSettle();
      final first = tester.getRect(find.byKey(const ValueKey('m.a')));
      final last = tester.getRect(find.byKey(const ValueKey('m.c')));
      expect(last.bottom, lessThan(button.top));
      expect(first.top, greaterThanOrEqualTo(0));
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('m.b')),
          matching: find.byIcon(AppIcons.check),
        ),
        findsOneWidget,
      );
      expect(find.bySemanticsLabel('Dall\'alto, scelta'), findsOneWidget);
      expect(find.bySemanticsLabel(RegExp('Ctrl\\+D')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('m.a')));
      await tester.pumpAndSettle();
      expect(picked, 'a');
      handle.dispose();
    });
  });

  group('roomChoiceChip', () {
    testWidgets('scelto: viola, testo bianco, la spunta al posto del segno', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Row(
              children: [
                roomChoiceChip(
                  key: const ValueKey('on'),
                  label: 'viola',
                  selected: true,
                  avatar: roomColorDot(HudTheme.violet),
                  onSelected: (_) {},
                ),
                roomChoiceChip(
                  key: const ValueKey('off'),
                  label: 'notte',
                  selected: false,
                  avatar: roomColorDot(HudTheme.panel),
                  onSelected: (_) {},
                ),
              ],
            ),
          ),
        ),
      );
      final on = tester.widget<ChoiceChip>(find.byKey(const ValueKey('on')));
      expect(on.selectedColor, HudTheme.violet);
      expect(on.labelStyle?.color, Colors.white);
      expect((on.avatar! as Icon).icon, AppIcons.check);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('on')),
          matching: find.byIcon(AppIcons.check),
        ),
        findsOneWidget,
      );
      final off = tester.widget<ChoiceChip>(find.byKey(const ValueKey('off')));
      expect(off.avatar, isNot(isA<Icon>()));
      expect(off.side?.color.a, closeTo(0.35, 0.01));
    });

    testWidgets('Orca sente quale è scelto: «viola, scelta»; le parole '
        'proprie del chip restano', (tester) async {
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Row(
              children: [
                roomChoiceChip(
                  key: const ValueKey('on'),
                  label: 'viola',
                  selected: true,
                  onSelected: (_) {},
                ),
                roomChoiceChip(
                  key: const ValueKey('off'),
                  label: 'notte',
                  selected: false,
                  onSelected: (_) {},
                ),
                roomChoiceChip(
                  key: const ValueKey('own'),
                  label: 'lavanda',
                  semanticsLabel: 'Accento: lavanda',
                  selected: true,
                  onSelected: (_) {},
                ),
              ],
            ),
          ),
        ),
      );
      expect(find.bySemanticsLabel('viola, scelta'), findsOneWidget);
      expect(find.bySemanticsLabel('notte'), findsOneWidget);
      expect(find.bySemanticsLabel(RegExp('notte, scelta')), findsNothing);
      expect(find.bySemanticsLabel('Accento: lavanda, scelta'), findsOneWidget);
      handle.dispose();
    });
  });

  group('menu lunghi', () {
    test('roomMenuHeight: tutte le righe se stanno, se no una riga tagliata '
        'a metà in fondo', () {
      expect(roomMenuHeight(const [40, 40, 40], 400), 8 + 120 + 8);
      final h = roomMenuHeight(List.filled(14, 40.0), 420);
      expect(h, lessThanOrEqualTo(420));
      // L'ultima riga visibile è a metà: (h − 8) non è un multiplo di 40.
      expect((h - 8) % 40, 20);
    });

    testWidgets('a 1000 × 680 un menu di 16 righe sta nella finestra, senza '
        'ombra, con la barra in vista e una riga tagliata', (tester) async {
      // 680 × 0,6 = 408 = 8 + 10 righe intere: senza il taglio, la lista
      // finirebbe a filo col bordo.
      sized(tester, const Size(1000, 680));
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Align(
              alignment: Alignment.bottomCenter,
              child: RoomMenuButton<int>(
                key: const ValueKey('menu'),
                side: RoomMenuSide.above,
                onSelected: (_) {},
                entries: [
                  for (var i = 0; i < 16; i++)
                    RoomMenuEntry(
                      key: ValueKey('m.$i'),
                      value: i,
                      label: 'Postazione $i',
                    ),
                ],
                child: const Padding(
                  padding: EdgeInsets.all(8),
                  child: Text('Vista'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.byKey(const ValueKey('menu')));
      await tester.pumpAndSettle();
      final menu = find
          .ancestor(
            of: find.byKey(const ValueKey('m.0')),
            matching: find.byType(Material),
          )
          .last;
      final box = tester.getRect(menu);
      expect(box.top, greaterThanOrEqualTo(0));
      expect(box.height, lessThanOrEqualTo(680 * 0.6 + 0.5));
      expect(tester.widget<Material>(menu).elevation, 0);
      final cut = [
        for (var i = 0; i < 16; i++)
          if (find.byKey(ValueKey('m.$i')).evaluate().isNotEmpty)
            tester.getRect(find.byKey(ValueKey('m.$i'))),
      ].where((r) => r.top < box.bottom - 1 && r.bottom > box.bottom + 1);
      expect(cut, isNotEmpty, reason: 'una riga tagliata dal bordo');
      final scrollbar = tester.widget<Theme>(
        find
            .ancestor(
              of: find.byKey(const ValueKey('m.0')),
              matching: find.byType(Theme),
            )
            .first,
      );
      expect(
        scrollbar.data.scrollbarTheme.thumbVisibility?.resolve({}),
        isTrue,
      );
    });
  });

  // Task 6: la barra di una decisione sopra la stanza.
  group('RoomDecisionBar', () {
    Widget host({
      double width = 800,
      List<String> notes = const [],
      VoidCallback? onGo,
      VoidCallback? onCancel,
    }) => MaterialApp(
      home: Scaffold(
        backgroundColor: HudTheme.background,
        body: Center(
          child: SizedBox(
            width: width,
            child: Center(
              child: RoomDecisionBar(
                question: 'Mettere 4 postazioni per «rete7»?',
                notes: notes,
                notesKey: const ValueKey('notes'),
                cancel: RoomAction(
                  key: const ValueKey('cancel'),
                  label: 'Annulla',
                  onPressed: onCancel ?? () {},
                ),
                primary: RoomAction(
                  key: const ValueKey('go'),
                  label: 'Metti le postazioni',
                  icon: AppIcons.check,
                  tone: RoomActionTone.primary,
                  onPressed: onGo ?? () {},
                ),
              ),
            ),
          ),
        ),
      ),
    );

    bool focusedIn(WidgetTester tester, String key) {
      final focused = FocusManager.instance.primaryFocus?.context;
      if (focused == null) return false;
      final element = tester.element(find.byKey(ValueKey(key)));
      var inside = identical(focused, element);
      focused.visitAncestorElements((e) {
        if (identical(e, element)) inside = true;
        return !inside;
      });
      return inside;
    }

    testWidgets('il focus va alla primaria dopo il primo fotogramma; '
        '«Annulla» a sinistra della primaria, la domanda a sinistra di '
        'tutti e due', (tester) async {
      var went = 0;
      await tester.pumpWidget(host(onGo: () => went++));
      await tester.pump();
      expect(focusedIn(tester, 'go'), isTrue);
      expect(
        RoomDecisionBar.focusIn(FocusManager.instance.primaryFocus),
        isTrue,
      );
      final question = tester.getRect(
        find.text('Mettere 4 postazioni per «rete7»?'),
      );
      final cancel = tester.getRect(find.byKey(const ValueKey('cancel')));
      final go = tester.getRect(find.byKey(const ValueKey('go')));
      expect(question.right, lessThanOrEqualTo(cancel.left));
      expect(cancel.right, lessThanOrEqualTo(go.left));
      // La primaria è il pulsante pieno del tema, con la sua icona.
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('go')),
          matching: find.byIcon(AppIcons.check),
        ),
        findsOneWidget,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(went, 1);
    });

    testWidgets('stretta: i pulsanti sotto la domanda, a destra; le note '
        'scorrono oltre 120 px', (tester) async {
      await tester.pumpWidget(
        host(
          width: 360,
          notes: [for (var i = 0; i < 12; i++) '«Vaso $i» resta fuori.'],
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
      final question = tester.getRect(
        find.text('Mettere 4 postazioni per «rete7»?'),
      );
      final go = tester.getRect(find.byKey(const ValueKey('go')));
      expect(go.top, greaterThanOrEqualTo(question.bottom));
      final notes = tester.getRect(find.byKey(const ValueKey('notes')));
      expect(notes.height, lessThanOrEqualTo(120 + 6));
    });

    test('barCoversGhosts: un fantasma sotto la barra (o a un passo) sì, '
        'fuori o dietro la camera no', () {
      const bar = Rect.fromLTWH(200, 600, 400, 80);
      expect(barCoversGhosts(bar, const [Offset(400, 640)]), isTrue);
      expect(barCoversGhosts(bar, const [Offset(400, 590)]), isTrue);
      expect(barCoversGhosts(bar, const [Offset(400, 300), null]), isFalse);
      expect(barCoversGhosts(bar, const [Offset(100, 640)]), isFalse);
    });
  });
}
