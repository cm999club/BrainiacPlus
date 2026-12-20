import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/image_engine/comfy_state.dart';
import '../../../../core/image_engine/io/comfy_container.dart';
import '../../../../core/theme/app_icons.dart';
import '../../providers/extended_settings_provider.dart';
import '../../providers/image_engine_providers.dart';
import '../../widgets/ai/ds4_log_panel.dart';
import '../../widgets/ai/image_engine/comfy_state_pill.dart';
import '../../widgets/settings_card.dart';
import '../../widgets/settings_text.dart';
import 'settings_subpage.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// What Docker says of the `comfyui` container, read once when the page
/// opens: the probe only looks while the port is silent, and the page needs
/// the verdict also when ComfyUI answers (ours or not ours decides where the
/// log comes from).
final _comfyLogLookupProvider = FutureProvider.autoDispose<ContainerLookup>((
  ref,
) async {
  try {
    return await ref.watch(comfyContainerControlProvider).inspect();
  } catch (e) {
    return ContainerLookup(
      ContainerVerdict.dockerUnavailable,
      reason: 'Docker non risponde: $e',
    );
  }
});

/// «Log di ComfyUI»: what ComfyUI writes, in the panel of the engine logs.
///
/// `docker logs` runs only for the container the app drives at the saved
/// address ([comfyControl]): ours (the one born from the app's compose
/// file), publishing the address's port. A ComfyUI that answers from
/// somewhere else — a container that is not ours, or another port than our
/// container's — is read through its own `/internal/logs/raw`; with
/// neither, the page says why there is nothing to read.
class ComfyLogPage extends ConsumerWidget {
  const ComfyLogPage({super.key});

  static const title = 'Log di ComfyUI';

  /// Pushes the page over the settings: Esc and «Indietro» go back there.
  static Future<void> open(BuildContext context) => Navigator.of(
    context,
  ).push(MaterialPageRoute<void>(builder: (_) => const ComfyLogPage()));

  /// Why there is no log to read, ComfyUI silent: one sentence per verdict
  /// of Docker, in the card's words for it. A container that is not ours
  /// is there, only not the app's to read; with Docker silent nobody knows
  /// whether there is one. Ours comes here only when the address is not
  /// its port (the card's «avvio e arresto non compaiono»): its log is not
  /// the log of the ComfyUI at the address.
  static String noLogLine(ContainerLookup lookup, [AppLocalizations? l10n]) {
    final t = l10n ?? italianL10n;
    return switch (lookup.verdict) {
      ContainerVerdict.notOurs => t.lpComfyNotOurs,
      ContainerVerdict.ours => t.lpComfyOurs,
      ContainerVerdict.dockerUnavailable => t.lpComfyDockerSilent,
      ContainerVerdict.noDocker => t.lpComfyNoDocker,
      ContainerVerdict.missing => t.lpComfyMissing,
    };
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final lookup = ref.watch(_comfyLogLookupProvider).valueOrNull;
    final answers = ref.watch(
      comfyLiveProvider.select((l) => l.valueOrNull?.answers),
    );
    final endpoint = ref.watch(
      extendedSettingsProvider.select((s) => s.imageEndpoint),
    );
    return SettingsSubpage(
      title: context.l10n.lpComfyTitle,
      subtitle: context.l10n.lpComfySub,
      children: [
        if (lookup == null)
          _Note(context.l10n.lpReadingComfy)
        else if (comfyControl(
          lookup,
          endpoint: endpoint,
          answers: answers,
        ).drives)
          _panel(
            key: 'engine.log.comfy.docker',
            title: context.l10n.lpComfyDocker,
            lookup: lookup,
            answers: answers,
            read: (ref) => ref.read(comfyContainerControlProvider).logs(),
          )
        else if (answers == true)
          _panel(
            key: 'engine.log.comfy.server',
            title: context.l10n.lpComfyServer,
            lookup: lookup,
            answers: answers,
            read: (ref) async {
              final endpoint = ref.read(
                extendedSettingsProvider.select((s) => s.imageEndpoint),
              );
              final text = await ref
                  .read(comfyClientProvider)(endpoint)
                  .internalLogs();
              return text ?? 'ComfyUI non risponde.';
            },
          )
        else
          _NoLog(noLogLine(lookup, context.l10n)),
      ],
    );
  }

  Widget _panel({
    required String key,
    required String title,
    required ContainerLookup lookup,
    required bool? answers,
    required Future<String> Function(WidgetRef ref) read,
  }) => Ds4LogPanel(
    key: ValueKey(key),
    title: title,
    // Not a file: no path to copy.
    logFilePath: null,
    readLog: read,
    // The chat engines' words (a server script, «Ferma …», «Togli … da
    // Ollama») would misread ComfyUI's lines (review ORD-5).
    explain: Ds4LogPanel.noHints,
    statePill: (ref) => comfyStatePill(
      comfyStateOf(
        answers: ref.watch(
          comfyLiveProvider.select((l) => l.valueOrNull?.answers),
        ),
        container: lookup,
      ),
    ),
  );
}

/// The white at 60 % of the helper lines reads on the card of the dark
/// theme; on the light one it falls under 4,5:1: full white there.
TextStyle _readable(BuildContext context, TextStyle style) => style.copyWith(
  color: Theme.of(context).brightness == Brightness.dark ? null : Colors.white,
);

class _Note extends StatelessWidget {
  const _Note(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => SettingsCard(
    child: Text(text, style: _readable(context, SettingsText.helper)),
  );
}

/// Why there is no log to read here.
class _NoLog extends StatelessWidget {
  const _NoLog(this.reason);

  final String reason;

  @override
  Widget build(BuildContext context) {
    return SettingsCard(
      key: const ValueKey('engine.log.none'),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Icon(
              AppIcons.info,
              size: AppIcons.smallSize,
              color: Colors.white.withValues(alpha: 0.7),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(reason, style: _readable(context, SettingsText.helper)),
          ),
        ],
      ),
    );
  }
}
