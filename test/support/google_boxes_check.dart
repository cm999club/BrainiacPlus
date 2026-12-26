import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/google/google_workspace.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:brainiac_plus/core/theme/app_theme.dart';
import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_launch_path.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_tool_call.dart';
import 'package:brainiac_plus/features/ai_assistant/models/tool_outcome.dart';
import 'package:brainiac_plus/features/connections/github_app_login.dart';
import 'package:brainiac_plus/features/connections/google/results/google_tool_presenter.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// Every recorded answer of the suite drawn as a box, and Meet opened from
/// the one of the calendar, on the machine that runs the test.
Future<void> checkGoogleBoxes(WidgetTester tester) async {
  final answers =
      jsonDecode(
            File(
              'test/features/connections/google/results/suite_answers.json',
            ).readAsStringSync(),
          )
          as Map<String, dynamic>;
  const presenter = GoogleToolPresenter();
  final opened = <Uri>[];
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(420, 900);
  addTearDown(tester.view.reset);
  var boxes = 0;
  for (final MapEntry(:key, :value) in answers.entries) {
    final parts = key.split('.');
    final outcome = ToolOutcome(
      tool: ToolType.mcp,
      ok: true,
      server: kGoogleMcpServerName,
      name: parts.first,
      args: {if (parts.first.startsWith('manage_')) 'action': parts.last},
      output: value as String,
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          githubOpenUrlProvider.overrideWithValue((url) async {
            opened.add(url);
            return true;
          }),
        ],
        child: MaterialApp(
          theme: AppTheme.darkTheme,
          locale: const Locale('it'),
          localizationsDelegates: const [
            AppLocalizations.delegate,
            ...GlobalMaterialLocalizations.delegates,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: SingleChildScrollView(
              child: Builder(
                builder: (context) {
                  final card = presenter.card(context, outcome);
                  if (card != null) boxes++;
                  return card ?? const SizedBox();
                },
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(tester.takeException(), isNull, reason: key);
    if (key == 'get_events') {
      await tester.tap(find.text('Entra in Meet'));
      expect(opened.single.host, 'meet.google.com');
    }
  }
  // All but the two that have nothing to show.
  expect(boxes, greaterThanOrEqualTo(answers.length - 2));
}

/// `uvx` found in a real folder with the name this system gives it.
void checkFindUvx(Directory dir) {
  final name = Platform.isWindows ? 'uvx.exe' : 'uvx';
  final env = {
    Platform.isWindows ? 'Path' : 'PATH': dir.path,
    Platform.isWindows ? 'USERPROFILE' : 'HOME': '${dir.path}-nobody',
  };
  // Of the real folders only ours counts: the machine may have its own uv.
  bool here(String p) => p.startsWith(dir.path) && File(p).existsSync();
  expect(findMcpCommand('uvx', env: env, isExecutable: here), isFalse);
  File('${dir.path}${Platform.pathSeparator}$name').writeAsStringSync('');
  expect(findMcpCommand('uvx', env: env, isExecutable: here), isTrue);
}
