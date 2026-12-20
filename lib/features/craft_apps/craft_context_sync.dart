import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../dashboard/controllers/projects_provider.dart'
    show effectiveProjectRoots;
import '../settings/providers/extended_settings_provider.dart';
import 'craft_context_block.dart';
import 'craft_mcp.dart';
import 'craft_suite_provider.dart';
import 'package:brainiac_plus/core/platform/user_home.dart';

/// Tiene [CraftContextSnapshot.current] allineato a cosa è installato
/// ([craftSuiteProvider]), a quali server della suite sono accesi e alle
/// cartelle che vedono: così il contesto del progetto, che è sincrono e
/// senza provider, dice all'agente lo stato vero delle app collegate.
///
/// Vive finché qualcuno la guarda: la shell della dashboard, come
/// [craftMcpRootsSyncProvider].
final craftContextSnapshotSyncProvider = Provider<void>((ref) {
  final installed = ref.watch(craftSuiteProvider.select((s) => s.installed));
  // Finché flatpak non è stato letto (o l'ultima lettura è fallita) la
  // lista è vuota o vecchia: «non installata» sarebbe falso.
  final known = ref.watch(
    craftSuiteProvider.select((s) => s.loaded && s.error == null),
  );
  final settings = ref.watch(extendedSettingsProvider);
  CraftContextSnapshot.current = CraftContextSnapshot(
    known: known,
    installed: installed,
    agentServers: {
      for (final s in settings.mcpServers)
        if (s.enabled && isCraftServer(s)) s.name,
    },
    roots: effectiveProjectRoots(
      home: userHomeDir() ?? Directory.current.path,
      extra: settings.projectRoots,
    ),
  );
});
