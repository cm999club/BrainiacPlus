// L'editor «Corpo…» sul guscio dei dialoghi (piano 2026-11-13, task 3):
// anteprima a sinistra che resta in vista mentre le scelte scorrono,
// «Figura», «Casuale» che non tocca la scrivania e «Com'era» che riporta
// il corpo di quando il dialogo si è aperto.
import 'dart:math' as math;

import 'package:brainiac_plus/features/ai_assistant/models/agent_ref.dart';
import 'package:brainiac_plus/features/workspace3d/office/body_spec.dart';
import 'package:brainiac_plus/features/workspace3d/office/workstation_parts.dart';
import 'package:brainiac_plus/features/workspace3d/render/room_camera.dart';
import 'package:brainiac_plus/features/workspace3d/scene/components.dart';
import 'package:brainiac_plus/features/workspace3d/widgets/body_editor.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/find_tooltip.dart';

const _ref = AgentRef(
  kind: AgentRefKind.project,
  projectPath: '/ws/rete7',
  agentId: 'gameplay',
);

const _start = Workstation(
  agent: _ref,
  body: BodySpec(),
  desk: DeskStyle.console,
);

class _Outcome {
  Workstation? result;
  int closed = 0;
}

void main() {
  Future<_Outcome> host(
    WidgetTester tester, {
    Size size = const Size(1440, 900),
    int seed = 11,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final out = _Outcome();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: TextButton(
                key: const ValueKey('open'),
                onPressed: () async {
                  out.result = await showBodyEditor(
                    context,
                    name: 'Gameplay',
                    station: _start,
                    random: math.Random(seed),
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
    await tester.tap(find.byKey(const ValueKey('open')));
    await tester.pumpAndSettle();
    return out;
  }

  Future<void> tapKey(WidgetTester tester, String key) async {
    final f = find.byKey(ValueKey(key));
    await tester.ensureVisible(f);
    await tester.pumpAndSettle();
    await tester.tap(f);
    await tester.pumpAndSettle();
  }

  const preview = ValueKey('workspace3d.body.preview');

  for (final size in const [Size(1440, 900), Size(1000, 700)]) {
    testWidgets('a ${size.width.round()} × ${size.height.round()} l\'anteprima '
        'sta a sinistra e resta in vista dopo aver fatto scorrere le scelte '
        'in fondo', (tester) async {
      await host(tester, size: size);
      expect(find.text('Corpo di «Gameplay»'), findsOneWidget);
      expect(find.text('FIGURA'), findsOneWidget);
      expect(find.text('FORMA'), findsNothing);
      final before = tester.getRect(find.byKey(preview));
      final firstChip = tester.getRect(
        find.byKey(const ValueKey('workspace3d.body.archetype.humanoid')),
      );
      expect(before.right, lessThanOrEqualTo(firstChip.left));
      expect(before.width, closeTo(200, 1));
      expect(before.height, closeTo(260, 1));

      // Statura e Scrivania stanno nel corpo che scorre.
      await tester.ensureVisible(
        find.byKey(const ValueKey('workspace3d.body.desk.classic')),
      );
      await tester.pumpAndSettle();
      final after = tester.getRect(find.byKey(preview));
      expect(after, before);
      final window = Offset.zero & size;
      expect(window.contains(after.topLeft), isTrue);
      expect(window.contains(after.bottomRight), isTrue);
      final panel = tester.getRect(
        find.byKey(const ValueKey('workspace3d.panel')),
      );
      expect(panel.bottom, lessThanOrEqualTo(size.height));
      expect(tester.takeException(), isNull);
    });
  }

  test('l\'anteprima inquadra la figura: la testa sta nel riquadro, sopra '
      'lo schermo e mai dietro, per ogni figura e scrivania', () {
    const w = 200.0, h = 260.0;
    for (final a in BodyArchetype.values) {
      for (final d in DeskStyle.values) {
        for (final stature in [BodySpec.minStature, BodySpec.maxStature]) {
          final parts = workstationParts(
            BodySpec(archetype: a, stature: stature),
            d,
          );
          ScreenPoint at(Vec3 local) =>
              kBodyPreviewCamera.project(kBodyPreviewPos + local, w, h)!;
          final head = parts.firstWhere((p) => p.role == 'head');
          final top = at(head.offset + Vec3(0, head.size.y / 2, 0));
          final centre = at(head.offset);
          final why = '${a.name} ${d.name} $stature';
          expect(top.y, greaterThan(4), reason: why);
          expect(centre.x, inInclusiveRange(20, w - 20), reason: why);
          // La testa sta sopra ogni schermo (sullo schermo, y più piccola):
          // niente la copre.
          for (final m in parts.where((p) => p.role == 'monitor')) {
            final screenTop = at(m.offset + Vec3(0, m.size.y / 2, 0));
            expect(centre.y, lessThan(screenTop.y), reason: why);
          }
          // E riempie: la testa a metà altezza o più su, non un puntino in
          // fondo.
          expect(centre.y, lessThan(h * 0.6), reason: why);
        }
      }
    }
  });

  testWidgets('a 520 px di finestra l\'anteprima sta sopra le scelte', (
    tester,
  ) async {
    await host(tester, size: const Size(520, 900));
    final p = tester.getRect(find.byKey(preview));
    final firstChip = tester.getRect(
      find.byKey(const ValueKey('workspace3d.body.archetype.humanoid')),
    );
    expect(p.bottom, lessThanOrEqualTo(firstChip.top));
    expect(tester.takeException(), isNull);
  });

  testWidgets('si apre col focus sulla figura di oggi; Esc dopo una scelta '
      'chiede', (tester) async {
    final out = await host(tester);
    final focused = FocusManager.instance.primaryFocus!.context!;
    expect(
      focused.findAncestorWidgetOfExactType<ChoiceChip>()?.key,
      ValueKey('workspace3d.body.archetype.${_start.body.archetype.name}'),
    );
    await tapKey(tester, 'workspace3d.body.head.visor');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('Scartare le modifiche?'), findsOneWidget);
    await tester.tap(find.byKey(const Key('discard-confirm')));
    await tester.pumpAndSettle();
    expect(out.closed, 1);
    expect(out.result, isNull);
  });

  testWidgets('«Casuale» due volte non tocca la scrivania; «Com\'era» riporta '
      'il corpo di partenza e allora «Applica» restituisce quello di prima', (
    tester,
  ) async {
    final out = await host(tester, seed: 3);
    // Prima di un «Casuale» non c'è niente da riportare.
    expect(find.byKey(const ValueKey('workspace3d.body.undo')), findsNothing);
    await tapKey(tester, 'workspace3d.body.random');
    await tapKey(tester, 'workspace3d.body.random');
    final r = math.Random(3)..nextInt(1 << 32);
    final second = BodySpec.fromSeed(r.nextInt(1 << 32));
    // La scrivania scelta resta.
    expect(
      tester
          .widget<ChoiceChip>(
            find.byKey(const ValueKey('workspace3d.body.desk.console')),
          )
          .selected,
      isTrue,
    );
    expect(
      tester
          .widget<ChoiceChip>(
            find.byKey(
              ValueKey('workspace3d.body.archetype.${second.archetype.name}'),
            ),
          )
          .selected,
      isTrue,
    );

    await tapKey(tester, 'workspace3d.body.undo');
    expect(find.byKey(const ValueKey('workspace3d.body.undo')), findsNothing);
    await tapKey(tester, 'workspace3d.body.apply');
    expect(out.closed, 1);
    expect(out.result?.body, _start.body);
    expect(out.result?.desk, _start.desk);
  });

  testWidgets('i pallini hanno il bordo: «notte» si vede sul pannello', (
    tester,
  ) async {
    await host(tester);
    final chip = tester.widget<ChoiceChip>(
      find.byKey(const ValueKey('workspace3d.body.primary.panel')),
    );
    final dot = find.descendant(
      of: find.byKey(const ValueKey('workspace3d.body.primary.panel')),
      matching: find.byType(Container),
    );
    expect(chip.selected, isFalse);
    final box =
        tester.widget<Container>(dot.first).decoration! as BoxDecoration;
    expect(box.border, isNotNull);
  });

  testWidgets('i tre gruppi di colori si distinguono per Orca: il chip e '
      'la scelta dicono anche il gruppo', (tester) async {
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
    final handle = tester.ensureSemantics();
    await host(tester);
    final accent = _start.body.accent;
    final other = BodySpec.naturalTokens.firstWhere((t) => t != accent);
    final key = 'workspace3d.body.accent.${other.name}';
    final words = bodyColorWords('Accento', other);
    expect(words, startsWith('Accento: '));
    expect(find.bySemanticsLabel(words), findsOneWidget);
    await tapKey(tester, key);
    expect(heard.last, 'Scelto: $words.');
    expect(find.bySemanticsLabel('$words, scelta'), findsOneWidget);
    // Lo stesso colore nel gruppo principale ha un'altra etichetta.
    expect(
      find.bySemanticsLabel(
        RegExp('^${RegExp.escape(bodyColorWords('Colore principale', other))}'),
      ),
      findsOneWidget,
    );
    handle.dispose();
  });

  testWidgets('due accessori: il terzo è spento e dice perché; ogni scelta '
      'si dice a Orca', (tester) async {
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
    await host(tester);
    await tapKey(tester, 'workspace3d.body.accessory.headphones');
    await tapKey(tester, 'workspace3d.body.accessory.antenna');
    expect(
      tester
          .widget<ChoiceChip>(
            find.byKey(const ValueKey('workspace3d.body.accessory.glasses')),
          )
          .onSelected,
      isNull,
    );
    // Occhiali e sciarpa: spenti tutti e due, col perché.
    expect(findTooltip('Al massimo due: togline uno'), findsNWidgets(2));
    expect(heard, contains('Scelto: Cuffie.'));
    await tapKey(tester, 'workspace3d.body.accessory.antenna');
    expect(heard.last, startsWith('Tolto: '));
  });
}
