import 'package:brainiac_plus/core/platform/host_os_kind.dart';
import 'package:brainiac_plus/core/platform/system_install.dart';
import 'package:brainiac_plus/core/services/toolchain_probe.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const desktops = [HostOs.linux, HostOs.macos, HostOs.windows];

  test('every installable says something on Linux, macOS and Windows', () {
    for (final item in kInstallables.values) {
      for (final os in desktops) {
        // MLX is Apple Silicon's engine: it exists on a Mac only.
        if (item.id == 'mlx' && os != HostOs.macos) continue;
        expect(item.on(os), isNotNull, reason: '${item.id} on $os');
      }
    }
  });

  test('each recipe uses the package manager of its system', () {
    for (final item in kInstallables.values) {
      for (final os in desktops) {
        if (item.id == 'mlx' && os != HostOs.macos) continue;
        final via = item.on(os)!.via;
        final allowed = switch (os) {
          HostOs.linux => {InstallVia.apt, InstallVia.page},
          HostOs.macos => {
            InstallVia.brew,
            InstallVia.brewCask,
            InstallVia.page,
          },
          _ => {InstallVia.winget, InstallVia.page},
        };
        expect(allowed, contains(via), reason: '${item.id} on $os');
      }
    }
  });

  test('every runnable recipe has names its manager accepts', () {
    for (final item in kInstallables.values) {
      for (final r in item.recipes.values) {
        if (r.runnable) {
          expect(recipeNamesAreSafe(r), isTrue, reason: item.id);
        } else {
          expect(r.url, startsWith('https://'), reason: item.id);
        }
      }
    }
  });

  test('a name that looks like an option is refused', () {
    expect(recipeNamesAreSafe(const InstallRecipe.brew(['--HEAD'])), isFalse);
    expect(recipeNamesAreSafe(const InstallRecipe.winget(['-h'])), isFalse);
    expect(recipeNamesAreSafe(const InstallRecipe.winget(['nodot'])), isFalse);
    expect(recipeNamesAreSafe(const InstallRecipe.brew(['a b'])), isFalse);
  });

  test('on Linux the catalogue agrees with the apt packages of ToolSpec', () {
    for (final spec in ToolSpec.all) {
      final r = installRecipeFor(spec.id, HostOs.linux);
      if (r == null || spec.aptPackages.isEmpty) continue;
      expect(r.packages, spec.aptPackages, reason: spec.id);
    }
  });

  test('the command a person would type, per manager', () {
    expect(
      installRecipeFor('ollama', HostOs.macos)!.command,
      'brew install --cask ollama-app',
    );
    expect(
      installRecipeFor('llamacpp', HostOs.macos)!.command,
      'brew install llama.cpp',
    );
    expect(
      installRecipeFor('ollama', HostOs.windows)!.command,
      'winget install --id Ollama.Ollama -e',
    );
    expect(
      installRecipeFor('git', HostOs.linux)!.command,
      'sudo apt install git',
    );
    expect(installRecipeFor('docker', HostOs.linux)!.command, isNull);
  });

  test('several tools become one recipe, each package once', () {
    final r = combinedRecipe(['cmake', 'ninja'], HostOs.macos)!;
    expect(r.via, InstallVia.brew);
    expect(r.packages, ['cmake', 'ninja']);
    final w = combinedRecipe(['node', 'npm'], HostOs.windows)!;
    expect(w.packages, ['OpenJS.NodeJS.LTS']);
  });

  test('no half installs: a page or two managers give no recipe', () {
    expect(combinedRecipe(['git', 'flutter'], HostOs.windows), isNull);
    expect(combinedRecipe(['git', 'flutter'], HostOs.macos), isNull);
    expect(combinedRecipe(['git', 'unknown'], HostOs.macos), isNull);
    expect(combinedRecipe(const [], HostOs.macos), isNull);
    expect(combinedRecipe(['git'], HostOs.android), isNull);
  });

  test('argv: one run for Homebrew, one per id for winget, no shell', () {
    expect(
      installArgvs(const InstallRecipe.brewCask(['ollama-app']), '/b/brew'),
      [
        ['/b/brew', 'install', '--cask', 'ollama-app'],
      ],
    );
    final w = installArgvs(
      const InstallRecipe.winget(['Kitware.CMake', 'Ninja-build.Ninja']),
      r'C:\w\winget.exe',
    );
    expect(w, hasLength(2));
    expect(w.first.sublist(0, 5), [
      r'C:\w\winget.exe',
      'install',
      '--id',
      'Kitware.CMake',
      '-e',
    ]);
    expect(w.first, contains('--accept-package-agreements'));
    expect(w.first, contains('--disable-interactivity'));
  });

  test('winget is looked for in the person\'s WindowsApps only', () {
    expect(wingetCandidates({'LOCALAPPDATA': r'C:\Users\a\AppData\Local'}), [
      r'C:\Users\a\AppData\Local\Microsoft\WindowsApps\winget.exe',
    ]);
    expect(wingetCandidates(const {}), isEmpty);
  });

  test('MLX is a Mac engine; LM Studio installs with a cask on a Mac', () {
    expect(
      installRecipeFor('mlx', HostOs.macos)!.command,
      'brew install mlx-lm',
    );
    expect(installRecipeFor('mlx', HostOs.windows), isNull);
    expect(installRecipeFor('mlx', HostOs.linux), isNull);
    expect(
      installRecipeFor('lmstudio', HostOs.macos)!.command,
      'brew install --cask lm-studio',
    );
    expect(installRecipeFor('lmstudio', HostOs.windows)!.runnable, isFalse);
  });
}
