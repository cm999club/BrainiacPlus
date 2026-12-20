/// I modelli installati, per tipo: la cartella di ComfyUI dice il tipo, il
/// nome del file dice la famiglia. Dart puro: nomi e dimensioni, mai il
/// contenuto.
library;

import '../model_catalog/recipe_state.dart';

/// Il tipo di un modello, con l'etichetta che si legge nella pagina.
enum ModelType {
  checkpoint('Modelli completi'),
  diffusion('Modelli di diffusione'),
  textEncoder('Encoder del testo'),
  vae('VAE'),
  lora('LoRA'),
  upscaler('Upscaler'),
  control('ControlNet e guide'),
  vision('Visione'),
  audio('Audio'),
  other('Altro');

  const ModelType(this.label);
  final String label;
}

/// Le cartelle di pesi di ComfyUI che la app legge, nell'ordine delle
/// specifiche. Tutte le altre (`custom_nodes`, `configs`…) non sono pesi.
const weightFolders = [
  'checkpoints',
  'diffusion_models',
  'unet',
  'text_encoders',
  'clip',
  'vae',
  'vae_approx',
  'loras',
  'upscale_models',
  'latent_upscale_models',
  'controlnet',
  'model_patches',
  'style_models',
  'clip_vision',
  'audio_encoders',
  'detection',
  'background_removal',
  'frame_interpolation',
  'optical_flow',
  'geometry_estimation',
  'embeddings',
];

/// Il tipo dei file di [folder]; null per una cartella che non tiene pesi.
ModelType? modelTypeOfFolder(String folder) => switch (folder) {
  'checkpoints' => ModelType.checkpoint,
  'diffusion_models' || 'unet' => ModelType.diffusion,
  'text_encoders' || 'clip' => ModelType.textEncoder,
  'vae' || 'vae_approx' => ModelType.vae,
  'loras' => ModelType.lora,
  'upscale_models' || 'latent_upscale_models' => ModelType.upscaler,
  'controlnet' || 'model_patches' || 'style_models' => ModelType.control,
  'clip_vision' => ModelType.vision,
  'audio_encoders' => ModelType.audio,
  'detection' ||
  'background_removal' ||
  'frame_interpolation' ||
  'optical_flow' ||
  'geometry_estimation' ||
  'embeddings' => ModelType.other,
  _ => null,
};

/// La famiglia di [f] («Wan 2.2», «TRELLIS.2», «Hunyuan3D», «TripoSR»,
/// «LTX-Video»…) dai segni nel suo percorso; null se non ne ha una.
String? familyOf(IndexedFile f) {
  final path = '${f.folder}/${f.relPath}'.toLowerCase();
  for (final (marks, name) in videoFamilyMarks) {
    if (marks.any(path.contains)) return name;
  }
  for (final (marks, name) in threeDFamilyMarks) {
    if (marks.every(path.contains)) return name;
  }
  return null;
}

/// La famiglia di [f] col suo genere, come si legge nella pagina: «Video
/// (Wan 2.2)», «3D (TRELLIS.2)»; null se [familyOf] non ne trova una.
String? familyLabelOf(IndexedFile f) {
  final family = familyOf(f);
  if (family == null) return null;
  final isVideo = videoFamilyMarks.any((m) => m.$2 == family);
  return '${isVideo ? 'Video' : '3D'} ($family)';
}

/// Un file installato, col suo tipo e le funzioni che lo usano.
class InstalledModel {
  const InstalledModel({
    required this.file,
    required this.type,
    this.family,
    this.usedBy = const [],
  });

  final IndexedFile file;
  final ModelType type;
  final String? family;

  /// Le funzioni che lo usano; vuoto = nessuna nota (la pagina lo dice).
  final List<String> usedBy;
}

/// I file di un tipo e il loro peso insieme.
class ModelTypeGroup {
  const ModelTypeGroup({
    required this.type,
    required this.bytes,
    required this.files,
  });

  final ModelType type;
  final int bytes;
  final List<InstalledModel> files;
}

/// The folder ComfyUI reads [folder] in, its pair merged: `unet` is
/// `diffusion_models`, `clip` is `text_encoders`.
String pairHead(String folder) => switch (folder) {
  'unet' => 'diffusion_models',
  'clip' => 'text_encoders',
  _ => folder,
};

/// I file di [index] per tipo. Ogni tipo c'è, vuoto o no, nell'ordine
/// dell'enum. [usedBy] ha per chiave `<cartella>/<nome file>`, con `unet`
/// letta come `diffusion_models` e `clip` come `text_encoders`.
List<ModelTypeGroup> installedByType(
  ModelFolderIndex index, {
  required Map<String, List<String>> usedBy,
}) {
  final byType = {for (final t in ModelType.values) t: <InstalledModel>[]};
  for (final f in index.files) {
    final type = modelTypeOfFolder(f.folder) ?? ModelType.other;
    byType[type]!.add(
      InstalledModel(
        file: f,
        type: type,
        family: familyOf(f),
        usedBy: usedBy['${pairHead(f.folder)}/${f.fileName}'] ?? const [],
      ),
    );
  }
  return [
    for (final t in ModelType.values)
      ModelTypeGroup(
        type: t,
        bytes: byType[t]!.fold(0, (sum, m) => sum + m.file.bytes),
        files: byType[t]!,
      ),
  ];
}
