import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../core/services/engine_live.dart';
import '../../../../../core/services/engine_profiles.dart';
import '../../../../../core/services/engine_family.dart';
import '../../../../../core/services/local_ai_presets.dart';
import '../../../../../core/theme/app_icons.dart';
import '../../../../../core/widgets/model_logo.dart';
import '../../../../dashboard/widgets/hud/hud_theme.dart';
import '../../../models/extended_settings.dart';
import '../../../providers/ds4_providers.dart';
import '../../../providers/engines_live_provider.dart';
import '../../../providers/extended_settings_provider.dart';
import '../../../services/custom_endpoint_check.dart';
import '../../settings_action.dart';
import '../../settings_text.dart';
import '../../settings_warning.dart';
import '../gpu_block_note.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// What is in the way of the engine shown: a Personalizzato address that is
/// not an engine, a DS4 binary replaced under its server, the GPU note; for
/// the engine in use, the reserve in one line. Then, folded, how it works:
/// what serves the model and at which address, and its five facts (where the
/// model lives, how it computes, speed, start cost, GPU).
class EngineInfo extends ConsumerWidget {
  const EngineInfo({super.key, required this.engine, this.service = true});

  final LocalAiBackend engine;

  /// False off Linux: the facts are those of the PC the scripts are on, and
  /// the reserve is chosen in a section only Linux shows.
  final bool service;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(extendedSettingsProvider);
    final inUse = LocalAiPresets.parse(settings.aiBackendPreset) == engine;
    final live = ref.watch(enginesLiveProvider).valueOrNull;
    final qwenModel = ref.watch(qwenSpecsModelProvider);
    final profile = EngineProfile.of(engine);
    final speed = EngineProfile.speedLine(
      engine,
      live?.qwen,
      qwenModel: qwenModel,
    );
    final saved = settings.ollamaEndpoint?.trim() ?? '';
    final address = switch (engine) {
      LocalAiBackend.ollama => LocalAiPresets.ollamaBaseUrl,
      LocalAiBackend.ds4 => LocalAiPresets.ds4BaseUrl,
      LocalAiBackend.llamacpp => LocalAiPresets.llamacppBaseUrl,
      LocalAiBackend.custom => saved.isEmpty ? null : saved,
    };
    final customNote = engine == LocalAiBackend.custom
        ? CustomEndpointCheck.noteFor(settings.ollamaEndpoint)
        : null;
    // Which ds4 runs is read where the app runs DS4, with ds4ctl: it reads
    // the binary on disk and the running processes.
    final replaced =
        engine == LocalAiBackend.ds4 && ref.watch(ds4ControlAvailableProvider)
        ? ref.watch(ds4BinaryInfoProvider).warning
        : null;
    final block = live == null
        ? null
        : gpuBlockFor(engine, live, qwenModel: qwenModel);
    // Ollama beside a running Qwen is the normal state of this machine: the
    // note matters only when Ollama is the engine in use.
    final showBlock =
        block != null && (engine != LocalAiBackend.ollama || inUse);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (customNote != null) ...[
          const SizedBox(height: 10),
          SettingsWarning(customNote),
          const SizedBox(height: 6),
          SettingsAction(
            label: context.l10n.eiForgetAddress,
            icon: AppIcons.clear,
            weight: ActionWeight.quiet,
            onPressed: () {
              final s = ref.read(extendedSettingsProvider);
              ref
                  .read(extendedSettingsProvider.notifier)
                  .setSettings(s.copyWith(clearCustomEndpoint: true));
            },
          ),
        ],
        if (replaced != null) ...[
          const SizedBox(height: 10),
          SettingsWarning(
            replaced,
            key: const ValueKey('engine-big.ds4.replaced'),
          ),
        ],
        // Keyed: it keeps the last word of its button while the rows above
        // it come and go.
        _GpuNote(
          key: const ValueKey('engine-big.gpuNote'),
          block: showBlock ? block : null,
          emphasised: inUse,
        ),
        if (inUse && service) ...[
          const SizedBox(height: 12),
          _ReserveLine(settings: settings),
        ],
        if (service) ...[
          const SizedBox(height: 8),
          _HowItWorks(
            title: context.l10n.efHow(LocalAiPresets.label(engine)),
            children: [
              Text(profile.server, style: SettingsText.detail),
              const SizedBox(height: 2),
              Text(
                address ?? context.l10n.eiNoAddress,
                softWrap: false,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.6),
                  fontSize: 11,
                  fontFamily: address == null ? null : 'monospace',
                ),
              ),
              const SizedBox(height: 12),
              Text(profile.explanation, style: SettingsText.helper),
              const SizedBox(height: 7),
              EngineFactRow(
                icon: AppIcons.disk,
                label: context.l10n.eiWhere,
                value: profile.home,
              ),
              EngineFactRow(
                icon: AppIcons.cpu,
                label: context.l10n.eiArchitecture,
                value: profile.architecture,
              ),
              EngineFactRow(
                icon: AppIcons.zap,
                label: context.l10n.emSpeed,
                value: speed.text,
                trailing: speed.live
                    ? _Tag(context.l10n.eiLive, HudTheme.ok)
                    : null,
              ),
              EngineFactRow(
                icon: AppIcons.power,
                label: context.l10n.eiStart,
                value: profile.startCost,
              ),
              EngineFactRow(
                icon: AppIcons.gpu,
                label: 'GPU',
                value: EngineProfile.gpuLine(engine, qwenModel),
              ),
              if (engine == LocalAiBackend.ollama && live != null)
                for (final m in live.ollamaLoaded)
                  EngineFactRow(
                    icon: AppIcons.memory,
                    label: context.l10n.eiInMemory,
                    value:
                        '${m.name} · '
                        '${(m.vramBytes / (1 << 30)).toStringAsFixed(0)} GB',
                    logoOf: m.name,
                  ),
            ],
          ),
        ],
      ],
    );
  }
}

/// «Come funziona …», folded: who serves the model, at which address, and
/// the figures for whoever wants to compare. In plain sight they were the
/// first half of the card, before anything to choose (2026-12-28).
class _HowItWorks extends StatefulWidget {
  const _HowItWorks({required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  State<_HowItWorks> createState() => _HowItWorksState();
}

class _HowItWorksState extends State<_HowItWorks> {
  bool _open = false;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Semantics(
        expanded: _open,
        child: SettingsAction(
          key: const ValueKey('engine.how'),
          label: widget.title,
          icon: _open ? AppIcons.chevronUp : AppIcons.chevronDown,
          weight: ActionWeight.quiet,
          onPressed: () => setState(() => _open = !_open),
        ),
      ),
      if (_open) ...[const SizedBox(height: 6), ...widget.children],
    ],
  );
}

/// One fact of an engine: [icon], [label], [value]. The label column is
/// 82 px, grown with the text: at 1,3 «Architettura» did not fit 82 px and
/// broke mid-word. [logoOf] is the model whose maker's logo takes the
/// icon's place, 13 px like the icon so the labels stay aligned; an unknown
/// or blank name keeps the icon. [oneLine] keeps the value on one line, cut
/// with «…» and whole in its tooltip, with [trailing] under it; otherwise
/// [trailing] follows the value. [mono] for an address.
class EngineFactRow extends StatelessWidget {
  const EngineFactRow({
    super.key,
    required this.icon,
    required this.label,
    required this.value,
    this.logoOf,
    this.trailing,
    this.mono = false,
    this.oneLine = false,
  });

  final IconData icon;
  final String label;
  final String value;
  final String? logoOf;
  final Widget? trailing;
  final bool mono;
  final bool oneLine;

  static const _labelWidth = 82.0;

  @override
  Widget build(BuildContext context) {
    final glyph = Icon(
      icon,
      size: 13,
      color: Colors.white.withValues(alpha: 0.6),
    );
    final valueText = Text(
      value,
      maxLines: oneLine ? 1 : null,
      overflow: oneLine ? TextOverflow.ellipsis : null,
      style: TextStyle(
        color: Colors.white.withValues(alpha: 0.92),
        fontSize: 12,
        height: 1.3,
        fontFamily: mono ? 'monospace' : null,
      ),
    );
    return Padding(
      padding: const EdgeInsets.only(top: 5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: logoOf == null
                ? glyph
                : ModelMark(model: logoOf, size: 13, fallback: glyph),
          ),
          const SizedBox(width: 6),
          SizedBox(
            width: MediaQuery.textScalerOf(context).scale(_labelWidth),
            child: Text(
              label,
              style: const TextStyle(color: Colors.white70, fontSize: 11.5),
            ),
          ),
          Expanded(
            child: oneLine
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Tooltip(message: value, child: valueText),
                      if (trailing != null) ...[
                        const SizedBox(height: 3),
                        trailing!,
                      ],
                    ],
                  )
                : Wrap(
                    spacing: 6,
                    runSpacing: 2,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [valueText, ?trailing],
                  ),
          ),
        ],
      ),
    );
  }
}

/// The GPU note of the engine looked at, with what its button said last:
/// kept, and shown, also once the block it freed is gone. Nothing when
/// there is neither.
class _GpuNote extends StatefulWidget {
  const _GpuNote({super.key, required this.block, required this.emphasised});

  final GpuBlock? block;
  final bool emphasised;

  @override
  State<_GpuNote> createState() => _GpuNoteState();
}

class _GpuNoteState extends State<_GpuNote> {
  String? _message;
  bool _messageOk = true;

  @override
  Widget build(BuildContext context) {
    final block = widget.block;
    if (block == null && _message == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (block != null)
            GpuBlockNote(
              block: block,
              emphasised: widget.emphasised,
              onStart: () => setState(() => _message = null),
              onResult: (result) {
                if (!mounted) return;
                setState(() {
                  _message = result.message;
                  _messageOk = result.ok;
                });
              },
            ),
          if (_message != null) ...[
            if (block != null) const SizedBox(height: 6),
            Text(
              _message!,
              style: TextStyle(
                fontSize: 12,
                height: 1.35,
                color: _messageOk
                    ? Colors.white.withValues(alpha: 0.6)
                    : SettingsText.errorColor,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// The reserve of the engine in use, in one line: which one and with which
/// model, chosen in «Instradamento». The reserve model's logo takes the
/// route icon's place; the route icon stays without a reserve, or for a
/// model with no known maker.
class _ReserveLine extends StatelessWidget {
  const _ReserveLine({required this.settings});

  final ExtendedAppSettings settings;

  @override
  Widget build(BuildContext context) {
    final target = settings.aiTarget;
    final url = target.fallbackBaseUrl;
    final model = target.fallbackModel?.trim() ?? '';
    final String what;
    if (url == null) {
      what = context.l10n.eiNoReserveAsked;
    } else if (!settings.aiFailoverEnabled) {
      what = context.l10n.eiNoReserve;
    } else {
      what = context.l10n.eiReserve(
        EngineFamily.labelForUrl(url),
        model.isEmpty ? '' : ' · $model',
      );
    }
    final route = Icon(
      AppIcons.route,
      size: 14,
      color: Colors.white.withValues(alpha: 0.6),
    );
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 1),
          child: url == null || !settings.aiFailoverEnabled
              ? route
              : ModelMark(model: model, size: 14, fallback: route),
        ),
        const SizedBox(width: 8),
        Expanded(child: Text(what, style: SettingsText.helper)),
      ],
    );
  }
}

/// A small tinted word beside a fact: «dal vivo».
class _Tag extends StatelessWidget {
  const _Tag(this.text, this.color);

  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        text,
        style: TextStyle(
          color: color,
          fontSize: 10.5,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}
