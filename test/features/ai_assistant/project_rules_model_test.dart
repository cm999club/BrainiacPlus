import 'package:brainiac_plus/core/services/project_kind.dart';
import 'package:brainiac_plus/features/ai_assistant/models/rule_packs.dart';
import 'package:brainiac_plus/features/ai_assistant/services/project_rules_model.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('RulesDoc', () {
    test('an untouched file comes back byte for byte', () {
      const files = [
        '',
        '- one',
        '# Palestra\n\nTesto libero.\n\n- a\n  continua\n- b\n\n## Codice\n* c <!-- obbligatoria -->\n',
        '```\n- not a rule\n## not a group\n```\n- rule\n',
        'CLAUDE.md style\n\n1. numbered\n- [ ] task\n',
      ];
      for (final f in files) {
        expect(RulesDoc.parse(f).serialize(), f, reason: f);
      }
    });

    test('reads strength, scopes and off from the comment', () {
      final doc = RulesDoc.parse(
        '- a <!-- obbligatoria · chat, agente -->\n'
        '- b <!-- spenta -->\n'
        '- c\n'
        '- d <!-- parola sconosciuta -->\n',
      );
      final r = doc.rules;
      expect(r[0].text, 'a');
      expect(r[0].isMust, isTrue);
      expect(r[0].scopes, {RuleScope.chat, RuleScope.agent});
      expect(r[1].enabled, isFalse);
      expect(r[2], const RuleItem('c'));
      expect(r[3], const RuleItem('d'));
      expect(doc.enabledCount, 3);
    });

    test('code blocks are not rules', () {
      final doc = RulesDoc.parse('```\n- x\n```\n- y\n');
      expect(doc.rules.map((r) => r.text), ['y']);
    });

    test(
      'groups follow the headings; rules before the first one have none',
      () {
        final doc = RulesDoc.parse('- a\n## Codice\n- b\n- c\n## Vuoto\n');
        final g = doc.groups;
        expect(g.map((e) => e.title), [null, 'Codice', 'Vuoto']);
        expect(g[1].rules, [1, 2]);
        expect(g[2].rules, isEmpty);
      },
    );

    test('update writes the line anew and keeps its indented lines', () {
      final doc = RulesDoc.parse('- a\n  detail\n- b\n');
      doc.update(
        0,
        const RuleItem(
          'a2',
          strength: RuleStrength.must,
          scopes: {RuleScope.agent},
          enabled: false,
        ),
      );
      expect(
        doc.serialize(),
        '- a2 <!-- spenta · obbligatoria · agente -->\n  detail\n- b\n',
      );
      // Read back, it is the same rule.
      expect(RulesDoc.parse(doc.serialize()).rules.first.text, 'a2');
      expect(RulesDoc.parse(doc.serialize()).rules.first.enabled, isFalse);
    });

    test('remove takes the indented lines with it', () {
      final doc = RulesDoc.parse('- a\n  detail\n- b\n');
      doc.remove(0);
      expect(doc.serialize(), '- b\n');
    });

    test('add goes to the end of its group, or makes the group', () {
      final doc = RulesDoc.parse('# T\n\n## Codice\n- a\n\n## Test\n- t\n');
      doc.add(const RuleItem('b'), group: 'codice');
      doc.add(const RuleItem('s'), group: 'Sicurezza');
      expect(
        doc.serialize(),
        '# T\n\n## Codice\n- a\n- b\n\n## Test\n- t\n\n## Sicurezza\n- s\n',
      );
    });

    test('add to an empty file, and with no group', () {
      final doc = RulesDoc.parse('');
      doc.add(const RuleItem('x'));
      expect(doc.serialize(), '- x\n');
      final d2 = RulesDoc.parse('Intro\n\n## G\n- g\n');
      d2.add(const RuleItem('free'));
      expect(d2.serialize(), 'Intro\n- free\n\n## G\n- g\n');
    });

    test('addAll skips rules already there, case and full stop aside', () {
      final doc = RulesDoc.parse(
        '## Sicurezza\n- mai toccare .env e chiavi senza chiedere\n',
      );
      final pack = rulePackById('security')!;
      final n = doc.addAll([
        for (final r in pack.rules) (group: r.group, item: r.item),
      ]);
      expect(n, pack.rules.length - 1);
      expect(pack.presentIn(doc), pack.rules.length);
    });
  });

  group('compileRulesForAgent', () {
    test('a file with no comments goes through unchanged', () {
      const f = '# T\n- a\n- b\n\n## G\n- c\n';
      expect(compileRulesForAgent(f), f);
    });

    test('drops the rules that are off and says the rest in words', () {
      expect(
        compileRulesForAgent(
          '- a <!-- obbligatoria · agente, sfondo -->\n- b <!-- spenta -->\n- c\n',
        ),
        '- a (obbligatoria; solo in: agente, sfondo)\n- c\n',
      );
    });
  });

  group('kRulePacks', () {
    test('25 packs, unique ids, no rule twice in a pack', () {
      expect(kRulePacks, hasLength(25));
      expect(kRulePacks.map((p) => p.id).toSet(), hasLength(25));
      for (final p in kRulePacks) {
        final texts = p.rules.map((r) => normalizeRuleText(r.text)).toSet();
        expect(texts, hasLength(p.rules.length), reason: p.id);
        expect(p.rules, isNotEmpty, reason: p.id);
      }
    });

    test('a Flutter project gets Flutter, tests and security recommended', () {
      final rec = kRulePacks
          .where((p) => p.recommendedFor(ProjectKind.flutter))
          .map((p) => p.id);
      expect(rec, containsAll(['flutter', 'tests-first', 'security']));
      expect(rec, isNot(contains('python')));
    });
  });
}
