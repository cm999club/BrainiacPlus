import '../../../features/ai_assistant/services/project_identity_service.dart';
import 'next_stylesheet.dart' show relativeCssImport;
import 'web_generators.dart' show svelteKitIconsNote;

/// The stacks the brief knows how to wire an identity into.
enum _Stack {
  flutter('Flutter'),
  vite('Vite'),
  svelteKit('SvelteKit'),
  next('Next.js'),
  astro('Astro'),
  staticSite('sito statico'),
  wxt('estensione WXT'),
  fastapi('FastAPI'),
  goApi('API Go'),
  spring('Spring Boot'),
  axum('Axum'),
  telegram('bot Telegram'),
  pythonCli('CLI Python'),
  pythonLib('libreria Python'),
  rustCli('CLI Rust'),
  rustLib('libreria Rust'),
  bloodCli('programma Blood'),
  bloodServer('programma Blood'),
  dartLib('libreria Dart'),
  cmake('progetto CMake'),
  marimo('notebook marimo'),
  blank('progetto');

  final String label;
  const _Stack(this.label);
}

/// The generator ids by prefix: a project that has them is that stack, whatever
/// else its manifest says.
const Map<String, _Stack> _byGenerator = {
  'flutter.': _Stack.flutter,
  'vite.': _Stack.vite,
  'next.': _Stack.next,
  'astro.': _Stack.astro,
  'static.': _Stack.staticSite,
  'wxt.': _Stack.wxt,
};

/// The recipe ids (and, for an adopted project, the ids of the stack it was
/// adopted from) of the stacks the Kit gives no file but the README.
const Map<String, _Stack> _byStack = {
  'mobile.flutter': _Stack.flutter,
  'desktop.flutter': _Stack.flutter,
  'game.flame': _Stack.flutter,
  'flutter.app': _Stack.flutter,
  'web.vite-react': _Stack.vite,
  'node.vite': _Stack.vite,
  'fullstack.next': _Stack.next,
  'node.next': _Stack.next,
  'site.astro': _Stack.astro,
  'node.astro': _Stack.astro,
  'site.static': _Stack.staticSite,
  'site.scroll': _Stack.staticSite,
  'web.static': _Stack.staticSite,
  'extension.wxt': _Stack.wxt,
  'api.fastapi': _Stack.fastapi,
  'python.fastapi': _Stack.fastapi,
  'api.go': _Stack.goApi,
  'api.spring-boot': _Stack.spring,
  'java.spring-maven': _Stack.spring,
  'java.spring-gradle': _Stack.spring,
  'api.axum': _Stack.axum,
  'rust.axum': _Stack.axum,
  'bot.telegram': _Stack.telegram,
  'cli.python': _Stack.pythonCli,
  'library.python': _Stack.pythonLib,
  'cli.rust': _Stack.rustCli,
  'rust.bin': _Stack.rustCli,
  'library.rust': _Stack.rustLib,
  'rust.lib': _Stack.rustLib,
  // Before `cli.blood`, its prefix.
  'cli.blood-mcp': _Stack.bloodServer,
  'api.blood': _Stack.bloodServer,
  'cli.blood': _Stack.bloodCli,
  'blood': _Stack.bloodCli,
  'library.dart': _Stack.dartLib,
  'native.cmake': _Stack.cmake,
  'data.marimo': _Stack.marimo,
  'other.blank': _Stack.blank,
};

_Stack? _stackOf(Set<String> generatorIds, String? stackId) {
  for (final id in generatorIds) {
    for (final entry in _byGenerator.entries) {
      if (id.startsWith(entry.key)) return entry.value;
    }
  }
  if (stackId == null) return null;
  final key = stackId.startsWith('adopted.')
      ? stackId.substring('adopted.'.length)
      : stackId;
  return _byStack[key];
}

/// A Vite project is SvelteKit when the Kit put an icon in `static/`, the
/// folder SvelteKit serves, or — with no icon to write — when the icons
/// generator said so ([svelteKitIconsNote]).
bool _isSvelteKit(List<String> paths, List<String> notes) =>
    paths.any((path) => path.startsWith('static/')) ||
    notes.contains(svelteKitIconsNote);

/// How many written files the brief names before «e altri N».
const int _maxListed = 6;

/// What the agent is asked after «Applica»: wire the identity into the code
/// the Kit does not own, for the stack of the project. The text is dropped in
/// the chat composer — the user reads it and sends it — and follows the Kit
/// spec §8, «Come» column: Flutter gets
/// `MaterialApp(theme: BrandTokens.light(), darkTheme: BrandTokens.dark())`,
/// the web stacks their imports and links, the services their name and
/// description. It says the Kit's files are already written and are not to be
/// regenerated, and ends with the Kit's [notes] (what it did not do).
///
/// Null when there is nothing to wire: a project whose stack is not known,
/// where all the Kit did was the README.
///
/// [generatorIds] are the generators that took part, [stackId] the project's
/// recipe (or an adopted stack's id). [written] are the project-relative
/// paths the Kit wrote this time, [removed] the ones it deleted, [failures]
/// the lines («percorso: motivo») for those it could not write, and [planned]
/// the paths the review proposed that are in the project now (a file of the
/// Kit's it did not rewrite this time, «identico»). The brief links an icon
/// only when its file is among [written] or [planned] and not [removed]: no
/// PNG logo, no `favicon.png`; an SVG-only logo, `favicon.svg` alone. The
/// same for the tokens file (`lib/brand/brand_tokens.dart`,
/// `src/brand/tokens.css`, `<app>/brand.css`, …): without it there is no
/// import, no theme and no `--brand-*` step — an import of a missing file
/// breaks the build — and a line says it was not written.
///
/// [nextAppDir] is the App Router folder of a Next project, as `nextAppDir`
/// finds it on the project (the folder the generators wrote to and
/// `identityBlock` names); null for the Pages Router, which gets no App
/// Router step (no `brand.css`, no layout metadata, no icon convention).
/// Left out, `src/app`, where the recipe puts it. [nextPagesDir] is the
/// Pages Router's folder (`pages` or `src/pages`, `nextPagesDir` on the
/// project): `_app.tsx` goes there, and a root `pages/` must not be created
/// beside `src/pages` (Next reads the root one first). Left out, the brief
/// names both and says to use the one that exists. [nextStylesheet] is the
/// stylesheet `brand.css` is imported from (`nextStylesheets(...).primary` on
/// the project, the same the `next.tokens` generator reads for Tailwind): the
/// import path is made relative to it. Left out, `<nextAppDir>/globals.css`.
String? kitAgentBrief({
  required ProjectIdentity identity,
  required Set<String> generatorIds,
  String? stackId,
  List<String> written = const [],
  List<String> removed = const [],
  List<String> failures = const [],
  List<String> planned = const [],
  List<String> notes = const [],
  String? nextAppDir = 'src/app',
  String? nextPagesDir,
  String? nextStylesheet,
}) {
  var stack = _stackOf(generatorIds, stackId);
  if (stack == null) return null;
  if (stack == _Stack.vite && _isSvelteKit([...written, ...planned], notes)) {
    stack = _Stack.svelteKit;
  }

  final name = _line(identity.name);
  final tagline = _line(identity.tagline);
  bool has(String path) =>
      !removed.contains(path) &&
      (written.contains(path) || planned.contains(path));
  final steps = _steps(
    stack,
    identity,
    name,
    tagline,
    has,
    nextAppDir,
    nextPagesDir,
    nextStylesheet,
  );

  final b = StringBuffer()
    ..writeln(
      'Collega l\'identità del progetto «$name» (${stack.label}) al codice.',
    )
    ..writeln();
  if (written.isNotEmpty) {
    final shown = written.take(_maxListed).join(', ');
    final more = written.length - _maxListed;
    b.writeln(
      'Il Kit ha appena scritto: $shown'
      '${more > 0 ? ' e altri $more' : ''}.',
    );
  }
  if (removed.isNotEmpty) {
    b.writeln('Il Kit ha rimosso: ${removed.join(', ')}.');
  }
  if (failures.isNotEmpty) {
    b.writeln('Il Kit non ha scritto: ${failures.join('; ')}.');
  }
  b
    ..writeln(
      'I file che portano l\'intestazione «GENERATED by BrainiacPlus Kit» '
      'sono del Kit e già scritti: non rigenerarli e non modificarli a mano. '
      'Non toccare nemmeno .brainiac/identity.json né .brainiac/identity/ — '
      'per cambiare l\'identità usa propose_update field=identity.',
    )
    ..writeln()
    ..writeln('Da fare nel codice del progetto:');
  for (final step in steps) {
    b.writeln('- $step');
  }
  final noteLines = [
    for (final n in notes)
      if (_line(n).isNotEmpty) _line(n),
  ];
  if (noteLines.isNotEmpty) {
    b
      ..writeln()
      ..writeln('Note del Kit (quello che non ha fatto):');
    for (final n in noteLines) {
      b.writeln('- $n');
    }
  }
  return b.toString();
}

/// [text] on one line: whitespace, line breaks included, collapsed.
String _line(String text) => text.replaceAll(RegExp(r'\s+'), ' ').trim();

/// [text] as a single-quoted JS/TS string literal.
String _js(String text) =>
    "'${text.replaceAll(r'\', r'\\').replaceAll("'", r"\'")}'";

/// [text] as a double-quoted string for a TOML/Python/Java/CMake sample: a
/// backslash before `\` and `"`. Never for XML or HTML ([_xmlAttr]).
String _dq(String text) =>
    '"${text.replaceAll(r'\', r'\\').replaceAll('"', r'\"')}"';

/// [text] as an XML or HTML attribute value or text: `& < > "` as entities.
/// Markup has no backslash escape, so `\"` would end the attribute.
String _xmlAttr(String text) => text
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;');

/// [text] for an Astro or Svelte template: [_xmlAttr], and `{ }` as entities
/// too, which those templates would read as an expression.
String _templateText(String text) =>
    _xmlAttr(text).replaceAll('{', '&#123;').replaceAll('}', '&#125;');

List<String> _steps(
  _Stack stack,
  ProjectIdentity identity,
  String name,
  String tagline,
  bool Function(String path) has,
  String? nextDir,
  String? pagesDir,
  String? styleSheet,
) {
  final hasTagline = tagline.isNotEmpty;

  /// The `<link>`s of the icons the Kit has in [folder], each `href` made by
  /// [href] from the file's name; [touch] adds the Apple touch icon.
  List<String> iconLinks(
    String folder,
    String Function(String file) href, {
    bool touch = false,
  }) => [
    if (has('$folder/favicon.png'))
      '<link rel="icon" type="image/png" href="${href('favicon.png')}">',
    if (touch && has('$folder/apple-touch-icon.png'))
      '<link rel="apple-touch-icon" href="${href('apple-touch-icon.png')}">',
    if (has('$folder/favicon.svg'))
      '<link rel="icon" type="image/svg+xml" href="${href('favicon.svg')}">',
  ];
  final describe = hasTagline ? '«$tagline»' : 'una descrizione breve';

  /// The step in place of the wiring of a tokens file at [path] the Kit did
  /// not write and the project does not have.
  String missing(String path) =>
      'Il file dei token ($path) non è stato scritto: non importarlo e non '
      'usarlo finché non c\'è (riapplica il Kit con la sua riga spuntata).';

  switch (stack) {
    case _Stack.flutter:
      final light = identity.schemes != ColorSchemes.dark;
      final dark = identity.schemes != ColorSchemes.light;
      final app = light && dark
          ? 'MaterialApp(theme: BrandTokens.light(), '
                'darkTheme: BrandTokens.dark())'
          : light
          ? 'MaterialApp(theme: BrandTokens.light())'
          : 'MaterialApp(theme: BrandTokens.dark(), '
                'themeMode: ThemeMode.dark)';
      final tokens = identityTokenFiles['flutter.theme']!;
      return [
        if (has(tokens)) ...[
          'Nel widget radice dell\'app (di solito lib/main.dart) importa '
              '$tokens e usa $app.',
          'Usa BrandTokens.* (o il tema) per ogni colore: mai colori scritti '
              'a mano.',
        ] else
          missing(tokens),
        'In pubspec.yaml: `description:` = $describe; `name:` resta '
            'l\'identificatore del pacchetto (snake_case), non scriverci '
            'il nome con gli spazi.',
        'In android/app/src/main/AndroidManifest.xml (se il progetto ha '
            'android/): android:label="${_xmlAttr(name)}".',
      ];
    case _Stack.vite:
      final tokens = identityTokenFiles['vite.tokens']!;
      final links = iconLinks('public', (f) => '/$f', touch: true);
      return [
        if (has(tokens))
          'In src/main.tsx (o main.ts/jsx) aggiungi '
              '`import \'./brand/tokens.css\';`.'
        else
          missing(tokens),
        'In index.html: <title>${_xmlAttr(name)}</title>'
            '${links.isEmpty ? '' : ' e ${links.join(' più ')}'}.',
        if (has(tokens))
          'Nello stile usa le variabili CSS --brand-* (var(--brand-primary)…): '
              'mai colori scritti a mano.',
      ];
    case _Stack.svelteKit:
      // No main.tsx, no index.html: the root layout and the page shell.
      final links = iconLinks(
        'static',
        (f) => '%sveltekit.assets%/$f',
        touch: true,
      );
      // SvelteKit's tokens are the Vite generator's file.
      final tokens = identityTokenFiles['vite.tokens']!;
      const createLayout =
          '(se il file manca, crealo: deve rendere la pagina, con <slot /> '
          '(Svelte 4) oppure, con Svelte 5, `let { children } = \$props();` '
          'nel <script> e {@render children()})';
      return [
        if (has(tokens))
          'In src/routes/+layout.svelte, nel <script>, aggiungi '
              '`import \'../brand/tokens.css\';` $createLayout.'
        else
          missing(tokens),
        '${has(tokens) ? 'Nello stesso +layout.svelte' : 'In src/routes/+layout.svelte $createLayout'}: '
            '<svelte:head><title>${_templateText(name)}</title>'
            '</svelte:head>.',
        if (links.isNotEmpty)
          'In src/app.html, nel <head>: ${links.join(' più ')} (al posto dei '
              'link a icone che ci sono già).',
        if (has(tokens))
          'Nello stile usa le variabili CSS --brand-* (var(--brand-primary)…): '
              'mai colori scritti a mano.',
      ];
    case _Stack.next:
      final dir = nextDir;
      if (dir == null) {
        // The Pages Router: the Kit wrote nothing of Next's, and a new
        // src/app could switch the App Router on. The values go in as JS
        // strings: a raw ' in JSX text fails react/no-unescaped-entities,
        // which `next build` lints.
        final app = switch (pagesDir) {
          'pages' => 'In pages/_app.tsx (o .jsx/.js)',
          'src/pages' =>
            'In src/pages/_app.tsx (o .jsx/.js; le pagine sono in '
                'src/pages: non creare una cartella pages/ nella radice, '
                'Next leggerebbe quella)',
          _ =>
            'In pages/_app.tsx o src/pages/_app.tsx (o .jsx/.js), quello che '
                'esiste: se le pagine sono in src/pages, non creare una '
                'cartella pages/ nella radice',
        };
        return [
          '$app, con next/head: <Head><title>{${_js(name)}}</title>'
              '${hasTagline ? '<meta name="description" '
                        'content={${_js(tagline)}} />' : ''}'
              '</Head>. Con il Pages Router il Kit non ha scritto token né '
              'icone per Next: non c\'è altro da collegare.',
        ];
      }
      final tokens = '$dir/brand.css';
      final sheet = styleSheet ?? '$dir/globals.css';
      return [
        if (has(tokens))
          'In $sheet aggiungi `@import "${relativeCssImport(sheet, tokens)}";` '
              '(in cima, dopo `@import "tailwindcss"` se c\'è).'
        else
          missing(tokens),
        'In layout.tsx (la cartella del layout è $dir): '
            '`export const metadata = { title: ${_js(name)}'
            '${hasTagline ? ', description: ${_js(tagline)}' : ''} }`.',
        if (has(tokens))
          'Con Tailwind v3 (tailwind.config.*) metti i colori in '
              'theme.extend.colors come var(--brand-primary)…; con v4 il '
              'blocco @theme è già in brand.css.',
        if (has('$dir/icon.png') || has('$dir/apple-icon.png'))
          'Le icone (icon.png, apple-icon.png) sono la convenzione App '
              'Router: non c\'è nulla da collegare.',
        if (has(tokens))
          'Nello stile usa le variabili --brand-*: mai colori scritti a mano.',
      ];
    case _Stack.astro:
      final tokens = identityTokenFiles['astro.tokens']!;
      final links = iconLinks('public', (f) => '/$f');
      return [
        if (has(tokens))
          'Nel layout (src/layouts/*.astro) importa $tokens'
              '${links.isEmpty ? '' : ' e aggiungi ${links.join(' più ')}'}.'
        else ...[
          missing(tokens),
          if (links.isNotEmpty)
            'Nel layout (src/layouts/*.astro) aggiungi '
                '${links.join(' più ')}.',
        ],
        'Nel layout: <title>${_templateText(name)}</title>'
            '${hasTagline ? ' e <meta name="description" '
                      'content="${_templateText(tagline)}">' : ''}.',
        if (has(tokens))
          'Nello stile usa le variabili --brand-*: mai colori scritti a mano.',
      ];
    case _Stack.staticSite:
      final tokens = identityTokenFiles['static.tokens']!;
      final links = iconLinks('public', (f) => 'public/$f');
      return [
        if (has(tokens))
          'In ogni pagina HTML: <link rel="stylesheet" href="$tokens"> '
              '(il percorso è relativo alla pagina: da una sottocartella è '
              '../css/brand.css).'
        else
          missing(tokens),
        'Nell\'<head>: <title>${_xmlAttr(name)}</title>'
            '${hasTagline ? ' e <meta name="description" '
                      'content="${_xmlAttr(tagline)}">' : ''}.',
        if (links.isNotEmpty)
          'Le icone sono in public/: ${links.join(' più ')} '
              '(${has(tokens) ? 'anche questi percorsi sono' : 'i percorsi sono'} '
              'relativi alla pagina).',
        if (has(tokens))
          'Nello stile usa le variabili --brand-*: mai colori scritti a mano.',
      ];
    case _Stack.wxt:
      final icons = [
        for (final size in const [16, 32, 48, 96, 128])
          if (has('public/icon/$size.png')) size,
      ];
      return [
        'In wxt.config.ts imposta manifest: { name: ${_js(name)}'
            '${hasTagline ? ', description: ${_js(tagline)}' : ''} }.',
        if (icons.isNotEmpty)
          'Le icone sono già in public/icon/: WXT le raccoglie da sé.'
        else
          'Il Kit non ha scritto icone in public/icon/ (serve un logo PNG): '
              'non dare per scontato che ci siano.',
      ];
    case _Stack.fastapi:
      return [
        'Crea l\'app con FastAPI(title=${_dq(name)}'
            '${hasTagline ? ', description=${_dq(tagline)}' : ''}).',
      ];
    case _Stack.goApi:
      return [
        'Metti il nome «$name» e $describe dove il servizio si presenta '
            '(la risposta di /health, o le info della documentazione '
            'OpenAPI se c\'è).',
      ];
    case _Stack.spring:
      return [
        'In src/main/resources/application.properties: '
            'spring.application.name=$name.',
      ];
    case _Stack.axum:
      return ['Stampa all\'avvio un banner con «$name» e $describe.'];
    case _Stack.telegram:
      final png = identity.logo?.png;
      final svg = identity.logo?.svg;
      return [
        'Nel testo del comando /start metti «$name» e $describe.',
        if (png != null)
          'Il logo (.brainiac/$png) lo carichi tu in BotFather → Edit Botpic: '
              'non è nel codice.'
        else if (svg != null)
          'BotFather (Edit Botpic) vuole un\'immagine PNG o JPG: il logo '
              'dell\'identità è solo SVG (.brainiac/$svg), convertilo prima '
              'di caricarlo. Non è nel codice.',
      ];
    case _Stack.pythonCli:
      return [
        'In pyproject.toml: description = ${_dq(tagline.isEmpty ? name : tagline)}.',
        'Nei parser (argparse/click): description= con $describe e il nome '
            '«$name» nell\'aiuto.',
      ];
    case _Stack.pythonLib:
      return [
        'In pyproject.toml: description = ${_dq(tagline.isEmpty ? name : tagline)}.',
      ];
    case _Stack.rustCli:
      return [
        'In Cargo.toml: description = ${_dq(tagline.isEmpty ? name : tagline)}.',
        'Nel parser clap: `about` = $describe e il nome «$name» in '
            '`#[command(name = …)]`.',
      ];
    case _Stack.rustLib:
      return [
        'In Cargo.toml: description = ${_dq(tagline.isEmpty ? name : tagline)}.',
      ];
    case _Stack.bloodCli:
      return [
        'In main.blood: il nome «$name» e $describe nel testo d\'uso, quello '
            'che si legge senza argomenti.',
      ];
    case _Stack.bloodServer:
      return ['In main.blood: $describe nel commento in cima al file.'];
    case _Stack.dartLib:
      return ['In pubspec.yaml: `description:` = $describe.'];
    case _Stack.cmake:
      return [
        'In CMakeLists.txt: project(<nome> DESCRIPTION '
            '${_dq(tagline.isEmpty ? name : tagline)}).',
      ];
    case _Stack.marimo:
      return [
        'Metti «$name» come titolo del notebook e $describe sotto, in una '
            'cella di testo.',
      ];
    case _Stack.blank:
      return [
        'Metti «$name» e $describe dove il progetto si presenta (descrizione '
            'del pacchetto, intestazione, aiuto).',
      ];
  }
}
