/// «Progetto creativo» (spec 2026-11-05, D8): files only, no toolchain,
/// except `creative.video` and `creative.3d`, which have a flow to run
/// (spec 2026-12-24).
/// Each recipe names the ArtCraft apps it is made with; the creation
/// links them in `.brainiac/craft.json`, and the files give every app a
/// folder for its sources and one shared folder for what is finished.
library;

import '../services/project_kind.dart';
import 'app_type.dart';
import 'recipe.dart';
import 'sculta3d_files.dart';

const _agentNotes =
    'Progetto creativo: i file sorgente stanno in assets/<app>/, i file '
    'finiti in exports/. Lavora con le app collegate (strumenti '
    'mcp__<app>__*), percorsi assoluti dentro il progetto.';

const _suggestions = [
  'Scrivi il brief con me',
  'Apri le app del progetto',
  'Prepara la prima bozza',
];

const _emptyBrief = '# Brief\n\nCosa deve venire fuori, per chi, entro quando.';

Recipe _creative({
  required String id,
  required String label,
  required String blurb,
  required List<String> apps,
  bool recommended = false,
}) => Recipe(
  id: id,
  type: AppType.creative,
  kind: ProjectKind.generic,
  label: label,
  blurb: blurb,
  recommended: recommended,
  verified: true,
  shape: RunShape.none,
  craftApps: apps,
  agentNotes: _agentNotes,
  suggestions: _suggestions,
  // The folders follow the apps chosen (the wizard's ticks, the chat's
  // `apps`), not the preset: the notes promise assets/<app>/ for each.
  files: (c) => _creativeFiles(c, label: label, apps: c.craftApps ?? apps),
);

/// The creative recipes, the recommended one first.
final List<Recipe> creativeRecipes = List.unmodifiable([
  _creative(
    id: 'creative.brand',
    label: 'Identità visiva',
    blurb: 'Logo, colori e materiali: vettoriale, foto e impaginazione.',
    apps: const ['vectorcraft', 'photocraft', 'designcraft'],
    recommended: true,
  ),
  _video,
  _creative(
    id: 'creative.photo',
    label: 'Fotografia',
    blurb: 'Sviluppo dei RAW e ritocco delle foto.',
    apps: const ['lightcraft', 'photocraft'],
  ),
  _creative(
    id: 'creative.docs',
    label: 'Documenti e presentazioni',
    blurb: 'Testi, slide, PDF e tabelle.',
    apps: const ['wordcraft', 'deckcraft', 'pdfcraft', 'gridcraft'],
  ),
  _creative(
    id: 'creative.cad',
    label: 'Disegno tecnico',
    blurb: 'Piante, pezzi e disegni quotati.',
    apps: const ['cadcraft'],
  ),
  _sculta3d,
  _creative(
    id: 'creative.custom',
    label: 'Scegli tu le app',
    blurb: 'Le cartelle del progetto creativo: le app le scegli tu.',
    apps: const [],
  ),
]);

const _videoApps = ['filmcraft', 'soundcraft', 'effectcraft'];

/// A video starts from the 3D flow (the user's choice, 2026-12-25): real
/// models, rendered on this computer, then the apps for editing and audio.
/// Node is not in [requires] and nothing runs at creation: the phone makes
/// this one too, and footage alone needs neither Node nor Blender.
final Recipe _video = Recipe(
  id: 'creative.video',
  type: AppType.creative,
  kind: ProjectKind.generic,
  label: 'Video',
  blurb: 'Scene 3D rese sul tuo computer, poi montaggio, audio ed effetti.',
  verified: true,
  shape: RunShape.oneShot,
  craftApps: _videoApps,
  run: 'node flusso3d.mjs video',
  build: 'node flusso3d.mjs modella',
  verify: 'node flusso3d.mjs verifica',
  agentNotes:
      'Progetto video. Di serie le scene sono in vero 3D, rese su questo '
      'computer con `node flusso3d.mjs` (modella, prova, render, video): '
      'prima di lavorare leggi la skill «3d». Montaggio, audio ed effetti '
      'con le app collegate (strumenti mcp__<app>__*), percorsi assoluti: i '
      'loro file sorgente stanno in assets/<app>/, i file finiti in '
      'exports/. Se la persona porta un girato, o chiede un altro modo, il '
      '3D non serve. Guarda sempre un fotogramma di prova prima di rendere '
      'il video.',
  suggestions: const [
    'Scrivi il brief con me',
    'Prepara la prima scena in 3D',
    'Rendi un fotogramma di prova',
  ],
  files: (c) {
    final files = _creativeFiles(
      c,
      label: 'Video',
      apps: c.craftApps ?? _videoApps,
    );
    return {
      ...files,
      'README.md': '${files['README.md']}\n$_flowReadme',
      ..._flowFiles,
    };
  },
);

/// The flow itself, the same in every project that has it.
final Map<String, String> _flowFiles = {
  'modelli/scena.sculta': scultaScene,
  'regia/regia.py': scultaDirection,
  'regia/monta.py': scultaAssemble,
  'flusso3d.mjs': scultaRunner,
  '.brainiac/skills/3d.md': scultaSkill,
  '.gitignore': 'build/\n__pycache__/\n*.tmp\n.~lock*\n',
};

const _flowReadme =
    '## Le scene in 3D\n\n'
    '- `modelli/scena.sculta`: la forma, un pezzo per nome.\n'
    '- `regia/regia.py`: materiali, luci, movimento, effetti, camera.\n'
    '- `exports/`: anteprima, prova, video e scheda della resa.\n\n'
    '```\nnode flusso3d.mjs prova\nnode flusso3d.mjs video\n```\n\n'
    'Servono Node 18 e, per rendere, Blender 4.2 o più nuovo. Sculta è un '
    'programma a parte (GPL-3.0-or-later) che arriva da npm.\n';

/// Sculta for the shape, Blender for the rest. Blender is not in [requires]:
/// the project is made and modelled without it, and the runner says how to
/// get it when a frame has to be rendered.
final Recipe _sculta3d = Recipe(
  id: 'creative.3d',
  type: AppType.creative,
  kind: ProjectKind.generic,
  label: '3D con Sculta e Blender',
  blurb: 'Forma in Sculta; materiali, luce, animazione ed effetti in Blender.',
  verified: true,
  shape: RunShape.oneShot,
  requires: const [ToolReq('node', min: '18.0')],
  steps: const [
    // Fetches the pinned package once, so the check and the first model
    // start at once and the network use is said in the summary.
    RecipeStep(
      ['npx', scultaPackage, '--version'],
      cwd: StepCwd.dir,
      network: true,
    ),
  ],
  run: 'node flusso3d.mjs video',
  build: 'node flusso3d.mjs modella',
  verify: 'node flusso3d.mjs verifica',
  agentNotes:
      'Progetto 3D: Sculta fa solo la forma (modelli/scena.sculta), Blender '
      'materiali, luce, animazione, effetti e resa (regia/regia.py). Tutto '
      'passa da `node flusso3d.mjs` (modella, prova, render, video). Prima di '
      'lavorare leggi la skill «3d»: il flusso e le dieci impostazioni da '
      'valutare a ogni resa. Guarda sempre un fotogramma di prova prima di '
      'rendere il video.',
  suggestions: const [
    'Modella con me il primo oggetto',
    'Rendi un fotogramma di prova',
    'Anima la camera attorno al soggetto',
  ],
  files: (c) => {
    'README.md':
        '# ${c.name}\n\n'
        '3D con Sculta (la forma) e Blender (tutto il resto).\n\n'
        '- `brief.md`: cosa deve venire fuori.\n\n'
        '$_flowReadme',
    'brief.md': _brief(c),
    ..._flowFiles,
    for (final app in c.craftApps ?? const <String>[])
      'assets/$app/.gitkeep': '',
    'exports/.gitkeep': '',
  },
);

String _brief(RecipeContext c) {
  final written = c.brief?.trim() ?? '';
  if (written.isNotEmpty) return '$written\n';
  final desc = c.description.trim();
  return '${desc.isEmpty ? _emptyBrief : desc}\n';
}

Map<String, String> _creativeFiles(
  RecipeContext c, {
  required String label,
  required List<String> apps,
}) {
  final what = c.made ?? label;
  return {
    'README.md':
        '# ${c.name}\n\n'
        '${apps.isEmpty ? '$what.' : '$what, fatto con ${apps.map((a) => '`$a`').join(', ')}.'}\n\n'
        '- `brief.md`: cosa deve venire fuori.\n'
        '- `assets/<app>/`: i file sorgente di ogni app.\n'
        '- `exports/`: i file finiti.\n',
    'brief.md': _brief(c),
    for (final app in apps) 'assets/$app/.gitkeep': '',
    'exports/.gitkeep': '',
    '.gitignore': '*.tmp\n.~lock*\n',
  };
}
