import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_icons.dart';
import '../../../core/widgets/brainiac/brainiac_figure.dart';
import '../../../core/widgets/cosmic/cosmic_backdrop.dart';
import '../../../core/window/page_title.dart';
import '../../dashboard/widgets/hud/hud_theme.dart';
import '../phone_session_client.dart';
import '../phone_haptics.dart';
import 'phone_chat_bubbles.dart';
import 'phone_computer_internet.dart';
import 'phone_link_banner.dart';
import 'phone_retry_state.dart';
import 'phone_session_models.dart';
import 'phone_session_providers.dart';
import '../phone_messages.dart';
import 'phone_agent_access.dart';
import 'phone_question_card.dart';
import 'phone_skills_sheet.dart';
import '../../dashboard/widgets/hud/hud_contrast.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// Una chat del computer, letta e scritta dal telefono. Vede quello che
/// succede sul PC mentre succede (messaggi nuovi, la risposta che cresce)
/// e scrive come se fosse al computer: il PC mostra lo stesso messaggio.
class PhoneChatView extends ConsumerStatefulWidget {
  final PhoneScope project;
  final String projectName;
  final String sessionId;
  final String title;

  /// Già scritto nel campo, da mandare o cambiare.
  final String? draft;

  /// «Segui il PC»: se il computer cambia chat, la vista lo segue.
  final bool follow;

  const PhoneChatView({
    super.key,
    required this.project,
    required this.projectName,
    required this.sessionId,
    required this.title,
    this.follow = false,
    this.draft,
  });

  @override
  ConsumerState<PhoneChatView> createState() => _PhoneChatViewState();
}

class _PhoneChatViewState extends ConsumerState<PhoneChatView> {
  static const _pageSize = 50;

  // Come il PC: un titolo oltre questa lunghezza non è un titolo.
  static const _maxTitleLength = 80;

  late final _input = TextEditingController(text: widget.draft);
  final _scroll = ScrollController();
  final _focus = FocusNode();

  /// Si sta leggendo più su: c'è il pulsante per tornare in fondo.
  var _away = false;

  /// Una domanda aspetta, ma si sta leggendo più su e non si vede.
  var _askHidden = false;
  final _askKey = GlobalKey();
  late PhoneScope _project = widget.project;
  late String _projectName = widget.projectName;
  late String _sessionId = widget.sessionId;
  late String _title = widget.title;

  var _messages = <PhoneMessage>[];
  // Domande in attesa di questa chat (le approvazioni si leggono, non si danno).
  var _waiting = <PhoneInteraction>[];
  // Il computer lascia rispondere da questo telefono (canRunAgent).
  var _canAnswer = false;
  var _loaded = false;
  var _more = false;
  var _busy = false;

  /// Il compito in corso è in questa chat: la run in fondo sta crescendo.
  var _here = false;

  /// Il compito in corso è in questa chat e legge i messaggi mentre lavora.
  /// Un computer di prima non lo dice: si aspetta, come prima.
  var _reads = false;
  var _sending = false;

  /// Un «Ferma» è partito e non ha ancora risposto: niente secondo tocco.
  var _stopping = false;
  String? _loadError;
  String? _sendError;
  StreamSubscription<PhoneEvent>? _events;

  PhoneSessionClient get _client => ref.read(phoneSessionClientProvider);

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() {
      final away = _scroll.offset > 500;
      final ask = _askKey.currentContext?.size?.height ?? 0;
      final hidden = _waiting.isNotEmpty && _scroll.offset > ask - 60;
      if (away != _away || hidden != _askHidden) {
        setState(() {
          _away = away;
          _askHidden = hidden;
        });
      }
    });
    _events = _client.events.listen(_onEvent);
    unawaited(_load());
  }

  @override
  void dispose() {
    _events?.cancel();
    _input.dispose();
    _scroll.dispose();
    _focus.dispose();
    super.dispose();
  }

  bool _mine(Map<String, Object?> data) =>
      (data['project'] as String?) == _project &&
      data['sessionId'] == _sessionId;

  void _onEvent(PhoneEvent e) {
    if (!mounted) return;
    switch (e.event) {
      case 'chat.message':
        if (!_mine(e.data)) return;
        final m = PhoneMessage.fromJson(e.data['message']);
        if (m == null || _messages.any((x) => x.id == m.id)) return;
        setState(() => _messages = [..._messages, m]);
      case 'chat.delta':
        if (!_mine(e.data)) return;
        final id = e.data['messageId']?.toString();
        final text = e.data['text']?.toString();
        if (id == null || text == null) return;
        final at = _messages.indexWhere((m) => m.id == id);
        setState(() {
          _messages = at < 0
              ? [
                  ..._messages,
                  PhoneMessage(id: id, role: 'assistant', content: text),
                ]
              : [
                  for (final m in _messages)
                    if (m.id == id) m.withContent(text) else m,
                ];
        });
      case 'chat.done':
        if (_mine(e.data)) unawaited(_load(quiet: true));
      case 'interaction.changed':
        unawaited(_reloadWaiting());
      case 'busy':
        final running = phoneBusyEvent(e.data);
        setState(() {
          _busy = running;
          _reads = false;
          if (!running) _here = false;
        });
        if (running) unawaited(_reloadFocus());
      case 'focus.changed':
        if (!widget.follow) return;
        final project = e.data['project'] as String?;
        final session = e.data['sessionId']?.toString() ?? '';
        if (session.isEmpty) return;
        // Il PC ripete la chat che questa vista già mostra: niente da rifare.
        if (project == _project && session == _sessionId) return;
        _adopt(project, session);
    }
  }

  /// «Segui il PC»: la vista mostra la chat che il computer ha in primo piano,
  /// da capo.
  void _adopt(PhoneScope project, String session) {
    setState(() {
      _project = project;
      _projectName = project == null
          ? context.l10n.pptFreeChats
          : project.split('/').last;
      _sessionId = session;
      _title = context.l10n.pptPcChat;
      _messages = [];
      _more = false;
      _waiting = [];
      _canAnswer = false;
      _busy = false;
      _reads = false;
      _here = false;
      _loaded = false;
    });
    unawaited(_load());
  }

  /// La coda della chat dal computer. [quiet]: senza tornare al caricamento
  /// (a risposta finita basta allineare il testo definitivo).
  Future<void> _load({bool quiet = false}) async {
    if (!quiet && mounted) setState(() => _loadError = null);
    final project = _project;
    final session = _sessionId;
    // Una spinta «focus.changed» può cambiare chat mentre si legge: la
    // risposta di quella di prima non entra nella nuova.
    bool stale() => project != _project || session != _sessionId;
    try {
      final result = await _client.call('chat.read', {
        'project': project,
        'sessionId': session,
        'limit': _pageSize,
      });
      final focus = await _focusBusy();
      final waiting = await _waitingHere();
      if (!mounted || stale()) return;
      setState(() {
        if (waiting != null) _take(waiting);
        _messages = _parse(result['messages']);
        _more = result['more'] == true;
        _loaded = true;
        _loadError = null;
        if (focus != null) {
          _busy = focus.$1;
          _reads = focus.$2;
          _here = focus.$3;
        }
      });
    } on PhoneApiException catch (e) {
      if (mounted && !quiet && !stale()) {
        setState(() {
          _loaded = true;
          _loadError = e.reason;
        });
      }
    }
  }

  /// Le richieste in attesa di questa chat e se questo telefono può
  /// rispondere. Null se la lettura non è riuscita: l'elenco di prima resta.
  /// Un computer che non conosce il metodo non ha domande: lista vuota.
  Future<({List<PhoneInteraction> items, bool canAnswer})?>
  _waitingHere() async {
    try {
      final result = await _client.call('interactions.list');
      final raw = result['interactions'];
      final items =
          <PhoneInteraction>[
                if (raw is List)
                  for (final r in raw) ?PhoneInteraction.fromJson(r),
              ]
              .where((i) => i.project == _project && i.sessionId == _sessionId)
              .toList();
      return (items: items, canAnswer: result['canAnswer'] == true);
    } on PhoneApiException catch (e) {
      if (e.code == 'unknownMethod') {
        return (items: const <PhoneInteraction>[], canAnswer: false);
      }
      return null;
    }
  }

  /// Ferma la risposta in corso sul PC, se è questa chat. Dice cosa è
  /// successo: niente da fermare, o l'errore del PC.
  Future<void> _stop() async {
    setState(() => _stopping = true);
    try {
      final result = await _client.call('chat.stop', {
        'project': _project,
        'sessionId': _sessionId,
      });
      if (!mounted) return;
      final what = phoneStoppedWhat(result);
      final text = what == null
          ? context.l10n.pcvNotAnswering
          : what == 'task'
          ? context.l10n.pcvTaskStopped
          : context.l10n.pcvReplyStopped;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
    } on PhoneApiException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(phoneActionFailureText(e, context.l10n))),
      );
    } finally {
      if (mounted) setState(() => _stopping = false);
    }
  }

  /// Solo le card: quando il PC ne apre o ne chiude una.
  Future<void> _reloadWaiting() async {
    final waiting = await _waitingHere();
    if (!mounted || waiting == null) return;
    setState(() => _take(waiting));
  }

  /// Le domande in attesa. Una nuova si porta sullo schermo dal suo inizio,
  /// se la persona è in fondo alla chat: chi legge più su resta dov'è, e lo
  /// avvisa il pulsante.
  void _take(({List<PhoneInteraction> items, bool canAnswer}) waiting) {
    final fresh = waiting.items.any((i) => _waiting.every((w) => w.id != i.id));
    _waiting = waiting.items;
    _canAnswer = waiting.canAnswer;
    if (_waiting.isEmpty) _askHidden = false;
    if (!fresh) return;
    if (_scroll.hasClients && _scroll.offset > 80) {
      _askHidden = true;
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) => _showAsk());
    }
  }

  /// Porta le domande sullo schermo dal loro inizio; se ci stanno intere,
  /// in fondo.
  void _showAsk() {
    if (!mounted) return;
    final card = _askKey.currentContext;
    if (card != null) {
      // La lista è rovesciata: 1 allinea le due cime.
      unawaited(Scrollable.ensureVisible(card, alignment: 1));
    } else if (_scroll.hasClients) {
      _scroll.jumpTo(0);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final card = _askKey.currentContext;
        if (mounted && card != null) {
          unawaited(Scrollable.ensureVisible(card, alignment: 1));
        }
      });
    }
  }

  Future<void> _reloadFocus() async {
    final focus = await _focusBusy();
    if (!mounted || focus == null) return;
    // Se lavora lo dice l'evento, che può essere più nuovo di questa risposta.
    setState(() {
      _reads = _busy && focus.$1 && focus.$2;
      _here = _busy && focus.$1 && focus.$3;
    });
  }

  /// Se il computer lavora, se lo fa qui leggendo i messaggi che arrivano, e
  /// se la chat che mostra è questa.
  Future<(bool, bool, bool)?> _focusBusy() async {
    try {
      final focus = await _client.call('focus.get');
      final here =
          focus['project'] == _project && focus['sessionId'] == _sessionId;
      final busy = focus['busy'] == true;
      return (busy, here && focus['readsWhileWorking'] == true, here && busy);
    } on PhoneApiException {
      return null;
    }
  }

  List<PhoneMessage> _parse(Object? raw) => [
    if (raw is List)
      for (final m in raw) ?PhoneMessage.fromJson(m),
  ];

  Future<void> _loadOlder() async {
    if (_messages.isEmpty) return;
    final project = _project;
    final session = _sessionId;
    try {
      final result = await _client.call('chat.read', {
        'project': project,
        'sessionId': session,
        'limit': _pageSize,
        'before': _messages.first.id,
      });
      // Una pagina di una chat che il PC ha già lasciato non entra in questa.
      if (!mounted || project != _project || session != _sessionId) return;
      setState(() {
        _messages = [..._parse(result['messages']), ..._messages];
        _more = result['more'] == true;
      });
    } on PhoneApiException catch (e) {
      if (mounted) setState(() => _sendError = e.reason);
    }
  }

  /// L'ultima cosa chiesta dalla persona in questa chat.
  String? get _lastAsked =>
      _messages.where((m) => m.isUser).lastOrNull?.content.trim();

  /// [again]: la richiesta di prima, senza toccare quello che c'è nel campo.
  Future<void> _send([String? again]) async {
    final text = again ?? _input.text.trim();
    if (text.isEmpty || _sending) return;
    unawaited(phoneTapFeedback());
    setState(() {
      _sending = true;
      _sendError = null;
    });
    try {
      await _client.call('chat.send', {
        'project': _project,
        'sessionId': _sessionId,
        'text': text,
        'follow': widget.follow,
      });
      if (again == null) _input.clear();
    } on PhoneApiException catch (e) {
      // Il testo resta: un invio rifiutato non si perde.
      if (e.code == 'notActive') await _followPc();
      if (mounted) setState(() => _sendError = e.reason);
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  /// Dopo un invio rifiutato perché il PC ha cambiato chat: la vista va dove
  /// è il PC adesso. Il testo resta nel campo, da reinviare lì.
  Future<void> _followPc() async {
    if (!widget.follow) return;
    try {
      final focus = await _client.call('focus.get');
      final session = focus['sessionId']?.toString() ?? '';
      if (!mounted || session.isEmpty) return;
      final project = focus['project']?.toString();
      if (project == _project && session == _sessionId) return;
      _adopt(project, session);
    } on PhoneApiException {
      // Niente da leggere: resta il motivo del rifiuto.
    }
  }

  /// «Usa» una skill del progetto: il corpo entra nel campo (in coda, se c'è
  /// già testo), non parte. Invia sempre la persona.
  Future<void> _useSkill() async {
    final project = _project;
    if (project == null) return;
    final body = await showModalBottomSheet<PhoneSkillBody>(
      context: context,
      isScrollControlled: true,
      backgroundColor: HudTheme.panel,
      builder: (_) => PhoneSkillsSheet(project: project),
    );
    if (body == null || !mounted) return;
    final current = _input.text.trim();
    final next = current.isEmpty ? body.content : '$current\n\n${body.content}';
    _input.value = TextEditingValue(
      text: next,
      selection: TextSelection.collapsed(offset: next.length),
    );
    if (body.truncated) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.l10n.pcvSkillLong(body.name))),
      );
    }
  }

  /// Il titolo vero della chat [sessionId] di [project], o null se non si legge.
  Future<String?> _titleOf(PhoneScope project, String sessionId) async {
    try {
      final result = await _client.call('chats.list', {'project': project});
      final raw = result['sessions'];
      if (raw is! List) return null;
      for (final s in raw) {
        if (s is Map && s['id'] == sessionId) return s['title']?.toString();
      }
      return null;
    } on PhoneApiException {
      return null;
    }
  }

  /// Rinomina la chat: solo il titolo, il PC resta dov'è. Il bersaglio si
  /// fissa **prima** del dialogo; il titolo di partenza è quello vero (in
  /// «Segui il PC» il segnaposto non si propone). Se il PC cambia chat mentre
  /// il dialogo è aperto, la rinomina non parte: non va sulla chat sbagliata.
  Future<void> _rename() async {
    final project = _project;
    final sessionId = _sessionId;
    var current = _title;
    if (widget.follow) {
      current = await _titleOf(project, sessionId) ?? '';
      if (!mounted) return;
    }
    final title = await showDialog<String>(
      context: context,
      builder: (_) =>
          _RenameDialog(initial: current, maxLength: _maxTitleLength),
    );
    if (title == null || title.isEmpty || title == current || !mounted) return;
    if (_project != project || _sessionId != sessionId) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(context.l10n.pcvRenameCancelled)));
      return;
    }
    try {
      final result = await _client.call('chat.rename', {
        'project': project,
        'sessionId': sessionId,
        'title': title,
      });
      if (!mounted || _project != project || _sessionId != sessionId) return;
      setState(() => _title = phoneChatTitle(result) ?? title);
    } on PhoneApiException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(phoneActionFailureText(e, context.l10n))),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final connected = ref.watch(phoneLinkProvider.select((s) => s.connected));
    // Tornato il collegamento, ciò che si è perso si rilegge.
    ref.listen(phoneLinkProvider.select((s) => s.connected), (was, up) {
      if (up && was != true) unawaited(_load(quiet: true));
    });
    // Aggiungere a un compito è farlo lavorare: chiede lo stesso permesso
    // di rispondere alle sue domande.
    final adds = _busy && _reads && _canAnswer;
    final canWrite = connected && (!_busy || adds) && !_sending;

    return Scaffold(
      backgroundColor: Neon.night,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        foregroundColor: Colors.white,
        titleSpacing: 0,
        title: PageTitle.inAppBar(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                _title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w600,
                ),
              ),
              Text(
                _projectName,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12.5,
                  color: hudMuted(context, 0.65),
                ),
              ),
            ],
          ),
        ),
        actions: [
          const PhoneComputerInternetGlobe(),
          if (connected)
            IconButton(
              key: const ValueKey('phone.chat.rename'),
              tooltip: context.l10n.pcvRename,
              onPressed: _rename,
              icon: const Icon(AppIcons.edit, size: 20),
            ),
          if (widget.follow)
            const Padding(
              padding: EdgeInsets.only(right: 14),
              child: Icon(AppIcons.chat, size: 20, color: Neon.lilac),
            ),
        ],
      ),
      body: CosmicBackdrop(
        focus: const Alignment(-0.6, -0.9),
        child: Column(
          children: [
            const PhoneLinkBanner(),
            Expanded(child: _body(canWrite)),
            _composer(canWrite, connected),
          ],
        ),
      ),
    );
  }

  /// Una frase per cominciare entra nel campo: la manda la persona.
  void _start(String text) {
    _input.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
    _focus.requestFocus();
  }

  /// Le domande in attesa, in fondo alla conversazione: la risposta sta dove
  /// si legge il resto.
  Widget _asks() => Column(
    key: _askKey,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      for (final i in _waiting)
        PhoneQuestionCard(
          key: ValueKey('card.${i.id}'),
          interaction: i,
          canAnswer: _canAnswer,
          onAnswered: () {
            // Accettata: esce subito, poi si rilegge il resto.
            setState(() {
              _waiting = [
                for (final w in _waiting)
                  if (w.id != i.id) w,
              ];
              _askHidden = false;
            });
            unawaited(_load(quiet: true));
          },
          onStale: () => unawaited(_load(quiet: true)),
        ),
    ],
  );

  Widget _body(bool canWrite) {
    if (!_loaded) return const Center(child: CircularProgressIndicator());
    if (_loadError != null && _messages.isEmpty) {
      return PhoneRetryState(
        message: _loadError!,
        onRetry: () {
          setState(() => _loaded = false);
          unawaited(_load());
        },
      );
    }
    if (_messages.isEmpty && _waiting.isEmpty) {
      return _EmptyChat(
        inProject: _project != null,
        onPick: canWrite ? _start : null,
      );
    }
    // Rovesciata: il più recente sta in basso senza controller da inseguire.
    final entries = phoneChatEntries(_messages, running: _here);
    final last = entries.length - 1;
    final asks = _waiting.isEmpty ? 0 : 1;
    final list = ListView.builder(
      controller: _scroll,
      reverse: true,
      // Scorrere i messaggi chiude la tastiera, come in ogni chat.
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
      itemCount: asks + entries.length + (_more ? 1 : 0),
      itemBuilder: (context, index) {
        final i = index - asks;
        if (i < 0) return _asks();
        if (i == entries.length) {
          return TextButton(
            onPressed: _loadOlder,
            style: TextButton.styleFrom(
              minimumSize: const Size.fromHeight(48),
              foregroundColor: Neon.lilac,
            ),
            child: Text(context.l10n.pcvShowOlder),
          );
        }
        final at = last - i;
        final entry = entries[at];
        final day = phoneDayLabel(
          context,
          _messages[entry.start].at,
          at == 0 ? null : _messages[entry.start - 1].at,
        );
        return Column(
          key: ValueKey('phone.chat.entry.${entry.id}'),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (day != null) PhoneDayDivider(day),
            PhoneChatEntryView(entry: entry),
          ],
        );
      },
    );
    return Stack(
      children: [
        Positioned.fill(child: list),
        if (_askHidden)
          Positioned(
            left: 14,
            right: 14,
            bottom: 8,
            child: Center(
              child: FilledButton.icon(
                key: const ValueKey('phone.chat.toAsk'),
                onPressed: _showAsk,
                style: FilledButton.styleFrom(
                  backgroundColor: Neon.violet,
                  foregroundColor: Colors.white,
                  minimumSize: const Size(48, 48),
                  shape: const RoundedRectangleBorder(
                    borderRadius: BorderRadius.all(Radius.circular(12)),
                  ),
                ),
                icon: const Icon(AppIcons.arrowDown, size: 18),
                label: Text(context.l10n.pcvAskWaiting),
              ),
            ),
          )
        else if (_away)
          Positioned(
            right: 14,
            bottom: 8,
            child: FloatingActionButton.small(
              key: const ValueKey('phone.chat.latest'),
              heroTag: null,
              tooltip: context.l10n.pcvToLatest,
              backgroundColor: Neon.deep,
              foregroundColor: Colors.white,
              onPressed: () => _scroll.animateTo(
                0,
                duration: const Duration(milliseconds: 260),
                curve: Curves.easeOut,
              ),
              child: const Icon(AppIcons.arrowDown, size: 20),
            ),
          ),
      ],
    );
  }

  static OutlineInputBorder _edge(double alpha) => OutlineInputBorder(
    borderRadius: BorderRadius.circular(17),
    borderSide: BorderSide(color: Neon.violet.withValues(alpha: alpha)),
  );

  Widget _composer(bool canWrite, bool connected) {
    final hint = !connected
        ? context.l10n.pcvUnreachable
        : _busy && canWrite
        ? context.l10n.chatSteerHint
        : _busy
        ? context.l10n.pcvCoreWorking
        : context.l10n.pcvWriteCore;
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 6, 12, 10),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_busy && connected)
              Padding(
                padding: const EdgeInsets.only(left: 6, bottom: 6),
                child: Row(
                  children: [
                    const SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: HudTheme.violetSoft,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        canWrite
                            ? context.l10n.pcvCoreWorking
                            : context.l10n.pcvWaitCore,
                        style: TextStyle(
                          fontSize: 13,
                          color: hudMuted(context, 0.75),
                        ),
                      ),
                    ),
                    TextButton(
                      key: const ValueKey('phone.chat.stop'),
                      onPressed: _stopping ? null : _stop,
                      child: _stopping
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : Semantics(
                              label: context.l10n.pcvStopReply,
                              excludeSemantics: true,
                              child: Text(context.l10n.commonStop),
                            ),
                    ),
                  ],
                ),
              ),
            if (connected && _loaded)
              PhoneAgentAccess(
                dismissible: true,
                onResend: canWrite && (_lastAsked ?? '').isNotEmpty
                    ? () => unawaited(_send(_lastAsked))
                    : null,
              ),
            if (_sendError != null)
              Padding(
                padding: const EdgeInsets.only(left: 6, bottom: 6),
                child: Text(
                  _sendError!,
                  style: const TextStyle(
                    fontSize: 13,
                    height: 1.35,
                    color: HudTheme.amber,
                  ),
                ),
              ),
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                if (canWrite && _project != null)
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: SizedBox(
                      width: 52,
                      height: 52,
                      child: IconButton.filledTonal(
                        key: const ValueKey('phone.chat.skills'),
                        onPressed: _useSkill,
                        style: IconButton.styleFrom(
                          foregroundColor: Neon.lilac,
                          backgroundColor: Neon.violet.withValues(alpha: 0.18),
                        ),
                        tooltip: context.l10n.pcvUseSkill,
                        icon: const Icon(AppIcons.bookOpen, size: 20),
                      ),
                    ),
                  ),
                Expanded(
                  child: TextField(
                    key: const ValueKey('phone.chat.input'),
                    controller: _input,
                    focusNode: _focus,
                    enabled: canWrite,
                    minLines: 1,
                    maxLines: 5,
                    textCapitalization: TextCapitalization.sentences,
                    style: const TextStyle(fontSize: 16, color: Colors.white),
                    decoration: InputDecoration(
                      hintText: hint,
                      filled: true,
                      fillColor: Neon.deep.withValues(alpha: 0.85),
                      hintStyle: TextStyle(color: hudMuted(context, 0.7)),
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 14,
                      ),
                      border: _edge(0.2),
                      enabledBorder: _edge(0.35),
                      disabledBorder: _edge(0.15),
                      focusedBorder: _edge(0.9),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                // «Invia» si accende solo quando c'è qualcosa da mandare.
                ValueListenableBuilder<TextEditingValue>(
                  valueListenable: _input,
                  builder: (context, typed, _) => SizedBox(
                    width: 52,
                    height: 52,
                    child: IconButton.filled(
                      key: const ValueKey('phone.chat.send'),
                      onPressed: canWrite && typed.text.trim().isNotEmpty
                          ? _send
                          : null,
                      style: IconButton.styleFrom(
                        backgroundColor: Neon.violet,
                        foregroundColor: Colors.white,
                        disabledBackgroundColor: Colors.white.withValues(
                          alpha: 0.08,
                        ),
                        disabledForegroundColor: Colors.white.withValues(
                          alpha: 0.4,
                        ),
                      ),
                      tooltip: context.l10n.commonSend,
                      icon: _sending
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : const Icon(AppIcons.send, size: 20),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Una chat ancora vuota: «lei», e tre cose da cui cominciare. Un tocco
/// scrive la frase nel campo; la manda la persona.
class _EmptyChat extends StatelessWidget {
  final bool inProject;
  final ValueChanged<String>? onPick;

  const _EmptyChat({required this.inProject, required this.onPick});

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final starters = inProject
        ? [t.pcvStarterStatus, t.pcvStarterNext, t.pcvStarterFiles]
        : [t.pcvStarterDay, t.pcvStarterWrite, t.pcvStarterExplain];
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(24, 12, 24, 12),
        child: Column(
          children: [
            const ExcludeSemantics(
              child: BrainiacFigure(pose: BrainiacPose.saluto, height: 190),
            ),
            const SizedBox(height: 10),
            Text(
              t.pcvEmptyTitle,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 22,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              t.pcvEmpty,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 15,
                height: 1.45,
                color: hudMuted(context, 0.8),
              ),
            ),
            const SizedBox(height: 16),
            if (onPick != null)
              for (final (i, s) in starters.indexed)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: OutlinedButton(
                    key: ValueKey('phone.chat.starter.$i'),
                    onPressed: () => onPick!(s),
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size.fromHeight(48),
                      foregroundColor: Colors.white,
                      backgroundColor: Colors.white.withValues(alpha: 0.06),
                      side: BorderSide(
                        color: Neon.lilac.withValues(alpha: 0.35),
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(11),
                      ),
                    ),
                    child: Text(s, textAlign: TextAlign.center),
                  ),
                ),
          ],
        ),
      ),
    );
  }
}

/// Il campo del titolo vive quanto la sua finestra: il controller si libera
/// qui, non appena il dialogo chiude, senza usarlo mentre sparisce.
class _RenameDialog extends StatefulWidget {
  final String initial;
  final int maxLength;

  const _RenameDialog({required this.initial, required this.maxLength});

  @override
  State<_RenameDialog> createState() => _RenameDialogState();
}

class _RenameDialogState extends State<_RenameDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initial,
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(context.l10n.pcvRename),
      content: TextField(
        key: const ValueKey('phone.chat.rename.field'),
        controller: _controller,
        autofocus: true,
        maxLength: widget.maxLength,
        decoration: InputDecoration(labelText: context.l10n.pcvTitleField),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(context.l10n.commonCancel),
        ),
        FilledButton(
          key: const ValueKey('phone.chat.rename.save'),
          onPressed: () => Navigator.of(context).pop(_controller.text.trim()),
          child: Text(context.l10n.commonSave),
        ),
      ],
    );
  }
}
