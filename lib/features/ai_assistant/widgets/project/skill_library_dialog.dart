import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../../core/project_recipes/cinematic_scroll.dart';
import '../../../../core/theme/app_icons.dart';
import '../../../../core/widgets/dialogs/room_dialog.dart';
import '../../services/project_skills_service.dart';
import '../../services/skill_library.dart';

/// Reads [uri]: the bytes on a 200, otherwise null.
Future<List<int>?> fetchSkillFile(Uri uri) async {
  final res = await http
      .get(uri, headers: const {'User-Agent': 'BrainiacPlus'})
      .timeout(const Duration(seconds: 20));
  return res.statusCode == 200 ? res.bodyBytes : null;
}

/// «Libreria skill»: [kSkillLibrary] with «Installa» on each, into
/// [projectPath]. True when at least one skill was installed.
Future<bool> showSkillLibraryDialog(
  BuildContext context, {
  required String projectPath,
  ProjectSkillsService service = const ProjectSkillsService(),
  Future<List<int>?> Function(Uri) fetch = fetchSkillFile,
}) async =>
    await showRoomDialog<bool>(
      context,
      builder: (_) => SkillLibraryDialog(
        projectPath: projectPath,
        service: service,
        fetch: fetch,
      ),
    ) ??
    false;

class SkillLibraryDialog extends StatefulWidget {
  const SkillLibraryDialog({
    super.key,
    required this.projectPath,
    required this.service,
    required this.fetch,
  });

  final String projectPath;
  final ProjectSkillsService service;
  final Future<List<int>?> Function(Uri) fetch;

  @override
  State<SkillLibraryDialog> createState() => _SkillLibraryDialogState();
}

class _SkillLibraryDialogState extends State<SkillLibraryDialog> {
  late Set<String> _have = _read();
  String? _busy;
  bool _installed = false;
  bool _ownFailed = false;

  /// Last outcome by skill id, for the line under it.
  final _outcome = <String, SkillInstallOutcome>{};

  Set<String> _read() => {
    for (final s in widget.service.list(widget.projectPath)) s.name,
  };

  Future<void> _install(SkillLibraryEntry e) async {
    setState(() => _busy = e.id);
    final out = await installLibrarySkill(
      e,
      projectPath: widget.projectPath,
      fetch: widget.fetch,
      service: widget.service,
    );
    if (!mounted) return;
    setState(() {
      _busy = null;
      _outcome[e.id] = out;
      if (out == SkillInstallOutcome.installed) _installed = true;
      _have = _read();
    });
  }

  /// BrainiacPlus's own skill: nothing to download, so it is there at once.
  void _installOwn() {
    final done = installCinematicScroll(widget.projectPath);
    setState(() {
      _ownFailed = !done;
      if (done) _installed = true;
      _have = _read();
    });
  }

  String? _problem(SkillInstallOutcome? o) => switch (o) {
    SkillInstallOutcome.offline => context.l10n.skLibraryOffline,
    SkillInstallOutcome.hashMismatch => context.l10n.skLibraryMismatch,
    SkillInstallOutcome.writeFailed => context.l10n.skLibraryWriteFailed,
    _ => null,
  };

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final lang = Localizations.localeOf(context).languageCode;
    return RoomDialog(
      title: t.skLibraryTitle,
      subtitle: t.skLibrarySub(kSkillLibraryRankedOn),
      icon: AppIcons.library,
      size: RoomDialogSize.wide,
      maxHeight: 760,
      ctrlEnter: false,
      locked: _busy != null,
      top: Text(
        t.skLibraryWarn,
        style: const TextStyle(fontSize: 12, color: Colors.white70),
      ),
      body: [
        _own(context),
        const Divider(height: 17, color: Colors.white12),
        for (final (i, e) in kSkillLibrary.indexed)
          _row(context, i + 1, e, lang),
      ],
      cancel: RoomAction(
        key: const ValueKey('skill-library-close'),
        label: t.commonClose,
        onPressed: _busy != null
            ? null
            : () => roomClose<bool>(context, _installed),
      ),
    );
  }

  /// The one that is BrainiacPlus's, above the ranking and with no number:
  /// it is not on skills.sh.
  Widget _own(BuildContext context) {
    final t = context.l10n;
    const id = cinematicScrollSkillName;
    return Padding(
      key: const ValueKey('skill-library-$id'),
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SizedBox(
            width: 28,
            child: Align(
              alignment: Alignment.topLeft,
              child: Padding(
                padding: EdgeInsets.only(top: 3),
                child: Icon(AppIcons.sparkles, size: 15),
              ),
            ),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Cinematic scroll',
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
                Text(t.skLibraryScroll, style: const TextStyle(fontSize: 12)),
                const SizedBox(height: 2),
                Text(
                  t.skLibraryOwn,
                  style: TextStyle(
                    fontSize: 11,
                    color: Colors.white.withValues(alpha: 0.6),
                  ),
                ),
                if (_ownFailed)
                  Text(
                    t.skLibraryWriteFailed,
                    key: const ValueKey('skill-library-problem-$id'),
                    style: const TextStyle(
                      color: Colors.redAccent,
                      fontSize: 11.5,
                    ),
                  ),
              ],
            ),
          ),
          if (_have.contains(id))
            Padding(
              padding: const EdgeInsets.only(top: 10, left: 4),
              child: Text(
                t.skLibraryInstalled,
                key: const ValueKey('skill-library-have-$id'),
                style: const TextStyle(color: Colors.greenAccent, fontSize: 12),
              ),
            )
          else
            TextButton(
              key: const ValueKey('skill-library-install-$id'),
              onPressed: _busy != null ? null : _installOwn,
              child: Text(t.skLibraryInstall),
            ),
        ],
      ),
    );
  }

  Widget _row(
    BuildContext context,
    int rank,
    SkillLibraryEntry e,
    String lang,
  ) {
    final t = context.l10n;
    final have = _have.contains(e.id);
    final problem = _problem(_outcome[e.id]);
    final small = TextStyle(
      fontSize: 11,
      color: Colors.white.withValues(alpha: 0.6),
    );
    return Padding(
      key: ValueKey('skill-library-${e.id}'),
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 28,
            child: Text('#$rank', style: small.copyWith(fontSize: 12)),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  e.title,
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                Text(
                  e.descriptionFor(lang),
                  style: const TextStyle(fontSize: 12),
                ),
                const SizedBox(height: 2),
                Text(
                  [
                    e.repo,
                    e.license,
                    t.skLibraryInstalls(_compact(e.installs)),
                    if (e.moreFiles) t.skLibraryMoreFiles,
                  ].join(' · '),
                  style: small,
                ),
                if (problem != null)
                  Text(
                    problem,
                    key: ValueKey('skill-library-problem-${e.id}'),
                    style: const TextStyle(
                      color: Colors.redAccent,
                      fontSize: 11.5,
                    ),
                  ),
              ],
            ),
          ),
          IconButton(
            tooltip: t.skLibrarySource,
            icon: Icon(AppIcons.externalLink, size: 15),
            onPressed: () => launchUrl(
              Uri.parse(e.pageUrl),
              mode: LaunchMode.externalApplication,
            ),
          ),
          if (have)
            Padding(
              padding: const EdgeInsets.only(top: 10, left: 4),
              child: Text(
                t.skLibraryInstalled,
                key: ValueKey('skill-library-have-${e.id}'),
                style: const TextStyle(color: Colors.greenAccent, fontSize: 12),
              ),
            )
          else if (_busy == e.id)
            const Padding(
              padding: EdgeInsets.all(10),
              child: SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            )
          else
            TextButton(
              key: ValueKey('skill-library-install-${e.id}'),
              onPressed: _busy != null ? null : () => _install(e),
              child: Text(t.skLibraryInstall),
            ),
        ],
      ),
    );
  }
}

/// «4.8M», «987k».
String _compact(int n) {
  if (n >= 1000000) return '${(n / 1000000).toStringAsFixed(1)}M';
  if (n >= 1000) return '${(n / 1000).round()}k';
  return '$n';
}
