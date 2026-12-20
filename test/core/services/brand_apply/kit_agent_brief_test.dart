import 'package:brainiac_plus/core/services/brand_apply/kit_agent_brief.dart';
import 'package:brainiac_plus/core/services/brand_apply/web_generators.dart'
    show svelteKitIconsNote;
import 'package:brainiac_plus/features/ai_assistant/services/project_identity_service.dart';
import 'package:flutter_test/flutter_test.dart';

import 'brand_test_support.dart';

String? brief({
  ProjectIdentity? identity,
  Set<String> generators = const {'readme'},
  String? stack,
  List<String> written = const [],
  List<String> removed = const [],
  List<String> failures = const [],
  List<String> planned = const [],
  List<String> notes = const [],
  String? nextDir = 'src/app',
  String? pagesDir,
  String? styleSheet,
}) => kitAgentBrief(
  identity: identity ?? palestra(),
  generatorIds: generators,
  stackId: stack,
  written: written,
  removed: removed,
  failures: failures,
  planned: planned,
  notes: notes,
  nextAppDir: nextDir,
  nextPagesDir: pagesDir,
  nextStylesheet: styleSheet,
);

void main() {
  group('Flutter', () {
    final text = brief(
      generators: {'readme', 'flutter.theme', 'flutter.icons'},
      stack: 'mobile.flutter',
      written: [
        'README.md',
        'lib/brand/brand_tokens.dart',
        'android/app/src/main/res/mipmap-mdpi/ic_launcher.png',
      ],
      notes: ['Linux: nessuna icona generata.', 'Seconda nota.'],
    )!;

    test('wires BrandTokens into MaterialApp, not a ColorScheme', () {
      expect(
        text,
        contains(
          'MaterialApp(theme: BrandTokens.light(), '
          'darkTheme: BrandTokens.dark())',
        ),
      );
      expect(text, isNot(contains('ColorScheme')));
      expect(text, contains('lib/brand/brand_tokens.dart'));
    });

    test('name and description go in pubspec, the label in the manifest', () {
      expect(text, contains('pubspec.yaml'));
      expect(text, contains('description:'));
      expect(text, contains('Iscritti, abbonamenti, tornello'));
      expect(text, contains('AndroidManifest.xml'));
      expect(text, contains('android:label="Palestra Pro"'));
    });

    test('the agent is told the files are the Kit\'s and already written', () {
      expect(text, contains('GENERATED'));
      expect(text, contains('già scritt'));
      expect(text, contains('non rigenerarli'));
      expect(text, contains('.brainiac/identity'));
      expect(text, contains('lib/brand/brand_tokens.dart'));
    });

    test('ends with the notes, each on its line', () {
      expect(
        text.trimRight(),
        endsWith('- Linux: nessuna icona generata.\n- Seconda nota.'),
      );
    });

    test('a single scheme gets the one theme that exists', () {
      final light = brief(
        identity: palestra().copyWith(schemes: ColorSchemes.light),
        generators: {'flutter.theme'},
        written: ['lib/brand/brand_tokens.dart'],
      )!;
      expect(light, contains('MaterialApp(theme: BrandTokens.light())'));
      expect(light, isNot(contains('BrandTokens.dark()')));
      final dark = brief(
        identity: palestra().copyWith(schemes: ColorSchemes.dark),
        generators: {'flutter.theme'},
        written: ['lib/brand/brand_tokens.dart'],
      )!;
      expect(dark, contains('theme: BrandTokens.dark()'));
      expect(dark, isNot(contains('BrandTokens.light()')));
    });

    test('says never to hard-code a colour', () {
      expect(text, contains('BrandTokens.*'));
      expect(text, contains('mai colori scritti a mano'));
    });
  });

  group('web', () {
    test('Vite: the import in main.tsx, the title and icon links in '
        'index.html', () {
      final text = brief(
        generators: {'readme', 'vite.tokens', 'vite.icons'},
        stack: 'web.vite-react',
        written: ['src/brand/tokens.css', 'public/favicon.png'],
      )!;
      expect(text, contains("import './brand/tokens.css'"));
      expect(text, contains('src/main.tsx'));
      expect(text, contains('<title>Palestra Pro</title>'));
      expect(text, contains('index.html'));
      expect(text, contains('<link rel="icon" type="image/png"'));
      expect(text, contains('--brand-'));
      expect(text, isNot(contains('favicon.svg')));
    });

    test('Vite with an SVG written gets its link too', () {
      final text = brief(
        generators: {'vite.icons'},
        written: ['public/favicon.png', 'public/favicon.svg'],
      )!;
      expect(text, contains('image/svg+xml'));
      expect(text, contains('/favicon.svg'));
    });

    test('Next: brand.css in globals.css, metadata in layout.tsx, Tailwind '
        'v3', () {
      final text = brief(
        generators: {'readme', 'next.tokens', 'next.icons'},
        stack: 'fullstack.next',
        written: ['src/app/brand.css', 'src/app/icon.png'],
      )!;
      expect(text, contains('@import "./brand.css"'));
      expect(text, contains('src/app/globals.css'));
      expect(text, contains('layout.tsx'));
      expect(text, contains('metadata'));
      expect(text, contains("title: 'Palestra Pro'"));
      expect(
        text,
        contains('description: \'Iscritti, abbonamenti, tornello\''),
      );
      expect(text, contains('theme.extend.colors'));
      expect(text, contains('Tailwind v3'));
    });

    test('Next with app/ in the root says app/globals.css', () {
      final text = brief(
        generators: {'next.tokens'},
        written: ['app/brand.css'],
        nextDir: 'app',
      )!;
      expect(text, contains('app/globals.css'));
      expect(text, isNot(contains('src/app/globals.css')));
    });

    test('Astro: the link in the layout, the title and the description', () {
      final text = brief(
        generators: {'readme', 'astro.tokens', 'astro.icons'},
        stack: 'site.astro',
        written: ['src/styles/brand.css', 'public/favicon.png'],
      )!;
      expect(text, contains('layout'));
      expect(text, contains("src/styles/brand.css"));
      expect(text, contains('<title>Palestra Pro</title>'));
      expect(
        text,
        contains('<meta name="description" content="Iscritti, abbonamenti'),
      );
    });

    test('a static site links css/brand.css from each page', () {
      final text = brief(
        generators: {'static.tokens', 'static.icons'},
        written: ['css/brand.css', 'public/favicon.png'],
      )!;
      expect(text, contains('<link rel="stylesheet" href="css/brand.css">'));
      expect(text, contains('public/favicon.png'));
      expect(text, contains('<title>Palestra Pro</title>'));
    });

    test('a WXT extension: name and description in wxt.config.ts', () {
      final text = brief(
        generators: {'readme', 'wxt.icons'},
        stack: 'extension.wxt',
      )!;
      expect(text, contains('wxt.config.ts'));
      expect(text, contains('manifest'));
      expect(text, contains('Palestra Pro'));
    });
  });

  // The brief links only the icons the Kit has in the project: written this
  // time, or planned and already there («identico»). No PNG logo means no
  // favicon.png; an SVG-only logo means favicon.svg alone.
  group('icons: only the files the Kit has', () {
    const iconLink = '<link rel="icon"';

    test('Vite with no icon written or planned links none', () {
      final text = brief(
        generators: {'vite.tokens', 'vite.icons'},
        written: ['src/brand/tokens.css'],
      )!;
      expect(text, contains('<title>Palestra Pro</title>'));
      expect(text, isNot(contains('favicon')));
      expect(text, isNot(contains(iconLink)));
      expect(text, isNot(contains('apple-touch-icon')));
    });

    test('Vite: a favicon.png only planned (already up to date) is linked', () {
      final text = brief(
        generators: {'vite.icons'},
        written: ['src/brand/tokens.css'],
        planned: ['src/brand/tokens.css', 'public/favicon.png'],
      )!;
      expect(text, contains('href="/favicon.png"'));
    });

    test('Vite with an SVG-only logo links favicon.svg and no PNG', () {
      final text = brief(
        generators: {'vite.icons'},
        written: ['public/favicon.svg'],
      )!;
      expect(text, contains('type="image/svg+xml" href="/favicon.svg"'));
      expect(text, isNot(contains('favicon.png')));
    });

    test('a favicon.svg the Kit removed is not linked', () {
      final text = brief(
        generators: {'vite.icons'},
        written: ['public/favicon.png'],
        removed: ['public/favicon.svg'],
        planned: ['public/favicon.png', 'public/favicon.svg'],
      )!;
      expect(text, contains('href="/favicon.png"'));
      expect(text, isNot(contains('image/svg+xml')));
    });

    test('Astro with no icon links none; with an SVG only, favicon.svg', () {
      final none = brief(
        generators: {'astro.tokens', 'astro.icons'},
        written: ['src/styles/brand.css'],
      )!;
      expect(none, contains('src/styles/brand.css'));
      expect(none, isNot(contains('favicon')));
      expect(none, isNot(contains(iconLink)));
      final svg = brief(
        generators: {'astro.icons'},
        written: ['public/favicon.svg'],
      )!;
      expect(svg, contains('type="image/svg+xml" href="/favicon.svg"'));
      expect(svg, isNot(contains('favicon.png')));
    });

    test('a static site with no icon links none; with an SVG only, '
        'public/favicon.svg', () {
      final none = brief(
        generators: {'static.tokens', 'static.icons'},
        written: ['css/brand.css'],
      )!;
      expect(none, isNot(contains('favicon')));
      expect(none, isNot(contains(iconLink)));
      final svg = brief(
        generators: {'static.icons'},
        written: ['public/favicon.svg'],
      )!;
      expect(svg, contains('type="image/svg+xml" href="public/favicon.svg"'));
      expect(svg, isNot(contains('favicon.png')));
    });

    test('a static site: the stylesheet href is relative to the page too', () {
      final text = brief(
        generators: {'static.tokens'},
        written: ['css/brand.css'],
      )!;
      expect(text, contains('<link rel="stylesheet" href="css/brand.css">'));
      expect(text, contains('../css/brand.css'));
    });
  });

  // A tokens file is named — imported, linked, used through its variables or
  // BrandTokens — only when the Kit wrote it this time or it is already in
  // the project; otherwise an import of a missing file would break the build,
  // and the brief says it was not written.
  group('the tokens file: only when it is there', () {
    const notWritten = 'non è stato scritto';

    test('Flutter without brand_tokens.dart: no import, no theme', () {
      final text = brief(
        generators: {'readme', 'flutter.theme'},
        stack: 'mobile.flutter',
        written: ['README.md'],
      )!;
      expect(text, isNot(contains('importa lib/brand/brand_tokens.dart')));
      expect(text, isNot(contains('MaterialApp(theme:')));
      expect(text, isNot(contains('BrandTokens.*')));
      expect(text, contains('lib/brand/brand_tokens.dart) $notWritten'));
      // The rest of the brief stays.
      expect(text, contains('android:label="Palestra Pro"'));
    });

    test('Flutter with brand_tokens.dart already in the project: wired', () {
      final text = brief(
        generators: {'flutter.theme'},
        written: ['README.md'],
        planned: ['lib/brand/brand_tokens.dart'],
      )!;
      expect(text, contains('MaterialApp(theme: BrandTokens.light()'));
      expect(text, isNot(contains(notWritten)));
    });

    test('Vite without tokens.css: no import, no --brand-*', () {
      final text = brief(
        generators: {'vite.tokens', 'vite.icons'},
        written: ['public/favicon.png'],
      )!;
      expect(text, isNot(contains("import './brand/tokens.css'")));
      expect(text, isNot(contains('--brand-')));
      expect(text, contains('src/brand/tokens.css) $notWritten'));
      expect(text, contains('<title>Palestra Pro</title>'));
      expect(text, contains('href="/favicon.png"'));
    });

    test('SvelteKit without tokens.css: the title, no import', () {
      final text = brief(
        generators: {'vite.icons'},
        written: ['static/favicon.png'],
      )!;
      expect(text, isNot(contains("import '../brand/tokens.css'")));
      expect(text, contains('<svelte:head><title>Palestra Pro</title>'));
      expect(text, contains('src/brand/tokens.css) $notWritten'));
    });

    test('Next without brand.css: no @import, no Tailwind colours', () {
      final text = brief(
        generators: {'next.tokens', 'next.icons'},
        written: ['src/app/icon.png'],
      )!;
      expect(text, isNot(contains('@import "./brand.css"')));
      expect(text, isNot(contains('theme.extend.colors')));
      expect(text, isNot(contains('--brand-')));
      expect(text, contains('src/app/brand.css) $notWritten'));
      expect(text, contains("title: 'Palestra Pro'"));
      expect(text, contains('convenzione App Router'));
    });

    test('Astro and the static site without their stylesheet: not linked', () {
      final astro = brief(
        generators: {'astro.tokens', 'astro.icons'},
        written: ['public/favicon.png'],
      )!;
      expect(astro, isNot(contains('importa src/styles/brand.css')));
      expect(astro, contains('src/styles/brand.css) $notWritten'));
      expect(astro, contains('href="/favicon.png"'));
      final site = brief(
        generators: {'static.tokens', 'static.icons'},
        written: ['public/favicon.png'],
      )!;
      expect(site, isNot(contains('href="css/brand.css"')));
      expect(site, contains('css/brand.css) $notWritten'));
    });
  });

  // The brief names the tokens file the generator writes: the path comes from
  // identityTokenFiles, the one table the generators and the agent share, so
  // a stack cannot be told one path while its file lands at another.
  group('the tokens paths are identityTokenFiles', () {
    const notWritten = 'non è stato scritto';

    for (final id in const [
      'flutter.theme',
      'vite.tokens',
      'astro.tokens',
      'static.tokens',
    ]) {
      test('$id: the brief names identityTokenFiles[$id]', () {
        final path = identityTokenFiles[id]!;
        final text = brief(generators: {id}, written: const [])!;
        expect(text, contains('$path) $notWritten'), reason: id);
      });
    }
  });

  // SvelteKit is a Vite project with no main.tsx and no index.html: the
  // tokens go in the root layout, the icon links in src/app.html.
  group('SvelteKit', () {
    test('told by the icons in static/: +layout.svelte and app.html', () {
      final text = brief(
        generators: {'readme', 'vite.tokens', 'vite.icons'},
        stack: 'adopted.node.vite',
        written: [
          'src/brand/tokens.css',
          'static/favicon.png',
          'static/apple-touch-icon.png',
        ],
      )!;
      expect(text, contains('(SvelteKit)'));
      expect(text, contains('src/routes/+layout.svelte'));
      expect(text, contains("import '../brand/tokens.css'"));
      expect(text, contains('<svelte:head><title>Palestra Pro</title>'));
      expect(text, contains('src/app.html'));
      expect(
        text,
        contains(
          '<link rel="icon" type="image/png" '
          'href="%sveltekit.assets%/favicon.png">',
        ),
      );
      expect(
        text,
        contains(
          '<link rel="apple-touch-icon" '
          'href="%sveltekit.assets%/apple-touch-icon.png">',
        ),
      );
      expect(text, isNot(contains('main.tsx')));
      expect(text, isNot(contains('index.html')));
      expect(text, isNot(contains('public/')));
    });

    test('told by the generator\'s note when there is no icon', () {
      final text = brief(
        generators: {'vite.tokens', 'vite.icons'},
        written: ['src/brand/tokens.css'],
        notes: [svelteKitIconsNote, 'Nessun logo PNG utilizzabile.'],
      )!;
      expect(text, contains('src/routes/+layout.svelte'));
      expect(text, isNot(contains('main.tsx')));
      expect(text, isNot(contains('index.html')));
      // No icon: nothing to link in app.html.
      expect(text, isNot(contains('%sveltekit.assets%')));
      expect(text, isNot(contains('favicon')));
    });

    test('an SVG favicon in static/ is linked from app.html', () {
      final text = brief(
        generators: {'vite.icons'},
        written: ['static/favicon.svg'],
      )!;
      expect(
        text,
        contains(
          '<link rel="icon" type="image/svg+xml" '
          'href="%sveltekit.assets%/favicon.svg">',
        ),
      );
      expect(text, isNot(contains('favicon.png')));
    });

    test('the title is escaped for a Svelte template', () {
      final text = brief(
        identity: palestra().copyWith(name: 'A & {B}'),
        generators: {'vite.icons'},
        written: ['static/favicon.png'],
      )!;
      expect(text, contains('<title>A &amp; &#123;B&#125;</title>'));
    });

    test('a plain Vite project keeps main.tsx and index.html', () {
      final text = brief(
        generators: {'vite.tokens', 'vite.icons'},
        written: ['src/brand/tokens.css', 'public/favicon.png'],
      )!;
      expect(text, contains('(Vite)'));
      expect(text, contains('src/main.tsx'));
      expect(text, contains('index.html'));
      expect(text, isNot(contains('svelte')));
    });
  });

  group('stacks with no file of the Kit\'s besides the README', () {
    final cases = <String, List<String>>{
      'api.fastapi': ['FastAPI(title="Palestra Pro"'],
      'api.spring-boot': ['spring.application.name'],
      'api.axum': ['banner'],
      'api.go': ['Palestra Pro'],
      'bot.telegram': ['/start', 'BotFather', 'Edit Botpic', 'logo.png'],
      'cli.python': ['pyproject.toml', 'description='],
      'library.python': ['pyproject.toml'],
      'cli.rust': ['Cargo.toml', 'about'],
      'library.rust': ['Cargo.toml'],
      'library.dart': ['pubspec.yaml', 'description:'],
      'native.cmake': ['project(', 'DESCRIPTION'],
      'data.marimo': ['Palestra Pro'],
      'other.blank': ['Palestra Pro'],
    };
    for (final entry in cases.entries) {
      test('${entry.key}: a brief only', () {
        final text = brief(stack: entry.key)!;
        for (final needle in entry.value) {
          expect(text, contains(needle), reason: entry.key);
        }
        // No generated file to talk about: only the README.
        expect(text, isNot(contains('BrandTokens')));
      });
    }

    test('an adopted project counts as the stack it was adopted from', () {
      expect(
        brief(stack: 'adopted.python.fastapi'),
        contains('FastAPI(title="Palestra Pro"'),
      );
      expect(
        brief(stack: 'adopted.java.spring-maven'),
        contains('spring.application.name'),
      );
      expect(brief(stack: 'adopted.rust.axum'), contains('banner'));
      expect(brief(stack: 'adopted.rust.bin'), contains('Cargo.toml'));
      expect(brief(stack: 'adopted.rust.lib'), contains('Cargo.toml'));
    });
  });

  group('nothing to wire', () {
    test('only the README and an unknown stack: no brief', () {
      expect(brief(), isNull);
      expect(brief(stack: 'legacy.node'), isNull);
      expect(brief(stack: 'adopted.node.app'), isNull);
    });

    test('the generators decide before the recipe', () {
      final text = brief(
        generators: {'flutter.theme'},
        stack: 'api.fastapi',
        written: ['lib/brand/brand_tokens.dart'],
      )!;
      expect(text, contains('BrandTokens.light()'));
      expect(text, isNot(contains('FastAPI')));
    });
  });

  group('what was written, removed and not written', () {
    test('the written files, the removed ones and the failures are said '
        'apart', () {
      final text = brief(
        generators: {'next.tokens', 'next.icons'},
        written: ['src/app/brand.css', 'src/app/icon.png'],
        removed: ['src/app/favicon.ico'],
        failures: ['src/app/apple-icon.png: creato dopo la proposta'],
      )!;
      expect(
        text,
        contains(
          'Il Kit ha appena scritto: src/app/brand.css, src/app/icon.png.',
        ),
      );
      expect(text, contains('Il Kit ha rimosso: src/app/favicon.ico.'));
      expect(
        text,
        contains(
          'Il Kit non ha scritto: src/app/apple-icon.png: creato dopo la '
          'proposta.',
        ),
      );
      // The removed file is not among the written ones.
      expect(text, isNot(contains('icon.png, src/app/favicon.ico')));
    });

    test('nothing removed, nothing failed: no such lines', () {
      final text = brief(
        generators: {'flutter.theme'},
        written: ['lib/brand/brand_tokens.dart'],
      )!;
      expect(text, isNot(contains('ha rimosso')));
      expect(text, isNot(contains('non ha scritto')));
    });
  });

  // The App Router folder is the one the generators and identityBlock use
  // (nextAppDir on the project), never a guess from the paths written.
  group('Next: the App Router folder it is given', () {
    test('app/ in the root: app/globals.css and the layout there', () {
      final text = brief(
        generators: {'next.tokens'},
        written: ['app/brand.css'],
        nextDir: 'app',
      )!;
      expect(text, contains('app/globals.css'));
      expect(text, isNot(contains('src/app')));
      expect(text, contains('la cartella del layout è app)'));
    });

    test('the paths written do not decide it', () {
      final text = brief(
        generators: {'next.tokens'},
        written: ['src/app/brand.css'],
        planned: ['app/brand.css', 'src/app/icon.png'],
        nextDir: 'app',
      )!;
      expect(text, contains('In app/globals.css'));
      expect(text, isNot(contains('In src/app/globals.css')));
    });

    test('the stylesheet it is given gets the import, relative to it', () {
      final text = brief(
        generators: {'next.tokens'},
        written: ['src/app/brand.css'],
        styleSheet: 'src/styles/globals.css',
      )!;
      expect(text, contains('In src/styles/globals.css aggiungi'));
      expect(text, contains('@import "../app/brand.css";'));
      expect(text, isNot(contains('src/app/globals.css')));
      expect(text, contains('la cartella del layout è src/app)'));
    });

    test('a sheet next to brand.css: ./brand.css', () {
      final text = brief(
        generators: {'next.tokens'},
        written: ['app/brand.css'],
        nextDir: 'app',
        styleSheet: 'app/global.css',
      )!;
      expect(text, contains('In app/global.css aggiungi'));
      expect(text, contains('@import "./brand.css";'));
    });

    test('not said: src/app, where the recipe puts it', () {
      final text = brief(
        generators: {'next.tokens'},
        written: ['src/app/brand.css'],
      )!;
      expect(text, contains('src/app/globals.css'));
    });

    test(
      'the icon convention is mentioned only with an icon of the Kit\'s',
      () {
        final none = brief(
          generators: {'next.tokens'},
          written: ['README.md'],
        )!;
        expect(none, isNot(contains('icon.png')));
        final icons = brief(
          generators: {'next.icons'},
          written: ['src/app/icon.png'],
        )!;
        expect(icons, contains('convenzione App Router'));
      },
    );

    test('the Pages Router (null): no App Router step at all', () {
      final text = brief(
        generators: {'readme', 'next.tokens', 'next.icons'},
        stack: 'fullstack.next',
        written: ['README.md'],
        nextDir: null,
      )!;
      expect(text, contains('(Next.js)'));
      expect(text, isNot(contains('globals.css')));
      expect(text, isNot(contains('brand.css')));
      expect(text, isNot(contains('layout.tsx')));
      expect(text, isNot(contains('metadata')));
      expect(text, isNot(contains('App Router')));
      expect(text, isNot(contains('--brand-')));
      expect(text, isNot(contains('src/app')));
      // What it can do: the title and description of the pages.
      expect(text, contains('pages/_app'));
      expect(text, contains('next/head'));
      expect(text, contains("<title>{'Palestra Pro'}</title>"));
      expect(text, contains("content={'Iscritti, abbonamenti, tornello'}"));
    });

    test('the Pages Router in src/pages: src/pages/_app.tsx, and no root '
        'pages/', () {
      final text = brief(
        generators: {'next.tokens', 'next.icons'},
        written: ['README.md'],
        nextDir: null,
        pagesDir: 'src/pages',
      )!;
      expect(text, contains('In src/pages/_app.tsx'));
      expect(text, isNot(contains('In pages/_app')));
      expect(text, contains('non creare una cartella pages/ nella radice'));
    });

    test('the Pages Router in the root: pages/_app.tsx alone', () {
      final text = brief(
        generators: {'next.tokens'},
        written: ['README.md'],
        nextDir: null,
        pagesDir: 'pages',
      )!;
      expect(text, contains('In pages/_app.tsx'));
      expect(text, isNot(contains('src/pages')));
    });

    test('the Pages Router, folder not said: both places, the one that '
        'exists', () {
      final text = brief(
        generators: {'next.tokens'},
        written: ['README.md'],
        nextDir: null,
      )!;
      expect(text, contains('pages/_app.tsx o src/pages/_app.tsx'));
      expect(text, contains('non creare una cartella pages/ nella radice'));
    });

    // react/no-unescaped-entities (eslint-config-next) fails `next build` on
    // a raw ' in JSX text: the values go in as JS string expressions.
    test('the Pages Router: an apostrophe goes in as a JS string', () {
      final text = brief(
        identity: palestra().copyWith(
          name: "L'Officina",
          tagline: "Un po' di tutto",
        ),
        generators: {'next.tokens'},
        written: ['README.md'],
        nextDir: null,
        pagesDir: 'pages',
      )!;
      expect(text, contains(r"<title>{'L\'Officina'}</title>"));
      expect(text, contains(r"content={'Un po\' di tutto'}"));
      expect(text, isNot(contains("<title>L'Officina")));
    });
  });

  group('round D: the brief says only what is there', () {
    test('SvelteKit: the layout to create, for Svelte 4 and for Svelte 5', () {
      final text = brief(
        generators: {'vite.tokens', 'vite.icons'},
        written: ['src/brand/tokens.css', 'static/favicon.png'],
      )!;
      expect(text, contains('<slot /> (Svelte 4)'));
      expect(text, contains('let { children } = \$props();'));
      expect(text, contains('{@render children()}'));
    });

    test('WXT with no icon written: no «icons already in public/icon/»', () {
      final text = brief(
        generators: {'readme', 'wxt.icons'},
        stack: 'extension.wxt',
        written: ['README.md'],
        notes: ['Nessun logo PNG utilizzabile.'],
      )!;
      expect(text, isNot(contains('Le icone sono già in public/icon/')));
      expect(text, contains('Il Kit non ha scritto icone'));
    });

    test('WXT with its icons (written or already there): the line stays', () {
      final written = brief(
        generators: {'wxt.icons'},
        written: [
          for (final s in [16, 32, 48, 96, 128]) 'public/icon/$s.png',
        ],
      )!;
      expect(written, contains('Le icone sono già in public/icon/'));
      final planned = brief(
        generators: {'wxt.icons'},
        written: ['README.md'],
        planned: ['public/icon/48.png'],
      )!;
      expect(planned, contains('Le icone sono già in public/icon/'));
    });

    test('Telegram: the PNG the identity has, by its path', () {
      final text = brief(
        identity: palestra().copyWith(
          logo: const IdentityLogo(png: 'identity/logo.png'),
        ),
        stack: 'bot.telegram',
      )!;
      expect(text, contains('.brainiac/identity/logo.png'));
      expect(text, contains('BotFather'));
    });

    test('Telegram with an SVG-only logo: BotFather needs a PNG or JPG', () {
      final text = brief(
        identity: palestra().copyWith(
          logo: const IdentityLogo(svg: 'identity/logo.svg'),
        ),
        stack: 'bot.telegram',
      )!;
      expect(text, isNot(contains('logo.png')));
      expect(text, contains('PNG o JPG'));
      expect(text, contains('.brainiac/identity/logo.svg'));
    });

    test('Telegram with no logo: nothing about BotFather', () {
      final text = brief(
        identity: palestra().copyWith(logo: null),
        stack: 'bot.telegram',
      )!;
      expect(text, contains('/start'));
      expect(text, isNot(contains('BotFather')));
      expect(text, isNot(contains('logo.png')));
    });
  });

  group('the text', () {
    test('no notes, no «Note» section', () {
      final text = brief(
        generators: {'flutter.theme'},
        written: ['lib/brand/brand_tokens.dart'],
      )!;
      expect(text, isNot(contains('Note del Kit')));
    });

    test('a name and a tagline stay on one line', () {
      final text = brief(
        identity: palestra().copyWith(
          name: 'Palestra\n  Pro',
          tagline: 'una\nriga',
        ),
        generators: {'flutter.theme'},
      )!;
      expect(text, contains('«Palestra Pro»'));
      expect(text, contains('una riga'));
      expect(text, isNot(contains('Palestra\n')));
    });

    test('a long list of written files is cut', () {
      final text = brief(
        generators: {'flutter.icons', 'flutter.theme'},
        written: [
          'lib/brand/brand_tokens.dart',
          for (var i = 0; i < 20; i++) 'icon$i.png',
        ],
      )!;
      expect(text, contains('icon0.png'));
      expect(text, isNot(contains('icon19.png')));
      expect(text, contains('altri'));
    });

    test('nothing written this time: it does not claim it did', () {
      final text = brief(generators: {'flutter.theme'})!;
      expect(text, isNot(contains('ha appena scritto')));
      expect(text, contains('già scritt'));
    });
  });
}
