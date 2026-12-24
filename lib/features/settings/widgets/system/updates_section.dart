import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../../core/app_update/app_update.dart';
import '../../../../core/l10n/l10n.dart';
import '../../../../core/providers/app_update_provider.dart';
import '../../../../core/providers/linux_window_lifecycle_provider.dart';
import '../../../../core/theme/app_icons.dart';
import '../../../../core/widgets/main_news_card.dart';
import '../../../connections/connections_screen.dart';
import '../../../dashboard/widgets/hud/hud_theme.dart';
import '../settings_action.dart';
import '../settings_card.dart';
import '../settings_group_header.dart';
import '../settings_radio.dart';
import '../settings_text.dart';

/// «AGGIORNAMENTI» in Impostazioni → Sistema: il canale (stabile o beta), a
/// che punto è e «Controlla ora».
///
/// C'è su ogni sistema. Dove l'app si aggiorna da sola (`.deb` e `.tar.gz` di
/// Linux) il pulsante apre il dialogo di chiusura, che scarica, installa e
/// riavvia; altrove (macOS, Windows, una copia costruita dal sorgente) porta
/// alla pagina della release.
class UpdatesSection extends ConsumerWidget {
  const UpdatesSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = context.l10n;
    final channel = ref.watch(updateChannelProvider);
    final state = ref.watch(appUpdateStateProvider);
    final updates = ref.read(appUpdateControllerProvider);
    final version = updates.currentVersion;
    final checking = state.lastCheck == UpdateCheck.checking;
    final release = state.offered ? state.release : null;
    final news = state.main;

    final status = switch (state.lastCheck) {
      _ when release != null => t.clUpdTitle(release.version),
      UpdateCheck.checking => t.updChecking,
      UpdateCheck.unreachable => t.updUnreachable,
      _ when channel == UpdateChannel.stable && betaNumber(version) != null =>
        t.updStayOnBeta(version),
      UpdateCheck.done when news?.isEmpty ?? false => t.updHasEverything(
        version,
      ),
      UpdateCheck.done => t.updUpToDate(version),
      UpdateCheck.never => t.updCurrent(version),
    };

    Widget option(UpdateChannel value, String title, String subtitle) =>
        RadioListTile<UpdateChannel>(
          key: ValueKey('settings.updates.${value.name}'),
          contentPadding: const EdgeInsets.only(left: 4, right: 10),
          dense: true,
          value: value,
          selected: value == channel,
          selectedTileColor: HudTheme.violet.withValues(alpha: 0.18),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
          ),
          fillColor: SettingsRadio.fillOf(context),
          title: Text(title, style: SettingsRadio.title),
          subtitle: Text(subtitle, style: SettingsText.helper),
        );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SettingsGroupHeader(
          t.updGroupTitle,
          key: const ValueKey('settings.system.group.updates'),
          description: t.updGroupDescription,
        ),
        SettingsCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              RadioGroup<UpdateChannel>(
                groupValue: channel,
                onChanged: (value) {
                  if (value == null || value == channel) return;
                  ref.read(updateChannelProvider.notifier).select(value);
                  updates.check();
                },
                child: Column(
                  children: [
                    option(
                      UpdateChannel.stable,
                      t.updStableTitle,
                      t.updStableSubtitle,
                    ),
                    const SizedBox(height: 4),
                    option(
                      UpdateChannel.beta,
                      t.updBetaTitle,
                      t.updBetaSubtitle,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 12,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Semantics(
                    liveRegion: true,
                    child: Text(
                      status,
                      key: const ValueKey('settings.updates.status'),
                      style: SettingsText.helper,
                    ),
                  ),
                  if (release != null)
                    SettingsAction(
                      key: const ValueKey('settings.updates.get'),
                      label: state.kind.selfUpdating
                          ? t.clUpdButton
                          : t.clUpdGetIt,
                      icon: state.kind.selfUpdating
                          ? AppIcons.update
                          : AppIcons.externalLink,
                      weight: ActionWeight.primary,
                      onPressed: state.kind.selfUpdating
                          ? () => ref
                                .read(linuxWindowLifecycleServiceProvider)
                                .askToClose()
                          : () => launchUrl(
                              release.page,
                              mode: LaunchMode.externalApplication,
                            ),
                    ),
                  SettingsAction(
                    key: const ValueKey('settings.updates.check'),
                    label: t.updCheckNow,
                    icon: AppIcons.refresh,
                    busy: checking,
                    onPressed: updates.check,
                  ),
                  SettingsAction(
                    key: const ValueKey('settings.updates.tools'),
                    label: t.extTitle,
                    icon: AppIcons.apps,
                    weight: ActionWeight.quiet,
                    onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => ConnectionsScreen(
                          section: ConnectionsSection.externalTools,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              if (state.mainUnreachable &&
                  state.lastCheck == UpdateCheck.done) ...[
                const SizedBox(height: 10),
                Text(t.updMainUnreachable, style: SettingsText.helper),
              ],
              if (news != null && !news.isEmpty && !state.phase.busy) ...[
                const SizedBox(height: 14),
                MainNewsCard(
                  news: news,
                  version: release?.version ?? version,
                  channel: channel,
                  onChooseBeta: () => chooseBetaChannel(ref.read),
                  onOpen: () => launchUrl(
                    news.page,
                    mode: LaunchMode.externalApplication,
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}
