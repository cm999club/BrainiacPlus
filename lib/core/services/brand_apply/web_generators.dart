import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' show Color;

import '../../../features/ai_assistant/services/project_identity_service.dart';
import '../../theme/contrast.dart' show onColor;
import '../logo_raster.dart';
import '../project_manifest.dart';
import '../stack_detector.dart';
import 'brand_generator.dart';
import 'next_app_dir.dart';
import 'next_stylesheet.dart';
import 'project_probe.dart';

// ---------------------------------------------------------------------------
// Which projects

/// The recipes and the detected stacks one web generator is for. A project
/// adopted from its stack has the recipe `adopted.<stack id>`, which counts as
/// the stack. A manifest decides on its own: a recipe outside the lists is not
/// rescued by a stack passed alongside it.
class _WebStacks {
  final Set<String> recipes;
  final Set<String> stacks;

  const _WebStacks({required this.recipes, required this.stacks});

  static const String _adopted = 'adopted.';

  bool matches(ProjectManifest? manifest, DetectedStack? stack) {
    if (manifest == null) return stack != null && stacks.contains(stack.id);
    final recipe = manifest.recipe;
    if (recipes.contains(recipe)) return true;
    return recipe.startsWith(_adopted) &&
        stacks.contains(recipe.substring(_adopted.length));
  }
}

const _WebStacks _vite = _WebStacks(
  recipes: {'web.vite-react'},
  stacks: {'node.vite'},
);
const _WebStacks _next = _WebStacks(
  recipes: {'fullstack.next'},
  stacks: {'node.next'},
);
const _WebStacks _astro = _WebStacks(
  recipes: {'site.astro'},
  stacks: {'node.astro'},
);
const _WebStacks _staticSite = _WebStacks(
  recipes: {'site.static', 'site.scroll'},
  stacks: {'web.static'},
);
const _WebStacks _wxt = _WebStacks(recipes: {'extension.wxt'}, stacks: {});

// ---------------------------------------------------------------------------
// Token CSS

/// One colour of the identity under its CSS name. [dark] is set for the roles
/// that change with the scheme.
class _Role {
  final String name;
  final BrandColor light;
  final BrandColor? dark;

  const _Role(this.name, this.light, [this.dark]);
}

/// The roles the identity has, in the order the file lists them.
///
/// The dark values are the identity's own (its `background`, `surface` and
/// `text` pairs): the identity carries both schemes, so there is nothing to
/// derive here, and a colour the Kit made up would not be the user's brand.
/// For the same reason there is no `success` or `danger`: the identity has no
/// such colour, and a green and a red of the Kit's own would be invented
/// brand colours. `on-primary` is computed (white or black, whichever reads on
/// the primary), as it is everywhere the Kit shows one.
List<_Role> _roles(ProjectIdentity id) => [
  _Role('primary', id.primary),
  _Role('on-primary', brandColorFromColor(onColor(id.primary.color))),
  if (id.secondary != null) _Role('secondary', id.secondary!),
  if (id.accent != null) _Role('accent', id.accent!),
  _Role('surface', id.surface.light, id.surface.dark),
  _Role('on-surface', id.text.light, id.text.dark),
  _Role('background', id.background.light, id.background.dark),
];

/// [value] as a single-quoted CSS string.
String _cssString(String value) {
  final escaped = value
      .replaceAll(r'\', r'\\')
      .replaceAll("'", r"\'")
      .replaceAll('\n', r'\A ')
      .replaceAll('\r', r'\D ')
      .replaceAll('\f', r'\C ');
  return "'$escaped'";
}

/// The CSS custom properties of the identity: `--brand-<role>` for each role,
/// `--brand-font-display` / `--brand-font-body` for the fonts that are set.
///
/// `:root` holds the light values, or the dark ones when the project ships
/// dark only. With both schemes, the three roles that change (surface,
/// on-surface, background) are set again in a `prefers-color-scheme: dark`
/// media query and in a `.dark` class, for the projects that switch themes
/// with a class. With [tailwindTheme], `@theme inline` maps each colour to a
/// Tailwind v4 colour utility (`bg-brand-primary`).
///
/// Depends on the identity's colours, schemes and fonts, and on nothing else.
String _tokensCss(ProjectIdentity id, {bool tailwindTheme = false}) {
  final roles = _roles(id);
  final darkOnly = id.schemes == ColorSchemes.dark;
  final b = StringBuffer()
    ..writeln(kitCssHeader)
    ..writeln()
    ..writeln(':root {');
  for (final r in roles) {
    final color = darkOnly ? r.dark ?? r.light : r.light;
    b.writeln('  --brand-${r.name}: ${color.hex};');
  }
  if (id.fonts.display != null) {
    b.writeln('  --brand-font-display: ${_cssString(id.fonts.display!)};');
  }
  if (id.fonts.body != null) {
    b.writeln('  --brand-font-body: ${_cssString(id.fonts.body!)};');
  }
  b.writeln('}');

  if (id.schemes == ColorSchemes.both) {
    final changing = [
      for (final r in roles)
        if (r.dark != null) r,
    ];
    b
      ..writeln()
      ..writeln('@media (prefers-color-scheme: dark) {')
      ..writeln('  :root {');
    for (final r in changing) {
      b.writeln('    --brand-${r.name}: ${r.dark!.hex};');
    }
    b
      ..writeln('  }')
      ..writeln('}')
      ..writeln()
      ..writeln('.dark {');
    for (final r in changing) {
      b.writeln('  --brand-${r.name}: ${r.dark!.hex};');
    }
    b.writeln('}');
  }

  if (tailwindTheme) {
    b
      ..writeln()
      ..writeln('@theme inline {');
    for (final r in roles) {
      b.writeln('  --color-brand-${r.name}: var(--brand-${r.name});');
    }
    b.writeln('}');
  }
  return b.toString();
}

/// The proposal for the Kit-owned text file [path] holding [text], with
/// [notes] before whatever [planOwnedText] has to say about the file.
/// [recorded]: the ledger says the Kit wrote the file before.
KitProposal _ownedTextProposal(
  ProjectProbe probe,
  String path,
  String text, {
  List<String> notes = const [],
  bool recorded = false,
}) {
  final planned = planOwnedText(probe, path, text, recorded: recorded);
  return KitProposal(
    changes: [if (planned.change != null) planned.change!],
    notes: [...notes, if (planned.note != null) planned.note!],
  );
}

/// A tokens generator that writes one CSS file at the path the service gives
/// it (`identityTokenFiles`), the same for every project of its stack.
abstract class _PlainTokensGenerator extends BrandGenerator {
  final _WebStacks _stacks;

  const _PlainTokensGenerator(this._stacks);

  @override
  List<String> get consumes => identityFieldsByGenerator[id]!;

  @override
  bool applies(
    ProjectProbe probe,
    ProjectManifest? manifest,
    DetectedStack? stack,
  ) => _stacks.matches(manifest, stack);

  @override
  Future<KitProposal> plan(GeneratorInputs inputs) async => _ownedTextProposal(
    inputs.probe,
    identityTokenFiles[id]!,
    _tokensCss(inputs.identity),
    recorded: inputs.identity.applied.containsKey(id),
  );
}

/// `src/brand/tokens.css` of a Vite project. The project imports it from its
/// entry (`main.tsx`): that is code of the user's, handed to the agent as a
/// brief.
class ViteTokensGenerator extends _PlainTokensGenerator {
  const ViteTokensGenerator() : super(_vite);

  @override
  String get id => 'vite.tokens';

  @override
  String get label => 'Token CSS Vite';
}

/// `src/styles/brand.css` of an Astro project.
class AstroTokensGenerator extends _PlainTokensGenerator {
  const AstroTokensGenerator() : super(_astro);

  @override
  String get id => 'astro.tokens';

  @override
  String get label => 'Token CSS Astro';
}

/// `css/brand.css` of a plain HTML site.
class StaticTokensGenerator extends _PlainTokensGenerator {
  const StaticTokensGenerator() : super(_staticSite);

  @override
  String get id => 'static.tokens';

  @override
  String get label => 'Token CSS sito statico';
}

// ---------------------------------------------------------------------------
// Next.js

const String _pagesRouterNote =
    'Progetto Next con Pages Router (pages/ e nessuna cartella app/): il Kit '
    'scrive per l\'App Router, non ho generato niente.';

const List<String> _tailwindConfigs = [
  'tailwind.config.ts',
  'tailwind.config.js',
  'tailwind.config.mjs',
  'tailwind.config.cjs',
];

/// `brand.css` of a Next.js App Router project, in the App Router folder
/// (`src/app/`, or `app/` when the project has no `src/`).
///
/// With Tailwind v4 (a stylesheet the root layout imports, `globals.css` when
/// it imports none, has `@import "tailwindcss"`; see [nextStylesheets]) the
/// file ends
/// with an `@theme inline` block that turns each colour into a utility
/// (`bg-brand-primary`). With v3 there is no `@theme`: the colours go in
/// `tailwind.config`'s `theme.extend.colors`, which is the user's code, so a
/// note hands it to the agent.
class NextTokensGenerator extends BrandGenerator {
  const NextTokensGenerator();

  @override
  String get id => 'next.tokens';

  @override
  String get label => 'Token CSS Next.js';

  @override
  List<String> get consumes => identityFieldsByGenerator[id]!;

  @override
  bool applies(
    ProjectProbe probe,
    ProjectManifest? manifest,
    DetectedStack? stack,
  ) => _next.matches(manifest, stack);

  @override
  Future<KitProposal> plan(GeneratorInputs inputs) async {
    final probe = inputs.probe;
    final dir = nextAppDir(probe);
    if (dir == null) return const KitProposal(notes: [_pagesRouterNote]);

    // The sheets the layout imports (else globals.css), the same the agent
    // brief names. One that is there but cannot be read (a link, too big, not
    // text) leaves the Tailwind version unknown unless another sheet is v4:
    // no @theme block, and a note.
    final sheets = nextStylesheets(probe, dir);
    final v4 = sheets.importsTailwindV4;
    final unreadable = v4 || probe.isLink(dir)
        ? const <String>[]
        : sheets.unreadable;

    final notes = <String>[
      if (dir != 'src/app')
        'Il progetto ha la cartella app/ nella radice: brand.css va lì, '
            'accanto a globals.css, e non in src/app/.',
      for (final path in unreadable)
        probe.isLink(path)
            ? '$path è un collegamento simbolico: non lo leggo, quindi '
                  'non so se usa Tailwind v4 e non scrivo il blocco @theme.'
            : '$path non si legge come testo: non so se usa Tailwind '
                  'v4 e non scrivo il blocco @theme.',
      if (!v4 && unreadable.isEmpty && _tailwindConfigs.any(probe.exists))
        'Tailwind v3 (tailwind.config.*, nessun @import "tailwindcss" in '
            '${sheets.primary}): brand.css ha le variabili senza il blocco '
            '@theme. I colori brand vanno in theme.extend.colors come '
            'var(--brand-…), a cura dell\'agente.',
    ];
    return _ownedTextProposal(
      probe,
      '$dir/brand.css',
      _tokensCss(inputs.identity, tailwindTheme: v4),
      notes: notes,
      recorded: inputs.identity.applied.containsKey(id),
    );
  }
}

// ---------------------------------------------------------------------------
// Icons

/// The icons a generator proposes, collected: a path that is, or sits under,
/// a symbolic link is not the Kit's to touch (one note for the link, nothing
/// proposed under it), and every binary change says whether its file was
/// there when it was planned, which the writer holds the disk to.
class _IconPlanner {
  final ProjectProbe probe;
  final List<FileChange> changes = [];
  final Set<String> _linkNotes = {};

  _IconPlanner(this.probe);

  List<String> get linkNotes => _linkNotes.toList();

  bool usable(String path) {
    final note = linkNote(probe, path);
    if (note != null) _linkNotes.add(note);
    return note == null;
  }

  /// [logo] at [side]×[side] pixels, as the PNG at [path]. True when proposed.
  Future<bool> png(String path, RasterLogo logo, int side) async {
    if (!usable(path)) return false;
    changes.add(
      FileChange.bytes(
        path,
        await LogoRaster.resized(logo, side),
        existed: probe.exists(path),
      ),
    );
    return true;
  }

  /// [logo] on a [side]×[side] square of [background], at [path]: an opaque
  /// icon, for the places that paint transparency black. True when proposed.
  Future<bool> padded(
    String path,
    RasterLogo logo,
    int side,
    Color background,
  ) async {
    if (!usable(path)) return false;
    changes.add(
      FileChange.bytes(
        path,
        await LogoRaster.padded(logo, side, background),
        existed: probe.exists(path),
      ),
    );
    return true;
  }

  /// The file at [path] holding exactly [bytes].
  bool copy(String path, Uint8List bytes) {
    if (!usable(path)) return false;
    changes.add(FileChange.bytes(path, bytes, existed: probe.exists(path)));
    return true;
  }

  /// The icons of [paths] still on disk — regular files, not folders, not
  /// links — offered for deletion as suggestions ([FileChange.suggested]):
  /// what the Kit made from a PNG logo the identity no longer has. Only
  /// when [recorded] (the ledger says the Kit applied this generator):
  /// otherwise the files were never the Kit's. Returns a note naming them,
  /// or null when there are none.
  String? leftovers(Iterable<String> paths, {required bool recorded}) {
    if (!recorded) return null;
    final gone = [
      for (final path in paths)
        if (probe.exists(path) && !probe.isDirectory(path) && usable(path))
          path,
    ];
    for (final path in gone) {
      changes.add(FileChange.delete(path, suggested: true));
    }
    return gone.isEmpty
        ? null
        : 'Senza un logo PNG, le icone trovate in ${gone.join(', ')} (fatte '
              'dal Kit o tue) sono proposte in cancellazione, senza spunta: '
              'spuntale per toglierle, lasciale per tenerle.';
  }
}

/// The logo as the PNG at each path of [sizes] (path to side in pixels).
/// Without a PNG logo nothing is written, a note says why, and the icons the
/// generator [id] made before are offered for deletion
/// ([_IconPlanner.leftovers]).
Future<KitProposal> _planPngIcons(
  String id,
  GeneratorInputs inputs,
  Map<String, int> sizes,
) async {
  final logo = inputs.logo;
  final planner = _IconPlanner(inputs.probe);
  if (logo == null) {
    final left = planner.leftovers(
      sizes.keys,
      recorded: inputs.identity.applied.containsKey(id),
    );
    return KitProposal(
      changes: planner.changes,
      notes: [noPngLogoNote, ?left, ...planner.linkNotes],
    );
  }
  for (final entry in sizes.entries) {
    await planner.png(entry.key, logo, entry.value);
  }
  return KitProposal(changes: planner.changes, notes: planner.linkNotes);
}

/// The identity's SVG logo as the file [dest], byte for byte, when the
/// identity has one. A note says so when it cannot be read.
///
/// The SVG is never parsed, put into any text file, nor referenced by what
/// the Kit writes (the `<link>` in `index.html` is the user's code, for the
/// agent). Its bytes are copied as they are — any encoding, a byte order
/// mark included — up to the import's own cap (4 MB).
///
/// Without an SVG in the identity, a `favicon.svg` still at [dest] may be what
/// an earlier Applica copied from a logo the identity no longer has: when
/// the ledger has an entry for the icons generator [id] (the Kit applied it
/// at least once) it is proposed for deletion, with a note that does not
/// claim where the file came from. Never applied, the file is the project's
/// own (`create astro` ships one) and is left alone. The review starts that
/// row unticked and a kept file holds nothing in the ledger.
void _copySvg(
  String id,
  GeneratorInputs inputs,
  _IconPlanner planner,
  String dest,
  List<String> notes,
) {
  final probe = inputs.probe;
  final svg = inputs.identity.logo?.svg;
  if (svg == null) {
    // Only a regular file: not a folder, not a link (which gets its note).
    if (inputs.identity.applied.containsKey(id) &&
        probe.exists(dest) &&
        !probe.isDirectory(dest) &&
        planner.usable(dest)) {
      planner.changes.add(FileChange.delete(dest, suggested: true));
      notes.add(
        'L\'identità non ha un logo SVG: se $dest è il favicon di un logo '
        'tolto, spuntalo per cancellarlo; se è tuo, lascialo.',
      );
    }
    return;
  }
  final source = '.brainiac/$svg';
  final bytes = probe.readBytes(source);
  if (bytes == null) {
    notes.add(
      '$source non si legge (collegamento simbolico, o oltre '
      '${ProjectProbe.maxBinaryBytes ~/ (1024 * 1024)} MB): $dest non '
      'generato.',
    );
    return;
  }
  planner.copy(dest, bytes);
}

/// The icons of a site that serves a folder of static files ([folder]): the
/// 32 px favicon, and `favicon.svg` when the identity has an SVG logo. With
/// [touchIcons] also the Apple touch icon (180, on the primary: iOS paints
/// transparency black) and a 512 px icon.
///
/// A missing PNG logo skips the PNGs and says so — and offers for deletion
/// those the generator [id] made before ([_IconPlanner.leftovers]); the SVG
/// copy does not need it. The PNGs are scaled to fit and centred, the
/// margins transparent.
Future<KitProposal> _planBrowserIcons(
  String id,
  GeneratorInputs inputs, {
  required String folder,
  bool touchIcons = false,
  List<String> notes = const [],
}) async {
  final logo = inputs.logo;
  final planner = _IconPlanner(inputs.probe);
  final out = [...notes];
  if (logo == null) {
    out.add(noPngLogoNote);
    final left = planner.leftovers([
      '$folder/favicon.png',
      if (touchIcons) ...[
        '$folder/apple-touch-icon.png',
        '$folder/icon-512.png',
      ],
    ], recorded: inputs.identity.applied.containsKey(id));
    if (left != null) out.add(left);
  } else {
    await planner.png('$folder/favicon.png', logo, 32);
    if (touchIcons) {
      await planner.padded(
        '$folder/apple-touch-icon.png',
        logo,
        180,
        inputs.identity.primary.color,
      );
      await planner.png('$folder/icon-512.png', logo, 512);
    }
  }
  _copySvg(id, inputs, planner, '$folder/favicon.svg', out);
  return KitProposal(
    changes: planner.changes,
    notes: [...out, ...planner.linkNotes],
  );
}

/// SvelteKit is a Vite project (`node.vite`) that serves `static/`. It is
/// told the way the stack detector tells it: `@sveltejs/kit` among the
/// `dependencies` or `devDependencies` of `package.json`. A `svelte.config.js`
/// is not the sign — create-vite's plain Svelte templates ship one and serve
/// `public/` — so it is not looked at. A `package.json` that is missing,
/// unreadable or not a JSON object with those maps is not SvelteKit.
bool _isSvelteKit(ProjectProbe probe) {
  var text = probe.read('package.json');
  if (text == null) return false;
  if (text.startsWith(utf8Bom)) text = text.substring(1);
  try {
    final json = jsonDecode(text);
    if (json is! Map<String, dynamic>) return false;
    return const ['dependencies', 'devDependencies'].any((section) {
      final deps = json[section];
      return deps is Map<String, dynamic> && deps.containsKey('@sveltejs/kit');
    });
  } on FormatException {
    return false;
  }
}

/// What the Vite icons generator says of a SvelteKit project; the agent's
/// brief reads it as the sign of one, for the project with no icon to write.
const String svelteKitIconsNote =
    'Progetto SvelteKit (@sveltejs/kit in package.json): serve static/ e '
    'non public/, quindi le icone vanno in static/.';

/// The favicon, the Apple touch icon and a 512 px icon in the `public/`
/// folder of a Vite project, and `favicon.svg` when the identity has an SVG
/// logo (see [_planBrowserIcons]). A SvelteKit project (`@sveltejs/kit` in
/// `package.json`) serves `static/` instead, and gets its icons there, with a
/// note.
class ViteIconsGenerator extends BrandGenerator {
  const ViteIconsGenerator();

  @override
  String get id => 'vite.icons';

  @override
  String get label => 'Icone Vite';

  @override
  List<String> get consumes => identityFieldsByGenerator[id]!;

  @override
  bool applies(
    ProjectProbe probe,
    ProjectManifest? manifest,
    DetectedStack? stack,
  ) => _vite.matches(manifest, stack);

  @override
  Future<KitProposal> plan(GeneratorInputs inputs) {
    final svelte = _isSvelteKit(inputs.probe);
    return _planBrowserIcons(
      id,
      inputs,
      folder: svelte ? 'static' : 'public',
      touchIcons: true,
      notes: [if (svelte) svelteKitIconsNote],
    );
  }
}

/// `public/favicon.png` (32) and `public/favicon.svg` of an Astro project,
/// which serves `public/` as it is.
class AstroIconsGenerator extends BrandGenerator {
  const AstroIconsGenerator();

  @override
  String get id => 'astro.icons';

  @override
  String get label => 'Icone Astro';

  @override
  List<String> get consumes => identityFieldsByGenerator[id]!;

  @override
  bool applies(
    ProjectProbe probe,
    ProjectManifest? manifest,
    DetectedStack? stack,
  ) => _astro.matches(manifest, stack);

  @override
  Future<KitProposal> plan(GeneratorInputs inputs) =>
      _planBrowserIcons(id, inputs, folder: 'public');
}

/// `public/favicon.png` (32) and `public/favicon.svg` of a plain HTML site.
class StaticIconsGenerator extends BrandGenerator {
  const StaticIconsGenerator();

  @override
  String get id => 'static.icons';

  @override
  String get label => 'Icone sito statico';

  @override
  List<String> get consumes => identityFieldsByGenerator[id]!;

  @override
  bool applies(
    ProjectProbe probe,
    ProjectManifest? manifest,
    DetectedStack? stack,
  ) => _staticSite.matches(manifest, stack);

  @override
  Future<KitProposal> plan(GeneratorInputs inputs) =>
      _planBrowserIcons(id, inputs, folder: 'public');
}

/// `icon.png` (512) and `apple-icon.png` (180, on the primary: iOS paints
/// transparency black) in the App Router folder of a Next.js project: the
/// file conventions Next turns into the icon `<link>`s, so `layout.tsx` stays
/// the user's.
///
/// A `favicon.ico` in that folder is proposed for deletion, because Next
/// serves it next to `icon.png` and many browsers still pick the `.ico`; the
/// deletion is a row of the review like the others, and is only proposed
/// together with the new icon.
class NextIconsGenerator extends BrandGenerator {
  const NextIconsGenerator();

  @override
  String get id => 'next.icons';

  @override
  String get label => 'Icone Next.js';

  @override
  List<String> get consumes => identityFieldsByGenerator[id]!;

  @override
  bool applies(
    ProjectProbe probe,
    ProjectManifest? manifest,
    DetectedStack? stack,
  ) => _next.matches(manifest, stack);

  @override
  Future<KitProposal> plan(GeneratorInputs inputs) async {
    final probe = inputs.probe;
    final dir = nextAppDir(probe);
    if (dir == null) return const KitProposal(notes: [_pagesRouterNote]);
    final logo = inputs.logo;
    final planner = _IconPlanner(probe);
    if (logo == null) {
      final left = planner.leftovers([
        '$dir/icon.png',
        '$dir/apple-icon.png',
      ], recorded: inputs.identity.applied.containsKey(id));
      return KitProposal(
        changes: planner.changes,
        notes: [noPngLogoNote, ?left, ...planner.linkNotes],
      );
    }

    final notes = <String>[];
    final wroteIcon = await planner.png('$dir/icon.png', logo, 512);
    await planner.padded(
      '$dir/apple-icon.png',
      logo,
      180,
      inputs.identity.primary.color,
    );

    // Only a regular file is proposed for deletion: not a folder, not a link.
    final ico = '$dir/favicon.ico';
    if (wroteIcon &&
        probe.exists(ico) &&
        !probe.isDirectory(ico) &&
        planner.usable(ico)) {
      planner.changes.add(FileChange.delete(ico));
      notes.add(
        '$ico: con icon.png accanto Next serve entrambe le icone e molti '
        'browser scelgono ancora l\'.ico, così il logo non si vedrebbe. '
        'Proposto in cancellazione: togli la spunta per tenerlo.',
      );
    }
    return KitProposal(
      changes: planner.changes,
      notes: [...notes, ...planner.linkNotes],
    );
  }
}

/// `public/icon/{16,32,48,96,128}.png` of a WXT extension: the folder and
/// the file names WXT collects into the manifest's `icons` by itself, so
/// `wxt.config.ts` stays the user's.
class WxtIconsGenerator extends BrandGenerator {
  const WxtIconsGenerator();

  @override
  String get id => 'wxt.icons';

  @override
  String get label => 'Icone estensione WXT';

  @override
  List<String> get consumes => identityFieldsByGenerator[id]!;

  @override
  bool applies(
    ProjectProbe probe,
    ProjectManifest? manifest,
    DetectedStack? stack,
  ) => _wxt.matches(manifest, stack);

  @override
  Future<KitProposal> plan(GeneratorInputs inputs) =>
      _planPngIcons(id, inputs, {
        for (final size in const [16, 32, 48, 96, 128])
          'public/icon/$size.png': size,
      });
}
