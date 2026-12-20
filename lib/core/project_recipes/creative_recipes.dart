/// «Progetto creativo» (spec 2026-11-05, D8): files only, no toolchain.
/// Each recipe names the ArtCraft apps it is made with; the creation
/// links them in `.brainiac/craft.json`, and the files give every app a
/// folder for its sources and one shared folder for what is finished.
library;

import '../services/project_kind.dart';
import 'app_type.dart';
import 'recipe.dart';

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

/// The six creative recipes, the recommended one first.
final List<Recipe> creativeRecipes = List.unmodifiable([
  _creative(
    id: 'creative.brand',
    label: 'Identità visiva',
    blurb: 'Logo, colori e materiali: vettoriale, foto e impaginazione.',
    apps: const ['vectorcraft', 'photocraft', 'designcraft'],
    recommended: true,
  ),
  _creative(
    id: 'creative.video',
    label: 'Video',
    blurb: 'Montaggio, audio ed effetti per un video.',
    apps: const ['filmcraft', 'soundcraft', 'effectcraft'],
  ),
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
  _creative(
    id: 'creative.custom',
    label: 'Scegli tu le app',
    blurb: 'Le cartelle del progetto creativo: le app le scegli tu.',
    apps: const [],
  ),
]);

Map<String, String> _creativeFiles(
  RecipeContext c, {
  required String label,
  required List<String> apps,
}) {
  final desc = c.description.trim();
  return {
    'README.md':
        '# ${c.name}\n\n'
        '${apps.isEmpty ? '$label.' : '$label, fatto con ${apps.map((a) => '`$a`').join(', ')}.'}\n\n'
        '- `brief.md`: cosa deve venire fuori.\n'
        '- `assets/<app>/`: i file sorgente di ogni app.\n'
        '- `exports/`: i file finiti.\n',
    'brief.md': '${desc.isEmpty ? _emptyBrief : desc}\n',
    for (final app in apps) 'assets/$app/.gitkeep': '',
    'exports/.gitkeep': '',
    '.gitignore': '*.tmp\n.~lock*\n',
  };
}
