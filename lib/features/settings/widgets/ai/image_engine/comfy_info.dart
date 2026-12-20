import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../core/image_engine/comfy_state.dart';
import '../../../../../core/image_engine/comfy_templates.dart' show NodeFacts;
import '../../../../../core/image_engine/io/comfy_container.dart';
import '../../../../../core/model_catalog/figures.dart';
import '../../../../../core/model_catalog/machine_profile.dart';
import '../../../../../core/services/comfyui_client.dart';
import '../../../../../core/theme/app_icons.dart';
import '../../../../dashboard/controllers/machine_probes_provider.dart';
import '../../../../dashboard/machine/gpu_process_probe.dart';
import '../../../providers/extended_settings_provider.dart';
import '../../../providers/image_engine_providers.dart';
import '../../../providers/image_models_providers.dart';
import '../../../providers/machine_providers.dart';
import '../../settings_action.dart';
import '../../settings_text.dart';
import '../../settings_warning.dart';
import '../engine_deck/engine_info.dart' show EngineFactRow;

/// Come tenere ComfyUI sul loopback quando è `comfy.yml` a pubblicare la
/// porta su tutte le interfacce: il file lo modifica l'utente.
const comfyComposeHint =
    'La app parla solo con il loopback. Il file ~/ai/compose/comfy.yml '
    'pubblica la porta su tutte le interfacce: per tenerla sul loopback, '
    'scrivi "127.0.0.1:8188:8188" al posto di "8188:8188" in quel file '
    '(lo modifichi tu, la app no).';

/// Quando non è `comfy.yml` (che lega il loopback, o non c'è): un ComfyUI
/// avviato altrimenti ascolta su 0.0.0.0.
const comfyListenHint =
    'La app parla solo con il loopback. Questo ComfyUI ascolta su tutte le '
    'interfacce: avvialo senza --listen, o con --listen 127.0.0.1 (lo fai '
    'tu, la app no).';

/// The warning of a ComfyUI whose [port] answers from the network too.
String comfyExposedWarning(int port, [AppLocalizations? l10n]) =>
    (l10n ?? italianL10n).ciExposed('$port');

/// ComfyUI's queue in words: «libera», «1 in corso, 2 in attesa», «2 in
/// attesa».
String comfyQueueWords(
  ({int running, int pending}) queue, [
  AppLocalizations? l10n,
]) {
  final t = l10n ?? italianL10n;
  if (queue.running <= 0 && queue.pending <= 0) return t.ciQueueFree;
  return [
    if (queue.running > 0) t.ciRunning('${queue.running}'),
    if (queue.pending > 0) t.ciPending('${queue.pending}'),
  ].join(', ');
}

/// The host and port of [endpoint]: «127.0.0.1:8188», «[::1]:8188»; what
/// was typed when it does not read as an address.
String comfyHostPort(String endpoint) {
  final text = endpoint.trim();
  final uri = Uri.tryParse(text.contains('://') ? text : 'http://$text');
  if (uri == null || uri.host.isEmpty) return text;
  final host = uri.host.contains(':') ? '[${uri.host}]' : uri.host;
  return '$host:${uri.port}';
}

/// Where the ComfyUI the app talks to lives, by what Docker says (ruling
/// R36): our container, born from ~/ai/compose/comfy.yml; a `comfyui`
/// container that is not ours, named as such; «Non in Docker» for a
/// ComfyUI that answers with no container, or with no Docker to ask. Null
/// when nothing is known yet, or when ComfyUI is silent with no container
/// or no Docker: there is no ComfyUI to place.
String? comfyHomeLine(
  ContainerLookup? seen, {
  required bool? answers,
  AppLocalizations? l10n,
}) {
  if (seen == null) return null;
  final t = l10n ?? italianL10n;
  return switch (seen.verdict) {
    ContainerVerdict.ours => t.ciOurs,
    ContainerVerdict.notOurs => t.ciNotOurs,
    ContainerVerdict.missing ||
    ContainerVerdict.dockerUnavailable ||
    ContainerVerdict.noDocker => answers == true ? t.ciNotDocker : null,
  };
}

/// ComfyUI, PyTorch (and what it is built for) and the interface it wants:
/// «ComfyUI 0.46.0 · PyTorch 2.10.0+rocm7.2.2 (ROCm) · interfaccia
/// 1.59.11». Null when it said none of them.
String? comfyVersionLine(ComfySystemStats stats, [AppLocalizations? l10n]) {
  final torch = stats.pytorch;
  final accel = stats.torchRocm
      ? ' (ROCm)'
      : stats.torchCuda
      ? ' (CUDA)'
      : '';
  final parts = [
    if (stats.version case final v?) 'ComfyUI $v',
    if (torch != null) 'PyTorch ${_build(torch)}$accel',
    if (stats.frontendVersion case final f?)
      (l10n ?? italianL10n).ciInterface(f),
  ];
  return parts.isEmpty ? null : parts.join(' · ');
}

/// PyTorch's version without the commit of its build:
/// «2.10.0+rocm7.2.2.git40d237bf» is «2.10.0+rocm7.2.2».
String _build(String version) =>
    version.replaceFirst(RegExp(r'\.git[0-9a-f]+$'), '');

/// The card ComfyUI uses, what is free on it and what ComfyUI holds:
/// «Usa la R9700 · libera 13,9 GB · ComfyUI ne tiene 0,4 GB». The card is
/// named as the machine's profile names it when its VRAM is the discrete
/// GPU's ([ComfySystemStats.deviceFor]), else as ComfyUI does; «Usa la
/// CPU» without one. [heldBytes] is what ComfyUI's processes hold (null:
/// none read).
String comfyGpuLine(
  ComfySystemStats stats, {
  MachineProfile? profile,
  int? heldBytes,
  AppLocalizations? l10n,
}) {
  final t = l10n ?? italianL10n;
  final card = profile?.usableGpu;
  final matched = card == null ? null : stats.deviceFor(card.vramBytes);
  final device = matched ?? stats.deviceFor(null);
  return [
    if (device == null)
      t.ciUsesCpu
    else ...[
      t.ciUsesCard(matched != null ? card!.shortName : device.name),
      t.ciFree(vramGb(device.vramFree)),
    ],
    if (heldBytes != null) t.ciHolds(vramGb(heldBytes)),
  ].join(' · ');
}

/// What ComfyUI's processes hold of the GPU: the ones [isComfyUiCommand]
/// knows by the [port] of its address. Null when none holds anything.
int? comfyHeldBytes(List<GpuProcessUsage> processes, {int? port}) {
  var sum = 0;
  for (final p in processes) {
    if (isComfyUiCommand(p.command, port: port)) sum += p.vramBytes;
  }
  return sum > 0 ? sum : null;
}

/// The packs in `custom_nodes`: the [folders] on the disk and the packs
/// ComfyUI loaded nodes from (a single file like websocket_image_save has
/// no folder), sorted, and ComfyUI-GGUF last with «(non si carica)» when
/// it is there but did not load ([ggufBroken]). Null when there are none.
String? comfyPacksLine(
  List<String> folders,
  NodeFacts? facts, [
  AppLocalizations? l10n,
]) {
  final broken = ggufBroken(folders: folders, facts: facts);
  final names = <String>{
    for (final f in folders)
      if (!(broken && f == ggufPack)) f,
    for (final pack in facts?.customPacks ?? const <String>{})
      // A module inside a folder's pack is that folder's.
      if (!folders.any((f) => pack == f || pack.startsWith('$f.'))) pack,
  }.toList()..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
  if (broken) names.add((l10n ?? italianL10n).ciNotLoading(ggufPack));
  return names.isEmpty ? null : names.join(' · ');
}

/// What the big card of ComfyUI says of it (spec
/// 2026-11-23-image-engine-deck, §7.2), one row each, as the engines'
/// cards do ([EngineFactRow]):
///
/// - «Dove vive»: our container, one that is not ours, or «Non in Docker»
///   ([comfyHomeLine]);
/// - «Versione» ([comfyVersionLine]) and «GPU» ([comfyGpuLine]) while
///   ComfyUI answers;
/// - «Indirizzo»: only on this machine, with the warning and what to
///   change when its port answers from the network too;
/// - «Coda» while ComfyUI answers ([comfyQueueWords]);
/// - «Nodi aggiunti» ([comfyPacksLine]);
/// - «Uscite», the folder of its images, with «Apri la cartella»;
/// - «Avvio», only when every start updates ComfyUI from the Internet.
///
/// The GPU's processes and ComfyUI's nodes are read only while it
/// answers; the rest comes from the probe, Docker and ~/ai.
class ComfyInfo extends ConsumerWidget {
  const ComfyInfo({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final endpoint = ref.watch(
      extendedSettingsProvider.select((s) => s.imageEndpoint),
    );
    final live = ref.watch(comfyLiveProvider).valueOrNull;
    final lookup = ref.watch(comfyContainerLookupProvider).valueOrNull;
    final setup = ref.watch(comfySetupProvider).valueOrNull;
    final answers = live?.answers;
    final stats = live?.stats;
    final up = answers == true;
    final port = ComfyUiClient.portOf(endpoint);
    final refusal = ComfyUiClient.refusalFor(endpoint);
    final home = comfyHomeLine(
      live?.container ?? lookup,
      answers: answers,
      l10n: context.l10n,
    );
    final version = stats == null
        ? null
        : comfyVersionLine(stats, context.l10n);
    final facts = up ? ref.watch(comfyNodeFactsProvider).valueOrNull : null;
    final packs = comfyPacksLine(
      setup?.customNodeFolders ?? const [],
      facts,
      context.l10n,
    );
    final queue = live?.queue;
    final outputs = setup?.outputsPath;

    String? gpu;
    if (stats != null) {
      final processes = ref.watch(gpuProcessesProvider).valueOrNull;
      gpu = comfyGpuLine(
        stats,
        profile: ref.watch(machineProfileProvider).valueOrNull,
        heldBytes: processes == null
            ? null
            : comfyHeldBytes(processes, port: port),
        l10n: context.l10n,
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (home != null)
          EngineFactRow(
            icon: AppIcons.disk,
            label: context.l10n.ciWhereLives,
            value: home,
          ),
        if (version != null)
          EngineFactRow(
            icon: AppIcons.info,
            label: context.l10n.ciVersion,
            value: version,
          ),
        if (refusal != null) ...[
          EngineFactRow(
            icon: AppIcons.network,
            label: context.l10n.ciAddress,
            value: endpoint.trim().isEmpty
                ? context.l10n.ciNoAddress
                : endpoint.trim(),
            mono: endpoint.trim().isNotEmpty,
          ),
          const SizedBox(height: 6),
          SettingsWarning(context.l10n.ciBadAddress(refusal)),
        ] else ...[
          EngineFactRow(
            icon: AppIcons.network,
            label: context.l10n.ciAddress,
            value: context.l10n.ciLocalOnly(comfyHostPort(endpoint)),
          ),
          if (up && port != null) _Exposure(port: port),
        ],
        if (gpu != null)
          EngineFactRow(icon: AppIcons.gpu, label: 'GPU', value: gpu),
        if (queue != null)
          EngineFactRow(
            icon: AppIcons.list,
            label: context.l10n.ciQueue,
            value: comfyQueueWords(queue, context.l10n),
          ),
        if (packs != null)
          EngineFactRow(
            icon: AppIcons.plug,
            label: context.l10n.ciNodes,
            value: packs,
          ),
        if (outputs != null) _Outputs(path: outputs),
        if (setup?.updatesOnStart ?? false)
          EngineFactRow(
            icon: AppIcons.power,
            label: context.l10n.ciStart,
            value: context.l10n.ciUpdates,
          ),
      ],
    );
  }
}

/// The warning of a port that answers from the network too, and what to
/// change: the line of comfy.yml when that file publishes it, else how the
/// ComfyUI started by hand listens. Nothing on the loopback alone.
class _Exposure extends ConsumerWidget {
  const _Exposure({required this.port});

  final int port;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final exposed = ref.watch(comfyExposedProvider(port)).valueOrNull ?? false;
    if (!exposed) return const SizedBox.shrink();
    final compose = ref.watch(comfyComposePublishesProvider(port));
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Column(
        key: const ValueKey('image.engine.exposed'),
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SettingsWarning(comfyExposedWarning(port, context.l10n)),
          const SizedBox(height: 4),
          Text(
            compose ? context.l10n.ciComposeHint : context.l10n.ciListenHint,
            style: SettingsText.helper,
          ),
        ],
      ),
    );
  }
}

/// «Uscite»: the folder where ComfyUI's images land, with «~» for the home,
/// and «Apri la cartella».
class _Outputs extends ConsumerWidget {
  const _Outputs({required this.path});

  final String path;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final home = ref.watch(imageModelsFolderProvider).home;
    final shown = home.isNotEmpty && (path == home || path.startsWith('$home/'))
        ? '~${path.substring(home.length)}'
        : path;
    return EngineFactRow(
      icon: AppIcons.fileImage,
      label: context.l10n.ciOutputs,
      value: shown,
      mono: true,
      trailing: SettingsAction(
        key: const ValueKey('image.engine.outputs.open'),
        label: context.l10n.ciOpenFolder,
        icon: AppIcons.folderOpen,
        weight: ActionWeight.quiet,
        onPressed: () => ref.read(imageEngineLauncherProvider)(Uri.file(path)),
      ),
    );
  }
}
