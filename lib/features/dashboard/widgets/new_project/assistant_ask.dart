import 'dart:async';

import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/model_params/model_profile.dart' show ModelUse;
import '../../../../core/project_recipes/app_type.dart';
import '../../../../core/project_recipes/recipe.dart';
import '../../../../core/services/local_ai_presets.dart';
import '../../../../core/theme/app_icons.dart';
import '../../../ai_assistant/controllers/background_agents_provider.dart';
import '../../../settings/providers/llm_client_provider.dart';
import '../../../settings/providers/model_params_provider.dart';
import '../../services/buildable_recipes.dart';
import '../../services/project_architect.dart';
import '../hud/hud_theme.dart';

/// Asks the local model for a plan. [ProjectArchitect.propose] in the app;
/// a fake in tests.
typedef Proposer =
    Future<ProposeOutcome> Function(
      String intent, {
      List<Recipe>? recipes,
      AppType? pinned,
      CancelToken? cancel,
    });

/// The background queue is using the model: a proposal waits its turn.
final modelBusyProvider = Provider<bool>(
  (ref) =>
      ref.watch(backgroundAgentQueueProvider.select((s) => s.activeId != null)),
);

/// One question to the assistant from a step of «Nuovo progetto»: the wait
/// with its clock and «Annulla», and the reason when no plan comes back.
/// Both steps ask the same way, so both say the same things.
mixin AssistantAsk<T extends ConsumerStatefulWidget> on ConsumerState<T> {
  CancelToken? _cancel;
  Timer? _ticker;
  Duration _elapsed = Duration.zero;
  String? _error;

  /// The fake of a test; null in the app.
  Proposer? get proposer;

  bool get thinking => _cancel != null;

  /// The engine is known not to answer: a question could only time out.
  /// Unknown (still probing) counts as up: the answer says why if it fails.
  bool get modelDown => ref.read(llmAvailabilityProvider).valueOrNull == false;

  /// What the model may choose from: visible recipes whose every tool is
  /// here (version minimum included, the same probe the second screen runs):
  /// a proposal the user can't build is no proposal. Until the probe has
  /// answered there is no filter.
  List<Recipe> _offer() =>
      ref.read(buildableRecipesProvider).valueOrNull ?? offeredRecipes;

  /// The proposal for [intent], or null: cancelled, or a failure that
  /// [askStatus] now shows.
  Future<ProjectProposal?> ask(String intent, {AppType? pinned}) async {
    if (intent.trim().isEmpty || thinking) return null;
    final propose =
        proposer ??
        ProjectArchitect(
          ollama: ref.read(llmClientProvider),
          // The «Strumenti rapidi» profile's «Proponi un piano», read when
          // the call starts: a length or a time limit changed in Impostazioni
          // counts from the next proposal.
          params: () => ref.read(modelParamsSourceProvider)(ModelUse.architect),
        ).propose;
    final cancel = CancelToken();
    setState(() {
      _cancel = cancel;
      _error = null;
      _elapsed = Duration.zero;
    });
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() => _elapsed += const Duration(seconds: 1));
    });
    final out = await propose(
      intent.trim(),
      recipes: _offer(),
      pinned: pinned,
      cancel: cancel,
    );
    _ticker?.cancel();
    if (!mounted) return null;
    final client = ref.read(llmClientProvider);
    final where = Uri.tryParse(client.baseUrl);
    setState(() {
      _cancel = null;
      _error = switch (out.failure) {
        ProposeFailure.noAnswer => context.l10n.npiNoAnswer(
          LocalAiPresets.labelForUrl(client.baseUrl),
          '${where?.host}:${where?.port}',
        ),
        ProposeFailure.unreadable => context.l10n.npiUnreadable,
        ProposeFailure.cancelled || null => null,
      };
    });
    return out.proposal;
  }

  /// Stops a question still running: call it from `dispose`.
  void dropAsk() {
    _cancel?.cancel();
    _ticker?.cancel();
  }

  /// The wait, or the reason of the last failure; null when there is
  /// nothing to say.
  Widget? askStatus() {
    if (thinking) return _thinkingRow();
    if (_error case final error?) {
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(AppIcons.warning, size: 16, color: HudTheme.amber),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              error,
              key: const ValueKey('np.error'),
              style: const TextStyle(color: HudTheme.amber),
            ),
          ),
        ],
      );
    }
    return null;
  }

  Widget _thinkingRow() {
    final client = ref.watch(llmClientProvider);
    final clock =
        '${_elapsed.inMinutes}:'
        '${(_elapsed.inSeconds % 60).toString().padLeft(2, '0')}';
    return Container(
      key: const ValueKey('np.thinking'),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.05),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        children: [
          const SizedBox(
            width: 14,
            height: 14,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              color: HudTheme.accent,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              ref.watch(modelBusyProvider)
                  ? context.l10n.npiWaiting(clock)
                  : context.l10n.npiThinking(
                      client.model,
                      LocalAiPresets.labelForUrl(client.baseUrl),
                      clock,
                    ),
              style: const TextStyle(color: Colors.white70, fontSize: 13),
            ),
          ),
          TextButton(
            key: const ValueKey('np.cancel'),
            onPressed: () => _cancel?.cancel(),
            child: Text(context.l10n.commonCancel),
          ),
        ],
      ),
    );
  }
}
