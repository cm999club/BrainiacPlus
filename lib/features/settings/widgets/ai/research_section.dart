import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/model_params/model_profile.dart';
import '../../../../core/services/project_manifest.dart' show isLoopbackUrl;
import '../../../../core/theme/app_icons.dart';
import '../../../ai_assistant/research/research_providers.dart';
import '../../../ai_assistant/widgets/project/notebook_access.dart';
import '../../../dashboard/widgets/hud/hud_theme.dart';
import '../../providers/extended_settings_provider.dart';
import '../../providers/model_params_provider.dart';
import '../../screens/pages/model_params_page.dart';
import '../../settings_paths.dart';
import '../settings_action.dart';
import '../settings_card.dart';
import '../settings_input.dart';
import '../settings_link_row.dart';
import '../settings_refresh_button.dart';
import '../settings_switch_row.dart';
import '../settings_text.dart';
import '../status_pill.dart';
import 'model_params/model_params_section.dart'
    show selectedModelProfileProvider;
import 'model_params/model_params_text.dart'
    show profileLabel, thinkingExceptions;
import 'package:brainiac_plus/core/l10n/l10n.dart';
import '../settings_field_label.dart';

/// «Ricerca»: where the assistant takes its sources from. The local SearXNG
/// (its address, and whether it answers) and, optionally, NotebookLM: whether
/// the person signed in to it, and which notebooks are shared libraries.
/// And one choice about the model that reads them: whether it may reason
/// during the research.
class ResearchSection extends ConsumerStatefulWidget {
  const ResearchSection({super.key});

  @override
  ConsumerState<ResearchSection> createState() => _ResearchSectionState();
}

class _ResearchSectionState extends ConsumerState<ResearchSection> {
  late final TextEditingController _endpoint;
  String? _endpointError;

  /// null while the probe runs.
  bool? _searxngUp;
  int _searxngRun = 0;

  @override
  void initState() {
    super.initState();
    _endpoint = TextEditingController(
      text: ref.read(extendedSettingsProvider).researchSearxngEndpoint,
    );
    // SearXNG is on this machine; NotebookLM is the user's Google account,
    // and is only asked by its button.
    _probeSearxng();
  }

  @override
  void dispose() {
    _endpoint.dispose();
    super.dispose();
  }

  Future<void> _probeSearxng() async {
    final endpoint = ref.read(extendedSettingsProvider).researchSearxngEndpoint;
    final run = ++_searxngRun;
    if (endpoint.trim().isEmpty) {
      setState(() => _searxngUp = false);
      return;
    }
    setState(() => _searxngUp = null);
    bool up;
    try {
      up = await ref.read(searxngProbeProvider)(endpoint);
    } catch (_) {
      up = false;
    }
    if (!mounted || run != _searxngRun) return;
    setState(() => _searxngUp = up);
  }

  Future<void> _saveEndpoint() async {
    final text = _endpoint.text.trim();
    // Empty is allowed: it means «skip SearXNG». Anything else must be the
    // loopback, the same rule the search itself applies when it is used.
    if (text.isNotEmpty && !isLoopbackUrl(text)) {
      setState(() => _endpointError = context.l10n.rsLocalOnly);
      return;
    }
    setState(() => _endpointError = null);
    _endpoint.text = text;
    final settings = ref.read(extendedSettingsProvider);
    await ref
        .read(extendedSettingsProvider.notifier)
        .setSettings(settings.copyWith(researchSearxngEndpoint: text));
    if (mounted) unawaited(_probeSearxng());
  }

  Future<void> _toggleShared(String id, bool on) async {
    final settings = ref.read(extendedSettingsProvider);
    final ids = [...settings.researchSharedNotebooks]..remove(id);
    if (on) ids.add(id);
    await ref
        .read(extendedSettingsProvider.notifier)
        .setSettings(settings.copyWith(researchSharedNotebooks: ids));
  }

  /// Writes the Ricerca profile's reasoning — the field the profile editor
  /// of «Parametri del modello» writes too, so the two cannot disagree.
  /// «Acceso» is [ThinkingMode.on], «Spento» is [ThinkingMode.off]; a row of
  /// the research that has a reasoning of its own keeps it.
  Future<void> _setReasoning(bool on) async {
    final settings = ref.read(extendedSettingsProvider);
    final profiles = settings.modelProfiles;
    final research = profiles.profileFor(ModelProfileId.research);
    await ref
        .read(extendedSettingsProvider.notifier)
        .setSettings(
          settings.copyWith(
            modelProfiles: profiles.withProfile(
              ModelProfileId.research,
              research.copyWith(
                thinking: on ? ThinkingMode.on : ThinkingMode.off,
              ),
            ),
          ),
        );
  }

  Future<void> _signIn() async {
    if (await showNotebookSignIn(context) && mounted) {
      await ref.read(notebookLmStatusProvider.notifier).check();
    }
  }

  /// Opens «Parametri del modello» on the profile «Ricerca». The page always
  /// opens on the chosen profile ([selectedModelProfileProvider]): this row
  /// chooses it first, as a row of the summary in Motore does.
  void _openResearchParams() {
    ref.read(selectedModelProfileProvider.notifier).state =
        ModelProfileId.research;
    unawaited(ModelParamsPage.open(context));
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _searxngBlock(),
        // Tre blocchi diversi (dove cerca, le biblioteche, come ragiona): un
        // filo fra l'uno e l'altro, come nel browser.
        const _BlockDivider(),
        _notebookBlock(),
        const _BlockDivider(),
        _reasoningBlock(),
      ],
    );
  }

  /// «Lascia ragionare il modello durante la ricerca»: off by default, on
  /// purpose (the measure of 2026-10-20: on Qwen the reasoning ate the whole
  /// budget of the questions and of every note, and the research ended with
  /// no sources). The lengths and times are in the profile «Ricerca» of
  /// Impostazioni → Motore → Parametri del modello: the row under the switch
  /// opens the page there.
  Widget _reasoningBlock() {
    final research = ref.watch(
      modelProfilesProvider.select(
        (p) => p.profileFor(ModelProfileId.research),
      ),
    );
    final exceptions = thinkingExceptions(research, context.l10n);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SettingsFieldLabel(context.l10n.rsReasoning, icon: AppIcons.brain),
        const SizedBox(height: 4),
        SettingsSwitchRow(
          key: const Key('research-reasoning-switch'),
          padding: EdgeInsets.zero,
          title: context.l10n.rsLetReason,
          subtitle: context.l10n.rsReasoningHelp,
          // «Predefinito del motore» may reason too: shown as on.
          value: research.thinking != ThinkingMode.off,
          onChanged: _setReasoning,
          footer: exceptions == null
              ? null
              : Text(
                  context.l10n.rsExceptions(exceptions),
                  style: SettingsText.helper,
                ),
        ),
        const SizedBox(height: 12),
        // Prima era una frase, «in Parametri del modello → Ricerca»: scritta
        // quando la sezione stava nella stessa scheda di quei parametri, da
        // Strumenti non portava da nessuna parte, e quel «Ricerca» finale
        // sembrava la sezione dove si è già. Ora una riga che porta alla
        // pagina, già sul profilo giusto, e dice dove sta. In una card sua,
        // senza rientro: l'onda della riga arriva al bordo.
        SettingsCard(
          padding: EdgeInsets.zero,
          clipBehavior: Clip.antiAlias,
          child: SettingsLinkRow(
            key: const ValueKey('research.paramsLink'),
            icon: AppIcons.slidersHorizontal,
            title: context.l10n.rsLengths,
            subtitle: context.l10n.rsInParams(
              kSettingsModelParams,
              profileLabel(ModelProfileId.research, context.l10n),
            ),
            onTap: _openResearchParams,
          ),
        ),
      ],
    );
  }

  Widget _searxngBlock() {
    final empty = ref
        .watch(
          extendedSettingsProvider.select((s) => s.researchSearxngEndpoint),
        )
        .trim()
        .isEmpty;
    final up = _searxngUp;
    final (label, tone) = empty
        ? (context.l10n.rsNotUsed, StatusTone.idle)
        : up == null
        ? (context.l10n.rsChecking, StatusTone.busy)
        : up
        ? (context.l10n.rsReachable, StatusTone.ok)
        : (context.l10n.rsOff, StatusTone.idle);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SettingsFieldLabel(context.l10n.rsSearxng, icon: AppIcons.machine),
        const SizedBox(height: 8),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: TextField(
                key: const Key('research-searxng-field'),
                controller: _endpoint,
                style: settingsInputText,
                keyboardType: TextInputType.url,
                onChanged: (_) {
                  if (_endpointError != null) {
                    setState(() => _endpointError = null);
                  }
                },
                onSubmitted: (_) => _saveEndpoint(),
                decoration: settingsInputDecoration(
                  hint: 'http://127.0.0.1:8888',
                  errorText: _endpointError,
                ),
              ),
            ),
            const SizedBox(width: 10),
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: SettingsAction(
                key: const Key('research-searxng-save'),
                label: context.l10n.rsSave,
                onPressed: _saveEndpoint,
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            StatusPill(label: label, tone: tone),
            if (!empty && up == false)
              Text(context.l10n.rsStartHint, style: SettingsText.helper),
            SettingsRefreshButton(
              tooltip: context.l10n.rsRecheckSearxng,
              onPressed: up == null && !empty ? null : _probeSearxng,
            ),
          ],
        ),
        const SizedBox(height: 4),
        Text(context.l10n.rsLocalHelp, style: SettingsText.helper),
      ],
    );
  }

  Widget _notebookBlock() {
    final chosen = ref.watch(
      extendedSettingsProvider.select((s) => s.researchSharedNotebooks),
    );
    final status = ref.watch(notebookLmStatusProvider);
    final phase = status.phase;
    final (label, tone) = switch (phase) {
      NlmPhase.unchecked => (context.l10n.rsUnchecked, StatusTone.idle),
      NlmPhase.checking => (context.l10n.rsChecking, StatusTone.busy),
      NlmPhase.ready => (
        context.l10n.rsReady('${status.notebooks.length}'),
        StatusTone.ok,
      ),
      NlmPhase.notConnected => (context.l10n.rsNlmMissing, StatusTone.idle),
      NlmPhase.authExpired => (context.l10n.rsAuthExpired, StatusTone.warning),
      NlmPhase.failed => (context.l10n.rsNotAnswering, StatusTone.error),
    };
    final known = {for (final nb in status.notebooks) nb.id};
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SettingsFieldLabel(
          'Gemini Notebook',
          icon: AppIcons.bookOpen,
          art: NotebookMark(size: 20),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            StatusPill(label: label, tone: tone),
            if (phase == NlmPhase.unchecked)
              SettingsAction(
                key: const Key('research-nlm-check'),
                label: context.l10n.rsCheckNlm,
                icon: AppIcons.search,
                onPressed: () =>
                    ref.read(notebookLmStatusProvider.notifier).check(),
              )
            else
              SettingsRefreshButton(
                key: const Key('research-nlm-refresh'),
                tooltip: context.l10n.rsRecheckNlm,
                onPressed: phase == NlmPhase.checking
                    ? null
                    : () => ref.read(notebookLmStatusProvider.notifier).check(),
              ),
          ],
        ),
        if (phase == NlmPhase.unchecked) ...[
          const SizedBox(height: 4),
          Text(context.l10n.rsNlmManual, style: SettingsText.helper),
          if (chosen.isNotEmpty)
            Text(
              context.l10n.rsChosenLibraries(chosen.length),
              style: SettingsText.helper,
            ),
        ],
        if (phase == NlmPhase.authExpired || phase == NlmPhase.failed) ...[
          const SizedBox(height: 4),
          Text(
            status.message,
            style: TextStyle(
              color: phase == NlmPhase.failed
                  ? SettingsText.errorColor
                  : HudTheme.amber,
              fontSize: 12.5,
              height: 1.4,
            ),
          ),
        ],
        if (phase == NlmPhase.notConnected) ...[
          const SizedBox(height: 4),
          Text(context.l10n.rsOptional, style: SettingsText.helper),
        ],
        if (phase == NlmPhase.notConnected ||
            phase == NlmPhase.authExpired) ...[
          const SizedBox(height: 8),
          SettingsAction(
            key: const Key('research-nlm-sign-in'),
            label: context.l10n.gglSignIn,
            onPressed: _signIn,
          ),
          const SizedBox(height: 4),
        ],
        if (phase == NlmPhase.ready) ...[
          const SizedBox(height: 8),
          if (status.notebooks.isEmpty && chosen.isEmpty)
            Text(context.l10n.rsNoNotebooks, style: SettingsText.helper),
          for (final nb in status.notebooks)
            _libraryRow(
              nb.id,
              nb.title.isEmpty ? nb.id : nb.title,
              context.l10n.rsLibrary,
              chosen.contains(nb.id),
            ),
          // A library chosen once and gone since: still askable, so it must
          // still be possible to take it off.
          for (final id in chosen)
            if (!known.contains(id))
              _libraryRow(id, id, context.l10n.rsGone, true),
          const SizedBox(height: 8),
        ],
        const SizedBox(height: 2),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 2, right: 8),
              child: Icon(
                AppIcons.info,
                size: AppIcons.smallSize,
                color: Colors.white.withValues(alpha: 0.6),
              ),
            ),
            Expanded(
              child: Text(
                context.l10n.rsLibrariesOnly,
                style: SettingsText.helper,
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _libraryRow(String id, String title, String subtitle, bool value) {
    return CheckboxListTile(
      key: Key('research-shared-$id'),
      value: value,
      dense: true,
      contentPadding: EdgeInsets.zero,
      controlAffinity: ListTileControlAffinity.leading,
      title: Text(
        title,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(color: Colors.white, fontSize: 13),
      ),
      subtitle: Text(subtitle, style: SettingsText.detail),
      onChanged: (v) => _toggleShared(id, v ?? false),
    );
  }
}

/// Il filo fra due blocchi della card, con il suo respiro sopra e sotto.
class _BlockDivider extends StatelessWidget {
  const _BlockDivider();

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 16),
    child: Divider(height: 1, color: Colors.white.withValues(alpha: 0.08)),
  );
}
