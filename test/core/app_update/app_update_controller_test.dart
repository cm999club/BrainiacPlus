import 'dart:async';
import 'dart:io';

import 'package:brainiac_plus/core/app_update/app_update.dart';
import 'package:brainiac_plus/core/app_update/app_update_controller.dart';
import 'package:brainiac_plus/core/app_update/io/app_updater.dart';
import 'package:brainiac_plus/core/app_update/main_news.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeBackend implements UpdateBackend {
  AppRelease? latestRelease;
  AppRelease? latestBeta;
  final channels = <UpdateChannel>[];
  Completer<void>? latestGate;
  Object? downloadError;
  Object? verifyError;
  Object? installError;
  final steps = <String>[];
  Completer<void>? downloadGate;
  MainNews? news;
  final bases = <List<String>>[];

  @override
  Future<MainNews?> mainNews(List<String> bases) async {
    this.bases.add(bases);
    return news;
  }

  @override
  Future<AppRelease?> latest(UpdateChannel channel) async {
    channels.add(channel);
    if (latestGate != null) await latestGate!.future;
    return channel == UpdateChannel.beta ? latestBeta : latestRelease;
  }

  @override
  Future<File> download(
    AppRelease release, {
    void Function(double? progress)? onProgress,
    bool Function()? isCancelled,
  }) async {
    steps.add('download ${release.tag}');
    onProgress?.call(0.5);
    if (downloadGate != null) await downloadGate!.future;
    if (isCancelled?.call() ?? false) {
      throw const UpdateFailure('Scaricamento fermato.', cancelled: true);
    }
    if (downloadError != null) throw downloadError!;
    return File('/tmp/pkg');
  }

  @override
  Future<void> verify(AppRelease release, File file) async {
    steps.add('verify');
    if (verifyError != null) throw verifyError!;
  }

  @override
  Future<void> install(AppRelease release, File file) async {
    steps.add('install');
    if (installError != null) throw installError!;
  }

  @override
  Future<void> relaunchAfterExit() async => steps.add('relaunch');
}

void main() {
  late _FakeBackend backend;
  AppUpdateController make([InstallKind kind = InstallKind.deb]) {
    final c = AppUpdateController(
      backend: backend,
      currentVersion: '2.1.0',
      kind: kind,
    );
    addTearDown(c.dispose);
    return c;
  }

  setUp(() => backend = _FakeBackend());

  test('a newer release is offered', () async {
    backend.latestRelease = const AppRelease('v2.2.0');
    final c = make();
    await c.check();
    expect(c.value.phase, UpdatePhase.available);
    expect(c.value.release, const AppRelease('v2.2.0'));
    expect(c.value.offered, isTrue);
  });

  test('the same or an older version is not', () async {
    backend.latestRelease = const AppRelease('v2.1.0-beta');
    final c = make();
    await c.check();
    expect(c.value.offered, isFalse);
  });

  test('offline keeps what was known', () async {
    backend.latestRelease = const AppRelease('v2.2.0');
    final c = make();
    await c.check();
    backend.latestRelease = null;
    await c.check();
    expect(c.value.phase, UpdatePhase.available);
  });

  test('apply downloads, verifies and installs, in order', () async {
    backend.latestRelease = const AppRelease('v2.2.0');
    final c = make();
    await c.check();
    final phases = <UpdatePhase>[];
    c.addListener(() => phases.add(c.value.phase));
    expect(await c.apply(), isTrue);
    expect(backend.steps, ['download v2.2.0', 'verify', 'install']);
    expect(c.value.phase, UpdatePhase.installed);
    expect(
      phases,
      containsAllInOrder([
        UpdatePhase.downloading,
        UpdatePhase.verifying,
        UpdatePhase.installing,
        UpdatePhase.installed,
      ]),
    );
    await c.relaunchAfterExit();
    expect(backend.steps.last, 'relaunch');
  });

  test(
    'a bad fingerprint is a failure with its words, never installed',
    () async {
      backend
        ..latestRelease = const AppRelease('v2.2.0')
        ..verifyError = const UpdateFailure('impronta diversa');
      final c = make();
      await c.check();
      expect(await c.apply(), isFalse);
      expect(backend.steps, isNot(contains('install')));
      expect(c.value.phase, UpdatePhase.failed);
      expect(c.value.error, 'impronta diversa');
    },
  );

  test('a refused password goes back to «available», no error', () async {
    backend
      ..latestRelease = const AppRelease('v2.2.0')
      ..installError = const UpdateFailure('no', cancelled: true);
    final c = make();
    await c.check();
    expect(await c.apply(), isFalse);
    expect(c.value.phase, UpdatePhase.available);
    expect(c.value.error, isNull);
  });

  test('«Ferma» stops the download', () async {
    backend
      ..latestRelease = const AppRelease('v2.2.0')
      ..downloadGate = Completer<void>();
    final c = make();
    await c.check();
    final run = c.apply();
    await Future<void>.delayed(Duration.zero);
    expect(c.value.phase, UpdatePhase.downloading);
    expect(c.value.progress, 0.5);
    c.cancel();
    backend.downloadGate!.complete();
    expect(await run, isFalse);
    expect(c.value.phase, UpdatePhase.available);
  });

  test('an unexpected error is still a failure the dialog can show', () async {
    backend
      ..latestRelease = const AppRelease('v2.2.0')
      ..downloadError = StateError('boom');
    final c = make();
    await c.check();
    expect(await c.apply(), isFalse);
    expect(c.value.phase, UpdatePhase.failed);
    expect(c.value.error, isNotEmpty);
  });

  test('a copy that updates by hand never downloads', () async {
    backend.latestRelease = const AppRelease('v2.2.0');
    final c = make(InstallKind.manual);
    await c.check();
    expect(c.value.offered, isTrue);
    expect(await c.apply(), isFalse);
    expect(backend.steps, isEmpty);
  });

  test('a check while installing changes nothing', () async {
    backend
      ..latestRelease = const AppRelease('v2.2.0')
      ..downloadGate = Completer<void>();
    final c = make();
    await c.check();
    final run = c.apply();
    await Future<void>.delayed(Duration.zero);
    backend.latestRelease = const AppRelease('v2.3.0');
    await c.check();
    expect(c.value.release, const AppRelease('v2.2.0'));
    backend.downloadGate!.complete();
    await run;
  });

  test('start checks after the first delay', () async {
    backend.latestRelease = const AppRelease('v2.2.0');
    final c = AppUpdateController(
      backend: backend,
      currentVersion: '2.1.0',
      kind: InstallKind.deb,
      firstCheck: const Duration(milliseconds: 10),
    );
    addTearDown(c.dispose);
    c.start();
    expect(c.value.offered, isFalse);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(c.value.offered, isTrue);
  });

  test('the beta channel offers betas, the stable one does not', () async {
    backend
      ..latestRelease = const AppRelease('v2.1.0')
      ..latestBeta = const AppRelease('v2.1.1-beta.7');
    final c = make();
    await c.check();
    expect(c.value.offered, isFalse);
    c.setChannel(UpdateChannel.beta);
    await c.check();
    expect(c.value.release, const AppRelease('v2.1.1-beta.7'));
    expect(backend.channels, [UpdateChannel.stable, UpdateChannel.beta]);
  });

  test('back to stable: the beta offer goes away at once', () async {
    backend.latestBeta = const AppRelease('v2.1.1-beta.7');
    final c = make()..setChannel(UpdateChannel.beta);
    await c.check();
    expect(c.value.offered, isTrue);
    c.setChannel(UpdateChannel.stable);
    expect(c.value.offered, isFalse);
    expect(c.value.lastCheck, UpdateCheck.never);
  });

  test('an answer of the channel left behind is thrown away', () async {
    backend
      ..latestBeta = const AppRelease('v2.1.1-beta.7')
      ..latestGate = Completer<void>();
    final c = make()..setChannel(UpdateChannel.beta);
    final run = c.check();
    expect(c.value.lastCheck, UpdateCheck.checking);
    c.setChannel(UpdateChannel.stable);
    backend.latestGate!.complete();
    await run;
    expect(c.value.offered, isFalse);
  });

  test('a check says how it went', () async {
    final c = make();
    await c.check();
    expect(c.value.lastCheck, UpdateCheck.unreachable);
    backend.latestRelease = const AppRelease('v2.1.0');
    await c.check();
    expect(c.value.lastCheck, UpdateCheck.done);
  });

  group('how old the answer is', () {
    late DateTime clock;
    late AppUpdateController c;

    setUp(() {
      clock = DateTime(2026, 12, 22, 9);
      backend.latestRelease = const AppRelease('v2.1.0');
      c = AppUpdateController(
        backend: backend,
        currentVersion: '2.1.0',
        kind: InstallKind.deb,
        now: () => clock,
      );
      addTearDown(c.dispose);
    });

    test('a release out since the last check is seen when asked again, '
        'without waiting for the periodic one', () async {
      await c.checkIfOlderThan(const Duration(minutes: 3));
      expect(c.value.offered, isFalse);
      backend.latestRelease = const AppRelease('v2.2.0');
      clock = clock.add(const Duration(minutes: 2));
      await c.checkIfOlderThan(const Duration(minutes: 3));
      expect(c.value.offered, isFalse, reason: 'the answer is still fresh');
      clock = clock.add(const Duration(minutes: 2));
      await c.checkIfOlderThan(const Duration(minutes: 3));
      expect(c.value.offered, isTrue);
    });

    test('no answer is not an answer: the next one asks again', () async {
      backend.latestRelease = null;
      await c.checkIfOlderThan(const Duration(hours: 1));
      await c.checkIfOlderThan(const Duration(hours: 1));
      expect(backend.channels, hasLength(2));
    });

    test('a clock set back does not stop the checks', () async {
      await c.check();
      clock = clock.subtract(const Duration(days: 1));
      await c.checkIfOlderThan(const Duration(hours: 1));
      expect(backend.channels, hasLength(2));
    });

    test('a check already open is not doubled', () async {
      backend.latestGate = Completer<void>();
      final run = c.check();
      await c.checkIfOlderThan(Duration.zero);
      backend.latestGate!.complete();
      await run;
      expect(backend.channels, hasLength(1));
    });
  });

  group('what main has more', () {
    const news = MainNews(
      base: 'v2.1.0',
      commits: 3,
      pulls: [MergedPull(19, 'Echo')],
    );

    test('nothing to install: main against the running version', () async {
      backend
        ..latestRelease = const AppRelease('v2.1.0')
        ..news = news;
      final c = make();
      await c.check();
      expect(backend.bases, [
        ['v2.1.0'],
      ]);
      expect(c.value.main, news);
      expect(c.value.offered, isFalse);
    });

    test('the commit of the build comes before its tag', () async {
      backend.latestRelease = const AppRelease('v2.1.0');
      final c = AppUpdateController(
        backend: backend,
        currentVersion: '2.1.0',
        currentCommit: 'a' * 40,
        kind: InstallKind.deb,
      );
      addTearDown(c.dispose);
      await c.check();
      expect(backend.bases.single, ['a' * 40, 'v2.1.0']);
    });

    test('with an offer: main against the offered release', () async {
      backend.latestRelease = const AppRelease('v2.2.0');
      await make().check();
      expect(backend.bases.single, ['v2.2.0']);
    });

    test('no answer keeps what was known, and says so', () async {
      backend
        ..latestRelease = const AppRelease('v2.1.0')
        ..news = news;
      final c = make();
      await c.check();
      backend.news = null;
      await c.check();
      expect(c.value.main, news);
      expect(c.value.mainUnreachable, isTrue);
    });

    test('a new offer drops the comparison with the old version', () async {
      backend
        ..latestRelease = const AppRelease('v2.1.0')
        ..news = news;
      final c = make();
      await c.check();
      backend
        ..latestRelease = const AppRelease('v2.2.0')
        ..news = null;
      await c.check();
      expect(c.value.offered, isTrue);
      expect(c.value.main, isNull);
    });
  });
}
