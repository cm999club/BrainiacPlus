import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/features/ai_assistant/research/context_field.dart';
import 'package:brainiac_plus/features/ai_assistant/research/context_field_store.dart';
import 'package:brainiac_plus/features/ai_assistant/research/context_proposal.dart';
import 'package:brainiac_plus/features/ai_assistant/research/project_sources_service.dart';
import 'package:brainiac_plus/features/ai_assistant/services/project_description_service.dart';
import 'package:brainiac_plus/features/ai_assistant/services/project_identity_service.dart';
import 'package:brainiac_plus/features/ai_assistant/services/project_plan_service.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../fixtures/logo/logo_fixtures.dart';

ContextProposal proposal(
  String id,
  ContextField field, {
  String? skill,
  String base = '',
  String content = 'nuovo',
  List<String> sourceIds = const [],
}) => ContextProposal(
  id: id,
  field: field,
  skill: skill,
  origin: ProposalOrigin.research,
  createdAt: DateTime.utc(2026, 10, 13),
  baseContent: base,
  content: content,
  rationale: 'perché',
  sourceIds: sourceIds,
);

void main() {
  // A logo import decodes the PNG on the engine.
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory proj;
  const store = ContextFieldStore();
  const proposals = ProjectProposalsService();
  setUp(() => proj = Directory.systemTemp.createTempSync('fieldstore'));
  tearDown(() => proj.deleteSync(recursive: true));

  File brainiac(String name) => File('${proj.path}/.brainiac/$name');

  group('rules', () {
    test('write goes to the canonical file, read comes back', () {
      expect(store.write(proj.path, ContextField.rules, '- a'), isTrue);
      expect(brainiac('rules.md').readAsStringSync(), '- a');
      expect(store.read(proj.path, ContextField.rules), '- a');
    });

    test('read adopts a CLAUDE.md, write never clobbers it', () {
      File('${proj.path}/CLAUDE.md').writeAsStringSync('# regole del repo');
      expect(store.read(proj.path, ContextField.rules), '# regole del repo');
      store.write(proj.path, ContextField.rules, 'nuove');
      expect(
        File('${proj.path}/CLAUDE.md').readAsStringSync(),
        '# regole del repo',
      );
      expect(brainiac('rules.md').readAsStringSync(), 'nuove');
    });

    test('nothing there reads as empty', () {
      expect(store.read(proj.path, ContextField.rules), '');
    });
  });

  group('description', () {
    test('goes through description.md', () {
      expect(
        store.write(proj.path, ContextField.description, 'Un gestionale'),
        isTrue,
      );
      expect(brainiac('description.md').readAsStringSync(), 'Un gestionale');
      expect(store.read(proj.path, ContextField.description), 'Un gestionale');
    });

    test('read falls back to the manifest like the panel does', () {
      File(
        '${proj.path}/pubspec.yaml',
      ).writeAsStringSync('name: app\ndescription: Dal manifest\n');
      expect(store.read(proj.path, ContextField.description), 'Dal manifest');
    });
  });

  group('plan', () {
    test('write parses the checklist, read gives it back as markdown', () {
      expect(
        store.write(proj.path, ContextField.plan, '- [ ] uno\n- [x] due'),
        isTrue,
      );
      final plan = const ProjectPlanService().load(proj.path)!;
      expect(plan.steps, hasLength(2));
      expect(plan.steps[1].done, isTrue);
      expect(store.read(proj.path, ContextField.plan), plan.toMarkdown());
    });

    test('text with no steps is refused and nothing is written', () {
      expect(
        store.write(proj.path, ContextField.plan, 'solo prosa, niente passi'),
        isFalse,
      );
      expect(brainiac('plan.md').existsSync(), isFalse);
    });

    test('no plan reads as empty', () {
      expect(store.read(proj.path, ContextField.plan), '');
    });

    group('a proposal drafted before a step was ticked', () {
      /// The plan as it was when the proposal was drafted (A open), the
      /// proposal that adds C, and A ticked on disk afterwards.
      ContextProposal draftThenTick({
        String content = '- [ ] A\n- [ ] B\n- [ ] C',
      }) {
        store.write(proj.path, ContextField.plan, '- [ ] A\n- [ ] B');
        final p = proposal(
          'prop-1',
          ContextField.plan,
          base: store.read(proj.path, ContextField.plan),
          content: content,
        );
        proposals.save(proj.path, p);
        store.write(proj.path, ContextField.plan, '- [x] A\n- [ ] B');
        return p;
      }

      Map<String, bool> steps() => {
        for (final s in const ProjectPlanService().load(proj.path)!.steps)
          s.text: s.done,
      };

      test('accept does not untick it', () {
        final p = draftThenTick();

        expect(store.accept(proj.path, p), isTrue);

        expect(steps(), {'A': true, 'B': false, 'C': false});
        expect(proposals.list(proj.path), isEmpty);
      });

      test('nor does an edited text', () {
        final p = draftThenTick();

        expect(
          store.accept(proj.path, p, editedContent: '- [ ] A\n- [ ] D'),
          isTrue,
        );

        // A stays done; B, which the edit dropped, was open and goes.
        expect(steps(), {'A': true, 'D': false});
      });

      test('textToWrite shows it with the current plan', () {
        final p = draftThenTick();
        final now = store.read(proj.path, ContextField.plan);

        expect(
          store.textToWrite(ContextField.plan, p.content, current: now),
          '# Piano\n\n- [x] A\n- [ ] B\n- [ ] C\n',
        );
        // Without the current plan it is only normalised, as before.
        expect(
          store.textToWrite(ContextField.plan, p.content),
          '# Piano\n\n- [ ] A\n- [ ] B\n- [ ] C\n',
        );
      });

      test('a done step the proposal dropped is put back', () {
        final p = draftThenTick(content: '- [ ] B\n- [ ] C');

        expect(store.accept(proj.path, p), isTrue);

        expect(steps(), {'A': true, 'B': false, 'C': false});
      });

      test('other fields are written as the proposal says', () {
        store.write(proj.path, ContextField.rules, '- [x] x');
        final p = proposal('prop-2', ContextField.rules, content: '- [ ] x');
        proposals.save(proj.path, p);

        expect(store.accept(proj.path, p), isTrue);

        expect(brainiac('rules.md').readAsStringSync(), '- [ ] x');
      });
    });

    test('a plan that cannot be written says no instead of throwing', () {
      // A file where the .brainiac folder should be.
      File('${proj.path}/.brainiac').writeAsStringSync('in the way');
      expect(store.write(proj.path, ContextField.plan, '- [ ] uno'), isFalse);
    });
  });

  group('description cap', () {
    final long = 'x' * (ProjectDescriptionService.maxChars + 100);

    test('write cuts a description at the limit the editor and the prompt '
        'share', () {
      expect(store.write(proj.path, ContextField.description, long), isTrue);
      expect(
        brainiac('description.md').readAsStringSync(),
        'x' * ProjectDescriptionService.maxChars,
      );
    });

    test('accept writes the capped text, edited or not', () {
      final p = proposal('prop-1', ContextField.description, content: long);
      proposals.save(proj.path, p);
      expect(store.accept(proj.path, p), isTrue);
      expect(
        brainiac('description.md').readAsStringSync(),
        hasLength(ProjectDescriptionService.maxChars),
      );

      expect(store.accept(proj.path, p, editedContent: '$long!'), isTrue);
      expect(
        brainiac('description.md').readAsStringSync(),
        hasLength(ProjectDescriptionService.maxChars),
      );
    });

    test('the cut never splits a surrogate pair', () {
      final emoji = '\u{1F600}' * ProjectDescriptionService.maxChars;
      store.write(proj.path, ContextField.description, emoji);
      final written = brainiac('description.md').readAsStringSync();
      expect(
        written.length,
        lessThanOrEqualTo(ProjectDescriptionService.maxChars),
      );
      expect(written.runes.every((r) => r == 0x1F600), isTrue);
    });
  });

  group('identity', () {
    const service = ProjectIdentityService();

    ProjectIdentity sample({String name = 'Palestra Pro'}) =>
        ProjectIdentity.defaults(
          name: name,
          primary: BrandColor('#6366F1'),
        ).copyWith(tagline: 'Iscritti, abbonamenti');

    /// What the Kit keeps in identity.json about files on disk.
    ProjectIdentity kitState(ProjectIdentity id) => id.copyWith(
      logo: const IdentityLogo(
        png: 'identity/logo.png',
        width: 512,
        height: 512,
        pngDigest: 'c01d77e4',
      ),
      applied: const {'flutter.theme': '9f3a1c20'},
    );

    String pretty(ProjectIdentity id) =>
        const JsonEncoder.withIndent('  ').convert(id.toJson());

    /// The identity as an agent would send it back: compact, on one line.
    String compact(ProjectIdentity id) => jsonEncode(id.toJson());

    test('has its wire name and Italian label', () {
      expect(ContextField.identity.wire, 'identity');
      expect(ContextField.identity.label, 'Identità');
      expect(contextFieldFromWire('identity'), ContextField.identity);
    });

    group('read', () {
      test('is empty without a file, and for one that is not an identity', () {
        expect(store.read(proj.path, ContextField.identity), '');
        brainiac('identity.json')
          ..createSync(recursive: true)
          ..writeAsStringSync('{ not json');
        expect(store.read(proj.path, ContextField.identity), '');
        brainiac('identity.json').writeAsStringSync('{"schema": 2}');
        expect(store.read(proj.path, ContextField.identity), '');
      });

      test('is the saved identity as indented JSON, one field per line', () {
        expect(service.save(proj.path, sample()), isTrue);
        final text = store.read(proj.path, ContextField.identity);
        expect(
          text,
          pretty(service.load(proj.path)!),
          reason: 'the form the file is saved in, so a diff has no noise',
        );
        expect(text.split('\n').length, greaterThan(20));
        expect(text, contains('"primary": "#6366F1"'));
        expect(text, isNot(endsWith('\n')));
      });
    });

    group('textToWrite', () {
      test('re-serialises what parses, whatever its layout', () {
        final text = store.textToWrite(
          ContextField.identity,
          compact(sample()),
        );
        expect(text, pretty(sample()));
      });

      test('shows what does not parse as it came: write refuses it', () {
        expect(store.textToWrite(ContextField.identity, 'x'), 'x');
        expect(store.textToWrite(ContextField.identity, '{}'), '{}');
      });

      test('keeps the stamp of the file as it stands, so the review has no '
          'phantom updatedAt line', () {
        service.save(proj.path, sample());
        final now = store.read(proj.path, ContextField.identity);
        final stamp = service.load(proj.path)!.updatedAt!;
        final proposed = jsonEncode({
          ...sample(name: 'Altro').toJson(),
          'updatedAt': '2020-01-01T00:00:00Z',
        });
        final text = store.textToWrite(
          ContextField.identity,
          proposed,
          current: now,
        );
        expect(ProjectIdentity.tryFromJson(jsonDecode(text))!.updatedAt, stamp);
        expect(text, contains('"name": "Altro"'));
      });
    });

    group('identityToWrite', () {
      test('is null for anything that is not the complete identity', () {
        for (final bad in [
          '',
          'x',
          '{ not json',
          '[]',
          '{}',
          '{"schema": 2}',
          '{"name": "Solo il nome"}',
          jsonEncode({
            ...sample().toJson(),
            'colors': {
              ...(sample().toJson()['colors'] as Map),
              'primary': '#GGGGGG',
            },
          }),
        ]) {
          expect(store.identityToWrite(bad), isNull, reason: bad);
        }
      });

      test('is the indented JSON of what parses', () {
        expect(store.identityToWrite(compact(sample())), pretty(sample()));
        expect(
          store.identityToWrite('\n  ${compact(sample())}  \n'),
          pretty(sample()),
          reason: 'surrounding whitespace is not a reason to refuse',
        );
      });
    });

    group('the Kit\'s bookkeeping is not a proposal\'s to change', () {
      // `logo` (digests of the files in identity/) and `applied` (the ledger
      // of what the Kit wrote) describe files on disk: the panel and Applica
      // keep them, whatever a whole-file proposal drafted earlier says.
      final forged = {
        ...sample(name: 'Palestra Plus').toJson(),
        'logo': {'png': 'identity/logo.png', 'pngDigest': 'deadbeef'},
        'applied': {'flutter.theme': 'forged', 'vite.tokens': 'forged'},
        'updatedAt': '2001-01-01T00:00:00Z',
      };

      test('with the identity as it stands, logo, ledger and stamp stay', () {
        service.save(proj.path, kitState(sample()));
        final now = store.read(proj.path, ContextField.identity);
        final text = store.identityToWrite(jsonEncode(forged), current: now)!;
        final result = ProjectIdentity.tryFromJson(jsonDecode(text))!;
        final saved = service.load(proj.path)!;
        expect(result.name, 'Palestra Plus');
        expect(result.logo, saved.logo);
        expect(result.applied, saved.applied);
        expect(result.updatedAt, saved.updatedAt);
      });

      test('with no identity yet, a proposal brings no logo and no ledger', () {
        final text = store.identityToWrite(jsonEncode(forged), current: '')!;
        final result = ProjectIdentity.tryFromJson(jsonDecode(text))!;
        expect(result.name, 'Palestra Plus');
        expect(result.logo, isNull);
        expect(result.applied, isEmpty);
      });

      test('without a current text it only re-serialises', () {
        final text = store.identityToWrite(jsonEncode(forged))!;
        final result = ProjectIdentity.tryFromJson(jsonDecode(text))!;
        expect(result.applied, {
          'flutter.theme': 'forged',
          'vite.tokens': 'forged',
        });
        expect(result.logo?.pngDigest, 'deadbeef');
      });

      test('write keeps what the file has', () {
        service.save(proj.path, kitState(sample()));
        final before = service.load(proj.path)!;
        expect(
          store.write(proj.path, ContextField.identity, jsonEncode(forged)),
          isTrue,
        );
        final after = service.load(proj.path)!;
        expect(after.name, 'Palestra Plus');
        expect(after.logo, before.logo);
        expect(after.applied, before.applied);
      });

      test('write of a first identity leaves the ledger empty', () {
        expect(
          store.write(proj.path, ContextField.identity, jsonEncode(forged)),
          isTrue,
        );
        final after = service.load(proj.path)!;
        expect(after.logo, isNull);
        expect(after.applied, isEmpty);
      });

      test('what the review shows is what accept writes', () {
        service.save(proj.path, kitState(sample()));
        final now = store.read(proj.path, ContextField.identity);
        final shown = store.textToWrite(
          ContextField.identity,
          jsonEncode(forged),
          current: now,
        );
        proposals.save(
          proj.path,
          proposal(
            'p-id',
            ContextField.identity,
            base: now,
            content: jsonEncode(forged),
          ),
        );
        final p = proposals.forField(proj.path, ContextField.identity).single;
        expect(store.accept(proj.path, p), isTrue);
        final written = store.read(proj.path, ContextField.identity);
        expect(
          ProjectIdentity.tryFromJson(jsonDecode(written)),
          ProjectIdentity.tryFromJson(
            jsonDecode(shown),
          )!.copyWith(updatedAt: service.load(proj.path)!.updatedAt),
        );
      });
    });

    group('write', () {
      test('saves identity.json through the service: the stamp is now, '
          'whatever the content says', () {
        final before = DateTime.now().toUtc().subtract(
          const Duration(seconds: 5),
        );
        final proposed = jsonEncode({
          ...sample().toJson(),
          'updatedAt': '2020-01-01T00:00:00Z',
        });
        expect(store.write(proj.path, ContextField.identity, proposed), isTrue);

        final saved = service.load(proj.path)!;
        expect(saved.name, 'Palestra Pro');
        expect(saved.updatedAt!.isAfter(before), isTrue);
        expect(
          brainiac('identity.json').readAsStringSync(),
          endsWith('}\n'),
          reason: 'the file the service writes',
        );
      });

      test('refuses what does not parse and leaves the file alone', () {
        expect(
          store.write(proj.path, ContextField.identity, '{"name": "x"}'),
          isFalse,
        );
        expect(brainiac('identity.json').existsSync(), isFalse);

        service.save(proj.path, sample());
        final before = brainiac('identity.json').readAsStringSync();
        expect(
          store.write(proj.path, ContextField.identity, 'not json'),
          isFalse,
        );
        expect(brainiac('identity.json').readAsStringSync(), before);
      });

      test('false when the folder cannot be written', () {
        // A file where .brainiac should be.
        File('${proj.path}/.brainiac').writeAsStringSync('x');
        expect(
          store.write(proj.path, ContextField.identity, compact(sample())),
          isFalse,
        );
      });
    });

    group('accept', () {
      test(
        'writes identity.json, refreshes the stamp, removes the proposal',
        () {
          service.save(proj.path, sample());
          final base = store.read(proj.path, ContextField.identity);
          proposals.save(
            proj.path,
            proposal(
              'p-id',
              ContextField.identity,
              base: base,
              content: compact(sample(name: 'Palestra Plus')),
            ),
          );
          final p = proposals.forField(proj.path, ContextField.identity).single;
          expect(store.changedSince(proj.path, p), isFalse);

          expect(store.accept(proj.path, p), isTrue);
          expect(service.load(proj.path)!.name, 'Palestra Plus');
          expect(proposals.forField(proj.path, ContextField.identity), isEmpty);
          expect(store.changedSince(proj.path, p), isTrue);
        },
      );

      test('a proposal that does not parse stays, the file untouched', () {
        service.save(proj.path, sample());
        final before = brainiac('identity.json').readAsStringSync();
        proposals.save(
          proj.path,
          proposal('p-bad', ContextField.identity, content: '{}'),
        );
        final p = proposals.forField(proj.path, ContextField.identity).single;
        expect(store.accept(proj.path, p), isFalse);
        expect(
          proposals.forField(proj.path, ContextField.identity),
          hasLength(1),
        );
        expect(brainiac('identity.json').readAsStringSync(), before);
      });

      test('the edited text is what is written', () {
        service.save(proj.path, sample());
        proposals.save(
          proj.path,
          proposal(
            'p-id',
            ContextField.identity,
            content: compact(sample(name: 'Proposta')),
          ),
        );
        final p = proposals.forField(proj.path, ContextField.identity).single;
        expect(
          store.accept(
            proj.path,
            p,
            editedContent: compact(sample(name: 'Corretta')),
          ),
          isTrue,
        );
        expect(service.load(proj.path)!.name, 'Corretta');
      });
    });

    // «Il campo è cambiato dopo la proposta» is about the identity, not the
    // Kit's bookkeeping: Applica rewrites the ledger and the stamp, a logo
    // import the logo's digests, and neither is an edit the proposal missed.
    group('changedSince ignores the bookkeeping', () {
      ContextProposal drafted() {
        final p = proposal(
          'p-id',
          ContextField.identity,
          base: store.read(proj.path, ContextField.identity),
          content: compact(sample(name: 'Palestra Plus')),
        );
        expect(store.changedSince(proj.path, p), isFalse);
        return p;
      }

      test('an Applica (ledger and stamp) is not a change', () {
        service.save(proj.path, sample());
        final p = drafted();
        final now = service.load(proj.path)!;
        expect(
          service.save(
            proj.path,
            now.copyWith(applied: const {'readme': 'abcd1234'}),
          ),
          isTrue,
        );
        expect(store.changedSince(proj.path, p), isFalse);
      });

      test('a logo imported or removed is not a change', () async {
        service.save(proj.path, sample());
        final p = drafted();
        expect(
          await service.saveLogo(
            proj.path,
            await drawnPng(64, 64),
            fileName: 'logo.png',
          ),
          isTrue,
        );
        expect(service.load(proj.path)!.logo, isNotNull);
        expect(store.changedSince(proj.path, p), isFalse);
        expect(service.removeLogo(proj.path), isTrue);
        expect(store.changedSince(proj.path, p), isFalse);
      });

      test('a field of the identity edited after is', () {
        service.save(proj.path, kitState(sample()));
        final p = drafted();
        service.save(
          proj.path,
          service.load(proj.path)!.copyWith(tagline: 'Un\'altra frase'),
        );
        expect(store.changedSince(proj.path, p), isTrue);
      });

      test('an identity removed after, or one created since an empty '
          'base, is', () {
        service.save(proj.path, sample());
        final p = drafted();
        brainiac('identity.json').deleteSync();
        expect(store.changedSince(proj.path, p), isTrue);

        final fromNothing = proposal(
          'p-new',
          ContextField.identity,
          content: compact(sample()),
        );
        expect(store.changedSince(proj.path, fromNothing), isFalse);
        service.save(proj.path, sample());
        expect(store.changedSince(proj.path, fromNothing), isTrue);
      });
    });

    test('a proposal for it can be stored and listed', () {
      expect(
        proposals.save(proj.path, proposal('p-id', ContextField.identity)),
        isTrue,
      );
      expect(
        proposals.forField(proj.path, ContextField.identity),
        hasLength(1),
      );
      expect(proposals.forField(proj.path, ContextField.rules), isEmpty);
    });
  });

  group('textToWrite', () {
    test('is what write would put in the field', () {
      expect(
        store.textToWrite(ContextField.plan, '- [ ] uno\n- [x] due'),
        '# Piano\n\n- [ ] uno\n- [x] due\n',
      );
      expect(
        store.textToWrite(
          ContextField.description,
          'y' * (ProjectDescriptionService.maxChars + 5),
        ),
        'y' * ProjectDescriptionService.maxChars,
      );
    });

    test('rules and skills are written as they are', () {
      expect(store.textToWrite(ContextField.rules, '- a\n\n'), '- a\n\n');
      expect(store.textToWrite(ContextField.skill, ' x '), ' x ');
    });

    test('a plan with no steps stays as it is: write refuses it anyway', () {
      expect(store.textToWrite(ContextField.plan, 'solo prosa'), 'solo prosa');
    });
  });

  group('skill', () {
    test('write with a name goes to skills/<slug>.md', () {
      expect(
        store.write(
          proj.path,
          ContextField.skill,
          'flyctl deploy',
          skill: 'deploy',
        ),
        isTrue,
      );
      expect(brainiac('skills/deploy.md').readAsStringSync(), 'flyctl deploy');
      expect(
        store.read(proj.path, ContextField.skill, skill: 'deploy'),
        'flyctl deploy',
      );
    });

    test('a display name is slugged like the skills panel does', () {
      store.write(proj.path, ContextField.skill, 'x', skill: 'Deploy Fly');
      expect(brainiac('skills/deploy-fly.md').existsSync(), isTrue);
    });

    test('no name, a name with no slug, or no such skill: refused / empty', () {
      expect(store.write(proj.path, ContextField.skill, 'x'), isFalse);
      expect(
        store.write(proj.path, ContextField.skill, 'x', skill: '###'),
        isFalse,
      );
      expect(store.read(proj.path, ContextField.skill), '');
      expect(store.read(proj.path, ContextField.skill, skill: 'ghost'), '');
    });
  });

  group('accept', () {
    test('writes the proposal and deletes it', () {
      final p = proposal('prop-1', ContextField.rules, content: '- a\n- b');
      proposals.save(proj.path, p);

      expect(store.accept(proj.path, p), isTrue);

      expect(brainiac('rules.md').readAsStringSync(), '- a\n- b');
      expect(brainiac('proposals/prop-1.json').existsSync(), isFalse);
    });

    test('editedContent wins over the proposal text', () {
      final p = proposal('prop-1', ContextField.rules, content: 'Y');
      proposals.save(proj.path, p);

      expect(store.accept(proj.path, p, editedContent: 'X'), isTrue);

      expect(brainiac('rules.md').readAsStringSync(), 'X');
      expect(proposals.list(proj.path), isEmpty);
    });

    test('a failed write keeps the proposal', () {
      final p = proposal('prop-1', ContextField.plan, content: 'senza passi');
      proposals.save(proj.path, p);

      expect(store.accept(proj.path, p), isFalse);

      expect(proposals.list(proj.path), hasLength(1));
      expect(brainiac('plan.md').existsSync(), isFalse);
    });

    test('a skill proposal creates the skill', () {
      final p = proposal(
        'prop-1',
        ContextField.skill,
        skill: 'release',
        content: 'tag e push',
      );
      proposals.save(proj.path, p);

      expect(store.accept(proj.path, p), isTrue);

      expect(brainiac('skills/release.md').readAsStringSync(), 'tag e push');
    });

    test('the sources it cites stay: they back what was accepted', () {
      const sources = ProjectSourcesService();
      final cited = sources.addAll(proj.path, const [
        SourceDraft(url: 'https://s.dev/a', title: 'A', provider: 'searxng'),
      ], usedBy: 'prop-1');
      final p = proposal(
        'prop-1',
        ContextField.rules,
        sourceIds: [cited.single.id],
      );
      proposals.save(proj.path, p);

      store.accept(proj.path, p);

      expect(sources.list(proj.path), hasLength(1));
    });
  });

  group('changedSince', () {
    test('false while the field is as the proposal found it', () {
      store.write(proj.path, ContextField.rules, '- a');
      final p = proposal('prop-1', ContextField.rules, base: '- a');
      expect(store.changedSince(proj.path, p), isFalse);
    });

    test('whitespace at the ends does not count as a change', () {
      store.write(proj.path, ContextField.rules, '- a\n\n');
      final p = proposal('prop-1', ContextField.rules, base: '  - a');
      expect(store.changedSince(proj.path, p), isFalse);
    });

    test('true after an external write', () {
      store.write(proj.path, ContextField.rules, '- a');
      final p = proposal('prop-1', ContextField.rules, base: '- a');
      brainiac('rules.md').writeAsStringSync('- a\n- scritta dopo');
      expect(store.changedSince(proj.path, p), isTrue);
    });

    test('an empty field and an empty base are the same thing', () {
      final p = proposal('prop-1', ContextField.description, base: '');
      expect(store.changedSince(proj.path, p), isFalse);
    });
  });

  group('discard', () {
    test('deletes the proposal and releases the sources only it cited', () {
      const sources = ProjectSourcesService();
      sources.addAll(proj.path, const [
        SourceDraft(url: 'https://s.dev/a', title: 'A', provider: 'searxng'),
      ], usedBy: 'prop-1');
      final p = proposal('prop-1', ContextField.rules);
      proposals.save(proj.path, p);

      expect(store.discard(proj.path, p), isTrue);

      expect(proposals.list(proj.path), isEmpty);
      expect(sources.list(proj.path), isEmpty);
    });

    test(
      'keeps a source another proposal still cites, and the manual ones',
      () {
        const sources = ProjectSourcesService();
        sources.addAll(proj.path, const [
          SourceDraft(
            url: 'https://s.dev/shared',
            title: 'S',
            provider: 'searxng',
          ),
        ], usedBy: 'prop-1');
        sources.addAll(proj.path, const [
          SourceDraft(
            url: 'https://s.dev/shared',
            title: 'S',
            provider: 'searxng',
          ),
        ], usedBy: 'prop-2');
        sources.addAll(proj.path, const [
          SourceDraft(
            url: 'https://s.dev/mine',
            title: 'M',
            provider: 'manual',
          ),
        ], usedBy: 'prop-1');
        final p = proposal('prop-1', ContextField.rules);
        proposals.save(proj.path, p);

        store.discard(proj.path, p);

        expect(
          [for (final s in sources.list(proj.path)) s.url],
          ['https://s.dev/shared', 'https://s.dev/mine'],
        );
      },
    );

    test('never touches the field', () {
      store.write(proj.path, ContextField.rules, '- a');
      final p = proposal('prop-1', ContextField.rules, content: '- b');
      proposals.save(proj.path, p);

      store.discard(proj.path, p);

      expect(brainiac('rules.md').readAsStringSync(), '- a');
    });
  });
}
