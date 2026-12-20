import 'dart:convert';

import 'package:brainiac_plus/features/craft_apps/craft_context_block.dart';
import 'package:brainiac_plus/features/craft_apps/craft_context_sync.dart';
import 'package:brainiac_plus/features/craft_apps/craft_mcp.dart';
import 'package:brainiac_plus/features/craft_apps/craft_suite.dart';
import 'package:brainiac_plus/features/craft_apps/craft_suite_provider.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'craft_suite_provider_test.dart' show FakeCraftSuiteService;

void main() {
  tearDown(() => CraftContextSnapshot.current = CraftContextSnapshot.empty);

  test(
    'the snapshot follows what is installed and which servers are on',
    () async {
      final photo = craftAppById('photocraft')!;
      final grid = craftAppById('gridcraft')!;
      final settings = const ExtendedAppSettings().copyWith(
        projectRoots: const ['/srv/lavori'],
        mcpServers: [
          craftMcpServer(photo, const ['/srv/lavori']),
          craftMcpServer(grid, const ['/srv/lavori']).copyWith(enabled: false),
        ],
      );
      SharedPreferences.setMockInitialValues({
        'extended_app_settings': jsonEncode(settings.toJson()),
      });
      final service = FakeCraftSuiteService()
        ..installs = const {
          'photocraft': CraftInstall(version: '1.4.0', installation: 'user'),
        };
      final c = ProviderContainer(
        overrides: [craftSuiteServiceProvider.overrideWithValue(service)],
      );
      addTearDown(c.dispose);
      c.read(extendedSettingsProvider);
      await Future<void>.delayed(Duration.zero);
      c.listen(craftContextSnapshotSyncProvider, (_, _) {});
      await c.read(craftSuiteProvider.notifier).refresh();
      await Future<void>.delayed(Duration.zero);

      final snap = CraftContextSnapshot.current;
      expect(snap.installed.keys, ['photocraft']);
      expect(snap.agentServers, {'photocraft'});
      expect(snap.roots, contains('/srv/lavori'));
    },
  );
}
