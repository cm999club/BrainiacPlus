import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/git_hosts/git_host.dart';
import '../../../core/git_hosts/git_host_api.dart';
import '../../../core/git_hosts/gitea_api.dart';
import '../../../core/git_hosts/gitlab_api.dart';
import '../../../core/git_hosts/io/ssh_folder.dart';
import '../../../core/git_hosts/ssh/known_hosts.dart';
import '../../../core/git_hosts/ssh/official_host_keys.dart';
import '../../../core/git_hosts/ssh/ssh_public_key.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/services/github/gh_client.dart';
import '../../../core/services/service_logo.dart';
import '../../../core/theme/app_icons.dart';
import '../../../core/widgets/dialogs/room_dialog.dart';
import '../../../core/widgets/glass/glass_kit.dart';
import '../../../core/widgets/service_mark.dart';
import 'git_parts.dart';
import 'git_providers.dart';
import 'git_words.dart';

/// GitHub's page for a new SSH key: its app may not add one by itself.
const kGithubNewKeyPage = 'https://github.com/settings/ssh/new';

/// «Chiavi SSH»: the keys in `~/.ssh`, seen from their public half, a way to
/// make the first one and to give it to the connected accounts.
class SshKeysSection extends ConsumerStatefulWidget {
  const SshKeysSection({super.key});

  @override
  ConsumerState<SshKeysSection> createState() => _SshKeysSectionState();
}

class _SshKeysSectionState extends ConsumerState<SshKeysSection> {
  bool _making = false;

  /// The key and the server of the call that is running.
  (String, String)? _adding;
  (String, bool)? _said;

  Future<void> _make() async {
    final folder = ref.read(sshFolderProvider);
    if (folder == null || _making) return;
    final t = context.l10n;
    setState(() {
      _making = true;
      _said = null;
    });
    (String, bool) said;
    try {
      await folder.createKey();
      said = (t.gitcKeyMade, true);
    } on SshFolderException catch (e) {
      said = (sshFolderWords(t, e), false);
    }
    if (!mounted) return;
    ref.invalidate(sshKeysProvider);
    setState(() {
      _making = false;
      _said = said;
    });
  }

  Future<void> _copy(SshKeyFile k) async {
    await Clipboard.setData(ClipboardData(text: '${k.key.line} ${k.name}'));
    if (mounted) setState(() => _said = (context.l10n.gitcKeyCopied, true));
  }

  /// Where the app cannot add it: the key goes in the clipboard and the page
  /// opens.
  Future<void> _byHand(SshKeyFile k, String server, Uri page) async {
    await Clipboard.setData(ClipboardData(text: '${k.key.line} ${k.name}'));
    if (!mounted) return;
    gitOpen(ref, page);
    setState(() => _said = (context.l10n.gitcKeyOnPage(server), true));
  }

  Future<void> _give(SshKeyFile k, GitHostAccount a) async {
    final t = context.l10n;
    final where = a.server.label;
    if (!a.canUseApi) {
      return _byHand(
        k,
        where,
        a.kind == GitHostKind.gitlab
            ? GitlabApi.keysPage(a.server)
            : GiteaApi.keysPage(a.server),
      );
    }
    final yes = await roomConfirm(
      context,
      title: t.gitcKeyAddQ(where),
      body: t.gitcKeyAddBody(k.name, a.username, where),
      icon: AppIcons.key,
      keepLabel: t.commonCancel,
      go: RoomAction(
        key: const ValueKey('git.key.add.go'),
        label: t.gitcKeyAddGo,
        tone: RoomActionTone.primary,
        onPressed: () {},
      ),
    );
    if (!yes || !mounted) return;
    setState(() {
      _adding = (k.name, where);
      _said = null;
    });
    final api = GitHostApi.of(a, open: ref.read(gitHttpProvider))!;
    (String, bool) said;
    try {
      await api.addKey(title: 'BrainiacPlus', publicKey: k.key.line);
      said = (t.gitcKeyAdded(where), true);
    } on GitHostException catch (e) {
      said = e.problem == GitHostProblem.taken
          ? (t.gitcKeyAlready(where), true)
          : (gitProblemWords(t, e, where), false);
    } finally {
      api.close();
    }
    if (!mounted) return;
    setState(() {
      _adding = null;
      _said = said;
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final keys = ref.watch(sshKeysProvider);
    return GlassSection(
      key: const ValueKey('git.keys'),
      title: t.gitcKeysTitle,
      icon: AppIcons.key,
      count: keys.isEmpty ? null : '${keys.length}',
      hint: t.gitcKeysHint,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (keys.isEmpty) ..._none(t),
          for (final k in keys) _key(t, k),
          if (_said case (final text, final good)?)
            GitSaid(text, good: good, margin: const EdgeInsets.only(top: 4)),
        ],
      ),
    );
  }

  List<Widget> _none(AppLocalizations t) => [
    Text(
      t.gitcKeysNone,
      style: const TextStyle(
        color: Colors.white,
        fontSize: 14,
        fontWeight: FontWeight.w700,
      ),
    ),
    GitHint(t.gitcKeysNoneBody, top: 4),
    const SizedBox(height: 12),
    Align(
      alignment: AlignmentDirectional.centerStart,
      child: GlassButton(
        key: const ValueKey('git.key.make'),
        icon: AppIcons.add,
        label: t.gitcKeyMake,
        busy: _making,
        onPressed: _make,
      ),
    ),
    GitHint(t.gitcKeyPassphrase, top: 14),
    const SizedBox(height: 6),
    const GitCode('ssh-keygen -t ed25519'),
  ];

  Widget _key(AppLocalizations t, SshKeyFile k) {
    final good = k.hasPrivate && !k.key.isTooOld;
    final github = ref.watch(ghAuthProvider).valueOrNull?.loggedIn ?? false;
    final accounts = [
      for (final a in ref.watch(gitHostsProvider))
        if (a.kind.hasApi) a,
    ];
    return GlassTile(
      key: ValueKey('git.key.${k.name}'),
      leading: Icon(
        AppIcons.key,
        size: 20,
        color: good ? GlassInk.done : GlassInk.warn,
      ),
      titleWidget: Wrap(
        spacing: 8,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(
            k.name,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 14,
              fontWeight: FontWeight.w700,
            ),
          ),
          GlassPill(k.key.family),
          if (!k.hasPrivate) GlassPill(t.gitcKeyHalf, color: GlassInk.warn),
          if (k.key.isTooOld) GlassPill(t.gitcKeyOld, color: GlassInk.warn),
          if (good && !k.isDefault)
            GlassPill(t.gitcKeyConfig, color: GlassInk.going),
        ],
      ),
      subtitle: k.key.fingerprint,
      trailing: IconButton(
        key: ValueKey('git.key.copy.${k.name}'),
        tooltip: t.gitcKeyCopy,
        onPressed: () => _copy(k),
        icon: const Icon(AppIcons.copy, size: 17),
      ),
      body: !good
          ? null
          : Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    t.gitcKeyGive,
                    style: TextStyle(color: GlassInk.soft, fontSize: 12.5),
                  ),
                  if (github || accounts.isEmpty)
                    _giveChip(
                      k,
                      ServiceLogo.github,
                      'GitHub',
                      () => _byHand(k, 'GitHub', Uri.parse(kGithubNewKeyPage)),
                    ),
                  if (accounts.isEmpty)
                    _giveChip(
                      k,
                      ServiceLogo.gitlab,
                      'gitlab.com',
                      () => _byHand(
                        k,
                        'gitlab.com',
                        GitlabApi.keysPage(GitServer.gitlabCom),
                      ),
                    ),
                  for (final a in accounts)
                    _giveChip(
                      k,
                      gitKindLogo(a.kind),
                      a.server.label,
                      () => _give(k, a),
                    ),
                ],
              ),
            ),
    );
  }

  Widget _giveChip(
    SshKeyFile k,
    ServiceLogo logo,
    String where,
    VoidCallback go,
  ) => ActionChip(
    key: ValueKey('git.key.give.${k.name}.$where'),
    avatar: _adding == (k.name, where)
        ? const SizedBox(
            width: 14,
            height: 14,
            child: CircularProgressIndicator(strokeWidth: 2),
          )
        : ServiceMark(logos: [logo], size: 20),
    label: Text(where),
    onPressed: _adding == null ? go : null,
  );
}

/// «Server che riconosci»: which servers this computer has met over ssh. The
/// app never says yes to a new one by itself; here the person sees who it is
/// and decides.
class SshPlacesSection extends ConsumerStatefulWidget {
  const SshPlacesSection({super.key});

  @override
  ConsumerState<SshPlacesSection> createState() => _SshPlacesSectionState();
}

class _SshPlacesSectionState extends ConsumerState<SshPlacesSection> {
  final _typed = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _typed.dispose();
    super.dispose();
  }

  void _add() {
    final place = SshPlace.tryParse(_typed.text);
    if (place == null) {
      return setState(() => _error = context.l10n.gitcAddressBad);
    }
    final all = ref.read(sshPlacesProvider);
    if (!all.contains(place)) {
      ref
          .read(sshTypedPlacesProvider.notifier)
          .update((typed) => [...typed, place]);
    }
    setState(() {
      _error = null;
      _typed.clear();
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final places = ref.watch(sshPlacesProvider);
    final wrong = places.any(
      (p) => ref.watch(sshTrustProvider(p)) == SshTrust.wrong,
    );
    return GlassSection(
      key: const ValueKey('git.places'),
      title: t.gitcPlacesTitle,
      icon: AppIcons.shieldCheck,
      hint: t.gitcPlacesHint,
      tone: wrong ? GlassInk.warn : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final p in places) SshPlaceTile(key: ValueKey(p), place: p),
          const SizedBox(height: 6),
          GitFieldRow(
            field: TextField(
              key: const ValueKey('git.place.address'),
              controller: _typed,
              autocorrect: false,
              onSubmitted: (_) => _add(),
              decoration: InputDecoration(
                labelText: t.gitcPlaceAdd,
                hintText: 'git@example.com:group/project.git',
                errorText: _error,
              ),
            ),
            button: GlassButton(
              key: const ValueKey('git.place.add'),
              icon: AppIcons.add,
              label: t.gitcPlaceAddGo,
              onPressed: _add,
            ),
          ),
        ],
      ),
    );
  }
}

/// One server over ssh: whether it is known, who it says it is, a try.
class SshPlaceTile extends ConsumerStatefulWidget {
  const SshPlaceTile({super.key, required this.place});

  final SshPlace place;

  @override
  ConsumerState<SshPlaceTile> createState() => _SshPlaceTileState();
}

class _SshPlaceTileState extends ConsumerState<SshPlaceTile> {
  bool _asking = false;
  bool _trying = false;

  /// The keys it showed, waiting for the person's yes.
  List<SshPublicKey>? _shown;
  (String, bool)? _said;

  SshPlace get _place => widget.place;
  OfficialHostKeys? get _official => officialKeysOf(_place);

  /// Who it is: from the service's own page when the app has it, from the
  /// server itself otherwise.
  Future<void> _look() async {
    final folder = ref.read(sshFolderProvider);
    if (folder == null || _asking) return;
    final t = context.l10n;
    final official = _official;
    if (official != null && official.keys.isNotEmpty) {
      return setState(() {
        _said = null;
        _shown = [for (final k in official.keys) ?SshPublicKey.tryParse(k)];
      });
    }
    setState(() {
      _asking = true;
      _said = null;
    });
    List<SshPublicKey>? keys;
    (String, bool)? said;
    try {
      final all = await folder.ask(_place);
      if (all.isEmpty) {
        said = (t.gitcTrySilent, false);
      } else if (official != null && !all.every(official.isTheirs)) {
        said = (t.gitcPlaceNotTheirs(_place.host), false);
      } else {
        keys = all;
      }
    } on SshFolderException catch (e) {
      said = (sshFolderWords(t, e), false);
    }
    if (!mounted) return;
    setState(() {
      _asking = false;
      _shown = keys;
      _said = said;
    });
  }

  Future<void> _trust() async {
    final folder = ref.read(sshFolderProvider);
    final keys = _shown;
    if (folder == null || keys == null) return;
    final t = context.l10n;
    (String, bool)? said;
    try {
      await folder.trust(
        _place,
        keys,
        replacing: folder.knownKeys(_place).isNotEmpty,
      );
    } on SshFolderException catch (e) {
      said = (sshFolderWords(t, e), false);
    }
    if (!mounted) return;
    ref.invalidate(sshTrustProvider(_place));
    setState(() {
      _shown = null;
      _said = said;
    });
    if (said == null) await _try();
  }

  Future<void> _try() async {
    final folder = ref.read(sshFolderProvider);
    if (folder == null || _trying) return;
    final t = context.l10n;
    setState(() {
      _trying = true;
      _said = null;
    });
    final said = await folder.tryEntering(_place);
    if (!mounted) return;
    setState(() {
      _trying = false;
      _said = sshTryWords(t, said);
      _changed = said.outcome == SshTryOutcome.changedServer;
    });
  }

  /// The last try found another key than the one written here.
  bool _changed = false;

  /// Where a server of one's own says its fingerprints.
  Uri? get _page {
    if (_official case final o?) return Uri.parse(o.page);
    for (final a in ref.read(gitHostsProvider)) {
      if (a.kind == GitHostKind.gitlab && a.server.base.host == _place.host) {
        return GitlabApi.fingerprintsPage(a.server);
      }
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final trust = ref.watch(sshTrustProvider(_place));
    final (String word, Color tone) = switch (trust) {
      SshTrust.known => (t.gitcPlaceKnown, GlassInk.done),
      SshTrust.unknown => (t.gitcPlaceNew, GlassInk.going),
      SshTrust.wrong => (t.gitcPlaceWrong, GlassInk.danger),
    };
    final known = trust == SshTrust.known;
    final host = _place.host;
    final shown = _shown;
    return GlassTile(
      margin: const EdgeInsets.only(bottom: 8),
      leading: ServiceMark(
        logos: [
          switch (host) {
            'github.com' => ServiceLogo.github,
            'gitlab.com' => ServiceLogo.gitlab,
            _ => _logoOf(host),
          },
        ],
        size: 26,
      ),
      titleWidget: Wrap(
        spacing: 8,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(
            _place.label,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 13.5,
              fontWeight: FontWeight.w600,
            ),
          ),
          GlassPill(
            word,
            key: ValueKey('git.place.state.${_place.label}'),
            color: tone,
          ),
        ],
      ),
      trailing: known && !_changed
          ? OutlinedButton.icon(
              key: ValueKey('git.place.try.${_place.label}'),
              onPressed: _trying ? null : _try,
              icon: _busySign(_trying, AppIcons.play),
              label: Text(t.gitcPlaceTry),
            )
          : OutlinedButton.icon(
              key: ValueKey('git.place.look.${_place.label}'),
              onPressed: _asking || shown != null ? null : _look,
              icon: _busySign(_asking, AppIcons.shieldCheck),
              label: Text(t.gitcPlaceLook),
            ),
      body: shown == null && _said == null && trust != SshTrust.wrong
          ? null
          : Padding(
              padding: const EdgeInsets.fromLTRB(0, 10, 4, 4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (trust == SshTrust.wrong && shown == null)
                    GitSaid(
                      t.gitcPlaceWrongBody(host),
                      margin: EdgeInsets.zero,
                    ),
                  if (shown != null) ..._compare(t, shown, trust),
                  if (_said case (final text, final good)?)
                    GitSaid(text, good: good, margin: EdgeInsets.zero),
                ],
              ),
            ),
    );
  }

  ServiceLogo _logoOf(String host) => gitKindLogo(
    ref
            .read(gitHostsProvider)
            .where((a) => a.server.base.host == host)
            .firstOrNull
            ?.kind ??
        GitHostKind.other,
  );

  Widget _busySign(bool busy, IconData icon) => busy
      ? const SizedBox(
          width: 14,
          height: 14,
          child: CircularProgressIndicator(strokeWidth: 2),
        )
      : Icon(icon, size: 16);

  List<Widget> _compare(
    AppLocalizations t,
    List<SshPublicKey> keys,
    SshTrust trust,
  ) {
    final page = _page;
    return [
      GitHint(
        _official != null
            ? t.gitcPlaceOfficial(_place.host)
            : t.gitcPlaceCompare,
      ),
      const SizedBox(height: 8),
      for (final k in keys)
        Padding(
          padding: const EdgeInsets.only(bottom: 4),
          child: SelectableText.rich(
            TextSpan(
              children: [
                TextSpan(
                  text: '${k.family}  ',
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                TextSpan(
                  text: k.fingerprint,
                  style: const TextStyle(fontFamily: 'monospace'),
                ),
              ],
            ),
            style: const TextStyle(color: Colors.white, fontSize: 12),
          ),
        ),
      const SizedBox(height: 8),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          GlassButton(
            key: ValueKey('git.place.trust.${_place.label}'),
            icon: AppIcons.check,
            label: trust == SshTrust.unknown && !_changed
                ? t.gitcPlaceTrust
                : t.gitcPlaceReplace,
            onPressed: _trust,
          ),
          if (page != null)
            TextButton.icon(
              onPressed: () => gitOpen(ref, page),
              icon: const Icon(AppIcons.externalLink, size: 15),
              label: Text(t.gitcPlacePage),
            ),
          TextButton(
            onPressed: () => setState(() => _shown = null),
            child: Text(t.commonCancel),
          ),
        ],
      ),
    ];
  }
}
