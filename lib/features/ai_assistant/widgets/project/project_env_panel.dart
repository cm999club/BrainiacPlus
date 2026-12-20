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
import '../../../../core/widgets/dialogs/room_dialog.dart';
import '../../../../core/widgets/service_mark.dart';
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
      widget.githubOps ?? ProcessEnvGithubOps();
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
    _refreshTracked();
    _github.addListener(_onGithub);
    _github.reload();
    _vault.addListener(_onGithub);
    _vault.reload();
  }

  @override
  void dispose() {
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
  Future<void> _editDialog({String? name}) async {
    final result = await showRoomDialog<(String, String)>(
      context,
      builder: (context) => _EnvVarDialog(
        name: name,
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
    return ProjectPanelSaveShortcut(
      enabled: dirty,
      onSave: _save,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ProjectPanelHeader(
            icon: AppIcons.key,
            title: context.l10n.envTitle,
            hint: context.l10n.envHint,
          ),
          if (_tracked)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
              child: Row(
                children: [
                  const Icon(
                    AppIcons.warning,
                    size: 16,
                    color: Colors.redAccent,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      context.l10n.engineEnvInRepo,
                      style: TextStyle(color: Colors.redAccent, fontSize: 12),
                    ),
                  ),
                  TextButton(
                    key: const ValueKey('env-untrack'),
                    onPressed: _untrack,
                    child: Text(context.l10n.engineStopTracking),
                  ),
                ],
              ),
            ),
          if (_leftoverTracked)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
              child: Row(
                children: [
                  const Icon(
                    AppIcons.warning,
                    size: 16,
                    color: Colors.redAccent,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      context.l10n.envLeftover,
                      style: TextStyle(color: Colors.redAccent, fontSize: 12),
                    ),
                  ),
                  TextButton(
                    key: const ValueKey('env-untrack-leftover'),
                    onPressed: _untrackLeftover,
                    child: Text(context.l10n.engineStopTracking),
                  ),
                ],
              ),
            ),
          if (_unreadable)
            Padding(
              padding: EdgeInsets.fromLTRB(12, 4, 12, 4),
              child: Text(
                context.l10n.envUnreadable,
                style: TextStyle(color: Colors.redAccent, fontSize: 12),
              ),
            ),
          if (_linkTarget case final target?)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
              child: Text(
                context.l10n.envIsLink(target),
                style: const TextStyle(color: Colors.redAccent, fontSize: 12),
              ),
            ),
          if (_refusal case final why?)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
              child: Text(
                why,
                style: const TextStyle(color: Colors.redAccent, fontSize: 12),
              ),
            ),
          if (_changedOnDisk)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
              child: Row(
                children: [
                  const Icon(AppIcons.warning, size: 16, color: Colors.amber),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      context.l10n.envChangedOnDisk,
                      style: TextStyle(color: Colors.amber, fontSize: 12),
                    ),
                  ),
                  TextButton(
                    key: const ValueKey('env-reload'),
                    onPressed: _reload,
                    child: Text(context.l10n.envReload),
                  ),
                ],
              ),
            ),
          for (final d in _env.duplicateNames)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
              child: Text(
                context.l10n.envDuplicate(d),
                style: const TextStyle(color: Colors.amber, fontSize: 12),
              ),
            ),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              children: [
                for (final name in names) _row(name, github[name], both),
                const SizedBox(height: 8),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    key: const ValueKey('env-add'),
                    onPressed: _editDialog,
                    icon: const Icon(AppIcons.add, size: 16),
                    label: Text(context.l10n.envAddVariable),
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
                    if (repo != null) _githubOps.openSettings(repo);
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
            ),
          ),
          ProjectPanelSaveBar(
            dirty: dirty,
            justSaved: _justSaved,
            failedFile: _saveFailed ? '.env' : null,
            onSave: _save,
          ),
        ],
      ),
    );
  }

  /// One variable; [github] is where its saved value stands on GitHub,
  /// [both] the names GitHub has as a secret and as a variable.
  Widget _row(String name, GithubRowState? github, Set<String> both) {
    final value = _env.valueOf(name) ?? '';
    final badge = github == null
        ? ''
        : githubBadgeIn(context.l10n, name, github, both);
    final revealed = _revealed.contains(name);
    final provider = _providerOf(name);
    final logo = provider == null ? null : cloudServiceLogo(provider.id);
    final checked = _checks[name];
    final check = checked != null && checked.value == value.trim()
        ? checked.result
        : null;
    return Padding(
      key: ValueKey('env-row-$name'),
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          if (logo != null) ...[
            ServiceMark(logos: [logo], size: 14),
            const SizedBox(width: 6),
          ],
          Text(
            name,
            style: const TextStyle(
              fontFamily: 'monospace',
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              revealed ? value : _masked,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
            ),
          ),
          if (badge.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: Text(
                badge,
                key: ValueKey('env-gh-badge-$name'),
                style: const TextStyle(fontSize: 11),
              ),
            ),
          if (check != null)
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: Text(
                keyCheckLabel(check, context.l10n),
                style: const TextStyle(fontSize: 11),
              ),
            ),
          if (provider != null)
            TextButton(
              key: ValueKey('env-verify-$name'),
              onPressed: () => _verify(name, provider),
              child: Text(context.l10n.engineVerify),
            ),
          IconButton(
            key: ValueKey('env-reveal-$name'),
            tooltip: revealed
                ? context.l10n.commonHide
                : context.l10n.commonShow,
            icon: Icon(
              revealed ? AppIcons.visibilityOff : AppIcons.visibilityOn,
              size: 16,
            ),
            onPressed: () => setState(() {
              revealed ? _revealed.remove(name) : _revealed.add(name);
            }),
          ),
          IconButton(
            key: ValueKey('env-edit-$name'),
            tooltip: context.l10n.commonEdit,
            icon: const Icon(AppIcons.edit, size: 16),
            onPressed: () => _editDialog(name: name),
          ),
          IconButton(
            key: ValueKey('env-delete-$name'),
            tooltip: context.l10n.envRemove,
            icon: const Icon(AppIcons.delete, size: 16),
            onPressed: () => _change(_env.without(name)),
          ),
        ],
      ),
    );
  }
}

/// Adds a variable ([name] null) or changes one. Owns its fields, so they
/// outlive the dialog's closing animation.
class _EnvVarDialog extends StatefulWidget {
  const _EnvVarDialog({required this.name, required this.value});

  final String? name;
  final String value;

  @override
  State<_EnvVarDialog> createState() => _EnvVarDialogState();
}

class _EnvVarDialogState extends State<_EnvVarDialog> {
  late final TextEditingController _name = TextEditingController(
    text: widget.name ?? '',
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
