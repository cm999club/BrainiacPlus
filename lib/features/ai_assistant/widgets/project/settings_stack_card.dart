import 'package:material_ui/material_ui.dart';

import 'package:brainiac_plus/core/l10n/l10n.dart';
import '../../../../core/project_recipes/recipe.dart';
import '../../../../core/services/stack_detector.dart';
import '../../../../core/services/toolchain_probe.dart';
import '../../../../core/theme/app_icons.dart';
import '../../../../core/widgets/glass/glass_kit.dart';

/// The «Stack» card of the Impostazioni panel, read-only: what the project
/// is (type, stack, language, how it runs) and the tools it needs, each with
/// a check — green when this machine has it, red when it does not.
///
/// For a project adopted from its files, «Rileva di nuovo» looks at the
/// folder again, shows what it finds and puts it in the form (the panel
/// does): it writes nothing until «Salva».
class SettingsStackCard extends StatelessWidget {
  /// The labels shown, already in Italian.
  final String type;
  final String stack;
  final String kind;
  final String shape;

  final List<ToolReq> requires;

  /// What the probe said, by tool id; a tool not in it is still being asked.
  final Map<String, ToolCheck> checks;

  /// «Rileva di nuovo»; the button is there only when this is.
  final VoidCallback? onRedetect;

  /// «Rileva di nuovo» was pressed: [found] is what it saw, null for nothing.
  final bool redetected;
  final DetectedStack? found;

  const SettingsStackCard({
    super.key,
    required this.type,
    required this.stack,
    required this.kind,
    required this.shape,
    this.requires = const [],
    this.checks = const {},
    this.onRedetect,
    this.redetected = false,
    this.found,
  });

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    return GlassSection(
      title: t.setStack,
      icon: AppIcons.layoutGrid,
      hint: t.setStackHint,
      actions: [
        if (onRedetect != null)
          TextButton.icon(
            key: const Key('stack-redetect'),
            onPressed: onRedetect,
            icon: const Icon(AppIcons.refresh, size: 15),
            label: Text(t.setDetectAgain),
          ),
      ],
      child: KeyedSubtree(
        key: const Key('settings-stack'),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _row(t.stkType, type, const Key('stack-type')),
            _row(t.setStack, stack, const Key('stack-stack')),
            _row(t.stkLanguage, kind, const Key('stack-kind')),
            _row(t.stkStartsAs, shape, const Key('stack-shape')),
            if (requires.isNotEmpty) ...[
              const SizedBox(height: 6),
              _Label(t.setRequires),
              for (final r in requires) _ToolRow(req: r, check: checks[r.tool]),
            ],
            if (redetected) _Redetected(found: found),
          ],
        ),
      ),
    );
  }

  Widget _row(String label, String value, Key key) => Padding(
    padding: const EdgeInsets.only(bottom: 3),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(width: 96, child: _Label(label)),
        Expanded(
          child: Text(
            value,
            key: key,
            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
          ),
        ),
      ],
    ),
  );
}

class _Label extends StatelessWidget {
  final String text;

  const _Label(this.text);

  @override
  Widget build(BuildContext context) =>
      Text(text, style: TextStyle(color: GlassInk.soft, fontSize: 12));
}

/// One tool the project needs: the check, its name with the version asked
/// for, and — when it is not right — why.
class _ToolRow extends StatelessWidget {
  final ToolReq req;
  final ToolCheck? check;

  const _ToolRow({required this.req, required this.check});

  @override
  Widget build(BuildContext context) {
    final c = check;
    final id = req.tool;
    final Widget icon;
    String? detail;
    if (c == null) {
      icon = Icon(
        AppIcons.hourglass,
        key: Key('tool-$id-wait'),
        size: 14,
        color: GlassInk.soft,
      );
    } else if (c.state == ToolState.ok) {
      icon = Icon(
        AppIcons.checkCircle,
        key: Key('tool-$id-ok'),
        size: 14,
        color: GlassInk.done,
      );
      detail = c.found;
    } else {
      final old = c.state == ToolState.tooOld;
      icon = Icon(
        AppIcons.xCircle,
        key: Key(old ? 'tool-$id-old' : 'tool-$id-missing'),
        size: 14,
        color: GlassInk.danger,
      );
      detail = old
          ? context.l10n.setToolOld(c.found ?? '', c.need ?? '')
          : '${context.l10n.setToolMissing}'
                '${c.installHint.isEmpty ? '' : ' — ${c.installHint}'}';
    }
    return Padding(
      key: Key('tool-$id'),
      padding: const EdgeInsets.only(top: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(padding: const EdgeInsets.only(top: 1), child: icon),
          const SizedBox(width: 6),
          Text(
            req.min == null ? id : '$id ≥ ${req.min}',
            style: const TextStyle(fontSize: 13, fontFamily: 'monospace'),
          ),
          if (detail != null) ...[
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                detail,
                style: TextStyle(
                  fontSize: 12,
                  color: c?.state == ToolState.ok
                      ? GlassInk.soft
                      : GlassInk.danger,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// What «Rileva di nuovo» saw in the folder, with the commands it put in the
/// form.
class _Redetected extends StatelessWidget {
  final DetectedStack? found;

  const _Redetected({required this.found});

  @override
  Widget build(BuildContext context) {
    final s = found;
    return Container(
      key: const Key('stack-redetected'),
      width: double.infinity,
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: GlassInk.going.withValues(alpha: 0.13),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: GlassInk.going.withValues(alpha: 0.4)),
      ),
      child: s == null
          ? Text(context.l10n.setNoStack, style: TextStyle(fontSize: 12))
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  context.l10n.setDetectedNow(s.title),
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                for (final (label, cmd) in [
                  (context.l10n.cmdRun, s.run),
                  (context.l10n.cmdBuild, s.build),
                  (context.l10n.cmdTest, s.test),
                  (context.l10n.cmdVerify, s.verify),
                  (context.l10n.cmdClean, s.clean),
                ])
                  if (cmd != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(
                        '$label: $cmd',
                        style: TextStyle(
                          fontSize: 12,
                          fontFamily: 'monospace',
                          color: GlassInk.soft,
                        ),
                      ),
                    ),
                Padding(
                  padding: EdgeInsets.only(top: 4),
                  child: Text(
                    context.l10n.setPutInForm,
                    style: TextStyle(fontSize: 12, color: GlassInk.soft),
                  ),
                ),
              ],
            ),
    );
  }
}
