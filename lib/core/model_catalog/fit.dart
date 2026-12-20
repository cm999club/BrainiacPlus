/// How a catalog model fits this machine, now and at rest, in the words of
/// its row (spec 2026-11-20-images-settings, «La regola di adattamento»).
///
/// Pure Dart and table-tested: fit words only, never «Ideale» or «il
/// migliore». The static rule compares the need with the discrete GPU; the
/// live one with the room the GPU has right now, after a margin and DS4's
/// growth.
library;

import 'dart:math' as math;

import '../services/local_ai_presets.dart';
import 'figures.dart';
import 'machine_profile.dart';
import 'model_catalog_entry.dart';

/// The user lives in Italy: Llama 3.2 Vision's licence leaves them out.
const bool kUserInEu = true;

/// The share of the discrete GPU's VRAM a model may need and still fit it
/// at rest («fabbisogno ≤ 0,90·V»): [fitOf]'s static rule, which the GGUF
/// quantization of the image engine picks by too.
const gpuFitShare = 0.90;

/// How a model fits, from best to not at all.
enum Fit {
  fitsNow,
  fitsGpu,
  slowNow,
  fitsWhenStopped,
  slow,
  cpuOnly,
  tooBig,
  needsGpu,
  notFor,
}

/// The colour family of a fit pill.
enum FitTone { ok, slow, off }

/// A model's fit on this machine, with what keeps it from being downloaded
/// or used.
class FitVerdict {
  const FitVerdict({
    required this.fit,
    required this.label,
    this.reason,
    this.listed = true,
    this.downloadBlocker,
    this.useBlocker,
    this.holder,
    required this.needBytes,
    this.measured = false,
  });

  final Fit fit;

  /// The pill: «Ci sta adesso accanto a DS4».
  final String label;

  /// Why it does not suit (listed under «Non adatti»); null when it does.
  final String? reason;

  /// False when the model is never shown (Android, a cloud tag).
  final bool listed;

  /// Why the download must wait («Ollama è spento», [ollamaOffBlocker]).
  final String? downloadBlocker;

  /// Why «Usa» must wait («ComfyUI è spento»).
  final String? useBlocker;

  /// Who holds the GPU at this moment.
  final GpuHolder? holder;

  /// The VRAM the verdict weighed: measured, or the catalog's estimate.
  final int needBytes;
  final bool measured;

  bool get suitable =>
      fit != Fit.tooBig && fit != Fit.needsGpu && fit != Fit.notFor;

  FitTone get tone => switch (fit) {
    Fit.fitsNow || Fit.fitsGpu => FitTone.ok,
    Fit.slowNow ||
    Fit.fitsWhenStopped ||
    Fit.slow ||
    Fit.cpuOnly => FitTone.slow,
    Fit.tooBig || Fit.needsGpu || Fit.notFor => FitTone.off,
  };

  /// [label] inside a sentence: «gemma4:12b · 7,2 GB · ci sta adesso».
  String get inline =>
      label.isEmpty ? label : label[0].toLowerCase() + label.substring(1);
}

/// How [entry] fits [profile] with the GPU as [now] (null: not read).
///
/// [measuredVramBytes], when this machine measured the model, replaces the
/// estimate. A model Ollama already holds counts its own bytes as room, and
/// is never «accanto a» itself. The software checks never change the fit:
/// they only hold back the download or «Usa».
FitVerdict fitOf(
  ModelCatalogEntry entry,
  MachineProfile profile,
  GpuNow? now, {
  SoftwareFacts software = const SoftwareFacts(),
  int? measuredVramBytes,
  bool installed = false,
  bool euResident = kUserInEu,
}) {
  final need = measuredVramBytes ?? entry.peakVramBytes;
  final measured = measuredVramBytes != null;
  final gpu = profile.usableGpu;

  FitVerdict notFor(String reason, {bool listed = true}) => FitVerdict(
    fit: Fit.notFor,
    label: reason,
    reason: reason,
    listed: listed,
    needBytes: need,
    measured: measured,
  );

  if (profile.os == MachineOs.android) {
    return notFor('Su Android i modelli non girano in locale', listed: false);
  }
  if (entry.isCloud) {
    return notFor('Gira sul server di qualcun altro', listed: false);
  }
  final minCuda = entry.minCudaCompute;
  final runnable = entry.accels
      .intersection(profile.accels)
      .where(
        (a) =>
            a != Accel.cuda ||
            minCuda == null ||
            (gpu?.cudaCompute ?? 0) >= minCuda,
      );
  if (runnable.isEmpty) {
    final macOnly =
        entry.accels.length == 1 && entry.accels.single == Accel.metal;
    return notFor(
      macOnly ? 'Solo per Mac (MLX)' : 'Solo per schede NVIDIA recenti',
    );
  }
  if (entry.licence.euExcluded && euResident) {
    return notFor("La licenza non vale per chi vive nell'UE");
  }
  if (entry.licence.gated && !installed) {
    return notFor('Serve un account Hugging Face: la app non ne usa');
  }
  if (entry.sameWeightsAs != null &&
      software.chatEngine != LocalAiBackend.ollama) {
    return notFor(
      'È lo stesso Qwen di llama.cpp: due copie degli stessi pesi non servono',
    );
  }

  final (:download, :use) = _softwareBlockers(entry, gpu, software);
  FitVerdict verdict(Fit fit, String label, {GpuHolder? holder}) {
    final suits = fit != Fit.tooBig && fit != Fit.needsGpu;
    return FitVerdict(
      fit: fit,
      label: label,
      reason: suits ? null : label,
      downloadBlocker: download,
      useBlocker: use,
      holder: holder,
      needBytes: need,
      measured: measured,
    );
  }

  final ram = profile.ramBytes ?? 0;
  if (gpu == null) {
    if (entry.runtime == ModelRuntime.comfyui) {
      return verdict(Fit.needsGpu, 'Serve una scheda video');
    }
    return entry.weightsBytes <= 0.7 * ram
        ? verdict(Fit.cpuOnly, 'Gira sulla CPU, lento')
        : verdict(Fit.tooBig, 'Troppo grande');
  }
  // ComfyUI vuole ROCm o CUDA su una scheda vera: né Intel né un'integrata.
  if (entry.runtime == ModelRuntime.comfyui &&
      (gpu.maker == GpuMaker.intel || gpu.shared)) {
    return verdict(Fit.needsGpu, 'Serve una scheda video dedicata');
  }
  final vram = gpu.vramBytes;
  if (gpu.shared) {
    // RAM di sistema vista dalla GPU integrata: ci sta, ma alla velocità
    // della RAM. Niente «adesso»: la stanza libera è quella della RAM.
    return need <= gpuFitShare * vram
        ? verdict(Fit.slow, 'Gira sulla GPU integrata, più lento')
        : verdict(Fit.tooBig, 'Troppo grande');
  }
  if (need > gpuFitShare * vram) {
    return need <= gpuFitShare * vram + 0.5 * ram
        ? verdict(Fit.slow, 'Lento: in parte sulla CPU')
        : verdict(Fit.tooBig, 'Troppo grande');
  }
  if (now == null) return verdict(Fit.fitsGpu, 'Ci sta nella GPU');

  final tag = entry.ollamaTag;
  final room = now.roomBytes + (tag == null ? 0 : (now.ollamaLoaded[tag] ?? 0));
  final holder = now.holder;
  if (need <= room) {
    final itself = holder?.ollamaModel != null && holder?.ollamaModel == tag;
    return verdict(
      Fit.fitsNow,
      holder != null && !itself
          ? 'Ci sta adesso accanto a ${holder.label}'
          : 'Ci sta adesso',
      holder: holder,
    );
  }
  if (entry.runtime == ModelRuntime.ollama && entry.cpuViable) {
    return verdict(
      Fit.slowNow,
      'Adesso lento: in parte sulla CPU',
      holder: holder,
    );
  }
  return verdict(Fit.fitsWhenStopped, 'Ci sta a motore fermo', holder: holder);
}

/// Why a download waits while Ollama does not answer. Only that: how it
/// starts depends on this machine (its system service, a masked unit, an
/// Ollama run by hand), which the settings layer reads and says
/// (`readerDownloadBlocker`).
const ollamaOffBlocker = 'Ollama è spento';

/// What holds back the download (Ollama readers) or «Usa» (recipes: the
/// files can always be fetched while ComfyUI is off or lacks a node).
({String? download, String? use}) _softwareBlockers(
  ModelCatalogEntry entry,
  MachineGpu? gpu,
  SoftwareFacts software,
) {
  switch (entry.runtime) {
    case ModelRuntime.ollama:
      if (!software.ollamaUp) {
        return (download: ollamaOffBlocker, use: null);
      }
      final min = entry.minOllama;
      final have = software.ollamaVersion;
      if (min != null && have != null && compareVersions(have, min) < 0) {
        return (
          download: 'Serve Ollama $min o più nuovo (hai $have)',
          use: null,
        );
      }
      return (download: null, use: null);
    case ModelRuntime.comfyui:
      final comfy = software.comfy;
      if (comfy == null) return (download: null, use: 'ComfyUI è spento');
      if (entry.comfyNodes.contains('UnetLoaderGGUF') &&
          !comfy.nodes.contains('UnetLoaderGGUF')) {
        return (download: null, use: 'Serve il nodo ComfyUI-GGUF');
      }
      for (final node in entry.comfyNodes) {
        if (!comfy.nodes.contains(node)) {
          return (download: null, use: 'Questo ComfyUI non ha il nodo $node');
        }
      }
      if (gpu?.maker == GpuMaker.amd && !comfy.torchRocm) {
        return (download: null, use: 'ComfyUI non usa la GPU AMD');
      }
      final min = entry.minComfy;
      final have = comfy.version;
      if (min != null && have != null && compareVersions(have, min) < 0) {
        return (
          download: null,
          use: 'Serve ComfyUI $min o più nuovo (hai $have)',
        );
      }
      return (download: null, use: null);
    case ModelRuntime.llamacppProjector:
      return (download: null, use: null);
  }
}

/// Whether [missingBytes] fit the disk with 2 GiB to spare; the refusal in
/// words, or null (also when the free space is unknown). The free figure
/// is rounded down ([freeGb]); when the bytes alone would fit, the margin
/// is named, or «servono 3,1 GB, ne restano 4,5» would read as a
/// contradiction under a refusal.
///
/// [upTo]: [missingBytes] is at most what is needed (Ollama may keep part
/// of a pull that stopped midway), and the sentence says «fino a».
String? diskVerdict({
  required int missingBytes,
  required int? freeBytes,
  bool upTo = false,
}) {
  if (freeBytes == null || missingBytes + 2 * gib <= freeBytes) return null;
  if (missingBytes <= 0) {
    // A size nobody knows (a name typed by hand): only the margin is asked.
    return "Non c'è spazio: sul disco restano ${freeGb(freeBytes)} GB, meno "
        'dei 2 di margine.';
  }
  final need = '${upTo ? 'fino a ' : ''}${sizeGb(missingBytes)}';
  final margin = missingBytes <= freeBytes ? ' più 2 di margine' : '';
  return "Non c'è spazio: servono $need GB$margin, sul disco ne restano "
      '${freeGb(freeBytes)}.';
}

/// The class of [fit] in a list of suggestions, best first: «Ci sta
/// adesso» (or «nella GPU», when the GPU was not read) > «Adesso lento» >
/// «a motore fermo» > «Lento» > «Gira sulla CPU» > the unsuitable ones.
int fitRank(Fit fit) => switch (fit) {
  Fit.fitsNow || Fit.fitsGpu => 0,
  Fit.slowNow => 1,
  Fit.fitsWhenStopped => 2,
  Fit.slow => 3,
  Fit.cpuOnly => 4,
  Fit.tooBig || Fit.needsGpu || Fit.notFor => 5,
};

/// The rows a card suggests, best first: shown and suitable (a superseded
/// model only when installed), by fit class, installed first, then — when
/// it fits now and the GPU is free — the biggest, else the lighter tier,
/// general purpose before a specialist, the smaller need, the id. One per
/// family: the first wins.
List<ModelCatalogEntry> suggestionsFor(
  List<(ModelCatalogEntry, FitVerdict)> rated, {
  required Set<String> installedIds,
  required bool gpuHeld,
  int take = 3,
}) {
  final kept = [
    for (final r in rated)
      if (r.$2.listed &&
          r.$2.suitable &&
          (r.$1.suggest || installedIds.contains(r.$1.id)))
        r,
  ];
  kept.sort((a, b) {
    final (ea, va) = a;
    final (eb, vb) = b;
    final rank = fitRank(va.fit).compareTo(fitRank(vb.fit));
    if (rank != 0) return rank;
    final ia = installedIds.contains(ea.id);
    final ib = installedIds.contains(eb.id);
    if (ia != ib) return ia ? -1 : 1;
    if (fitRank(va.fit) == 0 && !gpuHeld) {
      final bigger = vb.needBytes.compareTo(va.needBytes);
      if (bigger != 0) return bigger;
    } else {
      final lighter = ea.tier.index.compareTo(eb.tier.index);
      if (lighter != 0) return lighter;
    }
    final ga = ea.purpose == ModelPurpose.general;
    final gb = eb.purpose == ModelPurpose.general;
    if (ga != gb) return ga ? -1 : 1;
    final smaller = va.needBytes.compareTo(vb.needBytes);
    if (smaller != 0) return smaller;
    return ea.id.compareTo(eb.id);
  });
  final families = <String>{};
  final out = <ModelCatalogEntry>[];
  for (final (entry, _) in kept) {
    if (!families.add(entry.familyKey)) continue;
    out.add(entry);
    if (out.length == take) break;
  }
  return out;
}

/// Compares dotted versions as numbers («0.40.15» > «0.12.7»); a suffix
/// after '-' («-rc2») and a leading 'v' are ignored.
int compareVersions(String a, String b) {
  List<int> parts(String v) {
    var core = v.trim().split('-').first;
    if (core.startsWith('v')) core = core.substring(1);
    return [for (final p in core.split('.')) int.tryParse(p) ?? 0];
  }

  final pa = parts(a);
  final pb = parts(b);
  for (var i = 0; i < math.max(pa.length, pb.length); i++) {
    final x = i < pa.length ? pa[i] : 0;
    final y = i < pb.length ? pb[i] : 0;
    if (x != y) return x.compareTo(y);
  }
  return 0;
}
