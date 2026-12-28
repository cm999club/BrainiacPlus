// Pure Dart: which package brings a tool on each operating system, and
// the exact command that installs it. Running it is system_installer.dart.

import 'host_os_kind.dart';

/// The package manager a recipe goes through.
enum InstallVia {
  /// Debian and Ubuntu, through polkit (`PackageService`).
  apt,

  /// Homebrew formula (macOS), as the person: no administrator.
  brew,

  /// Homebrew cask (macOS): an app in /Applications.
  brewCask,

  /// Windows Package Manager.
  winget,

  /// Docker on Debian and Ubuntu: apt, its service, and the person's
  /// account in its group, with one password.
  aptDocker,

  /// Nothing the app can run: a page the person opens.
  page,
}

/// How one tool is installed on one operating system.
class InstallRecipe {
  const InstallRecipe.apt(this.packages) : via = InstallVia.apt, url = null;
  const InstallRecipe.brew(this.packages) : via = InstallVia.brew, url = null;
  const InstallRecipe.brewCask(this.packages)
    : via = InstallVia.brewCask,
      url = null;
  const InstallRecipe.winget(this.packages)
    : via = InstallVia.winget,
      url = null;
  const InstallRecipe.aptDocker()
    : via = InstallVia.aptDocker,
      packages = const ['docker.io', 'docker-compose-v2'],
      url = null;
  const InstallRecipe.page(String this.url)
    : via = InstallVia.page,
      packages = const [];

  final InstallVia via;

  /// apt names, Homebrew formulae or casks, or winget ids.
  final List<String> packages;

  /// For [InstallVia.page], where the person gets it.
  final String? url;

  /// True when the app can run the install itself.
  bool get runnable => via != InstallVia.page;

  /// The command as a person would type it: shown before the click and
  /// offered to copy. Null for a page.
  String? get command => switch (via) {
    InstallVia.apt => 'sudo apt install ${packages.join(' ')}',
    InstallVia.aptDocker =>
      'sudo apt install ${packages.join(' ')}\n'
          'sudo usermod -aG docker \$USER',
    InstallVia.brew => 'brew install ${packages.join(' ')}',
    InstallVia.brewCask => 'brew install --cask ${packages.join(' ')}',
    InstallVia.winget => [
      for (final p in packages) 'winget install --id $p -e',
    ].join(' ; '),
    InstallVia.page => null,
  };
}

/// A tool or service the app relies on, with its recipe per system.
///
/// A system that is missing from [recipes] has no way to get it: the UI
/// says «non disponibile su questo sistema» instead of a Linux command.
class Installable {
  const Installable(this.id, this.name, this.recipes);

  final String id;
  final String name;
  final Map<HostOs, InstallRecipe> recipes;

  InstallRecipe? on(HostOs os) => recipes[os];
}

/// Where Homebrew itself comes from, said when `brew` is missing.
const kHomebrewPage = 'https://brew.sh';

/// Where winget comes from on a Windows that lacks it («App Installer»).
const kWingetPage = 'https://aka.ms/getwinget';

/// Every tool the app can install or point to, keyed by id.
///
/// Names checked on 2026-12-20: Homebrew against formulae.brew.sh
/// (`ollama-app` and `docker-desktop` are the casks' current names),
/// winget ids against winstall.app and each project's install page.
/// The ids of the build tools match `ToolSpec.id`.
const kInstallables = <String, Installable>{
  'ollama': Installable('ollama', 'Ollama', {
    HostOs.linux: InstallRecipe.page('https://ollama.com/download/linux'),
    HostOs.macos: InstallRecipe.brewCask(['ollama-app']),
    HostOs.windows: InstallRecipe.winget(['Ollama.Ollama']),
  }),
  'llamacpp': Installable('llamacpp', 'llama.cpp (llama-server)', {
    HostOs.linux: InstallRecipe.page(
      'https://github.com/ggml-org/llama.cpp/blob/master/docs/install.md',
    ),
    HostOs.macos: InstallRecipe.brew(['llama.cpp']),
    HostOs.windows: InstallRecipe.winget(['ggml.llamacpp']),
  }),
  // Apple's own engine for Apple Silicon: a Mac only.
  'mlx': Installable('mlx', 'MLX (mlx-lm)', {
    HostOs.macos: InstallRecipe.brew(['mlx-lm']),
  }),
  'lmstudio': Installable('lmstudio', 'LM Studio', {
    HostOs.linux: InstallRecipe.page('https://lmstudio.ai/download'),
    HostOs.macos: InstallRecipe.brewCask(['lm-studio']),
    HostOs.windows: InstallRecipe.page('https://lmstudio.ai/download'),
  }),
  'docker': Installable('docker', 'Docker', {
    HostOs.linux: InstallRecipe.page('https://docs.docker.com/engine/install/'),
    HostOs.macos: InstallRecipe.brewCask(['docker-desktop']),
    HostOs.windows: InstallRecipe.winget(['Docker.DockerDesktop']),
  }),
  'git': Installable('git', 'Git', {
    HostOs.linux: InstallRecipe.apt(['git']),
    HostOs.macos: InstallRecipe.brew(['git']),
    // Git for Windows also brings the Bash the app runs commands with.
    HostOs.windows: InstallRecipe.winget(['Git.Git']),
  }),
  'gh': Installable('gh', 'GitHub CLI', {
    HostOs.linux: InstallRecipe.apt(['gh']),
    HostOs.macos: InstallRecipe.brew(['gh']),
    HostOs.windows: InstallRecipe.winget(['GitHub.cli']),
  }),
  'age': Installable('age', 'age', {
    HostOs.linux: InstallRecipe.apt(['age']),
    HostOs.macos: InstallRecipe.brew(['age']),
    HostOs.windows: InstallRecipe.winget(['FiloSottile.age']),
  }),
  'node': Installable('node', 'Node.js', {
    HostOs.linux: InstallRecipe.page('https://nodejs.org/en/download'),
    HostOs.macos: InstallRecipe.brew(['node']),
    HostOs.windows: InstallRecipe.winget(['OpenJS.NodeJS.LTS']),
  }),
  'npm': Installable('npm', 'npm', {
    HostOs.linux: InstallRecipe.page('https://nodejs.org/en/download'),
    HostOs.macos: InstallRecipe.brew(['node']),
    HostOs.windows: InstallRecipe.winget(['OpenJS.NodeJS.LTS']),
  }),
  'bun': Installable('bun', 'Bun', {
    HostOs.linux: InstallRecipe.page('https://bun.sh/docs/installation'),
    HostOs.macos: InstallRecipe.brew(['bun']),
    HostOs.windows: InstallRecipe.winget(['Oven-sh.Bun']),
  }),
  'uv': Installable('uv', 'uv', {
    HostOs.linux: InstallRecipe.page(
      'https://docs.astral.sh/uv/getting-started/installation/',
    ),
    HostOs.macos: InstallRecipe.brew(['uv']),
    HostOs.windows: InstallRecipe.winget(['astral-sh.uv']),
  }),
  'python3': Installable('python3', 'Python', {
    HostOs.linux: InstallRecipe.apt(['python3']),
    HostOs.macos: InstallRecipe.brew(['python@3.13']),
    HostOs.windows: InstallRecipe.winget(['Python.Python.3.13']),
  }),
  // Debian and Ubuntu keep it out of `python3`; elsewhere Python has it.
  'python3-venv': Installable('python3-venv', 'python3-venv', {
    HostOs.linux: InstallRecipe.apt(['python3-venv']),
    HostOs.macos: InstallRecipe.brew(['python@3.13']),
    HostOs.windows: InstallRecipe.winget(['Python.Python.3.13']),
  }),
  'go': Installable('go', 'Go', {
    HostOs.linux: InstallRecipe.page('https://go.dev/dl/'),
    HostOs.macos: InstallRecipe.brew(['go']),
    HostOs.windows: InstallRecipe.winget(['GoLang.Go']),
  }),
  'cmake': Installable('cmake', 'CMake', {
    HostOs.linux: InstallRecipe.apt(['cmake', 'ninja-build']),
    HostOs.macos: InstallRecipe.brew(['cmake', 'ninja']),
    HostOs.windows: InstallRecipe.winget([
      'Kitware.CMake',
      'Ninja-build.Ninja',
    ]),
  }),
  'ninja': Installable('ninja', 'Ninja', {
    HostOs.linux: InstallRecipe.apt(['ninja-build']),
    HostOs.macos: InstallRecipe.brew(['ninja']),
    HostOs.windows: InstallRecipe.winget(['Ninja-build.Ninja']),
  }),
  'cargo': Installable('cargo', 'Rust', {
    HostOs.linux: InstallRecipe.apt([
      'cargo',
      'rustc',
      'rust-clippy',
      'rustfmt',
    ]),
    HostOs.macos: InstallRecipe.brew(['rust']),
    HostOs.windows: InstallRecipe.winget(['Rustlang.Rustup']),
  }),
  'flutter': Installable('flutter', 'Flutter', {
    HostOs.linux: InstallRecipe.page(
      'https://docs.flutter.dev/get-started/install/linux',
    ),
    HostOs.macos: InstallRecipe.brewCask(['flutter']),
    HostOs.windows: InstallRecipe.page(
      'https://docs.flutter.dev/get-started/install/windows',
    ),
  }),
  'ffmpeg': Installable('ffmpeg', 'FFmpeg', {
    HostOs.linux: InstallRecipe.apt(['ffmpeg']),
    HostOs.macos: InstallRecipe.brew(['ffmpeg']),
    HostOs.windows: InstallRecipe.winget(['Gyan.FFmpeg']),
  }),
  'blender': Installable('blender', 'Blender', {
    HostOs.linux: InstallRecipe.page('https://www.blender.org/download/'),
    HostOs.macos: InstallRecipe.brewCask(['blender']),
    HostOs.windows: InstallRecipe.winget(['BlenderFoundation.Blender']),
  }),
  // ComfyUI off Docker: on a Mac Docker has no GPU, so the native app
  // (Metal) is the way; on Windows the same app uses the GPU directly.
  // On Linux the app drives its container (~/ai/compose/comfy.yml).
  'comfyui': Installable('comfyui', 'ComfyUI', {
    HostOs.linux: InstallRecipe.page(
      'https://docs.comfy.org/installation/manual_install',
    ),
    // Names checked on 2026-12-28 (formulae.brew.sh, winstall.app).
    HostOs.macos: InstallRecipe.brewCask(['comfy']),
    HostOs.windows: InstallRecipe.winget(['Comfy.ComfyUI-Desktop']),
  }),
  // The SEO link checker. On Linux x86-64 the app downloads the official
  // archive itself (SeoMachine.installLychee); elsewhere a package manager.
  // On Linux the SEO card downloads the official archive itself (SHA-256
  // checked): the page is only for whoever wants it by hand.
  'lychee': Installable('lychee', 'lychee', {
    HostOs.linux: InstallRecipe.page(
      'https://github.com/lycheeverse/lychee/releases',
    ),
    HostOs.macos: InstallRecipe.brew(['lychee']),
    HostOs.windows: InstallRecipe.page(
      'https://github.com/lycheeverse/lychee/releases',
    ),
  }),
};

/// The recipe of [id] on [os], or null when there is none.
InstallRecipe? installRecipeFor(String id, HostOs os) =>
    kInstallables[id]?.on(os);

/// One recipe for several tools on [os], or null when any of them has no
/// runnable recipe there or they go through different package managers
/// (half an install helps nobody).
InstallRecipe? combinedRecipe(Iterable<String> ids, HostOs os) {
  InstallVia? via;
  final packages = <String>[];
  for (final id in ids) {
    final r = installRecipeFor(id, os);
    if (r == null || !r.runnable) return null;
    if (via != null && r.via != via) return null;
    via = r.via;
    for (final p in r.packages) {
      if (!packages.contains(p)) packages.add(p);
    }
  }
  return switch (via) {
    null => null,
    InstallVia.apt => InstallRecipe.apt(packages),
    InstallVia.brew => InstallRecipe.brew(packages),
    InstallVia.brewCask => InstallRecipe.brewCask(packages),
    InstallVia.winget => InstallRecipe.winget(packages),
    InstallVia.aptDocker || InstallVia.page => null,
  };
}

/// Names a package manager accepts and nothing more: a name that starts
/// with `-` would be read as an option.
final _brewName = RegExp(r'^[a-z0-9][a-z0-9+._@-]*$');
final _wingetId = RegExp(r'^[A-Za-z0-9][A-Za-z0-9+_-]*(\.[A-Za-z0-9+_-]+)+$');

/// Whether every package of [recipe] is a name its manager accepts.
bool recipeNamesAreSafe(InstallRecipe recipe) => switch (recipe.via) {
  InstallVia.brew ||
  InstallVia.brewCask => recipe.packages.every(_brewName.hasMatch),
  InstallVia.winget => recipe.packages.every(_wingetId.hasMatch),
  InstallVia.apt => recipe.packages.isNotEmpty,
  InstallVia.aptDocker || InstallVia.page => false,
};

/// Where Homebrew's own binary lives: Apple Silicon first, then Intel.
/// Fixed folders, never PATH: the app runs what it finds there.
const kBrewCandidates = ['/opt/homebrew/bin/brew', '/usr/local/bin/brew'];

/// Where winget lives for the signed-in person.
List<String> wingetCandidates(Map<String, String> env) {
  final local = env['LOCALAPPDATA'] ?? env['LocalAppData'];
  return [
    if (local != null && local.isNotEmpty)
      '$local\\Microsoft\\WindowsApps\\winget.exe',
  ];
}

/// The argv lists that install [recipe] with [manager] (the path of brew
/// or winget): one run for Homebrew, one per package for winget.
List<List<String>> installArgvs(InstallRecipe recipe, String manager) =>
    switch (recipe.via) {
      InstallVia.brew => [
        [manager, 'install', ...recipe.packages],
      ],
      InstallVia.brewCask => [
        [manager, 'install', '--cask', ...recipe.packages],
      ],
      InstallVia.winget => [
        for (final p in recipe.packages)
          [
            manager,
            'install',
            '--id',
            p,
            '-e',
            '--source',
            'winget',
            '--accept-source-agreements',
            '--accept-package-agreements',
            '--disable-interactivity',
          ],
      ],
      InstallVia.apt || InstallVia.aptDocker || InstallVia.page => const [],
    };
