import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/services/github/gh_client.dart';
import '../../connections/github_connection_card.dart';
import '../../settings/widgets/settings_text.dart';
import 'wizard_step_scaffold.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// Quinta tappa, facoltativa: GitHub (richiesta dell'utente del
/// 2026-12-06). La stessa card di «Connessioni», col logo ufficiale e la
/// sua (i): quel che si impara qui vale anche dopo.
class GithubStep extends ConsumerWidget {
  final VoidCallback onNext;
  final VoidCallback onBack;

  const GithubStep({super.key, required this.onNext, required this.onBack});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final linked = ref.watch(ghAuthProvider).valueOrNull?.loggedIn ?? false;
    return WizardStepScaffold(
      eyebrow: context.l10n.wzGithubEyebrow,
      title: context.l10n.wzGithubTitle,
      // «Più tardi» finché GitHub non è collegato, come per il telefono.
      primaryLabel: linked ? context.l10n.commonNext : context.l10n.wzLater,
      onPrimary: onNext,
      onBack: onBack,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(context.l10n.wzGithubHint, style: SettingsText.helper),
          const SizedBox(height: 16),
          const GithubConnectionCard(),
        ],
      ),
    );
  }
}
