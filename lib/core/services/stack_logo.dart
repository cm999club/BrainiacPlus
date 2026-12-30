import '../project_recipes/recipe.dart';
import 'project_kind.dart';
import 'service_logo.dart';

/// The official logo of a language, a framework or a program the projects
/// are built with, for every place that names one: the stacks of «Nuovo
/// progetto», the console's SDKs, «Dipendenze», «Strumenti esterni» (the
/// user's request of 2026-12-30: «Implementa anche grafica del logo ufficiale
/// dei servizi stack che stiamo utilizzando»). The logos of the services
/// (Claude, Docker, GitHub…) stay in [ServiceLogo].
///
/// Taken on 2026-12-30, shapes and colours unchanged:
///
/// - from Devicon 2.18.0 (MIT), the `original` drawing of each: python, rust,
///   go, spring, react, nextjs, astro, flutter, dart, cpp, cmake, html5,
///   fastapi, node, uv, bun, java, llvm;
/// - [blood]: `site/public/favicon.svg` of `github.com/anomalyco/blood`,
///   tag v0.0.28 (MIT);
/// - [telegram]: `https://telegram.org/img/t_logo.svg`;
/// - [wxt]: `docs/public/logo.svg` of `github.com/wxt-dev/wxt` (MIT);
/// - [marimo]: `frontend/public/apple-touch-icon.png` of
///   `github.com/marimo-team/marimo` (Apache 2.0);
/// - [ffmpeg], [n8n], [curl], [openssl], [plausible], [searxng], [umami],
///   [lmStudio], [npm]: the glyph and its colour from simple-icons 16.42.0
///   (CC0; Umami's is MIT).
///
/// They are their owners' trademarks: they say what a thing is built with,
/// nothing more, and are never recoloured.
enum StackLogo {
  python('Python', 'python.svg'),
  rust('Rust', 'rust.svg'),
  go('Go', 'go.svg'),
  spring('Spring', 'spring.svg'),
  react('React', 'react.svg'),
  nextjs('Next.js', 'nextjs.svg'),
  astro('Astro', 'astro.svg'),
  flutter('Flutter', 'flutter.svg'),
  dart('Dart', 'dart.svg'),
  cpp('C++', 'cpp.svg'),
  cmake('CMake', 'cmake.svg'),
  html5('HTML5', 'html5.svg'),
  fastapi('FastAPI', 'fastapi.svg'),
  node('Node.js', 'node.svg'),
  uv('uv', 'uv.svg'),
  bun('Bun', 'bun.svg'),
  java('Java', 'java.svg'),
  llvm('LLVM', 'llvm.svg'),
  blood('Blood', 'blood.svg'),
  telegram('Telegram', 'telegram.svg'),
  wxt('WXT', 'wxt.svg'),
  marimo('marimo', 'marimo.png'),
  ffmpeg('FFmpeg', 'ffmpeg.svg'),
  n8n('n8n', 'n8n.svg'),
  curl('curl', 'curl.svg'),
  openssl('OpenSSL', 'openssl.svg'),
  plausible('Plausible', 'plausible.svg'),
  searxng('SearXNG', 'searxng.svg'),
  umami('Umami', 'umami.svg'),
  lmStudio('LM Studio', 'lmstudio.svg'),
  npm('npm', 'npm.svg');

  const StackLogo(this.label, this._file);

  final String label;
  final String _file;

  String get asset => 'assets/images/stack_logos/$_file';
}

/// A logo as a tile draws it, whichever list it comes from.
typedef LogoFile = ({String label, String asset});

LogoFile _stack(StackLogo l) => (label: l.label, asset: l.asset);
LogoFile _service(ServiceLogo l) => (label: l.label, asset: l.asset);

/// The logo of the stack [recipe] builds with; null for a project of files
/// only, which has none.
LogoFile? recipeLogo(Recipe recipe) => switch (recipe.id) {
  'web.vite-react' => _stack(StackLogo.react),
  'fullstack.next' => _stack(StackLogo.nextjs),
  'api.fastapi' => _stack(StackLogo.fastapi),
  'api.spring-boot' => _stack(StackLogo.spring),
  'site.astro' => _stack(StackLogo.astro),
  'bot.telegram' => _stack(StackLogo.telegram),
  'data.marimo' => _stack(StackLogo.marimo),
  'extension.wxt' => _stack(StackLogo.wxt),
  'creative.3d' || 'creative.video' => _service(ServiceLogo.blender),
  _ => kindLogo(recipe.kind),
};

/// The logo of a project's language.
LogoFile? kindLogo(ProjectKind kind) => switch (kind) {
  ProjectKind.flutter => _stack(StackLogo.flutter),
  ProjectKind.dart => _stack(StackLogo.dart),
  ProjectKind.node => _stack(StackLogo.node),
  ProjectKind.python => _stack(StackLogo.python),
  ProjectKind.java => _stack(StackLogo.java),
  ProjectKind.cpp => _stack(StackLogo.cpp),
  ProjectKind.go => _stack(StackLogo.go),
  ProjectKind.rust => _stack(StackLogo.rust),
  ProjectKind.blood => _stack(StackLogo.blood),
  ProjectKind.web => _stack(StackLogo.html5),
  ProjectKind.asm || ProjectKind.generic || ProjectKind.unknown => null,
};

/// The logo of a program by the id the app gives it (`ToolSpec`,
/// `Dependency`, `SdkNeed`, `ExternalTool`); null when there is none here.
LogoFile? toolLogo(String id) => switch (id) {
  'python' || 'python3' => _stack(StackLogo.python),
  'cargo' || 'rust' => _stack(StackLogo.rust),
  'go' => _stack(StackLogo.go),
  'node' => _stack(StackLogo.node),
  'uv' => _stack(StackLogo.uv),
  'bun' => _stack(StackLogo.bun),
  'java' => _stack(StackLogo.java),
  'flutter' => _stack(StackLogo.flutter),
  'dart' => _stack(StackLogo.dart),
  'cmake' => _stack(StackLogo.cmake),
  'gcc' => _stack(StackLogo.cpp),
  'clang' => _stack(StackLogo.llvm),
  'blood' => _stack(StackLogo.blood),
  'ffmpeg' => _stack(StackLogo.ffmpeg),
  'image.n8n' => _stack(StackLogo.n8n),
  'curl' => _stack(StackLogo.curl),
  'openssl' => _stack(StackLogo.openssl),
  'npm' => _stack(StackLogo.npm),
  'lmstudio' => _stack(StackLogo.lmStudio),
  'image.searxng' => _stack(StackLogo.searxng),
  'image.umami' => _stack(StackLogo.umami),
  'image.plausible' => _stack(StackLogo.plausible),
  'git' => _service(ServiceLogo.git),
  'gh' => _service(ServiceLogo.github),
  'docker' => _service(ServiceLogo.docker),
  'ollama' => _service(ServiceLogo.ollama),
  'blender' || 'blender-mcp-rs' => _service(ServiceLogo.blender),
  'chrome' || 'chrome-devtools' => _service(ServiceLogo.chrome),
  'playwright' => _service(ServiceLogo.playwright),
  'supabase' => _service(ServiceLogo.supabase),
  'image.whatsapp' => _service(ServiceLogo.openWa),
  _ when id.startsWith('mcp.') => _service(ServiceLogo.mcp),
  _ => null,
};
