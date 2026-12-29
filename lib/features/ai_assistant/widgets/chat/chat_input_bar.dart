import 'package:brainiac_plus/core/platform/primary_shortcut.dart';
import 'dart:async';
import 'dart:io' show FileSystemEntity;

import 'package:brainiac_plus/core/services/voice_input_service.dart';
import 'package:brainiac_plus/core/theme/app_icons.dart';
import 'package:brainiac_plus/core/widgets/bar/bar_metrics.dart';
import 'package:brainiac_plus/core/widgets/brainiac/brainiac_overlay.dart'
    show BrainiacDockTarget;
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/voice_capture_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/ai_chat_controller.dart'
    show composerPrefillProvider;
import 'package:brainiac_plus/features/ai_assistant/controllers/interaction_broker_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/models/chat_composition.dart';
import 'package:brainiac_plus/features/ai_assistant/models/interaction.dart';
import 'package:brainiac_plus/features/ai_assistant/services/attachment_payload.dart'
    show imageMime;
import 'package:brainiac_plus/features/ai_assistant/services/mention_source.dart';
import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_providers.dart';
import 'package:brainiac_plus/features/ai_assistant/providers/skill_catalog_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/services/skill_catalog.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/slash_menu.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/attached_folders_bar.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/chat_sessions_controller.dart'
    show activeChatAttachedRootsProvider;
import 'package:path/path.dart' as p;
import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/hud_theme.dart';
import 'package:brainiac_plus/core/widgets/cosmic/cosmic_backdrop.dart'
    show Neon;
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:brainiac_plus/core/utils/edit_history.dart';

/// The message composer: plain prose plus first-class context. Type `@` to
/// mention a file, agent or skill; use the `＋` button to attach an image
/// (screenshot), a file, or a link; or drag files straight onto the composer.
/// Everything the user pins shows as a removable chip and travels with the
/// message as structured context, so the assistant acts on exact references
/// instead of guessing.
class ChatInputBar extends ConsumerStatefulWidget {
  final void Function(ChatComposition) onSend;

  /// Si può SCRIVERE: campo, microfono, allegati, trascinamento. Resta
  /// vero mentre l'assistente risponde — con un modello locale a poche
  /// decine di token al secondo, congelare il composer per tutta la
  /// risposta significa impedire di abbozzare la domanda dopo.
  final bool enabled;

  /// Si può INVIARE adesso: solo il bottone e il tasto Invio. Falso
  /// mentre una risposta è in volo. Default: uguale a [enabled], così
  /// chi non distingue i due permessi non cambia comportamento.
  final bool? canSend;

  /// Un compito dell'agente è in corso: quello che si scrive va a lui.
  final bool steersRun;

  /// Lets the owner move focus into the field (a keyboard shortcut on the
  /// dashboard). Owned by the caller when given; otherwise the bar makes
  /// its own.
  final FocusNode? focusNode;

  /// When set, a reply is being written and the send button becomes a stop
  /// button that calls this — the one control every assistant has there.
  final VoidCallback? onStop;

  /// Il compositore sotto la conversazione, dove si vedono le card: quello
  /// che scrivi mentre l'agente aspetta una tua scelta è la risposta. False
  /// (la plancia, che non mostra le card): non risponde mai a una domanda
  /// che non vedi.
  final bool answersQuestions;

  /// Ctrl+Z quando nel composer non resta niente da annullare (campo vuoto,
  /// nessuna chip, nessun passo indietro): la chat lo usa per «Annulla
  /// l'ultimo compito», con la sua conferma. Null: Ctrl+Z si ferma qui.
  final VoidCallback? onUndoPastStart;

  /// Sends this one message as a background task. When set, a small arrow
  /// beside «Invia» opens the choice, in words: here in the chat, or in the
  /// background. Null (Chat mode, the dashboard): no arrow.
  final void Function(ChatComposition)? onSendInBackground;

  /// What decides how the message is handled (the mode, the device), drawn
  /// under the field between «+» and «Invia». Null: one row, as before.
  final Widget? tools;

  /// [tools] beside «+» on the field's own row, where the panel is too
  /// short for two. Only from [kToolsInlineMinWidth] up: under it the field
  /// would have nothing left.
  final bool toolsInline;

  static const double kToolsInlineMinWidth = 620;

  const ChatInputBar({
    super.key,
    required this.onSend,
    this.enabled = true,
    this.canSend,
    this.steersRun = false,
    this.focusNode,
    this.onStop,
    this.answersQuestions = false,
    this.onUndoPastStart,
    this.onSendInBackground,
    this.tools,
    this.toolsInline = false,
  });

  @override
  ConsumerState<ChatInputBar> createState() => _ChatInputBarState();
}

/// Una bozza del composer: il testo col cursore e le chip.
@immutable
class _Draft {
  final TextEditingValue value;
  final List<ChatAttachment> attachments;
  const _Draft(this.value, this.attachments);

  static const empty = _Draft(TextEditingValue.empty, []);

  @override
  bool operator ==(Object other) =>
      other is _Draft &&
      other.value.text == value.text &&
      listEquals(other.attachments, attachments);

  @override
  int get hashCode => Object.hash(value.text, Object.hashAll(attachments));
}

class _ChatInputBarState extends ConsumerState<ChatInputBar> {
  final _controller = TextEditingController();
  late final FocusNode _focusNode = widget.focusNode ?? FocusNode();
  final _layerLink = LayerLink();
  final _attachments = <ChatAttachment>[];

  OverlayEntry? _mentionOverlay;

  /// Ctrl+Z e Ctrl+Maiusc+Z del composer: testo e chip insieme. Il campo di
  /// Flutter ricorda solo il testo: dopo aver scelto una `@menzione`
  /// Ctrl+Z rimetteva «@que» lasciando la chip, e una chip tolta per sbaglio
  /// non tornava più. Riparte vuota a ogni invio.
  final _history = EditHistory<_Draft>(_Draft.empty);

  /// L'ultimo messaggio mandato, che ↑ nel campo vuoto rimette in bozza.
  _Draft? _lastSent;

  /// The text typed after the active `@`, or null when no mention is in flight.
  String? _mentionQuery;

  /// The highlighted row of the mention popup, moved with ↑/↓ and picked
  /// with Invio.
  int _mentionIndex = 0;

  List<MentionCandidate> get _mentionResults =>
      ref.read(mentionSourceProvider).query(_mentionQuery ?? '');

  /// The text typed after a `/` that starts the field or follows a space,
  /// or null when the `/` menu is closed. Shares [_mentionIndex] and the
  /// overlay with `@`: only one of the two is open at a time.
  String? _slashQuery;

  List<SkillEntry> get _slashResults =>
      slashMatches(ref.read(skillCatalogProvider), _slashQuery ?? '');

  /// True while files are being dragged over the composer, for the drop hint.
  bool _dragging = false;

  /// Ticks once a second while recording: without it you have no idea how
  /// long you have been talking.
  Timer? _recordingTicker;
  Duration _recordingElapsed = Duration.zero;

  @override
  void initState() {
    super.initState();
    // Dictated, or still being dictated, before this bar was here.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _followCapture(ref.read(voiceCaptureProvider));
      _takePrefill(ref.read(composerPrefillProvider));
    });
  }

  void _takePrefill(String? text) {
    if (text == null || text.isEmpty) return;
    // Only the composer on the route in front takes it. The dashboard's
    // docked composer stays mounted under the chat sheet and under a
    // project's screen: it was mounted first, so it won the handoff and
    // a skill, a suggestion or a dictation vanished into a hidden field.
    if (!(ModalRoute.isCurrentOf(context) ?? true)) return;
    // Append, never clobber: dictating after typing must not eat the text.
    final existing = _controller.text.trim();
    final merged = existing.isEmpty ? text : '$existing $text';
    _controller.text = merged;
    _controller.selection = TextSelection.collapsed(offset: merged.length);
    _remember();
    _focusNode.requestFocus();
    setState(() {});
    ref.read(composerPrefillProvider.notifier).state = null;
  }

  /// Follows the capture, not the button: Ctrl+M and the Core start one too,
  /// and one may be running when this bar appears.
  void _followCapture(VoiceCaptureState state) {
    if (state != VoiceCaptureState.recording) return _stopTicker();
    final since = ref.read(voiceCaptureProvider.notifier).recordingSince;
    _startTicker(
      since == null ? Duration.zero : DateTime.now().difference(since),
    );
    setState(() {});
  }

  void _startTicker(Duration elapsed) {
    _recordingElapsed = elapsed;
    _recordingTicker?.cancel();
    _recordingTicker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      setState(() => _recordingElapsed += const Duration(seconds: 1));
    });
  }

  void _stopTicker() {
    _recordingTicker?.cancel();
    _recordingTicker = null;
  }

  /// Abandons the capture without transcribing — for when you misspoke.
  Future<void> _cancelVoice() async {
    await ref.read(voiceInputServiceProvider).cancel();
    ref.read(voiceCaptureProvider.notifier).reset();
    if (mounted) setState(() {});
  }

  /// Picks which source the microphone button records from.
  Future<void> _openMicMenu() async {
    final svc = ref.read(voiceInputServiceProvider);
    final diagnosis = await svc.diagnose();
    if (!mounted) return;
    final current = ref.read(extendedSettingsProvider).voiceInputDeviceId;

    final chosen = await showDialog<String?>(
      context: context,
      builder: (context) => SimpleDialog(
        title: Text(context.l10n.chatMicSource),
        children: [
          if (diagnosis.sources.isEmpty)
            Padding(
              padding: EdgeInsets.all(16),
              child: Text(context.l10n.chatNoSources),
            ),
          SimpleDialogOption(
            onPressed: () => Navigator.pop(context, ''),
            child: Row(
              children: [
                Icon(
                  current == null ? Icons.check : Icons.circle_outlined,
                  size: 16,
                ),
                const SizedBox(width: 10),
                Text(context.l10n.chatMicAuto),
              ],
            ),
          ),
          for (final source in diagnosis.sources)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, source.id),
              child: Row(
                children: [
                  Icon(
                    current == source.id ? Icons.check : Icons.circle_outlined,
                    size: 16,
                  ),
                  const SizedBox(width: 10),
                  Flexible(
                    child: Text(
                      source.isMonitor
                          ? context.l10n.chatMicMonitor(source.label)
                          : source.label,
                      maxLines: 2,
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
    if (chosen == null || !mounted) return;
    final settings = ref.read(extendedSettingsProvider);
    await ref
        .read(extendedSettingsProvider.notifier)
        .setSettings(
          settings.copyWith(
            voiceInputDeviceId: chosen.isEmpty ? null : chosen,
            clearVoiceInputDevice: chosen.isEmpty,
          ),
        );
  }

  /// One shared flow with the Ctrl+M hotkey: the controller records and
  /// transcribes; the words come back through the composer prefill this bar
  /// already listens to. Voice never auto-sends.
  Future<void> _toggleVoice() async {
    final result = await ref.read(voiceCaptureProvider.notifier).toggle();
    if (!mounted) return;
    switch (result) {
      case VoiceToggleResult.empty:
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(context.l10n.chatHeardNothing)));
      case VoiceToggleResult.missingTooling:
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              ref.read(voiceInputServiceProvider).detect().missingHint,
            ),
          ),
        );
      case VoiceToggleResult.noMicrophone:
        // Say exactly what the machine can hear, and offer the way out.
        final diagnosis = ref.read(voiceCaptureProvider.notifier).lastDiagnosis;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            duration: const Duration(seconds: 8),
            content: Text(diagnosis?.explanation ?? context.l10n.chatNoMic),
            action: SnackBarAction(
              label: context.l10n.chatChooseSource,
              onPressed: _openMicMenu,
            ),
          ),
        );
      case VoiceToggleResult.started:
      case VoiceToggleResult.transcribed:
      case VoiceToggleResult.busy:
        break;
    }
  }

  @override
  void dispose() {
    _recordingTicker?.cancel();
    _removeOverlay();
    _controller.dispose();
    if (widget.focusNode == null) _focusNode.dispose();
    super.dispose();
  }

  bool get _hasContent =>
      _controller.text.trim().isNotEmpty || _attachments.isNotEmpty;

  bool get _canSendNow => (widget.canSend ?? widget.enabled) && widget.enabled;

  /// Testo scritto mentre una domanda aspetta: va a lei, anche a invio
  /// spento. Solo testo: un allegato da solo non risponde e non scavalca
  /// l'invio spento.
  bool get _canAnswerNow =>
      _pendingQuestion != null && _controller.text.trim().isNotEmpty;

  /// La domanda dell'agente che aspetta questa chat: finché c'è, quello che
  /// scrivi qui è la risposta (testo libero della prima domanda).
  InteractionRequest? get _pendingQuestion {
    if (!widget.answersQuestions) return null;
    for (final r in ref.read(pendingForChatProvider)) {
      if (r.kind == InteractionKind.question && r.questions.isNotEmpty) {
        return r;
      }
    }
    return null;
  }

  /// [send] is where the message goes: here by default, or the background.
  void _handleSubmit({void Function(ChatComposition)? send}) {
    final question = _pendingQuestion;
    final typed = _controller.text.trim();
    if (question != null && typed.isNotEmpty) {
      _removeOverlay();
      ref
          .read(interactionBrokerProvider)
          .answer(
            question.id,
            InteractionAnswer(
              texts: {question.questions.first.question: typed},
            ),
          );
      _startOver(_Draft(TextEditingValue(text: typed), const []));
      _controller.clear();
      setState(() {
        _mentionQuery = null;
        _slashQuery = null;
      });
      return;
    }
    if (!_hasContent || !_canSendNow) return;
    _removeOverlay();
    (send ?? widget.onSend)(
      ChatComposition(
        text: _controller.text.trim(),
        attachments: List.unmodifiable(_attachments),
      ),
    );
    _startOver(_draft);
    _controller.clear();
    setState(() {
      _attachments.clear();
      _mentionQuery = null;
      _slashQuery = null;
    });
  }

  void _addAttachment(ChatAttachment a) {
    setState(() {
      if (!_attachments.contains(a)) _attachments.add(a);
    });
    _remember();
  }

  void _removeAttachment(ChatAttachment a) {
    setState(() => _attachments.remove(a));
    _remember();
  }

  // ── Annulla / Rifai ───────────────────────────────────────────────────

  _Draft get _draft => _Draft(_controller.value, List.of(_attachments));

  /// Un passo nella cronologia: una chip, un incolla, una dettatura.
  void _remember() => _history.record(_draft);

  /// Ctrl+Z. True se c'era qualcosa da annullare.
  bool _undo() => _apply(_history.undo());

  /// Ctrl+Maiusc+Z o Ctrl+Y.
  bool _redo() => _apply(_history.redo());

  bool _apply(_Draft? draft) {
    if (draft == null) return false;
    final v = draft.value;
    _controller.value = v.selection.isValid
        ? v
        : v.copyWith(selection: TextSelection.collapsed(offset: v.text.length));
    _removeOverlay();
    setState(() {
      _attachments
        ..clear()
        ..addAll(draft.attachments);
      _mentionQuery = null;
      _slashQuery = null;
    });
    return true;
  }

  /// Dopo un invio si riparte da una bozza vuota: Ctrl+Z non rimette nel
  /// campo un messaggio già partito (sembrava annullarlo). Per riaverlo in
  /// bozza c'è ↑ col campo vuoto.
  void _startOver(_Draft sent) {
    _lastSent = sent;
    _history.reset(_Draft.empty);
  }

  // ── Mention autocomplete ──────────────────────────────────────────────

  /// Recomputes the active mention from the text before the caret: the query
  /// is whatever follows the last `@` when no whitespace separates it from the
  /// cursor. Drives the popup on/off.
  void _onChanged(String text) {
    final step = typingStep(_history.current.value.text, text);
    if (!_controller.value.composing.isValid ||
        _controller.value.composing.isCollapsed) {
      _history.record(_draft, typing: step.typing, closes: step.closes);
    }
    final sel = _controller.selection.baseOffset;
    final upToCaret = sel < 0 ? text : text.substring(0, sel);
    final space = RegExp(r'\s');
    final at = upToCaret.lastIndexOf('@');
    var valid = at >= 0 && !upToCaret.substring(at).contains(space);
    // `/` opens the skills only as the start of a word: `src/app` is a path.
    final slash = upToCaret.lastIndexOf('/');
    var slashValid =
        slash >= 0 &&
        (slash == 0 || space.hasMatch(upToCaret[slash - 1])) &&
        !upToCaret.substring(slash).contains(space);
    if (valid && slashValid) {
      valid = at > slash;
      slashValid = !valid;
    }
    final opening = slashValid && _slashQuery == null;
    // A skill saved a moment ago is in the list: the catalogue reads the
    // files when it builds.
    if (opening) ref.invalidate(skillCatalogProvider);
    setState(() {
      _mentionQuery = valid ? upToCaret.substring(at + 1) : null;
      _slashQuery = slashValid ? upToCaret.substring(slash + 1) : null;
      _mentionIndex = 0;
    });
    if (_mentionQuery == null && _slashQuery == null) {
      _removeOverlay();
    } else {
      _showOverlay();
      _mentionOverlay?.markNeedsBuild();
    }
  }

  void _pickMention(MentionCandidate c) {
    final text = _controller.text;
    final sel = _controller.selection.baseOffset;
    final caret = sel < 0 ? text.length : sel;
    final at = text.substring(0, caret).lastIndexOf('@');
    if (at >= 0) {
      final next = text.replaceRange(at, caret, '');
      _controller.value = TextEditingValue(
        text: next,
        selection: TextSelection.collapsed(offset: at),
      );
    }
    _addAttachment(c.toAttachment());
    setState(() => _mentionQuery = null);
    _removeOverlay();
    _focusNode.requestFocus();
  }

  /// Puts [entry]'s chip in place of the `/query` being typed. An MCP prompt
  /// that needs no argument is fetched now, so the send carries its text;
  /// until it arrives (or if it fails) the chip asks the model to load it.
  void _pickSlash(SkillEntry entry) {
    final text = _controller.text;
    final sel = _controller.selection.baseOffset;
    final caret = sel < 0 ? text.length : sel;
    final slash = text.substring(0, caret).lastIndexOf('/');
    if (slash >= 0) {
      _controller.value = TextEditingValue(
        text: text.replaceRange(slash, caret, ''),
        selection: TextSelection.collapsed(offset: slash),
      );
    }
    _addSkill(entry);
    setState(() => _slashQuery = null);
    _removeOverlay();
    _focusNode.requestFocus();
  }

  void _addSkill(SkillEntry entry) {
    final chip = skillChip(entry);
    _addAttachment(chip);
    final prompt = entry.prompt;
    final server = entry.server;
    if (prompt == null || server == null) return;
    if (prompt.requiredArguments.isNotEmpty) return;
    ref
        .read(mcpRegistryProvider)
        .getPrompt(server, prompt.name, const {})
        .then((body) {
          if (!mounted) return;
          final i = _attachments.indexOf(chip);
          if (i < 0) return;
          final filled = ChatAttachment.skill(entry.name, body: body);
          setState(() => _attachments[i] = filled);
          // Anche nei passi di Ctrl+Z, o un annulla rimetterebbe la chip
          // senza il suo testo.
          _history.updateAll(
            (d) => d.attachments.contains(chip)
                ? _Draft(d.value, [
                    for (final x in d.attachments) x == chip ? filled : x,
                  ])
                : d,
          );
        })
        .catchError((Object _) {});
  }

  void _showOverlay() {
    if (_mentionOverlay != null) return;
    _mentionOverlay = OverlayEntry(builder: _buildMentionPopup);
    Overlay.of(context).insert(_mentionOverlay!);
  }

  void _removeOverlay() {
    _mentionOverlay?.remove();
    _mentionOverlay = null;
  }

  Widget _buildMentionPopup(BuildContext context) {
    if (_slashQuery != null) {
      return _abovePopup(
        SlashMenu(
          entries: ref.read(skillCatalogProvider),
          query: _slashQuery!,
          highlighted: _mentionIndex,
          onPick: _pickSlash,
        ),
      );
    }
    final results = _mentionResults;
    return _abovePopup(
      Container(
        constraints: const BoxConstraints(maxHeight: 260),
        decoration: BoxDecoration(
          color: HudTheme.background,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: Colors.white.withValues(alpha: 0.1)),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.5),
              blurRadius: 24,
            ),
          ],
        ),
        child: results.isEmpty
            ? Padding(
                padding: EdgeInsets.all(16),
                child: Text(
                  context.l10n.chatNoResults,
                  style: TextStyle(color: Colors.white60, fontSize: 13),
                ),
              )
            : ListView.builder(
                padding: const EdgeInsets.symmetric(vertical: 6),
                shrinkWrap: true,
                itemCount: results.length,
                itemBuilder: (context, i) => _mentionTile(
                  results[i],
                  highlighted: i == _mentionIndex % results.length,
                ),
              ),
      ),
    );
  }

  /// The popup's place: above the composer's top-left corner.
  Widget _abovePopup(Widget child) => Positioned(
    width: 340,
    child: CompositedTransformFollower(
      link: _layerLink,
      showWhenUnlinked: false,
      offset: const Offset(0, -8),
      followerAnchor: Alignment.bottomLeft,
      targetAnchor: Alignment.topLeft,
      child: Material(color: Colors.transparent, child: child),
    ),
  );

  Widget _mentionTile(MentionCandidate c, {bool highlighted = false}) {
    return InkWell(
      onTap: () => _pickMention(c),
      child: Container(
        color: highlighted ? Colors.white.withValues(alpha: 0.08) : null,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(
            children: [
              Icon(_kindIcon(c.kind), size: 16, color: _kindColor(c.kind)),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      c.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Colors.white, fontSize: 13),
                    ),
                    if (c.sublabel != null && c.sublabel != c.label)
                      Text(
                        c.sublabel!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white60,
                          fontSize: 11,
                        ),
                      ),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: _kindColor(c.kind).withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  c.kind.label.toLowerCase(),
                  style: TextStyle(color: _kindColor(c.kind), fontSize: 10),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ── Attach menu (image / file / link) ─────────────────────────────────

  Future<void> _attachMedia({required bool imageOnly}) async {
    _removeOverlay();
    final result = await FilePicker.platform.pickFiles(
      type: imageOnly ? FileType.image : FileType.any,
      withData: false,
    );
    final path = result?.files.singleOrNull?.path;
    if (path == null) return;
    _addAttachment(
      ChatAttachment(
        kind: imageOnly ? AttachmentKind.image : AttachmentKind.file,
        value: path,
      ),
    );
  }

  Future<void> _attachLink() async {
    _removeOverlay();
    final url = await showDialog<String>(
      context: context,
      builder: (context) => const _LinkDialog(),
    );
    if (url == null || url.trim().isEmpty) return;
    _addAttachment(
      ChatAttachment(kind: AttachmentKind.link, value: url.trim()),
    );
  }

  /// Files dragged from the OS file manager onto the composer become
  /// attachments, typed (image vs file) by extension — the same chips the
  /// attach menu produces. A folder dragged in is attached to the chat
  /// (read-only, like «Una cartella del PC»): a folder as a file
  /// attachment was unreadable.
  Future<void> _onFilesDropped(DropDoneDetails detail) async {
    setState(() => _dragging = false);
    for (final file in detail.files) {
      if (file.path.isEmpty) continue;
      if (FileSystemEntity.isDirectorySync(file.path)) {
        final messenger = ScaffoldMessenger.maybeOf(context);
        final l10n = context.l10n;
        if (await attachFolderToChat(context, ref, file.path)) {
          final alias = ref
              .read(activeChatAttachedRootsProvider)
              .where((r) => p.equals(r.path, p.normalize(file.path)))
              .map((r) => r.alias)
              .firstOrNull;
          if (alias != null) {
            messenger?.showSnackBar(
              SnackBar(content: Text(l10n.chatFolderDropped(alias))),
            );
          }
        }
        if (!mounted) return;
        continue;
      }
      _addAttachment(ChatAttachment.forFile(file.path));
    }
  }

  void _openAttachMenu() {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: HudTheme.background,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      // Cinque voci: su una finestra bassa il foglio scorre invece di
      // tagliare l'ultima.
      builder: (context) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(height: 8),
              _attachOption(
                icon: Icons.image_outlined,
                color: HudTheme.ok,
                title: context.l10n.chatAttachImage,
                // It said the assistant read an image from its path: only a
                // model that sees images reads one.
                subtitle: context.l10n.chatAttachImageSub,
                onTap: () {
                  Navigator.pop(context);
                  _attachMedia(imageOnly: true);
                },
              ),
              _attachOption(
                icon: Icons.attach_file,
                color: HudTheme.amber,
                title: context.l10n.chatAttachFile,
                subtitle: context.l10n.chatAttachFileSub,
                onTap: () {
                  Navigator.pop(context);
                  _attachMedia(imageOnly: false);
                },
              ),
              _attachOption(
                icon: Icons.link,
                color: Colors.lightBlueAccent,
                title: context.l10n.chatAttachLink,
                subtitle: context.l10n.chatAttachLinkSub,
                onTap: () {
                  Navigator.pop(context);
                  _attachLink();
                },
              ),
              _attachOption(
                icon: Icons.folder_copy_outlined,
                color: HudTheme.violetSoft,
                title: context.l10n.chatAttachProject,
                subtitle: context.l10n.chatAttachProjectSub,
                onTap: () {
                  Navigator.pop(context);
                  pickProjectForChat(this.context, ref);
                },
              ),
              _attachOption(
                icon: Icons.drive_folder_upload_outlined,
                color: HudTheme.violetSoft,
                title: context.l10n.chatAttachFolder,
                subtitle: context.l10n.chatAttachFolderSub,
                onTap: () {
                  Navigator.pop(context);
                  pickFolderForChat(this.context, ref);
                },
              ),
              const SizedBox(height: 8),
            ],
          ),
        ),
      ),
    );
  }

  Widget _attachOption({
    required IconData icon,
    required Color color,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
  }) {
    return ListTile(
      leading: Icon(icon, color: color),
      title: Text(title, style: const TextStyle(color: Colors.white)),
      subtitle: Text(
        subtitle,
        style: const TextStyle(color: Colors.white60, fontSize: 12),
      ),
      onTap: onTap,
    );
  }

  /// Keys the composer answers to; everything else goes on up the tree.
  ///
  /// - Invio sends — or, with the `@` popup open, picks the highlighted
  ///   match (it used to send the raw «@que» instead). Maiusc+Invio stays
  ///   the newline, handled by the field. A TextField with maxLines: null
  ///   gets TextInputAction.newline, so onSubmitted never fires on desktop.
  /// - ↑/↓ move through the popup.
  /// - Esc closes the popup, else throws away a voice capture in flight;
  ///   with neither, it is left for the sheet around us to close.
  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    final popup = _mentionOverlay != null;
    final slash = popup && _slashQuery != null;
    final skills = slash ? _slashResults : const <SkillEntry>[];
    final results = popup && !slash
        ? _mentionResults
        : const <MentionCandidate>[];
    final count = slash ? skills.length : results.length;

    // Ctrl+Z / Ctrl+Maiusc+Z / Ctrl+Y: la cronologia del composer, sempre
    // (anche a vuoto), così il campo non usa la sua che non sa delle chip.
    final keys = HardwareKeyboard.instance;
    final primary = keys.isControlPressed || keys.isMetaPressed;
    if (primary &&
        !keys.isAltPressed &&
        (key == LogicalKeyboardKey.keyZ || key == LogicalKeyboardKey.keyY) &&
        !(_controller.value.composing.isValid &&
            !_controller.value.composing.isCollapsed)) {
      if (key == LogicalKeyboardKey.keyZ && !keys.isShiftPressed) {
        final undone = _undo();
        if (!undone &&
            !keys.isShiftPressed &&
            _controller.text.isEmpty &&
            _attachments.isEmpty) {
          widget.onUndoPastStart?.call();
        }
      } else {
        _redo();
      }
      return KeyEventResult.handled;
    }

    // ↑ nel campo vuoto: l'ultimo messaggio mandato torna in bozza, testo
    // e chip, da correggere e rimandare.
    if (key == LogicalKeyboardKey.arrowUp &&
        !popup &&
        !primary &&
        _controller.text.isEmpty &&
        _attachments.isEmpty &&
        _lastSent != null) {
      _apply(_lastSent);
      _remember();
      return KeyEventResult.handled;
    }

    if (key == LogicalKeyboardKey.escape) {
      if (popup) {
        setState(() {
          _mentionQuery = null;
          _slashQuery = null;
        });
        _removeOverlay();
        return KeyEventResult.handled;
      }
      if (ref.read(voiceCaptureProvider) == VoiceCaptureState.recording) {
        _cancelVoice();
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }

    if (popup && count > 0) {
      if (key == LogicalKeyboardKey.arrowDown ||
          key == LogicalKeyboardKey.arrowUp) {
        final step = key == LogicalKeyboardKey.arrowDown ? 1 : -1;
        setState(() => _mentionIndex = (_mentionIndex + step) % count);
        _mentionOverlay?.markNeedsBuild();
        return KeyEventResult.handled;
      }
    }

    final enter =
        key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter;
    if (enter && !HardwareKeyboard.instance.isShiftPressed) {
      if (slash && skills.isNotEmpty) {
        _pickSlash(skills[_mentionIndex % skills.length]);
      } else if (popup && results.isNotEmpty) {
        _pickMention(results[_mentionIndex % results.length]);
      } else {
        _handleSubmit();
      }
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  // ── Build ──────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    // Una domanda dell'agente aspetta: il campo resta aperto per risponderle
    // anche mentre la run tiene spento l'invio.
    final answering =
        widget.answersQuestions &&
        ref
            .watch(pendingForChatProvider)
            .any((r) => r.kind == InteractionKind.question);
    // One-shot prefill (e.g. «Usa» on a project skill): the bar owns its
    // TextEditingController, so the handoff runs through a provider that is
    // consumed and reset here.
    // «Usa» in the Skills panel: the skill arrives as a chip, same rule as
    // the prefill below for which composer takes it.
    ref.listen<SkillEntry?>(composerSkillProvider, (_, entry) {
      if (entry == null) return;
      if (!(ModalRoute.isCurrentOf(context) ?? true)) return;
      _addSkill(entry);
      _focusNode.requestFocus();
      ref.read(composerSkillProvider.notifier).state = null;
    });
    ref.listen<VoiceCaptureState>(
      voiceCaptureProvider,
      (_, state) => _followCapture(state),
    );
    ref.listen<String?>(
      composerPrefillProvider,
      (_, text) => _takePrefill(text),
    );
    return Focus(
      // Non prende il fuoco: ascolta i tasti che salgono dal campo, e
      // lascia passare quelli che non gli servono. CallbackShortcuts li
      // consumava sempre: Esc non arrivava mai a chiudere il foglio.
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: _onKey,
      child: DropTarget(
        onDragDone: _onFilesDropped,
        onDragEntered: (_) => setState(() => _dragging = true),
        onDragExited: (_) => setState(() => _dragging = false),
        // Il composer galleggia: una capsula di vetro scuro staccata dai
        // bordi, col neon che si accende quando ci scrivi (o quando ci
        // trascini sopra un file).
        child: ListenableBuilder(
          listenable: _focusNode,
          builder: (context, child) {
            final lit = _dragging || _focusNode.hasFocus;
            // The capsule itself, not its margin, is where Brainiac stands
            // beside: her feet on its bottom edge.
            return Padding(
              padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
              child: BrainiacDockTarget(
                // A click on the capsule's empty glass (between the
                // buttons, on its rim) puts the cursor in the field.
                child: GestureDetector(
                  behavior: HitTestBehavior.translucent,
                  onTap: () {
                    if (widget.enabled || answering) {
                      _focusNode.requestFocus();
                    }
                  },
                  child: _capsule(lit: lit, child: child),
                ),
              ),
            );
          },
          child: SafeArea(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const AttachedFoldersBar(),
                if (_attachments.isNotEmpty) _buildAttachmentChips(),
                _buildRecordingBar(),
                _buildRows(answering),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// The field and its buttons: one row, or with [ChatInputBar.tools] the
  /// field on top, full width, and everything else under it.
  Widget _buildRows(bool answering) {
    final tools = widget.tools;
    Widget row(List<Widget> middle) => Row(
      // A long text grows the field upward: the buttons stay on its last
      // line, where the thumb and the eye are.
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        _slot(_buildMicButton()),
        const SizedBox(width: 8),
        _slot(_buildAttachButton()),
        const SizedBox(width: 8),
        ...middle,
        const SizedBox(width: 12),
        _buildSendButton(),
        if (widget.onStop == null && widget.onSendInBackground != null)
          _slot(_buildSendMenu()),
      ],
    );
    final field = _buildField(answering);
    if (tools == null) return row([Expanded(child: field)]);
    return LayoutBuilder(
      builder: (context, constraints) {
        if (widget.toolsInline &&
            constraints.maxWidth >= ChatInputBar.kToolsInlineMinWidth) {
          return row([
            // Bounded: the tools read their room to choose what to spell.
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 220),
              child: SizedBox(
                height: 48,
                child: Center(widthFactor: 1, child: tools),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(child: field),
          ]);
        }
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            field,
            const SizedBox(height: 8),
            row([
              Expanded(
                child: SizedBox(
                  height: 48,
                  child: Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: tools,
                  ),
                ),
              ),
            ]),
          ],
        );
      },
    );
  }

  /// A 44 px tool on the send button's 48 px line: bottom-aligned, the
  /// three buttons still share one centre on a one-line field.
  Widget _slot(Widget tool) => SizedBox(height: 48, child: Center(child: tool));

  /// The glass capsule: neon lit while the person writes or drags a file
  /// over it.
  Widget _capsule({required bool lit, Widget? child}) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 180),
      padding: const EdgeInsets.fromLTRB(10, 10, 10, 10),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(BarMetrics.radius),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Neon.deep.withValues(alpha: _dragging ? 0.95 : 0.78),
            Neon.night.withValues(alpha: 0.88),
          ],
        ),
        border: Border.all(
          color: lit
              ? Neon.magenta.withValues(alpha: 0.65)
              : Neon.lilac.withValues(alpha: 0.20),
          width: _dragging ? 2 : 1.2,
        ),
        boxShadow: [
          BoxShadow(
            color: (lit ? Neon.magenta : Neon.violet).withValues(
              alpha: lit ? 0.32 : 0.16,
            ),
            blurRadius: lit ? 28 : 20,
            spreadRadius: -6,
          ),
        ],
      ),
      child: child,
    );
  }

  /// The text field, with its anchor for the `@` popup.
  Widget _buildField(bool answering) {
    return CompositedTransformTarget(
      link: _layerLink,
      child: Container(
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.05),
          borderRadius: BorderRadius.circular(_corner),
        ),
        child: TextField(
          controller: _controller,
          focusNode: _focusNode,
          enabled: widget.enabled || answering,
          // Cresce con il testo fino a dieci righe, poi
          // scorre dentro di sé: senza tetto, incollare un
          // blocco lungo spingeva la conversazione fuori
          // dallo schermo.
          minLines: 1,
          maxLines: 10,
          keyboardType: TextInputType.multiline,
          textCapitalization: TextCapitalization.sentences,
          style: const TextStyle(color: Colors.white, fontSize: 15),
          decoration: InputDecoration(
            // A short panel has no room for an example on three lines.
            hintMaxLines: widget.toolsInline ? 1 : null,
            hintText: answering
                ? context.l10n.chatAnswerOrPick
                : widget.steersRun
                ? context.l10n.chatSteerHint
                : context.l10n.chatInputHint,
            // Lilac, not grey: grey 600 on the night glass read at 3:1,
            // under the 4.5:1 of body text.
            hintStyle: TextStyle(
              color: Neon.lilac.withValues(alpha: 0.62),
              fontSize: 14,
            ),
            border: InputBorder.none,
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 20,
              vertical: 12,
            ),
          ),
          onChanged: _onChanged,
          onSubmitted: (_) => _handleSubmit(),
        ),
      ),
    );
  }

  Widget _buildAttachmentChips() {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Wrap(
        spacing: 6,
        runSpacing: 6,
        children: _attachments.map((a) {
          // An image in a format no model reads (HEIC, TIFF, BMP, SVG) says
          // so before it leaves: it used to look like any other image.
          final unreadable =
              a.kind == AttachmentKind.image && imageMime(a.value) == null;
          final color = unreadable ? HudTheme.amber : _kindColor(a.kind);
          final chip = Container(
            padding: const EdgeInsets.only(
              left: 8,
              right: 4,
              top: 3,
              bottom: 3,
            ),
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: color.withValues(alpha: 0.4)),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  unreadable ? AppIcons.warning : _kindIcon(a.kind),
                  size: 13,
                  color: color,
                ),
                const SizedBox(width: 5),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 180),
                  child: Text(
                    unreadable
                        ? context.l10n.chatUnreadable(a.display)
                        : a.display,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.9),
                      fontSize: 12,
                    ),
                  ),
                ),
                InkWell(
                  borderRadius: BorderRadius.circular(10),
                  onTap: () => _removeAttachment(a),
                  child: const Padding(
                    padding: EdgeInsets.all(3),
                    child: Icon(Icons.close, size: 13, color: Colors.white54),
                  ),
                ),
              ],
            ),
          );
          return unreadable
              ? Tooltip(message: context.l10n.chatImageFormats, child: chip)
              : chip;
        }).toList(),
      ),
    );
  }

  /// Live capture status: what is happening, for how long, and how to get
  /// out — including the way that throws the recording away.
  Widget _buildRecordingBar() {
    final state = ref.watch(voiceCaptureProvider);
    if (state == VoiceCaptureState.idle) return const SizedBox.shrink();
    final recording = state == VoiceCaptureState.recording;
    final accent = recording
        ? const Color(0xFFFB7185)
        : const Color(0xFF8B5CF6);
    final m = _recordingElapsed.inMinutes;
    final sec = _recordingElapsed.inSeconds % 60;

    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: accent.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: accent.withValues(alpha: 0.4)),
      ),
      child: Row(
        children: [
          Icon(
            recording ? Icons.fiber_manual_record : Icons.graphic_eq_rounded,
            size: 14,
            color: accent,
          ),
          const SizedBox(width: 8),
          Text(
            recording
                ? context.l10n.chatListening
                : context.l10n.chatTranscribing,
            style: TextStyle(
              color: accent,
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
          if (recording) ...[
            const SizedBox(width: 10),
            Text(
              '$m:${sec.toString().padLeft(2, '0')}',
              style: TextStyle(
                color: accent,
                fontFamily: 'monospace',
                fontSize: 12,
              ),
            ),
          ],
          const Spacer(),
          if (recording) ...[
            TextButton(
              onPressed: _cancelVoice,
              style: TextButton.styleFrom(
                foregroundColor: Colors.white60,
                visualDensity: VisualDensity.compact,
              ),
              child: Text(
                context.l10n.chatCancelEsc,
                style: TextStyle(fontSize: 11),
              ),
            ),
            TextButton(
              onPressed: _toggleVoice,
              style: TextButton.styleFrom(
                foregroundColor: accent,
                visualDensity: VisualDensity.compact,
              ),
              child: Text(
                context.l10n.commonStop,
                style: TextStyle(fontSize: 11),
              ),
            ),
          ],
        ],
      ),
    );
  }

  /// The corners of what is inside the capsule: less round than the capsule
  /// itself, like the buttons in the Isola.
  static const double _corner = 12;

  /// Il vetro di microfono e «+»: erano due dischi grigi pieni, fuori dalla
  /// capsula neon intorno. [glow] lo accende (si registra).
  ShapeBorder _toolShape(Color? glow) => RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(_corner),
    side: BorderSide(
      color: (glow ?? Neon.lilac).withValues(alpha: glow == null ? 0.22 : 0.7),
      width: glow == null ? 1 : 1.5,
    ),
  );

  Widget _buildMicButton() {
    final (icon, color, tooltip) = switch (ref.watch(voiceCaptureProvider)) {
      VoiceCaptureState.idle => (
        Icons.mic_none_rounded,
        Colors.white70,
        context.l10n.chatSpeakTip.withKeys,
      ),
      VoiceCaptureState.recording => (
        Icons.mic_rounded,
        const Color(0xFFFB7185),
        context.l10n.chatListeningTip,
      ),
      VoiceCaptureState.transcribing => (
        Icons.graphic_eq_rounded,
        const Color(0xFF8B5CF6),
        context.l10n.chatTranscribing,
      ),
    };
    final live = ref.watch(voiceCaptureProvider) != VoiceCaptureState.idle;
    // The tip covers the whole button, like «+» beside it: it used to sit
    // on the 22 px icon only, so hovering the button's rim said nothing.
    return Tooltip(
      message: tooltip,
      child: Material(
        color: live
            ? color.withValues(alpha: 0.14)
            : Colors.white.withValues(alpha: 0.06),
        shape: _toolShape(live ? color : null),
        child: InkWell(
          onTap: widget.enabled ? _toggleVoice : null,
          // Long press = which microphone. Discoverable without stealing a
          // slot in a composer that is already busy.
          onLongPress: widget.enabled ? _openMicMenu : null,
          borderRadius: BorderRadius.circular(_corner),
          child: Container(
            width: 44,
            height: 44,
            alignment: Alignment.center,
            child: Icon(
              icon,
              color: widget.enabled ? color : Colors.grey.shade600,
              size: 22,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildAttachButton() {
    return Tooltip(
      message: context.l10n.chatAttachTip,
      child: Material(
        color: Colors.white.withValues(alpha: 0.06),
        shape: _toolShape(null),
        child: InkWell(
          onTap: widget.enabled ? _openAttachMenu : null,
          borderRadius: BorderRadius.circular(_corner),
          child: Container(
            width: 44,
            height: 44,
            alignment: Alignment.center,
            child: Icon(
              Icons.add,
              color: widget.enabled ? Colors.white70 : Colors.grey.shade600,
              size: 22,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSendButton() {
    final stop = widget.onStop;
    if (stop != null) {
      return Tooltip(
        message: context.l10n.chatStopAnswer,
        child: Material(
          color: HudTheme.danger.withValues(alpha: 0.85),
          borderRadius: BorderRadius.circular(_corner),
          child: InkWell(
            onTap: stop,
            borderRadius: BorderRadius.circular(_corner),
            child: const SizedBox(
              width: 48,
              height: 48,
              child: Icon(Icons.stop_rounded, color: Colors.white, size: 22),
            ),
          ),
        ),
      );
    }
    final active = (_hasContent && _canSendNow) || _canAnswerNow;
    return Tooltip(
      // Off, it says why instead of repeating the keys.
      message: active || _hasContent
          ? context.l10n.chatSendTip
          : context.l10n.chatSendEmptyTip,
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(_corner),
        child: InkWell(
          onTap: active ? _handleSubmit : null,
          borderRadius: BorderRadius.circular(_corner),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            width: 48,
            height: 48,
            alignment: Alignment.center,
            // Acceso: la barra di neon del mondo cosmico, viola → magenta.
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(_corner),
              gradient: active ? Neon.buttonGradient : null,
              color: active ? null : Colors.white.withValues(alpha: 0.08),
              boxShadow: [
                if (active)
                  BoxShadow(
                    color: Neon.magenta.withValues(alpha: 0.45),
                    blurRadius: 16,
                  ),
              ],
            ),
            child: Icon(
              AppIcons.send,
              color: active ? Colors.white : Colors.grey.shade600,
              size: 20,
            ),
          ),
        ),
      ),
    );
  }

  /// Where an agent's task runs, asked at the moment it is sent. It was a
  /// switch in the header with a cloud icon: nobody could say what it did,
  /// and left on it sent every following task away (the person, 2026-12-26).
  Widget _buildSendMenu() {
    final l10n = context.l10n;
    final active = _hasContent && _canSendNow && _pendingQuestion == null;
    PopupMenuItem<bool> item({
      required bool background,
      required IconData icon,
      required String title,
      required String note,
    }) => PopupMenuItem(
      key: ValueKey(background ? 'chat.send.background' : 'chat.send.here'),
      value: background,
      height: 60,
      child: Row(
        children: [
          Icon(icon, size: 20, color: Colors.white70),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(color: Colors.white, fontSize: 14),
                ),
                const SizedBox(height: 2),
                Text(
                  note,
                  style: const TextStyle(color: Colors.white60, fontSize: 12),
                ),
              ],
            ),
          ),
        ],
      ),
    );
    return PopupMenuButton<bool>(
      key: const ValueKey('chat.send.menu'),
      enabled: active,
      tooltip: l10n.chatSendHow,
      color: HudTheme.panel,
      constraints: const BoxConstraints(minWidth: 280, maxWidth: 340),
      onSelected: (background) =>
          _handleSubmit(send: background ? widget.onSendInBackground : null),
      itemBuilder: (_) => [
        item(
          background: false,
          icon: Icons.chat_bubble_outline,
          title: l10n.chatSendHere,
          note: l10n.chatSendHereSub,
        ),
        item(
          background: true,
          icon: Icons.layers_outlined,
          title: l10n.chatSendBackground,
          note: l10n.chatSendBackgroundSub,
        ),
      ],
      child: SizedBox(
        width: 28,
        height: 44,
        child: Icon(
          AppIcons.chevronDown,
          size: 18,
          color: active ? Colors.white70 : Colors.grey.shade600,
        ),
      ),
    );
  }

  IconData _kindIcon(AttachmentKind kind) {
    switch (kind) {
      case AttachmentKind.file:
        return Icons.insert_drive_file_outlined;
      case AttachmentKind.image:
        return Icons.image_outlined;
      case AttachmentKind.agent:
        return Icons.smart_toy_outlined;
      case AttachmentKind.skill:
        return Icons.auto_awesome_outlined;
      case AttachmentKind.link:
        return Icons.link;
    }
  }

  Color _kindColor(AttachmentKind kind) {
    switch (kind) {
      case AttachmentKind.file:
        return HudTheme.amber;
      case AttachmentKind.image:
        return HudTheme.ok;
      case AttachmentKind.agent:
        return HudTheme.accent;
      case AttachmentKind.skill:
        return HudTheme.amber;
      case AttachmentKind.link:
        return Colors.lightBlueAccent;
    }
  }
}

/// Small modal to paste/type a URL to attach.
class _LinkDialog extends StatefulWidget {
  const _LinkDialog();

  @override
  State<_LinkDialog> createState() => _LinkDialogState();
}

class _LinkDialogState extends State<_LinkDialog> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: HudTheme.background,
      title: Text(
        context.l10n.chatAttachLink,
        style: TextStyle(color: Colors.white),
      ),
      content: TextField(
        controller: _controller,
        autofocus: true,
        keyboardType: TextInputType.url,
        style: const TextStyle(color: Colors.white),
        decoration: const InputDecoration(
          hintText: 'https://…',
          hintStyle: TextStyle(color: Colors.white60),
        ),
        onSubmitted: (v) => Navigator.pop(context, v),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(context.l10n.commonCancel),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, _controller.text),
          child: Text(context.l10n.chatAttach),
        ),
      ],
    );
  }
}
