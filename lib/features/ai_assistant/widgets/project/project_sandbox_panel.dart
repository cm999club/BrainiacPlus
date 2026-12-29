/// «Sandbox dei comandi» of a project (Task B1c): the agent's `run` commands
/// start in a bubblewrap sandbox that hides the token folders, the session
/// bus and the container sockets. Here the person decides, per project,
/// whether Docker stays reachable. The choice goes to
/// `~/.brainiac/agent_sandbox.json` (`AgentSandboxStore`), written only from
/// here, at once: a switch has no draft.
library;

import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/theme/app_icons.dart';
import '../../providers/agent_sandbox_provider.dart';
import '../../services/run_sandbox.dart';
import '../../../../core/widgets/glass/glass_kit.dart';
import 'panel_chrome.dart';

class ProjectSandboxPanel extends ConsumerStatefulWidget {
  const ProjectSandboxPanel({super.key, required this.projectPath});

  final String projectPath;

  @override
  ConsumerState<ProjectSandboxPanel> createState() =>
      _ProjectSandboxPanelState();
}

class _ProjectSandboxPanelState extends ConsumerState<ProjectSandboxPanel> {
  late bool _docker;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _docker = ref
        .read(agentSandboxStoreProvider)
        .dockerAllowed(widget.projectPath);
  }

  Future<void> _set(bool value) async {
    final ok = await ref
        .read(agentSandboxStoreProvider)
        .setDockerAllowed(widget.projectPath, value);
    if (!mounted) return;
    setState(() {
      _failed = !ok;
      if (ok) _docker = value;
    });
  }

  @override
  Widget build(BuildContext context) {
    // Loading shows nothing; an error means we cannot vouch for the sandbox.
    final readyState = ref.watch(runSandboxReadyProvider(widget.projectPath));
    final state = readyState.hasError
        ? const SandboxUnavailable()
        : readyState.asData?.value;
    final t = context.l10n;
    return GlassPane(
      child: ProjectPanelBody(
        top: [
          ProjectPanelHeader(
            icon: AppIcons.shieldCheck,
            title: t.sbxTitle,
            hint: state is! SandboxReady
                ? '~/.brainiac/agent_sandbox.json'
                : _docker
                ? t.sbxOnDocker
                : t.sbxOn,
          ),
          if (state case SandboxReady(:final landlockAbi))
            GlassNotice(
              key: const ValueKey('sandbox-landlock'),
              icon: AppIcons.shieldCheck,
              color: landlockAbi > 0 ? GlassInk.done : GlassInk.warn,
              text: landlockAbi > 0
                  ? t.sbxLandlockOn(landlockAbi)
                  : t.sbxLandlockOff,
            ),
          if (state is SandboxUnavailable)
            GlassNotice(
              key: const ValueKey('sandbox-unavailable'),
              text: t.sbxNoSandbox,
            ),
          if (state case SandboxRefusing(:final reason))
            GlassNotice(
              key: const ValueKey('sandbox-refusing'),
              color: GlassInk.danger,
              text: t.sbxRefusing(reason),
            ),
          if (_failed)
            GlassNotice(color: GlassInk.danger, text: t.sbxWriteFailed),
        ],
        content: [
          GlassSection(
            title: 'Docker',
            icon: AppIcons.packageSearch,
            tone: _docker ? GlassInk.warn : null,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SwitchListTile(
                  key: const ValueKey('sandbox-docker'),
                  contentPadding: EdgeInsets.zero,
                  title: Text(t.sbxDockerSwitch),
                  value: _docker,
                  onChanged: _set,
                ),
                Text(
                  key: const ValueKey('sandbox-docker-warning'),
                  t.sbxDockerWarning,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
