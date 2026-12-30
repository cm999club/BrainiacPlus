import 'dart:async';
import 'dart:io';

import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_client.dart';
import 'package:brainiac_plus/features/ai_assistant/tool_activity/tool_watch.dart';
import 'package:brainiac_plus/features/craft_apps/craft_appimage_cli.dart';
import 'package:brainiac_plus/features/craft_apps/craft_mcp.dart';
import 'package:brainiac_plus/features/craft_apps/craft_suite.dart';
import 'package:brainiac_plus/features/craft_apps/craft_window_link.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

/// The real Craft apps, in their real windows, on a screen nobody sees and
/// with a home thrown away at the end: the person's settings stay out.
///
///   Xvfb :190 -screen 0 1440x900x24 &
///   env -u WAYLAND_DISPLAY DISPLAY=:190 CRAFT_WINDOW_DISPLAY=:190 \
///     CRAFT_WINDOW_LIVE=vectorcraft,figcraft \
///     CRAFT_WINDOW_PROJECT=/a/project flutter test \
///     test/live/craft_window_live_check_test.dart
///
/// `CRAFT_WINDOW_PNG=/a/folder` keeps the picture the agent's card would show.
void main() {
  final env = Platform.environment;
  final ids = (env['CRAFT_WINDOW_LIVE'] ?? '').split(',');
  final display = env['CRAFT_WINDOW_DISPLAY'];
  final project = env['CRAFT_WINDOW_PROJECT'];
  final skip =
      ids.first.isEmpty ||
          display == null ||
          project == null ||
          // Else a window could open on the person's own screen.
          env.containsKey('WAYLAND_DISPLAY') ||
          env['DISPLAY'] != display
      ? 'needs CRAFT_WINDOW_LIVE, CRAFT_WINDOW_DISPLAY, CRAFT_WINDOW_PROJECT'
      : false;

  for (final id in ids.where((id) => id.isNotEmpty)) {
    test(
      '$id: the agent works in the open window',
      () async {
        final home = Directory.systemTemp.createTempSync('craft_live_$id');
        final app = craftAppById(id)!;
        final started = <Process>[];
        McpClient? client;
        final here = {
          'HOME': home.path,
          'DISPLAY': display!,
          'XDG_CONFIG_HOME': '${home.path}/.config',
          'XDG_DATA_HOME': '${home.path}/.local/share',
          'FLATPAK_USER_DIR': '${env['HOME']}/.local/share/flatpak',
        };
        try {
          final image = Directory(p.join(env['HOME']!, 'Applications'))
              .listSync()
              .map((f) => f.path)
              .where((f) => p.basename(f).startsWith('$id-'))
              .firstOrNull;
          final launch = image == null
              ? const CraftLaunch.flatpak()
              : await CraftAppImageCli(home: home.path).prepare(
                  app,
                  CraftInstall(
                    version: '',
                    installation: 'user',
                    kind: CraftInstallKind.appImage,
                    path: image,
                  ),
                );
          final config = craftMcpServer(app, [project!], launch: launch);
          final closed = await craftWindowAccess(config, home: home.path);
          expect(closed!.allowed, isFalse);
          await letAgentsUseWindow(
            config,
            closed.folder,
            home: home.path,
            running: () async => {},
          );
          expect(
            (await craftWindowAccess(config, home: home.path))!.allowed,
            isTrue,
          );
          final moved = await craftAtWindow(
            config,
            home: home.path,
            running: () async => {},
            open: (command, token) async {
              final window = await Process.start(
                command.first,
                [
                  for (final arg in command.sublist(1)) ...[
                    arg,
                    // Never on the person's own screen.
                    if (arg == 'run') ...['--socket=x11', '--nosocket=wayland'],
                  ],
                ],
                environment: {...here, ...token},
              );
              window.stdout.drain<void>().ignore();
              window.stderr
                  .transform(const SystemEncoding().decoder)
                  .forEach(printOnFailure)
                  .ignore();
              unawaited(
                window.exitCode.then(
                  (code) => printOnFailure('window ended: $code'),
                ),
              );
              started.add(window);
            },
          );
          expect(started, hasLength(1), reason: 'the window was opened');
          await Future<void>.delayed(const Duration(seconds: 4));
          final inside = moved.copyWith(env: {...here, ...moved.env});
          client = McpClient(
            config: inside,
            transport: await StdioMcpTransport.spawn(inside),
            timeout: const Duration(seconds: 40),
          );
          await client.connect();
          // A call that reads: with it the connection to the window is there.
          final names = client.tools.map((t) => t.name).toSet();
          printOnFailure('tools: $names');
          // PhotoCraft over its bridge answers this one without the window.
          if (id == 'photocraft') names.remove('agent_folders');
          final read = [
            'agent_folders',
            'command_list',
            'inspect_workbook',
            'inspect_session',
            'project_inspect',
            'anicraft_document',
            'inspect_design',
          ].firstWhere(names.contains);
          final answer = await client.callTool(
            read,
            read == 'command_list' ? const {'filter': 'file.'} : const {},
          );
          printOnFailure(answer.text);
          expect(answer.isError, isFalse);
          // PhotoCraft over its bridge does not say them.
          if (read == 'agent_folders' && id != 'photocraft') {
            expect(answer.text, contains(project));
          }
          final used = await craftWindowInUse(app, home: home.path);
          expect(used, isTrue, reason: 'connected to the window');
          for (final tool in app.mcp!.allowedTools) {
            if (tool != 'agent_folders') expect(names, contains(tool));
          }

          final ask = pictureCallOf(client.tools, known: true);
          List<int>? picture;
          if (ask != null) {
            await client.callTool(
              ask.tool,
              ask.arguments,
              onImage: (bytes) => picture = bytes,
            );
          }
          // The line of a live check: what the card could show.
          stdout.writeln('$id ok, picture: ${ask?.tool} ${picture?.length}');
          if (env['CRAFT_WINDOW_PNG'] case final out? when picture != null) {
            File(p.join(out, '$id.png')).writeAsBytesSync(picture!);
          }
        } finally {
          await client?.dispose();
          for (final window in started) {
            window.kill();
            await window.exitCode.timeout(
              const Duration(seconds: 5),
              onTimeout: () {
                window.kill(ProcessSignal.sigkill);
                return -1;
              },
            );
          }
          try {
            home.deleteSync(recursive: true);
          } on FileSystemException {
            // A window still closing: the temporary folder goes at the reboot.
          }
        }
      },
      skip: skip,
      timeout: const Timeout(Duration(minutes: 2)),
    );
  }
}
