import '../project_manifest.dart';
import '../stack_detector.dart';
import 'brand_generator.dart';
import 'flutter_generator.dart';
import 'project_probe.dart';
import 'readme_generator.dart';
import 'web_generators.dart';

/// Every generator the Kit has, in the order the review dialog lists them.
/// Each one decides for itself whether it [BrandGenerator.applies].
const List<BrandGenerator> allBrandGenerators = [
  ReadmeGenerator(),
  FlutterThemeGenerator(),
  FlutterIconsGenerator(),
  ViteTokensGenerator(),
  ViteIconsGenerator(),
  NextTokensGenerator(),
  NextIconsGenerator(),
  AstroTokensGenerator(),
  AstroIconsGenerator(),
  StaticTokensGenerator(),
  StaticIconsGenerator(),
  WxtIconsGenerator(),
];

/// The generators of [allBrandGenerators] that apply to a project with this
/// [manifest], [stack] and [probe]: the README always.
List<BrandGenerator> selectBrandGenerators(
  ProjectProbe probe,
  ProjectManifest? manifest,
  DetectedStack? stack,
) => [
  for (final g in allBrandGenerators)
    if (g.applies(probe, manifest, stack)) g,
];

/// What each of [generators] proposes for [inputs], in order, as the pairs the
/// review takes. A note several generators report (the same symbolic link
/// found by the tokens and the icons) is kept once, by the first that said
/// it — the others carry it in [KitProposal.repeated]; the changes are
/// untouched.
Future<List<(BrandGenerator, KitProposal)>> planBrandGenerators(
  Iterable<BrandGenerator> generators,
  GeneratorInputs inputs,
) async {
  final said = <String>{};
  final plans = <(BrandGenerator, KitProposal)>[];
  for (final generator in generators) {
    final proposal = await generator.plan(inputs);
    final notes = <String>[];
    final repeated = <String>[];
    for (final note in proposal.notes) {
      if (said.add(note)) {
        notes.add(note);
      } else if (!notes.contains(note) && !repeated.contains(note)) {
        repeated.add(note);
      }
    }
    plans.add((
      generator,
      KitProposal(changes: proposal.changes, notes: notes, repeated: repeated),
    ));
  }
  return plans;
}

/// The generators that apply to the project at [projectPath]. Reads its
/// manifest, and the stack on disk only for a project without one (a
/// manifest already says what it is), once.
List<BrandGenerator> brandGeneratorsFor(String projectPath) {
  final manifest = ProjectManifest.load(projectPath);
  final stack = manifest == null ? detectStack(projectPath) : null;
  return selectBrandGenerators(FileProbe(projectPath), manifest, stack);
}

/// The recipe families with no interface to colour (Kit spec §8: an API, a
/// bot, a CLI, a library): their colours go to the README and the agent
/// alone.
const List<String> _noInterfacePrefixes = ['api.', 'bot.', 'cli.', 'library.'];

/// The detected stacks (`DetectedStack.id`, for a folder with no manifest)
/// that are those same families: an API server, a Rust binary, a Rust
/// library. Django, Flask, Streamlit, the Node servers and the Java builds
/// are not here — they have, or may have, pages.
const Set<String> _noInterfaceStackIds = {
  'python.fastapi',
  'java.spring-maven',
  'java.spring-gradle',
  'rust.axum',
  'rust.actix',
  'rust.bin',
  'rust.lib',
};

/// Whether the project at [projectPath] is a stack with no interface (Kit
/// spec §8), told by its recipe starting with `api.`, `bot.`, `cli.` or
/// `library.` — or, without a manifest, by the detected stack being one of
/// [_noInterfaceStackIds]. The Identità panel collapses its palette for it.
///
/// Never decided by «only the README applies»: a create-react-app folder, a
/// Django site, a marimo notebook get no colour file from the Kit and still
/// have an interface. An adopted stack (`adopted.python.fastapi`) or a folder
/// nobody recognises keeps its palette too: nothing is claimed.
bool kitStackHasNoInterface(String projectPath) {
  final recipe = ProjectManifest.load(projectPath)?.recipe;
  if (recipe != null) return _noInterfacePrefixes.any(recipe.startsWith);
  final stack = detectStack(projectPath)?.id;
  return stack != null && _noInterfaceStackIds.contains(stack);
}
