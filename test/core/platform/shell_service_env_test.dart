import 'dart:io';

import 'package:brainiac_plus/core/platform/shell_service.dart';
import 'package:brainiac_plus/core/services/tool_env.dart';
import 'package:flutter_test/flutter_test.dart';

/// A tool installed per user (here a fake `go` in ~/go/bin) must be found
/// by commands the app runs even when the app's own PATH — a GUI session's
/// — doesn't list that folder.
void main() {
  late Directory home;
  setUp(() {
    home = Directory.systemTemp.createTempSync('shellenv');
    final go = File('${home.path}/go/bin/fakego')
      ..createSync(recursive: true)
      ..writeAsStringSync('#!/bin/sh\necho fake-go-ok\n');
    Process.runSync('chmod', ['+x', go.path]);
  });
  tearDown(() => home.deleteSync(recursive: true));

  final guiPath = '/usr/local/bin:/usr/bin:/bin';

  test('executeSync finds a per-user tool missing from the GUI PATH', () async {
    final shell = ShellService(
      environment: toolEnv(base: {'HOME': home.path, 'PATH': guiPath}),
    );
    final r = await shell.executeSync('fakego');
    expect(r.exitCode, 0);
    expect(r.stdout, contains('fake-go-ok'));
  });

  test('executeCommand (the project console) finds it too', () async {
    final shell = ShellService(
      environment: toolEnv(base: {'HOME': home.path, 'PATH': guiPath}),
    );
    final lines = <String>[];
    final sub = shell.outputStream.listen(lines.add);
    final code = await shell.executeCommand('fakego');
    await sub.cancel();
    expect(code, 0);
    expect(lines.join('\n'), contains('fake-go-ok'));
  });

  test('without the tool folders the same command is not found', () async {
    final shell = ShellService(
      environment: {'HOME': home.path, 'PATH': guiPath},
    );
    final r = await shell.executeSync('fakego');
    expect(r.exitCode, 127);
  });
}
