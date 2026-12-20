import 'dart:convert';

import 'package:brainiac_plus/core/graph/graph_view_settings.dart';
import 'package:flutter_test/flutter_test.dart';

const _memory = GraphSettingsScope.memory();
final _code = GraphSettingsScope.code('/home/u/sviluppo/bp');

/// [json] through a real JSON round trip, then read for [scope].
GraphViewSettings _read(Object? json, [GraphSettingsScope scope = _memory]) =>
    GraphViewSettings.fromJson(jsonDecode(jsonEncode(json)), scope);

/// The defaults as JSON, with [section] replaced by [value].
Map<String, Object?> _with(String section, Object? value) => {
  ...const GraphViewSettings().toJson(),
  section: value,
};

void main() {
  const custom = GraphViewSettings(
    panelOpen: true,
    filters: GraphFilters(
      query: 'type:compito -outcome:*',
      orphans: false,
      tests: true,
      docs: true,
      libraries: true,
      platforms: true,
    ),
    groups: [
      GraphGroup(
        query: 'outcome:failed OR outcome:interrupted',
        argb: 0xFFEF4444,
        name: 'fallite',
      ),
      GraphGroup(query: 'outcome:completed', argb: 0xFF4ADE80, enabled: false),
    ],
    display: GraphDisplay(
      arrows: false,
      textFade: -1.5,
      nodeSize: 1.75,
      linkThickness: 2.5,
    ),
    forces: GraphForces(
      center: 0.2,
      repel: 80,
      linkStrength: 0.4,
      linkDistance: 120,
    ),
    local: GraphLocalSettings(
      depth: 3,
      incoming: false,
      outgoing: true,
      neighbourLinks: false,
    ),
    codeMapDepth: 2,
  );

  group('JSON', () {
    test('round trip, every field', () {
      expect(_read(custom.toJson(), _code), custom);
    });

    test('the file looks like the spec', () {
      final json = custom.toJson();
      expect(json['v'], 1);
      expect(json['panelOpen'], true);
      expect(json['filters'], {
        'query': 'type:compito -outcome:*',
        'orphans': false,
        'tests': true,
        'docs': true,
        'libraries': true,
        'platforms': true,
      });
      expect((json['groups'] as List).first, {
        'query': 'outcome:failed OR outcome:interrupted',
        'color': '#EF4444',
        'enabled': true,
        'name': 'fallite',
      });
      expect(json['display'], {
        'arrows': false,
        'textFade': -1.5,
        'nodeSize': 1.75,
        'linkThickness': 2.5,
        // «Esecuzioni sui file» (F4 spec §5.1): on unless switched off.
        'runs': true,
      });
      expect(json['forces'], {
        'center': 0.2,
        'repel': 80.0,
        'linkStrength': 0.4,
        'linkDistance': 120.0,
      });
      expect(json['local'], {
        'depth': 3,
        'incoming': false,
        'outgoing': true,
        'neighbourLinks': false,
      });
      expect(json['codeMap'], {'depth': 2});
    });

    test('automatic link strength is null, and survives the trip', () {
      const auto = GraphViewSettings(forces: GraphForces(linkStrength: null));
      expect(auto.toJson()['forces'], containsPair('linkStrength', null));
      expect(_read(auto.toJson()).forces.linkStrength, isNull);
    });

    test('the defaults are the spec\'s', () {
      const d = GraphViewSettings();
      expect(d.panelOpen, isFalse);
      expect(d.filters, const GraphFilters());
      expect(d.filters.query, '');
      expect(d.filters.orphans, isTrue);
      expect(
        d.filters.tests ||
            d.filters.docs ||
            d.filters.libraries ||
            d.filters.platforms,
        isFalse,
      );
      expect(d.display.arrows, isTrue);
      expect(d.display.textFade, 0);
      expect(d.display.nodeSize, 1);
      expect(d.display.linkThickness, 1);
      expect(d.forces.center, 0.05);
      expect(d.forces.repel, 30);
      expect(d.forces.linkStrength, isNull);
      expect(d.forces.linkDistance, 30);
      expect(d.local.depth, 1);
      expect(d.codeMapDepth, 1);
    });

    test('groups not chosen yet stay null: the scope decides', () {
      // Memoria: nessun gruppo. Codice: «Per area», calcolato dalla
      // schermata e non scritto finché l'utente non cambia qualcosa.
      expect(GraphViewSettings.defaultsFor(_memory).groups, isNull);
      expect(GraphViewSettings.defaultsFor(_code).groups, isNull);
      expect(const GraphViewSettings().toJson().containsKey('groups'), isFalse);
      expect(_read(_with('groups', null)).groups, isNull);
      expect(_read(_with('groups', [])).groups, isEmpty);
    });
  });

  group('tolerant reading', () {
    test('every number is clamped into its range', () {
      final high = _read({
        'v': 1,
        'display': {'textFade': 9, 'nodeSize': 9, 'linkThickness': 9},
        'forces': {
          'center': 9,
          'repel': 900,
          'linkStrength': 9,
          'linkDistance': 900,
        },
        'local': {'depth': 9},
        'codeMap': {'depth': 9},
      }, _code);
      expect(high.display.textFade, 2);
      expect(high.display.nodeSize, 2);
      expect(high.display.linkThickness, 3);
      expect(high.forces.center, 0.3);
      expect(high.forces.repel, 150);
      expect(high.forces.linkStrength, 1);
      expect(high.forces.linkDistance, 200);
      expect(high.local.depth, 3);
      expect(high.codeMapDepth, 2);

      final low = _read({
        'v': 1,
        'display': {'textFade': -9, 'nodeSize': 0, 'linkThickness': 0},
        'forces': {
          'center': -1,
          'repel': 0,
          'linkStrength': 0,
          'linkDistance': 0,
        },
        'local': {'depth': 0},
        'codeMap': {'depth': -4},
      }, _code);
      expect(low.display.textFade, -2);
      expect(low.display.nodeSize, 0.5);
      expect(low.display.linkThickness, 0.5);
      expect(low.forces.center, 0);
      expect(low.forces.repel, 5);
      expect(low.forces.linkStrength, 0.05);
      expect(low.forces.linkDistance, 10);
      expect(low.local.depth, 1);
      expect(low.codeMapDepth, 1);
    });

    test('the ranges are the panel\'s (spec §2.5)', () {
      expect(GraphDisplay.textFadeRange, (min: -2.0, max: 2.0));
      expect(GraphDisplay.nodeSizeRange, (min: 0.5, max: 2.0));
      expect(GraphDisplay.linkThicknessRange, (min: 0.5, max: 3.0));
      expect(GraphForces.centerRange, (min: 0.0, max: 0.3));
      expect(GraphForces.repelRange, (min: 5.0, max: 150.0));
      expect(GraphForces.linkStrengthRange, (min: 0.05, max: 1.0));
      expect(GraphForces.linkDistanceRange, (min: 10.0, max: 200.0));
      expect(GraphLocalSettings.depthRange, (min: 1, max: 3));
      expect(GraphViewSettings.codeMapDepthRange, (min: 1, max: 2));
    });

    test('depths come back whole', () {
      final s = _read({
        'v': 1,
        'local': {'depth': 2.4},
        'codeMap': {'depth': 1.6},
      }, _code);
      expect(s.local.depth, 2);
      expect(s.codeMapDepth, 2);
    });

    test('a broken section falls back to its defaults, alone', () {
      final base = custom.toJson();
      for (final section in [
        'filters',
        'display',
        'forces',
        'local',
        'codeMap',
        'groups',
      ]) {
        for (final broken in <Object?>[
          'rotto',
          42,
          const [1, 2],
          null,
        ]) {
          final s = _read({...base, section: broken}, _code);
          final expected = switch (section) {
            'filters' => custom.copyWith(filters: const GraphFilters()),
            'display' => custom.copyWith(display: const GraphDisplay()),
            'forces' => custom.copyWith(forces: const GraphForces()),
            'local' => custom.copyWith(local: const GraphLocalSettings()),
            // Una lista resta una lista: le voci illeggibili cadono.
            'groups' => custom.copyWith(
              groups: () => broken is List ? const [] : null,
            ),
            _ => custom.copyWith(codeMapDepth: 1),
          };
          expect(s, expected, reason: '$section: $broken');
        }
      }
      final missing = Map.of(base)..remove('display');
      expect(
        _read(missing, _code),
        custom.copyWith(display: const GraphDisplay()),
      );
    });

    test('a field of the wrong type falls back to its default', () {
      final s = _read({
        'v': 1,
        'panelOpen': 'yes',
        'display': {'arrows': 'no', 'nodeSize': '2', 'textFade': 1},
        'forces': {'linkStrength': 'auto', 'repel': 60},
      });
      expect(s.panelOpen, isFalse);
      expect(s.display.arrows, isTrue);
      expect(s.display.nodeSize, 1);
      expect(s.display.textFade, 1);
      expect(s.forces.linkStrength, isNull);
      expect(s.forces.repel, 60);
    });

    test('a version other than 1 starts from the defaults', () {
      for (final v in <Object?>[2, 0, '1', null]) {
        final json = {...custom.toJson(), 'v': v};
        expect(_read(json, _code), const GraphViewSettings(), reason: '$v');
      }
      final noVersion = Map.of(custom.toJson())..remove('v');
      expect(_read(noVersion, _code), const GraphViewSettings());
      expect(_read('rotto'), const GraphViewSettings());
      expect(_read(null), const GraphViewSettings());
    });

    test('a group with an unreadable colour is dropped', () {
      final s = _read(
        _with('groups', [
          {'query': 'a', 'color': '#ef4444'},
          {'query': 'b', 'color': 'red'},
          {'query': 'c', 'color': '#12345'},
          {'query': 'd', 'color': '#GGGGGG'},
          {'query': 'e', 'color': 0xFFEF4444},
          {'query': 'f'},
          {'color': '#F59E0B'},
          'rotto',
          {'query': 'g', 'color': '#F59E0B', 'enabled': 'no'},
        ]),
      );
      expect([for (final g in s.groups!) g.query], ['a', 'g']);
      expect(s.groups!.first.argb, 0xFFEF4444);
      expect(s.groups!.last.enabled, isTrue);
    });

    test('more than 12 groups are cut to 12', () {
      final s = _read(
        _with('groups', [
          for (var i = 0; i < 20; i++) {'query': 'q$i', 'color': '#6366F1'},
        ]),
      );
      expect(s.groups, hasLength(GraphGroup.maxCount));
      expect(GraphGroup.maxCount, 12);
      expect(s.groups!.last.query, 'q11');
    });

    test('an invalid filter query reads as empty', () {
      for (final bad in ['path:', '"aperta', 'OR a', 'a OR']) {
        final s = _read(_with('filters', {'query': bad, 'orphans': false}));
        expect(s.filters.query, '', reason: bad);
        expect(s.filters.orphans, isFalse);
      }
      // «outcome:» è un errore nella memoria e testo nel codice.
      expect(_read(_with('filters', {'query': 'outcome:'})).filters.query, '');
      expect(
        _read(_with('filters', {'query': 'outcome:'}), _code).filters.query,
        'outcome:',
      );
    });

    test('the memory ignores tests, docs, libraries and codeMap', () {
      final s = _read(custom.toJson());
      expect(s.filters.tests, isFalse);
      expect(s.filters.docs, isFalse);
      expect(s.filters.libraries, isFalse);
      expect(s.filters.platforms, isFalse);
      expect(s.codeMapDepth, 1);
      expect(s.filters.query, custom.filters.query);
      expect(s.filters.orphans, isFalse);
      expect(s.display, custom.display);
    });
  });

  group('values', () {
    test('equal settings are ==, with equal hash codes', () {
      final a = _read(custom.toJson(), _code);
      final b = _read(custom.toJson(), _code);
      expect(identical(a, b), isFalse);
      expect(a, b);
      expect(a.hashCode, b.hashCode);
      expect(a == custom.copyWith(panelOpen: false), isFalse);
    });

    test('copyWith changes one thing', () {
      final s = custom.copyWith(filters: custom.filters.copyWith(query: 'x'));
      expect(s.filters.query, 'x');
      expect(s.filters.orphans, custom.filters.orphans);
      expect(s.groups, custom.groups);
      expect(
        custom.forces.copyWith(linkStrength: () => null).linkStrength,
        isNull,
      );
      expect(custom.forces.copyWith(repel: 40).linkStrength, 0.4);
      expect(custom.copyWith(groups: () => null).groups, isNull);
      expect(custom.display.copyWith(arrows: true).nodeSize, 1.75);
      expect(custom.local.copyWith(depth: 2).incoming, isFalse);
      expect(custom.groups!.first.copyWith(enabled: false).name, 'fallite');
    });

    test('a group colour is #RRGGBB, without alpha', () {
      expect(GraphGroup.parseColor('#a78bfa'), 0xFFA78BFA);
      expect(GraphGroup.parseColor('A78BFA'), isNull);
      expect(GraphGroup.formatColor(0xFFA78BFA), '#A78BFA');
      expect(GraphGroup.formatColor(0x80A78BFA), '#A78BFA');
    });
  });

  group('scope', () {
    test('memory and code scopes, code by project path', () {
      expect(const GraphSettingsScope.memory().isMemory, isTrue);
      expect(_code.isMemory, isFalse);
      expect(_code.projectPath, '/home/u/sviluppo/bp');
      expect(GraphSettingsScope.code('/home/u/sviluppo/bp/'), _code);
      expect(
        GraphSettingsScope.code('/home/u/sviluppo/bp/').hashCode,
        _code.hashCode,
      );
      expect(
        GraphSettingsScope.code('/home/u/sviluppo/lumenbistro') == _code,
        isFalse,
      );
      expect(const GraphSettingsScope.memory() == _code, isFalse);
    });
  });
}
