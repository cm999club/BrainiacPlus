import 'dart:io';

import 'package:brainiac_plus/core/services/project_kind.dart';
import 'package:brainiac_plus/core/services/project_manifest.dart';
import 'package:brainiac_plus/features/ai_assistant/research/project_research_link.dart';
import 'package:brainiac_plus/features/ai_assistant/research/project_sources_service.dart';
import 'package:brainiac_plus/features/ai_assistant/services/project_identity_service.dart';
import 'package:brainiac_plus/features/ai_assistant/services/project_plan_service.dart';
import 'package:brainiac_plus/features/dashboard/providers/project_identity_provider.dart';
import 'package:brainiac_plus/features/dashboard/providers/project_kit_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

/// Counts every read the provider makes through [KitSources].
class _CountingSources extends KitSources {
  int descriptions = 0, ruleReads = 0, plans = 0, manifests = 0, kinds = 0;

  int get total => descriptions + ruleReads + plans + manifests + kinds;

  @override
  String description(String projectPath) {
    descriptions++;
    return super.description(projectPath);
  }

  @override
  List<String> rules(String projectPath) {
    ruleReads++;
    return super.rules(projectPath);
  }

  @override
  PlanChecklist? plan(String projectPath) {
    plans++;
    return super.plan(projectPath);
  }

  @override
  ProjectManifest? manifest(String projectPath) {
    manifests++;
    return super.manifest(projectPath);
  }

  @override
  ProjectKind kindOf(String projectPath) {
    kinds++;
    return super.kindOf(projectPath);
  }
}

/// Counts the reads of `identity.json`.
class _CountingIdentityService extends ProjectIdentityService {
  int loads = 0;

  @override
  ProjectIdentity? load(String projectPath) {
    loads++;
    return super.load(projectPath);
  }
}

void main() {
  late Directory dir;
  late List<ProviderContainer> containers;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('kit_status');
    containers = [];
  });
  tearDown(() {
    for (final c in containers) {
      c.dispose();
    }
    dir.deleteSync(recursive: true);
  });

  ProviderContainer container([List<Override> overrides = const []]) {
    final c = ProviderContainer(overrides: overrides);
    containers.add(c);
    // autoDispose: something has to be listening for the state to stay.
    c.listen(kitStatusProvider(dir.path), (_, _) {});
    return c;
  }

  Future<KitStatus> status(ProviderContainer c) =>
      c.read(kitStatusProvider(dir.path).future);

  ProjectIdentity identity({Map<String, String> applied = const {}}) =>
      ProjectIdentity.defaults(
        name: 'Palestra Pro',
        primary: BrandColor('#6366F1'),
      ).copyWith(tagline: 'Iscritti e tornello', applied: applied);

  void write(String relative, String text) {
    final f = File('${dir.path}/$relative')..createSync(recursive: true);
    f.writeAsStringSync(text);
  }

  group('KitStatus', () {
    test('a folder with nothing in it: no identity, nothing done', () async {
      final s = await status(container());
      expect(s.identity, isNull);
      expect(s.identityCorrupt, isFalse);
      expect(s.hasDescription, isFalse);
      expect(s.hasRules, isFalse);
      expect(s.planDone, 0);
      expect(s.planTotal, 0);
      expect(s.runCommand, isNull);
      expect(s.port, isNull);
      expect(s.kind, ProjectKind.unknown);
      expect(s.staleGenerators, isEmpty);
    });

    test('reads the five files the card summarises', () async {
      write('.brainiac/description.md', 'Gestionale per palestre');
      write('.brainiac/rules.md', 'Rispondi in italiano');
      const ProjectPlanService().save(
        dir.path,
        PlanChecklist(
          goal: null,
          steps: [
            for (var i = 0; i < 8; i++) PlanStep('passo $i', done: i < 3),
          ],
        ),
      );
      const ProjectManifest(
        type: 'mobile',
        recipe: 'mobile.flutter',
        kind: ProjectKind.flutter,
        port: 8080,
        run: 'flutter run -d linux',
      ).save(dir.path);
      const ProjectIdentityService().save(dir.path, identity());

      final s = await status(container());
      expect(s.identity?.name, 'Palestra Pro');
      expect(s.identityCorrupt, isFalse);
      expect(s.hasDescription, isTrue);
      expect(s.hasRules, isTrue);
      expect(s.planDone, 3);
      expect(s.planTotal, 8);
      expect(s.runCommand, 'flutter run -d linux');
      expect(s.port, 8080);
      expect(s.kind, ProjectKind.flutter);
    });

    test(
      'a blank description or rules file is not a description or rules',
      () async {
        write('.brainiac/description.md', '  \n');
        write('.brainiac/rules.md', '\n\n');
        final s = await status(container());
        expect(s.hasDescription, isFalse);
        expect(s.hasRules, isFalse);
      },
    );

    test('rules adopted from a CLAUDE.md count, like in the prompt', () async {
      write('CLAUDE.md', 'Usa Riverpod');
      expect((await status(container())).hasRules, isTrue);
    });

    test('without a manifest the kind is detected from the folder', () async {
      write('Cargo.toml', '[package]\nname = "x"\n');
      final s = await status(container());
      expect(s.kind, ProjectKind.rust);
      expect(s.runCommand, isNull);
      expect(s.port, isNull);
    });

    test('an identity.json that is not an identity is corrupt, not absent, '
        'and the rest is still read', () async {
      write('.brainiac/identity.json', '{ not json');
      write('.brainiac/description.md', 'Qualcosa');
      final s = await status(container());
      expect(s.identity, isNull);
      expect(s.identityCorrupt, isTrue);
      expect(s.hasDescription, isTrue);
    });
  });

  group('what the agent finds and the services in use', () {
    test('nothing in an empty folder', () async {
      final s = await status(container());
      expect(s.skills, isEmpty);
      expect(s.notes, isEmpty);
      expect(s.agents, isEmpty);
      expect(s.sources, isEmpty);
      expect(s.database, isNull);
      expect(s.envNames, isEmpty);
      expect(s.craftApps, isEmpty);
      expect(s.engine, isNull);
    });

    test(
      'rules in force, notes without their dates, skills, sources',
      () async {
        write(
          '.brainiac/rules.md',
          '## Stile\n- Rispondi breve\n- Usa Riverpod\n',
        );
        write(
          '.brainiac/memory.md',
          '# Memoria\n- [2026-12-01] I corsi durano 50 minuti\n- Senza data\n',
        );
        write('.brainiac/skills/revisione.md', 'Rivedi il codice');
        const ProjectSourcesService().addAll(dir.path, const [
          SourceDraft(
            url: 'https://flutter.dev',
            title: 'Flutter',
            provider: 'manual',
          ),
        ]);
        final s = await status(container());
        expect(s.rules, ['Rispondi breve', 'Usa Riverpod']);
        expect(s.notes, ['I corsi durano 50 minuti', 'Senza data']);
        expect(s.skills, hasLength(1));
        expect(s.sources, ['Flutter']);
      },
    );

    test('the notebook the project is linked to, by its title', () async {
      expect((await status(container())).notebook, isNull);
      const links = ProjectResearchLinkService();
      links.save(
        dir.path,
        const ResearchLink(notebookId: 'nb-a', notebookTitle: 'Corsi'),
      );
      expect((await status(container())).notebook, 'Corsi');
      links.save(
        dir.path,
        const ResearchLink(notebookId: 'nb-a', notebookTitle: ''),
      );
      expect((await status(container())).notebook, 'nb-a');
    });

    test('Supabase by its files, the apps by the link, the .env by its '
        'names alone', () async {
      write('supabase/config.toml', 'project_id = "x"');
      write('.env', 'API_KEY=segreto\nURL=https://x\n');
      write('.brainiac/craft.json', '{"schema":1,"apps":["photocraft"]}');
      final s = await status(container());
      expect(s.database, KitDatabase.local);
      expect(s.envNames, ['API_KEY', 'URL']);
      expect(s.craftApps, hasLength(1));
    });

    test('a .env that is a link is not followed', () async {
      write('elsewhere', 'API_KEY=segreto');
      Link('${dir.path}/.env').createSync('${dir.path}/elsewhere');
      expect((await status(container())).envNames, isEmpty);
    }, skip: Platform.isWindows);
  });

  group('staleGenerators', () {
    /// A Flutter app: the README, the theme and the icons apply.
    void flutterApp() => const ProjectManifest(
      type: 'mobile',
      recipe: 'mobile.flutter',
      kind: ProjectKind.flutter,
      targets: ['android'],
    ).save(dir.path);

    test('lists the generators whose stored fingerprint is not the '
        'identity\'s now, in ledger order', () async {
      flutterApp();
      final base = identity();
      const ProjectIdentityService().save(
        dir.path,
        base.copyWith(
          applied: {
            'readme': base.fingerprintFor('readme'),
            'flutter.theme': 'deadbeef',
            'flutter.icons': 'c0ffee00',
          },
        ),
      );
      final s = await status(container());
      expect(s.staleGenerators, ['flutter.theme', 'flutter.icons']);
    });

    test('only among the generators that apply to the project now: an entry '
        'left by another stack is not stale, it is nothing', () async {
      flutterApp();
      final base = identity();
      const ProjectIdentityService().save(
        dir.path,
        base.copyWith(
          applied: {
            'readme': base.fingerprintFor('readme'),
            'vite.tokens': 'deadbeef',
            'flutter.theme': 'deadbeef',
            'next.icons': 'c0ffee00',
          },
        ),
      );
      expect((await status(container())).staleGenerators, ['flutter.theme']);
    });

    test('is empty when every fingerprint is current', () async {
      final base = identity();
      const ProjectIdentityService().save(
        dir.path,
        base.copyWith(
          applied: {
            'flutter.theme': base.fingerprintFor('flutter.theme'),
            'readme': base.fingerprintFor('readme'),
          },
        ),
      );
      expect((await status(container())).staleGenerators, isEmpty);
    });

    test('a change to a field a generator does not consume leaves it '
        'current: a new tagline makes the theme current, the README stale', () {
      final base = identity();
      final applied = {
        'flutter.theme': base.fingerprintFor('flutter.theme'),
        'readme': base.fingerprintFor('readme'),
      };
      final edited = base.copyWith(applied: applied, tagline: 'Un\'altra');
      expect(staleGeneratorsOf(edited), ['readme']);
    });

    test('an identity with an empty ledger has nothing stale', () {
      expect(staleGeneratorsOf(identity()), isEmpty);
    });
  });

  group('when it reads', () {
    test(
      'once: watching it again, or rebuilding, reads nothing more',
      () async {
        write('.brainiac/description.md', 'x');
        final sources = _CountingSources();
        final c = container([kitSourcesProvider.overrideWithValue(sources)]);
        await status(c);
        await status(c);
        c.read(kitStatusProvider(dir.path));
        expect(sources.descriptions, 1);
        expect(sources.ruleReads, 1);
        expect(sources.plans, 1);
        expect(sources.manifests, 1);
        expect(sources.kinds, 1);
      },
    );

    test('and again when it is invalidated: that is how the panels and the '
        'screen\'s refresh reach it', () async {
      final sources = _CountingSources();
      final c = container([kitSourcesProvider.overrideWithValue(sources)]);
      expect((await status(c)).hasDescription, isFalse);

      write('.brainiac/description.md', 'Ora c\'è');
      expect(
        (await status(c)).hasDescription,
        isFalse,
        reason: 'a file that changes behind its back is not noticed',
      );
      expect(sources.total, 5);

      c.invalidate(kitStatusProvider(dir.path));
      expect((await status(c)).hasDescription, isTrue);
      expect(sources.total, 10);
    });

    test(
      'the identity is the shared one: saving it shows without an '
      'invalidate, and the card does not read identity.json itself',
      () async {
        final ids = _CountingIdentityService();
        final c = container([
          projectIdentityServiceProvider.overrideWithValue(ids),
        ]);
        expect((await status(c)).identity, isNull);
        expect(ids.loads, 1, reason: 'the shared provider\'s own first read');

        final ok = await c
            .read(projectIdentityProvider(dir.path).notifier)
            .save(identity());
        expect(ok, isTrue);
        final s = await status(c);
        expect(s.identity?.name, 'Palestra Pro');
        expect(s.identityCorrupt, isFalse);
        // The notifier read the file back after writing it: one more. The
        // card's recomputation adds none.
        expect(ids.loads, 2);

        // Nor does invalidating the card read it again.
        c.invalidate(kitStatusProvider(dir.path));
        await status(c);
        expect(ids.loads, 2);
      },
    );

    test(
      'a corrupt identity that is saved over is no longer corrupt',
      () async {
        write('.brainiac/identity.json', '[]');
        final c = container();
        expect((await status(c)).identityCorrupt, isTrue);

        await c
            .read(projectIdentityProvider(dir.path).notifier)
            .save(identity());
        final s = await status(c);
        expect(s.identityCorrupt, isFalse);
        expect(s.identity, isNotNull);
      },
    );
  });
}
