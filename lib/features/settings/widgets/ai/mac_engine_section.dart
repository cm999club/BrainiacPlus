import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/l10n/l10n.dart';
import '../../../../core/platform/system_open.dart';
import '../../../../core/services/apple_gpu_metrics.dart';
import '../../../../core/services/local_ai_presets.dart';
import '../../../../core/theme/app_icons.dart';
import '../../../../core/widgets/install/system_install_flow.dart';
import '../../../dashboard/controllers/system_metrics_provider.dart';
import '../../providers/engines_live_provider.dart';
import '../../providers/extended_settings_provider.dart';
import '../settings_action.dart';
import '../settings_text.dart';

/// Where `llama-server` (llama.cpp) listens by default; Homebrew's
/// `brew install llama.cpp` builds it with Metal.
const kMacLlamaServerUrl = 'http://127.0.0.1:8080';

/// Ollama's page for the Mac app.
const kOllamaMacDownload = 'https://ollama.com/download/mac';

/// Ollama's page for the Windows installer.
const kOllamaWindowsDownload = 'https://ollama.com/download/windows';

/// How llama.cpp's own guide (docs/install.md) installs it: Homebrew on a
/// Mac, winget on Windows. The second line starts the server on the port
/// this section asks, with a small sample model.
String llamaServerCommand({required bool windows}) =>
    '${windows ? 'winget install llama.cpp' : 'brew install llama.cpp'}\n'
    'llama-server -hf ggml-org/gemma-3-4b-it-GGUF --port 8080';

/// DwarfStar's project page: where its guide and its models' sizes live.
const kDs4ProjectPage = 'https://github.com/antirez/ds4';

/// What DwarfStar (DS4) can do on a Mac with [totalMB] of unified memory,
/// from upstream's README (read 2026-12-20): Metal is its first target, on
/// 64 GB for Qwen Flash Next and 96 GB or more for DeepSeek V4 Flash. Null
/// under 64 GB: no model of its fits. The thresholds sit a little under the
/// round number, because a «64 GB» Mac reports slightly less.
///
/// The commands are the README's own: `make` builds for Metal,
/// `download_model.sh` fetches into `gguf/`, the server listens on
/// 127.0.0.1:8000, where the DS4 preset already looks.
({String target, String size, String command})? ds4MacPlan(int totalMB) {
  if (totalMB < 60000) return null;
  final (target, size) = totalMB >= 90000
      ? ('ds4f-q2', '81 GiB')
      : ('qwen38-q2', '137 GiB');
  return (
    target: target,
    size: size,
    command:
        'git clone $kDs4ProjectPage ~/ai/ds4\n'
        'cd ~/ai/ds4 && make\n'
        './download_model.sh $target\n'
        './ds4-server --ctx 32768',
  );
}

/// What a Mac with [totalMB] of unified memory can give a model, in GB:
/// the share Metal lets the GPU use ([appleGpuWorkingSetBytes]) and, under
/// it, the size of a model file that still leaves room for the context
/// (about three quarters of it). Pure: the Motore page and its test read it.
({double gpuGB, double modelGB}) macModelBudget(int totalMB) {
  final gpu =
      appleGpuWorkingSetBytes(ramBytes: totalMB * 1024 * 1024) /
      (1024 * 1024 * 1024);
  return (gpuGB: gpu, modelGB: gpu * 0.75);
}

/// «10,7»: GB with one Italian decimal.
String _gb(double gb) => gb.toStringAsFixed(1).replaceAll('.', ',');

/// MLX's server (`mlx_lm.server`, Apple's own engine for Apple Silicon):
/// its default port is 8080, llama-server's, so this section asks for 8082.
const kMacMlxServerUrl = 'http://127.0.0.1:8082';

/// LM Studio's local server, at its default port on every system.
const kLmStudioServerUrl = 'http://127.0.0.1:1234';

/// Where LM Studio is downloaded when no package manager installs it.
const kLmStudioDownload = 'https://lmstudio.ai/download';

/// How MLX is installed and started on a Mac: Homebrew's `mlx-lm`, then
/// its OpenAI-compatible server with a small sample model.
const kMlxServerCommand =
    'brew install mlx-lm\n'
    'mlx_lm.server --model mlx-community/gemma-3-4b-it-4bit --port 8082';

/// The first model an OpenAI-compatible server at [baseUrl] lists at
/// `/v1/models` ('' when it answers with none), or null when it does not
/// answer. Asked again after each answer while a page watches.
Future<String?> _firstModelAt(Ref ref, String baseUrl) async {
  final refresh = ref.watch(enginesLiveRefreshProvider);
  var disposed = false;
  Timer? timer;
  ref.onDispose(() {
    disposed = true;
    timer?.cancel();
  });
  String? model;
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 2);
  try {
    final req = await client
        .getUrl(Uri.parse('$baseUrl/v1/models'))
        .timeout(const Duration(seconds: 2));
    final res = await req.close().timeout(const Duration(seconds: 2));
    if (res.statusCode == 200) {
      final body = await res.transform(utf8.decoder).join();
      model = firstModelId(body) ?? '';
    }
  } catch (_) {
    model = null;
  } finally {
    client.close(force: true);
  }
  if (!disposed && refresh != null) timer = Timer(refresh, ref.invalidateSelf);
  return model;
}

/// The first model `llama-server` lists at `/v1/models`, or null when it
/// does not answer. Only the loopback address above is ever asked.
final macLlamaServerProvider = FutureProvider.autoDispose<String?>(
  (ref) => _firstModelAt(ref, kMacLlamaServerUrl),
);

/// The same for `mlx_lm.server` on a Mac.
final macMlxServerProvider = FutureProvider.autoDispose<String?>(
  (ref) => _firstModelAt(ref, kMacMlxServerUrl),
);

/// The same for LM Studio's local server.
final lmStudioServerProvider = FutureProvider.autoDispose<String?>(
  (ref) => _firstModelAt(ref, kLmStudioServerUrl),
);

/// The first `data[].id` of an OpenAI `/v1/models` answer, null without one.
String? firstModelId(String body) {
  try {
    final json = jsonDecode(body);
    final data = json is Map ? json['data'] : null;
    if (data is List) {
      for (final m in data) {
        if (m is Map && m['id'] is String && (m['id'] as String).isNotEmpty) {
          return m['id'] as String;
        }
      }
    }
  } on FormatException {
    return null;
  }
  return null;
}

/// The engine group of the Motore page on a Mac and, with [windows], on a
/// Windows PC: the same two engines, installed the Windows way, and no
/// line about unified memory (that is Apple Silicon's).
///
/// The Linux deck drives services and scripts of that machine (systemd's
/// Ollama, qwenctl, DS4): on a Mac none of them exists, and the page said
/// one line, «tutto in locale». Here are the two local engines that do run
/// on Apple Silicon with Metal, each with whether it answers, how to get it
/// and «Usa»; the memory they share with the processor; and the cloud
/// engines, which are chosen per project below.
class MacEngineSection extends ConsumerWidget {
  const MacEngineSection({super.key, this.windows = false});

  /// True on Windows: other words and other install commands.
  final bool windows;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final settings = ref.watch(extendedSettingsProvider);
    final inUse = LocalAiPresets.parse(settings.aiBackendPreset);
    final live = ref.watch(enginesLiveProvider);
    final ollamaUp = live.hasError && !live.hasValue
        ? false
        : live.valueOrNull?.isUp(LocalAiBackend.ollama);
    final llama = ref.watch(macLlamaServerProvider);
    final llamaUp = llama.isLoading && !llama.hasValue
        ? null
        : llama.valueOrNull != null;
    final llamaInUse =
        inUse == LocalAiBackend.custom &&
        (settings.ollamaEndpoint ?? '').startsWith(kMacLlamaServerUrl);
    final total = ref.watch(
      systemMetricsProvider.select((m) => m.totalMemoryMB),
    );
    final ds4Up = live.hasError && !live.hasValue
        ? false
        : live.valueOrNull?.isUp(LocalAiBackend.ds4);
    final ds4Plan = ds4MacPlan(total);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          windows ? l10n.aiWinIntro : l10n.aiMacIntro,
          style: SettingsText.helper,
        ),
        if (!windows && total > 0) ...[
          const SizedBox(height: 8),
          Text(
            l10n.aiMacMemory(
              _gb(total / 1024),
              _gb(macModelBudget(total).gpuGB),
              _gb(macModelBudget(total).modelGB),
            ),
            key: const ValueKey('engine.mac.memory'),
            style: SettingsText.helper,
          ),
        ],
        const SizedBox(height: 16),
        _EngineRow(
          key: const ValueKey('engine.mac.ollama'),
          icon: AppIcons.cpu,
          name: 'Ollama',
          address: '127.0.0.1:11434',
          up: ollamaUp,
          inUse: inUse == LocalAiBackend.ollama,
          howTo: windows ? l10n.aiWinOllamaHow : l10n.aiMacOllamaHow,
          actions: [
            if (ollamaUp == true && inUse != LocalAiBackend.ollama)
              SettingsAction(
                key: const ValueKey('engine.mac.ollama.use'),
                label: l10n.aiMacUse('Ollama'),
                icon: AppIcons.check,
                onPressed: () => ref
                    .read(extendedSettingsProvider.notifier)
                    .setSettings(
                      settings.copyWith(
                        aiBackendPreset: LocalAiBackend.ollama.name,
                      ),
                    ),
              ),
            if (ollamaUp == false)
              const _InstallAction(
                key: ValueKey('engine.mac.ollama.install'),
                id: 'ollama',
                name: 'Ollama',
              ),
            if (ollamaUp == false)
              SettingsAction(
                key: const ValueKey('engine.mac.ollama.get'),
                label: l10n.aiMacGetOllama,
                icon: AppIcons.download,
                onPressed: () => openWithSystem(
                  windows ? kOllamaWindowsDownload : kOllamaMacDownload,
                ),
              ),
          ],
        ),
        const SizedBox(height: 12),
        _EngineRow(
          key: const ValueKey('engine.mac.llamacpp'),
          icon: AppIcons.terminal,
          name: 'llama.cpp (llama-server)',
          address: '127.0.0.1:8080',
          up: llamaUp,
          inUse: llamaInUse,
          howTo: windows ? l10n.aiWinLlamaHow : l10n.aiMacLlamaHow,
          command: llamaServerCommand(windows: windows),
          actions: [
            if (llamaUp == false)
              const _InstallAction(
                key: ValueKey('engine.mac.llamacpp.install'),
                id: 'llamacpp',
                name: 'llama.cpp',
              ),
            if (llamaUp == true && !llamaInUse)
              SettingsAction(
                key: const ValueKey('engine.mac.llamacpp.use'),
                label: l10n.aiMacUse('llama-server'),
                icon: AppIcons.check,
                onPressed: () {
                  final model = llama.valueOrNull ?? '';
                  ref
                      .read(extendedSettingsProvider.notifier)
                      .setSettings(
                        settings.copyWith(
                          aiBackendPreset: LocalAiBackend.custom.name,
                          ollamaEndpoint: kMacLlamaServerUrl,
                          customModelName: model.isEmpty
                              ? 'llama-server'
                              : model,
                        ),
                      );
                },
              ),
          ],
        ),
        if (!windows) ...[
          const SizedBox(height: 12),
          _OpenAiServerRow(
            id: 'mlx',
            icon: AppIcons.cpu,
            name: 'MLX (mlx_lm.server)',
            shortName: 'MLX',
            baseUrl: kMacMlxServerUrl,
            server: ref.watch(macMlxServerProvider),
            howTo: l10n.aiMacMlxHow,
            command: kMlxServerCommand,
            installId: 'mlx',
          ),
        ],
        const SizedBox(height: 12),
        _OpenAiServerRow(
          id: 'lmstudio',
          icon: AppIcons.terminal,
          name: 'LM Studio',
          shortName: 'LM Studio',
          baseUrl: kLmStudioServerUrl,
          server: ref.watch(lmStudioServerProvider),
          howTo: l10n.aiLmStudioHow,
          installId: 'lmstudio',
          downloadPage: kLmStudioDownload,
        ),
        if (!windows) ...[
          const SizedBox(height: 12),
          _EngineRow(
            key: const ValueKey('engine.mac.ds4'),
            icon: AppIcons.cpu,
            name: 'DwarfStar (DS4)',
            address: '127.0.0.1:8000',
            up: ds4Up,
            inUse: inUse == LocalAiBackend.ds4,
            howTo: ds4Plan == null
                ? l10n.aiMacDs4TooSmall(_gb(total / 1024))
                : l10n.aiMacDs4How(ds4Plan.size),
            command: ds4Plan?.command,
            actions: [
              if (ds4Up == true && inUse != LocalAiBackend.ds4)
                SettingsAction(
                  key: const ValueKey('engine.mac.ds4.use'),
                  label: l10n.aiMacUse('DS4'),
                  icon: AppIcons.check,
                  onPressed: () => ref
                      .read(extendedSettingsProvider.notifier)
                      .setSettings(
                        settings.copyWith(
                          aiBackendPreset: LocalAiBackend.ds4.name,
                        ),
                      ),
                ),
              if (ds4Up == false)
                SettingsAction(
                  key: const ValueKey('engine.mac.ds4.page'),
                  label: l10n.aiMacDs4Page,
                  icon: AppIcons.externalLink,
                  onPressed: () => openWithSystem(kDs4ProjectPage),
                ),
            ],
          ),
        ],
        const SizedBox(height: 16),
        Text(l10n.aiMacCloud, style: SettingsText.helper),
      ],
    );
  }
}

/// A row for a server that speaks OpenAI's `/v1` on the loopback (MLX, LM
/// Studio): «Usa» points Personalizzato at it with the model it lists.
class _OpenAiServerRow extends ConsumerWidget {
  const _OpenAiServerRow({
    required this.id,
    required this.icon,
    required this.name,
    required this.shortName,
    required this.baseUrl,
    required this.server,
    required this.howTo,
    required this.installId,
    this.command,
    this.downloadPage,
  });

  final String id;
  final IconData icon;
  final String name;
  final String shortName;
  final String baseUrl;
  final AsyncValue<String?> server;
  final String howTo;
  final String installId;
  final String? command;
  final String? downloadPage;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final settings = ref.watch(extendedSettingsProvider);
    final up = server.isLoading && !server.hasValue
        ? null
        : server.valueOrNull != null;
    final inUse =
        LocalAiPresets.parse(settings.aiBackendPreset) ==
            LocalAiBackend.custom &&
        (settings.ollamaEndpoint ?? '').startsWith(baseUrl);
    return _EngineRow(
      key: ValueKey('engine.mac.$id'),
      icon: icon,
      name: name,
      address: baseUrl.substring('http://'.length),
      up: up,
      inUse: inUse,
      howTo: howTo,
      command: command,
      actions: [
        if (up == false)
          _InstallAction(
            key: ValueKey('engine.mac.$id.install'),
            id: installId,
            name: shortName,
          ),
        if (up == false && downloadPage != null)
          SettingsAction(
            key: ValueKey('engine.mac.$id.get'),
            label: l10n.aiGetEngine(shortName),
            icon: AppIcons.download,
            onPressed: () => openWithSystem(downloadPage!),
          ),
        if (up == true && !inUse)
          SettingsAction(
            key: ValueKey('engine.mac.$id.use'),
            label: l10n.aiMacUse(shortName),
            icon: AppIcons.check,
            onPressed: () {
              final model = server.valueOrNull ?? '';
              ref
                  .read(extendedSettingsProvider.notifier)
                  .setSettings(
                    settings.copyWith(
                      aiBackendPreset: LocalAiBackend.custom.name,
                      ollamaEndpoint: baseUrl,
                      customModelName: model.isEmpty ? shortName : model,
                    ),
                  );
            },
          ),
      ],
    );
  }
}

/// «Installa con Homebrew» / «Installa con winget»: one click, after a
/// confirmation that shows the exact command. Nothing when this system's
/// recipe is only a page (the row's own «Scarica» covers that).
class _InstallAction extends ConsumerStatefulWidget {
  const _InstallAction({super.key, required this.id, required this.name});

  final String id;
  final String name;

  @override
  ConsumerState<_InstallAction> createState() => _InstallActionState();
}

class _InstallActionState extends ConsumerState<_InstallAction> {
  bool _busy = false;

  Future<void> _go() async {
    setState(() => _busy = true);
    final result = await runSystemInstall(
      context,
      ref,
      ids: [widget.id],
      name: widget.name,
    );
    if (!mounted) return;
    setState(() => _busy = false);
    if (result == null) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(
        key: const ValueKey('engine.mac.install.result'),
        content: Text(result.message),
        duration: const Duration(seconds: 8),
      ),
    );
    if (result.ok) {
      ref.invalidate(enginesLiveProvider);
      ref.invalidate(macLlamaServerProvider);
    }
  }

  @override
  Widget build(BuildContext context) {
    final offer = installOfferFor(ref.watch(systemInstallerProvider), [
      widget.id,
    ]);
    final recipe = offer.recipe;
    if (recipe == null || !recipe.runnable) return const SizedBox.shrink();
    final anyRunning = ref.watch(systemInstallRunningProvider);
    return SettingsAction(
      label: context.l10n.sysInstallVia(installManagerName(recipe.via)),
      icon: AppIcons.download,
      busy: _busy,
      onPressed: _busy || anyRunning ? null : _go,
    );
  }
}

class _EngineRow extends StatelessWidget {
  const _EngineRow({
    super.key,
    required this.icon,
    required this.name,
    required this.address,
    required this.up,
    required this.inUse,
    required this.howTo,
    required this.actions,
    this.command,
  });

  final IconData icon;
  final String name;
  final String address;

  /// Null while it is being asked.
  final bool? up;
  final bool inUse;
  final String howTo;
  final String? command;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final (status, color) = switch (up) {
      null => (l10n.aiMacChecking, Colors.white54),
      true => (
        inUse ? l10n.aiMacInUse(address) : l10n.aiMacAnswers(address),
        const Color(0xFF34D399),
      ),
      false => (l10n.aiMacDown(address), const Color(0xFFFBBF24)),
    };
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: inUse ? 0.08 : 0.04),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: inUse
              ? const Color(0xFF34D399).withValues(alpha: 0.5)
              : Colors.white.withValues(alpha: 0.08),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: AppIcons.smallSize, color: Colors.white70),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  name,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(status, style: TextStyle(color: color, fontSize: 13)),
          if (up == false) ...[
            const SizedBox(height: 6),
            Text(howTo, style: SettingsText.helper),
            if (command != null) ...[
              const SizedBox(height: 6),
              SelectableText(
                command!,
                style: const TextStyle(
                  color: Colors.white70,
                  fontFamily: 'monospace',
                  fontSize: 12,
                ),
              ),
            ],
          ],
          if (actions.isNotEmpty) ...[
            const SizedBox(height: 10),
            Wrap(spacing: 12, runSpacing: 8, children: actions),
          ],
        ],
      ),
    );
  }
}
