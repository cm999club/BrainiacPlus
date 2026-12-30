// Pure Dart: every program of others BrainiacPlus runs, what it serves and
// how the app finds it. How each one is installed on Linux, macOS and
// Windows is `kInstallables`; the page is «Dipendenze» in Connessioni, and
// docs/DIPENDENZE.md is written from here (`dart run tool/dependency_map.dart
// --write`).

import 'host_os_kind.dart';
import 'system_install.dart';

/// Where a program stands on the page.
enum DependencyGroup { base, ai, tools, media, code, phone }

/// One program of others.
class Dependency {
  const Dependency(
    this.id,
    this.group,
    this.serves, {
    this.programs = const [],
    this.macApp,
    this.basic = false,
  });

  /// Its id in `kInstallables`.
  final String id;
  final DependencyGroup group;

  /// What it is for, in Italian: the words of the document. The page has
  /// them in five languages (`dependencyUse`).
  final String serves;

  /// The commands that say it is here: one is enough.
  final List<String> programs;

  /// The app in /Applications, for what a Mac has as an app.
  final String? macApp;

  /// What most of BrainiacPlus stands on: «Installa i consigliati».
  final bool basic;

  String get name => kInstallables[id]!.name;

  /// Null where this system does without it, or brings it itself.
  InstallRecipe? on(HostOs os) => kInstallables[id]!.on(os);
}

const kDependencies = <Dependency>[
  Dependency(
    'git',
    DependencyGroup.base,
    'Cronologia dei progetti, thread, GitHub e GitLab; su Windows porta anche '
        'Bash.',
    programs: ['git'],
    basic: true,
  ),
  Dependency(
    'gh',
    DependencyGroup.base,
    'Pubblicare su GitHub e aprire le pull request.',
    programs: ['gh'],
  ),
  Dependency(
    'curl',
    DependencyGroup.base,
    'Scaricamenti dei progetti nuovi e delle verifiche.',
    programs: ['curl'],
    basic: true,
  ),
  Dependency(
    'unzip',
    DependencyGroup.base,
    'Aprire gli archivi, anche quelli di Flutter.',
    programs: ['unzip'],
  ),
  Dependency(
    'bubblewrap',
    DependencyGroup.base,
    'Il recinto dei comandi dell\'agente.',
    programs: ['bwrap'],
    basic: true,
  ),
  Dependency(
    'openssl',
    DependencyGroup.base,
    'Il certificato con cui il telefono riconosce questo computer.',
    programs: ['openssl'],
  ),
  Dependency(
    'age',
    DependencyGroup.base,
    'La copia cifrata delle variabili d\'ambiente.',
    programs: ['age'],
  ),
  Dependency(
    'ollama',
    DependencyGroup.ai,
    'Il motore AI più semplice, con i suoi modelli.',
    programs: ['ollama'],
    macApp: 'Ollama.app',
  ),
  Dependency(
    'llamacpp',
    DependencyGroup.ai,
    'Il motore AI per i file GGUF, come Qwen.',
    programs: ['llama-server'],
  ),
  Dependency(
    'mlx',
    DependencyGroup.ai,
    'Il motore AI dei Mac con Apple Silicon.',
    programs: ['mlx_lm.server'],
  ),
  Dependency(
    'lmstudio',
    DependencyGroup.ai,
    'Un motore AI con la sua finestra.',
    programs: ['lms', 'lm-studio'],
    macApp: 'LM Studio.app',
  ),
  Dependency(
    'docker',
    DependencyGroup.ai,
    'I servizi in contenitore: ricerca web, n8n, WhatsApp, SEO e, su Linux, '
        'ComfyUI.',
    programs: ['docker'],
    macApp: 'Docker.app',
  ),
  Dependency(
    'node',
    DependencyGroup.tools,
    'La maggior parte dei server MCP, il browser dell\'agente, i siti web.',
    programs: ['npx'],
    basic: true,
  ),
  Dependency(
    'uv',
    DependencyGroup.tools,
    'I server MCP in Python, Google Workspace, i progetti Python.',
    programs: ['uvx'],
    basic: true,
  ),
  Dependency(
    'python3',
    DependencyGroup.tools,
    'Crawl4AI, Lophius, Heretic, DS4 e gli script.',
    programs: ['python3'],
  ),
  Dependency(
    'chrome',
    DependencyGroup.tools,
    'Il browser che l\'agente guida.',
    programs: ['google-chrome', 'google-chrome-stable', 'chromium'],
    macApp: 'Google Chrome.app',
  ),
  Dependency(
    'lychee',
    DependencyGroup.tools,
    'Il controllo dei link nella pagina SEO.',
    programs: ['lychee'],
  ),
  Dependency(
    'obscura',
    DependencyGroup.tools,
    'Leggere pagine web senza aprire una finestra (server MCP).',
    programs: ['obscura'],
  ),
  Dependency(
    'audio',
    DependencyGroup.media,
    'Ascoltare il microfono e far parlare BrainiacPlus.',
    programs: ['pw-record', 'parecord'],
    basic: true,
  ),
  Dependency(
    'handy',
    DependencyGroup.media,
    'La trascrizione più veloce della tua voce.',
    programs: ['handy'],
  ),
  Dependency(
    'ffmpeg',
    DependencyGroup.media,
    'Audio e video: tagli, conversioni, anteprime.',
    programs: ['ffmpeg'],
  ),
  Dependency(
    'blender',
    DependencyGroup.media,
    'Le scene 3D guidate dall\'agente.',
    programs: ['blender'],
    macApp: 'Blender.app',
  ),
  Dependency(
    'flutter',
    DependencyGroup.code,
    'App per telefono e computer; porta anche Dart.',
    programs: ['flutter'],
  ),
  Dependency('go', DependencyGroup.code, 'Progetti in Go.', programs: ['go']),
  Dependency(
    'cargo',
    DependencyGroup.code,
    'Progetti in Rust e alcuni server MCP; serve anche il compilatore C.',
    programs: ['cargo'],
  ),
  Dependency(
    'blood',
    DependencyGroup.code,
    'Progetti in Blood, un linguaggio ancora in canale alfa; serve anche Clang.',
    programs: ['blood'],
  ),
  Dependency(
    'clang',
    DependencyGroup.code,
    'Il compilatore con cui Blood costruisce i programmi.',
    programs: ['clang'],
  ),
  Dependency(
    'java',
    DependencyGroup.code,
    'Progetti in Java e le app Android.',
    programs: ['java'],
  ),
  Dependency(
    'bun',
    DependencyGroup.code,
    'Progetti web con Bun.',
    programs: ['bun'],
  ),
  Dependency(
    'gcc',
    DependencyGroup.code,
    'Compilare C e C++, e ciò che Rust e Python costruiscono.',
    programs: ['g++'],
  ),
  Dependency(
    'cmake',
    DependencyGroup.code,
    'Progetti in C e C++, con Ninja.',
    programs: ['cmake'],
  ),
  Dependency(
    'ninja',
    DependencyGroup.code,
    'Compilare più in fretta, anche Flutter su Linux.',
    programs: ['ninja'],
  ),
  Dependency(
    'nasm',
    DependencyGroup.code,
    'Progetti in Assembly.',
    programs: ['nasm'],
  ),
  Dependency(
    'adb',
    DependencyGroup.phone,
    'Il telefono Android col cavo: schermo, file e app.',
    programs: ['adb'],
  ),
];

/// Ids of `kInstallables` that are not a row of their own: npm comes inside
/// Node, python3-venv is a piece of Python, ComfyUI is installed by the
/// first run and by its own page.
const kFoldedDependencies = {'npm', 'python3-venv', 'comfyui'};

/// The rows of the page on [os]: what it has or can have. On Linux the SEO
/// page brings its own lychee, in a folder only it looks in.
List<Dependency> dependenciesOn(HostOs os) => [
  for (final d in kDependencies)
    if (d.on(os) != null && !(os == HostOs.linux && d.id == 'lychee')) d,
];

/// How [recipe] reads in one cell of the map.
String recipeInWords(InstallRecipe? recipe) => switch (recipe) {
  null => 'non serve',
  InstallRecipe(via: InstallVia.apt, :final packages) =>
    'app, con apt: ${packages.join(', ')}',
  InstallRecipe(via: InstallVia.brew, :final packages) =>
    'app, con Homebrew: ${packages.join(', ')}',
  InstallRecipe(via: InstallVia.brewCask, :final packages) =>
    'app, con Homebrew (cask): ${packages.join(', ')}',
  InstallRecipe(via: InstallVia.winget, :final packages) =>
    'app, con winget: ${packages.join(', ')}',
  InstallRecipe(via: InstallVia.aptDocker) => 'app, con apt',
  InstallRecipe(via: InstallVia.ollamaScript) => 'app, col suo installer',
  InstallRecipe(via: InstallVia.download) => 'app, archivio ufficiale',
  InstallRecipe(via: InstallVia.page, :final url) => 'a mano: $url',
};
