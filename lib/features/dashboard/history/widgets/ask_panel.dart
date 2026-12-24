import 'package:brainiac_plus/core/platform/primary_shortcut.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/git_history/ai_context.dart';
import '../../../ai_assistant/controllers/ai_chat_controller.dart'
    show composerPrefillProvider;
import '../../../voice/voice_router.dart';
import '../../widgets/hud/hud_theme.dart';
import '../history_explainer.dart';
import '../history_providers.dart';
import '../project_history_screen.dart';
import 'history_style.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// The questions under a diff (spec §2.7): typed or said (Ctrl+M), four
/// ready chips, the answer streamed with «Ferma», and «Porta in chat»,
/// which hands the question to the project's chat where the agent can act.
class AskPanel extends ConsumerStatefulWidget {
  const AskPanel({
    super.key,
    required this.contextText,
    required this.sha7,
    this.path,
    this.focusNode,
  });

  /// The diff the model reads, built when the question is asked.
  final Future<String> Function() contextText;
  final String sha7;

  /// The file on screen, for «Porta in chat».
  final String? path;
  final FocusNode? focusNode;

  @override
  ConsumerState<AskPanel> createState() => _AskPanelState();
}

class _AskPanelState extends ConsumerState<AskPanel> {
  final _field = TextEditingController();
  final _answer = ExplainNotifier();
  late final FocusNode _focus = widget.focusNode ?? FocusNode();
  late final void Function(String) _sink = _heard;
  StateController<void Function(String)?>? _sinkCtrl;

  @override
  void initState() {
    super.initState();
    _answer.addListener((_) {
      if (mounted) setState(() {});
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final ctrl = ref.read(voiceTextSinkProvider.notifier);
      ctrl.state = _sink;
      _sinkCtrl = ctrl;
    });
  }

  void _heard(String text) {
    if (!mounted) return;
    setState(() => _field.text = text);
    _focus.requestFocus();
  }

  @override
  void dispose() {
    // Not during dispose: the tree is being finalized and Riverpod refuses
    // a change of state then.
    final c = _sinkCtrl;
    final mine = _sink;
    if (c != null) {
      Future.microtask(() {
        try {
          if (c.state == mine) c.state = null;
        } catch (_) {
          // The scope went away with the screen.
        }
      });
    }
    _field.dispose();
    _answer.dispose();
    if (widget.focusNode == null) _focus.dispose();
    super.dispose();
  }

  Future<void> _ask() async {
    final q = _field.text.trim();
    if (q.isEmpty || _answer.current.busy) return;
    final context = await widget.contextText();
    if (!mounted) return;
    final explainer = ref.read(historyExplainerProvider);
    await _answer.run(
      (cancel) => explainer.answer(context, q, cancelToken: cancel),
    );
  }

  void _toChat() {
    final q = _field.text.trim();
    ref.read(composerPrefillProvider.notifier).state = chatPrefill(
      question: q.isEmpty ? _chips(context).first : q,
      sha7: widget.sha7,
      path: widget.path,
    );
    final nav = Navigator.of(context);
    nav.popUntil(
      (r) => r.isFirst || r.settings.name == ProjectHistoryScreen.routeName,
    );
    if (nav.canPop()) nav.pop();
  }

  @override
  Widget build(BuildContext context) {
    final s = _answer.current;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: kSurface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: HudTheme.accent.withValues(alpha: 0.25)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final chip in _chips(context))
                ActionChip(
                  label: Text(chip),
                  onPressed: () => setState(() => _field.text = chip),
                ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: TextField(
                  key: const ValueKey('hist.ask.field'),
                  controller: _field,
                  focusNode: _focus,
                  style: const TextStyle(color: kText),
                  onSubmitted: (_) => _ask(),
                  decoration: InputDecoration(
                    isDense: true,
                    hintText: context.l10n.historyAskHint.withKeys,
                    hintStyle: TextStyle(color: kTextFaint),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              if (s.busy)
                TextButton(
                  key: const ValueKey('hist.ask.stop'),
                  onPressed: _answer.stop,
                  child: Text(context.l10n.commonStop),
                )
              else
                FilledButton(
                  key: const ValueKey('hist.ask.send'),
                  onPressed: _ask,
                  style: FilledButton.styleFrom(
                    backgroundColor: HudTheme.accent,
                    foregroundColor: HudTheme.background,
                  ),
                  child: Text(context.l10n.historyAsk),
                ),
              const SizedBox(width: 6),
              Tooltip(
                message: context.l10n.historyToChatTooltip,
                child: OutlinedButton(
                  key: const ValueKey('hist.ask.tochat'),
                  onPressed: _toChat,
                  child: Text(context.l10n.historyToChat),
                ),
              ),
            ],
          ),
          if (s.status != ExplainStatus.idle) ...[
            const SizedBox(height: 10),
            Text(
              s.status == ExplainStatus.failed
                  ? (s.error ?? '')
                  : s.text.isEmpty
                  ? context.l10n.historyThinking
                  : s.text,
              style: TextStyle(
                color: s.status == ExplainStatus.failed
                    ? HudTheme.amber
                    : kText,
                height: 1.4,
              ),
            ),
            if (s.status == ExplainStatus.stopped)
              Text(
                context.l10n.historyInterrupted,
                style: TextStyle(color: kTextFaint),
              ),
          ],
        ],
      ),
    );
  }
}

/// [kAskChips] in the language of the app.
List<String> _chips(BuildContext context) {
  final l10n = context.l10n;
  return [
    l10n.historyAskChip1,
    l10n.historyAskChip2,
    l10n.historyAskChip3,
    l10n.historyAskChip4,
  ];
}
