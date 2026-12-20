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
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ProjectPanelHeader(
          icon: AppIcons.shieldCheck,
          title: context.l10n.sbxTitle,
          hint: state is! SandboxReady
              ? '~/.brainiac/agent_sandbox.json'
              : _docker
              ? context.l10n.sbxOnDocker
              : context.l10n.sbxOn,
        ),
        if (state is SandboxReady)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
            child: Text(
              key: const ValueKey('sandbox-landlock'),
              state.landlockAbi > 0
                  ? context.l10n.sbxLandlockOn(state.landlockAbi)
                  : context.l10n.sbxLandlockOff,
              style: TextStyle(
                color: state.landlockAbi > 0 ? Colors.white70 : Colors.amber,
                fontSize: 12,
              ),
            ),
          ),
        if (state is SandboxUnavailable)
          Padding(
            padding: EdgeInsets.fromLTRB(12, 0, 12, 8),
            child: Text(
              key: ValueKey('sandbox-unavailable'),
              context.l10n.sbxNoSandbox,
              style: TextStyle(color: Colors.amber, fontSize: 12),
            ),
          ),
        if (state is SandboxRefusing)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
            child: Text(
              key: const ValueKey('sandbox-refusing'),
              context.l10n.sbxRefusing(state.reason),
              style: const TextStyle(color: Colors.redAccent, fontSize: 12),
            ),
          ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: SwitchListTile(
            key: const ValueKey('sandbox-docker'),
            contentPadding: EdgeInsets.zero,
            title: Text(context.l10n.sbxDockerSwitch),
            value: _docker,
            onChanged: _set,
          ),
        ),
        Padding(
          padding: EdgeInsets.fromLTRB(12, 0, 12, 8),
          child: Text(
            key: ValueKey('sandbox-docker-warning'),
            context.l10n.sbxDockerWarning,
            style: TextStyle(color: Colors.amber, fontSize: 12),
          ),
        ),
        if (_failed)
          Padding(
            padding: EdgeInsets.fromLTRB(12, 0, 12, 8),
            child: Text(
              context.l10n.sbxWriteFailed,
              style: TextStyle(color: Colors.redAccent, fontSize: 12),
            ),
          ),
      ],
    );
  }
}
