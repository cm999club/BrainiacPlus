import 'dart:async';
import 'dart:io';

import 'package:brainiac_plus/core/platform/port_owner.dart';
import 'package:brainiac_plus/core/services/toolchain_probe.dart';
import 'package:brainiac_plus/features/dashboard/console/console_service.dart';
import 'package:brainiac_plus/features/dashboard/console/project_console.dart';
import 'package:brainiac_plus/features/dashboard/console/project_packages.dart';
import 'package:brainiac_plus/features/dashboard/console/project_toolbox.dart';
import 'package:brainiac_plus/features/dashboard/controllers/project_run_controller.dart';
import 'package:brainiac_plus/features/dashboard/services/project_runner.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> _until(bool Function() ok, String what) async {
  final end = DateTime.now().add(const Duration(seconds: 40));
  while (!ok()) {
    if (DateTime.now().isAfter(end)) fail('never came: $what');
    await Future<void>.delayed(const Duration(milliseconds: 50));
  }
}

Future<bool> _answers(int port) async {
  try {
    final s = await Socket.connect(
      '127.0.0.1',
      port,
      timeout: const Duration(seconds: 2),
    );
    s.destroy();
    return true;
  } on Object {
    return false;
  }
}

/// The project console on the machine under test, with its real shell, its
/// real Node and its real processes: a server behind `npm run` is started,
/// recognised, stopped with everything it started, and started again on the
/// same port; the packages and the SDKs are read from the files. Nothing is
/// asked to the network.
Future<void> checkProjectConsole() async {
  final dir = Directory.systemTemp.createTempSync('una console è ');
  addTearDown(() async {
    // Windows lets a folder go a moment after its last process.
    for (var i = 0; i < 20 && dir.existsSync(); i++) {
      try {
        dir.deleteSync(recursive: true);
      } on FileSystemException {
        await Future<void>.delayed(const Duration(milliseconds: 250));
      }
    }
  });
  final free = await ServerSocket.bind('127.0.0.1', 0);
  final port = free.port;
  await free.close();
  void write(String name, String text) => File('${dir.path}/$name')
    ..createSync(recursive: true)
    ..writeAsStringSync(text);
  write(
    'package.json',
    '{"name":"demo","version":"1.0.0","engines":{"node":">=4"},'
        '"scripts":{"dev":"node server.js"},'
        '"dependencies":{"here":"^1.0.0","gone":"^2.0.0"}}',
  );
  write('package-lock.json', '{}');
  write('node_modules/here/package.json', '{"version":"1.2.0"}');
  write(
    'server.js',
    "require('http').createServer((q, r) => r.end('ok'))"
        ".listen($port, '127.0.0.1', () => "
        "console.log('➜ listening on http://127.0.0.1:$port/'));",
  );

  // --- the files, and the programs of this computer
  final toolbox = ProjectToolbox(probe: ToolchainProbe());
  final reading = await toolbox.readPackages(dir.path);
  expect(reading.manager, PackageManager.npm);
  expect(reading.missing, 1);
  expect(
    reading.packages.firstWhere((p) => p.name == 'here').installed,
    '1.2.0',
  );
  final sdks = await toolbox.readSdks(dir.path);
  final node = sdks.firstWhere((s) => s.need.id == 'node');
  expect(node.path, isNotNull, reason: 'Node is on every CI machine');
  expect(node.version, matches(r'^\d+\.\d+'));
  expect(node.outOfRange, isFalse);

  // --- the service
  final run = ProjectRunController(label: 'demo');
  addTearDown(run.dispose);
  final command = ProjectRunner.forConsole(
    dir.path,
    "cd '${dir.path}' && npm run dev",
  );
  unawaited(run.start(command));
  await _until(
    () => run.state.facts.url != null || !run.state.running,
    'the address',
  );
  expect(run.state.facts.url, 'http://127.0.0.1:$port/');
  expect(run.state.facts.ready, isTrue);
  expect(run.state.facts.trouble, isNull);
  expect(run.state.output, contains('➜'), reason: 'UTF-8 on every system');
  expect(await _answers(port), isTrue);

  // Restarted on the same port: the old one, npm's grandchild, has gone.
  await Future.any([
    run.restart(),
    _until(
      () => run.state.running && run.state.facts.url != null,
      'the address after the restart',
    ),
  ]);
  expect(run.state.output, isNot(contains('EADDRINUSE')));
  expect(run.state.facts.trouble, isNot(ConsoleTrouble.portBusy));
  expect(await _answers(port), isTrue);

  // --- a command beside it, in the same folder
  final console = ProjectConsoleController(dir.path);
  addTearDown(console.dispose);
  final outcome = await console.run('version', 'node -p "\'perché \' + 1"; ls');
  expect(outcome, RunOutcome.succeeded);
  final said = console.state.tasks.single.run.output;
  expect(said, contains('perché 1'));
  expect(said, contains('server.js'));
  expect(run.state.running, isTrue);

  // --- the system says who is on the port, and it is not this program
  final owner = await portOwner(port);
  expect(owner, isNotNull);
  expect(owner!.pid, isNot(pid));
  expect(owner.command.toLowerCase(), contains('node'));

  // The app that closes stops everything it started.
  expect(ProjectRunController.runningLabels, contains('demo'));
  ProjectRunController.stopAll();
  expect(run.state.outcome, RunOutcome.stopped);
  for (var i = 0; i < 80 && await _answers(port); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
  expect(await _answers(port), isFalse, reason: 'the port is free again');
}
