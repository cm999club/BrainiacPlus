import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// A file of lib that spells `.brainiac` and writes a file must go through
/// `writeBookkeepingFile` (core/services/bookkeeping_io.dart), which never
/// follows a link. The files below write elsewhere or guard themselves;
/// a new writer under `<project>/.brainiac/` is not one of them.
void main() {
  const allowed = <String, String>{
    // ~/.brainiac: the app's own state, not a project folder.
    'lib/core/gateway/gateway_token_file.dart': 'home, own exclusive create',
    'lib/core/services/github/github_app_token.dart':
        'home, own exclusive create in a real folder',
    'lib/core/services/env_vault/env_vault_key_store.dart': 'home',
    'lib/core/services/github/github_env_sync_store.dart': 'home',
    'lib/core/services/cloud/cloud_engine_store.dart': 'home',
    'lib/core/services/cloud/cloud_spend_ledger.dart': 'home',
    'lib/core/browser/browser_choice.dart': 'home',
    'lib/core/app_update/io/app_updater.dart': 'home, ~/.brainiac/updates',
    'lib/features/craft_apps/craft_appimage_cli.dart':
        'home, ~/.brainiac/craft_cli: which AppImage a command line is from',
    'lib/features/craft_apps/craft_window_doors.dart':
        'home, ~/.brainiac/craft_windows.json: which windows take agents',
    'lib/features/ai_assistant/services/project_approvals.dart': 'home',
    'lib/features/ai_assistant/mcp/mcp_oauth.dart':
        'home, own exclusive create in a real folder',
    'lib/core/seo/io/seo_machine.dart':
        '~/.brainiac/seo and ~/ai/compose/seo, own exclusive create',
    'lib/features/ai_assistant/knowledge/knowledge_graph_controller.dart':
        'home',
    'lib/features/ai_assistant/services/browser_tool.dart': 'home, temp+rename',
    'lib/features/workspace3d/data/workspace_store.dart':
        'home, own link checks',
    'lib/core/image_engine/io/image_engine_cache.dart':
        'home, temp+rename, own link checks',
    'lib/core/services/device_link/phone_inbox.dart':
        'home uploads (exclusive create) and <project>/inbox, own link checks',
    'lib/features/ai_assistant/usage/expenses/expense_store.dart':
        'home, own exclusive create in a real folder',
    // Project folder, with their own link checks.
    'lib/core/brand_hub/brand_font_roles.dart': 'refuses links itself',
    'lib/features/dashboard/layout/custom_panels.dart':
        'home through writeGatewayTokenFile; a panel file in the project is '
        'resolved twice and created exclusively',
    // Not under .brainiac of a project.
    'lib/core/services/git/safe_git.dart':
        'the .git file of a thread worktree, only when it is a real file',
    'lib/features/dashboard/board/tiles/custom_panel_tile.dart':
        '~/BrainiacPlus/plancia/.gitignore, only when nothing has that name',
    'lib/features/devices/relay_worker_kit.dart':
        '~/brainiac-relay, refuses links itself',
    'lib/features/ai_assistant/vault/vault_manifest.dart': '.brainiac-vault',
    'lib/features/workspace3d/screens/workspace3d_screen.dart': 'temp share',
    'lib/features/dashboard/providers/project_creation_controller.dart':
        'recipe files; .brainiac goes through the helper',
    'lib/features/dashboard/screens/project_detail_screen.dart':
        'the editor of a file the person opened',
    'lib/features/ai_assistant/artifacts/chat_file_io.dart':
        'the chat panel: a file the person opened and saved, never in '
        '~/.brainiac (isOffLimitsToReaders)',
    'lib/features/ai_assistant/services/agent_tool_executor.dart':
        'the agent write_file, judged by ExecutionPolicy',
  };
  final writes = RegExp(
    r'writeAsStringSync|writeAsString\(|writeAsBytes|openWrite|copySync',
  );
  // The brand kit builds its paths from BrandAssets, never spelling it.
  final brainiac = RegExp(
    r'\.brainiac(?![-_a-zA-Z0-9])|BrandAssets\.(kitRoot|fileIn)',
  );

  test('no lib file writes under .brainiac without the helper', () {
    final offenders = <String>[];
    for (final e in Directory('lib').listSync(recursive: true)) {
      if (e is! File || !e.path.endsWith('.dart')) continue;
      final path = e.path.replaceAll('\\', '/');
      final text = e.readAsStringSync();
      if (!brainiac.hasMatch(text) || !writes.hasMatch(text)) continue;
      if (path == 'lib/core/services/bookkeeping_io.dart') continue;
      if (allowed.containsKey(path)) continue;
      offenders.add(path);
    }
    expect(
      offenders,
      isEmpty,
      reason: 'write through writeBookkeepingFile, or allow with a reason',
    );
  });

  test('no file of lib assigns a test seam of the writers', () {
    final seam = RegExp(r'\bdebug(Bookkeeping|Brand)\w*\s*=[^=]');
    final offenders = <String>[];
    for (final e in Directory('lib').listSync(recursive: true)) {
      if (e is! File || !e.path.endsWith('.dart')) continue;
      if (seam.hasMatch(e.readAsStringSync())) offenders.add(e.path);
    }
    expect(offenders, isEmpty, reason: 'only tests assign the debug… hooks');
  });

  test('the allowlist has no stale entries', () {
    for (final path in allowed.keys) {
      expect(File(path).existsSync(), isTrue, reason: path);
    }
  });
}
