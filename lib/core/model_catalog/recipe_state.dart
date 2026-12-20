/// Where each ComfyUI recipe stands on this machine: which of its files are
/// on the disk, which ComfyUI's loaders see, what is missing and what the
/// rest of the models folder holds (spec 2026-11-20-images-settings,
/// «Creare immagini»).
///
/// Pure Dart: the folder is read elsewhere (`ImageModelsCatalog.index`) and
/// arrives here as an index of names and sizes. A file counts as there by
/// its name and its exact size; the SHA-256 is checked when the app
/// downloads it, never by reading gigabytes again to draw a row.
library;

import 'figures.dart';
import 'image_catalog.dart';
import 'model_catalog_entry.dart';

/// A model file found in the models folder.
class IndexedFile {
  const IndexedFile({
    required this.folder,
    required this.relPath,
    required this.bytes,
  });

  /// The top folder it sits in: `checkpoints`, `unet`, `vae`…
  final String folder;

  /// Its path inside [folder], with '/' separators, as ComfyUI's loaders
  /// name it («flux/flux1-dev-Q6_K.gguf»).
  final String relPath;
  final int bytes;

  String get fileName => relPath.split('/').last;
}

/// How many model files the app reads in each folder of ComfyUI's models
/// (ruling R61): beyond it, the folder is read only in part
/// ([ModelFolderIndex.cutFolders]).
const modelFolderCap = 400;

/// «la cartella loras ha più di 400 file, la app ne legge 400»; for more
/// than one, «le cartelle checkpoints e loras hanno più di 400 file, la app
/// ne legge 400 per cartella». [folders] are read only in part.
String cutFoldersWords(Iterable<String> folders) {
  final names = folders.toList()..sort();
  if (names.length == 1) {
    return 'la cartella ${names.single} ha più di $modelFolderCap file, la '
        'app ne legge $modelFolderCap';
  }
  final last = names.removeLast();
  return 'le cartelle ${names.join(', ')} e $last hanno più di '
      '$modelFolderCap file, la app ne legge $modelFolderCap per cartella';
}

/// «1 file non letto: la cartella loras ha più di 400 file, la app ne
/// legge 400»: [files] declared files that [folders], read only in part,
/// may hold beyond what was read. Never «manca»: nothing is downloaded for
/// them.
String notReadLine(int files, Iterable<String> folders) =>
    '$files file ${files == 1 ? 'non letto' : 'non letti'}: '
    '${cutFoldersWords(folders)}';

/// What the models folder holds: names and sizes, never contents.
class ModelFolderIndex {
  const ModelFolderIndex({
    required this.rootExists,
    this.rootIsLink = false,
    this.files = const [],
    this.partials = const {},
    this.cutFolders = const {},
  });

  /// The folders whose reading stopped at [modelFolderCap] files (ruling
  /// R61): what they hold beyond it is not known. A file the index does not
  /// hold in one of them is not read, never missing.
  final Set<String> cutFolders;

  /// The folders ComfyUI reads for [folder] (its pair) that were read only
  /// in part; empty when it was read whole.
  Set<String> cutOf(String folder) =>
      _pairOf(folder).where(cutFolders.contains).toSet();

  /// The models folder is there, as a real folder (not a link).
  final bool rootExists;

  /// It is not read because it is a symbolic link, which the app never
  /// follows (a folder moved to another disk, or a planted link): not the
  /// same as a missing folder, and the rows say which.
  final bool rootIsLink;
  final List<IndexedFile> files;

  /// The bytes waiting in the app's downloads folder, by the SHA-256 of
  /// the file they are the start of (`<sha256>.part`).
  final Map<String, int> partials;

  /// The files ComfyUI reads for [folder]: it merges `unet` with
  /// `diffusion_models`, and `text_encoders` with `clip`.
  Iterable<IndexedFile> inFolder(String folder) {
    final pair = _pairOf(folder);
    return files.where((f) => pair.contains(f.folder));
  }
}

Set<String> _pairOf(String folder) => switch (folder) {
  'unet' || 'diffusion_models' => const {'unet', 'diffusion_models'},
  'text_encoders' || 'clip' => const {'text_encoders', 'clip'},
  _ => {folder},
};

/// The folders ComfyUI reads for [folder], in its order
/// (`folder_paths.folder_names_and_paths` of ComfyUI 0.46): `unet` before
/// `diffusion_models`, `text_encoders` before `clip`, whichever of the two
/// is named (ComfyUI maps `unet` to `diffusion_models` and `clip` to
/// `text_encoders`). Its `get_full_path` returns the first folder that
/// holds a file at the path asked (ruling R58). Any other folder alone:
/// the app reads no other folder of a pair (ComfyUI's `t2i_adapter` beside
/// `controlnet`).
List<String> comfyReadOrder(String folder) => switch (folder) {
  'unet' || 'diffusion_models' => const ['unet', 'diffusion_models'],
  'text_encoders' || 'clip' => const ['text_encoders', 'clip'],
  _ => [folder],
};

/// The folder [f] sits in, as a row says it: «unet», «checkpoints/sd15».
String folderOf(IndexedFile f) {
  final slash = f.relPath.lastIndexOf('/');
  return slash < 0 ? f.folder : '${f.folder}/${f.relPath.substring(0, slash)}';
}

/// The ComfyUI node whose list names a file of [folder]: a GGUF diffusion
/// model needs ComfyUI-GGUF's loader; DualCLIPLoader lists the same
/// encoders as CLIPLoader. Empty for a folder no recipe uses.
String loaderFor(String folder, String fileName) => switch (folder) {
  'checkpoints' => 'CheckpointLoaderSimple',
  'unet' || 'diffusion_models' =>
    fileName.toLowerCase().endsWith('.gguf') ? 'UnetLoaderGGUF' : 'UNETLoader',
  'text_encoders' || 'clip' => 'CLIPLoader',
  'vae' => 'VAELoader',
  'loras' => 'LoraLoaderModelOnly',
  _ => '',
};

/// One file of a recipe, as this machine has it.
class RecipeFileState {
  const RecipeFileState({
    required this.file,
    this.found,
    this.listed,
    this.noLoader,
    this.conflict,
    this.conflictIn,
    this.notReadIn = const {},
    this.partBytes = 0,
    this.leftoverBytes = 0,
  });

  final ModelFile file;

  /// The copy on the disk, at the file's size, that ComfyUI finds at its
  /// [IndexedFile.relPath] (its own path, its bare name or another
  /// subfolder, [recipeStateOf]): the path the trial graph names. Null
  /// when there is none.
  final IndexedFile? found;

  /// Whether ComfyUI's loader lists it; null when that is not known
  /// (ComfyUI off, or the node absent) or the file is not there.
  final bool? listed;

  /// On the disk, but the node that loads it ([loaderFor]) is not among
  /// ComfyUI's nodes, once they are read (ruling R62): ComfyUI-GGUF that
  /// does not load leaves no UnetLoaderGGUF. ComfyUI cannot load it.
  final String? noLoader;

  /// «Esiste già un ae.safetensors diverso»: another file sits where the
  /// download would go, or where ComfyUI reads first, and it is never
  /// overwritten.
  final String? conflict;

  /// The folder of the file in [conflict]: «unet» for a diffusion model
  /// hidden by one of its name there, «checkpoints/sd15» for one at its
  /// place. The rows say it (C2, C5).
  final String? conflictIn;

  /// Not found, in a folder read only in part (ruling R61): these folders
  /// may hold it beyond what was read. Never missing, never downloaded.
  final Set<String> notReadIn;

  /// Not found where the folder was read only in part ([notReadIn]).
  bool get notRead => notReadIn.isNotEmpty;

  /// The bytes of a missing file already downloaded, waiting in its
  /// `.part` for «Riprova» (never more than the file).
  final int partBytes;

  /// The `.part` of a file that is already on the disk (it came some other
  /// way): of no use, and room taken on the disk.
  final int leftoverBytes;

  bool get onDisk => found != null;

  /// What a download still has to bring of it: nothing for a file not
  /// read, which is not downloaded.
  int get bytesLeft => onDisk || notRead ? 0 : file.bytes - partBytes;
}

/// A recipe on this machine: each file's state, and the row's headline.
class RecipeState {
  const RecipeState({required this.recipe, required this.files});

  final ModelCatalogEntry recipe;
  final List<RecipeFileState> files;

  /// Every file on the disk, and no loader that says it does not see one,
  /// nor one ComfyUI lacks ([RecipeFileState.noLoader]). A recipe without
  /// files (gated) is never ready.
  bool get ready =>
      files.isNotEmpty &&
      files.every((f) => f.onDisk && f.listed != false && f.noLoader == null);

  /// The files to download: not on the disk, and not in a folder read only
  /// in part ([notRead]).
  List<ModelFile> get missing => [
    for (final f in files)
      if (!f.onDisk && !f.notRead) f.file,
  ];

  /// The files not found in a folder read only in part (ruling R61).
  List<RecipeFileState> get notRead => [
    for (final f in files)
      if (f.notRead) f,
  ];

  /// What a download still has to bring: the missing files, less what
  /// their `.part`s already hold. The disk check and the button count
  /// this: the bytes of a `.part` already take room on the disk.
  int get missingBytes => files.fold(0, (sum, f) => sum + f.bytesLeft);

  /// The bytes of the missing files already downloaded.
  int get partialBytes => files.fold(
    0,
    (sum, f) => f.onDisk || f.notRead ? sum : sum + f.partBytes,
  );

  /// The files on the disk that still have a `.part` in the app's
  /// downloads folder: «Resta un file parziale di N GB».
  List<ModelFile> get leftovers => [
    for (final f in files)
      if (f.leftoverBytes > 0) f.file,
  ];

  /// What those `.part`s take on the disk.
  int get leftoverBytes => files.fold(0, (sum, f) => sum + f.leftoverBytes);

  /// The first missing file whose place another file holds: the download
  /// would bring the others and then stop there, every time.
  RecipeFileState? get conflict {
    for (final f in files) {
      if (!f.onDisk && f.conflict != null) return f;
    }
    return null;
  }

  /// «Pronta · 6,5 GB», «Mancano 2 file · 19 GB (il VAE c'è già)», «1 file
  /// non letto: la cartella loras ha più di 400 file, la app ne legge 400»
  /// ([notReadLine]), or «Sul disco, ma ComfyUI non lo vede ancora». A
  /// recipe without files says only its size. What is missing counts what
  /// is left to download, and says what already arrived.
  String get headline {
    if (files.isEmpty) return '${sizeGb(recipe.downloadBytes)} GB';
    final lacking = missing;
    if (lacking.isNotEmpty) {
      final present = [
        for (final f in files)
          if (f.onDisk) f.file,
      ];
      final vaeOnly =
          present.isNotEmpty && present.every((f) => f.folder == 'vae');
      final partial = partialBytes;
      final inTheWay = conflict;
      final notes = [
        if (inTheWay != null) "c'è già un ${inTheWay.file.fileName} diverso",
        if (vaeOnly) "il VAE c'è già",
        if (partial > 0) '${sizeGb(partial)} GB già scaricati',
      ];
      return 'Mancano ${lacking.length} file · ${sizeGb(missingBytes)} GB'
          '${notes.isEmpty ? '' : ' (${notes.join(', ')})'}';
    }
    final unread = notRead;
    if (unread.isNotEmpty) {
      return notReadLine(unread.length, {
        for (final f in unread) ...f.notReadIn,
      });
    }
    final noLoader = files
        .map((f) => f.noLoader)
        .whereType<String>()
        .firstOrNull;
    if (noLoader != null) {
      return noLoader == 'UnetLoaderGGUF'
          ? 'Sul disco, ma serve il nodo ComfyUI-GGUF'
          : 'Sul disco, ma questo ComfyUI non ha il nodo $noLoader';
    }
    if (files.any((f) => f.listed == false)) {
      return 'Sul disco, ma ComfyUI non lo vede ancora';
    }
    return 'Pronta · ${sizeGb(recipe.weightsBytes)} GB';
  }
}

/// Where [recipe] stands with [index] on the disk and, when ComfyUI
/// answered, the names its loaders list ([loaderNames], node → names) and
/// the nodes it has ([nodes], once `/object_info` is read): a file whose
/// loader is not among them is not ready ([RecipeFileState.noLoader],
/// ruling R62). Null [nodes] judge nothing.
///
/// Each file is looked up as ComfyUI finds a path (ruling R71, after C5
/// and R58): a copy of its name at some path R in its folder pair is the
/// file when ComfyUI resolves R to that very copy, at the file's size:
/// the first folder of the pair, in ComfyUI's order ([comfyReadOrder]),
/// that holds a file at R. The paths tried, the first that works winning:
/// its own (the catalog's, where the download writes), its bare name
/// (where ComfyUI's own download and a workflow's «Scarica i mancanti» put
/// it), then the other subfolders that hold its name, in order. The trial
/// graph names that path ([RecipeFileState.found]).
///
/// With no copy that works, another file at its own path is in the way (a
/// conflict, [RecipeFileState.conflictIn]) where ComfyUI reads it before
/// the folder the download writes to, or there itself; read after it, the
/// download comes first, and the file is missing.
RecipeState recipeStateOf(
  ModelCatalogEntry recipe,
  ModelFolderIndex index, {
  Map<String, Set<String>>? loaderNames,
  Set<String>? nodes,
}) {
  final states = <RecipeFileState>[];
  for (final file in recipe.files) {
    final order = comfyReadOrder(file.folder);
    // The file ComfyUI finds at [relPath], and the place of its folder in
    // [order]: as its `get_full_path`, the first folder that holds one.
    ({int at, IndexedFile file})? resolve(String relPath) {
      for (var i = 0; i < order.length; i++) {
        final at = index.files
            .where((f) => f.folder == order[i] && f.relPath == relPath)
            .firstOrNull;
        if (at != null) return (at: i, file: at);
      }
      return null;
    }

    final name = file.fileName;
    final candidates = <String>{
      file.path,
      name,
      ...[
        for (final f in index.inFolder(file.folder))
          if (f.relPath.endsWith('/$name')) f.relPath,
      ]..sort(),
    };
    IndexedFile? found;
    for (final relPath in candidates) {
      final hit = resolve(relPath)?.file;
      if (hit != null && hit.bytes == file.bytes) {
        found = hit;
        break;
      }
    }
    IndexedFile? inTheWay;
    if (found == null) {
      // Its own path holds another file where ComfyUI reads it first, or
      // where the download would write.
      final hit = resolve(file.path);
      if (hit != null && hit.at <= order.indexOf(file.folder)) {
        inTheWay = hit.file;
      }
    }
    bool? listed;
    String? noLoader;
    if (found != null) {
      final loader = loaderFor(file.folder, file.fileName);
      if (nodes != null && loader.isNotEmpty && !nodes.contains(loader)) {
        noLoader = loader;
      } else if (loaderNames != null) {
        listed = loaderNames[loader]?.contains(found.relPath);
      }
    }
    final conflict = inTheWay == null
        ? null
        : 'Esiste già un ${file.fileName} diverso';
    // Not found where a folder was read only in part: it may be there.
    final notReadIn = found == null && conflict == null
        ? index.cutOf(file.folder)
        : const <String>{};
    // A .part longer than its file is thrown away by the next try.
    final part = index.partials[file.sha256] ?? 0;
    states.add(
      RecipeFileState(
        file: file,
        found: found,
        listed: listed,
        noLoader: noLoader,
        conflict: conflict,
        conflictIn: inTheWay == null ? null : folderOf(inTheWay),
        notReadIn: notReadIn,
        partBytes: found == null && part <= file.bytes ? part : 0,
        leftoverBytes: found == null ? 0 : part,
      ),
    );
  }
  return RecipeState(recipe: recipe, files: states);
}

/// «7,5 GB in più dopo Z-Image Turbo»: what [r] adds once [earlier] is
/// downloaded, when both miss a file they share; null otherwise.
String? afterLine(RecipeState r, RecipeState earlier) {
  final theirs = {
    for (final f in earlier.missing)
      if (f.sharedKey != null) f.sharedKey,
  };
  var shared = 0;
  for (final f in r.files) {
    final key = f.file.sharedKey;
    if (!f.onDisk && key != null && theirs.contains(key)) shared += f.bytesLeft;
  }
  if (shared == 0) return null;
  return '${sizeGb(r.missingBytes - shared)} GB in più dopo '
      '${earlier.recipe.title}';
}

/// The video families, the first that matches winning: a video family is
/// told by any of its marks in the lowercase path («folder/relPath»). The
/// one reader is `familyOf` (`lib/core/image_engine/model_types.dart`), the
/// one place that names a file's family («Wan 2.2»).
const videoFamilyMarks = [
  (['wan2.2', 'wan22'], 'Wan 2.2'),
  (['wan2.1', 'wan_2.1', 'wan21'], 'Wan 2.1'),
  (['ltx'], 'LTX-Video'),
];

/// The 3D families, read by `familyOf` too: one is told by ALL of its marks
/// in the lowercase path.
const threeDFamilyMarks = [
  (['trellis2'], 'TRELLIS.2'),
  (['hunyuan', '3d'], 'Hunyuan3D'),
  (['triposr'], 'TripoSR'),
];

/// The recipe a saved `imageModel` stands for: `recipe:<id>`, or a legacy
/// file name (its path or its name) of a recipe made of one checkpoint,
/// so the saved «sd15/v1-5-pruned-emaonly-fp16.safetensors» reads as SD
/// 1.5. Null for anything else.
ModelCatalogEntry? recipeForImageModel(String imageModel) {
  final name = imageModel.trim();
  if (name.isEmpty) return null;
  final recipes = recipeEntries;
  if (name.startsWith('recipe:')) {
    final id = name.substring('recipe:'.length);
    for (final r in recipes) {
      if (r.id == id) return r;
    }
    return null;
  }
  for (final r in recipes) {
    if (r.files.length != 1) continue;
    final file = r.files.single;
    if (file.folder != 'checkpoints') continue;
    if (file.path == name || file.fileName == name) return r;
  }
  return null;
}
