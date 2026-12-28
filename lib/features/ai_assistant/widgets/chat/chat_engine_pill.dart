import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/l10n/l10n.dart';
import '../../../../core/services/engine_family.dart';
import '../../../../core/services/local_ai_presets.dart';
import '../../../../core/theme/app_icons.dart';
import '../../../../core/widgets/cosmic/cosmic_backdrop.dart' show Neon;
import '../../../../core/widgets/model_logo.dart';
import '../../../../routes/app_routes.dart';
import '../../../dashboard/widgets/hud/hud_theme.dart';
import '../../../settings/models/extended_settings.dart';
import '../../../settings/providers/extended_settings_provider.dart';
import '../../../settings/providers/llm_client_provider.dart';
import '../../../settings/providers/model_namer_provider.dart';

/// The state of an engine, as the pill's dot and its menu say it.
enum EngineState { checking, on, off, disabled }

EngineState _stateOf(bool? up) => switch (up) {
  null => EngineState.checking,
  true => EngineState.on,
  false => EngineState.off,
};

Color _inkOf(EngineState s) => switch (s) {
  EngineState.checking || EngineState.disabled => Colors.blueGrey,
  EngineState.on => HudTheme.ok,
  EngineState.off => HudTheme.danger,
};

/// Who answers in this chat, in one place: a dot (green on, red off, amber
/// when the reserve answers), the maker's logo and the model by its true
/// name ([engineModelNameProvider]). A press opens the rest: the engine,
/// its address, the reserve, and the way to the settings.
///
/// It takes the place of the model's name in the title, of the row of
/// engine dots and of the settings button, which said the same engine
/// three times and called every Qwen «qwen3.8-27b» (the person,
/// 2026-12-26).
class ChatEnginePill extends ConsumerWidget {
  /// Only the dot, the logo and the arrow: beside a cloud engine's chip,
  /// which already names who answers.
  final bool compact;

  const ChatEnginePill({super.key, this.compact = false});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final settings = ref.watch(extendedSettingsProvider);
    final target = settings.aiTarget;
    final status = ref.watch(backendStatusProvider).valueOrNull;
    final served = ref.watch(activeBackendUrlProvider);
    final model = ref.watch(engineModelNameProvider);

    final preset = LocalAiPresets.parse(settings.aiBackendPreset);
    final engine = EngineFamily.of(preset).label;
    final state = _stateOf(status?.primary);
    final reserve = _reserveOf(settings, status?.fallback);
    // The reserve answers: the primary is off and it is on, or it gave the
    // last answer and the primary is not known to be back.
    final onReserve =
        reserve != null &&
        (state == EngineState.off
            ? reserve.state == EngineState.on
            : state == EngineState.checking && served == reserve.url);

    // A Qwen with a file the app does not know: the engine's name is true,
    // its alias would not be.
    final own =
        model ??
        (preset == LocalAiBackend.llamacpp
            ? LocalAiPresets.label(preset)
            : null);
    final shown = onReserve
        ? reserve.model ?? reserve.engine
        : own ?? l10n.chatNoModel;
    final logo = onReserve ? reserve.model : model ?? target.model;
    final color = onReserve ? HudTheme.amber : _inkOf(state);
    final word = onReserve
        ? l10n.chatEngineReserveAnswers
        : _wordOf(state, l10n);

    return PopupMenuButton<_EngineMenu>(
      key: const ValueKey('chat.engine'),
      tooltip: l10n.chatEnginePill(engine, model ?? shown, word),
      color: HudTheme.panel,
      position: PopupMenuPosition.under,
      constraints: const BoxConstraints(minWidth: 280, maxWidth: 360),
      onSelected: (_) => AppRoutes.navigateTo(context, AppRoutes.settingsAI),
      itemBuilder: (context) => [
        _EngineRow(
          title: l10n.chatEngineTitle,
          engine: engine,
          model:
              model ??
              (preset == LocalAiBackend.llamacpp
                  ? l10n.chatEngineUnknownFile
                  : l10n.chatNoModel),
          logo: model ?? target.model,
          address: target.baseUrl,
          state: state,
        ),
        if (reserve != null)
          _EngineRow(
            title: l10n.chatReserveTitle,
            engine: reserve.engine,
            model: reserve.model ?? l10n.chatNoModel,
            logo: reserve.model,
            address: reserve.url,
            state: reserve.state,
            reserve: true,
          ),
        PopupMenuDivider(color: Neon.lilac.withValues(alpha: 0.18)),
        PopupMenuItem(
          key: const ValueKey('chat.engine.settings'),
          value: _EngineMenu.settings,
          child: Row(
            children: [
              const Icon(
                AppIcons.slidersHorizontal,
                size: 17,
                color: Colors.white70,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  l10n.chatEngineSettings,
                  style: const TextStyle(color: Colors.white, fontSize: 14),
                ),
              ),
            ],
          ),
        ),
      ],
      child: Container(
        constraints: const BoxConstraints(minHeight: 28),
        padding: const EdgeInsets.fromLTRB(10, 4, 6, 4),
        decoration: BoxDecoration(
          color: onReserve
              ? HudTheme.amber.withValues(alpha: 0.12)
              : Colors.white.withValues(alpha: 0.05),
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: onReserve
                ? HudTheme.amber.withValues(alpha: 0.5)
                : Neon.lilac.withValues(alpha: 0.18),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _Dot(color: color, key: const ValueKey('chat.engine.dot')),
            const SizedBox(width: 7),
            ModelMark(model: logo, size: 14, gap: compact ? 0 : 6),
            if (!compact)
              Flexible(
                child: Text(
                  onReserve ? '$shown · ${_lower(l10n)}' : shown,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.88),
                    fontSize: 12.5,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            const SizedBox(width: 3),
            Icon(
              AppIcons.chevronDown,
              size: 14,
              color: Colors.white.withValues(alpha: 0.6),
            ),
          ],
        ),
      ),
    );
  }

  static String _lower(AppLocalizations l10n) =>
      l10n.chatReserveTitle.toLowerCase();
}

enum _EngineMenu { settings }

String _wordOf(EngineState s, AppLocalizations l10n) => switch (s) {
  EngineState.checking => l10n.chatEngineChecking,
  EngineState.on => l10n.chatEngineOn,
  EngineState.off => l10n.chatEngineOff,
  EngineState.disabled => l10n.chatFallbackOff,
};

/// The configured reserve, null when the engine has none. With failover
/// switched off it is disabled, not down.
({String engine, String? model, String url, EngineState state})? _reserveOf(
  ExtendedAppSettings settings,
  bool? up,
) {
  final target = settings.aiTarget;
  final url = target.fallbackBaseUrl;
  if (url == null) return null;
  final model = target.fallbackModel?.trim() ?? '';
  return (
    engine: EngineFamily.labelForUrl(url),
    model: model.isEmpty ? null : model,
    url: url,
    state: settings.aiFailoverEnabled ? _stateOf(up) : EngineState.disabled,
  );
}

class _Dot extends StatelessWidget {
  final Color color;
  const _Dot({super.key, required this.color});

  @override
  Widget build(BuildContext context) => Container(
    width: 8,
    height: 8,
    decoration: BoxDecoration(shape: BoxShape.circle, color: color),
  );
}

/// One engine in the pill's menu: to read, not to press.
class _EngineRow extends PopupMenuEntry<_EngineMenu> {
  final String title;
  final String engine;
  final String model;
  final String? logo;
  final String address;
  final EngineState state;

  /// A reserve that is off is at rest, not in trouble: grey, not red.
  final bool reserve;

  const _EngineRow({
    required this.title,
    required this.engine,
    required this.model,
    required this.logo,
    required this.address,
    required this.state,
    this.reserve = false,
  });

  @override
  double get height => 76;

  @override
  bool represents(_EngineMenu? value) => false;

  @override
  State<_EngineRow> createState() => _EngineRowState();
}

class _EngineRowState extends State<_EngineRow> {
  @override
  Widget build(BuildContext context) {
    final faint = TextStyle(
      color: Colors.white.withValues(alpha: 0.6),
      fontSize: 12,
    );
    return MergeSemantics(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(child: Text(widget.title, style: faint)),
                _Dot(
                  color: widget.reserve && widget.state == EngineState.off
                      ? Colors.blueGrey
                      : _inkOf(widget.state),
                ),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    _wordOf(widget.state, context.l10n),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: faint,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Row(
              children: [
                ModelMark(model: widget.logo, size: 16, gap: 8),
                Expanded(
                  child: Text(
                    widget.model,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 2),
            Text(
              '${widget.engine} · ${widget.address}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: faint,
            ),
          ],
        ),
      ),
    );
  }
}
