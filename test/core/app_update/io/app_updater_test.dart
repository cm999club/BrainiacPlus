@TestOn('linux')
library;

import 'dart:io';

import 'package:brainiac_plus/core/app_update/app_update.dart';
import 'package:brainiac_plus/core/app_update/io/app_updater.dart';
import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

/// Records every command; runs the real one only for [passThrough].
class _Runner implements ProcessRunner {
  _Runner({this.passThrough = const {}, this.answer});

  final Set<String> passThrough;
  final ProcessRunResult? answer;
  final calls = <List<String>>[];

  @override
  Future<ProcessRunResult> run(
    String executable,
    List<String> args, {
    Duration? timeout,
    Map<String, String>? environment,
  }) {
    calls.add([executable, ...args]);
    if (passThrough.contains(executable)) {
      return const SystemProcessRunner().run(executable, args);
    }
    return Future.value(answer ?? const ProcessRunResult.ok(''));
  }
}

void main() {
  late Directory home;
  late HttpServer server;
  final files = <String, List<int>>{};
  String? latestLocation;
  String? releaseList;
  final compares = <String, (int, String)>{};

  setUp(() async {
    home = await Directory.systemTemp.createTemp('upd-home');
    files.clear();
    compares.clear();
    releaseList = null;
    latestLocation =
        'https://github.com/cm999club/BrainiacPlus/releases/tag/v2.2.0';
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((req) async {
      final path = req.uri.path;
      if (path == '/repos/cm999club/BrainiacPlus/releases') {
        req.response
          ..statusCode = releaseList == null ? 403 : 200
          ..write(releaseList ?? '');
      } else if (path.contains('/compare/')) {
        final (status, body) = compares[p.basename(path)] ?? (404, '');
        req.response
          ..statusCode = status
          ..write(body);
      } else if (path.endsWith('/releases/latest')) {
        if (latestLocation == null) {
          req.response.statusCode = 404;
        } else {
          req.response
            ..statusCode = 302
            ..headers.set('location', latestLocation!);
        }
      } else if (files.containsKey(p.basename(path))) {
        final body = files[p.basename(path)]!;
        req.response
          ..contentLength = body.length
          ..add(body);
      } else {
        req.response.statusCode = 404;
      }
      await req.response.close();
    });
  });

  tearDown(() async {
    await server.close(force: true);
    await home.delete(recursive: true);
  });

  AppUpdater make(InstallKind kind, {ProcessRunner? runner}) => AppUpdater(
    kind: kind,
    home: home.path,
    executable: '/opt/brainiac-plus/brainiac_plus',
    runner: runner,
    route: (u) =>
        u.replace(scheme: 'http', host: '127.0.0.1', port: server.port),
  );

  const release = AppRelease('v2.2.0');

  test('latest reads the redirect, without following it', () async {
    expect(await make(InstallKind.deb).latest(), release);
  });

  test('latest is null with no release', () async {
    latestLocation = null;
    expect(await make(InstallKind.deb).latest(), isNull);
  });

  test('the beta channel reads the list', () async {
    releaseList =
        '[{"tag_name":"v2.2.1-beta.57","prerelease":true,"draft":false,'
        '"assets":[{"name":"brainiac-plus_amd64.deb"},{"name":"SHA256SUMS"}]},'
        '{"tag_name":"v2.2.0","prerelease":false,"draft":false,'
        '"assets":[{"name":"brainiac-plus_amd64.deb"},{"name":"SHA256SUMS"}]}]';
    expect(
      await make(InstallKind.deb).latest(UpdateChannel.beta),
      const AppRelease('v2.2.1-beta.57'),
    );
  });

  test('the beta channel refused (rate limit) or garbled: unknown', () async {
    final u = make(InstallKind.deb);
    expect(await u.latest(UpdateChannel.beta), isNull);
    releaseList = '{"message":"no"}';
    expect(await u.latest(UpdateChannel.beta), isNull);
  });

  group('mainNews', () {
    const answer =
        '{"ahead_by":1,"commits":[{"commit":{"message":'
        '"Merge pull request #19 from a/b\\n\\nfeat: Echo"}}],'
        '"files":[{"filename":"lib/a.dart"}]}';

    test('a commit GitHub does not know gives way to the tag', () async {
      compares['v2.2.0...main'] = (200, answer);
      final news = await make(InstallKind.deb).mainNews(['a' * 40, 'v2.2.0']);
      expect(news?.base, 'v2.2.0');
      expect(news?.pulls.single.number, 19);
    });

    test('refused, garbled or unknown everywhere: null', () async {
      final u = make(InstallKind.deb);
      expect(await u.mainNews(['v2.2.0']), isNull);
      compares['v2.2.0...main'] = (403, '');
      expect(await u.mainNews(['v2.2.0', 'v2.1.0']), isNull);
      compares['v2.2.0...main'] = (200, 'no');
      expect(await u.mainNews(['v2.2.0']), isNull);
    });
  });

  test('download + verify: right fingerprint passes', () async {
    final bytes = List<int>.generate(300000, (i) => i % 251);
    files['brainiac-plus_amd64.deb'] = bytes;
    files['SHA256SUMS'] =
        '${sha256.convert(bytes)}  brainiac-plus_amd64.deb\n'.codeUnits;
    final u = make(InstallKind.deb);
    final progress = <double?>[];
    final f = await u.download(release, onProgress: progress.add);
    expect(
      f.path,
      p.join(
        home.path,
        '.brainiac',
        'updates',
        'v2.2.0',
        'brainiac-plus_amd64.deb',
      ),
    );
    expect(await f.readAsBytes(), bytes);
    expect(progress.last, 1.0);
    await u.verify(release, f);
  });

  test('a wrong fingerprint throws and the file is gone', () async {
    files['brainiac-plus_amd64.deb'] = [1, 2, 3];
    files['SHA256SUMS'] = '${'0' * 64}  brainiac-plus_amd64.deb\n'.codeUnits;
    final u = make(InstallKind.deb);
    final f = await u.download(release);
    await expectLater(u.verify(release, f), throwsA(isA<UpdateFailure>()));
    expect(f.existsSync(), isFalse);
  });

  test('no SHA256SUMS: refused', () async {
    files['brainiac-plus_amd64.deb'] = [1, 2, 3];
    final u = make(InstallKind.deb);
    final f = await u.download(release);
    await expectLater(u.verify(release, f), throwsA(isA<UpdateFailure>()));
  });

  test('a missing package says so', () async {
    await expectLater(
      make(InstallKind.deb).download(release),
      throwsA(
        isA<UpdateFailure>().having((e) => e.message, 'm', contains('404')),
      ),
    );
  });

  test('a stopped download leaves no partial file', () async {
    files['brainiac-plus_amd64.deb'] = List<int>.filled(200000, 7);
    final u = make(InstallKind.deb);
    await expectLater(
      u.download(release, isCancelled: () => true),
      throwsA(isA<UpdateFailure>().having((e) => e.cancelled, 'c', isTrue)),
    );
    final dir = Directory(p.join(home.path, '.brainiac', 'updates', 'v2.2.0'));
    expect(dir.listSync(), isEmpty);
  });

  test('the .deb goes through pkexec apt-get, fixed argv', () async {
    final pkexec = File(p.join(home.path, 'pkexec'))..writeAsStringSync('');
    final runner = _Runner();
    final u = AppUpdater(
      kind: InstallKind.deb,
      home: home.path,
      executable: '/opt/brainiac-plus/brainiac_plus',
      runner: runner,
      pkexecPath: pkexec.path,
    );
    final deb = File(p.join(home.path, 'x.deb'))..writeAsStringSync('x');
    await u.install(release, deb);
    expect(runner.calls, [
      [pkexec.path, '/usr/bin/apt-get', 'install', '-y', deb.path],
    ]);
  });

  test('a closed password dialog is a «no», not an error', () async {
    final pkexec = File(p.join(home.path, 'pkexec'))..writeAsStringSync('');
    final u = AppUpdater(
      kind: InstallKind.deb,
      home: home.path,
      executable: '/x',
      runner: _Runner(answer: const ProcessRunResult.failed('', exitCode: 126)),
      pkexecPath: pkexec.path,
    );
    await expectLater(
      u.install(release, File('/tmp/x.deb')),
      throwsA(isA<UpdateFailure>().having((e) => e.cancelled, 'c', isTrue)),
    );
  });

  test(
    'the .tar.gz is opened and its own install.sh runs; then cleaned',
    () async {
      // A package shaped like the release: brainiac-plus-<v>-linux-x64/install.sh
      final src = await Directory.systemTemp.createTemp('upd-src');
      addTearDown(() => src.delete(recursive: true));
      final top = Directory(p.join(src.path, 'brainiac-plus-2.2.0-linux-x64'))
        ..createSync();
      final marker = p.join(home.path, 'installed');
      File(
        p.join(top.path, 'install.sh'),
      ).writeAsStringSync('#!/bin/bash\necho ok > "$marker"\n');
      final dir = Directory(p.join(home.path, '.brainiac', 'updates', 'v2.2.0'))
        ..createSync(recursive: true);
      final tgz = p.join(dir.path, 'brainiac-plus-linux-x64.tar.gz');
      final made = await Process.run('tar', [
        '-czf',
        tgz,
        '-C',
        src.path,
        'brainiac-plus-2.2.0-linux-x64',
      ]);
      expect(made.exitCode, 0);

      final runner = _Runner(
        passThrough: {'/usr/bin/tar', '/bin/tar', '/bin/bash'},
      );
      final u = make(InstallKind.userTarball, runner: runner);
      await u.install(release, File(tgz));
      expect(File(marker).readAsStringSync().trim(), 'ok');
      expect(runner.calls.last.first, '/bin/bash');
      expect(runner.calls.last.last, endsWith('/install.sh'));
      expect(dir.existsSync(), isFalse);
    },
  );

  test('a failing install.sh says why', () async {
    final src = await Directory.systemTemp.createTemp('upd-src');
    addTearDown(() => src.delete(recursive: true));
    final top = Directory(p.join(src.path, 'brainiac-plus-2.2.0-linux-x64'))
      ..createSync();
    File(
      p.join(top.path, 'install.sh'),
    ).writeAsStringSync('#!/bin/bash\necho "Mancano librerie"; exit 1\n');
    final tgz = p.join(src.path, 'p.tar.gz');
    await Process.run('tar', [
      '-czf',
      tgz,
      '-C',
      src.path,
      'brainiac-plus-2.2.0-linux-x64',
    ]);
    final u = make(
      InstallKind.userTarball,
      runner: _Runner(passThrough: {'/usr/bin/tar', '/bin/tar', '/bin/bash'}),
    );
    await expectLater(
      u.install(release, File(tgz)),
      throwsA(
        isA<UpdateFailure>().having(
          (e) => e.message,
          'm',
          contains('Mancano librerie'),
        ),
      ),
    );
  });

  test(
    'the relaunch waits for this process to end, then starts the app',
    () async {
      final out = p.join(home.path, 'relaunched');
      final app = File(p.join(home.path, 'app.sh'))
        ..writeAsStringSync('#!/bin/sh\necho started > "$out"\n');
      await Process.run('chmod', ['+x', app.path]);
      final sleeper = await Process.start('sleep', ['1']);
      final u = AppUpdater(
        kind: InstallKind.deb,
        home: home.path,
        executable: app.path,
        processId: sleeper.pid,
      );
      await u.relaunchAfterExit();
      await Future<void>.delayed(const Duration(milliseconds: 400));
      expect(File(out).existsSync(), isFalse, reason: 'still running');
      await sleeper.exitCode;
      for (var i = 0; i < 30 && !File(out).existsSync(); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      expect(File(out).readAsStringSync().trim(), 'started');
    },
  );
}
