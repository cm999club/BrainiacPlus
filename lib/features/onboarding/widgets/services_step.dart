import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/l10n/l10n.dart';
import '../../../core/setup/setup_plan.dart';
import '../../../core/theme/app_icons.dart';
import '../../../core/widgets/cosmic/cosmic_backdrop.dart';
import '../../settings/providers/llm_client_provider.dart';
import '../providers/setup_installs_provider.dart';
import 'service_setup.dart';
import 'wizard_step_scaffold.dart';

/// Second step: the services the app stands on, ticked here and installed
/// by the app one after the other while the tour goes on.
class ServicesStep extends ConsumerStatefulWidget {
  const ServicesStep({super.key, required this.onNext, required this.onBack});

  final VoidCallback onNext;
  final VoidCallback onBack;

  @override
  ConsumerState<ServicesStep> createState() => _ServicesStepState();
}

class _ServicesStepState extends ConsumerState<ServicesStep> {
  /// The person's ticks; null while they have touched nothing.
  Set<SetupService>? _picked;

  Set<SetupService> _chosen() {
    final facts = ref.watch(setupFactsProvider).valueOrNull;
    final presence = ref.watch(setupPresenceProvider).valueOrNull;
    final jobs = ref.watch(setupInstallsProvider);
    final answers = ref.watch(
      backendStatusProvider.select((v) {
        final s = v.valueOrNull;
        return s != null && (s.primary || s.fallback == true);
      }),
    );
    if (facts == null) return const {};
    final wanted =
        _picked ??
        {
          for (final s in kSetupRecommended)
            // Who already has an engine that answers needs no second one.
            if (s != SetupService.ollama || !answers) s,
        };
    return {
      for (final s in wanted)
        if (setupSelectable(setupPlanFor(s, facts), presence?[s], jobs[s])) s,
    };
  }

  Future<void> _install(Set<SetupService> chosen) async {
    if (await confirmAndInstall(context, ref, chosen) && mounted) {
      setState(() => _picked = const {});
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final chosen = _chosen();
    final facts = ref.watch(setupFactsProvider).valueOrNull;
    final active = ref.watch(
      setupInstallsProvider.select((s) => s.values.any((j) => j.active)),
    );
    final bytes = facts == null
        ? 0
        : setupTotalBytes([for (final s in chosen) setupPlanFor(s, facts)]);

    Widget tile(SetupService s) => Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: ServiceSetupTile(
        s,
        selected: chosen.contains(s),
        onSelect: (on) => setState(() {
          // From the last ticks, not those drawn: two taps may come between
          // one frame and the next.
          final now = _picked ?? chosen;
          _picked = on ? {...now, s} : ({...now}..remove(s));
        }),
      ),
    );

    return WizardStepScaffold(
      eyebrow: t.suEyebrow,
      title: t.suTitle,
      primaryLabel: t.commonNext,
      onPrimary: widget.onNext,
      onBack: widget.onBack,
      footer: active && chosen.isEmpty
          ? Text(
              t.suGoOn,
              key: const ValueKey('setup.goOn'),
              style: const TextStyle(color: Neon.lilac, fontSize: 13),
            )
          : NeonButton(
              key: const ValueKey('setup.installChosen'),
              label: chosen.isEmpty
                  ? t.suNothingChosen
                  : t.suInstallChosen(setupGb(t, bytes)),
              icon: AppIcons.download,
              onPressed: chosen.isEmpty ? null : () => _install(chosen),
            ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            t.suIntro,
            style: const TextStyle(
              color: Colors.white70,
              fontSize: 14,
              height: 1.4,
            ),
          ),
          const SizedBox(height: 16),
          NeonEyebrow(t.suGroupStart),
          const SizedBox(height: 8),
          for (final s in SetupService.values)
            if (kSetupRecommended.contains(s)) tile(s),
          const SizedBox(height: 8),
          NeonEyebrow(t.suGroupMore),
          const SizedBox(height: 8),
          for (final s in SetupService.values)
            if (!kSetupRecommended.contains(s)) tile(s),
        ],
      ),
    );
  }
}
