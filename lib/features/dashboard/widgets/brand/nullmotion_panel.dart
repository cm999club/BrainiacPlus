import 'package:material_ui/material_ui.dart';

import '../../../../core/platform/system_open.dart';
import '../../../../core/services/nullmotion/nullmotion_service.dart';
import '../../../../core/services/nullmotion/nullmotion_setup.dart';
import '../../../../core/theme/app_icons.dart';
import '../../../../core/widgets/glass/glass_kit.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// Il pannello di NullMotion nell'hub del brand (piano 2026-11-15, uso b): dice
/// cosa manca, avvia lo strumento in loopback e lo apre nel browser. Non
/// installa nulla e non scarica nulla.
class NullMotionPanel extends StatefulWidget {
  final NullMotionService service;

  const NullMotionPanel({super.key, required this.service});

  @override
  State<NullMotionPanel> createState() => _NullMotionPanelState();
}

class _NullMotionPanelState extends State<NullMotionPanel> {
  @override
  void initState() {
    super.initState();
    _gaps = widget.service.missing();
  }

  late final Future<List<String>> _gaps;
  NullMotionRunning? _running;
  List<String> _refused = const [];

  Future<void> _start() async {
    final result = await widget.service.start();
    if (!mounted) return;
    setState(() {
      if (result is NullMotionRunning) {
        _running = result;
        _refused = const [];
      } else if (result is NullMotionRefused) {
        _refused = result.reasons;
      }
    });
  }

  void _stop() {
    _running?.process?.kill();
    setState(() => _running = null);
  }

  @override
  Widget build(BuildContext context) {
    return GlassSection(
      title: 'NullMotion',
      icon: AppIcons.fileVideo,
      hint: context.l10n.bpVideoHint,
      child: FutureBuilder<List<String>>(
        future: _gaps,
        builder: (context, snap) {
          if (!snap.hasData) {
            return const LinearProgressIndicator(minHeight: 2);
          }
          final gaps = snap.data!;
          final running = _running;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (running != null) ...[
                Text(
                  context.l10n.nmRunning('${running.url}'),
                  style: const TextStyle(color: Colors.white, fontSize: 13),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  children: [
                    FilledButton(
                      onPressed: () => openWithSystem(running.url.toString()),
                      child: Text(context.l10n.nmOpenBrowser),
                    ),
                    OutlinedButton(
                      onPressed: _stop,
                      child: Text(context.l10n.commonStop),
                    ),
                  ],
                ),
              ] else if (gaps.isNotEmpty) ...[
                Text(
                  context.l10n.nmMissing,
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.7),
                    fontSize: 13,
                  ),
                ),
                for (final g in gaps)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      '• $g',
                      style: const TextStyle(color: Colors.white, fontSize: 13),
                    ),
                  ),
              ] else
                FilledButton(
                  onPressed: _start,
                  child: Text(context.l10n.nmStart),
                ),
              for (final r in _refused)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                    r,
                    style: const TextStyle(color: Colors.white, fontSize: 12),
                  ),
                ),
              const SizedBox(height: 10),
              Text(
                NullMotionSetup.browserNote,
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.6),
                  fontSize: 12,
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}
