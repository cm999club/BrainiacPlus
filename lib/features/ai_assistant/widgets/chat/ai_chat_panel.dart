import 'dart:async';

import 'package:brainiac_plus/core/widgets/cosmic/cosmic_backdrop.dart'
    show Neon;
import 'package:brainiac_plus/core/services/local_ai_presets.dart';
import 'package:brainiac_plus/core/services/voice_output_service.dart';
import 'package:brainiac_plus/core/theme/app_icons.dart';
import 'package:brainiac_plus/core/theme/colors.dart';
import 'package:brainiac_plus/core/widgets/brainiac/brainiac_figure.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/ai_chat_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/chat_sessions_controller.dart'
    show activeChatModeProvider;
import 'package:brainiac_plus/features/ai_assistant/models/agent_mode.dart';
import 'package:brainiac_plus/features/ai_assistant/observability/grafana_links.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/chat_browser_button.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/chat_input_bar.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/chat_engine_pill.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/chat_mode_selector.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/cloud_engine_chip.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/gpu_paused_notice.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/inference_chip.dart';
import 'package:brainiac_plus/features/ai_assistant/services/composition_dispatch.dart';
import 'package:brainiac_plus/features/ai_assistant/services/chat_suggestions.dart';
import 'package:brainiac_plus/features/ai_assistant/services/project_skills_service.dart';
import 'package:brainiac_plus/core/services/project_kind.dart';
import 'package:brainiac_plus/core/services/project_manifest.dart';
import 'package:brainiac_plus/core/project_recipes/project_outcome.dart';
import 'package:brainiac_plus/core/widgets/outcomes/outcome_words.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/chat_sessions_menu.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/chat_scope_selector.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/chat_scope.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/hud_theme.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/jarvis_presence_provider.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/jarvis_state.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/jarvis_voice_line.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/message_bubble.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/chat_view_prefs.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/chat_view_toolbar.dart';
import 'package:brainiac_plus/core/platform/primary_shortcut.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/interaction_card.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/interaction_broker_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/services/interaction_broker.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/neural_dashboard.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_task.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/suggested_actions_bar.dart';
import 'package:brainiac_plus/features/dashboard/controllers/gpu_metrics_provider.dart';
import 'package:brainiac_plus/features/dashboard/controllers/system_metrics_provider.dart';
import 'package:brainiac_plus/features/dashboard/providers/project_title_provider.dart';
import 'package:material_ui/material_ui.dart';
import '../../../../core/widgets/bar/core_elsewhere.dart';
import '../../tool_activity/tool_work_card.dart';
import '../../services/agent_turn.dart';
import '../../../../core/widgets/dialogs/room_dialog.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:brainiac_plus/features/settings/providers/cloud_engine_providers.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/providers/generation_handover.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/agents/project_agents_section.dart';
import 'package:brainiac_plus/features/settings/settings_paths.dart';
import 'package:brainiac_plus/routes/app_routes.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// The Core's local voice (piper). A Provider so tests inject a fake.
final voiceOutputServiceProvider = Provider<VoiceOutputService>(
  (ref) => VoiceOutputService(),
);

class AiChatPanel extends ConsumerStatefulWidget {
  /// Lets the host put the cursor in the composer (the chat opening as the
  /// main view). Owned by the host.
  final FocusNode? composerFocusNode;

  /// False when the host already lists the conversations beside the chat:
  /// the same list in two places is a question about which one to use.
  final bool showSessionsMenu;

  /// Inside a project page the scope is that project: the selector shows it
  /// with a lock instead of a menu.
  final bool lockScope;

  const AiChatPanel({
    super.key,
    this.composerFocusNode,
    this.showSessionsMenu = true,
    this.lockScope = false,
  });

  @override
  ConsumerState<AiChatPanel> createState() => _AiChatPanelState();
}

class _AiChatPanelState extends ConsumerState<AiChatPanel> {
  final _scrollController = ScrollController();

  /// Message count at the last build — the trigger for auto-scroll.
  int _lastMessageCount = 0;

  /// False while the user is reading further up. Two consequences: a new
  /// reply must NOT yank the view down, and a "torna in fondo" button
  /// appears so returning is one tap.
  bool _atBottom = true;

  /// A reply landed while the user was reading history.
  bool _unreadBelow = false;

  // ── Ricerca nella chat (Ctrl+F) ─────────────────────────────────────
  bool _searchOpen = false;
  final _searchCtrl = TextEditingController();
  final _searchFocus = FocusNode(debugLabel: 'chat-search');
  List<int> _hits = const [];

  /// La posizione in [_hits] del messaggio acceso, -1 nessuno.
  int _hit = -1;
  String? _hitId;

  /// Una chiave per messaggio, per portarlo in vista.
  final Map<String, GlobalKey> _itemKeys = {};
  GlobalKey _keyOf(String id) =>
      _itemKeys.putIfAbsent(id, () => GlobalKey(debugLabel: 'msg-$id'));

  void _openSearch() {
    setState(() => _searchOpen = true);
    _searchCtrl.selection = TextSelection(
      baseOffset: 0,
      extentOffset: _searchCtrl.text.length,
    );
    _searchFocus.requestFocus();
  }

  void _closeSearch() {
    setState(() {
      _searchOpen = false;
      _hits = const [];
      _hit = -1;
      _hitId = null;
    });
  }

  /// Rifà la ricerca: si parte dal messaggio più recente, dove si è.
  void _search(String query) {
    final messages = ref.read(aiChatControllerProvider).messages;
    final hits = chatSearchHits(messages, query);
    setState(() {
      _hits = hits;
      _hit = hits.isEmpty ? -1 : hits.length - 1;
      _hitId = hits.isEmpty ? null : messages[hits.last].id;
    });
    if (hits.isNotEmpty) _reveal(hits.last);
  }

  void _stepSearch(int by) {
    if (_hits.isEmpty) return;
    final messages = ref.read(aiChatControllerProvider).messages;
    final next = ((_hit + by) % _hits.length + _hits.length) % _hits.length;
    final index = _hits[next];
    if (index >= messages.length) return;
    setState(() {
      _hit = next;
      _hitId = messages[index].id;
    });
    _reveal(index);
  }

  /// I messaggi come li mostra la lista: ogni run è una voce sola.
  static List<ChatEntry> _entriesOf(AiChatState chat) =>
      groupChat(chat.messages, running: chat.isLoading);

  /// Porta in vista il messaggio [index]: la lista costruisce solo quelli
  /// vicini, quindi prima un salto stimato, poi il messaggio vero.
  Future<void> _reveal(int index) async {
    final messages = ref.read(aiChatControllerProvider).messages;
    if (index >= messages.length) return;
    // Il messaggio può stare dentro una run: la lista ha una voce per run.
    final entries = _entriesOf(ref.read(aiChatControllerProvider));
    final at = entries.indexWhere((e) => index < e.end);
    final id = entries[at].id;
    for (var attempt = 0; attempt < 5; attempt++) {
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted) return;
      final ctx = _itemKeys[id]?.currentContext;
      if (ctx != null && ctx.mounted) {
        await Scrollable.ensureVisible(
          ctx,
          alignment: 0.12,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
        );
        return;
      }
      if (!_scrollController.hasClients) return;
      final pos = _scrollController.position;
      final fraction = entries.length <= 1 ? 0.0 : at / (entries.length - 1);
      pos.jumpTo(
        (pos.maxScrollExtent * fraction).clamp(0, pos.maxScrollExtent),
      );
    }
  }

  void _onScroll() {
    if (!_scrollController.hasClients) return;
    final pos = _scrollController.position;
    final atBottom = pos.pixels >= pos.maxScrollExtent - 80;
    if (atBottom != _atBottom) {
      setState(() {
        _atBottom = atBottom;
        if (atBottom) _unreadBelow = false;
      });
    }
  }

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
    _broker = ref.read(interactionBrokerProvider);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Contato solo finché si vede: sotto una pagina aperta sopra (il
    // progetto, le Impostazioni) TickerMode si spegne, e chi chiede una
    // conferma usa il dialogo invece di una card che nessuno vedrebbe.
    final visible = TickerMode.valuesOf(context).enabled;
    if (visible == _counted) return;
    _counted = visible;
    visible ? _broker.addViewer() : _broker.removeViewer();
  }

  late final InteractionBroker _broker;
  var _counted = false;
  var _lastPendingCount = 0;

  @override
  void dispose() {
    if (_counted) _broker.removeViewer();
    _scrollController.removeListener(_onScroll);
    _scrollController.dispose();
    _searchCtrl.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  /// Undo rewrites files on disk: ask once, with what it will do.
  Future<void> _confirmUndo(String messageId) async {
    final ok = await roomConfirm(
      context,
      title: context.l10n.chatUndoTitle,
      body: context.l10n.chatUndoBody,
      keepLabel: context.l10n.chatLeaveAsIs,
      go: RoomAction(
        key: const ValueKey('chat.undoTask.confirm'),
        label: context.l10n.chatUndoChanges,
        tone: RoomActionTone.danger,
        onPressed: () {},
      ),
    );
    if (ok == true) {
      await ref
          .read(aiChatControllerProvider.notifier)
          .undoAgentChanges(messageId);
    }
  }

  /// Ctrl+Z nella chat, fuori da un campo di testo (o col composer vuoto):
  /// «Annulla» sull'ultimo compito che si può ancora annullare, con la sua
  /// conferma. Senza un compito da annullare lo dice, invece di non fare
  /// niente in silenzio.
  void _undoLastTask() {
    final chat = ref.read(aiChatControllerProvider);
    final controller = ref.read(aiChatControllerProvider.notifier);
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (chat.isLoading) {
      messenger?.showSnackBar(
        SnackBar(
          content: Text(context.l10n.chatUndoWhileBusy.withKeys),
          duration: const Duration(seconds: 3),
        ),
      );
      return;
    }
    for (final m in chat.messages.reversed) {
      if (controller.canUndo(m.id)) {
        _confirmUndo(m.id);
        return;
      }
    }
    messenger?.showSnackBar(
      SnackBar(
        content: Text(context.l10n.chatUndoNothing),
        duration: const Duration(seconds: 3),
      ),
    );
  }

  /// Ctrl+Z che sale fino alla chat senza passare da un campo di testo
  /// (il fuoco su un messaggio, su un pulsante): [_undoLastTask]. Da un
  /// campo resta al campo, che annulla il suo testo.
  KeyEventResult _onChatKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    if (event.logicalKey != LogicalKeyboardKey.keyZ) {
      return KeyEventResult.ignored;
    }
    final keys = HardwareKeyboard.instance;
    if (!(keys.isControlPressed || keys.isMetaPressed) ||
        keys.isShiftPressed ||
        keys.isAltPressed) {
      return KeyEventResult.ignored;
    }
    final focused = FocusManager.instance.primaryFocus?.context;
    if (focused == null ||
        focused.widget is EditableText ||
        focused.findAncestorWidgetOfExactType<EditableText>() != null) {
      return KeyEventResult.ignored;
    }
    _undoLastTask();
    return KeyEventResult.handled;
  }

  /// Executes state-mutating actions suggested by the pipeline.
  void _executeStateAction(AgentAction action) {
    if (action.id == 'refresh_metrics') {
      ref.read(systemMetricsProvider.notifier).refresh();
      ref.read(gpuMetricsProvider.notifier).refresh();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(context.l10n.chatMetricsUpdated),
          duration: Duration(seconds: 2),
        ),
      );
    }
  }

  /// Length of the last message at the last build — grows while a reply
  /// streams in.
  int _lastContentLength = 0;

  /// No animation: while tokens arrive, a 300ms animation per chunk would
  /// always be chasing the text.
  void _jumpToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollController.hasClients) {
        _scrollController.jumpTo(_scrollController.position.maxScrollExtent);
      }
    });
  }

  /// Fino in fondo, ripetuto per qualche fotogramma: la lista stima
  /// l'altezza di ciò che non ha ancora costruito, e il fondo calcolato al
  /// primo fotogramma lasciava la card mezza sotto il compositore.
  void _bringCardIntoView([int frames = 4]) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scrollController.hasClients) return;
      final position = _scrollController.position;
      if (position.pixels < position.maxScrollExtent) {
        _scrollController.jumpTo(position.maxScrollExtent);
      }
      if (frames > 1) {
        _bringCardIntoView(frames - 1);
        WidgetsBinding.instance.scheduleFrame();
      }
    });
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollController.hasClients) {
        _scrollController.animateTo(
          _scrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOut,
        );
      }
    });
  }

  /// Read in a listener: [taskHoldsChat] is for builds.
  bool get _held =>
      ref.read(chatTaskRunningProvider) ||
      ref.read(aiChatControllerProvider).isLoading;

  @override
  Widget build(BuildContext context) {
    // Once per run: the scope last chosen from the selector comes back.
    if (!widget.lockScope) ref.watch(savedChatScopeRestoredProvider);
    // The Core speaks exactly when a reply lands and the user opted in —
    // the decision logic is pure (shouldSpeakTransition) and unit-tested.
    // Each conversation keeps the mode last chosen in it: switching back
    // to one brings its mode back. Never while a task holds the chat.
    ref.listen(activeChatModeProvider, (prev, next) {
      final mode = next.mode;
      if (mode == null || _held) return;
      if (ref.read(agentModeProvider) != mode) {
        ref.read(agentModeProvider.notifier).state = mode;
      }
    });
    ref.listen<AiChatState>(aiChatControllerProvider, (prev, next) {
      final s = ref.read(extendedSettingsProvider);
      if (shouldSpeakTransition(
        enabled: s.voiceRepliesEnabled,
        wasLoading: prev?.isLoading ?? false,
        isLoading: next.isLoading,
        lastMessageRole: next.messages.isEmpty ? null : next.messages.last.role,
      )) {
        ref
            .read(voiceOutputServiceProvider)
            .speak(spokenAnswerOf(next.messages));
      }
    });
    final chatState = ref.watch(aiChatControllerProvider);
    final pending = ref.watch(pendingForChatProvider);
    final chatController = ref.read(aiChatControllerProvider.notifier);
    final settings = ref.watch(extendedSettingsProvider);
    final availability = ref.watch(ollamaAvailabilityProvider);

    // Preset-aware: ds4 pins endpoint+model, ollama pins the endpoint.
    final isConfigured = LocalAiPresets.isConfigured(
      presetId: settings.aiBackendPreset,
      customEndpoint: settings.ollamaEndpoint,
      ollamaModel: settings.ollamaModelName,
      customModelName: settings.customModelName,
    );
    final isOnline = availability.valueOrNull ?? false;
    // Shared with the dashboard composer: same gate everywhere.
    final (:canCompose, :canSend) = ref.watch(composerGateProvider);

    // Only follow a NEW message. Calling this on every build pinned the
    // view to the bottom forever: this panel rebuilds on every chat state
    // change (and, until the header chip read /metrics for itself, every
    // few seconds for the telemetry), so scrolling back through the
    // conversation was impossible.
    // A streaming reply grows in place: same message, same count. Without
    // this the answer ran off the bottom of the view while you watched —
    // followed only if you are already at the bottom (never yank a reader).
    final lastLength = chatState.messages.isEmpty
        ? 0
        : chatState.messages.last.content.length;
    if (chatState.messages.length == _lastMessageCount &&
        lastLength != _lastContentLength) {
      _lastContentLength = lastLength;
      if (_atBottom) _jumpToBottom();
    }
    _lastContentLength = lastLength;

    if (chatState.messages.length != _lastMessageCount) {
      final grew = chatState.messages.length > _lastMessageCount;
      _lastMessageCount = chatState.messages.length;
      if (chatState.messages.isNotEmpty) {
        if (_atBottom) {
          _scrollToBottom();
        } else if (grew) {
          // Reading history: never yank the view. Flag it instead.
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted && !_atBottom) setState(() => _unreadBelow = true);
          });
        }
      }
    }

    // Una card nuova: l'agente aspetta te, quindi la si porta in vista anche
    // se stavi leggendo più su — altrimenti la run sembra ferma.
    if (pending.length > _lastPendingCount) _bringCardIntoView();
    _lastPendingCount = pending.length;

    // Ctrl+M is the app's voice key now, in every section (VoiceKeyHost,
    // P5 v2): the chat no longer binds it itself.
    final viewMode = ref.watch(chatViewModeProvider);
    final entries = _entriesOf(chatState);
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: _onChatKey,
      child: CallbackShortcuts(
        // Ctrl+F cerca nei messaggi (dentro un editor di file vince il suo).
        bindings: {primaryActivator(LogicalKeyboardKey.keyF): _openSearch},
        child: Stack(
          children: [
            // Il vetro sfocato con un bagliore che pulsava ogni 6 s veniva dal
            // foglio in basso: sopra lo sfondo di chi lo ospita era un secondo
            // strato di vetro e un ridisegno continuo del pannello intero.
            Positioned.fill(
              child: IgnorePointer(
                child: Opacity(
                  opacity: 0.35,
                  child: Container(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(13),
                      gradient: LinearGradient(
                        // La luce dei neon in alto a sinistra, che sfuma nel
                        // vetro: viola e magenta del mondo cosmico.
                        colors: [
                          Neon.violet.withValues(alpha: 0.22),
                          Neon.magenta.withValues(alpha: 0.08),
                          Colors.transparent,
                        ],
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                      ),
                    ),
                  ),
                ),
              ),
            ),
            LayoutBuilder(
              builder: (context, panel) => Column(
                children: [
                  _buildHeader(),
                  ChatScopeSelector(locked: widget.lockScope),
                  _buildScopeHeldNotice(),
                  // Un compito in corso lo dice nella sua card, col punto a cui
                  // è: due avvisi uguali erano solo rumore.
                  if (!chatState.isLoading || chatState.activity == null)
                    const GpuPausedNotice(),
                  // Spento per una generazione: lo dice già l'avviso sopra.
                  if ((!isConfigured || !isOnline) &&
                      !ref.watch(
                        generationHandoverProvider.select(GpuPausedNotice.away),
                      ))
                    _buildConnectionNotice(
                      isConfigured: isConfigured,
                      isOnline: isOnline,
                    ),
                  // The conversation always opens with the Core's greeting, so
                  // `isEmpty` was never true and the starting points were dead
                  // code. They belong to a conversation the user has not started
                  // yet — exactly when a starting point helps.
                  if (chatState.messages.length == 1 &&
                      chatState.messages.single.id ==
                          AiChatController.greetingId) ...[
                    Expanded(child: _buildEmptyState(canSend)),
                  ] else
                    Expanded(
                      child: chatState.messages.isEmpty
                          ? _buildEmptyState(canSend)
                          : Stack(
                              children: [
                                Positioned.fill(
                                  child: ListView.builder(
                                    controller: _scrollController,
                                    // In alto lo spazio della barra che galleggia
                                    // sopra i messaggi (vista e ricerca).
                                    padding: const EdgeInsets.fromLTRB(
                                      16,
                                      52,
                                      16,
                                      16,
                                    ),
                                    // In coda, le domande che aspettano te.
                                    // Prima, il programma in cui lavora l'agente.
                                    itemCount:
                                        entries.length + 1 + pending.length,
                                    itemBuilder: (context, index) {
                                      if (index == entries.length) {
                                        final scope =
                                            chatState.activity?.inferenceScope;
                                        return scope == null
                                            ? const SizedBox.shrink()
                                            : Padding(
                                                padding: const EdgeInsets.only(
                                                  bottom: 16,
                                                ),
                                                child: ToolWorkCards.live(
                                                  scope: scope.id,
                                                ),
                                              );
                                      }
                                      if (index > entries.length) {
                                        final request =
                                            pending[index - entries.length - 1];
                                        return InteractionCard(
                                          key: ValueKey(request.id),
                                          request: request,
                                        );
                                      }
                                      final entry = entries[index];
                                      final turn = entry.turn;
                                      // Di una run conta il resoconto: le
                                      // azioni sotto la risposta sono sue.
                                      final message =
                                          entry.message ??
                                          turn!.report ??
                                          turn!.steps.last.message;
                                      return KeyedSubtree(
                                        key: _keyOf(entry.id),
                                        child: MessageBubble(
                                          message: message,
                                          turn: turn,
                                          searchHitId: _searchOpen
                                              ? _hitId
                                              : null,
                                          viewMode: viewMode,
                                          searchHit:
                                              _searchOpen &&
                                              message.id == _hitId,
                                          onDelete: () => chatController
                                              .deleteMessage(message.id),
                                          onSpeak: () => ref
                                              .read(voiceOutputServiceProvider)
                                              .speak(
                                                turn?.answer ?? message.content,
                                              ),
                                          // «Riprova» solo sull'ultimo errore: è
                                          // quello che si può ancora rifare.
                                          onRetry:
                                              message.isError &&
                                                  identical(
                                                    message,
                                                    chatState.messages.last,
                                                  ) &&
                                                  !chatState.isLoading
                                              ? chatController.retryLast
                                              : null,
                                          onUndo:
                                              chatController.canUndo(
                                                    message.id,
                                                  ) &&
                                                  !chatState.isLoading
                                              ? () => _confirmUndo(message.id)
                                              : null,
                                          onResume:
                                              chatController.canResume(
                                                    message.id,
                                                  ) &&
                                                  !chatState.isLoading
                                              ? () => chatController
                                                    .resumeAgentRun(message.id)
                                              : null,
                                          onRegenerate:
                                              !message.isError &&
                                                  message.role != 'user' &&
                                                  identical(
                                                    message,
                                                    chatState.messages.last,
                                                  ) &&
                                                  !chatState.isLoading
                                              ? chatController.retryLast
                                              : null,
                                          // ↻ segue la modalità: su un compito in
                                          // Agent lo rifà, non chiede un'altra
                                          // risposta — e lo dice.
                                          regenerateTooltip:
                                              identical(
                                                    message,
                                                    chatState.messages.last,
                                                  ) &&
                                                  chatController.retryRerunsTask
                                              ? context.l10n.chatRetryTask
                                              : context.l10n.chatRegenerate,
                                        ),
                                      );
                                    },
                                  ),
                                ),
                                // La vista e la ricerca galleggiano sopra i
                                // messaggi, nel vetro.
                                Positioned(
                                  top: 8,
                                  right: 16,
                                  left: _searchOpen ? 16 : null,
                                  child: _searchOpen
                                      ? ChatSearchBar(
                                          controller: _searchCtrl,
                                          focusNode: _searchFocus,
                                          current: _hit + 1,
                                          total: _hits.length,
                                          onChanged: _search,
                                          onOlder: () => _stepSearch(-1),
                                          onNewer: () => _stepSearch(1),
                                          onClose: _closeSearch,
                                        )
                                      : ChatViewToolbar(onSearch: _openSearch),
                                ),
                                // Reading history is now possible, so getting back
                                // must be one tap — and a reply that landed while
                                // you were up there says so.
                                if (!_atBottom)
                                  Positioned(
                                    right: 16,
                                    bottom: 12,
                                    child: _scrollToBottomButton(),
                                  ),
                              ],
                            ),
                    ),
                  if (chatState.isLoading)
                    chatState.activity != null
                        ? NeuralDashboard(
                            activity: chatState.activity!,
                            onOpenGrafana: _openGrafana,
                            stop: StopTaskButton(
                              waitUntil: chatState.activity!.waitUntil,
                              onStop: chatController.stopAgentTask,
                            ),
                          )
                        // «Sto pensando…» solo finché non arriva la prima parola:
                        // dopo, la risposta che cresce è già il segno che lavora,
                        // e l'indicatore sotto il testo era solo rumore.
                        : (chatState.messages.isEmpty ||
                              chatState.messages.last.role == 'user')
                        ? ReplyWaitIndicator(owner: chatController)
                        : const SizedBox.shrink(),
                  // Actions suggested by the multi-agent pipeline for the last
                  // message — tapping one navigates straight to the target screen
                  // or executes the state change (e.g. refreshing metrics).
                  if (!chatState.isLoading)
                    SuggestedActionsBar(
                      actions:
                          chatState.lastPipelineResult?.suggestedActions ??
                          const [],
                      onStateAction: _executeStateAction,
                    ),
                  // The project met its monthly cloud cap: ask before spending.
                  const CloudCapCard(),
                  ChatInputBar(
                    focusNode: widget.composerFocusNode,
                    // Solo la risposta in chat: il compito agente ha il suo
                    // «Ferma il compito» sopra, col cruscotto.
                    onStop: chatState.isLoading && chatState.activity == null
                        ? chatController.stopReply
                        : null,
                    onSend: (composition) {
                      dispatchComposition(ref, composition);
                      HapticFeedback.lightImpact();
                    },
                    // Only where something runs: in Chat there is no task
                    // to send away.
                    onSendInBackground:
                        ref.watch(
                          agentModeProvider.select((m) => m.executesTools),
                        )
                        ? (composition) {
                            dispatchComposition(
                              ref,
                              composition,
                              background: true,
                            );
                            HapticFeedback.lightImpact();
                          }
                        : null,
                    tools: const ChatComposerTools(),
                    // A second row costs ~50 px: a short panel keeps one.
                    toolsInline: panel.maxHeight < 480,
                    enabled: canCompose,
                    canSend: canSend,
                    steersRun: chatState.activity != null,
                    // Qui sopra ci sono le card: si risponde anche scrivendo.
                    answersQuestions: true,
                    // Ctrl+Z a composer vuoto: l'ultimo compito che ha scritto
                    // file, con la stessa conferma del suo «Annulla».
                    onUndoPastStart: _undoLastTask,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// One row: who answers (and how it goes, when there is something
  /// to say), the engine with its model, and the buttons of the
  /// conversation. What decides about the NEXT message — the mode, the
  /// device, the background — is by the message, in the composer.
  Widget _buildHeader() {
    final project = ref.watch(activeProjectProvider);
    final cloud = ref.watch(projectCloudEngineProvider(project)) != null;
    // Idle it only repeated the engine and its health, which the pill says,
    // in the coral that elsewhere means trouble.
    final busy = ref.watch(
      jarvisPresenceProvider.select((p) => p.mood != JarvisMood.idle),
    );
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 10, 12, 6),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.35),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final title = Row(
            children: [
              Flexible(
                child: Text(
                  context.l10n.chatAssistant,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w600,
                    fontSize: 14,
                  ),
                ),
              ),
              if (busy) ...[
                const SizedBox(width: 10),
                const Expanded(flex: 4, child: JarvisVoiceLine()),
              ],
            ],
          );
          final engine = Row(
            children: [
              if (cloud) ...[
                const Flexible(child: CloudEngineChip()),
                const SizedBox(width: 6),
                const ChatEnginePill(compact: true),
              ] else
                const Flexible(flex: 3, child: ChatEnginePill()),
              // The speed, read from the meter where the tokens pass (D1),
              // never from a /metrics gauge that said «0 tok/s» between
              // scrapes.
              Flexible(
                flex: 2,
                child: InferenceChip(
                  owner: ref.read(aiChatControllerProvider.notifier),
                ),
              ),
            ],
          );
          final tools = _toolCluster([
            ChatBrowserButton(projectPath: project),
            _buildVoiceToggle(),
            if (widget.showSessionsMenu)
              ChatSessionsMenu(lockScope: widget.lockScope),
          ]);
          // Phone-wide: the engine takes a line of its own, or the model's
          // name would have no room beside the buttons.
          if (constraints.maxWidth < 440) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(child: title),
                    tools,
                  ],
                ),
                const SizedBox(height: 4),
                engine,
              ],
            );
          }
          return Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  gradient: const LinearGradient(
                    colors: [HudTheme.accent, HudTheme.violet],
                  ),
                  shape: BoxShape.circle,
                  boxShadow: [
                    BoxShadow(
                      color: HudTheme.accent.withValues(alpha: 0.35),
                      blurRadius: 18,
                    ),
                  ],
                ),
                child: const Icon(AppIcons.ai, color: Colors.white, size: 20),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [title, const SizedBox(height: 4), engine],
                ),
              ),
              const SizedBox(width: 10),
              tools,
            ],
          );
        },
      ),
    );
  }

  /// Una capsula di vetro per i pulsanti della testata: stessa altezza,
  /// stesso bordo, un filo fra l'uno e l'altro.
  Widget _toolCluster(List<Widget> tools) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 4),
    decoration: BoxDecoration(
      color: Colors.white.withValues(alpha: 0.04),
      borderRadius: BorderRadius.circular(12),
      border: Border.all(color: Neon.lilac.withValues(alpha: 0.16)),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final (i, tool) in tools.indexed) ...[
          if (i > 0)
            Container(
              width: 1,
              height: 16,
              margin: const EdgeInsets.symmetric(horizontal: 2),
              color: Colors.white.withValues(alpha: 0.08),
            ),
          tool,
        ],
      ],
    ),
  );

  /// Speaker toggle: the Core's voice on demand. Off by default; turning it
  /// on with missing tooling shows the honest install hint instead of a mute
  /// switch that pretends.
  Widget _buildVoiceToggle() {
    final enabled = ref.watch(
      extendedSettingsProvider.select((s) => s.voiceRepliesEnabled),
    );
    return IconButton(
      onPressed: () {
        final svc = ref.read(voiceOutputServiceProvider);
        if (!enabled) {
          final tooling = svc.detect();
          if (!tooling.ready) {
            ScaffoldMessenger.of(
              context,
            ).showSnackBar(SnackBar(content: Text(tooling.missingHint)));
            return;
          }
        } else {
          svc.stop();
        }
        final s = ref.read(extendedSettingsProvider);
        ref
            .read(extendedSettingsProvider.notifier)
            .setSettings(s.copyWith(voiceRepliesEnabled: !enabled));
      },
      icon: Icon(
        enabled ? AppIcons.speaker : AppIcons.speakerOff,
        color: enabled ? const Color(0xFF5EEAD4) : Colors.white38,
        size: 18,
      ),
      tooltip: enabled ? context.l10n.chatVoiceOn : context.l10n.chatVoiceOff,
      splashRadius: 18,
    );
  }

  /// Uno scope chiesto mentre il compito lavora aspetta che finisca: la
  /// pagina di un altro progetto mostra ancora questa chat, e lo dice.
  Widget _buildScopeHeldNotice() {
    final pending = ref.watch(pendingChatScopeProvider);
    if (pending == null || !ref.watch(chatTaskRunningProvider)) {
      return const SizedBox.shrink();
    }
    final path = ref.watch(activeProjectProvider);
    final where = path == null
        ? context.l10n.chatFreeChat
        : ref.watch(projectTitleProvider(path));
    const base = TextStyle(color: Colors.white70, fontSize: 12, height: 1.35);
    const bold = TextStyle(fontWeight: FontWeight.w700, color: Colors.white);
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 0, 16, 6),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: BoxDecoration(
        color: HudTheme.amber.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: HudTheme.amber.withValues(alpha: 0.4)),
      ),
      child: Row(
        children: [
          Icon(Icons.push_pin_outlined, size: 14, color: HudTheme.amber),
          const SizedBox(width: 8),
          Expanded(
            child: Text.rich(
              TextSpan(
                style: base,
                children: [
                  TextSpan(text: context.l10n.chatHeldBefore),
                  TextSpan(text: where, style: bold),
                  TextSpan(text: context.l10n.chatHeldMiddle),
                  TextSpan(text: context.l10n.commonStop, style: bold),
                  TextSpan(text: context.l10n.chatHeldAfter),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// Opens the local Grafana GPU dashboard for the metric history behind the
  /// inline now-numbers. Best-effort: if Grafana isn't up, the browser simply
  /// shows its own connection error.
  Future<void> _openGrafana() async {
    final uri = grafanaGpuDashboard;
    if (!await launchUrl(uri, mode: LaunchMode.externalApplication)) {
      // Fall back to the browser default handler on desktop Linux.
      await launchUrl(uri);
    }
  }

  Widget _buildConnectionNotice({
    required bool isConfigured,
    required bool isOnline,
  }) {
    // Il nome del motore davvero scelto: «Ollama è spento» con DS4 attivo
    // mandava a cercare il guasto nel posto sbagliato.
    final preset = LocalAiPresets.parse(
      ref.read(extendedSettingsProvider).aiBackendPreset,
    );
    final backend = LocalAiPresets.label(preset);
    // «Personalizzato» è un aggettivo, non un nome: «Personalizzato non
    // risponde» e «il server di Personalizzato» non si leggevano. E
    // l'indirizzo si controlla solo dove l'utente l'ha scritto: DS4, Qwen e
    // Ollama hanno il loro fisso, e «controlla l'indirizzo» mandava a cercare
    // un campo che per loro non esiste.
    final custom = preset == LocalAiBackend.custom;
    final title = custom
        ? (isConfigured
              ? context.l10n.chatCustomDown
              : context.l10n.chatCustomMissing)
        : (isConfigured
              ? context.l10n.chatBackendDown(backend)
              : context.l10n.chatBackendMissing(backend));
    final subtitle = !isConfigured
        ? context.l10n.chatSetAddress(kSettingsEngine)
        : switch (preset) {
            LocalAiBackend.custom => context.l10n.chatStartOrCheck(
              kSettingsEngine,
            ),
            LocalAiBackend.ollama => context.l10n.chatStartOllama,
            _ => context.l10n.chatStartServer(backend),
          };

    return Container(
      margin: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: HudTheme.amber.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: HudTheme.amber.withValues(alpha: 0.35)),
      ),
      child: Row(
        children: [
          Icon(AppIcons.warning, color: HudTheme.amber, size: 18),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w600,
                    fontSize: 12,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.7),
                    fontSize: 11,
                  ),
                ),
              ],
            ),
          ),
          TextButton(
            onPressed: () {
              AppRoutes.navigateTo(context, AppRoutes.settingsAI);
            },
            child: Text(context.l10n.chatSettings),
          ),
        ],
      ),
    );
  }

  Widget _buildEmptyState(bool canSend) {
    final guide = ref.watch(
      extendedSettingsProvider.select((s) => s.brainiacGuideEnabled),
    );
    final inProject = ref.watch(activeProjectProvider) != null;
    // Inside a project with the overlay on she already floats over the
    // page: the empty chat does not show a second one.
    // Nor when the one Core has its place already.
    final floating =
        coreElsewhere(context, ref) ||
        (guide &&
            inProject &&
            ref.watch(
              extendedSettingsProvider.select((s) => s.coreOverlayEnabled),
            ));
    final greeting = _greetingText();
    // Scrollable and centred: the project chat panel is height-tight (it
    // shares the screen with the context rail and the editor), and a project
    // with skills adds chips — the opening screen must never overflow.
    //
    // Centrato DAVVERO: dentro una SingleChildScrollView l'altezza è
    // illimitata, quindi `mainAxisAlignment: center` non aveva effetto e
    // il contenuto restava incollato in alto nonostante il commento. Il
    // vincolo minimo lo rende vero senza togliere lo scorrimento.
    return LayoutBuilder(
      builder: (context, constraints) => SingleChildScrollView(
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: constraints.maxHeight),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 16),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (floating)
                  const SizedBox.shrink()
                else if (guide)
                  // Brainiac greets with her short hair, in a free chat
                  // and inside a project alike (the person's rule).
                  BrainiacFigure(
                    pose: BrainiacPose.saluto,
                    height: 150,
                    utterance: greeting,
                  )
                else
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        colors: [
                          HudTheme.accent.withValues(alpha: 0.3),
                          HudTheme.indigo.withValues(alpha: 0.3),
                        ],
                      ),
                      shape: BoxShape.circle,
                      boxShadow: [
                        BoxShadow(
                          color: HudTheme.accent.withValues(alpha: 0.3),
                          blurRadius: 24,
                        ),
                      ],
                    ),
                    child: Icon(AppIcons.ai, size: 30, color: Colors.white),
                  ),
                const SizedBox(height: 14),
                const Text(
                  'BRAINIAC',
                  style: TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.bold,
                    color: Colors.white,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  // The Core's own greeting — project-aware — instead of a
                  // hardcoded blurb that ignores where we are.
                  greeting,
                  style: TextStyle(fontSize: 14, color: Colors.grey.shade400),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 20),
                const ProjectAgentAtWork(),
                _buildSuggestionChips(canSend),
                const SizedBox(height: 22),
                // Cosa si può fare qui, detto una volta dove si guarda: le
                // modalità, gli allegati e la voce erano funzioni da scoprire
                // per caso.
                const _ChatHints(),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Back to the live end of the conversation. Amber when something landed
  /// while the user was reading further up.
  Widget _scrollToBottomButton() {
    final accent = _unreadBelow ? HudTheme.amber : Colors.white70;
    return Material(
      color: Colors.black.withValues(alpha: 0.72),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: accent.withValues(alpha: 0.45)),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () {
          setState(() {
            _atBottom = true;
            _unreadBelow = false;
          });
          _scrollToBottom();
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.arrow_downward_rounded, size: 15, color: accent),
              if (_unreadBelow) ...[
                const SizedBox(width: 6),
                Text(
                  context.l10n.chatNewAnswer,
                  style: TextStyle(
                    color: accent,
                    fontFamily: 'monospace',
                    fontSize: 11,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  /// The opening line, straight from the conversation so it stays in one
  /// place (and stays project-aware). Markdown emphasis stripped: this is a
  /// caption, not a message bubble.
  String _greetingText() {
    final messages = ref.read(aiChatControllerProvider).messages;
    if (messages.isEmpty) return 'In ascolto.';
    return messages.first.content.replaceAll('**', '');
  }

  /// What to ask first for the thing [project] makes. A project of files has
  /// them on every empty chat; one of code only while it is new («Primi
  /// passi» still there), then its toolchain says more.
  List<String> _firstRequests(String project) {
    final m = ProjectManifest.load(project);
    if (m == null) return const [];
    final made = outcomeOfProject(outcome: m.outcome, recipe: m.recipe);
    if (made == null || (!made.creative && m.onboarded)) return const [];
    return made.firstRequestsIn(context.l10n);
  }

  Widget _buildSuggestionChips(bool canSend) {
    final project = ref.watch(activeProjectProvider);
    // Derived from the project actually open: its toolchain and the user's
    // own skills. Offering "Add battery widget" inside a Python repo made
    // the assistant look like it wasn't paying attention.
    final suggestions = project == null
        ? chatSuggestions(l10n: context.l10n)
        : chatSuggestions(
            l10n: context.l10n,
            projectName: ref.watch(projectTitleProvider(project)),
            kind: detectProjectKind(project),
            skills: const ProjectSkillsService()
                .list(project)
                .map((s) => s.name)
                .toList(),
            hasTests:
                commandsForKind(detectProjectKind(project), project).test !=
                null,
            firstRequests: _firstRequests(project),
          );

    final chatController = ref.read(aiChatControllerProvider.notifier);

    return Wrap(
      spacing: 8,
      runSpacing: 8,
      alignment: WrapAlignment.center,
      children: suggestions.map((suggestion) {
        return ActionChip(
          avatar: suggestion.isSkill
              ? const Icon(Icons.bolt_outlined, size: 14)
              : null,
          label: Text(suggestion.label),
          backgroundColor: Colors.grey.shade900,
          labelStyle: TextStyle(color: Colors.grey.shade300),
          side: BorderSide(color: Colors.grey.shade800),
          onPressed: canSend
              ? () {
                  HapticFeedback.lightImpact();
                  if (suggestion.isSkill) {
                    // A playbook is the START of a request: hand it to the
                    // composer so the user can add the specifics.
                    ref.read(composerPrefillProvider.notifier).state =
                        suggestion.prompt;
                  } else {
                    // Come il campo di testo: in Agent un suggerimento è
                    // un compito, non una domanda alla conversazione.
                    chatController.sendComposed(
                      suggestion.prompt,
                      origin: ComposeOrigin.suggestion,
                    );
                  }
                }
              : null,
        );
      }).toList(),
    );
  }
}

/// What this chat can do, in four short lines, on a new conversation.
class _ChatHints extends StatelessWidget {
  const _ChatHints();

  static const _hints = [
    (Icons.alt_route, 'Chat risponde · Piano propone · Agente esegue'),
    (Icons.alternate_email, '@ per citare un file, un agente o una skill'),
    (Icons.mic_none, 'Ctrl+M per dettare a voce'),
    (Icons.keyboard_return, 'Invio manda · Maiusc+Invio va a capo'),
  ];

  @override
  Widget build(BuildContext context) {
    return Wrap(
      alignment: WrapAlignment.center,
      spacing: 18,
      runSpacing: 8,
      children: [
        for (final (icon, text) in _hints)
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                icon,
                size: 14,
                color: HudTheme.accent.withValues(alpha: 0.7),
              ),
              const SizedBox(width: 6),
              // Flexible: on a phone a hint wraps instead of overflowing.
              Flexible(
                child: Text(
                  text.withKeys,
                  style: TextStyle(
                    fontSize: 12,
                    color: Colors.white.withValues(alpha: 0.6),
                  ),
                ),
              ),
            ],
          ),
      ],
    );
  }
}

/// «Ferma il compito», e mentre l'autopilota aspetta un motore che non
/// risponde «Ferma (in attesa del motore · 1:15)»: chi guarda vede che il
/// compito è vivo, perché è fermo, e che un tocco lo chiude subito.
class StopTaskButton extends StatefulWidget {
  final DateTime? waitUntil;
  final VoidCallback onStop;

  const StopTaskButton({super.key, this.waitUntil, required this.onStop});

  @override
  State<StopTaskButton> createState() => _StopTaskButtonState();
}

class _StopTaskButtonState extends State<StopTaskButton> {
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    _sync();
  }

  @override
  void didUpdateWidget(StopTaskButton old) {
    super.didUpdateWidget(old);
    if (old.waitUntil != widget.waitUntil) _sync();
  }

  /// Il secondo che scorre solo mentre aspetta: fuori dall'attesa nessun
  /// timer, il pannello non si ridisegna per niente.
  void _sync() {
    _tick?.cancel();
    _tick = widget.waitUntil == null
        ? null
        : Timer.periodic(const Duration(seconds: 1), (_) {
            if (mounted) setState(() {});
          });
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final until = widget.waitUntil;
    var label = context.l10n.chatStopTask;
    if (until != null) {
      final left = until.difference(DateTime.now());
      final secs = left.isNegative ? 0 : (left.inMilliseconds / 1000).ceil();
      label = context.l10n.chatStopWaiting(
        '${secs ~/ 60}:${(secs % 60).toString().padLeft(2, '0')}',
      );
    }
    return TextButton.icon(
      onPressed: widget.onStop,
      // Beside «Dettagli», in the last row of the task card.
      style: TextButton.styleFrom(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        minimumSize: const Size(0, 32),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      icon: const Icon(
        Icons.stop_circle_outlined,
        size: 16,
        color: AppColors.systemRed,
      ),
      label: Text(
        label,
        style: const TextStyle(color: AppColors.systemRed, fontSize: 12),
      ),
    );
  }
}
