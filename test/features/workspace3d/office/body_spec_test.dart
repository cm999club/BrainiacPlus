import 'dart:convert';

import 'package:brainiac_plus/features/ai_assistant/models/agent_ref.dart';
import 'package:brainiac_plus/features/workspace3d/office/body_spec.dart';
import 'package:brainiac_plus/features/workspace3d/scene/components.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const path = '/home/me/sviluppo/rete7';
  AgentRef sub(String id, [String p = path]) =>
      AgentRef(kind: AgentRefKind.project, projectPath: p, agentId: id);

  group('BodySpec', () {
    const custom = BodySpec(
      archetype: BodyArchetype.robot,
      head: BodyHead.visor,
      primary: HudToken.violet,
      secondary: HudToken.panel,
      accent: HudToken.amber,
      accessories: {BodyAccessory.antenna, BodyAccessory.glasses},
      stature: 0.85,
    );

    test('uguaglianza per valore, anche degli accessori', () {
      expect(
        custom,
        const BodySpec(
          archetype: BodyArchetype.robot,
          head: BodyHead.visor,
          primary: HudToken.violet,
          secondary: HudToken.panel,
          accent: HudToken.amber,
          accessories: {BodyAccessory.glasses, BodyAccessory.antenna},
          stature: 0.85,
        ),
      );
      expect(custom.hashCode, isNot(const BodySpec().hashCode));
      expect(custom == const BodySpec(), isFalse);
    });

    test('il JSON fa andata e ritorno', () {
      for (final b in [const BodySpec(), custom]) {
        expect(BodySpec.fromJson(jsonDecode(jsonEncode(b.toJson()))), b);
      }
      expect(custom.toJson()['accessories'], ['antenna', 'glasses']);
    });

    test('un JSON del tipo sbagliato è una FormatException', () {
      final bad = <Object?>[
        null,
        3,
        {'archetype': 'alieno'},
        {'head': 1},
        {'primary': '#ff0000'},
        {'accessories': 'antenna'},
        {
          'accessories': ['cappello'],
        },
        {'stature': 'alta'},
      ];
      for (final json in bad) {
        expect(
          () => BodySpec.fromJson(json),
          throwsA(isA<FormatException>()),
          reason: '$json',
        );
      }
    });

    test('isValid: al massimo due accessori, statura 0,8–1,0', () {
      expect(custom.isValid, isTrue);
      expect(const BodySpec(stature: 0.8).isValid, isTrue);
      expect(const BodySpec(stature: 1.0).isValid, isTrue);
      expect(const BodySpec(stature: 0.79).isValid, isFalse);
      expect(const BodySpec(stature: 1.01).isValid, isFalse);
      expect(const BodySpec(stature: double.nan).isValid, isFalse);
      expect(
        const BodySpec(
          accessories: {
            BodyAccessory.antenna,
            BodyAccessory.glasses,
            BodyAccessory.scarf,
          },
        ).isValid,
        isFalse,
      );
    });

    test('forAgent è deterministico e valido', () {
      final a = BodySpec.forAgent(sub('tester'));
      expect(BodySpec.forAgent(sub('tester')), a);
      expect(a.isValid, isTrue);
      // Non dipende da hashCode di Dart: il valore resta lo stesso fra
      // un'esecuzione e l'altra.
      expect(a, _golden);
    });

    test('fromSeed: lo stesso seme dà lo stesso corpo, sempre valido; '
        'forAgent è fromSeed dell\'impronta', () {
      for (final seed in [0, 1, 42, 0x7fffffff, 0xffffffff, 123456789]) {
        final b = BodySpec.fromSeed(seed);
        expect(BodySpec.fromSeed(seed), b);
        expect(b.isValid, isTrue);
        expect(b.primary, isNot(b.secondary));
        for (final t in [b.primary, b.secondary, b.accent]) {
          expect(BodySpec.naturalTokens, contains(t));
        }
      }
      final ref = sub('tester');
      expect(
        BodySpec.forAgent(ref),
        BodySpec.fromSeed(
          fnv1a32(utf8.encode('${ref.recordId}|${ref.projectPath}')),
        ),
      );
      final seeds = {for (var s = 0; s < 40; s++) BodySpec.fromSeed(s * 7919)};
      expect(seeds.length, greaterThan(30));
    });

    test('fnv1a32 è FNV-1a a 32 bit', () {
      expect(fnv1a32(const []), 0x811c9dc5);
      expect(fnv1a32('a'.codeUnits), 0xe40c292c);
      expect(fnv1a32('foobar'.codeUnits), 0xbf9cf968);
    });

    test('forAgent fa nascere agenti diversi', () {
      final refs = [
        for (var i = 0; i < 24; i++) sub('agente-$i'),
        const AgentRef(kind: AgentRefKind.generalist, projectPath: path),
        sub('tester', '/home/me/sviluppo/altro'),
      ];
      final bodies = {for (final r in refs) BodySpec.forAgent(r)};
      expect(bodies.length, greaterThanOrEqualTo(20));
      for (final b in bodies) {
        expect(b.isValid, isTrue);
        expect(b.primary, isNot(b.secondary));
      }
      expect(
        BodySpec.forAgent(sub('tester')),
        isNot(BodySpec.forAgent(sub('tester', '/home/me/sviluppo/altro'))),
      );
      final archetypes = {for (final b in bodies) b.archetype};
      expect(archetypes, hasLength(BodyArchetype.values.length));
    });
  });
}

/// Il corpo di `project:tester` in /home/me/sviluppo/rete7: se cambia,
/// cambia l'aspetto di tutti gli agenti già posati con il valore di
/// partenza; va cambiato apposta, mai per caso.
const _golden = BodySpec(
  archetype: BodyArchetype.humanoid,
  head: BodyHead.cube,
  primary: HudToken.violet,
  secondary: HudToken.accent,
  accent: HudToken.violetSoft,
  accessories: {BodyAccessory.headphones, BodyAccessory.scarf},
  stature: 1.0,
);
