import 'dart:io';

import 'package:brainiac_plus/features/ai_assistant/models/run_tone.dart';
import 'package:brainiac_plus/features/ai_assistant/vault/vault_bases.dart';
import 'package:brainiac_plus/features/ai_assistant/vault/vault_fingerprint.dart';
import 'package:brainiac_plus/features/ai_assistant/vault/vault_run_note.dart';
import 'package:brainiac_plus/features/ai_assistant/vault/vault_yaml_reader.dart';
import 'package:flutter_test/flutter_test.dart';

// F6 spec §5, D13 and D17, §16 commit 12: the three Bases files, written
// byte for byte as Obsidian 1.14.4 serialises them, so opening and closing
// a view never rewrites them. The golden files were written by Obsidian
// itself in a scratch instance (§17.2): it read each file and wrote it back
// when its view closed.

const goldenDir = 'test/fixtures/vault/golden';

/// The keys Obsidian 1.14.4 reads in a `.base` (§1.4), by where they are.
const fileKeys = {'filters', 'formulas', 'properties', 'summaries', 'views'};
const viewKeys = {
  'type',
  'name',
  'filters',
  'groupBy',
  'groupOrder',
  'summaries',
  'order',
  'sort',
  'limit',
};
const filterKeys = {'and', 'or', 'not'};
const orderingKeys = {'property', 'direction'};

Map<String, Object?> treeOf(VaultBase base) => readYamlSubset(base.text);

List<Map<String, Object?>> viewsOf(VaultBase base) => [
  for (final v in treeOf(base)['views']! as List) (v as Map).cast(),
];

/// The property a column of a view stands for, as Obsidian reads it: a
/// bare name is a note's property.
String propertyId(String column) =>
    column.startsWith('note.') ||
        column.startsWith('formula.') ||
        column.startsWith('file.')
    ? column
    : 'note.$column';

/// What `stato` gives for a run whose `tono` is [tono]: the formula is a
/// chain of `if(tono == "…", "…", …)` ending in a string.
String evalStato(String formula, String tono) {
  final branch = RegExp(
    r'^if\(tono == "([^"]*)", "([^"]*)", (.*)\)$',
  ).firstMatch(formula);
  if (branch == null) {
    final literal = RegExp(r'^"([^"]*)"$').firstMatch(formula);
    expect(literal, isNotNull, reason: 'not a chain of if: $formula');
    return literal![1]!;
  }
  return branch[1] == tono ? branch[2]! : evalStato(branch[3]!, tono);
}

void main() {
  group('byte for byte as Obsidian writes them (D17)', () {
    for (final base in vaultBases) {
      test(base.path, () {
        final golden = File('$goldenDir/${base.path}').readAsStringSync();
        expect(base.text, golden);
      });
    }

    test('three files with names of their own at the root (§1.4)', () {
      expect(vaultBases.map((b) => b.path), [
        'Esecuzioni.base',
        'Codice toccato.base',
        'Riepiloghi.base',
      ]);
      expect(vaultBases.map((b) => b.source), [
        'base:Esecuzioni',
        'base:Codice toccato',
        'base:Riepiloghi',
      ]);
    });

    test('read back by the content fingerprint, not only by the bytes', () {
      for (final base in vaultBases) {
        expect(
          fingerprintText(base.path, base.text).bytesOnly,
          isFalse,
          reason: base.path,
        );
      }
    });
  });

  group('«Per stato» (D13)', () {
    final runs = vaultBases.firstWhere((b) => b.name == runsBaseName);
    final formulas = (treeOf(runs)['formulas']! as Map).cast<String, Object?>();
    final stato = formulas['stato']! as String;
    final kanban = viewsOf(runs).singleWhere((v) => v['name'] == 'Per stato');
    final groupOrder = (kanban['groupOrder']! as List).cast<String>();

    test('every RunTone has a column in groupOrder and in the stato '
        'formula', () {
      final columns = {
        for (final tone in RunTone.values)
          tone: evalStato(stato, runToneWords[tone]!),
      };
      for (final MapEntry(key: tone, value: column) in columns.entries) {
        expect(groupOrder, contains(column), reason: '$tone');
      }
      // One column each, and no column without its tone.
      expect(columns.values.toSet(), hasLength(RunTone.values.length));
      expect(groupOrder.toSet(), columns.values.toSet());
      expect(groupOrder, [for (final (_, column) in runToneColumns) column]);
    });

    test('a kanban grouped by the formula: read only, five fixed '
        'columns', () {
      expect(kanban['type'], 'kanban');
      expect(kanban['groupBy'], {
        'property': 'formula.stato',
        'direction': 'ASC',
      });
      expect(groupOrder, [
        'passata',
        'da guardare',
        'fallita',
        'fermata da fuori',
        'prima dei verdetti',
      ]);
    });

    test('«Da guardare»: failed, to look at, and the external ones that '
        'wrote files', () {
      final view = viewsOf(runs).singleWhere((v) => v['name'] == 'Da guardare');
      expect(view['filters'], {
        'or': [
          'tono == "fallita"',
          'tono == "attenzione"',
          'tono == "esterno" && file_scritti > 0',
        ],
      });
    });
  });

  test('every column of every view has a displayName', () {
    for (final base in vaultBases) {
      final tree = treeOf(base);
      final properties = (tree['properties']! as Map).cast<String, Object?>();
      for (final view in viewsOf(base)) {
        final columns = [
          ...(view['order']! as List).cast<String>(),
          if (view['groupBy'] case {'property': final String grouped}) grouped,
        ];
        for (final column in columns) {
          final shown = properties[propertyId(column)];
          expect(
            shown,
            isA<Map>().having(
              (m) => m['displayName'],
              'displayName',
              isA<String>().having((s) => s.trim(), 'trimmed', isNotEmpty),
            ),
            reason: '${base.path} · ${view['name']} · $column',
          );
        }
      }
    }
  });

  test('embedded views have at most 4 columns', () {
    expect(embeddedBaseViews, isNotEmpty);
    for (final (name, viewName) in embeddedBaseViews) {
      final base = vaultBases.singleWhere((b) => b.name == name);
      final view = viewsOf(base).singleWhere((v) => v['name'] == viewName);
      expect(
        (view['order']! as List).length,
        lessThanOrEqualTo(4),
        reason: '$name#$viewName',
      );
    }
  });

  test('no keys outside those Obsidian reads (§1.4)', () {
    void filters(Object? f, String where) {
      expect(f, isA<Map>(), reason: where);
      final map = f! as Map;
      expect(filterKeys.containsAll(map.keys), isTrue, reason: where);
      for (final list in map.values) {
        for (final item in list as List) {
          if (item is Map) filters(item, where);
        }
      }
    }

    for (final base in vaultBases) {
      final tree = treeOf(base);
      expect(fileKeys.containsAll(tree.keys), isTrue, reason: base.path);
      if (tree['filters'] case final f?) filters(f, base.path);
      for (final value in (tree['properties']! as Map).values) {
        expect((value as Map).keys, ['displayName'], reason: base.path);
      }
      for (final view in viewsOf(base)) {
        final where = '${base.path} · ${view['name']}';
        expect(viewKeys.containsAll(view.keys), isTrue, reason: where);
        expect(view['type'], anyOf('table', 'kanban'), reason: where);
        if (view['filters'] case final f?) filters(f, where);
        if (view['groupBy'] case final Map g) {
          expect(orderingKeys.containsAll(g.keys), isTrue, reason: where);
        }
        for (final s in (view['sort'] as List?) ?? const []) {
          expect(orderingKeys.containsAll((s as Map).keys), isTrue);
        }
      }
      // No property is a namespace of Bases (§4, UX-6).
      for (final key in (tree['properties']! as Map).keys) {
        expect(key, isNot(anyOf('note.file', 'note.note', 'note.this')));
      }
    }
  });

  test('the views are named once per file', () {
    for (final base in vaultBases) {
      final names = [for (final v in viewsOf(base)) v['name']];
      expect(names.toSet(), hasLength(names.length), reason: base.path);
    }
  });
}
