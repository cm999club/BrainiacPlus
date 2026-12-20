import 'dart:io';

import 'package:brainiac_plus/features/ai_assistant/services/project_identity_service.dart';
import 'package:brainiac_plus/features/dashboard/providers/project_identity_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

ProjectIdentity _identity(String name, {String tagline = ''}) =>
    ProjectIdentity.defaults(
      name: name,
      primary: BrandColor('#6366F1'),
    ).copyWith(tagline: tagline);

void main() {
  late Directory dir;
  late ProviderContainer container;
  final stamp = DateTime.utc(2026, 10, 18, 9, 30);

  setUp(() {
    dir = Directory.systemTemp.createTempSync('identity_provider');
    container = ProviderContainer(
      overrides: [
        projectIdentityServiceProvider.overrideWithValue(
          ProjectIdentityService(clock: () => stamp),
        ),
      ],
    );
    addTearDown(container.dispose);
    addTearDown(() => dir.deleteSync(recursive: true));
  });

  /// Keeps the autoDispose provider alive for the test, as a screen does.
  ProviderSubscription<ProjectIdentity?> listen([String? path]) =>
      container.listen(projectIdentityProvider(path ?? dir.path), (_, _) {});

  test('a project without identity.json has no identity', () {
    final sub = listen();
    expect(sub.read(), isNull);
    expect(
      container.read(projectIdentityProvider(dir.path).notifier).isCorrupt,
      isFalse,
    );
  });

  test('an identity saved by the Kit is read at start', () {
    const ProjectIdentityService().save(
      dir.path,
      _identity('Gym', tagline: 'Su'),
    );
    final sub = listen();
    expect(sub.read()!.name, 'Gym');
    expect(sub.read()!.tagline, 'Su');
  });

  test('save writes the file, updates the state and answers true', () async {
    final sub = listen();
    final ok = await container
        .read(projectIdentityProvider(dir.path).notifier)
        .save(_identity('Gym', tagline: 'Iscritti'));
    expect(ok, isTrue);
    // The state is what a reader of the file gets (stamped by the service).
    expect(sub.read()!.name, 'Gym');
    expect(sub.read()!.updatedAt, stamp);
    expect(const ProjectIdentityService().load(dir.path)!.tagline, 'Iscritti');
  });

  test(
    'a save that cannot be written answers false and changes nothing',
    () async {
      final blocker = File('${dir.path}/.brainiac')
        ..writeAsStringSync('a file');
      expect(blocker.existsSync(), isTrue);
      final sub = listen();
      final ok = await container
          .read(projectIdentityProvider(dir.path).notifier)
          .save(_identity('Gym'));
      expect(ok, isFalse);
      expect(sub.read(), isNull);
    },
  );

  test('a save of an identity that would not read back is refused', () async {
    final sub = listen();
    final ok = await container
        .read(projectIdentityProvider(dir.path).notifier)
        .save(_identity('x' * 61));
    expect(ok, isFalse);
    expect(sub.read(), isNull);
    expect(File('${dir.path}/.brainiac/identity.json').existsSync(), isFalse);
  });

  test('reload picks up what changed on disk', () {
    final sub = listen();
    expect(sub.read(), isNull);
    const ProjectIdentityService().save(dir.path, _identity('Fuori'));
    expect(sub.read(), isNull); // nobody told the provider yet
    container.read(projectIdentityProvider(dir.path).notifier).reload();
    expect(sub.read()!.name, 'Fuori');
    File('${dir.path}/.brainiac/identity.json').deleteSync();
    container.read(projectIdentityProvider(dir.path).notifier).reload();
    expect(sub.read(), isNull);
  });

  test('a file that is not an identity is corrupt, not absent; saving '
      'clears it', () async {
    File('${dir.path}/.brainiac/identity.json')
      ..createSync(recursive: true)
      ..writeAsStringSync('{"schema": 9, nonsense');
    final sub = listen();
    final notifier = container.read(projectIdentityProvider(dir.path).notifier);
    expect(sub.read(), isNull);
    expect(notifier.isCorrupt, isTrue);

    expect(await notifier.save(_identity('Gym')), isTrue);
    expect(notifier.isCorrupt, isFalse);
    expect(sub.read()!.name, 'Gym');
  });

  test('reload follows a file that turned corrupt, and back', () {
    final sub = listen();
    final notifier = container.read(projectIdentityProvider(dir.path).notifier);
    File('${dir.path}/.brainiac/identity.json')
      ..createSync(recursive: true)
      ..writeAsStringSync('[]');
    notifier.reload();
    expect(sub.read(), isNull);
    expect(notifier.isCorrupt, isTrue);
    File('${dir.path}/.brainiac/identity.json').deleteSync();
    notifier.reload();
    expect(notifier.isCorrupt, isFalse);
  });

  group('projectIdentityCorruptProvider', () {
    ProviderSubscription<bool> watch() =>
        container.listen(projectIdentityCorruptProvider(dir.path), (_, _) {});

    void writeCorrupt() => File('${dir.path}/.brainiac/identity.json')
      ..createSync(recursive: true)
      ..writeAsStringSync('{"schema": 9, nonsense');

    test('is false for an absent file and for a good one', () {
      final sub = watch();
      expect(sub.read(), isFalse);
      const ProjectIdentityService().save(dir.path, _identity('Gym'));
      container.invalidate(projectIdentityProvider(dir.path));
      expect(sub.read(), isFalse);
    });

    test('is true for a file that is not an identity', () {
      writeCorrupt();
      expect(watch().read(), isTrue);
    });

    test('follows an absent file that turns corrupt on reload, and back', () {
      final seen = <bool>[];
      container.listen(
        projectIdentityCorruptProvider(dir.path),
        (_, now) => seen.add(now),
      );
      listen();
      final notifier = container.read(
        projectIdentityProvider(dir.path).notifier,
      );
      writeCorrupt();
      notifier.reload(); // state stays null, corruption flips
      expect(container.read(projectIdentityCorruptProvider(dir.path)), isTrue);
      File('${dir.path}/.brainiac/identity.json').deleteSync();
      notifier.reload();
      expect(container.read(projectIdentityCorruptProvider(dir.path)), isFalse);
      expect(seen, [true, false]);
    });

    test('follows an invalidation (the screen does it after a run)', () {
      final sub = watch();
      expect(sub.read(), isFalse);
      writeCorrupt();
      container.invalidate(projectIdentityProvider(dir.path));
      expect(sub.read(), isTrue);
    });

    test('a save clears it', () async {
      writeCorrupt();
      final sub = watch();
      expect(sub.read(), isTrue);
      await container
          .read(projectIdentityProvider(dir.path).notifier)
          .save(_identity('Gym'));
      expect(sub.read(), isFalse);
    });
  });

  test('each project has its own identity', () {
    final other = Directory.systemTemp.createTempSync('identity_other');
    addTearDown(() => other.deleteSync(recursive: true));
    const ProjectIdentityService().save(dir.path, _identity('Uno'));
    const ProjectIdentityService().save(other.path, _identity('Due'));
    final a = listen();
    final b = listen(other.path);
    expect(a.read()!.name, 'Uno');
    expect(b.read()!.name, 'Due');
  });

  test('invalidating re-reads the disk (the screen does it after a run)', () {
    final sub = listen();
    expect(sub.read(), isNull);
    const ProjectIdentityService().save(dir.path, _identity('Nuovo'));
    container.invalidate(projectIdentityProvider(dir.path));
    expect(sub.read()!.name, 'Nuovo');
  });
}
