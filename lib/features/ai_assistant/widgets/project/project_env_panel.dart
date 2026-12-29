/// «Variabili d'ambiente»: the project's `.env`, edited from BrainiacPlus
/// (spec 2026-11-20-cloud-engine-keys, §6.3). Names in clear, values
/// masked until asked; a known service's key gets its logo and a free
/// «Verifica». The first save in a git repository puts `.env` in the
/// `.gitignore`, and a tracked `.env` says so and can stop being tracked.
///
/// Agents read and edit the `.env` too (the user's decision of 2026-11-21);
/// the cloud keys never reach the model, the executor hides them.
///
/// Below the variables, the «GITHUB» section (spec 2026-11-23-env-github):
/// each row says where its name stands on GitHub, read from the saved file,
/// and «Manda a GitHub…» sends the saved values. Then the encrypted copy
/// (`.env.age`): created, refreshed after every save when it exists, and
/// restored, with the person's age key.
library;

import 'dart:async';

import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

import '../../../../core/services/cloud/cloud_bridge_adapter.dart';
import '../../../../core/services/cloud/cloud_provider.dart';
import '../../../../core/services/cloud/project_env_file.dart';
import '../../../../core/services/cloud/project_env_store.dart';
import '../../../../core/services/github/github_env_plan.dart';
import '../../../../core/services/service_logo.dart';
import '../../../../core/theme/app_icons.dart';
import '../../../../core/widgets/glass/glass_kit.dart';
import '../../../../core/widgets/dialogs/room_dialog.dart';
import '../../../../core/widgets/service_mark.dart';
import '../../../connections/git/git_providers.dart' show gitHostsProvider;
import '../../services/project_file_io.dart';
import 'env_git_ops.dart';
import 'env_github_ops.dart';
import 'env_github_section.dart';
import 'env_github_send_dialog.dart';
import 'env_untrack_prompt.dart';
import 'env_vault_key_dialog.dart';
import 'env_vault_ops.dart';
import 'env_vault_restore_dialog.dart';
import 'env_vault_section.dart';
import 'panel_chrome.dart';
import 'unsaved_edits.dart';

/// What a key check says, in the panel's words.
String keyCheckLabel(KeyCheck c, [AppLocalizations? l10n]) {
  final t = l10n ?? italianL10n;
  return switch (c) {
    KeyCheck.valid => t.keyCheckValid,
    KeyCheck.invalid => t.keyCheckInvalid,
    KeyCheck.offline => t.keyCheckOffline,
    KeyCheck.error => t.keyCheckError,
  };
}

const String _masked = '••••••••';

CloudProvider? _providerOf(String envVar) {
  for (final p in CloudProviders.all) {
    if (p.envVar == envVar) return p;
  }
  return null;
}

/// Whether [after] holds a cloud key value that [before] does not: a key
/// added or changed. Removing one is not.
bool _addsCloudKey(ProjectEnvFile before, ProjectEnvFile after) {
  final had = {
    for (final e in before.entries)
      if (kCloudKeyEnvVars.contains(e.name)) '${e.name}=${e.value}',
  };
  return after.entries.any(
    (e) =>
        kCloudKeyEnvVars.contains(e.name) &&
        e.value.trim().isNotEmpty &&
        !had.contains('${e.name}=${e.value}'),
  );
}

class ProjectEnvPanel extends ConsumerStatefulWidget {
  const ProjectEnvPanel({
    super.key,
    required this.projectPath,
    this.dirty,
    this.onSaved,
    this.gitOps = const ProcessEnvGitOps(),
    this.verify,
    this.githubOps,
    this.vaultOps,
  });

  final String projectPath;
  final ValueNotifier<bool>? dirty;
  final VoidCallback? onSaved;
  final EnvGitOps gitOps;

  /// What GitHub has of the project; null is the real `gh`.
  final EnvGithubOps? githubOps;

  /// The encrypted copy of the `.env`; null is the real `age`.
  final EnvVaultOps? vaultOps;

  /// The key check; the real one asks the service's free model list.
  final Future<KeyCheck> Function(CloudProvider provider, String key)? verify;

  @override
  ConsumerState<ProjectEnvPanel> createState() => _ProjectEnvPanelState();
}

class _ProjectEnvPanelState extends ConsumerState<ProjectEnvPanel>
    with ReportsUnsavedEdits<ProjectEnvPanel> {
  @override
  ValueNotifier<bool>? get unsavedEditsNotifier => widget.dirty;

  late ProjectEnvFile _env;

  final _search = TextEditingController();

  /// Below this the whole list is seen at a glance.
  static const _worthSearching = 8;

  /// The names the project's example file asks for. Its values are samples:
  /// only the names are read.
  List<String> _asked = const [];

  /// The variable just taken away, and the file with it.
  ({String name, ProjectEnvFile before})? _removed;

  static const _exampleFiles = ['.env.example', '.env.sample', '.env.template'];

  void _readExample() {
    for (final name in _exampleFiles) {
      String? text;
      try {
        text = readProjectFileText('${widget.projectPath}/$name');
      } catch (_) {
        // Not readable: as if it were not there.
      }
      if (text == null) continue;
      _asked = {
        for (final e in ProjectEnvFile.parse(text).entries) e.name,
      }.toList();
      return;
    }
  }

  void _delete(String name) {
    final before = _env;
    _change(_env.without(name));
    setState(() => _removed = (name: name, before: before));
  }

  Future<void> _copy(String value) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    final copied = context.l10n.commonCopied;
    await Clipboard.setData(ClipboardData(text: value));
    messenger?.showSnackBar(SnackBar(content: Text(copied)));
  }

  /// «Incolla più variabili»: the lines of a `.env` copied from elsewhere.
  Future<void> _pasteDialog() async {
    final pasted = await showRoomDialog<ProjectEnvFile>(
      context,
      builder: (_) => _EnvPasteDialog(already: _env),
    );
    if (pasted == null) return;
    var next = _env;
    for (final e in pasted.entries) {
      next = next.withValue(e.name, e.value);
    }
    _change(next);
  }

  late String _onDisk;
  final Set<String> _revealed = {};

  /// The last «Verifica» of each variable, with the value it checked:
  /// shown only while the variable still holds that value (security
  /// review of 2026-11-23, F10, R4).
  final Map<String, ({String value, KeyCheck result})> _checks = {};
  bool _justSaved = false;
  bool _saveFailed = false;
  bool _tracked = false;

  /// The repository holds a `.env.tmp` an older version left: it may hold
  /// keys (security review of 2026-11-23, R3).
  bool _leftoverTracked = false;

  /// The file changed on disk since it was read (an agent, an editor):
  /// saving would overwrite that change, so it waits for «Ricarica».
  bool _changedOnDisk = false;

  /// The `.env` exists and cannot be read as text: the panel shows nothing
  /// of it and never writes over it (its lines would be lost).
  bool _unreadable = false;

  /// Where the `.env` points when it is a link: the panel shows nothing of
  /// it and never writes it (the person changes the file it points to).
  String? _linkTarget;

  /// The `.env` cannot be written from here: unreadable, or a link.
  bool get _readOnly => _unreadable || _linkTarget != null;

  /// The project's `.env` as a writer must see it; marks [_unreadable] and
  /// [_linkTarget].
  ProjectEnvFile _readForWrite() {
    _unreadable = false;
    _linkTarget = null;
    try {
      return readProjectEnvForWrite(widget.projectPath);
    } on ProjectEnvIsLink catch (e) {
      _linkTarget = e.target;
    } on ProjectEnvUnreadable {
      _unreadable = true;
    }
    return ProjectEnvFile.empty;
  }

  @override
  bool get hasUnsavedEdits => _env.serialize() != _onDisk;

  late final EnvGithubOps _githubOps =
      widget.githubOps ??
      ProcessEnvGithubOps(accounts: () => ref.read(gitHostsProvider));
  late final EnvGithubController _github = EnvGithubController(
    _githubOps,
    widget.projectPath,
  );

  late final EnvVaultOps _vaultOps = widget.vaultOps ?? ProcessEnvVaultOps();
  late final EnvVaultController _vault = EnvVaultController(
    _vaultOps,
    widget.projectPath,
  );

  @override
  void initState() {
    super.initState();
    _env = _readForWrite();
    _onDisk = _env.serialize();
    _readExample();
    _search.addListener(_onGithub);
    _refreshTracked();
    _github.addListener(_onGithub);
    _github.reload();
    _vault.addListener(_onGithub);
    _vault.reload();
  }

  @override
  void dispose() {
    _search.dispose();
    _github.removeListener(_onGithub);
    _github.dispose();
    _vault.removeListener(_onGithub);
    _vault.dispose();
    super.dispose();
  }

  void _onGithub() {
    if (mounted) setState(() {});
  }

  /// A failed install says so (post-merge review F7).
  Future<void> _installAge() async {
    final l10n = context.l10n;
    if (await _vaultOps.installAge()) {
      await _vault.reload();
    } else {
      _vault.say(l10n.envAgeInstallFailed);
    }
  }

  /// The key's dialogs; the state is read again however they close (a key
  /// may be there even when the dialog says nothing was saved).
  Future<void> _keyDialog(VaultKeyMode mode) async {
    await showEnvVaultKeyDialog(
      context,
      ops: _vaultOps,
      mode: mode,
      copyExists: _vault.status?.copyExists ?? false,
    );
    if (mounted) await _vault.reload();
  }

  /// «Crea la copia cifrata» / «Aggiorna»: from the saved `.env`. A first
  /// copy in a public repo asks first: anyone downloads it, for ever.
  Future<void> _refreshCopy() async {
    final l10n = context.l10n;
    final creating = _vault.status?.copyExists != true;
    // Whether the repo is public is known only once GitHub is read.
    if (creating && (_github.snapshot == null || _github.loading)) {
      await _github.reload();
      if (!mounted) return;
    }
    if (creating && _github.snapshot?.isPublic == true) {
      final go = await roomConfirm(
        context,
        title: l10n.envPublicCopyTitle,
        body: l10n.envPublicCopyBody,
        keepKey: const ValueKey('env-vault-public-keep'),
        go: RoomAction(
          key: const ValueKey('env-vault-public-go'),
          label: l10n.commonCreate,
          tone: RoomActionTone.primary,
          onPressed: () {},
        ),
      );
      if (!go) return;
    }
    // «Aggiorna» writes the .env over the copy: names only the copy holds
    // leave it, values included (post-merge review F2). Restore, the other
    // way, lists what goes; this way says it too, from the state read now
    // (review of 7a8aa9c6, vault-f2-stale-status), and the write lets go
    // only of those names.
    if (!creating) await _vault.reload();
    final dropped = _vault.status?.diff?.back ?? const <String>[];
    if (!creating && dropped.isNotEmpty) {
      if (!mounted) return;
      final howMany = dropped.length == 1
          ? l10n.envOneName
          : l10n.envNames('${dropped.length}');
      final go = await roomConfirm(
        context,
        title: l10n.envUpdateCopyTitle,
        body: l10n.envUpdateCopyBody(howMany, dropped.join(', ')),
        keepKey: const ValueKey('env-vault-drop-keep'),
        go: RoomAction(
          key: const ValueKey('env-vault-drop-go'),
          label: l10n.envUpdate,
          tone: RoomActionTone.danger,
          onPressed: () {},
        ),
      );
      if (!go) return;
    }
    await _vault.refresh(allowDrop: creating ? null : dropped.toSet());
  }

  /// A copy made with another key, replaced only after the person reads
  /// what it means.
  Future<void> _replaceCopy() async {
    final go = await roomConfirm(
      context,
      title: context.l10n.envReplaceCopyTitle,
      body: context.l10n.envReplaceCopyBody,
      keepKey: const ValueKey('env-vault-replace-keep'),
      go: RoomAction(
        key: const ValueKey('env-vault-replace-go'),
        label: context.l10n.envReplace,
        tone: RoomActionTone.danger,
        onPressed: () {},
      ),
    );
    if (go) await _vault.refresh(replaceForeign: true);
  }

  /// «Ripristina il .env…»: the file on disk changes, so a draft waits.
  Future<void> _restoreFromCopy() async {
    if (hasUnsavedEdits) {
      setState(() => _refusal = context.l10n.envSaveFirst);
      return;
    }
    final done = await showEnvVaultRestoreDialog(
      context,
      ops: _vaultOps,
      projectPath: widget.projectPath,
    );
    if (!done || !mounted) return;
    _reload();
    await _refreshTracked();
    await _vault.reload();
  }

  /// «Manda a GitHub…»: the saved file goes, never the draft, and only as
  /// it is on disk now: an agent may have changed it since the panel read
  /// it, and an old value must not go (nor be recorded as current).
  Future<void> _sendToGithub() async {
    final snapshot = _github.snapshot;
    if (snapshot == null || snapshot.reach != GithubReach.ready) return;
    final onDisk = _readForWrite();
    if (_readOnly || onDisk.serialize() != _onDisk) {
      setState(() => _changedOnDisk = !_readOnly);
      return;
    }
    final sent = await showEnvGithubSendDialog(
      context,
      ops: _githubOps,
      projectPath: widget.projectPath,
      snapshot: snapshot,
      saved: onDisk,
      readDisk: () {
        try {
          return readProjectEnvForWrite(widget.projectPath);
        } catch (_) {
          return null;
        }
      },
    );
    if (sent) await _github.reload();
  }

  Future<void> _installGh() async {
    if (await _githubOps.installGh()) {
      await _github.reload();
    } else if (mounted) {
      setState(() => _refusal = context.l10n.envGhInstallFailed);
    }
  }

  Future<void> _refreshTracked() async {
    final dir = widget.projectPath;
    final repo = await widget.gitOps.isRepo(dir);
    final tracked = repo && await widget.gitOps.isTracked(dir);
    final leftover = repo && await widget.gitOps.isLeftoverTracked(dir);
    if (mounted) {
      setState(() {
        _tracked = tracked;
        _leftoverTracked = leftover;
      });
    }
  }

  void _change(ProjectEnvFile next) {
    setState(() {
      _env = next;
      _removed = null;
      _justSaved = false;
      _refusal = null;
    });
    reportUnsavedEdits(hasUnsavedEdits);
  }

  /// Why the last «Salva» wrote nothing, when git was the reason.
  String? _refusal;

  /// While «Salva» asks git and writes: a second one waits its turn.
  bool _saving = false;

  /// Git first, then the write, as «Motore AI» does: a cloud key never
  /// goes into a `.env` git tracks, and in a repository the `.gitignore`
  /// covers the `.env` before anything is written. A tracked `.env` takes
  /// the other variables as before: rules do not apply to it.
  Future<void> _save() async {
    if (_saving) return;
    final dir = widget.projectPath;
    final onDisk = _readForWrite();
    if (_readOnly) {
      setState(() {});
      return;
    }
    if (onDisk.serialize() != _onDisk) {
      setState(() => _changedOnDisk = true);
      return;
    }
    final l10n = context.l10n;
    void refuse(String why) {
      if (mounted) setState(() => _refusal = why);
    }

    _saving = true;
    try {
      try {
        await refuseHardLinkedEnv(dir);
      } on ProjectEnvIsHardLink {
        refuse(l10n.envHardLink);
        return;
      }
      final repo = await widget.gitOps.isRepo(dir);
      final tracked = repo && await widget.gitOps.isTracked(dir);
      if (tracked && _addsCloudKey(onDisk, _env)) {
        if (mounted) setState(() => _tracked = true);
        refuse(l10n.engineEnvTrackedFirst);
        return;
      }
      if (repo && !tracked && !await widget.gitOps.isIgnored(dir)) {
        final why = l10n.envGitignoreFailed;
        try {
          await widget.gitOps.ignore(dir);
        } on GitignoreIsLink catch (e) {
          refuse(l10n.envGitignoreLink(e.target));
          return;
        } catch (_) {
          refuse(why);
          return;
        }
        if (!await widget.gitOps.isIgnored(dir)) {
          refuse(why);
          return;
        }
      }
      // Read again once git has answered: a change made meanwhile waits
      // for «Ricarica» instead of being overwritten.
      final now = _readForWrite();
      if (_readOnly || now.serialize() != _onDisk) {
        if (mounted) setState(() => _changedOnDisk = !_readOnly);
        return;
      }
      await writeProjectEnv(dir, _env);
      if (!mounted) return;
      setState(() {
        _onDisk = _env.serialize();
        _justSaved = true;
        _saveFailed = false;
        _refusal = null;
      });
      reportUnsavedEdits(false);
      widget.onSaved?.call();
      await _refreshTracked();
      // The encrypted copy follows the .env, when the person has one.
      unawaited(_vault.refresh(onlyExisting: true));
    } catch (_) {
      if (mounted) setState(() => _saveFailed = true);
    } finally {
      _saving = false;
    }
  }

  /// Reads the file again: the draft goes, the disk wins.
  void _reload() {
    setState(() {
      _env = _readForWrite();
      _removed = null;
      _readExample();
      _onDisk = _env.serialize();
      _changedOnDisk = false;
      _justSaved = false;
      _checks.clear();
    });
    reportUnsavedEdits(false);
  }

  Future<void> _untrack() async {
    final ok = await confirmUntrackEnv(context);
    if (ok != true) return;
    await widget.gitOps.untrack(widget.projectPath);
    // The refusal that asked for it has been answered.
    if (mounted) setState(() => _refusal = null);
    await _refreshTracked();
  }

  Future<void> _untrackLeftover() async {
    if (!await confirmUntrackEnv(context, name: kOldEnvTempName)) return;
    await widget.gitOps.untrackLeftover(widget.projectPath);
    await _refreshTracked();
  }

  /// The dialog that adds a variable ([name] null) or changes one.
  Future<void> _editDialog({String? name, String suggested = ''}) async {
    final result = await showRoomDialog<(String, String)>(
      context,
      builder: (context) => _EnvVarDialog(
        name: name,
        suggested: suggested,
        value: name == null ? '' : (_env.valueOf(name) ?? ''),
      ),
    );
    if (result == null) return;
    final (n, v) = result;
    if (!RegExp(r'^[A-Za-z_][A-Za-z0-9_.-]*$').hasMatch(n)) return;
    _change(_env.withValue(n, v));
  }

  Future<void> _verify(String name, CloudProvider provider) async {
    final key = _env.valueOf(name)?.trim() ?? '';
    if (key.isEmpty) return;
    final check = widget.verify ?? verifyCloudKey;
    final result = await check(provider, key);
    if (mounted) setState(() => _checks[name] = (value: key, result: result));
  }

  @override
  Widget build(BuildContext context) {
    final l10nNow = context.l10n;
    _vault.l10n = l10nNow;
    _github.l10n = l10nNow;
    final githubOps = _githubOps;
    if (githubOps is ProcessEnvGithubOps) githubOps.l10n = l10nNow;
    final vaultOps = _vaultOps;
    if (vaultOps is ProcessEnvVaultOps) vaultOps.l10n = l10nNow;
    final names = <String>[];
    for (final e in _env.entries) {
      if (!names.contains(e.name)) names.add(e.name);
    }
    final dirty = hasUnsavedEdits;
    final saved = ProjectEnvFile.parse(_onDisk);
    final github = _github.statesFor(saved);
    final snapshot = _github.snapshot;
    final both = snapshot == null || snapshot.reach != GithubReach.ready
        ? const <String>{}
        : alsoVariable(
            secrets: snapshot.secrets,
            variables: snapshot.variables,
          );
    final t = context.l10n;
    final searchable = names.length >= _worthSearching;
    final asked = searchable ? _search.text.trim().toLowerCase() : '';
    final shown = [
      for (final n in names)
        if (n.toLowerCase().contains(asked)) n,
    ];
    final missing = [
      for (final n in _asked)
        if ((_env.valueOf(n) ?? '').trim().isEmpty) n,
    ];
    final removed = _removed;
    Widget danger(String text, {Widget? action}) =>
        GlassNotice(text: text, color: GlassInk.danger, action: action);
    return GlassPane(
      child: ProjectPanelSaveShortcut(
        enabled: dirty,
        onSave: _save,
        child: ProjectPanelBody(
          top: [
            ProjectPanelHeader(
              icon: AppIcons.key,
              title: t.envTitle,
              hint: t.envHint,
            ),
            if (_tracked)
              danger(
                t.engineEnvInRepo,
                action: OutlinedButton(
                  key: const ValueKey('env-untrack'),
                  onPressed: _untrack,
                  child: Text(t.engineStopTracking),
                ),
              ),
            if (_leftoverTracked)
              danger(
                t.envLeftover,
                action: OutlinedButton(
                  key: const ValueKey('env-untrack-leftover'),
                  onPressed: _untrackLeftover,
                  child: Text(t.engineStopTracking),
                ),
              ),
            if (_unreadable) danger(t.envUnreadable),
            if (_linkTarget case final target?) danger(t.envIsLink(target)),
            if (_refusal case final why?) danger(why),
            if (_changedOnDisk)
              GlassNotice(
                text: t.envChangedOnDisk,
                action: OutlinedButton(
                  key: const ValueKey('env-reload'),
                  onPressed: _reload,
                  child: Text(t.envReload),
                ),
              ),
            for (final d in _env.duplicateNames)
              GlassNotice(text: t.envDuplicate(d)),
          ],
          content: [
            if (missing.isNotEmpty && !_readOnly) _missingSection(missing),
            if (names.isEmpty && !_readOnly)
              GlassEmpty(
                icon: AppIcons.key,
                title: t.envEmptyTitle,
                text: t.envEmptyBody,
              ),
            if (searchable)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: GlassSearch(
                  controller: _search,
                  hint: t.envSearch,
                  clearLabel: t.panelClearSearch,
                ),
              ),
            if (names.isNotEmpty && shown.isEmpty) Text(t.panelNoMatch),
            for (final name in shown) _row(name, github[name], both),
            Padding(
              padding: const EdgeInsets.fromLTRB(0, 6, 0, 18),
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  GlassButton(
                    key: const ValueKey('env-add'),
                    label: t.envAddVariable,
                    icon: AppIcons.add,
                    onPressed: _editDialog,
                  ),
                  GlassButton(
                    key: const ValueKey('env-paste'),
                    label: t.envPaste,
                    icon: AppIcons.paste,
                    onPressed: _pasteDialog,
                  ),
                ],
              ),
            ),
            EnvGithubSection(
              snapshot: _github.snapshot,
              loading: _github.loading,
              saved: saved,
              dirty: dirty,
              onSend: _sendToGithub,
              onRecheck: _github.reload,
              onOpen: () {
                final repo = _github.snapshot?.repo;
                final page = _github.snapshot?.page;
                if (repo != null) _githubOps.openSettings(repo);
                if (page != null) _githubOps.openPage(page);
              },
              onInstall: _installGh,
            ),
            EnvVaultSection(
              status: _vault.status,
              loading: _vault.loading,
              notice: _vault.notice,
              isPublic: _github.snapshot?.isPublic,
              onInstall: _installAge,
              onCreateKey: () => _keyDialog(VaultKeyMode.create),
              onImportKey: () => _keyDialog(VaultKeyMode.paste),
              onShowKey: () => _keyDialog(VaultKeyMode.show),
              onRefresh: _refreshCopy,
              onRestore: _restoreFromCopy,
              onReplace: _replaceCopy,
            ),
          ],
          footer: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (removed != null)
                GlassUndo(
                  text: t.panelRemoved(removed.name),
                  label: t.commonRestore,
                  onUndo: () => _change(removed.before),
                ),
              ProjectPanelSaveBar(
                dirty: dirty,
                justSaved: _justSaved,
                failedFile: _saveFailed ? '.env' : null,
                onSave: _save,
                onRevert: _reload,
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// What the example file asks for and the `.env` has no value for.
  Widget _missingSection(List<String> missing) => GlassSection(
    key: const ValueKey('env-missing'),
    title: context.l10n.envMissingTitle(missing.length),
    icon: AppIcons.warning,
    tone: GlassInk.warn,
    hint: context.l10n.envMissingHint,
    child: Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final name in missing)
          ActionChip(
            key: ValueKey('env-missing-$name'),
            avatar: const Icon(AppIcons.add, size: 14),
            label: Text(name),
            onPressed: () => _env.valueOf(name) == null
                ? _editDialog(suggested: name)
                : _editDialog(name: name),
          ),
      ],
    ),
  );

  /// One variable; [github] is where its saved value stands on GitHub,
  /// [both] the names GitHub has as a secret and as a variable.
  Widget _row(String name, GithubRowState? github, Set<String> both) {
    final t = context.l10n;
    final value = _env.valueOf(name) ?? '';
    final badge = github == null ? '' : githubBadgeIn(t, name, github, both);
    final revealed = _revealed.contains(name);
    final provider = _providerOf(name);
    final logo = provider == null ? null : cloudServiceLogo(provider.id);
    final checked = _checks[name];
    final check = checked != null && checked.value == value.trim()
        ? checked.result
        : null;
    return GlassTile(
      key: ValueKey('env-row-$name'),
      onTap: () => _editDialog(name: name),
      icon: AppIcons.key,
      leading: logo == null ? null : ServiceMark(logos: [logo], size: 18),
      titleWidget: Text(
        name,
        style: const TextStyle(
          fontFamily: 'monospace',
          fontSize: 13,
          fontWeight: FontWeight.w700,
        ),
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SizedBox(height: 4),
          Text(
            revealed ? value : _masked,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontFamily: 'monospace',
              fontSize: 12.5,
              color: GlassInk.soft,
            ),
          ),
          if (badge.isNotEmpty || check != null || provider != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (provider != null)
                    GlassButton(
                      key: ValueKey('env-verify-$name'),
                      label: t.engineVerify,
                      icon: AppIcons.check,
                      onPressed: () => _verify(name, provider),
                    ),
                  if (check != null)
                    GlassPill(
                      keyCheckLabel(check, t),
                      color: check == KeyCheck.valid
                          ? GlassInk.done
                          : GlassInk.warn,
                    ),
                  if (badge.isNotEmpty)
                    GlassPill(badge, key: ValueKey('env-gh-badge-$name')),
                ],
              ),
            ),
        ],
      ),
      trailing: Wrap(
        children: [
          IconButton(
            key: ValueKey('env-reveal-$name'),
            tooltip: revealed ? t.commonHide : t.commonShow,
            icon: Icon(
              revealed ? AppIcons.visibilityOff : AppIcons.visibilityOn,
              size: 17,
            ),
            onPressed: () => setState(() {
              revealed ? _revealed.remove(name) : _revealed.add(name);
            }),
          ),
          IconButton(
            key: ValueKey('env-copy-$name'),
            tooltip: t.envCopyValue,
            icon: const Icon(AppIcons.copy, size: 17),
            onPressed: value.isEmpty ? null : () => _copy(value),
          ),
          IconButton(
            key: ValueKey('env-edit-$name'),
            tooltip: t.commonEdit,
            icon: const Icon(AppIcons.edit, size: 17),
            onPressed: () => _editDialog(name: name),
          ),
          IconButton(
            key: ValueKey('env-delete-$name'),
            tooltip: t.envRemove,
            icon: const Icon(AppIcons.delete, size: 17),
            onPressed: () => _delete(name),
          ),
        ],
      ),
    );
  }
}

/// The lines of a `.env` pasted in one go. It says how many variables it
/// reads and which ones it would change, before anything changes.
class _EnvPasteDialog extends StatefulWidget {
  const _EnvPasteDialog({required this.already});

  final ProjectEnvFile already;

  @override
  State<_EnvPasteDialog> createState() => _EnvPasteDialogState();
}

class _EnvPasteDialogState extends State<_EnvPasteDialog> {
  final _text = TextEditingController();

  @override
  void initState() {
    super.initState();
    _text.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final read = ProjectEnvFile.parse(_text.text);
    final names = {for (final e in read.entries) e.name};
    final changed = [
      for (final n in names)
        if (widget.already.valueOf(n) case final old?
            when old != read.valueOf(n))
          n,
    ];
    return RoomDialog(
      title: t.envPaste,
      size: RoomDialogSize.compact,
      body: [
        TextField(
          key: const ValueKey('env-paste-field'),
          controller: _text,
          autofocus: true,
          minLines: 6,
          maxLines: 12,
          style: const TextStyle(fontFamily: 'monospace', fontSize: 12.5),
          decoration: const InputDecoration(hintText: 'NOME=valore\nPORT=3000'),
        ),
        Text(t.envPasteFound(names.length)),
        if (changed.isNotEmpty)
          Text(
            t.envPasteChanges(changed.join(', ')),
            style: const TextStyle(color: GlassInk.warn),
          ),
      ],
      cancel: RoomAction(
        key: const ValueKey('env-paste-cancel'),
        label: t.commonCancel,
        onPressed: () => Navigator.of(context).pop(),
      ),
      primary: RoomAction(
        key: const ValueKey('env-paste-ok'),
        label: t.envAdd,
        tone: RoomActionTone.primary,
        onPressed: names.isEmpty ? null : () => Navigator.of(context).pop(read),
      ),
    );
  }
}

/// Adds a variable ([name] null) or changes one. Owns its fields, so they
/// outlive the dialog's closing animation.
class _EnvVarDialog extends StatefulWidget {
  const _EnvVarDialog({
    required this.name,
    required this.value,
    this.suggested = '',
  });

  final String? name;

  /// The name to start from when it is a new one.
  final String suggested;
  final String value;

  @override
  State<_EnvVarDialog> createState() => _EnvVarDialogState();
}

class _EnvVarDialogState extends State<_EnvVarDialog> {
  late final TextEditingController _name = TextEditingController(
    text: widget.name ?? widget.suggested,
  );
  late final TextEditingController _value = TextEditingController(
    text: widget.value,
  );

  @override
  void dispose() {
    _name.dispose();
    _value.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final name = widget.name;
    // A value pasted with its line end (wl-copy < key.txt) is saved without
    // it: NAME="value\n" breaks a Node app's headers (review of cbfefde6,
    // evr4-panel-trailing-break-kept). The breaks inside stay.
    void done() => Navigator.of(context).pop((
      (name ?? _name.text).trim(),
      _value.text.replaceFirst(RegExp(r'[\r\n]+$'), ''),
    ));
    final obscured = name != null && kCloudKeyEnvVars.contains(name);
    return RoomDialog(
      title: name ?? context.l10n.envNewVariable,
      size: RoomDialogSize.compact,
      body: [
        if (name == null)
          TextField(
            key: const ValueKey('env-name-field'),
            controller: _name,
            decoration: InputDecoration(labelText: context.l10n.envName),
          ),
        TextField(
          key: const ValueKey('env-value-field'),
          controller: _value,
          obscureText: obscured,
          // A one-line field drops every line break of a value pasted or
          // edited there, and a private key over several lines is saved
          // broken (review of 055dbb9e, evr3-panel-multiline-single-line-
          // field). Over several lines it keeps them; Enter still confirms.
          // A hidden cloud key is one line, and Flutter hides only those.
          minLines: 1,
          maxLines: obscured ? 1 : 6,
          keyboardType: obscured ? null : TextInputType.multiline,
          textInputAction: TextInputAction.done,
          decoration: InputDecoration(labelText: context.l10n.envValue),
          onSubmitted: (_) => done(),
        ),
      ],
      cancel: RoomAction(
        key: const ValueKey('env-dialog-cancel'),
        label: context.l10n.commonCancel,
        onPressed: () => Navigator.of(context).pop(),
      ),
      primary: RoomAction(
        key: const ValueKey('env-dialog-ok'),
        label: name == null ? context.l10n.envAdd : context.l10n.envChange,
        tone: RoomActionTone.primary,
        onPressed: done,
      ),
    );
  }
}
