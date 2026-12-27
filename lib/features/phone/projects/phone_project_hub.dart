import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_icons.dart';
import '../../../core/widgets/cosmic/cosmic_backdrop.dart';
import '../../../core/window/page_title.dart';
import '../../dashboard/widgets/hud/hud_contrast.dart';
import '../phone_messages.dart';
import '../phone_session_client.dart';
import '../widgets/phone_glass_section.dart';
import 'phone_chat_view.dart';
import 'phone_link_banner.dart';
import 'phone_project_threads.dart';
import 'phone_retry_state.dart';
import 'phone_agent_access.dart';
import 'phone_session_models.dart';
import 'phone_session_providers.dart';
import 'phone_uploads.dart' show phoneBytesLabel;
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// Un'app creativa collegata al progetto (`.brainiac/craft.json`).
class PhoneHubApp {
  final String id;
  final String name;
  final String label;

  const PhoneHubApp({required this.id, required this.name, this.label = ''});

  static PhoneHubApp? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id']?.toString() ?? '';
    final name = raw['name']?.toString() ?? '';
    if (id.isEmpty || name.isEmpty) return null;
    return PhoneHubApp(
      id: id,
      name: name,
      label: raw['label']?.toString() ?? '',
    );
  }
}

/// Una voce dei file: una cartella o un file, col percorso dal progetto.
class PhoneHubEntry {
  /// Il percorso relativo al progetto, `/` fra i pezzi.
  final String path;
  final String name;
  final bool isDir;

  /// `image`, `text` o `other`.
  final String type;
  final int? size;
  final DateTime? modifiedAt;

  const PhoneHubEntry({
    required this.path,
    required this.name,
    this.isDir = false,
    this.type = 'other',
    this.size,
    this.modifiedAt,
  });

  static PhoneHubEntry? fromJson(Object? raw, {String dir = ''}) {
    if (raw is! Map) return null;
    final name = raw['name']?.toString() ?? '';
    if (name.isEmpty) return null;
    final path = raw['path']?.toString() ?? (dir.isEmpty ? name : '$dir/$name');
    return PhoneHubEntry(
      path: path,
      name: name,
      isDir: raw['kind'] == 'dir',
      type: raw['type']?.toString() ?? 'other',
      size: (raw['size'] as num?)?.toInt(),
      modifiedAt: DateTime.tryParse(raw['modifiedAt']?.toString() ?? ''),
    );
  }
}

/// Il riepilogo del progetto (`project.overview`).
class PhoneHubOverview {
  final String name;
  final String? description;
  final List<PhoneHubApp> apps;
  final List<({String name, int files})> folders;
  final List<PhoneHubEntry> recent;
  final int skills;
  final int? gitChanges;
  final int? gitAhead;
  final bool hasGit;
  final bool canRunAgent;

  const PhoneHubOverview({
    required this.name,
    this.description,
    this.apps = const [],
    this.folders = const [],
    this.recent = const [],
    this.skills = 0,
    this.gitChanges,
    this.gitAhead,
    this.hasGit = false,
    this.canRunAgent = false,
  });

  static PhoneHubOverview fromJson(Map<String, Object?> raw) {
    final git = raw['git'];
    final apps = raw['craftApps'];
    final folders = raw['folders'];
    final recent = raw['recent'];
    return PhoneHubOverview(
      name: raw['name']?.toString() ?? '',
      description: (raw['description'] as String?)?.trim().isEmpty ?? true
          ? null
          : (raw['description'] as String).trim(),
      apps: [
        if (apps is List)
          for (final a in apps) ?PhoneHubApp.fromJson(a),
      ],
      folders: [
        if (folders is List)
          for (final f in folders)
            if (f is Map && f['name'] is String)
              (
                name: f['name'] as String,
                files: (f['files'] as num?)?.toInt() ?? 0,
              ),
      ],
      recent: [
        if (recent is List)
          for (final r in recent) ?PhoneHubEntry.fromJson(r),
      ],
      skills: (raw['skills'] as num?)?.toInt() ?? 0,
      hasGit: git is Map,
      gitChanges: git is Map ? (git['changes'] as num?)?.toInt() : null,
      gitAhead: git is Map ? (git['ahead'] as num?)?.toInt() : null,
      canRunAgent: raw['canRunAgent'] == true,
    );
  }
}

/// Il messaggio che «Affida un compito» scrive nella chat nuova: con un'app
/// scelta la nomina, così l'agente usa i suoi strumenti.
String phoneHubTaskMessage(AppLocalizations t, PhoneHubApp? app, String task) {
  final clean = task.trim();
  return app == null ? clean : t.phbTaskMessageApp(app.name, clean);
}

/// L'icona di una voce, dal tipo e dal nome.
IconData phoneHubIcon(PhoneHubEntry e) {
  if (e.isDir) return AppIcons.folder;
  final dot = e.name.lastIndexOf('.');
  final ext = dot < 0 ? '' : e.name.substring(dot + 1).toLowerCase();
  return switch (ext) {
    'mp4' || 'mov' || 'mkv' || 'webm' || 'avi' => AppIcons.fileVideo,
    'mp3' || 'wav' || 'm4a' || 'ogg' || 'flac' => AppIcons.fileAudio,
    'zip' || 'rar' || '7z' || 'tar' || 'gz' => AppIcons.fileArchive,
    'pdf' => AppIcons.filePdf,
    _ => switch (e.type) {
      'image' => AppIcons.fileImage,
      'text' => AppIcons.fileText,
      _ => AppIcons.file,
    },
  };
}

/// L'Hub del progetto: com'è adesso, le sue cartelle e i file recenti, le
/// app creative collegate, e «Affida un compito». Tutto in sola lettura,
/// salvo il compito, che passa da una chat nuova come ogni messaggio.
class PhoneProjectHubScreen extends ConsumerStatefulWidget {
  final String project;
  final String projectName;

  const PhoneProjectHubScreen({
    super.key,
    required this.project,
    required this.projectName,
  });

  @override
  ConsumerState<PhoneProjectHubScreen> createState() =>
      _PhoneProjectHubScreenState();
}

class _PhoneProjectHubScreenState extends ConsumerState<PhoneProjectHubScreen> {
  PhoneHubOverview? _overview;
  String? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final r = await ref.read(phoneSessionClientProvider).call(
        'project.overview',
        {'project': widget.project},
      );
      if (!mounted) return;
      setState(() {
        _overview = PhoneHubOverview.fromJson(r);
        _error = null;
      });
    } on PhoneApiException catch (e) {
      if (mounted) setState(() => _error = phoneFailureText(e, context.l10n));
    }
  }

  void _openFiles(String dir, String title) => Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => PhoneProjectFilesScreen(
        project: widget.project,
        dir: dir,
        title: title,
      ),
    ),
  );

  void _openFile(PhoneHubEntry e) => Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => PhoneFilePreviewScreen(project: widget.project, entry: e),
    ),
  );

  Future<void> _assign(PhoneHubOverview o) async {
    final sent = await showModalBottomSheet<({String sessionId, String title})>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Neon.deep,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (_) => PhoneHubTaskSheet(project: widget.project, overview: o),
    );
    if (sent == null || !mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => PhoneChatView(
          project: widget.project,
          projectName: widget.projectName,
          sessionId: sent.sessionId,
          title: sent.title,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(phoneLinkProvider.select((s) => s.connected), (was, up) {
      if (up && was != true) unawaited(_load());
    });
    final o = _overview;
    return Scaffold(
      backgroundColor: Neon.night,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        foregroundColor: Colors.white,
        title: PageTitle.inAppBar(child: Text(widget.projectName)),
      ),
      body: CosmicBackdrop(
        focus: const Alignment(0.5, -0.9),
        child: Column(
          children: [
            const PhoneLinkBanner(),
            Expanded(
              child: o == null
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
                      child: _content(context, o),
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _content(BuildContext context, PhoneHubOverview o) {
    final t = context.l10n;
    final now = DateTime.now();
    return ListView(
      key: const ValueKey('phone.hub.list'),
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
      children: [
        NeonEyebrow(t.phbEyebrow),
        const SizedBox(height: 4),
        Text(
          o.name.isEmpty ? widget.projectName : o.name,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 26,
            fontWeight: FontWeight.w700,
          ),
        ),
        if (o.description != null) ...[
          const SizedBox(height: 4),
          Text(
            o.description!,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 14.5, color: hudMuted(context, 0.8)),
          ),
        ],
        const SizedBox(height: 16),
        // Il compito per primo: è la cosa che si fa, il resto si guarda.
        PhoneGlassSection(
          key: const ValueKey('phone.hub.task'),
          icon: AppIcons.propose,
          title: t.phbTask,
          color: Neon.orange,
          glow: true,
          onTap: () => _assign(o),
          child: Text(
            o.canRunAgent ? t.phbTaskHint : t.phbTaskTalkOnly,
            style: TextStyle(
              fontSize: 13.5,
              height: 1.35,
              color: hudMuted(context, 0.8),
            ),
          ),
        ),
        // I lavori del coordinatore: subito dopo il compito, perché un
        // thread che aspetta è la cosa da guardare.
        PhoneHubThreadsSection(project: widget.project),
        PhoneGlassSection(
          key: const ValueKey('phone.hub.apps'),
          icon: AppIcons.palette,
          title: t.phbApps,
          color: Neon.magenta,
          trailing: o.apps.isEmpty ? null : _count(o.apps.length),
          child: o.apps.isEmpty
              ? Text(
                  t.phbNoApps,
                  style: TextStyle(
                    fontSize: 13.5,
                    height: 1.35,
                    color: hudMuted(context, 0.75),
                  ),
                )
              : Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [for (final a in o.apps) _AppChip(app: a)],
                ),
        ),
        if (o.folders.isNotEmpty)
          PhoneGlassSection(
            key: const ValueKey('phone.hub.folders'),
            icon: AppIcons.folderOpen,
            title: t.phbFolders,
            color: Neon.blue,
            child: Column(
              children: [
                for (final f in o.folders)
                  _row(
                    key: ValueKey('phone.hub.folder.${f.name}'),
                    icon: AppIcons.folder,
                    title: f.name,
                    subtitle:
                        '${_folderLabel(t, f.name)} · ${t.phbFolderFiles(f.files)}',
                    onTap: () => _openFiles(f.name, f.name),
                  ),
              ],
            ),
          ),
        PhoneGlassSection(
          key: const ValueKey('phone.hub.recent'),
          icon: AppIcons.clock,
          title: t.phbRecent,
          color: Neon.violet,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (o.recent.isEmpty)
                Text(
                  t.phbNoFiles,
                  style: TextStyle(color: hudMuted(context, 0.75)),
                ),
              for (final e in o.recent)
                _row(
                  key: ValueKey('phone.hub.recent.${e.path}'),
                  icon: phoneHubIcon(e),
                  title: e.name,
                  subtitle: [
                    if (e.path.contains('/'))
                      e.path.substring(0, e.path.lastIndexOf('/')),
                    if (e.size != null) phoneBytesLabel(e.size!),
                    if (e.modifiedAt != null) sinceLabel(e.modifiedAt!, now, t),
                  ].join(' · '),
                  onTap: () => _openFile(e),
                ),
              const SizedBox(height: 6),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  key: const ValueKey('phone.hub.allFiles'),
                  onPressed: () => _openFiles('', o.name),
                  style: TextButton.styleFrom(foregroundColor: Neon.lilac),
                  icon: const Icon(AppIcons.folderOpen, size: 18),
                  label: Text(t.phbAllFiles),
                ),
              ),
            ],
          ),
        ),
        PhoneGlassSection(
          key: const ValueKey('phone.hub.state'),
          icon: AppIcons.gitBranch,
          title: t.phbState,
          color: Neon.periwinkle,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (!o.hasGit)
                _fact(
                  context,
                  PhoneStatusDot(color: Colors.white38),
                  t.phbNoGit,
                ),
              if (o.gitChanges != null)
                _fact(
                  context,
                  PhoneStatusDot(
                    color: o.gitChanges == 0
                        ? const Color(0xFF22C55E)
                        : Neon.orange,
                  ),
                  t.phbGitChanges(o.gitChanges!),
                ),
              if (o.gitAhead != null)
                _fact(
                  context,
                  PhoneStatusDot(
                    color: o.gitAhead == 0
                        ? const Color(0xFF22C55E)
                        : Neon.orange,
                  ),
                  t.phbGitAhead(o.gitAhead!),
                ),
              _fact(
                context,
                const PhoneStatusDot(color: Neon.lilac),
                t.phbSkills(o.skills),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 4, 4, 0),
          child: Text(
            t.phbReadOnly,
            style: TextStyle(fontSize: 12.5, color: hudMuted(context, 0.6)),
          ),
        ),
      ],
    );
  }

  Widget _count(int n) => Padding(
    padding: const EdgeInsets.only(left: 8),
    child: Text(
      '$n',
      style: const TextStyle(color: Neon.lilac, fontWeight: FontWeight.w600),
    ),
  );

  Widget _fact(BuildContext context, Widget dot, String text) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Row(
      children: [
        dot,
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            text,
            style: const TextStyle(color: Colors.white, fontSize: 14.5),
          ),
        ),
      ],
    ),
  );
}

String _folderLabel(AppLocalizations t, String name) => switch (name) {
  'inbox' => t.phbFolderInbox,
  'assets' => t.phbFolderAssets,
  'exports' => t.phbFolderExports,
  _ => name,
};

/// Una riga toccabile dentro una lastra: icona, titolo, sottotitolo.
Widget _row({
  Key? key,
  required IconData icon,
  required String title,
  required String subtitle,
  required VoidCallback onTap,
}) => Material(
  key: key,
  type: MaterialType.transparency,
  child: InkWell(
    borderRadius: BorderRadius.circular(12),
    onTap: onTap,
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 2),
      child: Row(
        children: [
          Icon(icon, size: 20, color: Neon.lilac),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 14.5,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                if (subtitle.isNotEmpty)
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white60,
                      fontSize: 12.5,
                    ),
                  ),
              ],
            ),
          ),
          const Icon(AppIcons.chevronRight, size: 16, color: Colors.white38),
        ],
      ),
    ),
  ),
);

class _AppChip extends StatelessWidget {
  final PhoneHubApp app;

  const _AppChip({required this.app});

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
    decoration: BoxDecoration(
      color: Neon.magenta.withValues(alpha: 0.14),
      borderRadius: BorderRadius.circular(14),
      border: Border.all(color: Neon.magenta.withValues(alpha: 0.45)),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          app.name,
          style: const TextStyle(
            color: Colors.white,
            fontWeight: FontWeight.w600,
            fontSize: 14,
          ),
        ),
        if (app.label.isNotEmpty)
          Text(
            app.label,
            style: const TextStyle(color: Colors.white70, fontSize: 12),
          ),
      ],
    ),
  );
}

/// «Affida un compito»: l'app (o «Decidi tu»), il testo, e una chat nuova
/// del progetto che lo riceve. Torna la chat aperta, o null.
class PhoneHubTaskSheet extends ConsumerStatefulWidget {
  final String project;
  final PhoneHubOverview overview;

  const PhoneHubTaskSheet({
    super.key,
    required this.project,
    required this.overview,
  });

  @override
  ConsumerState<PhoneHubTaskSheet> createState() => _PhoneHubTaskSheetState();
}

class _PhoneHubTaskSheetState extends ConsumerState<PhoneHubTaskSheet> {
  final _text = TextEditingController();
  PhoneHubApp? _app;
  PhoneAccessState? _access;
  var _sending = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    // Con una sola app collegata la scelta è già fatta.
    if (widget.overview.apps.length == 1) _app = widget.overview.apps.single;
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final task = _text.text.trim();
    if (task.isEmpty || _sending) return;
    final t = context.l10n;
    setState(() {
      _sending = true;
      _error = null;
    });
    final client = ref.read(phoneSessionClientProvider);
    try {
      final created = await client.call('chat.new', {
        'project': widget.project,
      });
      final id = created['sessionId']?.toString() ?? '';
      if (id.isEmpty) throw const PhoneApiException('refused', '');
      await client.call('chat.send', {
        'project': widget.project,
        'sessionId': id,
        'text': phoneHubTaskMessage(t, _app, task),
      });
      if (!mounted) return;
      Navigator.of(
        context,
      ).pop((sessionId: id, title: created['title']?.toString() ?? t.phbTask));
    } on PhoneApiException catch (e) {
      if (mounted) {
        setState(() {
          _sending = false;
          _error = phoneActionFailureText(e, t);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final o = widget.overview;
    final canRun = _access?.works ?? o.canRunAgent;
    return Padding(
      padding: EdgeInsets.fromLTRB(
        20,
        18,
        20,
        20 + MediaQuery.viewInsetsOf(context).bottom,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const NeonIconBadge(
                  icon: AppIcons.propose,
                  color: Neon.orange,
                  size: 34,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    t.phbTask,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 19,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            if (o.apps.isNotEmpty) ...[
              Text(
                t.phbTaskApp,
                style: const TextStyle(color: Colors.white70, fontSize: 13.5),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  _Pill(
                    key: const ValueKey('phone.hub.task.any'),
                    label: t.phbTaskAnyApp,
                    selected: _app == null,
                    onTap: () => setState(() => _app = null),
                  ),
                  for (final a in o.apps)
                    _Pill(
                      key: ValueKey('phone.hub.task.app.${a.id}'),
                      label: a.name,
                      selected: _app?.id == a.id,
                      onTap: () => setState(() => _app = a),
                    ),
                ],
              ),
              const SizedBox(height: 14),
            ],
            TextField(
              key: const ValueKey('phone.hub.task.text'),
              controller: _text,
              minLines: 3,
              maxLines: 6,
              autofocus: true,
              onChanged: (_) => setState(() {}),
              style: const TextStyle(color: Colors.white),
              decoration: neonFieldDecoration(label: t.phbTaskField),
            ),
            const SizedBox(height: 10),
            PhoneAgentAccess(onState: (s) => setState(() => _access = s)),
            // Con un computer che non dice `agent.access` resta la riga di
            // prima; se lo dice, senza permesso parla la card qui sopra.
            if (_access?.works ?? true)
              Text(
                canRun ? t.phbTaskHint : t.phbTaskTalkOnly,
                style: TextStyle(
                  fontSize: 12.5,
                  height: 1.35,
                  color: canRun ? Colors.white60 : Neon.peach,
                ),
              ),
            if (_error != null) ...[
              const SizedBox(height: 8),
              Text(_error!, style: const TextStyle(color: Neon.coral)),
            ],
            const SizedBox(height: 16),
            NeonButton(
              key: const ValueKey('phone.hub.task.send'),
              label: t.phbTaskSend,
              icon: AppIcons.send,
              busy: _sending,
              onPressed: _text.text.trim().isEmpty ? null : _send,
            ),
          ],
        ),
      ),
    );
  }
}

/// I file di una cartella del progetto, in sola lettura.
class PhoneProjectFilesScreen extends ConsumerStatefulWidget {
  final String project;

  /// Relativa al progetto; vuota = la radice.
  final String dir;
  final String title;

  const PhoneProjectFilesScreen({
    super.key,
    required this.project,
    required this.dir,
    required this.title,
  });

  @override
  ConsumerState<PhoneProjectFilesScreen> createState() =>
      _PhoneProjectFilesScreenState();
}

class _PhoneProjectFilesScreenState
    extends ConsumerState<PhoneProjectFilesScreen> {
  List<PhoneHubEntry>? _entries;
  var _truncated = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final r = await ref.read(phoneSessionClientProvider).call(
        'project.files',
        {'project': widget.project, 'dir': widget.dir},
      );
      final list = r['entries'];
      if (!mounted) return;
      setState(() {
        _error = null;
        _truncated = r['truncated'] == true;
        _entries = [
          if (list is List)
            for (final e in list) ?PhoneHubEntry.fromJson(e, dir: widget.dir),
        ];
      });
    } on PhoneApiException catch (e) {
      if (mounted) setState(() => _error = phoneFailureText(e, context.l10n));
    }
  }

  void _open(PhoneHubEntry e) => Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => e.isDir
          ? PhoneProjectFilesScreen(
              project: widget.project,
              dir: e.path,
              title: e.name,
            )
          : PhoneFilePreviewScreen(project: widget.project, entry: e),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final entries = _entries;
    final now = DateTime.now();
    return Scaffold(
      backgroundColor: Neon.night,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        foregroundColor: Colors.white,
        title: PageTitle.inAppBar(child: Text(widget.title)),
      ),
      body: CosmicBackdrop(
        focus: const Alignment(-0.4, -0.9),
        child: entries == null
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
                  key: const ValueKey('phone.files.list'),
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                  children: [
                    if (widget.dir.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
                        child: Text(
                          widget.dir,
                          style: TextStyle(
                            fontSize: 12.5,
                            color: hudMuted(context, 0.6),
                          ),
                        ),
                      ),
                    if (entries.isEmpty)
                      Padding(
                        padding: const EdgeInsets.all(28),
                        child: Text(
                          t.phbFilesEmpty,
                          textAlign: TextAlign.center,
                          style: const TextStyle(color: Colors.white70),
                        ),
                      ),
                    for (final e in entries)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: NeonGlass(
                          radius: 16,
                          fill: 0.07,
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          child: _row(
                            key: ValueKey('phone.files.entry.${e.path}'),
                            icon: phoneHubIcon(e),
                            title: e.name,
                            subtitle: [
                              if (e.size != null) phoneBytesLabel(e.size!),
                              if (e.modifiedAt != null)
                                sinceLabel(e.modifiedAt!, now, t),
                            ].join(' · '),
                            onTap: () => _open(e),
                          ),
                        ),
                      ),
                    if (_truncated)
                      Padding(
                        padding: const EdgeInsets.all(12),
                        child: Text(
                          t.phbFilesTruncated,
                          textAlign: TextAlign.center,
                          style: TextStyle(color: hudMuted(context, 0.65)),
                        ),
                      ),
                  ],
                ),
              ),
      ),
    );
  }
}

/// Un file del progetto: l'immagine rimpicciolita, l'inizio del testo, o
/// solo i suoi dati.
class PhoneFilePreviewScreen extends ConsumerStatefulWidget {
  final String project;
  final PhoneHubEntry entry;

  const PhoneFilePreviewScreen({
    super.key,
    required this.project,
    required this.entry,
  });

  @override
  ConsumerState<PhoneFilePreviewScreen> createState() =>
      _PhoneFilePreviewScreenState();
}

class _PhoneFilePreviewScreenState
    extends ConsumerState<PhoneFilePreviewScreen> {
  Map<String, Object?>? _file;
  Uint8List? _image;
  double? _ratio;
  String? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final r = await ref.read(phoneSessionClientProvider).call(
        'project.file',
        {'project': widget.project, 'path': widget.entry.path},
      );
      if (!mounted) return;
      Uint8List? bytes;
      double? ratio;
      final image = r['image'];
      if (image is Map && image['base64'] is String) {
        final w = (image['width'] as num?)?.toDouble() ?? 0;
        final h = (image['height'] as num?)?.toDouble() ?? 0;
        if (w > 0 && h > 0) {
          try {
            bytes = base64Decode(image['base64'] as String);
            ratio = w / h;
          } on FormatException {
            bytes = null;
          }
        }
      }
      setState(() {
        _file = r;
        _image = bytes;
        _ratio = ratio;
        _error = null;
      });
    } on PhoneApiException catch (e) {
      if (mounted) setState(() => _error = phoneFailureText(e, context.l10n));
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final f = _file;
    final e = widget.entry;
    return Scaffold(
      backgroundColor: Neon.night,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        foregroundColor: Colors.white,
        title: PageTitle.inAppBar(child: Text(e.name)),
      ),
      body: CosmicBackdrop(
        focus: const Alignment(0.3, -0.9),
        child: f == null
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
            : ListView(
                key: const ValueKey('phone.preview.list'),
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
                children: [
                  Text(
                    [
                      e.path,
                      if (f['size'] is num)
                        phoneBytesLabel((f['size'] as num).toInt()),
                    ].join(' · '),
                    style: TextStyle(
                      fontSize: 12.5,
                      color: hudMuted(context, 0.65),
                    ),
                  ),
                  const SizedBox(height: 12),
                  NeonGlass(
                    radius: 20,
                    fill: 0.08,
                    padding: const EdgeInsets.all(14),
                    child: _body(context, t, f),
                  ),
                ],
              ),
      ),
    );
  }

  Widget _body(
    BuildContext context,
    AppLocalizations t,
    Map<String, Object?> f,
  ) {
    final note = TextStyle(
      fontSize: 14.5,
      height: 1.4,
      color: hudMuted(context, 0.8),
    );
    if (_image != null && _ratio != null) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: AspectRatio(
          aspectRatio: _ratio!,
          child: Image.memory(
            _image!,
            key: const ValueKey('phone.preview.image'),
            fit: BoxFit.contain,
            semanticLabel: t.phbPreviewOf(widget.entry.name),
            errorBuilder: (context, error, stack) =>
                Text(t.phbPreviewUnreadable, style: note),
          ),
        ),
      );
    }
    final text = f['text'];
    if (text is String) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SelectableText(
            text,
            key: const ValueKey('phone.preview.text'),
            style: const TextStyle(
              color: Colors.white,
              fontSize: 13.5,
              height: 1.45,
              fontFamily: 'monospace',
            ),
          ),
          if (f['truncated'] == true) ...[
            const SizedBox(height: 10),
            Text(t.phbPreviewTruncated, style: note),
          ],
        ],
      );
    }
    final message = f['tooLarge'] == true
        ? t.phbPreviewTooLarge
        : f['unreadable'] == true
        ? t.phbPreviewUnreadable
        : t.phbPreviewNone;
    return Row(
      children: [
        NeonIconBadge(
          icon: phoneHubIcon(widget.entry),
          color: Neon.violet,
          size: 34,
        ),
        const SizedBox(width: 12),
        Expanded(child: Text(message, style: note)),
      ],
    );
  }
}

/// Una scelta a pillola nel vetro: accesa in viola quando è scelta.
class _Pill extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _Pill({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    selected: selected,
    child: Material(
      type: MaterialType.transparency,
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
          decoration: BoxDecoration(
            color: selected
                ? Neon.violet.withValues(alpha: 0.55)
                : Colors.white.withValues(alpha: 0.06),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: selected ? Neon.lilac : Colors.white24),
          ),
          child: Text(
            label,
            style: TextStyle(
              color: Colors.white,
              fontSize: 14,
              fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
            ),
          ),
        ),
      ),
    ),
  );
}
