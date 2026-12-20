/// «Manda a GitHub…» (spec 2026-11-23-env-github, §6.2): the person picks
/// where (the repository or an environment), how (one variable at a time,
/// or the whole file in one secret) and which variables; the sentence at
/// the bottom says account, repo, level and names, and the button that
/// sends is the confirmation. Sending to GitHub is a publication: no
/// Ctrl+Enter, a click.
library;

import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

import '../../../../core/services/cloud/cloud_provider.dart'
    show kCloudKeyEnvVars;
import '../../../../core/services/cloud/project_env_file.dart';
import '../../../../core/services/github/gh_secrets.dart';
import '../../../../core/services/github/github_env_plan.dart';
import '../../../../core/services/github/github_env_sync_store.dart';
import '../../../../core/theme/app_icons.dart';
import '../../../../core/widgets/dialogs/room_dialog.dart';
import 'env_github_ops.dart';
import 'env_github_section.dart' show githubBadgeIn;

const _small = TextStyle(fontSize: 12);
const _mono = TextStyle(fontFamily: 'monospace', fontSize: 12);

/// Opens the dialog; true when at least one value went to GitHub, however
/// the dialog is closed (the caller reads GitHub again). [snapshot] must be
/// [GithubReach.ready]. [readDisk] reads the `.env` again just before
/// sending: an agent may have changed it since [saved] was read, and the
/// old value must not go (null: unreadable, which stops the send too).
Future<bool> showEnvGithubSendDialog(
  BuildContext context, {
  required EnvGithubOps ops,
  required String projectPath,
  required EnvGithubSnapshot snapshot,
  required ProjectEnvFile saved,
  ProjectEnvFile? Function()? readDisk,
}) async {
  var sent = false;
  final closed = await showRoomDialog<bool>(
    context,
    barrierDismissible: false,
    builder: (_) => _SendDialog(
      ops: ops,
      projectPath: projectPath,
      snapshot: snapshot,
      saved: saved,
      readDisk: readDisk,
      onSent: () => sent = true,
    ),
  );
  return closed == true || sent;
}

class _SendDialog extends StatefulWidget {
  const _SendDialog({
    required this.ops,
    required this.projectPath,
    required this.snapshot,
    required this.saved,
    required this.readDisk,
    required this.onSent,
  });

  final EnvGithubOps ops;
  final String projectPath;
  final EnvGithubSnapshot snapshot;
  final ProjectEnvFile saved;
  final ProjectEnvFile? Function()? readDisk;

  /// Called once a value went: the caller knows even when the dialog is
  /// closed with ✕ or Esc.
  final VoidCallback onSent;

  @override
  State<_SendDialog> createState() => _SendDialogState();
}

class _SendDialogState extends State<_SendDialog> {
  late EnvGithubSnapshot _snap = widget.snapshot;
  late GhEnvLevel _level = widget.snapshot.level;
  List<String> _environments = const [];
  SendMode _mode = SendMode.perName;
  late final TextEditingController _fileName = TextEditingController(
    text: widget.snapshot.sync?.fileSecret ?? kDefaultFileSecret,
  );
  final Set<String> _checked = {};
  final Map<String, SentKind> _kind = {};
  final Map<String, SendOutcome> _results = {};
  bool _reading = false;
  bool _sending = false;
  bool _done = false;

  /// Why nothing went: the `.env` changed on disk under the dialog.
  String? _stale;

  /// The distinct names of the saved `.env`, in file order.
  late final List<String> _names = <String>{
    for (final e in widget.saved.entries) e.name,
  }.toList();

  @override
  void initState() {
    super.initState();
    _preselect();
    _loadEnvironments();
  }

  @override
  void dispose() {
    _fileName.dispose();
    super.dispose();
  }

  Future<void> _loadEnvironments() async {
    final repo = _snap.repo;
    if (repo == null) return;
    final envs = await widget.ops.environments(repo);
    if (mounted) setState(() => _environments = envs);
  }

  Map<String, GithubRowState> get _states => githubStatesFor(
    env: widget.saved,
    secrets: _snap.secrets,
    variables: _snap.variables,
    sync: _snap.sync,
    level: _level,
  );

  /// Why each name cannot go one at a time (null: it can). In a whole file
  /// any name may go: GitHub never reads the names inside it.
  Map<String, String?> get _refusals {
    final taken = <String>{};
    final out = <String, String?>{};
    for (final n in _names) {
      out[n] = _mode == SendMode.wholeFile
          ? null
          : sendRefusal(n, widget.saved.valueOf(n), takenUpper: taken);
      taken.add(n.toUpperCase());
    }
    return out;
  }

  String get _fileSecret => _fileName.text.trim();

  /// What the person had chosen before, as a starting point: the names to
  /// send again, or the names of the file sent last time.
  ///
  /// Only a name this PC sent and that changed since is ticked (spec
  /// §6.2; post-merge review GH-3): a GitHub variable that differs leaves
  /// no record here, and may be CI's own value. A name GitHub has as a
  /// variable starts as a variable, but a cloud engine's key is always a
  /// secret first (review F3).
  void _preselect() {
    _checked.clear();
    _kind.clear();
    final states = _states;
    final refusals = _refusals;
    for (final n in _names) {
      final s = states[n];
      final cloudKey = kCloudKeyEnvVars.contains(n.toUpperCase());
      _kind[n] =
          !cloudKey &&
              (s == GithubRowState.variableSame ||
                  s == GithubRowState.variableDiffers)
          ? SentKind.variable
          : SentKind.secret;
      if (_mode == SendMode.perName &&
          refusals[n] == null &&
          s == GithubRowState.secretStale) {
        _checked.add(n);
      }
    }
    if (_mode == SendMode.wholeFile) {
      final record = _snap.sync?.sent[RepoSync.keyOf(_level, _fileSecret)];
      if (record != null && record.kind == SentKind.file) {
        _checked.addAll(record.names.where(_names.contains));
      }
    }
  }

  List<SendChoice> get _choices {
    final refusals = _refusals;
    return [
      for (final n in _names)
        if (_checked.contains(n) && refusals[n] == null)
          SendChoice(
            n,
            _mode == SendMode.wholeFile ? SentKind.file : _kind[n]!,
          ),
    ];
  }

  /// The names about to go as secrets that GitHub also has as variables:
  /// sending never deletes, so the value stays there in clear (post-merge
  /// review GH-7). Null when there are none.
  List<String>? _leftInClear(List<SendChoice> choices) {
    final variables = {for (final v in _snap.variables) v.name};
    final names = [
      for (final c in choices)
        if (c.kind == SentKind.secret &&
            variables.contains(c.name.toUpperCase()))
          c.name,
    ];
    return names.isEmpty ? null : names;
  }

  String get _content =>
      fileSecretContent(widget.saved, [for (final c in _choices) c.name]);

  String? get _fileProblem {
    if (_mode != SendMode.wholeFile) return null;
    if (!isGithubSecretName(_fileSecret)) {
      return context.l10n.ghBadSecretName;
    }
    if (utf8.encode(fileSecretValue(_content)).length > kGithubValueMaxBytes) {
      return context.l10n.ghOver48kb;
    }
    return null;
  }

  DateTime? get _fileUpdatedAt {
    final upper = _fileSecret.toUpperCase();
    for (final s in _snap.secrets) {
      if (s.name == upper) return s.updatedAt;
    }
    return null;
  }

  bool get _canSend =>
      !_sending &&
      !_reading &&
      _snap.reach == GithubReach.ready &&
      _snap.repo != null &&
      _stale == null &&
      _choices.isNotEmpty &&
      _fileProblem == null;

  Future<void> _changeLevel(GhEnvLevel level) async {
    if (level == _level || _reading) return;
    setState(() {
      _level = level;
      _reading = true;
    });
    final snap = await widget.ops.read(widget.projectPath, level: level);
    // A read for a level no longer chosen would put its states (and its
    // «Sostituisce…») under the level the button names.
    if (!mounted || level != _level) return;
    setState(() {
      _snap = snap;
      _reading = false;
      _preselect();
    });
  }

  void _changeMode(SendMode mode) {
    if (mode == _mode) return;
    setState(() {
      _mode = mode;
      _preselect();
    });
  }

  Future<void> _send() async {
    final repo = _snap.repo!;
    final choices = _choices;
    final readDisk = widget.readDisk;
    if (readDisk != null &&
        readDisk()?.serialize() != widget.saved.serialize()) {
      setState(() => _stale = context.l10n.ghEnvChanged);
      return;
    }
    setState(() => _sending = true);
    if (_mode == SendMode.wholeFile) {
      final names = [for (final c in choices) c.name];
      final out = await widget.ops.send(
        repo,
        _level,
        _fileSecret,
        SentKind.file,
        fileSecretContent(widget.saved, names),
        names: names,
      );
      if (out.ok) widget.onSent();
      if (!mounted) return;
      setState(() => _results[out.name] = out);
    } else {
      for (final c in choices) {
        final out = await widget.ops.send(
          repo,
          _level,
          c.name,
          c.kind,
          widget.saved.valueOf(c.name)!,
        );
        if (out.ok) widget.onSent();
        if (!mounted) return;
        setState(() => _results[c.name] = out);
      }
    }
    widget.ops.rememberChoice(
      repo,
      level: _level,
      fileSecret: _mode == SendMode.wholeFile ? _fileSecret : null,
    );
    setState(() {
      _sending = false;
      _done = true;
    });
  }

  @override
  Widget build(BuildContext context) {
    final choices = _choices;
    final anyVariable = choices.any((c) => c.kind == SentKind.variable);
    return RoomDialog(
      title: context.l10n.ghSendTitle,
      subtitle: _snap.repo,
      icon: AppIcons.upload,
      size: RoomDialogSize.wide,
      // The settings above take room: the list needs height to be read.
      maxHeight: 760,
      ctrlEnter: false,
      locked: _sending,
      // Where, how, and the sentence the button confirms stay in sight;
      // the variables scroll under them.
      top: _done
          ? null
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                _whereRow(),
                const SizedBox(height: 4),
                _modeRow(),
                if (_mode == SendMode.wholeFile) _fileNameField(),
                const SizedBox(height: 8),
                Text(context.l10n.ghSecretsNotReadable, style: _small),
                if (anyVariable)
                  Text(
                    _snap.isPublic == true
                        ? context.l10n.ghPublicVars
                        : context.l10n.ghPrivateVars,
                    style: const TextStyle(color: Colors.amber, fontSize: 12),
                  ),
                if (_leftInClear(choices) case final names?)
                  Text(
                    names.length == 1
                        ? context.l10n.ghLeftOne(names.single)
                        : context.l10n.ghLeftMany(names.join(', ')),
                    key: const ValueKey('env-gh-left-in-clear'),
                    style: const TextStyle(color: Colors.amber, fontSize: 12),
                  ),
                const SizedBox(height: 4),
                Text(
                  describeSend(
                    login: _snap.login,
                    repo: _snap.repo ?? '',
                    level: _level,
                    mode: _mode,
                    choices: choices,
                    fileSecret: _fileSecret,
                    fileSecretUpdatedAt: _fileUpdatedAt,
                  ),
                  key: const ValueKey('env-gh-summary'),
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if (_stale case final why?)
                  Text(
                    why,
                    key: const ValueKey('env-gh-stale'),
                    style: const TextStyle(
                      color: Colors.redAccent,
                      fontSize: 12,
                    ),
                  ),
                if (_fileProblem != null)
                  Text(
                    _fileProblem!,
                    style: const TextStyle(
                      color: Colors.redAccent,
                      fontSize: 12,
                    ),
                  ),
                const SizedBox(height: 4),
              ],
            ),
      body: [
        if (_done)
          ..._resultLines()
        else ...[
          if (_reading)
            Text(context.l10n.ghReading, style: _small)
          else if (_snap.reach != GithubReach.ready)
            Text(
              _snap.error ?? context.l10n.ghUnreadable,
              style: const TextStyle(color: Colors.redAccent, fontSize: 12),
            )
          else
            ..._rows(),
          if (_sending) ..._resultLines(),
        ],
      ],
      cancel: _done
          ? null
          : RoomAction(
              key: const ValueKey('env-gh-cancel'),
              label: context.l10n.commonCancel,
              onPressed: _sending
                  ? null
                  : () => roomClose<bool>(context, false),
            ),
      primary: _done
          ? RoomAction(
              key: const ValueKey('env-gh-go'),
              label: context.l10n.commonClose,
              tone: RoomActionTone.primary,
              onPressed: () =>
                  roomClose<bool>(context, _results.values.any((r) => r.ok)),
            )
          : RoomAction(
              key: const ValueKey('env-gh-go'),
              label: _mode == SendMode.wholeFile
                  ? context.l10n.ghSendN('1')
                  : context.l10n.ghSendN('${choices.length}'),
              icon: AppIcons.upload,
              tone: RoomActionTone.primary,
              why: _canSend ? null : context.l10n.ghChooseWhat,
              onPressed: _canSend ? _send : null,
            ),
    );
  }

  Widget _whereRow() {
    final levels = [
      const GhEnvLevel.repository(),
      for (final e in _environments) GhEnvLevel.environment(e),
      if (_level.environment != null &&
          !_environments.contains(_level.environment))
        _level,
    ];
    return Row(
      children: [
        SizedBox(width: 56, child: Text(context.l10n.ghWhere, style: _small)),
        DropdownButton<String>(
          key: const ValueKey('env-gh-level'),
          value: _level.key,
          onChanged: _sending || _done || _reading
              ? null
              : (key) {
                  if (key != null) _changeLevel(GhEnvLevel.fromKey(key));
                },
          items: [
            for (final l in levels)
              DropdownMenuItem(
                value: l.key,
                child: Text(
                  l.environment == null
                      ? context.l10n.ghRepository
                      : context.l10n.ghEnvironment(l.environment!),
                  style: _small,
                ),
              ),
          ],
        ),
      ],
    );
  }

  Widget _modeRow() => Row(
    children: [
      SizedBox(width: 56, child: Text(context.l10n.ghHow, style: _small)),
      Expanded(
        child: Wrap(
          spacing: 6,
          runSpacing: 4,
          children: [
            ChoiceChip(
              key: const ValueKey('env-gh-mode-per-name'),
              label: Text(context.l10n.ghOneByOne, style: _small),
              selected: _mode == SendMode.perName,
              onSelected: _sending
                  ? null
                  : (_) => _changeMode(SendMode.perName),
            ),
            ChoiceChip(
              key: const ValueKey('env-gh-mode-file'),
              label: Text(context.l10n.ghWholeFile, style: _small),
              selected: _mode == SendMode.wholeFile,
              onSelected: _sending
                  ? null
                  : (_) => _changeMode(SendMode.wholeFile),
            ),
          ],
        ),
      ),
    ],
  );

  Widget _fileNameField() => Padding(
    padding: const EdgeInsets.only(top: 6, left: 56),
    child: SizedBox(
      width: 260,
      child: TextField(
        key: const ValueKey('env-gh-file-name'),
        controller: _fileName,
        style: _mono,
        decoration: InputDecoration(
          labelText: context.l10n.ghSecretName,
          isDense: true,
        ),
        onChanged: (_) => setState(() {}),
      ),
    ),
  );

  List<Widget> _rows() {
    final states = _states;
    final refusals = _refusals;
    final both = alsoVariable(
      secrets: _snap.secrets,
      variables: _snap.variables,
    );
    return [
      for (final n in _names)
        Padding(
          key: ValueKey('env-gh-row-$n'),
          padding: const EdgeInsets.symmetric(vertical: 1),
          child: Row(
            children: [
              // Orca reads labels only (post-merge review F8): the row's
              // menu keeps the checkbox apart, so it carries the name.
              Semantics(
                label: context.l10n.ghSendN(n),
                child: Checkbox(
                  key: ValueKey('env-gh-check-$n'),
                  value: _checked.contains(n) && refusals[n] == null,
                  onChanged: refusals[n] != null || _sending
                      ? null
                      : (v) => setState(() {
                          v == true ? _checked.add(n) : _checked.remove(n);
                        }),
                ),
              ),
              Expanded(
                flex: 3,
                child: Text(n, style: _mono, overflow: TextOverflow.ellipsis),
              ),
              if (_mode == SendMode.perName && refusals[n] == null)
                Semantics(
                  label: context.l10n.ghHowToSend(n),
                  child: DropdownButton<SentKind>(
                    key: ValueKey('env-gh-kind-$n'),
                    value: _kind[n],
                    isDense: true,
                    onChanged: _sending
                        ? null
                        : (k) {
                            if (k != null) setState(() => _kind[n] = k);
                          },
                    items: [
                      DropdownMenuItem(
                        value: SentKind.secret,
                        child: Text(context.l10n.ghSecret, style: _small),
                      ),
                      DropdownMenuItem(
                        value: SentKind.variable,
                        child: Text(context.l10n.ghVariable, style: _small),
                      ),
                    ],
                  ),
                ),
              const SizedBox(width: 8),
              Expanded(
                flex: 4,
                child: Text(
                  refusals[n] ??
                      (states[n] == GithubRowState.absent
                          ? context.l10n.ghNotOnGithub
                          : githubBadgeIn(context.l10n, n, states[n]!, both)),
                  style: refusals[n] != null
                      ? const TextStyle(color: Colors.amber, fontSize: 11)
                      : const TextStyle(fontSize: 11),
                ),
              ),
            ],
          ),
        ),
    ];
  }

  List<Widget> _resultLines() => [
    for (final r in _results.values)
      Text(
        r.ok ? '✓ ${r.name}' : '✗ ${r.name} — ${r.error}',
        key: ValueKey('env-gh-result-${r.name}'),
        style: TextStyle(fontSize: 12, color: r.ok ? null : Colors.redAccent),
      ),
  ];
}
