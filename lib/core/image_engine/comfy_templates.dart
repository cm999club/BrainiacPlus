/// What ComfyUI's built-in workflows (its «templates») are, what each one
/// needs, and where each one stands on this machine (spec
/// 2026-11-23-image-engine-deck, §10.1 and §10.3).
///
/// Pure Dart: the replies of `/templates/index.json`,
/// `/templates/<name>.json` and `/object_info` arrive here as text. Parsing
/// reads what it knows and skips the rest: a newer ComfyUI adds fields,
/// drops `properties`, declares a model without `url` or nests a subgraph
/// in a subgraph, and nothing here throws.
library;

import 'dart:convert';

import '../model_catalog/fit.dart' show compareVersions;
import '../model_catalog/model_catalog_entry.dart'
    show allowedModelExtensions, hasControlCharacter;
import '../model_catalog/recipe_state.dart';

/// One model file a workflow declares (`properties.models[]` of a loader):
/// where ComfyUI reads it from and, when the workflow says so, where it
/// comes from.
class TemplateFile {
  /// [repo], [revision] and [repoPath] are read from [url] when it is a
  /// `resolve` address on huggingface.co, and null otherwise.
  factory TemplateFile({
    required String name,
    required String directory,
    String? url,
    int? bytes,
  }) {
    final hf = _hfResolve(url);
    return TemplateFile._(
      name: name,
      directory: directory,
      url: url,
      repo: hf?.repo,
      revision: hf?.revision,
      repoPath: hf?.path,
      bytes: bytes,
    );
  }

  const TemplateFile._({
    required this.name,
    required this.directory,
    required this.url,
    required this.repo,
    required this.revision,
    required this.repoPath,
    required this.bytes,
  });

  /// Its name, as the loader lists it: «ae.safetensors».
  final String name;

  /// The models folder ComfyUI reads it from: «vae», «diffusion_models».
  final String directory;

  /// Where the workflow says it comes from; null when it does not say.
  final String? url;

  /// «owner/name» on huggingface.co.
  final String? repo;

  /// The revision [url] names («main»): pinned to a commit only at the
  /// click on «Scarica» (spec §13.1).
  final String? revision;

  /// Its path inside [repo].
  final String? repoPath;

  /// Its size, once Hugging Face said it (`paths-info`, spec §12.5); null
  /// from a workflow, which does not say. Known, it tells the file on the
  /// disk from another file with the same name.
  final int? bytes;

  /// Whether the app may download it: [url] is
  /// `https://huggingface.co/<owner>/<repo>/resolve/<rev>/<path>`, what it
  /// fetches and what it writes are `.safetensors` or `.gguf`, and [name]
  /// is a plain name, never a path nor one with a control character.
  bool get downloadable =>
      repo != null &&
      _isWeights(repoPath!) &&
      _isWeights(name) &&
      _isPlainName(name);
}

/// One built-in workflow of ComfyUI, as its index describes it. Its files
/// and nodes come from the workflow itself ([copyWithWorkflow]).
class ComfyTemplate {
  const ComfyTemplate({
    required this.name,
    required this.title,
    this.description = '',
    required this.category,
    this.tags = const [],
    this.models = const [],
    this.mediaType = '',
    this.date,
    this.usage = 0,
    this.sizeBytes,
    this.openSource,
    this.minComfy,
    this.workflowRead = false,
    this.files = const [],
    this.nodeTypes = const {},
  });

  /// Its id in ComfyUI: `/templates/<name>.json`, `?template=<name>`.
  final String name;

  /// Its title in ComfyUI, in English as it is.
  final String title;
  final String description;

  /// The title of its category in the index: «Image», «Video Tools»,
  /// «Product & Ads».
  final String category;
  final List<String> tags;

  /// The model families it names: «Z-Image-Turbo», «Wan2.2».
  final List<String> models;

  /// The media type of its preview («image»), not of what it makes.
  final String mediaType;

  /// The day it came out or last changed.
  final DateTime? date;

  /// How many times it was used, as ComfyUI counts; 0 when not said.
  final int usage;

  /// What its files weigh in all, as the index says: the «fino a 19,4 GB»
  /// before Hugging Face answers. Null when the index does not say.
  final int? sizeBytes;

  /// False for a partner workflow; null when the index does not say.
  final bool? openSource;

  /// `minComfyUIVersion`: the oldest ComfyUI that runs it.
  final String? minComfy;

  /// Whether its workflow was read ([copyWithWorkflow]). Read from the
  /// index alone it is not: its [files] and [nodeTypes] are unknown, not
  /// none, and it is never ready.
  final bool workflowRead;

  /// The model files its workflow declares; empty until [workflowRead].
  final List<TemplateFile> files;

  /// The node types its workflow uses, subgraphs included and interface
  /// nodes excluded; empty until [workflowRead].
  final Set<String> nodeTypes;

  /// The same template, with what its workflow declares: read.
  ComfyTemplate copyWithWorkflow({
    required List<TemplateFile> files,
    required Set<String> nodeTypes,
  }) => ComfyTemplate(
    name: name,
    title: title,
    description: description,
    category: category,
    tags: tags,
    models: models,
    mediaType: mediaType,
    date: date,
    usage: usage,
    sizeBytes: sizeBytes,
    openSource: openSource,
    minComfy: minComfy,
    workflowRead: true,
    files: files,
    nodeTypes: nodeTypes,
  );
}

/// What `/object_info` says this ComfyUI has.
class NodeFacts {
  const NodeFacts({
    required this.nodes,
    required this.apiNodes,
    required this.customPacks,
  });

  /// Every node type it knows.
  final Set<String> nodes;

  /// The partner nodes, which run on someone else's server (`api_node`): a
  /// workflow with one is never shown.
  final Set<String> apiNodes;

  /// The folders of `custom_nodes` that loaded at least one node: the part
  /// of `python_module` after `custom_nodes.` («websocket_image_save»).
  final Set<String> customPacks;
}

/// Where a workflow stands. The worst one that holds wins: [tooOld], then
/// [unread] (its workflow not read yet: nothing known of its files and
/// nodes), then [missingNode], then [missingFiles], then [filesNotRead] (a
/// file in a folder the app read only in part), then [inSubfolder] (a file
/// on the disk only in a subfolder, where ComfyUI does not find the name
/// the workflow asks for); [ready] when none does.
enum TemplateReadiness {
  ready,
  inSubfolder,
  filesNotRead,
  missingFiles,
  missingNode,
  unread,
  tooOld,
}

/// A file a workflow declares that ComfyUI does not find by its name, a
/// copy of which sits in a subfolder ([FileSpot.inSubfolder]): the file,
/// and the folder of the copy as the row says it, «diffusion_models/wan22/».
typedef SubfolderCopy = ({TemplateFile file, String folder});

/// A workflow on this machine: its readiness, and what makes it.
class TemplateState {
  const TemplateState({
    required this.template,
    required this.readiness,
    this.missing = const [],
    this.conflicts = const [],
    this.conflictIn = const {},
    this.inSubfolder = const [],
    this.notRead = const [],
    this.notReadIn = const {},
    this.missingNode,
    this.int8 = false,
  });

  final ComfyTemplate template;
  final TemplateReadiness readiness;

  /// The declared files ComfyUI does not find, in the workflow's order;
  /// none while it is [TemplateReadiness.unread]. A file whose copy sits in
  /// a subfolder is not among them ([inSubfolder]).
  final List<TemplateFile> missing;

  /// The missing files the app would download whose place another file
  /// holds, or which another file of the same name hides from ComfyUI
  /// (ruling R58): «Esiste già un flux2-vae.safetensors diverso». The app
  /// never writes over it, and a download would not be what ComfyUI loads,
  /// so they get no «Scarica».
  final List<TemplateFile> conflicts;

  /// The folder of the file in each of [conflicts]' way, where ComfyUI
  /// reads it: «unet» for a `diffusion_models` file hidden by one of its
  /// name there (C2). The row names it, not only the declared folder.
  final Map<TemplateFile, String> conflictIn;

  /// The declared files on the disk only in a subfolder, at their size
  /// ([FileSpot.inSubfolder]): ComfyUI lists them as `<sub>/<name>`, never
  /// as the bare name the workflow asks for, so in ComfyUI they are picked
  /// in the loader. Never downloaded again; one of them keeps the workflow
  /// from being ready.
  final List<SubfolderCopy> inSubfolder;

  /// The declared files not found in a folder the app read only in part
  /// (ruling R61): they may be there beyond what was read. Never missing,
  /// never downloaded; one of them keeps the workflow from being ready.
  final List<TemplateFile> notRead;

  /// The folders read only in part that [notRead]'s files would sit in.
  final Set<String> notReadIn;

  /// The first node type this ComfyUI does not have: «Serve il nodo X».
  final String? missingNode;

  /// Tagged «Int8»: «Int8: da provare su ROCm» (int8 kernels are not
  /// proven on HIP).
  final bool int8;
}

/// The templates of an index (`/templates/index.json`): a list of
/// categories, each with its `templates`, every one still unread
/// ([ComfyTemplate.workflowRead] false). [skipped] counts what is not
/// read: a template without a name, a category without a list of
/// templates, or a reply that is no index at all.
({List<ComfyTemplate> templates, int skipped}) parseTemplatesIndex(
  String body,
) {
  final root = _json(body);
  if (root is! List) return (templates: const <ComfyTemplate>[], skipped: 1);
  final templates = <ComfyTemplate>[];
  var skipped = 0;
  for (final category in root) {
    final list = category is Map ? category['templates'] : null;
    if (category is! Map || list is! List) {
      skipped++;
      continue;
    }
    final title = _text(category['title']) ?? '';
    for (final raw in list) {
      final template = _template(raw, category: title);
      if (template == null) {
        skipped++;
      } else {
        templates.add(template);
      }
    }
  }
  return (templates: templates, skipped: skipped);
}

/// The model files and the node types of a workflow
/// (`/templates/<name>.json`, the format of ComfyUI's interface): its
/// `nodes`, and those of every subgraph in `definitions.subgraphs` at any
/// depth. A file declared twice (same name, same folder pair) is one; a
/// node of the interface (`Note`, `MarkdownNote`, `Reroute`,
/// `PrimitiveNode`) or a subgraph's instance (a UUID type) is no node
/// type. Null for a reply that is no workflow.
({List<TemplateFile> files, Set<String> nodeTypes})? parseTemplateWorkflow(
  String body,
) {
  final root = _json(body);
  if (root is! Map || root['nodes'] is! List) return null;
  final files = <TemplateFile>[];
  final declared = <String>{};
  final nodeTypes = <String>{};
  // A queue, never recursion: subgraphs nest as deep as the reply does.
  final graphs = <Map<Object?, Object?>>[root];
  for (var i = 0; i < graphs.length; i++) {
    final graph = graphs[i];
    final nodes = graph['nodes'];
    for (final node in nodes is List ? nodes : const []) {
      if (node is! Map) continue;
      final type = node['type'];
      if (type is String &&
          type.isNotEmpty &&
          !_interfaceNodes.contains(type) &&
          !_subgraphType.hasMatch(type)) {
        nodeTypes.add(type);
      }
      final properties = node['properties'];
      final models = properties is Map ? properties['models'] : null;
      for (final model in models is List ? models : const []) {
        final file = _declared(model);
        if (file == null) continue;
        if (declared.add('${_pairHead(file.directory)}/${file.name}')) {
          files.add(file);
        }
      }
    }
    final definitions = graph['definitions'];
    final subgraphs = definitions is Map ? definitions['subgraphs'] : null;
    for (final subgraph in subgraphs is List ? subgraphs : const []) {
      if (subgraph is Map) graphs.add(subgraph);
    }
  }
  return (files: files, nodeTypes: nodeTypes);
}

/// The facts of `/object_info`: a map from node type to its description.
/// Null for a reply that is no such map.
NodeFacts? parseObjectInfo(String body) {
  final root = _json(body);
  if (root is! Map) return null;
  final nodes = <String>{};
  final apiNodes = <String>{};
  final customPacks = <String>{};
  const packs = 'custom_nodes.';
  for (final MapEntry(:key, :value) in root.entries) {
    if (key is! String || key.isEmpty) continue;
    nodes.add(key);
    if (value is! Map) continue;
    if (value['api_node'] == true) apiNodes.add(key);
    final module = value['python_module'];
    // ComfyUI names a pack's nodes `custom_nodes.<its folder>`, and a
    // folder may hold a dot: the whole rest is the pack.
    if (module is String &&
        module.startsWith(packs) &&
        module.length > packs.length) {
      customPacks.add(module.substring(packs.length));
    }
  }
  return NodeFacts(nodes: nodes, apiNodes: apiNodes, customPacks: customPacks);
}

/// Whether [t] runs here alone (§10.1): it is not a partner workflow
/// (`openSource` false) and, when its workflow was read and [facts] are
/// known, none of its nodes is a partner node. Unread, its nodes are not
/// known: `openSource` alone decides. A node this ComfyUI lacks does not
/// make it remote: its state says «Serve il nodo X».
bool isLocalTemplate(ComfyTemplate t, NodeFacts? facts) {
  if (t.openSource == false) return false;
  if (!t.workflowRead || facts == null) return true;
  return !t.nodeTypes.any(facts.apiNodes.contains);
}

/// Where [t] stands with [index] on the disk, the nodes of [facts] and
/// the [comfyVersion] of ComfyUI (§10.3); null [facts] or [comfyVersion]
/// (ComfyUI never seen) judge nothing of theirs. A template whose workflow
/// was not read is [TemplateReadiness.unread] unless too old: no files and
/// no nodes judged, never ready.
///
/// A declared file is judged where ComfyUI finds it ([fileSpotOf], ruling
/// R58): there, in the way, only in a subfolder, or missing.
TemplateState templateStateOf(
  ComfyTemplate t,
  ModelFolderIndex index, {
  required NodeFacts? facts,
  required String? comfyVersion,
}) {
  final min = t.minComfy;
  final tooOld =
      min != null &&
      comfyVersion != null &&
      compareVersions(comfyVersion, min) < 0;
  final int8 = t.tags.contains('Int8');
  if (!t.workflowRead) {
    return TemplateState(
      template: t,
      readiness: tooOld ? TemplateReadiness.tooOld : TemplateReadiness.unread,
      int8: int8,
    );
  }
  final missing = <TemplateFile>[];
  final conflicts = <TemplateFile>[];
  final conflictIn = <TemplateFile, String>{};
  final inSubfolder = <SubfolderCopy>[];
  final notRead = <TemplateFile>[];
  final notReadIn = <String>{};
  for (final file in t.files) {
    final (:spot, :copy) = fileSpotOf(
      index,
      folder: file.directory,
      name: file.name,
      bytes: file.bytes,
    );
    // Its folder read only in part: what the index does not hold by its
    // name may be there all the same (ruling R61).
    final cut = index.cutOf(file.directory);
    switch (spot) {
      case FileSpot.there:
        break;
      case FileSpot.inTheWay:
        missing.add(file);
        // Only a file the app would download is held back by it: one it
        // does not download says so already.
        if (file.downloadable) {
          conflicts.add(file);
          conflictIn[file] = copy!.folder;
        }
      case FileSpot.inSubfolder || FileSpot.missing when cut.isNotEmpty:
        notRead.add(file);
        notReadIn.addAll(cut);
      case FileSpot.inSubfolder:
        inSubfolder.add((file: file, folder: subfolderOf(copy!)));
      case FileSpot.missing:
        missing.add(file);
    }
  }
  String? missingNode;
  if (facts != null) {
    for (final type in t.nodeTypes) {
      if (!facts.nodes.contains(type)) {
        missingNode = type;
        break;
      }
    }
  }
  return TemplateState(
    template: t,
    readiness: tooOld
        ? TemplateReadiness.tooOld
        : missingNode != null
        ? TemplateReadiness.missingNode
        : missing.isNotEmpty
        ? TemplateReadiness.missingFiles
        : notRead.isNotEmpty
        ? TemplateReadiness.filesNotRead
        : inSubfolder.isNotEmpty
        ? TemplateReadiness.inSubfolder
        : TemplateReadiness.ready,
    missing: missing,
    conflicts: conflicts,
    conflictIn: conflictIn,
    inSubfolder: inSubfolder,
    notRead: notRead,
    notReadIn: notReadIn,
    missingNode: missingNode,
    int8: int8,
  );
}

/// Where ComfyUI finds a file a workflow names ([fileSpotOf]).
enum FileSpot {
  /// ComfyUI loads it: at `<f>/<name>` in the first folder of its pair
  /// that holds the name, at its size (any, while nobody said it).
  there,

  /// Another file of the same name is what ComfyUI would load, or sits
  /// where the download would write: a download would not help, and the
  /// app never writes over a file.
  inTheWay,

  /// ComfyUI does not find the name; a copy at its size sits in a
  /// subfolder, which ComfyUI lists as `<sub>/<name>`: in ComfyUI it is
  /// picked in the loader. Never downloaded again.
  inSubfolder,

  /// Not on the disk: the download brings it to `<folder>/<name>`.
  missing,
}

/// Where ComfyUI finds the file [name] a workflow declares in [folder],
/// as its own lookup does it (`folder_paths.get_full_path`, ruling R58):
/// only at `<f>/<name>`, for the folders f of the pair in ComfyUI's order
/// (`unet` before `diffusion_models`, `text_encoders` before `clip`), the
/// first that holds it winning; never in a subfolder. [bytes] is its size
/// once Hugging Face said it; null, the name is enough.
///
/// The file ComfyUI would load at another size is in the way when it sits
/// where the download would write ([folder]) or in a folder ComfyUI reads
/// before it; read after it, the download comes first, and the file is
/// [FileSpot.missing]. Not found by its name, a copy at its size in a
/// subfolder of the pair is [FileSpot.inSubfolder]. [copy] is the file
/// found: the one ComfyUI loads, the one in the way, or the copy.
({FileSpot spot, IndexedFile? copy}) fileSpotOf(
  ModelFolderIndex index, {
  required String folder,
  required String name,
  int? bytes,
}) {
  final order = comfyReadOrder(folder);
  final dest = order.indexOf(folder);
  for (var i = 0; i < order.length; i++) {
    final at = index.files
        .where((f) => f.folder == order[i] && f.relPath == name)
        .firstOrNull;
    if (at == null) continue;
    if (bytes == null || at.bytes == bytes) {
      return (spot: FileSpot.there, copy: at);
    }
    if (i <= dest) return (spot: FileSpot.inTheWay, copy: at);
    break;
  }
  final copy = index
      .inFolder(folder)
      .where(
        (f) =>
            f.relPath.endsWith('/$name') && (bytes == null || f.bytes == bytes),
      )
      .firstOrNull;
  return copy == null
      ? (spot: FileSpot.missing, copy: null)
      : (spot: FileSpot.inSubfolder, copy: copy);
}

/// The folder [f] sits in, as a row says it: «diffusion_models/wan22/».
String subfolderOf(IndexedFile f) {
  final slash = f.relPath.lastIndexOf('/');
  return slash < 0
      ? '${f.folder}/'
      : '${f.folder}/${f.relPath.substring(0, slash)}/';
}

/// Whether [index] holds the file [name] of [folder] anywhere in its folder
/// pair (`<models>/<folder>/**/<name>`, `unet` read as `diffusion_models`
/// and `clip` as `text_encoders`) and, once its size is known ([bytes]), at
/// that size. For a file the app puts in a place of its own (a GGUF
/// version in `unet/<repository>/`), which ComfyUI's loader offers by its
/// path; a file a workflow names by its bare name is judged where ComfyUI
/// finds it ([fileSpotOf]).
bool fileOnDisk(
  ModelFolderIndex index, {
  required String folder,
  required String name,
  int? bytes,
}) => index
    .inFolder(folder)
    .any(
      (f) =>
          (f.relPath == name || f.relPath.endsWith('/$name')) &&
          (bytes == null || f.bytes == bytes),
    );

/// Whether the place the app would write a file to, [destPath] inside
/// [folder], holds a file already: the app never writes over it. For a
/// file with a place of its own, as [fileOnDisk].
bool placeTaken(
  ModelFolderIndex index, {
  required String folder,
  required String destPath,
}) => index.files.any((f) => f.folder == folder && f.relPath == destPath);

/// The nodes only the interface draws: never run, never missing.
const _interfaceNodes = {'Note', 'MarkdownNote', 'Reroute', 'PrimitiveNode'};

/// The type of a subgraph's instance: the id of its definition.
final _subgraphType = RegExp(
  r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
);

/// `2025-11-27`, at the start of a date or a timestamp.
final _isoDay = RegExp(r'^(\d{4})-(\d{2})-(\d{2})');

Object? _json(String body) {
  try {
    return jsonDecode(body);
  } on FormatException {
    return null;
  }
}

String? _text(Object? v) => v is String ? v : null;

List<String> _texts(Object? v) => [
  if (v is List)
    for (final e in v)
      if (e is String) e,
];

/// A count or a size: a whole number, never below zero.
int? _count(Object? v) => v is int && v >= 0 ? v : null;

DateTime? _day(Object? v) {
  final m = v is String ? _isoDay.firstMatch(v) : null;
  if (m == null) return null;
  final year = int.parse(m[1]!);
  final month = int.parse(m[2]!);
  final day = int.parse(m[3]!);
  final date = DateTime(year, month, day);
  // DateTime rolls 2025-02-30 over to March: a day that does not exist is
  // no date.
  return date.year == year && date.month == month && date.day == day
      ? date
      : null;
}

ComfyTemplate? _template(Object? raw, {required String category}) {
  if (raw is! Map) return null;
  final name = raw['name'];
  if (name is! String || name.isEmpty) return null;
  final openSource = raw['openSource'];
  return ComfyTemplate(
    name: name,
    title: _text(raw['title']) ?? name,
    description: _text(raw['description']) ?? '',
    category: category,
    tags: _texts(raw['tags']),
    models: _texts(raw['models']),
    mediaType: _text(raw['mediaType']) ?? '',
    date: _day(raw['date']),
    usage: _count(raw['usage']) ?? 0,
    sizeBytes: _count(raw['size']),
    openSource: openSource is bool ? openSource : null,
    minComfy: _text(raw['minComfyUIVersion']),
  );
}

/// A `models[]` entry: a name and a folder, and a url when it has one.
TemplateFile? _declared(Object? raw) {
  if (raw is! Map) return null;
  final name = raw['name'];
  final directory = raw['directory'];
  if (name is! String || name.isEmpty) return null;
  if (directory is! String || directory.isEmpty) return null;
  final url = raw['url'];
  return TemplateFile(
    name: name,
    directory: directory,
    url: url is String && url.isNotEmpty ? url : null,
  );
}

/// The folder of the pair ComfyUI reads [folder] in that names the pair.
String _pairHead(String folder) => switch (folder) {
  'unet' => 'diffusion_models',
  'clip' => 'text_encoders',
  _ => folder,
};

/// `https://huggingface.co/<owner>/<repo>/resolve/<rev>/<path>`, read. Null
/// for any other address: another scheme, host or port, credentials in
/// it, `blob` instead of `resolve`, an empty or dot segment, an encoded
/// slash or control character, or an escape that is no UTF-8.
({String repo, String revision, String path})? _hfResolve(String? url) {
  final uri = url == null ? null : Uri.tryParse(url);
  if (uri == null ||
      uri.scheme != 'https' ||
      uri.authority != 'huggingface.co') {
    return null;
  }
  final List<String> segments;
  try {
    segments = uri.pathSegments;
  } on FormatException {
    return null;
  }
  if (segments.length < 5 || segments[2] != 'resolve') return null;
  for (final s in segments) {
    if (s.isEmpty ||
        s == '.' ||
        s == '..' ||
        s.contains('/') ||
        s.contains(r'\') ||
        s.codeUnits.any((c) => c < 0x20 || c == 0x7f)) {
      return null;
    }
  }
  return (
    repo: '${segments[0]}/${segments[1]}',
    revision: segments[3],
    path: segments.sublist(4).join('/'),
  );
}

/// A `.safetensors` or `.gguf` by the extension of its last segment.
bool _isWeights(String path) {
  final base = path.substring(path.lastIndexOf('/') + 1);
  final dot = base.lastIndexOf('.');
  return dot > 0 && allowedModelExtensions.contains(base.substring(dot));
}

/// A file name that is no path: no separator, no `..`, no control
/// character ([hasControlCharacter]: dart:io cuts a path at a NUL, and the
/// extension checked would not be the one written).
bool _isPlainName(String name) =>
    name.isNotEmpty &&
    !name.contains('/') &&
    !name.contains(r'\') &&
    !name.contains('..') &&
    !hasControlCharacter(name);
