/// The team a project starts with, by what it is: a web app gets who writes
/// TypeScript, who cares for the screens and who tests; a reel gets script,
/// graphics, editing and a final check. The user asked on 2026-12-26 that
/// every new project have its specialists at once, without opening a panel.
///
/// Small on purpose: the GPU runs one inference at a time, so members work
/// in turns, and every name is one more line in the planner's prompt. The
/// generalist is always there and is never listed. Pure Dart.
library;

import '../../../core/services/project_kind.dart';
import 'plus_assistants.dart';
import 'project_agent.dart';
import 'team_roles.dart';

/// The most members a ready-made squad has.
const kMaxSquad = 4;

const _video = ['sceneggiatura', 'grafica', 'montaggio', 'controllo-finale'];
const _graphics = ['testi', 'grafica', 'controllo-finale'];
const _solid = ['modellazione-3d', 'controllo-finale'];
const _library = ['tester', 'documentazione'];
const _server = ['sicurezza', 'tester'];

/// By `ProjectOutcome` id: only where what is made says more than the recipe
/// it is made with (`creative.docs` is a deck, a quote or an article).
const Map<String, List<String>> kSquadByOutcome = {
  'reel': _video,
  'spot': _video,
  'tutorial': ['sceneggiatura', 'montaggio', 'audio', 'controllo-finale'],
  'vlog': ['sceneggiatura', 'montaggio', 'audio', 'controllo-finale'],
  'post': _graphics,
  'logo': ['ricerca', 'grafica', 'controllo-finale'],
  'social-kit': _graphics,
  'launch': _graphics,
  'poster': _graphics,
  'shoot': ['fotografia', 'controllo-finale'],
  'product': ['fotografia', 'testi', 'controllo-finale'],
  'free': _graphics,
  'podcast': ['sceneggiatura', 'audio', 'controllo-finale'],
  'music': ['testi', 'audio', 'controllo-finale'],
  'deck': ['ricerca', 'testi', 'grafica', 'controllo-finale'],
  'report': ['ricerca', 'testi', 'controllo-finale'],
  'quote': ['testi', 'grafica', 'controllo-finale'],
  'article': ['ricerca', 'testi', 'controllo-finale'],
  'scene-3d': _solid,
  'floor-plan': _solid,
  'part': _solid,
};

/// By recipe id, builders first: every recipe has a line (guarded by
/// `project_squad_test.dart`), so a new stack never starts without a team.
const Map<String, List<String>> kSquadByRecipe = {
  'mobile.flutter': ['dart-e-flutter', 'interfaccia', 'tester'],
  'desktop.flutter': ['dart-e-flutter', 'interfaccia', 'tester'],
  'game.flame': ['game-design', 'dart-e-flutter', 'tester'],
  'library.dart': ['dart-e-flutter', ..._library],
  'web.vite-react': ['typescript-plus', 'interfaccia', 'tester'],
  'fullstack.next': ['typescript-plus', 'interfaccia', 'sicurezza', 'tester'],
  'site.static': ['testi', 'interfaccia', 'revisore'],
  'site.scroll': ['testi', 'interfaccia', 'revisore'],
  'site.astro': ['testi', 'typescript-plus', 'interfaccia', 'revisore'],
  'extension.wxt': ['typescript-plus', 'interfaccia', 'sicurezza', 'tester'],
  'bot.telegram': ['typescript-plus', 'testi', ..._server],
  'api.fastapi': ['python-plus', ..._server],
  'api.go': ['go-plus', ..._server],
  'api.axum': ['rust-plus', ..._server],
  'api.spring-boot': ['java-plus', ..._server],
  'cli.python': ['python-plus', ..._library],
  'cli.rust': ['rust-plus', ..._library],
  'cli.blood': _library,
  'cli.blood-mcp': _library,
  'api.blood': _server,
  'library.python': ['python-plus', ..._library],
  'library.rust': ['rust-plus', ..._library],
  'native.cmake': ['cpp-plus', 'tester', 'revisore'],
  'data.marimo': ['ricerca', 'python-plus', 'revisore'],
  'creative.video': _video,
  'creative.brand': _graphics,
  'creative.photo': ['fotografia', 'controllo-finale'],
  'creative.docs': ['ricerca', 'testi', 'controllo-finale'],
  'creative.3d': _solid,
  'creative.cad': _solid,
  'creative.custom': _graphics,
  'other.blank': kSquadFallback,
};

/// For a folder that says nothing about itself.
const kSquadFallback = ['revisore', 'tester'];

/// The squad of a project made as [outcome] with [recipe]; null when
/// neither is one the catalogue knows.
List<String>? squadFor({String? recipe, String? outcome}) =>
    kSquadByOutcome[outcome] ?? kSquadByRecipe[recipe];

/// The squad of a project already there: what its manifest says it was made
/// as, or what its folder shows — [kind] and the [names] in its top folder.
List<String> squadForProject({
  String? recipe,
  String? outcome,
  ProjectKind? kind,
  Set<String> names = const {},
}) {
  final known = squadFor(recipe: recipe, outcome: outcome);
  // «Vuoto» only says how it began: by now the folder may say more.
  if (known != null && recipe != 'other.blank') return known;
  if (kind == ProjectKind.flutter) return kSquadByRecipe['mobile.flutter']!;
  if (kind == ProjectKind.dart) return kSquadByRecipe['library.dart']!;
  if (kind == ProjectKind.web) return kSquadByRecipe['site.static']!;
  final languages = [for (final a in recommendedPlusAssistants(names)) a.id];
  if (languages.isEmpty) languages.addAll([?_languageOf[kind]]);
  // TypeScript's own file says which of the two a package.json is about, and
  // C's marks (a Makefile, a CMakeLists.txt) belong to other languages too.
  if (languages.contains('typescript-plus')) {
    languages.remove('javascript-plus');
  }
  if (languages.length > 1) languages.remove('c-plus');
  // A page is something to look at: who cares for the screens comes before
  // who reads the changes again.
  if (names.any(_pageFile.hasMatch)) {
    return [...languages.take(2), 'interfaccia', 'tester'];
  }
  return [
    ...languages.take(kMaxSquad - kSquadFallback.length),
    ...kSquadFallback,
  ];
}

/// The language of a folder that is of a kind and has no file to say more.
const _languageOf = {
  ProjectKind.node: 'javascript-plus',
  ProjectKind.python: 'python-plus',
  ProjectKind.java: 'java-plus',
  ProjectKind.cpp: 'cpp-plus',
  ProjectKind.go: 'go-plus',
  ProjectKind.rust: 'rust-plus',
};

/// The files that say a project has pages: its bundler's or framework's
/// configuration, or a page in the top folder.
final _pageFile = RegExp(
  r'^(index\.html|angular\.json|'
  r'(vite|next|nuxt|astro|svelte|remix|wxt)\.config\.\w+)$',
);

/// The ready-made member with [id] (a specialist or a language assistant),
/// or null.
ProjectAgent? readyAgentFor(String id) =>
    teamRoleFor(id)?.toProjectAgent() ?? plusAssistantFor(id)?.toProjectAgent();
