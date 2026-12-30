import '../../../core/l10n/l10n.dart';
import '../../../core/platform/dependencies.dart';

/// What [id] of `kDependencies` is for, in the person's language.
String dependencyUse(AppLocalizations t, String id) => switch (id) {
  'git' => t.depUseGit,
  'gh' => t.depUseGh,
  'curl' => t.depUseCurl,
  'unzip' => t.depUseUnzip,
  'bubblewrap' => t.depUseBubblewrap,
  'openssl' => t.depUseOpenssl,
  'age' => t.depUseAge,
  'ollama' => t.depUseOllama,
  'llamacpp' => t.depUseLlamacpp,
  'mlx' => t.depUseMlx,
  'lmstudio' => t.depUseLmstudio,
  'docker' => t.depUseDocker,
  'node' => t.depUseNode,
  'uv' => t.depUseUv,
  'python3' => t.depUsePython3,
  'chrome' => t.depUseChrome,
  'lychee' => t.depUseLychee,
  'obscura' => t.depUseObscura,
  'audio' => t.depUseAudio,
  'handy' => t.depUseHandy,
  'ffmpeg' => t.depUseFfmpeg,
  'blender' => t.depUseBlender,
  'flutter' => t.depUseFlutter,
  'go' => t.depUseGo,
  'cargo' => t.depUseCargo,
  'blood' => t.depUseBlood,
  'clang' => t.depUseClang,
  'java' => t.depUseJava,
  'bun' => t.depUseBun,
  'gcc' => t.depUseGcc,
  'cmake' => t.depUseCmake,
  'ninja' => t.depUseNinja,
  'nasm' => t.depUseNasm,
  'adb' => t.depUseAdb,
  _ => '',
};

String dependencyGroupName(AppLocalizations t, DependencyGroup group) =>
    switch (group) {
      DependencyGroup.base => t.depGroupBase,
      DependencyGroup.ai => t.depGroupAi,
      DependencyGroup.tools => t.depGroupTools,
      DependencyGroup.media => t.depGroupMedia,
      DependencyGroup.code => t.depGroupCode,
      DependencyGroup.phone => t.depGroupPhone,
    };
