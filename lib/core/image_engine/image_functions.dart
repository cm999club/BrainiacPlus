/// What ComfyUI's workflows and the app's recipes do, in Italian: the
/// functions of the page «Funzioni» (spec 2026-11-23-image-engine-deck,
/// §10.2).
///
/// Pure Dart, table-tested: one table from category and tags to function,
/// first match wins.
library;

import '../model_catalog/model_catalog_entry.dart';
import '../model_catalog/recipe_state.dart';
import 'comfy_templates.dart';
import 'model_types.dart';

/// What a workflow or a recipe does.
enum ImageFunction {
  textToImage('Da testo a immagine'),
  editImage('Modificare immagini'),
  upscaleImage('Ingrandire immagini'),
  imageTools('Strumenti per immagini'),
  textToVideo('Video da testo'),
  imageToVideo('Video da immagine'),
  videoTools('Strumenti per video'),
  audio('Audio e musica'),
  threeD('3D'),
  other('Altro');

  const ImageFunction(this.label);
  final String label;
}

/// Spec §10.2, top to bottom: a category of ComfyUI's index and, when the
/// rule names any, the tags of which a workflow needs one.
const _rules = <(String, Set<String>?, ImageFunction)>[
  ('Image', {'Text to Image'}, ImageFunction.textToImage),
  (
    'Image',
    {
      'Image Edit',
      'Inpainting',
      'Outpainting',
      'Style Reference',
      'Style Transfer',
      'Relight',
      'ControlNet',
      'Layout',
      'Depth',
    },
    ImageFunction.editImage,
  ),
  ('Image Tools', {'Image Upscale'}, ImageFunction.upscaleImage),
  ('Image Tools', null, ImageFunction.imageTools),
  ('Video', {'Text to Video'}, ImageFunction.textToVideo),
  (
    'Video',
    {'Image to Video', 'FLF2V', 'Reference to Video'},
    ImageFunction.imageToVideo,
  ),
  ('Video Tools', null, ImageFunction.videoTools),
  ('Video', null, ImageFunction.videoTools),
  ('Audio', null, ImageFunction.audio),
  ('3D Model', null, ImageFunction.threeD),
];

/// The function of a workflow of [category] with [tags]: the first rule of
/// §10.2 that holds. «Altro» for the rest: Vector, LLM, Node Basics, the
/// «Applied» categories, a category ComfyUI adds tomorrow, and an Image
/// workflow whose tags say neither making nor editing.
ImageFunction functionOf(String category, List<String> tags) {
  for (final (ruleCategory, ruleTags, function) in _rules) {
    if (ruleCategory != category) continue;
    if (ruleTags == null || tags.any(ruleTags.contains)) return function;
  }
  return ImageFunction.other;
}

/// The function of a curated recipe, by its purpose (§10.2). A reader's
/// purposes make nothing: «Altro».
ImageFunction functionOfPurpose(ModelPurpose p) => switch (p) {
  ModelPurpose.textToImage => ImageFunction.textToImage,
  ModelPurpose.editing => ImageFunction.editImage,
  ModelPurpose.textToVideo => ImageFunction.textToVideo,
  ModelPurpose.general || ModelPurpose.documents => ImageFunction.other,
};

/// How many workflows and recipes are ready, in all and per function: the
/// chips of the page «Funzioni» («Da testo a immagine 4 / 31») and its
/// small card («12 pronte»).
class FunctionsSummary {
  const FunctionsSummary({
    required this.ready,
    required this.total,
    required this.top,
    this.functions = const [],
  });

  final int ready;
  final int total;

  /// At most three: the functions with the most ready, then the most in
  /// all, then in the order of [ImageFunction].
  final List<(ImageFunction, int ready, int total)> top;

  /// Every function with at least one, in the order of [ImageFunction].
  final List<(ImageFunction, int ready, int total)> functions;
}

/// What [states] (the workflows the page lists, the local ones) and
/// [recipes] (the app's) can do here. A recipe whose files are those of a
/// workflow read in, by folder pair and name, is that workflow (§10.1):
/// the one of its own function when more than one has its files, else the
/// first. The two are one entry, counted once, ready when either is, each
/// by its own state: the workflow by [TemplateState.readiness], the recipe
/// by [RecipeState.ready] (fix A's carry A1: since ruling R58 the Wan 2.2
/// 5B workflow is not ready where the app's recipe keeps the model, which
/// the recipe's own graph names). Another workflow with the same files
/// counts by its own state only. A workflow not read yet
/// ([TemplateReadiness.unread]) declares no file, so no recipe is it.
FunctionsSummary functionsSummaryOf(
  List<TemplateState> states,
  List<RecipeState> recipes,
) {
  final ready = <ImageFunction, int>{};
  final total = <ImageFunction, int>{};
  void count(ImageFunction f, {required bool isReady}) {
    total[f] = (total[f] ?? 0) + 1;
    if (isReady) ready[f] = (ready[f] ?? 0) + 1;
  }

  final keys = [for (final s in states) _templateKey(s.template)];
  final functions = [
    for (final s in states) functionOf(s.template.category, s.template.tags),
  ];
  // The workflows a ready recipe is, by their place in [states]; the
  // recipes that are a workflow, by id.
  final readyByRecipe = <int>{};
  final merged = <String>{};
  for (final r in recipes) {
    final key = _recipeKey(r.recipe);
    if (key == null) continue;
    final own = functionOfPurpose(r.recipe.purpose);
    int? at;
    for (var i = 0; i < states.length; i++) {
      if (keys[i] != key) continue;
      if (functions[i] == own) {
        at = i;
        break;
      }
      at ??= i;
    }
    if (at == null) continue;
    merged.add(r.recipe.id);
    if (r.ready) readyByRecipe.add(at);
  }
  for (var i = 0; i < states.length; i++) {
    count(
      functions[i],
      isReady:
          states[i].readiness == TemplateReadiness.ready ||
          readyByRecipe.contains(i),
    );
  }
  for (final r in recipes) {
    if (merged.contains(r.recipe.id)) continue;
    count(functionOfPurpose(r.recipe.purpose), isReady: r.ready);
  }
  final rows = [
    for (final f in ImageFunction.values)
      if (total[f] case final n?) (f, ready[f] ?? 0, n),
  ];
  final top = [...rows]
    ..sort((a, b) {
      final byReady = b.$2.compareTo(a.$2);
      if (byReady != 0) return byReady;
      final byTotal = b.$3.compareTo(a.$3);
      return byTotal != 0 ? byTotal : a.$1.index.compareTo(b.$1.index);
    });
  return FunctionsSummary(
    ready: ready.values.fold(0, (a, b) => a + b),
    total: total.values.fold(0, (a, b) => a + b),
    top: top.take(3).toList(),
    functions: rows,
  );
}

/// The recipe of [recipes] whose files are [t]'s, by folder pair and name
/// (§10.1): the one rule [functionsSummaryOf] counts by, and where the page
/// «Funzioni» reads a workflow's licence when no suggestion said it. Null
/// for a workflow not read yet, one without files, and one no recipe is.
ModelCatalogEntry? recipeOfTemplate(
  ComfyTemplate t,
  Iterable<ModelCatalogEntry> recipes,
) {
  final key = _templateKey(t);
  if (key == null) return null;
  for (final r in recipes) {
    if (_recipeKey(r) == key) return r;
  }
  return null;
}

/// [t]'s files as one key ([_filesKey]); null for a workflow not read yet
/// or one that declares no file.
String? _templateKey(ComfyTemplate t) => t.workflowRead && t.files.isNotEmpty
    ? _filesKey([for (final f in t.files) (f.directory, f.name)])
    : null;

/// [r]'s files as one key ([_filesKey]); null for a recipe without files.
String? _recipeKey(ModelCatalogEntry r) => r.files.isEmpty
    ? null
    : _filesKey([for (final f in r.files) (f.folder, f.fileName)]);

/// A set of files by their places as ComfyUI reads them (folder pair and
/// name), as one text: two sets are the same files when theirs are equal.
String _filesKey(Iterable<(String folder, String name)> files) => ([
  for (final (folder, name) in files) '${pairHead(folder)}/$name',
]..sort()).join('\n');
