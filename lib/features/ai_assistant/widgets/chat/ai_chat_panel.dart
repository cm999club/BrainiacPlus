import 'dart:math' as math;

import 'dart:async';

import 'package:brainiac_plus/core/widgets/cosmic/cosmic_backdrop.dart'
    show Neon;
import 'package:brainiac_plus/core/services/local_ai_presets.dart';
import 'package:brainiac_plus/core/services/model_brand.dart';
import 'package:brainiac_plus/core/services/voice_output_service.dart';
import 'package:brainiac_plus/core/theme/app_icons.dart';
import 'package:brainiac_plus/core/theme/colors.dart';
import 'package:brainiac_plus/core/widgets/brainiac/brainiac_figure.dart';
import 'package:brainiac_plus/core/widgets/model_logo.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/ai_chat_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/chat_sessions_controller.dart'
    show activeChatModeProvider, chatSessionsProvider;
import 'package:brainiac_plus/features/ai_assistant/models/agent_mode.dart';
import 'package:brainiac_plus/features/ai_assistant/observability/grafana_links.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/chat_browser_button.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/chat_input_bar.dart';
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
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:material_ui/material_ui.dart';
import '../../services/agent_turn.dart';
import '../../../../core/widgets/dialogs/room_dialog.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:brainiac_plus/features/devices/widgets/device_target_selector.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/providers/generation_handover.dart';
import 'package:brainiac_plus/features/settings/providers/llm_client_provider.dart';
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
      if (mode == null || _taskHoldsChat()) return;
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
                      borderRadius: BorderRadius.circular(20),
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
                  // Two header rows cost ~48 px: only where the panel is tall
                  // enough to give them.
                  _buildHeader(settings, tall: panel.maxHeight >= 480),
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
                                    itemCount: entries.length + pending.length,
                                    itemBuilder: (context, index) {
                                      if (index >= entries.length) {
                                        final request =
                                            pending[index - entries.length];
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
                    enabled: canCompose,
                    canSend: canSend,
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

  Widget _buildHeader(ExtendedAppSettings settings, {bool tall = true}) {
    // Resolved preset values — the raw settings fields hold stale custom
    // entries (old llama.cpp endpoint / GGUF model) the preset ignores.
    final resolvedTarget = settings.aiTarget;
    // Solo il MODELLO, non «backend · modello»: il nome del backend è già
    // nella pastiglia qui accanto, quella che porta il pallino di salute,
    // e la riga di presenza sotto lo ripete una terza volta. Diceva «Qwen
    // (llama.cpp) · qwen3.8-27b» accanto a «● llama.cpp» e a «In ascolto ·
    // Qwen (llama.cpp) online».
    final model = resolvedTarget.model?.trim();
    final modelLabel = (model == null || model.isEmpty)
        ? context.l10n.chatNoModel
        : model;
    final endpointLabel = resolvedTarget.baseUrl;

    return Container(
      margin: const EdgeInsets.fromLTRB(12, 10, 12, 6),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.35),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
      ),
      // Stretto (telefono, pannello incastonato): due righe. In una sola
      // riga titolo, chip, modalità e quattro bottoni chiedono ~620px e a
      // 360 traboccavano di 260.
      child: LayoutBuilder(
        builder: (context, constraints) {
          final avatar = Container(
            padding: const EdgeInsets.all(7),
            decoration: BoxDecoration(
              gradient: LinearGradient(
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
            child: Icon(AppIcons.ai, color: Colors.white, size: 18),
          );
          // Due righe invece di cinque: chi e con quale modello, poi lo
          // stato. L'indirizzo del server sta nel tooltip del modello —
          // serve quando qualcosa non va, non a ogni messaggio.
          final titles = Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Tooltip(
                  message: endpointLabel,
                  // The maker's logo sits before the model; Orca still
                  // reads the title as the one line it was.
                  child: Semantics(
                    label: context.l10n.chatAssistantLabel(modelLabel),
                    excludeSemantics: true,
                    child: Text.rich(
                      TextSpan(
                        children: [
                          TextSpan(
                            text: context.l10n.chatAssistant,
                            style: TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w600,
                              fontSize: 14,
                            ),
                          ),
                          TextSpan(
                            text: '  ·  ',
                            style: TextStyle(
                              color: Colors.white.withValues(alpha: 0.6),
                              fontSize: 12,
                            ),
                          ),
                          // Inside the one line, so it shortens with it.
                          if (modelBrandOf(model) != null)
                            WidgetSpan(
                              alignment: PlaceholderAlignment.middle,
                              child: ModelMark(model: model, size: 14, gap: 5),
                            ),
                          TextSpan(
                            text: modelLabel,
                            style: TextStyle(
                              color: Colors.white.withValues(alpha: 0.6),
                              fontSize: 12,
                            ),
                          ),
                        ],
                      ),
                      // Single line: in tight embedded layouts a wrapped
                      // subtitle grows the header and overflows the column.
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
                const SizedBox(height: 3),
                // The Core speaks here too: same presence, same entity as
                // the dashboard instrument — with the speed beside it, read
                // from the meter where the tokens pass (D1), never from a
                // /metrics gauge that said «0 tok/s» between scrapes.
                Row(
                  children: [
                    const Flexible(child: JarvisVoiceLine()),
                    InferenceChip(
                      owner: ref.read(aiChatControllerProvider.notifier),
                    ),
                  ],
                ),
              ],
            ),
          );
          // Apre la scheda Motore (`AppRoutes.settingsAI`): la scheda «AI»
          // non c'è più, e il suggerimento dice dove si arriva.
          final settingsButton = IconButton(
            onPressed: () {
              AppRoutes.navigateTo(context, AppRoutes.settingsAI);
            },
            icon: const Icon(
              AppIcons.slidersHorizontal,
              color: Colors.white70,
              size: 17,
            ),
            tooltip: context.l10n.chatEngineSettings,
            splashRadius: 18,
          );
          const backendChips = Wrap(
            spacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              CloudEngineChip(),
              ActiveBackendChip(),
              BackendStatusDots(),
            ],
          );
          // 1000, not 700: the right part alone (engine chips with logos,
          // modes, PC/phone, the buttons) needs ~720 px, more with a cloud
          // chip; on a half screen the row ran out of the card (the person,
          // 2026-12-19). In a short panel the second row would push the
          // composer out instead, so there the old 700 stays.
          if (constraints.maxWidth < (tall ? 1000 : 700)) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    avatar,
                    const SizedBox(width: 12),
                    titles,
                    _toolCluster([
                      if (widget.showSessionsMenu)
                        ChatSessionsMenu(lockScope: widget.lockScope),
                      settingsButton,
                    ]),
                  ],
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    backendChips,
                    _buildModeSelector(),
                    const DeviceTargetSelector(compact: true),
                    _toolCluster([
                      _buildBackgroundToggle(),
                      ChatBrowserButton(
                        projectPath: ref.watch(activeProjectProvider),
                      ),
                      _buildVoiceToggle(),
                    ]),
                  ],
                ),
              ],
            );
          }
          return Row(
            children: [
              avatar,
              const SizedBox(width: 12),
              titles,
              const SizedBox(width: 12),
              // Never past the card: if the right part does not fit, it
              // shrinks a little instead of spilling out.
              // The title keeps at least 160 px.
              ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: math.max(0, constraints.maxWidth - 46 - 24 - 160),
                ),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerRight,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      // Honest backend telemetry: which backend ACTUALLY served the
                      // last reply (chip), plus one reachability dot per configured
                      // backend. The composer keeps gating on llmAvailabilityProvider.
                      backendChips,
                      const SizedBox(width: 10),
                      _buildModeSelector(),
                      const SizedBox(width: 6),
                      const DeviceTargetSelector(),
                      const SizedBox(width: 8),
                      // Gli interruttori della conversazione in una capsula sola:
                      // prima erano cinque icone sciolte, con forme e misure
                      // diverse, attaccate ai chip del motore.
                      _toolCluster([
                        _buildBackgroundToggle(),
                        ChatBrowserButton(
                          projectPath: ref.watch(activeProjectProvider),
                        ),
                        _buildVoiceToggle(),
                        if (widget.showSessionsMenu)
                          ChatSessionsMenu(lockScope: widget.lockScope),
                        settingsButton,
                      ]),
                    ],
                  ),
                ),
              ),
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
      borderRadius: BorderRadius.circular(999),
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

  /// Three-way mode selector (Chat / Plan / Agent), Claude-Code style. The
  /// selected mode shows its label; the others are compact icons. Backed by
  /// [agentModeProvider] so it gates real execution, not just the UI.
  Widget _buildModeSelector() {
    final mode = ref.watch(agentModeProvider);
    final locked = _taskHoldsChat();
    return Container(
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.3),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: Colors.white.withValues(alpha: 0.1)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final m in AgentMode.values)
            _modeChip(m, selected: m == mode, locked: locked),
        ],
      ),
    );
  }

  /// The person picked [m]: it applies now and is remembered by the
  /// conversation, which comes back to it.
  void _chooseMode(AgentMode m) {
    ref.read(agentModeProvider.notifier).state = m;
    final chat = ref.read(activeChatModeProvider);
    unawaited(
      ref
          .read(chatSessionsProvider(ref.read(activeProjectProvider)).notifier)
          .setMode(chat.id, m),
    );
  }

  /// Toggle that sends an executing (plan/agent) task to the background queue
  /// instead of blocking the chat. Disabled in Chat mode, where nothing runs.
  Widget _buildBackgroundToggle() {
    final mode = ref.watch(agentModeProvider);
    final on = ref.watch(backgroundModeProvider);
    final enabled = mode.executesTools;
    final color = on && enabled ? HudTheme.accent : Colors.white54;
    return Tooltip(
      message: enabled
          ? (on
                ? context.l10n.chatBackgroundOn
                : context.l10n.chatBackgroundOff)
          : context.l10n.chatBackgroundNA,
      child: Opacity(
        opacity: enabled ? 1 : 0.4,
        child: InkWell(
          borderRadius: BorderRadius.circular(999),
          onTap: enabled
              ? () => ref.read(backgroundModeProvider.notifier).state = !on
              : null,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            decoration: BoxDecoration(
              color: on && enabled
                  ? color.withValues(alpha: 0.18)
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(999),
              border: Border.all(
                color: on && enabled
                    ? color.withValues(alpha: 0.5)
                    : Colors.white.withValues(alpha: 0.1),
              ),
            ),
            child: Icon(Icons.cloud_sync_outlined, size: 16, color: color),
          ),
        ),
      ),
    );
  }

  /// Un compito lavora in questa chat: cambiare modalità ricostruiva il
  /// runner e la chat, e lo staccava a metà. Vale anche per una risposta
  /// in arrivo, che faceva la stessa fine.
  bool _taskHoldsChat() =>
      ref.watch(chatTaskRunningProvider) ||
      ref.watch(aiChatControllerProvider.select((s) => s.isLoading));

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

  Widget _modeChip(
    AgentMode m, {
    required bool selected,
    required bool locked,
  }) {
    final color = switch (m) {
      AgentMode.chat => Colors.white70,
      AgentMode.plan => HudTheme.amber,
      AgentMode.agent => HudTheme.accent,
    };
    final icon = switch (m) {
      AgentMode.chat => Icons.chat_bubble_outline,
      AgentMode.plan => Icons.map_outlined,
      AgentMode.agent => Icons.bolt,
    };
    final tip = switch (m) {
      AgentMode.chat => context.l10n.chatModeChatTip,
      AgentMode.plan => context.l10n.chatModePlanTip,
      AgentMode.agent => context.l10n.chatModeAgentTip,
    };
    return Tooltip(
      message: locked && !selected ? context.l10n.chatHeldTip : tip,
      child: InkWell(
        borderRadius: BorderRadius.circular(999),
        onTap: locked ? null : () => _chooseMode(m),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
          decoration: BoxDecoration(
            color: selected
                ? color.withValues(alpha: 0.18)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(
              color: selected
                  ? color.withValues(alpha: 0.5)
                  : Colors.transparent,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 13, color: selected ? color : Colors.white38),
              if (selected) ...[
                const SizedBox(width: 4),
                Text(
                  m.label,
                  style: TextStyle(
                    color: color,
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ],
          ),
        ),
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
    final floating =
        guide &&
        inProject &&
        ref.watch(extendedSettingsProvider.select((s) => s.coreOverlayEnabled));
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
      shape: StadiumBorder(
        side: BorderSide(color: accent.withValues(alpha: 0.45)),
      ),
      child: InkWell(
        customBorder: const StadiumBorder(),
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

/// Pill naming the backend that ACTUALLY served the last reply. Hidden on the
/// selected primary; amber with a `· riserva` suffix when the fallback
/// answered. Hidden until the first reply ([activeBackendUrlProvider] still
/// null). Public so the header telemetry is widget-testable on its own.
class ActiveBackendChip extends ConsumerWidget {
  const ActiveBackendChip({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final active = ref.watch(activeBackendUrlProvider);
    if (active == null) return const SizedBox.shrink();
    final service = ref.watch(ollamaServiceProvider);
    final isPrimary = active == service.baseUrl;
    // Sul primario questa pastiglia non diceva niente che i pallini
    // accanto non dicessero già — gli stessi pallini portano il nome E la
    // salute — e il nome del backend finiva scritto tre volte nella
    // stessa striscia. Resta solo quando ha una notizia sua: che stai
    // girando sul ripiego.
    if (isPrimary) return const SizedBox.shrink();
    const color = HudTheme.amber;
    final label = context.l10n.chatFallbackLabel(
      LocalAiPresets.labelForUrl(active),
    );
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: color.withValues(alpha: 0.55)),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: color,
          fontSize: 11,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

/// One reachability dot per configured backend (primary, then fallback),
/// replacing the old merged Online/Offline badge that couldn't say WHICH
/// backend was up. When failover is disabled the fallback dot goes gray with
/// a "motore di riserva disattivato" tooltip: disabled, not down.
class BackendStatusDots extends ConsumerWidget {
  const BackendStatusDots({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(extendedSettingsProvider);
    final target = settings.aiTarget;
    final status = ref.watch(backendStatusProvider).asData?.value;

    Color upDown(bool? up) =>
        up == null ? Colors.blueGrey : (up ? HudTheme.ok : HudTheme.danger);

    // Compact names (spec: "● DS4  ● Ollama") — the full labelForUrl text
    // ('DwarfStar (DS4)') squeezes the header title into wrapping.
    String shortLabel(String url) {
      if (url.startsWith(LocalAiPresets.ds4BaseUrl)) return 'DS4';
      if (url.startsWith(LocalAiPresets.ollamaBaseUrl)) return 'Ollama';
      // Mancava, ed è il preset attivo: 'Qwen (llama.cpp)' per intero è
      // esattamente ciò che il commento qui sopra dice di evitare.
      if (url.startsWith(LocalAiPresets.llamacppBaseUrl)) return 'llama.cpp';
      return LocalAiPresets.labelForUrl(url);
    }

    // Each dot with the logo of the model its engine runs.
    final dots = <Widget>[
      _dot(shortLabel(target.baseUrl), upDown(status?.primary), target.model),
    ];
    final fallbackUrl = target.fallbackBaseUrl;
    if (fallbackUrl != null) {
      final label = shortLabel(fallbackUrl);
      if (!settings.aiFailoverEnabled) {
        dots.add(
          Tooltip(
            message: context.l10n.chatFallbackOff,
            child: _dot(label, Colors.grey, target.fallbackModel),
          ),
        );
      } else {
        dots.add(_dot(label, upDown(status?.fallback), target.fallbackModel));
      }
    }
    return Wrap(spacing: 10, children: dots);
  }

  Widget _dot(String label, Color color, String? model) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 7,
          height: 7,
          decoration: BoxDecoration(shape: BoxShape.circle, color: color),
        ),
        const SizedBox(width: 5),
        ModelMark(model: model, size: 14, gap: 4),
        Text(
          label,
          style: TextStyle(
            color: Colors.white.withValues(alpha: 0.7),
            fontSize: 11,
          ),
        ),
      ],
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
