import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/services/github/gh_client.dart';
import '../../connections/git/git_providers.dart';
import '../../connections/git/git_section.dart';
import '../../settings/widgets/settings_text.dart';
import 'wizard_step_scaffold.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// Sesta tappa, facoltativa: GitHub (richiesta dell'utente del 2026-12-06)
/// e, dal 2026-12-29, GitLab. Le stesse schede di «Connessioni»: quel che
/// si impara qui vale anche dopo.
class GithubStep extends ConsumerWidget {
  final VoidCallback onNext;
  final VoidCallback onBack;

  const GithubStep({super.key, required this.onNext, required this.onBack});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final linked =
        ref.watch(gitHostsProvider).isNotEmpty ||
        (ref.watch(ghAuthProvider).valueOrNull?.loggedIn ?? false);
    return WizardStepScaffold(
      eyebrow: context.l10n.wzGithubEyebrow,
      title: context.l10n.wzGithubTitle,
      // «Più tardi» finché non c'è un account, come per il telefono.
      primaryLabel: linked ? context.l10n.commonNext : context.l10n.wzLater,
      onPrimary: onNext,
      onBack: onBack,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(context.l10n.wzGithubHint, style: SettingsText.helper),
          const SizedBox(height: 16),
          const GitSection(tabs: [GitTab.github, GitTab.gitlab]),
        ],
      ),
    );
  }
}
