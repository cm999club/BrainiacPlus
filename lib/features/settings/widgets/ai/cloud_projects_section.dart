/// Impostazioni → Motore → «Progetti con motore cloud» (spec
/// 2026-11-20-cloud-engine-keys, §6.10): which projects use a cloud engine,
/// with the service, the model and the month's spend. Read only: the cloud
/// is turned on per project, from its «Motore AI» panel, and there is no
/// global switch.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../../../core/services/cloud/cloud_errors.dart';
import '../../../../core/services/cloud/cloud_provider.dart';
import '../../../../core/services/service_logo.dart';
import '../../../../core/theme/app_icons.dart';
import '../../../../core/widgets/service_mark.dart';
import '../../../../routes/app_routes.dart';
import '../../../dashboard/widgets/hud/hud_theme.dart';
import '../../providers/cloud_engine_providers.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

class CloudProjectsSection extends ConsumerWidget {
  const CloudProjectsSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final engines = ref.watch(cloudEnginesProvider);
    if (engines.isEmpty) {
      return Text(
        context.l10n.cpNone,
        style: TextStyle(color: Colors.white70, fontSize: 13),
      );
    }
    final now = ref.watch(cloudClockProvider)();
    final paths = engines.keys.toList()
      ..sort((a, b) => p.basename(a).compareTo(p.basename(b)));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final path in paths)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: _row(context, ref, path, now),
          ),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            key: const ValueKey('cloud.openUsage'),
            onPressed: () => Navigator.of(context).pushNamed(AppRoutes.usage),
            icon: const Icon(AppIcons.savings, size: 16),
            label: Text(context.l10n.usOpen),
          ),
        ),
      ],
    );
  }

  Widget _row(BuildContext context, WidgetRef ref, String path, DateTime now) {
    final engine = ref.watch(cloudEnginesProvider)[path]!;
    final provider = CloudProviders.byId(engine.provider);
    final logo = cloudServiceLogo(engine.provider);
    final spent = ref.watch(projectMonthSpendProvider(path));
    return Row(
      children: [
        if (logo != null) ...[
          ServiceMark(logos: [logo], size: 16),
          const SizedBox(width: 8),
        ],
        Text(
          p.basename(path),
          style: const TextStyle(
            color: Colors.white,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            '${provider.label} · ${engine.model}',
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: Colors.white70, fontSize: 12),
          ),
        ),
        if (engine.localNow(now)) ...[
          Text(
            context.l10n.cpLocal,
            style: TextStyle(color: HudTheme.amber, fontSize: 12),
          ),
          const SizedBox(width: 10),
        ],
        Text(
          '${formatUsd(spent)} / ${formatUsd(engine.capUsd)} \$',
          style: const TextStyle(color: Colors.white, fontSize: 12),
        ),
      ],
    );
  }
}
