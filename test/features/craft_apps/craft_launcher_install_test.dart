import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/features/craft_apps/craft_download.dart';
import 'package:brainiac_plus/features/craft_apps/craft_launcher_discovery.dart';
import 'package:brainiac_plus/features/craft_apps/craft_launcher_files.dart';
import 'package:brainiac_plus/features/craft_apps/craft_launcher_install.dart';
import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

const _bytes = 'launcher-bytes';
final _sha = crypto.sha256.convert(utf8.encode(_bytes)).toString();

CraftLatest _latest({String? sha, String version = '0.19.2'}) => CraftLatest(
  version: version,
  assets: [
    CraftFeedAsset(
      name: 'artcraft-launcher-$version-linux-x86_64.AppImage',
      url: Uri.parse('https://example.org/l.AppImage'),
      sha256: sha ?? _sha,
      size: _bytes.length,
    ),
  ],
);

class _FailingRunner implements ProcessRunner {
  @override
  Future<ProcessRunResult> run(
    String executable,
    List<String> args, {
    Duration? timeout,
    Map<String, String>? environment,
  }) async => const ProcessRunResult.failed('chmod: no');
}

void main() {
  late Directory home;
  late CraftLauncherDiscovery discovery;
  final downloads = <Uri>[];

  setUp(() async {
    home = await Directory.systemTemp.createTemp('craft-install-');
    discovery = CraftLauncherDiscovery(home: home.path);
    downloads.clear();
  });
  tearDown(() => home.delete(recursive: true));

  CraftLauncherInstaller installer() => CraftLauncherInstaller(
    discovery: discovery,
    createTemp: () => Directory(p.join(home.path, 'tmp')).create(),
    download: (url, target, {onProgress}) async {
      downloads.add(url);
      await target.writeAsString(_bytes);
      onProgress?.call(_bytes.length, _bytes.length);
    },
  );

  test(
    'verified, executable in ~/Applications, menu entry, then found',
    () async {
      final progress = <double?>[];
      final r = await installer().install(_latest(), onProgress: progress.add);
      expect(r.ok, isTrue, reason: r.message);
      final path = p.join(
        home.path,
        'Applications/artcraft-launcher-0.19.2-linux-x86_64.AppImage',
      );
      expect(r.path, path);
      expect(File(path).readAsStringSync(), _bytes);
      expect(File(path).statSync().mode & 0x49, 0x49); // u+x g+x o+x
      expect(progress, containsAllInOrder([1.0, null]));
      final entry = File(discovery.launcherDesktopEntry).readAsStringSync();
      expect(entry, contains('Exec="$path"'));
      // The discovery now finds it through that entry.
      expect(discovery.read().launcher?.path, path);
      // The temp dir is gone.
      expect(Directory(p.join(home.path, 'tmp')).existsSync(), isFalse);
    },
  );

  test('chmod failing leaves nothing in ~/Applications', () async {
    final r = await CraftLauncherInstaller(
      discovery: discovery,
      createTemp: () => Directory(p.join(home.path, 'tmp')).create(),
      download: (url, target, {onProgress}) async =>
          target.writeAsString(_bytes),
      runner: _FailingRunner(),
    ).install(_latest());
    expect(r.ok, isFalse);
    final apps = Directory(p.join(home.path, 'Applications'));
    expect(apps.existsSync() ? apps.listSync() : const [], isEmpty);
    expect(discovery.read().launcher, isNull);
  });

  test(
    'a checksum that cannot be computed is a refusal, not a crash',
    () async {
      final r = await CraftLauncherInstaller(
        discovery: discovery,
        createTemp: () => Directory(p.join(home.path, 'tmp')).create(),
        download: (url, target, {onProgress}) async =>
            target.writeAsString(_bytes),
        sha256: (_) async => throw const FileSystemException('illeggibile'),
      ).install(_latest());
      expect(r.ok, isFalse);
      expect(r.message, contains('illeggibile'));
    },
  );

  test('a checksum that does not match installs nothing', () async {
    final r = await installer().install(_latest(sha: 'f' * 64));
    expect(r.ok, isFalse);
    expect(r.message, contains('SHA-256'));
    expect(Directory(p.join(home.path, 'Applications')).existsSync(), isFalse);
    expect(File(discovery.launcherDesktopEntry).existsSync(), isFalse);
  });

  test('an existing menu entry is the Launcher\'s: left as it is', () async {
    final entry = File(discovery.launcherDesktopEntry)
      ..createSync(recursive: true)
      ..writeAsStringSync('[Desktop Entry]\nExec=/somewhere/else\n');
    final r = await installer().install(_latest());
    expect(r.ok, isTrue);
    expect(entry.readAsStringSync(), contains('/somewhere/else'));
  });

  test(
    'no AppImage for this machine in the feed: nothing downloaded',
    () async {
      final r = await installer().install(const CraftLatest(version: '0.19.2'));
      expect(r.ok, isFalse);
      expect(downloads, isEmpty);
    },
  );

  test('the feed client asks one url and refuses an empty answer', () async {
    final asked = <Uri>[];
    final client = CraftFeedClient(
      getText: (url) async {
        asked.add(url);
        return jsonEncode({
          'release_info': {
            'apps': {
              'photocraft': {
                'latest_release': {'version': '0.23.1'},
              },
            },
          },
        });
      },
    );
    expect((await client.fetch())['photocraft']!.version, '0.23.1');
    expect(asked.single.host, 'api.storyteller.ai');
    expect(asked.single.host, isNot(contains('github')));
    final empty = CraftFeedClient(getText: (_) async => '{}');
    expect(empty.fetch, throwsA(isA<CraftNetworkException>()));
  });
}
