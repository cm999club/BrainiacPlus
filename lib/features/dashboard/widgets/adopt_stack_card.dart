import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/graph/source_changes_provider.dart';
import '../../../core/services/port_allocator.dart';
import '../../../core/services/project_kind.dart';
import '../../../core/services/project_manifest.dart';
import '../../../core/services/stack_detector.dart';
import '../../../core/theme/app_icons.dart';
import '../controllers/project_run_controller.dart';
import '../providers/project_creation_controller.dart';
import '../services/project_runner.dart';
import 'first_steps_card.dart' show openUrlProvider;
import 'hud/hud_theme.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// The port an adopted server project keeps: the one it already ran on
/// (stablePortFor) when it can still be bound, else the allocator's next.
final adoptPortProvider = Provider<Future<int?> Function(String projectPath)>(
  (ref) => (path) async {
    // Read at call time: the ports other manifests claim, as creation sees them.
    final used = ref.read(portsClaimedByOthersProvider(path));
    final preferred = stablePortFor(path, claimed: used);
    if (await canBindLoopback(preferred)) {
      return preferred;
    }
    return const PortAllocator().pick(used: used);
  },
);

/// The stack to offer an existing project that has no manifest, or null when
/// there is nothing to offer: it already has one, nothing is recognised, or
/// it is Flutter, which keeps its own device-aware commands. [detect] reads
/// the folder; tests and the Impostazioni panel pass their own.
DetectedStack? adoptableStack(
  String projectPath, {
  DetectedStack? Function(String projectPath) detect = detectStack,
}) {
  if (ProjectManifest.load(projectPath) != null) return null;
  final stack = detect(projectPath);
  // Flutter ha già i suoi comandi consapevoli del dispositivo.
  if (stack == null || stack.kind == ProjectKind.flutter) return null;
  return stack;
}

/// Writes the manifest of an existing project from its detected [stack]
/// («Usa questi comandi»), with [port] fixed in it, and returns it. Throws
/// when the folder cannot be written.
ProjectManifest adoptStack(
  String projectPath,
  DetectedStack stack, {
  int? port,
}) => ProjectManifest.fromStack(stack, port: port)..save(projectPath);

/// «Riconosciuto: Next.js · pnpm» — for an existing project without a
/// manifest, what the app recognised and the commands it uses, with «Usa
/// questi comandi» to write them into `.brainiac/project.json`.
///
/// The commands already work without it (ProjectRunner falls back to the
/// detected stack); adopting fixes a probed port, puts the commands in a
/// file the user and the agent can read and change, and makes the project
/// behave like one the wizard created.
class AdoptStackCard extends ConsumerStatefulWidget {
  final String projectPath;

  /// Called once the manifest is written, so the screen reads again what it
  /// keeps of it (the Kit card's run line, the toolchain, «Primi passi»).
  final VoidCallback? onAdopted;

  const AdoptStackCard({super.key, required this.projectPath, this.onAdopted});

  @override
  ConsumerState<AdoptStackCard> createState() => _AdoptStackCardState();
}

class _AdoptStackCardState extends ConsumerState<AdoptStackCard> {
  late DetectedStack? _stack = _offer();
  bool _busy = false;

  DetectedStack? _offer() => adoptableStack(widget.projectPath);

  Future<void> _adopt(DetectedStack stack) async {
    setState(() => _busy = true);
    final port = stack.needsPort
        ? await ref.read(adoptPortProvider)(widget.projectPath)
        : null;
    if (!mounted) return;
    adoptStack(widget.projectPath, stack, port: port);
    // Whoever shows project.json (an open Impostazioni panel, the code map)
    // reads it again, as after «Primi passi».
    ref
        .read(sourceChangesProvider)
        .wroteFile(ProjectManifest.fileFor(widget.projectPath).path);
    setState(() {
      _busy = false;
      _stack = null;
    });
    widget.onAdopted?.call();
  }

  @override
  Widget build(BuildContext context) {
    final stack = _stack;
    if (stack == null) return const SizedBox.shrink();
    final port = stack.needsPort
        ? stablePortFor(
            widget.projectPath,
            claimed: ref.watch(
              portsClaimedByOthersProvider(widget.projectPath),
            ),
          )
        : null;
    final run = fillPort(stack.run, port);
    final verify = stack.verify;

    return Container(
      key: const ValueKey('adoptStack'),
      margin: const EdgeInsets.fromLTRB(16, 4, 16, 4),
      padding: const EdgeInsets.fromLTRB(14, 2, 2, 2),
      decoration: BoxDecoration(
        color: HudTheme.violet.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: HudTheme.violet.withValues(alpha: 0.4)),
      ),
      // Una riga sola, che scorre di lato: come «Primi passi», non ruba
      // altezza allo spazio di lavoro.
      child: Row(
        children: [
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  Icon(AppIcons.check, size: 16, color: HudTheme.violet),
                  const SizedBox(width: 8),
                  Text(
                    context.l10n.adRecognized(stack.title),
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  if (run != null) ...[
                    const SizedBox(width: 16),
                    _command(context.l10n.adRun, run),
                  ],
                  if (verify != null) ...[
                    const SizedBox(width: 16),
                    _command(context.l10n.adVerify, verify),
                  ],
                  const SizedBox(width: 12),
                ],
              ),
            ),
          ),
          // Fuori dalla riga che scorre: con comandi lunghi l'azione finiva
          // oltre il bordo, invisibile.
          TextButton(
            onPressed: _busy ? null : () => _adopt(stack),
            child: Text(_busy ? context.l10n.adSaving : context.l10n.adUse),
          ),
          IconButton(
            tooltip: context.l10n.adNotNow,
            icon: const Icon(Icons.close, size: 16, color: Colors.white70),
            onPressed: () => setState(() => _stack = null),
          ),
        ],
      ),
    );
  }

  Widget _command(String label, String command) => Text.rich(
    TextSpan(
      children: [
        TextSpan(
          text: '$label: ',
          style: TextStyle(color: Colors.white.withValues(alpha: 0.7)),
        ),
        TextSpan(
          text: command,
          style: const TextStyle(
            color: Colors.white,
            fontFamily: 'monospace',
            fontSize: 12,
          ),
        ),
      ],
    ),
  );
}

/// «Apri nel browser» while a server project runs — with or without a
/// manifest. It lived only in «Primi passi»: once that card was dismissed,
/// a running server had no way to be opened from the app.
class OpenServerButton extends ConsumerWidget {
  final String projectPath;

  const OpenServerButton({super.key, required this.projectPath});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final running = ref.watch(
      projectRunProvider(projectPath).select((r) => r.running),
    );
    final url = running ? ProjectRunner.serverUrlFor(projectPath) : null;
    if (url == null) return const SizedBox.shrink();
    return Tooltip(
      message: url,
      child: OutlinedButton.icon(
        style: OutlinedButton.styleFrom(
          foregroundColor: Colors.white,
          side: BorderSide(color: HudTheme.accent.withValues(alpha: 0.5)),
          visualDensity: VisualDensity.compact,
        ),
        onPressed: () => ref.read(openUrlProvider)(url),
        icon: const Icon(Icons.open_in_browser, size: 16),
        label: const Text('Apri nel browser', style: TextStyle(fontSize: 12)),
      ),
    );
  }
}
