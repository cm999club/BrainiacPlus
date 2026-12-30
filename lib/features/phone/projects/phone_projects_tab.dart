import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_icons.dart';
import '../../../core/widgets/cosmic/cosmic_backdrop.dart';
import '../../../core/widgets/heading_semantics.dart';
import '../../../core/widgets/outcomes/outcome_words.dart';
import '../widgets/phone_avatar_circle.dart';
import '../../dashboard/widgets/hud/hud_contrast.dart';
import '../../dashboard/widgets/hud/hud_theme.dart';
import '../widgets/phone_glass_section.dart';
import '../phone_session_client.dart';
import 'phone_chat_view.dart';
import 'phone_chats_list.dart';
import 'phone_link_banner.dart';
import 'phone_new_project_screen.dart';
import 'phone_project_gallery.dart' show PhoneCreatedProject;
import 'phone_welcome_screen.dart';
import 'phone_retry_state.dart';
import 'phone_session_models.dart';
import 'phone_session_providers.dart';
import 'phone_target_selector.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// La scheda «Progetti»: i progetti del computer e le chat libere, e la
/// via più corta alla chat che il computer sta mostrando adesso.
class PhoneProjectsTab extends ConsumerStatefulWidget {
  /// Porta alla scheda Voce, dove si fa il collegamento.
  final VoidCallback onOpenVoice;

  const PhoneProjectsTab({super.key, required this.onOpenVoice});

  @override
  ConsumerState<PhoneProjectsTab> createState() => _PhoneProjectsTabState();
}

class _PhoneProjectsTabState extends ConsumerState<PhoneProjectsTab> {
  List<PhoneProject>? _projects;
  String? _error;
  var _loading = false;
  final _search = TextEditingController();
  var _query = '';

  /// Da quanti progetti in su compare la ricerca.
  static const _searchFrom = 6;

  /// Dove sta il computer adesso, da `focus.get` e dalle spinte
  /// `focus.changed`: il progetto (null = chat libere) e se lo si sa.
  String? _focusProject;
  var _focusKnown = false;
  StreamSubscription<PhoneEvent>? _events;

  @override
  void dispose() {
    _events?.cancel();
    _search.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    _events = ref.read(phoneSessionClientProvider).events.listen((e) {
      if (e.event != 'focus.changed' || !mounted) return;
      setState(() {
        _focusProject = e.data['project'] as String?;
        _focusKnown = true;
      });
    });
    Future.microtask(() async {
      if (!mounted) return;
      await ref.read(phoneLinkProvider.notifier).refresh();
      if (mounted && ref.read(phoneLinkProvider).connected) await _load();
    });
  }

  Future<void> _load() async {
    if (_loading) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final result = await ref
          .read(phoneSessionClientProvider)
          .call('projects.list');
      final list = result['projects'];
      if (!mounted) return;
      setState(() {
        _projects = [
          if (list is List)
            for (final p in list) ?PhoneProject.fromJson(p),
        ];
      });
      unawaited(_readFocus());
    } on PhoneApiException catch (e) {
      if (mounted) setState(() => _error = e.reason);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  /// Dove lavora il computer: segna la riga «sul computer adesso». Un
  /// computer che non risponde lascia l'elenco com'è.
  Future<void> _readFocus() async {
    try {
      final focus = await ref
          .read(phoneSessionClientProvider)
          .call('focus.get');
      if (!mounted) return;
      setState(() {
        _focusKnown = (focus['sessionId']?.toString() ?? '').isNotEmpty;
        _focusProject = focus['project']?.toString();
      });
    } on Object {
      // Niente segno: «Segui il PC» funziona lo stesso.
    }
  }

  /// Il nome di dove sta il computer, per la riga sotto «Segui il PC».
  String? get _focusName {
    if (!_focusKnown) return null;
    final project = _focusProject;
    if (project == null) return context.l10n.pptFreeChats;
    return _projects
            ?.where((p) => p.path == project)
            .map((p) => p.name)
            .firstOrNull ??
        project.split('/').last;
  }

  Future<void> _follow() async {
    final client = ref.read(phoneSessionClientProvider);
    try {
      final focus = await client.call('focus.get');
      if (!mounted) return;
      final project = focus['project']?.toString();
      final sessionId = focus['sessionId']?.toString() ?? '';
      if (sessionId.isEmpty) return;
      final name = project == null
          ? context.l10n.pptFreeChats
          : (_projects
                    ?.where((p) => p.path == project)
                    .map((p) => p.name)
                    .firstOrNull ??
                project.split('/').last);
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => PhoneChatView(
            project: project,
            projectName: name,
            sessionId: sessionId,
            title: context.l10n.pptPcChat,
            follow: true,
          ),
        ),
      );
    } on PhoneApiException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(e.reason)));
    }
  }

  /// «Nuovo progetto»: la prima volta passa dal benvenuto; al ritorno
  /// l'elenco si rilegge, col progetto nuovo.
  Future<void> _newProject() async {
    final welcome = ref.read(phoneWelcomeStoreProvider);
    if (!await welcome.seen()) {
      if (!mounted) return;
      final go = await Navigator.of(context).push<bool>(
        MaterialPageRoute(builder: (_) => const PhoneWelcomeScreen()),
      );
      await welcome.markSeen();
      if (go != true || !mounted) return;
    }
    if (!mounted) return;
    final created = await Navigator.of(context).push<PhoneCreatedProject>(
      MaterialPageRoute(builder: (_) => const PhoneNewProjectScreen()),
    );
    if (!mounted) return;
    await _load();
    // Finito il nuovo progetto, si entra: le sue chat sono il passo dopo, e
    // sopra quella dove si è già chiesto qualcosa.
    if (created == null || !mounted) return;
    _open(
      _projects?.where((p) => p.path == created.path).firstOrNull ??
          PhoneProject(path: created.path, name: created.name, kind: ''),
    );
    if (created.chat case final chat?) {
      unawaited(
        Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => PhoneChatView(
              project: created.path,
              projectName: created.name,
              sessionId: chat.id,
              title: chat.title,
            ),
          ),
        ),
      );
    }
  }

  void _open(PhoneProject? project) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => PhoneChatsList(
          project: project?.path,
          projectName: project?.name ?? context.l10n.pptFreeChats,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final link = ref.watch(phoneLinkProvider);
    // Tornato il collegamento, l'elenco si rilegge.
    ref.listen(phoneLinkProvider.select((s) => s.connected), (was, up) {
      if (up && was != true) _load();
    });

    if (!link.loaded) {
      return const Center(child: CircularProgressIndicator());
    }
    if (!link.paired) return _unpaired(link.reason);

    return Column(
      children: [
        const PhoneLinkBanner(),
        const PhoneTargetSelector(),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: FilledButton.tonalIcon(
            key: const ValueKey('phone.follow'),
            onPressed: link.connected ? _follow : null,
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(52),
              foregroundColor: Colors.white,
              backgroundColor: Neon.violet.withValues(alpha: 0.32),
              side: BorderSide(color: Neon.violet.withValues(alpha: 0.6)),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(11),
              ),
              // Spento si legge lo stesso: «aspetta il computer», non un
              // rettangolo vuoto.
              disabledForegroundColor: Colors.white.withValues(alpha: 0.5),
              disabledBackgroundColor: Colors.white.withValues(alpha: 0.08),
            ),
            icon: const Icon(AppIcons.chat, size: 20),
            label: Text(context.l10n.pptFollowPc),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 2, 20, 6),
          child: Text(
            !link.connected
                ? context.l10n.pptFollowWait
                : _focusName == null
                ? context.l10n.pptFollowNote
                : context.l10n.pptFollowNoteIn(_focusName!),
            style: TextStyle(fontSize: 13, color: hudMuted(context, 0.65)),
          ),
        ),
        Expanded(child: _list(link.connected)),
      ],
    );
  }

  Widget _list(bool connected) {
    final projects = _projects;
    if (projects == null) {
      if (_error != null && !_loading) {
        return PhoneRetryState(message: _error!, onRetry: _load);
      }
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: _loading || connected
              ? const CircularProgressIndicator()
              : Text(
                  context.l10n.pptWaiting,
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Colors.white70, fontSize: 14),
                ),
        ),
      );
    }
    final q = _query.trim().toLowerCase();
    final shown = [
      for (final p in projects)
        if (q.isEmpty ||
            p.name.toLowerCase().contains(q) ||
            (p.description ?? '').toLowerCase().contains(q))
          p,
    ];
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        key: const ValueKey('phone.projects.list'),
        physics: const AlwaysScrollableScrollPhysics(),
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: [
          if (!connected) const PhoneStaleNote(),
          // Le chat libere sono una riga sola: il titolo della sezione
          // ripeteva il suo nome.
          _tile(
            icon: AppIcons.chat,
            name: context.l10n.pptFreeChats,
            note: context.l10n.pptFreeNote,
            onTap: () => _open(null),
            onPc: _focusKnown && _focusProject == null,
          ),
          Row(
            children: [
              Expanded(
                child: _section(
                  projects.isEmpty
                      ? context.l10n.pmTabProjects
                      : '${context.l10n.pmTabProjects} · ${projects.length}',
                ),
              ),
              if (projects.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: FilledButton.icon(
                    key: const ValueKey('phone.projects.new'),
                    onPressed: connected ? _newProject : null,
                    // Come «Nuovo progetto» sul computer: acceso, inchiostro
                    // scuro (il bianco sull'arancio non si legge).
                    style: FilledButton.styleFrom(
                      backgroundColor: Neon.orange,
                      foregroundColor: Neon.night,
                      disabledForegroundColor: Colors.white60,
                      disabledBackgroundColor: Colors.white.withValues(
                        alpha: 0.08,
                      ),
                    ),
                    icon: const Icon(AppIcons.add, size: 18),
                    label: Text(context.l10n.pptNew),
                  ),
                ),
            ],
          ),
          if (projects.length >= _searchFrom)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: TextField(
                key: const ValueKey('phone.projects.search'),
                controller: _search,
                onChanged: (v) => setState(() => _query = v),
                style: const TextStyle(color: Colors.white),
                textInputAction: TextInputAction.search,
                decoration: neonFieldDecoration(label: context.l10n.pptSearch)
                    .copyWith(
                      prefixIcon: const Icon(
                        AppIcons.search,
                        size: 18,
                        color: Neon.lilac,
                      ),
                      suffixIcon: _query.isEmpty
                          ? null
                          : IconButton(
                              tooltip: context.l10n.pptSearchClear,
                              icon: const Icon(AppIcons.close, size: 18),
                              color: Colors.white70,
                              onPressed: () {
                                _search.clear();
                                setState(() => _query = '');
                              },
                            ),
                    ),
              ),
            ),
          for (final p in shown)
            _tile(
              icon: AppIcons.folder,
              name: p.name,
              note: p.description ?? '',
              kind:
                  p.outcome?.labelIn(context.l10n) ??
                  phoneKindLabel(p.kind, context.l10n),
              onTap: () => _open(p),
              projectPath: p.path,
              hasLogo: p.hasLogo,
              onPc: _focusKnown && _focusProject == p.path,
            ),
          if (projects.isNotEmpty && shown.isEmpty)
            Padding(
              key: const ValueKey('phone.projects.noMatch'),
              padding: const EdgeInsets.all(24),
              child: Text(
                context.l10n.pptNoMatch,
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white70),
              ),
            ),
          if (projects.isEmpty) _firstProject(connected),
        ],
      ),
    );
  }

  /// Senza progetti: il primo si crea da qui, con due righe che dicono che
  /// cosa succede (il computer prepara la cartella, poi si mandano i file).
  Widget _firstProject(bool connected) {
    final t = context.l10n;
    return Padding(
      key: const ValueKey('phone.projects.first'),
      padding: const EdgeInsets.only(top: 12),
      child: NeonGlass(
        radius: 15,
        fill: 0.08,
        glow: Neon.violet,
        border: Neon.violet.withValues(alpha: 0.5),
        padding: const EdgeInsets.fromLTRB(18, 20, 18, 18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Center(
              child: NeonIconBadge(
                icon: AppIcons.sparkles,
                color: Neon.violet,
                size: 52,
              ),
            ),
            const SizedBox(height: 14),
            Text(
              t.pptFirstTitle,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 19,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              t.pptNoProjects,
              textAlign: TextAlign.center,
              style: TextStyle(color: hudMuted(context, 0.75), fontSize: 13.5),
            ),
            const SizedBox(height: 14),
            for (final (i, step) in [
              t.pptFirstStep1,
              t.pptFirstStep2,
              t.pptFirstStep3,
            ].indexed)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      width: 22,
                      height: 22,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: Neon.accents[i].withValues(alpha: 0.85),
                      ),
                      child: Text(
                        '${i + 1}',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        step,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 14,
                          height: 1.35,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            const SizedBox(height: 8),
            NeonButton(
              key: const ValueKey('phone.projects.new'),
              label: t.pptFirstCta,
              icon: AppIcons.add,
              onPressed: connected ? _newProject : null,
            ),
          ],
        ),
      ),
    );
  }

  /// Un'intestazione di sezione, letta come titolo da TalkBack.
  Widget _section(String title) => Padding(
    padding: const EdgeInsets.fromLTRB(4, 18, 4, 0),
    child: HeadingSemantics(
      level: 2,
      child: Text(
        title,
        style: const TextStyle(
          color: Colors.white70,
          fontSize: 14,
          fontWeight: FontWeight.w600,
        ),
      ),
    ),
  );

  Widget _tile({
    required IconData icon,
    required String name,
    required String note,
    required VoidCallback onTap,
    String? projectPath,
    bool hasLogo = false,
    String? kind,
    bool onPc = false,
  }) {
    final t = context.l10n;
    // Un solo nodo per TalkBack: pulsante, nome e nota, senza la freccia.
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Semantics(
        button: true,
        label: [
          name,
          ?kind,
          if (note.isNotEmpty) note,
          if (onPc) t.pptOnPc,
        ].join('. '),
        onTap: onTap,
        child: ExcludeSemantics(
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: onTap,
              child: NeonGlass(
                radius: 12,
                fill: 0.08,
                // Dove sta il computer adesso si riconosce dal bordo.
                border: onPc ? HudTheme.ok.withValues(alpha: 0.55) : null,
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 12,
                ),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 44),
                  child: Row(
                    children: [
                      PhoneAvatarCircle(
                        name: name,
                        projectPath: projectPath,
                        hasLogo: hasLogo,
                        icon: projectPath == null ? icon : null,
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 16,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            // Cos'è, poi di cosa parla: su una riga sola, così
                            // il nome si legge per intero.
                            if (kind != null || note.isNotEmpty)
                              Text.rich(
                                TextSpan(
                                  children: [
                                    if (kind != null)
                                      TextSpan(
                                        text: kind,
                                        style: const TextStyle(
                                          color: Neon.lilac,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    if (kind != null && note.isNotEmpty)
                                      const TextSpan(text: ' · '),
                                    TextSpan(text: note),
                                  ],
                                ),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 13,
                                  height: 1.3,
                                  color: hudMuted(context, 0.65),
                                ),
                              ),
                            if (onPc)
                              Padding(
                                key: ValueKey('phone.projects.onPc.$name'),
                                padding: const EdgeInsets.only(top: 4),
                                child: Row(
                                  children: [
                                    const PhoneStatusDot(
                                      color: HudTheme.ok,
                                      size: 7,
                                    ),
                                    const SizedBox(width: 6),
                                    Flexible(
                                      child: Text(
                                        t.pptOnPc,
                                        style: const TextStyle(
                                          color: HudTheme.ok,
                                          fontSize: 12.5,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ),
                                  ],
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
      ),
    );
  }

  Widget _unpaired(String? reason) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const NeonIconBadge(
              icon: AppIcons.smartphone,
              color: Neon.violet,
              size: 56,
            ),
            const SizedBox(height: 16),
            Text(
              context.l10n.pptLinkFirst,
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.white, fontSize: 16, height: 1.4),
            ),
            if (reason != null) ...[
              const SizedBox(height: 10),
              Text(
                reason,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: Colors.white70,
                  fontSize: 13.5,
                  height: 1.4,
                ),
              ),
            ],
            const SizedBox(height: 22),
            NeonButton(
              key: const ValueKey('phone.projects.openVoice'),
              onPressed: widget.onOpenVoice,
              icon: AppIcons.mic,
              label: context.l10n.pptGoVoice,
            ),
          ],
        ),
      ),
    );
  }
}

/// Il tipo del progetto in una parola, dal `kind` del computer. Null per
/// quelli senza un tipo da dire (generico, sconosciuto, creativo): la riga
/// non ripete una parola tecnica che non dice niente.
String? phoneKindLabel(String kind, AppLocalizations t) => switch (kind) {
  'flutter' => 'Flutter',
  'dart' => 'Dart',
  'node' => 'Node.js',
  'python' => 'Python',
  'java' => 'Java',
  'cpp' => 'C/C++',
  'asm' => 'Assembly',
  'go' => 'Go',
  'rust' => 'Rust',
  'blood' => 'Blood',
  'web' => t.pptKindWeb,
  _ => null,
};
