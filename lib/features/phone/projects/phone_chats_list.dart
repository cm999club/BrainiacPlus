import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_icons.dart';
import '../../../core/widgets/cosmic/cosmic_backdrop.dart';
import '../../../core/window/page_title.dart';
import '../../dashboard/widgets/hud/hud_theme.dart';
import '../phone_session_client.dart';
import 'phone_chat_view.dart';
import 'phone_link_banner.dart';
import 'phone_retry_state.dart';
import 'phone_session_models.dart';
import 'phone_identity_screen.dart';
import 'phone_project_hub.dart';
import '../widgets/phone_glass_section.dart';
import 'phone_project_engine.dart';
import '../widgets/phone_avatar_circle.dart';
import 'phone_session_providers.dart';
import 'phone_uploads.dart';
import 'phone_uploads_screen.dart';
import '../../dashboard/widgets/hud/hud_contrast.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// Le chat di un progetto del computer (o le chat libere), la più recente
/// per prima, e «Nuova chat».
class PhoneChatsList extends ConsumerStatefulWidget {
  final PhoneScope project;
  final String projectName;

  const PhoneChatsList({
    super.key,
    required this.project,
    required this.projectName,
  });

  @override
  ConsumerState<PhoneChatsList> createState() => _PhoneChatsListState();
}

class _PhoneChatsListState extends ConsumerState<PhoneChatsList> {
  List<PhoneChat>? _chats;
  String? _error;
  // Il campo tiene il suo testo per tutta la schermata: il filtro è questo
  // controller, non uno stato che si ricostruisce con l'elenco.
  final _search = TextEditingController();
  var _query = '';
  var _creating = false;
  StreamSubscription<PhoneEvent>? _events;

  @override
  void initState() {
    super.initState();
    _events = ref.read(phoneSessionClientProvider).events.listen((e) {
      // L'anteprima e «sta rispondendo» cambiano quando una risposta o un
      // compito parte o finisce: `busy` (il PC lo manda a ogni cambio) e
      // `chat.done` lo dicono, insieme ai cambi di elenco.
      final sameProject = (e.data['project'] as String?) == widget.project;
      if ((e.event == 'chats.changed' && sameProject) ||
          (e.event == 'chat.done' && sameProject) ||
          e.event == 'busy') {
        _load();
      }
    });
    // Al primo giro il motore non è ancora letto: niente invalidate in
    // initState (Riverpod non può cercare il container lì).
    _load(engine: false);
  }

  @override
  void dispose() {
    _search.dispose();
    _events?.cancel();
    super.dispose();
  }

  Future<void> _load({bool engine = true}) async {
    // La riga del motore si rilegge con la lista: un cambio sul PC, o un link
    // che torna, non la lascia com'era.
    final project = widget.project;
    if (engine && project != null) {
      ref.invalidate(phoneProjectEngineProvider(project));
    }
    try {
      final result = await ref.read(phoneSessionClientProvider).call(
        'chats.list',
        {'project': widget.project},
      );
      final list = result['sessions'];
      if (!mounted) return;
      setState(() {
        _error = null;
        _chats = [
          if (list is List)
            for (final c in list) ?PhoneChat.fromJson(c),
        ];
      });
    } on PhoneApiException catch (e) {
      if (mounted) setState(() => _error = e.reason);
    }
  }

  Future<void> _newChat() async {
    if (_creating) return;
    setState(() => _creating = true);
    try {
      final created = await ref.read(phoneSessionClientProvider).call(
        'chat.new',
        {'project': widget.project},
      );
      if (!mounted) return;
      final id = created['sessionId']?.toString() ?? '';
      if (id.isEmpty) return;
      await _openChat(id, created['title']?.toString() ?? context.l10n.pclNew);
    } on PhoneApiException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(e.reason)));
    } finally {
      if (mounted) setState(() => _creating = false);
    }
  }

  Future<void> _openChat(String id, String title) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => PhoneChatView(
          project: widget.project,
          projectName: widget.projectName,
          sessionId: id,
          title: title,
        ),
      ),
    );
    if (mounted) unawaited(_load());
  }

  @override
  Widget build(BuildContext context) {
    // Tornato il collegamento, l'elenco si rilegge.
    ref.listen(phoneLinkProvider.select((s) => s.connected), (was, up) {
      if (up && was != true) _load();
    });
    final connected = ref.watch(phoneLinkProvider.select((s) => s.connected));
    final chats = _chats;

    return Scaffold(
      backgroundColor: Neon.night,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        foregroundColor: Colors.white,
        title: PageTitle.inAppBar(
          child: Row(
            children: [
              PhoneAvatarCircle(
                name: widget.projectName,
                projectPath: widget.project,
                hasLogo: widget.project != null,
                icon: widget.project == null ? AppIcons.chat : null,
                size: 30,
              ),
              const SizedBox(width: 10),
              Flexible(child: Text(widget.projectName)),
            ],
          ),
        ),
        actions: [
          if (widget.project != null)
            IconButton(
              key: const ValueKey('phone.chats.identity'),
              tooltip: context.l10n.idTitle,
              icon: const Icon(AppIcons.glow, size: 20),
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => PhoneIdentityScreen(
                    project: widget.project!,
                    projectName: widget.projectName,
                  ),
                ),
              ),
            ),
        ],
      ),
      // Lo stesso spazio delle schede: le chat sono lastre di vetro sopra.
      body: CosmicBackdrop(
        focus: const Alignment(-0.3, -0.9),
        child: Column(
          children: [
            const PhoneLinkBanner(),
            Expanded(
              child: chats == null
                  ? Center(
                      child: _error == null
                          ? const CircularProgressIndicator()
                          : PhoneRetryState(
                              message: _error!,
                              onRetry: () {
                                setState(() => _error = null);
                                unawaited(_load());
                              },
                            ),
                    )
                  : RefreshIndicator(
                      onRefresh: _load,
                      child: ListView(
                        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                        children: [
                          if (!connected) const PhoneStaleNote(),
                          if (widget.project != null)
                            PhoneGlassSection(
                              key: const ValueKey('phone.chats.hub'),
                              icon: AppIcons.contextWindow,
                              title: context.l10n.phbOpen,
                              color: Neon.orange,
                              onTap: () => Navigator.of(context).push(
                                MaterialPageRoute<void>(
                                  builder: (_) => PhoneProjectHubScreen(
                                    project: widget.project!,
                                    projectName: widget.projectName,
                                  ),
                                ),
                              ),
                              child: Text(
                                context.l10n.phbOpenHint,
                                style: const TextStyle(
                                  color: Colors.white70,
                                  fontSize: 13.5,
                                ),
                              ),
                            ),
                          if (widget.project != null)
                            _EngineLine(projectPath: widget.project!),
                          if (widget.project != null)
                            _SendFilesButton(
                              project: widget.project!,
                              projectName: widget.projectName,
                              connected: connected,
                            ),
                          if (chats.length > 1)
                            Padding(
                              padding: const EdgeInsets.only(top: 8),
                              child: TextField(
                                key: const ValueKey('phone.chats.search'),
                                controller: _search,
                                onChanged: (v) => setState(() => _query = v),
                                style: const TextStyle(color: Colors.white),
                                decoration:
                                    neonFieldDecoration(
                                      label: context.l10n.pclSearch,
                                    ).copyWith(
                                      prefixIcon: const Icon(
                                        AppIcons.search,
                                        size: 18,
                                        color: Neon.lilac,
                                      ),
                                    ),
                              ),
                            ),
                          for (final chat in [
                            for (final c in sortedChats(chats))
                              if (c.matches(_query)) c,
                          ])
                            _tile(chat),
                          if (chats.isEmpty)
                            Padding(
                              padding: EdgeInsets.all(24),
                              child: Text(
                                context.l10n.pclNone,
                                textAlign: TextAlign.center,
                                style: TextStyle(color: Colors.white70),
                              ),
                            ),
                          if (chats.isNotEmpty &&
                              !chats.any((c) => c.matches(_query)))
                            Padding(
                              padding: EdgeInsets.all(24),
                              child: Text(
                                context.l10n.pclNoMatch,
                                textAlign: TextAlign.center,
                                style: TextStyle(color: Colors.white70),
                              ),
                            ),
                        ],
                      ),
                    ),
            ),
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                child: FilledButton.icon(
                  key: const ValueKey('phone.chats.new'),
                  onPressed: connected && !_creating ? _newChat : null,
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(54),
                    backgroundColor: Neon.violet,
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(18),
                    ),
                    disabledForegroundColor: Colors.white.withValues(
                      alpha: 0.5,
                    ),
                    disabledBackgroundColor: Colors.white.withValues(
                      alpha: 0.08,
                    ),
                  ),
                  icon: _creating
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(AppIcons.add, size: 20),
                  label: Text(context.l10n.pclNewOnPc),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _tile(PhoneChat chat) {
    final updated = chat.updatedAt;
    // Un solo nodo per TalkBack: il titolo e quando è stata usata.
    final since = chat.running
        ? context.l10n.pclAnswering
        : updated == null
        ? null
        : context.l10n.pclUsed(
            sinceLabel(updated, DateTime.now(), context.l10n),
          );
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Semantics(
        button: true,
        // TalkBack legge anche l'anteprima: il nodo esclude i figli.
        label: [
          chat.title,
          if (chat.preview != null) chat.preview!,
          ?since,
        ].join('. '),
        onTap: () => _openChat(chat.id, chat.title),
        child: ExcludeSemantics(
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              key: ValueKey('phone.chats.tile.${chat.id}'),
              borderRadius: BorderRadius.circular(18),
              onTap: () => _openChat(chat.id, chat.title),
              child: NeonGlass(
                radius: 18,
                fill: 0.08,
                // La chat che sta rispondendo si accende.
                glow: chat.running ? Neon.violet : null,
                border: chat.running
                    ? Neon.violet.withValues(alpha: 0.6)
                    : null,
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 12,
                ),
                child: Row(
                  children: [
                    NeonIconBadge(
                      icon: AppIcons.chat,
                      color: chat.running ? Neon.orange : Neon.violet,
                      size: 32,
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            chat.title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 16,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          if (chat.preview != null)
                            Text(
                              chat.preview!,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 14,
                                color: hudMuted(context, 0.8),
                              ),
                            ),
                          if (chat.running)
                            Text(
                              context.l10n.pclAnsweringDots,
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: HudTheme.violetSoft,
                              ),
                            )
                          else if (updated != null)
                            Text(
                              context.l10n.pclUsed(
                                sinceLabel(
                                  updated,
                                  DateTime.now(),
                                  context.l10n,
                                ),
                              ),
                              style: TextStyle(
                                fontSize: 13,
                                color: hudMuted(context, 0.65),
                              ),
                            ),
                        ],
                      ),
                    ),
                    const Icon(
                      AppIcons.chevronRight,
                      size: 20,
                      color: Colors.white54,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// La riga del motore del progetto, in cima alla lista. Se non si legge, niente.
class _EngineLine extends ConsumerWidget {
  final String projectPath;
  const _EngineLine({required this.projectPath});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final engine = ref
        .watch(phoneProjectEngineProvider(projectPath))
        .valueOrNull;
    if (engine == null) return const SizedBox.shrink();
    return Padding(
      key: const ValueKey('phone.chats.engine'),
      padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
      child: Text(
        engine.lineIn(context.l10n),
        // A capo, mai tagliata: su 360 dp una riga sola perdeva la spesa,
        // il dato che serve.
        style: TextStyle(fontSize: 13.5, color: hudMuted(context, 0.8)),
      ),
    );
  }
}

/// «Invia file al progetto»: video e foto del telefono nella cartella
/// `inbox` del progetto sul computer, dove l'AI li trova.
class _SendFilesButton extends ConsumerWidget {
  final String project;
  final String projectName;
  final bool connected;

  const _SendFilesButton({
    required this.project,
    required this.projectName,
    required this.connected,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sending = ref.watch(
      phoneUploadsProvider.select((l) => l.where((i) => i.active).length),
    );
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          FilledButton.tonalIcon(
            key: const ValueKey('phone.chats.sendFiles'),
            onPressed: connected
                ? () => pickAndSendToProject(
                    context,
                    ref,
                    project: project,
                    projectName: projectName,
                  )
                : null,
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(52),
              foregroundColor: Colors.white,
              backgroundColor: Neon.orange.withValues(alpha: 0.28),
              side: BorderSide(color: Neon.orange.withValues(alpha: 0.6)),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
              ),
              disabledForegroundColor: Colors.white.withValues(alpha: 0.5),
              disabledBackgroundColor: Colors.white.withValues(alpha: 0.08),
            ),
            icon: const Icon(AppIcons.upload, size: 20),
            label: Text(context.l10n.pclSendFiles),
          ),
          if (sending > 0)
            TextButton(
              key: const ValueKey('phone.chats.uploads'),
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => const PhoneUploadsScreen(),
                ),
              ),
              child: Text(context.l10n.pclInTransit(sending)),
            ),
        ],
      ),
    );
  }
}
