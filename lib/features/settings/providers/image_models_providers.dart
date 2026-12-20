import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/model_catalog/image_catalog.dart';
import '../../../core/model_catalog/io/port_exposure_reader.dart';
import '../../../core/model_catalog/machine_profile.dart';
import '../../../core/model_catalog/model_catalog_entry.dart' show ModelFile;
import '../../../core/model_catalog/port_exposure.dart';
import '../../../core/model_catalog/recipe_state.dart';
import '../../../core/services/comfyui_client.dart';
import '../../../core/services/image_models_catalog.dart';
import '../models/extended_settings.dart';
import 'extended_settings_provider.dart';
import 'image_engine_providers.dart' show comfyNodeFactsProvider;
import 'machine_providers.dart';
import 'model_downloads_provider.dart';
import 'package:brainiac_plus/core/platform/user_home.dart';

/// Cosa dice di sé ComfyUI all'indirizzo [endpoint] (`/system_stats`);
/// null quando non risponde. Letto solo quando il motore di immagini è
/// ComfyUI; «Controlla di nuovo» lo rilegge. Nei test si sostituisce con un
/// valore finto.
final comfyStatsProvider = FutureProvider.autoDispose
    .family<ComfySystemStats?, String>(
      (ref, endpoint) => ComfyUiClient(endpoint).systemStats(),
    );

/// I file che vedono i caricatori di ComfyUI all'indirizzo [endpoint].
/// Chiesti solo quando `/system_stats` ha risposto: un ComfyUI spento non
/// riceve sette GET in più.
final comfyLoadersProvider = FutureProvider.autoDispose
    .family<ComfyLoaders?, String>((ref, endpoint) async {
      final stats = await ref.watch(comfyStatsProvider(endpoint).future);
      if (stats == null) return null;
      return ComfyUiClient(endpoint).loaders();
    });

/// Se la porta [port] di ComfyUI ascolta su tutte le interfacce (0.0.0.0 o
/// ::), dalle tabelle dei socket del kernel (`comfyListensEverywhere`):
/// senza password, la LAN può usarlo.
final comfyExposedProvider = FutureProvider.autoDispose.family<bool, int>(
  (ref, port) => comfyListensEverywhere(port),
);

/// Se c'è `~/ai/compose/comfy.yml`, il file che avvia ComfyUI: senza, la
/// scheda non dà un comando che non funzionerebbe. La app non lo crea mai.
final comfyComposeExistsProvider = Provider<bool>((ref) {
  final home = userHomeDir() ?? '';
  if (home.isEmpty) return false;
  return File('$home/ai/compose/comfy.yml').existsSync();
});

/// Se `~/ai/compose/comfy.yml` pubblica la porta [port] su tutte le
/// interfacce (`"8188:8188"`, senza indirizzo): solo allora la scheda dà
/// la riga di quel file da cambiare. Su questa macchina lega il loopback
/// (`"127.0.0.1:8188:8188"`), e un ComfyUI che risponde dalla rete è un
/// altro, avviato a mano. La app non lo modifica mai.
final comfyComposePublishesProvider = Provider.family<bool, int>((ref, port) {
  final home = userHomeDir() ?? '';
  if (home.isEmpty) return false;
  try {
    return composePublishesEverywhere(
      File('$home/ai/compose/comfy.yml').readAsStringSync(),
      port,
    );
  } on FileSystemException {
    return false;
  }
});

/// Quello che ComfyUI dice di sé, per giudicare le ricette: solo quando il
/// motore di immagini è ComfyUI e il suo indirizzo è accettato, altrimenti
/// null senza chiedere nulla. La scheda è chiamata col nome del profilo
/// quando la sua VRAM è quella della GPU discreta (ComfyUI chiama la R9700
/// «AMD Radeon Graphics»), altrimenti col proprio. Separato da
/// `softwareFactsProvider`, così la scheda del lettore non bussa mai a
/// ComfyUI.
final comfyFactsProvider = Provider.autoDispose<ComfyFacts?>((ref) {
  final (backend, endpoint) = ref.watch(
    extendedSettingsProvider.select((s) => (s.imageBackend, s.imageEndpoint)),
  );
  if (backend != ExtendedAppSettings.imageBackendComfyui) return null;
  if (ComfyUiClient.refusalFor(endpoint) != null) return null;
  final stats = ref.watch(comfyStatsProvider(endpoint)).valueOrNull;
  if (stats == null) return null;
  final loaders = ref.watch(comfyLoadersProvider(endpoint)).valueOrNull;
  final card = ref.watch(machineProfileProvider).valueOrNull?.usableGpu;
  final matched = card == null ? null : stats.deviceFor(card.vramBytes);
  final device = matched ?? stats.deviceFor(null);
  return ComfyFacts(
    version: stats.version,
    torchRocm: stats.torchRocm,
    torchCuda: stats.torchCuda,
    nodes: loaders?.nodes ?? const {},
    gpuShortName: matched != null ? card!.shortName : device?.name,
    gpuFreeBytes: device?.vramFree,
  );
});

/// Cosa c'è nella cartella dei modelli di ComfyUI (`~/ai/models/comfyui`):
/// nomi e dimensioni, letti senza seguire link. Si rilegge dopo ogni
/// ricetta scaricata.
final modelFolderIndexProvider = FutureProvider.autoDispose<ModelFolderIndex>(
  (ref) => ImageModelsCatalog().index(),
);

/// Dove sta ogni ricetta su questa macchina: dal disco e, quando il motore
/// di immagini è ComfyUI, da quello che i suoi caricatori vedono e dai nodi
/// che ha, una volta letti (ruling R62: senza il nodo che carica un suo
/// file, una ricetta non è pronta, dovunque lo si chieda).
final recipeStatesProvider =
    Provider.autoDispose<AsyncValue<List<RecipeState>>>((ref) {
      final index = ref.watch(modelFolderIndexProvider);
      final (backend, endpoint) = ref.watch(
        extendedSettingsProvider.select(
          (s) => (s.imageBackend, s.imageEndpoint),
        ),
      );
      Map<String, Set<String>>? names;
      Set<String>? nodes;
      if (backend == ExtendedAppSettings.imageBackendComfyui &&
          ComfyUiClient.refusalFor(endpoint) == null) {
        names = ref.watch(comfyLoadersProvider(endpoint)).valueOrNull?.names;
        nodes = ref.watch(comfyNodeFactsProvider).valueOrNull?.nodes;
      }
      return index.whenData(
        (i) => [
          for (final recipe in recipeEntries)
            recipeStateOf(recipe, i, loaderNames: names, nodes: nodes),
        ],
      );
    });

/// ComfyUI's models folder and the home it sits under (for «~/…»). Tests
/// hand in a fixed pair.
final imageModelsFolderProvider = Provider<({String path, String home})>(
  (ref) => (path: ImageModelsCatalog.defaultRoot(), home: userHomeDir() ?? ''),
);

/// «Elimina»: the `.part`s of [files], already on the disk, go; the folder
/// and its disk are read again. One rule for the recipe rows and the models
/// page.
void dropLeftovers(WidgetRef ref, Iterable<ModelFile> files) {
  final downloader = ref.read(hfFileDownloaderProvider);
  for (final file in files) {
    downloader.deletePart(file);
  }
  ref.invalidate(modelFolderIndexProvider);
  ref.invalidate(diskFreeProvider);
}
