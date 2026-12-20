/// The «GITHUB» section of «Variabili d'ambiente» (spec
/// 2026-11-23-env-github, §6.1 and §6.9): where the project's `.env`
/// stands on GitHub, and the way to send it. A view: the panel holds the
/// state and the actions.
library;

import 'package:material_ui/material_ui.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

import '../../../../core/services/cloud/project_env_file.dart';
import '../../../../core/services/github/github_env_plan.dart';
import '../../../../core/services/github/github_env_sync_store.dart';
import '../../../../core/services/service_logo.dart';
import '../../../../core/theme/app_icons.dart';
import '../../../../core/widgets/service_mark.dart';
import '../../../connections/git_github_info.dart';
import 'env_github_ops.dart';

const _small = TextStyle(fontSize: 12);
const _title = TextStyle(
  fontSize: 11,
  fontWeight: FontWeight.w700,
  letterSpacing: 0.6,
);

/// [githubBadgeOf] in the panel's language.
String githubBadgeIn(
  AppLocalizations t,
  String name,
  GithubRowState state,
  Set<String> both,
) {
  final badge = switch (state) {
    GithubRowState.absent => '',
    GithubRowState.variableSame => t.ghBadgeVarSame,
    GithubRowState.variableDiffers => t.ghBadgeVarDiff,
    GithubRowState.secretCurrent => t.ghBadgeSecretCurrent,
    GithubRowState.secretStale => t.ghBadgeSecretStale,
    GithubRowState.secretChangedOnGithub => t.ghBadgeSecretChanged,
    GithubRowState.secretUnknown => t.ghBadgeSecretUnknown,
  };
  if (badge.isEmpty || !both.contains(name.toUpperCase())) return badge;
  return t.ghAlsoVariable(badge);
}

/// The summary line of the section: how many `.env` names are on GitHub as
/// secrets and as variables, and how many need sending again.
String githubSummary(
  Map<String, GithubRowState> states, [
  AppLocalizations? l10n,
]) {
  final t = l10n ?? italianL10n;
  var secrets = 0;
  var variables = 0;
  var stale = 0;
  for (final s in states.values) {
    switch (s) {
      case GithubRowState.absent:
        break;
      case GithubRowState.variableSame:
        variables++;
      case GithubRowState.variableDiffers:
        variables++;
        stale++;
      case GithubRowState.secretStale:
        secrets++;
        stale++;
      case GithubRowState.secretCurrent ||
          GithubRowState.secretChangedOnGithub ||
          GithubRowState.secretUnknown:
        secrets++;
    }
  }
  if (secrets == 0 && variables == 0) {
    return t.ghNoneOnGithub;
  }
  final parts = [
    if (secrets > 0) t.ghSecretsCount(secrets),
    if (variables > 0) t.ghVariablesCount(variables),
  ];
  return [
    t.ghFromEnv(parts.join(t.ghAnd)),
    if (stale > 0) t.ghToUpdate('$stale'),
  ].join(' · ');
}

String _fileState(GithubRowState s, AppLocalizations t) => switch (s) {
  GithubRowState.secretCurrent => t.ghFileCurrent,
  GithubRowState.secretStale => t.ghFileStale,
  GithubRowState.secretChangedOnGithub => t.ghFileChanged,
  _ => t.ghFileUnknown,
};

class EnvGithubSection extends StatelessWidget {
  const EnvGithubSection({
    super.key,
    required this.snapshot,
    required this.loading,
    required this.saved,
    required this.dirty,
    required this.onSend,
    required this.onRecheck,
    required this.onOpen,
    required this.onInstall,
  });

  final EnvGithubSnapshot? snapshot;
  final bool loading;

  /// The `.env` as it is on disk: what a send would send.
  final ProjectEnvFile saved;

  /// The panel has edits not saved yet: nothing goes until they are.
  final bool dirty;

  final VoidCallback onSend;
  final VoidCallback onRecheck;
  final VoidCallback onOpen;
  final VoidCallback onInstall;

  @override
  Widget build(BuildContext context) {
    final s = snapshot;
    final t = context.l10n;
    return Padding(
      key: const ValueKey('env-gh-section'),
      padding: const EdgeInsets.only(top: 12, bottom: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const ServiceMark(logos: [ServiceLogo.github], size: 16, gap: 8),
              Flexible(
                child: Text(
                  _titleOf(s, t),
                  key: const ValueKey('env-gh-title'),
                  style: _title,
                ),
              ),
              const SizedBox(width: 2),
              const GitInfoButton(GitInfoTopic.envOnGithub, size: 14),
            ],
          ),
          const SizedBox(height: 4),
          if (s == null || loading)
            Text(t.ghReading, style: _small)
          else
            ..._body(s, t),
        ],
      ),
    );
  }

  String _titleOf(EnvGithubSnapshot? s, AppLocalizations t) {
    if (s == null || s.repo == null) return 'GITHUB';
    return [
      'GITHUB',
      s.repo!,
      s.level.environment == null
          ? t.ghLevelRepo
          : t.ghLevelEnv(s.level.environment!),
      if (s.login != null) t.ghAs(s.login!),
    ].join(' · ');
  }

  List<Widget> _body(EnvGithubSnapshot s, AppLocalizations t) {
    switch (s.reach) {
      case GithubReach.ghMissing:
        return [
          Text(s.error ?? t.ghNotInstalled, style: _small),
          TextButton.icon(
            key: const ValueKey('env-gh-install'),
            onPressed: onInstall,
            icon: const Icon(AppIcons.download, size: 16),
            label: Text(t.ghInstallApt),
          ),
        ];
      case GithubReach.notLoggedIn:
        return [
          Text(t.ghNotLinked, style: _small),
          const SelectableText(
            'gh auth login',
            style: TextStyle(fontFamily: 'monospace', fontSize: 12),
          ),
          _recheck(t),
        ];
      case GithubReach.noRepo:
        return [Text(t.ghNotOnGithubProject, style: _small)];
      case GithubReach.failed:
        return [
          Text(
            s.error ?? t.ghUnreadable,
            style: const TextStyle(color: Colors.redAccent, fontSize: 12),
          ),
          _recheck(t),
        ];
      case GithubReach.ready:
        return _ready(s, t);
    }
  }

  List<Widget> _ready(EnvGithubSnapshot s, AppLocalizations t) {
    final states = githubStatesFor(
      env: saved,
      secrets: s.secrets,
      variables: s.variables,
      sync: s.sync,
      level: s.level,
    );
    final files = fileSecretsOf(
      env: saved,
      secrets: s.secrets,
      sync: s.sync,
      level: s.level,
    );
    final fileNames = {
      for (final e in (s.sync?.sent ?? const <String, SentRecord>{}).entries)
        if (e.value.kind == SentKind.file) e.key.split('|').last,
    };
    final only = onlyOnGithub(
      env: saved,
      secrets: s.secrets,
      variables: s.variables,
      exclude: fileNames,
    );
    return [
      Text(githubSummary(states, t), style: _small),
      if (only.isNotEmpty)
        Text(
          t.ghOnlyOnGithub(only.take(2).join(', ')) +
              (only.length > 2 ? t.ghAndOthers('${only.length - 2}') : ''),
          key: const ValueKey('env-gh-only'),
          style: _small,
        ),
      for (final f in files)
        Text(
          t.ghWholeFileRow(
            f.name,
            t.ghVariablesCount(f.count),
            _fileState(f.state, t),
          ),
          key: ValueKey('env-gh-file-${f.name}'),
          style: _small,
        ),
      Wrap(
        spacing: 4,
        children: [
          TextButton.icon(
            key: const ValueKey('env-gh-send'),
            onPressed: dirty ? null : onSend,
            icon: const Icon(AppIcons.upload, size: 16),
            label: Text(t.ghSendButton),
          ),
          _recheck(t),
          TextButton.icon(
            key: const ValueKey('env-gh-open'),
            onPressed: onOpen,
            icon: const Icon(AppIcons.externalLink, size: 16),
            label: Text(t.ghOpenOnGithub),
          ),
        ],
      ),
      if (dirty)
        Text(
          t.ghSaveFirst,
          style: TextStyle(color: Colors.amber, fontSize: 12),
        ),
    ];
  }

  Widget _recheck(AppLocalizations t) => TextButton.icon(
    key: const ValueKey('env-gh-recheck'),
    onPressed: onRecheck,
    icon: const Icon(AppIcons.refresh, size: 16),
    label: Text(t.ghRecheck),
  );
}
