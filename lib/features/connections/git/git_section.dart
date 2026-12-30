import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/git_hosts/git_host.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/services/service_logo.dart';
import '../../../core/theme/app_icons.dart';
import '../../../core/widgets/glass/glass_kit.dart';
import '../../../core/widgets/service_mark.dart';
import '../git_github_info.dart';
import '../github_connection_card.dart';
import 'git_host_card.dart';
import 'git_host_form.dart';
import 'git_providers.dart';
import 'git_signer_section.dart';
import 'git_ssh_sections.dart';
import 'git_status.dart';

/// «Git, GitHub e GitLab» in Connessioni (spec 2026-12-29-git-connections):
/// three big tiles that say how each one is doing and open it below. Git is
/// what the other two stand on: who signs, the keys, the other servers.
class GitSection extends ConsumerWidget {
  const GitSection({super.key, this.tabs = GitTab.values});

  /// The ones to offer: the first-run wizard leaves Git itself for later.
  final List<GitTab> tabs;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final open = ref.watch(gitTabProvider);
    final tab = tabs.contains(open) ? open : tabs.first;
    return ClipRRect(
      key: const ValueKey('git.section'),
      borderRadius: BorderRadius.circular(14),
      child: GlassPane(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _Overview(tabs: tabs, open: tab),
              const SizedBox(height: 14),
              KeyedSubtree(
                key: ValueKey('git.tab.${tab.name}'),
                child: switch (tab) {
                  GitTab.git => const _GitTabView(),
                  GitTab.github => const GithubConnectionCard(),
                  GitTab.gitlab => const _GitlabTabView(),
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Overview extends ConsumerWidget {
  const _Overview({required this.tabs, required this.open});

  final List<GitTab> tabs;
  final GitTab open;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = context.l10n;
    final tiles = [
      for (final (tab, logo, name, what) in [
        (GitTab.git, ServiceLogo.git, 'Git', t.gitcTileGit),
        (GitTab.github, ServiceLogo.github, 'GitHub', t.gitcTileGithub),
        (GitTab.gitlab, ServiceLogo.gitlab, 'GitLab', t.gitcTileGitlab),
      ])
        if (tabs.contains(tab)) _tile(ref, tab, logo, name, what),
    ];
    return LayoutBuilder(
      builder: (context, box) =>
          box.maxWidth <
              MediaQuery.textScalerOf(context).scale(206.0 * tiles.length)
          ? Column(
              children: [
                for (final (i, tile) in tiles.indexed) ...[
                  if (i > 0) const SizedBox(height: 8),
                  tile,
                ],
              ],
            )
          : IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final (i, tile) in tiles.indexed) ...[
                    if (i > 0) const SizedBox(width: 10),
                    Expanded(child: tile),
                  ],
                ],
              ),
            ),
    );
  }

  Widget _tile(
    WidgetRef ref,
    GitTab tab,
    ServiceLogo logo,
    String name,
    String what,
  ) {
    final (line, tone) = gitTabStatus(ref, tab);
    return GlassTile(
      key: ValueKey('git.pick.${tab.name}'),
      margin: EdgeInsets.zero,
      padding: const EdgeInsets.fromLTRB(14, 14, 12, 14),
      selected: open == tab,
      onTap: () => ref.read(gitTabProvider.notifier).state = tab,
      leading: ServiceMark(logos: [logo], size: 40),
      titleWidget: Text(
        name,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 16,
          fontWeight: FontWeight.w700,
        ),
      ),
      subtitle: what,
      body: Padding(
        padding: const EdgeInsets.only(top: 12),
        child: Row(
          children: [
            Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(color: tone, shape: BoxShape.circle),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                line,
                key: ValueKey('git.state.${tab.name}'),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: tone,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ── Git ─────────────────────────────────────────────────────────────────

class _GitTabView extends StatelessWidget {
  const _GitTabView();

  @override
  Widget build(BuildContext context) => const Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      GitSignerSection(),
      _OtherServers(),
      SshKeysSection(),
      SshPlacesSection(),
    ],
  );
}

/// «Altri server Git»: whatever is neither GitHub nor GitLab.
class _OtherServers extends ConsumerStatefulWidget {
  const _OtherServers();

  @override
  ConsumerState<_OtherServers> createState() => _OtherServersState();
}

class _OtherServersState extends ConsumerState<_OtherServers> {
  bool _adding = false;

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final others = [
      for (final a in ref.watch(gitHostsProvider))
        if (a.kind != GitHostKind.gitlab) a,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        GlassSection(
          key: const ValueKey('git.others'),
          title: t.gitcOthersTitle,
          icon: AppIcons.network,
          count: others.isEmpty ? null : '${others.length}',
          hint: t.gitcOthersHint,
          child: _adding
              ? GitHostForm(
                  onClose: () => setState(() => _adding = false),
                  onDone: (a) {
                    setState(() => _adding = false);
                    // A GitLab found by its address lives in its own tab.
                    if (a.kind == GitHostKind.gitlab) {
                      ref.read(gitTabProvider.notifier).state = GitTab.gitlab;
                    }
                  },
                )
              : Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: GlassButton(
                    key: const ValueKey('git.others.add'),
                    icon: AppIcons.plug,
                    label: t.gitcOthersAdd,
                    onPressed: () => setState(() => _adding = true),
                  ),
                ),
        ),
        for (final a in others)
          GitHostCard(key: ValueKey('card.${a.server.authority}'), account: a),
      ],
    );
  }
}

// ── GitLab ──────────────────────────────────────────────────────────────

class _GitlabTabView extends ConsumerStatefulWidget {
  const _GitlabTabView();

  @override
  ConsumerState<_GitlabTabView> createState() => _GitlabTabViewState();
}

class _GitlabTabViewState extends ConsumerState<_GitlabTabView> {
  bool _adding = false;

  void _done(GitHostAccount a) {
    setState(() => _adding = false);
    if (a.kind != GitHostKind.gitlab) {
      ref.read(gitTabProvider.notifier).state = GitTab.git;
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final mine = [
      for (final a in ref.watch(gitHostsProvider))
        if (a.kind == GitHostKind.gitlab) a,
    ];
    final onGitlabCom = mine.any((a) => a.server == GitServer.gitlabCom);
    if (mine.isEmpty) {
      return GlassSection(
        key: const ValueKey('git.gitlab.first'),
        title: t.gitcGitlabTitle,
        icon: AppIcons.plug,
        hint: t.gitcGitlabHint,
        actions: const [GitInfoButton(GitInfoTopic.gitlab)],
        child: GitHostForm(gitlabCom: true, onDone: _done),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final a in mine)
          GitHostCard(key: ValueKey('card.${a.server.authority}'), account: a),
        GlassSection(
          key: const ValueKey('git.gitlab.more'),
          title: t.gitcGitlabMore,
          icon: AppIcons.add,
          hint: t.gitcGitlabMoreHint,
          actions: const [GitInfoButton(GitInfoTopic.gitlab)],
          child: _adding
              ? GitHostForm(
                  gitlabCom: !onGitlabCom,
                  onDone: _done,
                  onClose: () => setState(() => _adding = false),
                )
              : Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: GlassButton(
                    key: const ValueKey('git.gitlab.add'),
                    icon: AppIcons.plug,
                    label: t.gitcOthersAdd,
                    onPressed: () => setState(() => _adding = true),
                  ),
                ),
        ),
      ],
    );
  }
}
