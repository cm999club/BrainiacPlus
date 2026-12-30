import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/l10n/l10n.dart';
import '../../../core/platform/host_os.dart';
import '../../../core/platform/system_install.dart';
import '../../../core/services/git/safe_git.dart' show GitRefusal;
import '../../../core/services/service_logo.dart';
import '../../../core/theme/app_icons.dart';
import '../../../core/widgets/glass/glass_kit.dart';
import '../../../core/widgets/install/system_install_flow.dart';
import '../../../core/widgets/service_mark.dart';
import 'git_parts.dart';
import 'git_providers.dart';
import 'git_words.dart';

/// «Chi firma le versioni»: the name and the address git writes in every
/// version saved from this computer, and the first branch of a new project.
class GitSignerSection extends ConsumerStatefulWidget {
  const GitSignerSection({super.key});

  @override
  ConsumerState<GitSignerSection> createState() => _GitSignerSectionState();
}

class _GitSignerSectionState extends ConsumerState<GitSignerSection> {
  final _name = TextEditingController();
  final _email = TextEditingController();
  final _branch = TextEditingController();

  /// What the fields were filled with: they follow git until the person
  /// writes in them.
  GitSigner? _filled;
  bool _saving = false;
  (String, bool)? _said;

  @override
  void dispose() {
    for (final c in [_name, _email, _branch]) {
      c.dispose();
    }
    super.dispose();
  }

  bool get _dirty {
    final f = _filled;
    return f != null &&
        (_name.text.trim() != f.name ||
            _email.text.trim() != f.email ||
            _branch.text.trim() != f.branch);
  }

  void _fill(GitSigner said) {
    if (identical(_filled, said) || (_filled != null && _dirty)) return;
    _filled = said;
    _name.text = said.name;
    _email.text = said.email;
    _branch.text = said.branch;
  }

  static final _address = RegExp(r'^[^@\s<>]+@[^@\s<>]+$');

  Future<void> _save() async {
    final was = _filled;
    if (was == null || _saving) return;
    final t = context.l10n;
    final name = _name.text.trim();
    final email = _email.text.trim();
    final branch = _branch.text.trim();
    if (name.isEmpty || !_address.hasMatch(email)) {
      return setState(
        () => _said = (
          name.isEmpty ? t.gitcSignNoName : t.gitcSignBadEmail,
          false,
        ),
      );
    }
    setState(() {
      _saving = true;
      _said = null;
    });
    final write = ref.read(gitGlobalProvider).write;
    String? error;
    try {
      if (name != was.name) await write('user.name', name);
      if (email != was.email) await write('user.email', email);
      if (branch != was.branch && branch.isNotEmpty) {
        await write('init.defaultbranch', branch);
      }
    } on GitRefusal catch (e) {
      error = t.gitcSignNotSaved(e.message);
    }
    if (!mounted) return;
    ref.invalidate(gitSignerProvider);
    setState(() {
      _saving = false;
      if (error == null) {
        _filled = GitSigner(
          name: name,
          email: email,
          branch: branch.isEmpty ? was.branch : branch,
        );
        _branch.text = _filled!.branch;
      }
      _said = (error ?? t.gitcSignSaved, error == null);
    });
  }

  /// Installs git the way of this system, after a yes on the very command.
  Future<void> _install() async {
    setState(() => _said = null);
    final said = await runSystemInstall(
      context,
      ref,
      ids: const ['git'],
      name: 'Git',
    );
    if (!mounted || said == null) return;
    ref.invalidate(gitSignerProvider);
    setState(
      () => _said = said.ok || said.cancelled ? null : (said.message, false),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final signer = ref.watch(gitSignerProvider).valueOrNull;
    if (signer != null && signer.installed) _fill(signer);
    return GlassSection(
      key: const ValueKey('git.signer'),
      title: t.gitcSignTitle,
      icon: AppIcons.squarePen,
      hint: t.gitcSignHint,
      tone: signer != null && (!signer.installed || !signer.complete)
          ? GlassInk.warn
          : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (signer != null && !signer.installed)
            ..._missing(t)
          else ...[
            if (signer?.unread case final why?)
              GitSaid(
                t.gitcSignUnread(why),
                margin: const EdgeInsets.only(bottom: 14),
              ),
            ..._form(t),
          ],
          if (_said case (final text, final good)?) GitSaid(text, good: good),
        ],
      ),
    );
  }

  List<Widget> _missing(AppLocalizations t) {
    final recipe = kInstallables['git']!.on(ref.watch(hostOsProvider));
    return [
      Text(t.gitcGitMissingBody),
      const SizedBox(height: 12),
      Align(
        alignment: AlignmentDirectional.centerStart,
        child: GlassButton(
          key: const ValueKey('git.install'),
          icon: AppIcons.download,
          label: t.gitcInstallGit,
          primary: true,
          busy: ref.watch(systemInstallRunningProvider),
          onPressed: _install,
        ),
      ),
      if (recipe?.command case final command?) ...[
        GitHint(t.gitcOrTerminal, top: 12),
        const SizedBox(height: 6),
        GitCode(command),
      ],
    ];
  }

  List<Widget> _form(AppLocalizations t) => [
    GitPair(
      TextField(
        key: const ValueKey('git.signer.name'),
        controller: _name,
        onChanged: (_) => setState(() => _said = null),
        decoration: InputDecoration(labelText: t.gitcSignName),
      ),
      TextField(
        key: const ValueKey('git.signer.email'),
        controller: _email,
        autocorrect: false,
        keyboardType: TextInputType.emailAddress,
        onChanged: (_) => setState(() => _said = null),
        decoration: InputDecoration(labelText: t.gitcSignEmail),
      ),
    ),
    _private(t),
    const SizedBox(height: 14),
    GitFieldRow(
      field: TextField(
        key: const ValueKey('git.signer.branch'),
        controller: _branch,
        autocorrect: false,
        onChanged: (_) => setState(() => _said = null),
        decoration: InputDecoration(
          labelText: t.gitcSignBranch,
          hintText: 'main',
        ),
      ),
      button: GlassButton(
        key: const ValueKey('git.signer.save'),
        icon: AppIcons.save,
        label: t.commonSave,
        primary: _dirty,
        busy: _saving,
        onPressed: _dirty ? _save : null,
      ),
    ),
    GitHint(t.gitcSignAgent, top: 12),
  ];

  /// The addresses that sign without showing the person's own: one click
  /// writes it in the field.
  Widget _private(AppLocalizations t) {
    final github = ref.watch(githubPrivateEmailProvider).valueOrNull;
    final offers = [
      if (github != null) (ServiceLogo.github, 'GitHub', github),
      for (final a in ref.watch(gitHostsProvider))
        if (a.privateEmail case final email?)
          (gitKindLogo(a.kind), a.server.label, email),
    ].where((o) => o.$3 != _email.text.trim()).toList();
    if (offers.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          GitHint(t.gitcSignPrivateHint),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final (logo, where, email) in offers)
                ActionChip(
                  key: ValueKey('git.signer.private.$where'),
                  avatar: ServiceMark(logos: [logo], size: 20),
                  label: Text(t.gitcSignPrivate(where)),
                  tooltip: email,
                  onPressed: () => setState(() {
                    _email.text = email;
                    _said = null;
                  }),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
