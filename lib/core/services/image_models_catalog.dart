/// I file dei modelli di immagine sul disco, per ComfyUI: nomi e dimensioni,
/// mai il contenuto. Dice quali file delle ricette ci sono già, anche
/// quando ComfyUI è spento, e cos'altro tiene la cartella.
///
/// Non segue i link simbolici: un link dentro la cartella dei modelli è
/// ignorato, e così una cartella scelta per sbaglio non fa leggere il resto
/// del disco.
library;

import 'dart:io';

import '../image_engine/model_types.dart';
import '../model_catalog/io/hf_file_download.dart';
import '../model_catalog/recipe_state.dart';
import 'package:brainiac_plus/core/platform/user_home.dart';

/// Di quale cartella di ComfyUI è un file: la cartella dice il tipo.
enum ImageModelKind {
  /// `checkpoints/`: modelli completi (SD 1.5, SDXL…).
  checkpoints,

  /// `unet/`: solo il modello di diffusione, di solito GGUF.
  unet,

  /// `diffusion_models/`: modelli di diffusione dei modelli più recenti.
  diffusion,
}

/// Un file del disco: [name] è il percorso relativo alla sua cartella, con
/// le barre `/`, come ComfyUI lo chiama in `ckpt_name` (es.
/// `sdxl/juggernaut.safetensors`).
class ImageModelFile {
  const ImageModelFile({
    required this.name,
    required this.kind,
    required this.sizeBytes,
  });

  final String name;
  final ImageModelKind kind;
  final int sizeBytes;
}

/// Il risultato di un elenco: i file trovati, se è stato troncato al tetto,
/// e il motivo quando non c'è nessuna cartella da leggere.
class ImageModelListing {
  const ImageModelListing(this.files, {this.truncated = false, this.reason});

  final List<ImageModelFile> files;
  final bool truncated;
  final String? reason;
}

class ImageModelsCatalog {
  ImageModelsCatalog({
    String? root,
    String? partsDir,
    this.cap = 200,
    this.maxDepth = 3,
  }) : root = root ?? defaultRoot(),
       partsDir = partsDir ?? HfFileDownloader.defaultPartsDir();

  /// Dove aspettano i file scaricati a metà (`<sha256>.part`): la cartella
  /// della app, non quella dei modelli.
  final String partsDir;

  /// Il tetto di voci: oltre, l'elenco si ferma e lo dice.
  final int cap;

  /// Quanto in fondo si scende dentro una cartella (`sdxl/…` è profondità 1).
  final int maxDepth;

  /// La cartella di ComfyUI sul disco: `~/ai/models/comfyui`.
  final String root;

  /// Le cartelle lette e il tipo di ciascuna.
  static const folders = <String, ImageModelKind>{
    'checkpoints': ImageModelKind.checkpoints,
    'unet': ImageModelKind.unet,
    'diffusion_models': ImageModelKind.diffusion,
  };

  /// Le estensioni dei file dei modelli: il resto (README, `put_…_here`,
  /// file di log) non è un modello.
  static const extensions = {
    '.safetensors',
    '.ckpt',
    '.pt',
    '.pth',
    '.bin',
    '.gguf',
    '.sft',
  };

  static String defaultRoot() {
    final home = userHomeDir() ?? '';
    return '$home/ai/models/comfyui';
  }

  /// Elenca i modelli delle tre cartelle. Mai un'eccezione: una cartella che
  /// manca, o che non si legge, è semplicemente vuota, e non ferma le altre.
  /// Il motivo dice quando nessuna cartella si può leggere: o perché non c'è,
  /// o perché è un link simbolico, che non si segue.
  Future<ImageModelListing> list() async {
    final files = <ImageModelFile>[];
    final linked = <String>[];
    var truncated = false;
    var found = 0;
    for (final entry in folders.entries) {
      try {
        final dir = '$root/${entry.key}';
        // Una cartella che è un link non si apre: non si esce dalla radice.
        final type = await FileSystemEntity.type(dir, followLinks: false);
        if (type == FileSystemEntityType.link) {
          linked.add(entry.key);
          continue;
        }
        if (type != FileSystemEntityType.directory) continue;
        found++;
        truncated = await _collect(
          Directory(dir),
          relative: '',
          depth: 0,
          kind: entry.value,
          out: files,
        );
      } catch (_) {
        // Cartella illeggibile o sparita a metà: quello che si è letto resta,
        // e le altre cartelle si leggono lo stesso.
      }
      if (truncated) break;
    }
    files.sort((a, b) {
      final byKind = a.kind.index.compareTo(b.kind.index);
      return byKind != 0 ? byKind : a.name.compareTo(b.name);
    });
    final String? reason;
    if (found > 0) {
      reason = null;
    } else if (linked.isNotEmpty) {
      final paths = [for (final k in linked) '$root/$k'].join(', ');
      reason = linked.length == 1
          ? 'La cartella $paths è un link simbolico: la app non lo segue'
          : 'Le cartelle $paths sono link simbolici: la app non li segue';
    } else {
      reason = 'Nessuna cartella di modelli in $root';
    }
    return ImageModelListing(files, truncated: truncated, reason: reason);
  }

  /// Aggiunge in [out] i modelli di [dir] e delle sue sottocartelle, fino a
  /// [maxDepth]. True quando il tetto è stato raggiunto (e l'elenco è
  /// troncato). Una sottocartella illeggibile si salta: le altre restano.
  Future<bool> _collect(
    Directory dir, {
    required String relative,
    required int depth,
    required ImageModelKind kind,
    required List<ImageModelFile> out,
    int? cap,
  }) async {
    final limit = cap ?? this.cap;
    await for (final entity in dir.list(followLinks: false)) {
      // Un link, verso un file o una cartella, non si segue e non si conta.
      if (entity is Link) continue;
      final base = entity.uri.pathSegments.where((s) => s.isNotEmpty).last;
      final name = relative.isEmpty ? base : '$relative/$base';
      if (entity is Directory) {
        if (depth + 1 > maxDepth) continue;
        var full = false;
        try {
          full = await _collect(
            entity,
            relative: name,
            depth: depth + 1,
            kind: kind,
            out: out,
            cap: limit,
          );
        } catch (_) {
          // Sottocartella senza permesso di lettura: si salta, si va avanti.
          continue;
        }
        if (full) return true;
        continue;
      }
      if (entity is! File) continue;
      if (!_isModelFile(base)) continue;
      // Il tetto è pieno e ne arriva un altro: l'elenco è troncato davvero.
      if (out.length >= limit) return true;
      try {
        final size = (await entity.stat()).size;
        out.add(ImageModelFile(name: name, kind: kind, sizeBytes: size));
      } catch (_) {
        // Il file è sparito o non si legge: non entra nell'elenco.
      }
    }
    return false;
  }

  /// Il tetto di file di [index] per cartella: oltre, quella cartella si
  /// ferma, e l'indice lo dice ([ModelFolderIndex.cutFolders]).
  static const indexCap = modelFolderCap;

  /// Nomi e dimensioni dei modelli nelle cartelle di [weightFolders], fino a
  /// [maxDepth] livelli e a [indexCap] file per cartella, senza mai seguire
  /// un link: una cartella piena non nasconde le altre (ruling R61), e
  /// quelle lette solo in parte sono in `cutFolders`. Per sapere quali
  /// ricette sono pronte e cos'altro c'è. Mai un'eccezione: una radice che
  /// manca, o che è un link, dà un indice vuoto con `rootExists` falso; una
  /// cartella illeggibile si salta. Con i `.part` in attesa in [partsDir],
  /// per SHA-256.
  Future<ModelFolderIndex> index() async {
    final partials = await _partials();
    final FileSystemEntityType rootType;
    try {
      rootType = await FileSystemEntity.type(root, followLinks: false);
    } catch (_) {
      return ModelFolderIndex(rootExists: false, partials: partials);
    }
    if (rootType != FileSystemEntityType.directory) {
      return ModelFolderIndex(
        rootExists: false,
        rootIsLink: rootType == FileSystemEntityType.link,
        partials: partials,
      );
    }
    final found = <ImageModelFile>[];
    final files = <IndexedFile>[];
    final cut = <String>{};
    for (final folder in weightFolders) {
      found.clear();
      try {
        final dir = '$root/$folder';
        final type = await FileSystemEntity.type(dir, followLinks: false);
        if (type != FileSystemEntityType.directory) continue;
        final full = await _collect(
          Directory(dir),
          relative: '',
          depth: 0,
          kind: ImageModelKind.checkpoints,
          out: found,
          cap: indexCap,
        );
        if (full) cut.add(folder);
      } catch (_) {
        // Cartella illeggibile o sparita a metà: quello che si è letto resta.
      }
      found.sort((a, b) => a.name.compareTo(b.name));
      for (final f in found) {
        files.add(
          IndexedFile(folder: folder, relPath: f.name, bytes: f.sizeBytes),
        );
      }
    }
    return ModelFolderIndex(
      rootExists: true,
      files: files,
      partials: partials,
      cutFolders: cut,
    );
  }

  static final _partName = RegExp(r'^([0-9a-f]{64})\.part$');

  /// I `.part` di [partsDir], per SHA-256: solo file veri, mai un link.
  /// Una cartella che manca, o che non si legge, non ne ha.
  Future<Map<String, int>> _partials() async {
    final out = <String, int>{};
    try {
      final dir = Directory(partsDir);
      if (await FileSystemEntity.type(partsDir, followLinks: false) !=
          FileSystemEntityType.directory) {
        return out;
      }
      await for (final entity in dir.list(followLinks: false)) {
        if (entity is! File) continue;
        final name = entity.uri.pathSegments.last;
        final m = _partName.firstMatch(name);
        if (m == null) continue;
        try {
          out[m.group(1)!] = (await entity.stat()).size;
        } catch (_) {
          // Sparito nel frattempo.
        }
      }
    } catch (_) {
      // Cartella illeggibile: nessun .part.
    }
    return out;
  }

  static bool _isModelFile(String name) {
    final dot = name.lastIndexOf('.');
    if (dot <= 0) return false;
    return extensions.contains(name.substring(dot).toLowerCase());
  }
}
