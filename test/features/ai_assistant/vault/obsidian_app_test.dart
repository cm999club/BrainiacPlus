import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/features/ai_assistant/vault/obsidian_app.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

// F6 spec §9.1 and §9.3, §16 commit 19: whether Obsidian is there, whether
// it is the Flatpak, whether it knows the vault (its registry, read and
// never written: D10), the URIs that open a note or a view, and the
// launchers, which never throw at the screen that asked. Every home,
// registry and launcher here is invented, in a temporary folder.

/// A process that is never looked at.
class _Started implements Process {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late Directory tmp;
  late String home;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('obsidian_app_');
    home = tmp.resolveSymbolicLinksSync();
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  String flatpakRegistry() => p.join(
    home,
    '.var',
    'app',
    'md.obsidian.Obsidian',
    'config',
    'obsidian',
    'obsidian.json',
  );

  void writeRegistry(String path, Object json) => File(path)
    ..parent.createSync(recursive: true)
    ..writeAsStringSync(json is String ? json : jsonEncode(json));

  Map<String, Object> vaults(List<String> paths) => {
    'vaults': {
      for (final (i, path) in paths.indexed)
        'id$i': {'path': path, 'ts': 1792315155369 + i, 'open': i == 0},
    },
  };

  /// The Flatpak's exported `.desktop`, the user's: Obsidian is the
  /// Flatpak.
  File flatpakDesktop() => File(
    p.join(
      home,
      '.local',
      'share',
      'flatpak',
      'exports',
      'share',
      'applications',
      'md.obsidian.Obsidian.desktop',
    ),
  );

  group('whether Obsidian knows the vault (§9.1)', () {
    late String vault;
    late String noSystemExports;
    setUp(() {
      vault = p.join(home, 'Documents', 'BrainiacPlus Vault');
      noSystemExports = p.join(home, 'none');
      // Obsidian is the Flatpak, as on the machine of §1.4.
      flatpakDesktop().createSync(recursive: true);
    });

    ObsidianVaultKnown knows({Map<String, String> env = const {}}) =>
        obsidianKnowsVault(
          vault,
          home: home,
          environment: env,
          systemExports: noSystemExports,
        );

    test('the Flatpak registry with the vault: yes', () {
      writeRegistry(flatpakRegistry(), vaults(['/altro/vault', vault]));
      expect(knows(), ObsidianVaultKnown.yes);
    });

    test('with an ancestor of the vault: yes', () {
      writeRegistry(flatpakRegistry(), vaults([p.join(home, 'Documents')]));
      expect(knows(), ObsidianVaultKnown.yes);
    });

    test('a path written with a trailing slash or a dot still counts', () {
      writeRegistry(flatpakRegistry(), vaults(['$vault/']));
      expect(knows(), ObsidianVaultKnown.yes);
      writeRegistry(flatpakRegistry(), vaults(['$home/./Documents']));
      expect(knows(), ObsidianVaultKnown.yes);
    });

    test('without it: no — nor with a folder inside the vault', () {
      writeRegistry(
        flatpakRegistry(),
        vaults(['/altro/vault', p.join(vault, 'esecuzioni')]),
      );
      expect(knows(), ObsidianVaultKnown.no);
    });

    test('/a/b does not count for /a/bc', () {
      final a = p.join(home, 'a');
      writeRegistry(flatpakRegistry(), vaults(['${a}b']));
      expect(
        obsidianKnowsVault(
          p.join(a, 'b'),
          home: home,
          systemExports: noSystemExports,
        ),
        ObsidianVaultKnown.no,
      );
      writeRegistry(flatpakRegistry(), vaults([p.join(a, 'b')]));
      expect(
        obsidianKnowsVault(
          p.join(a, 'bc'),
          home: home,
          systemExports: noSystemExports,
        ),
        ObsidianVaultKnown.no,
      );
    });

    test('a registry with no vault at all: no', () {
      writeRegistry(flatpakRegistry(), <String, Object>{});
      expect(knows(), ObsidianVaultKnown.no);
      writeRegistry(flatpakRegistry(), {'vaults': <String, Object>{}});
      expect(knows(), ObsidianVaultKnown.no);
    });

    test('a corrupt or unexpected registry: «non lo so»', () {
      for (final text in [
        '{"vaults": {"a": {"path": "/x"',
        '',
        '[]',
        '"vaults"',
        '{"vaults": []}',
        '{"vaults": "x"}',
      ]) {
        writeRegistry(flatpakRegistry(), text);
        expect(knows(), ObsidianVaultKnown.unknown, reason: text);
      }
    });

    test('entries without a usable path are skipped', () {
      writeRegistry(flatpakRegistry(), {
        'vaults': {
          'a': 'x',
          'b': {'ts': 1},
          'c': {'path': 42},
          'd': {'path': 'Documents'},
          'e': {'path': ''},
          'f': {'path': vault},
        },
      });
      expect(knows(), ObsidianVaultKnown.yes);
      writeRegistry(flatpakRegistry(), {
        'vaults': {
          'd': {'path': 'Documents'},
        },
      });
      expect(knows(), ObsidianVaultKnown.no);
    });

    test('no registry anywhere: «non lo so»', () {
      expect(knows(), ObsidianVaultKnown.unknown);
    });

    test('a registry that cannot be read: «non lo so»', () {
      // A folder where the file should be.
      Directory(flatpakRegistry()).createSync(recursive: true);
      expect(knows(), ObsidianVaultKnown.unknown);
    });

    String xdgRegistry() =>
        p.join(home, '.config', 'obsidian', 'obsidian.json');
    String snapRegistry() => p.join(
      home,
      'snap',
      'obsidian',
      'current',
      '.config',
      'obsidian',
      'obsidian.json',
    );

    test('the registries: Flatpak, '
        r'${XDG_CONFIG_HOME:-~/.config}, Snap', () {
      final xdg = xdgRegistry();
      final custom = p.join(home, 'cfg', 'obsidian', 'obsidian.json');
      final snap = snapRegistry();
      expect(obsidianRegistryPaths(home: home), [flatpakRegistry(), xdg, snap]);
      expect(obsidianRegistryPaths(home: home, flatpak: false), [xdg, snap]);
      expect(
        obsidianRegistryPaths(
          home: home,
          environment: {'XDG_CONFIG_HOME': p.join(home, 'cfg')},
        ),
        [flatpakRegistry(), custom, snap],
      );
      // A relative XDG_CONFIG_HOME is ignored, as the spec of XDG says.
      expect(
        obsidianRegistryPaths(
          home: home,
          environment: {'XDG_CONFIG_HOME': 'cfg'},
        )[1],
        xdg,
      );

      writeRegistry(snap, vaults([vault]));
      expect(knows(), ObsidianVaultKnown.yes);
      writeRegistry(custom, vaults([vault]));
      File(snap).deleteSync();
      expect(knows(), ObsidianVaultKnown.unknown);
      expect(
        knows(env: {'XDG_CONFIG_HOME': p.join(home, 'cfg')}),
        ObsidianVaultKnown.yes,
      );
    });

    test('every registry there is read: one left by a deb or an AppImage '
        'removed (they leave ~/.config) does not hide the Snap\'s', () {
      writeRegistry(xdgRegistry(), vaults([p.join(home, 'Note')]));
      writeRegistry(snapRegistry(), vaults([vault]));
      expect(knows(), ObsidianVaultKnown.yes);
      // Whatever the order: the Flatpak's that does not know it either.
      writeRegistry(flatpakRegistry(), vaults([p.join(home, 'Note')]));
      expect(knows(), ObsidianVaultKnown.yes);
    });

    test('no only when every registry there reads and says no; one that does '
        'not read makes it «non lo so»', () {
      writeRegistry(xdgRegistry(), vaults(['/altro']));
      writeRegistry(snapRegistry(), vaults([p.join(home, 'Note')]));
      expect(knows(), ObsidianVaultKnown.no);
      writeRegistry(flatpakRegistry(), '{');
      expect(knows(), ObsidianVaultKnown.unknown);
      // One that knows it still answers yes.
      writeRegistry(snapRegistry(), vaults([vault]));
      expect(knows(), ObsidianVaultKnown.yes);
    });

    test('a registry left by an uninstalled Flatpak is not read: '
        '`flatpak uninstall` keeps ~/.var/app, and the Obsidian in use is '
        'another', () {
      flatpakDesktop().deleteSync();
      writeRegistry(flatpakRegistry(), vaults([p.join(home, 'Note')]));
      final xdg = p.join(home, '.config', 'obsidian', 'obsidian.json');
      writeRegistry(xdg, vaults([vault]));
      expect(knows(), ObsidianVaultKnown.yes);
      writeRegistry(xdg, vaults([p.join(home, 'Note')]));
      expect(knows(), ObsidianVaultKnown.no);
      // Installed again, the Flatpak's registry is the first read.
      flatpakDesktop().createSync();
      writeRegistry(flatpakRegistry(), vaults([vault]));
      expect(knows(), ObsidianVaultKnown.yes);
    });

    test('only a leftover Flatpak registry: «non lo so», so the sheet '
        'offers «Prova comunque»', () {
      flatpakDesktop().deleteSync();
      writeRegistry(flatpakRegistry(), vaults([p.join(home, 'Note')]));
      expect(knows(), ObsidianVaultKnown.unknown);
    });

    test('a Flatpak installed where XDG_DATA_HOME or FLATPAK_USER_DIR says: '
        'its registry, under ~/.var/app whatever they say, answers', () {
      flatpakDesktop().deleteSync();
      writeRegistry(flatpakRegistry(), vaults([vault]));
      final data = p.join(home, 'dati');
      File(
        p.join(
          data,
          'flatpak',
          'exports',
          'share',
          'applications',
          'md.obsidian.Obsidian.desktop',
        ),
      ).createSync(recursive: true);
      expect(knows(env: {'XDG_DATA_HOME': data}), ObsidianVaultKnown.yes);
      expect(
        knows(env: {'FLATPAK_USER_DIR': p.join(data, 'flatpak')}),
        ObsidianVaultKnown.yes,
      );
      expect(knows(), ObsidianVaultKnown.unknown);
    });

    test('the registry is only read', () {
      writeRegistry(flatpakRegistry(), vaults([vault]));
      final file = File(flatpakRegistry());
      final before = file.readAsStringSync();
      final stamp = file.lastModifiedSync();
      knows();
      expect(file.readAsStringSync(), before);
      expect(file.lastModifiedSync(), stamp);
    });
  });

  group('whether it is the Flatpak (§9.1)', () {
    test('the user\'s or the system\'s exported .desktop', () {
      final system = p.join(home, 'var-lib-flatpak', 'exports');
      bool flatpak() => isFlatpakObsidian(home: home, systemExports: system);
      expect(flatpak(), isFalse);

      final user = File(
        p.join(
          home,
          '.local',
          'share',
          'flatpak',
          'exports',
          'share',
          'applications',
          'md.obsidian.Obsidian.desktop',
        ),
      )..createSync(recursive: true);
      expect(flatpak(), isTrue);
      user.deleteSync();

      File(
        p.join(system, 'share', 'applications', 'md.obsidian.Obsidian.desktop'),
      ).createSync(recursive: true);
      expect(flatpak(), isTrue);
    });

    test(
      'the user\'s installation is where Flatpak keeps it: '
      r'$FLATPAK_USER_DIR, else ${XDG_DATA_HOME:-~/.local/share}/flatpak',
      () {
        final system = p.join(home, 'none');
        File desktopIn(String installation) => File(
          p.join(
            installation,
            'exports',
            'share',
            'applications',
            'md.obsidian.Obsidian.desktop',
          ),
        );
        bool flatpak(Map<String, String> environment) => isFlatpakObsidian(
          home: home,
          environment: environment,
          systemExports: system,
        );

        final data = p.join(home, 'dati');
        desktopIn(p.join(data, 'flatpak')).createSync(recursive: true);
        expect(flatpak(const {}), isFalse);
        expect(flatpak({'XDG_DATA_HOME': data}), isTrue);
        // A relative one is ignored, as the spec of XDG says.
        expect(flatpak({'XDG_DATA_HOME': 'dati'}), isFalse);

        final custom = p.join(home, 'fp');
        expect(flatpak({'FLATPAK_USER_DIR': custom}), isFalse);
        desktopIn(custom).createSync(recursive: true);
        expect(flatpak({'FLATPAK_USER_DIR': custom}), isTrue);
        // FLATPAK_USER_DIR set, XDG_DATA_HOME's installation is not the
        // user's: Flatpak does not look there.
        desktopIn(custom).deleteSync();
        expect(
          flatpak({'FLATPAK_USER_DIR': custom, 'XDG_DATA_HOME': data}),
          isFalse,
        );
        // Empty, it is not set.
        expect(
          flatpak({'FLATPAK_USER_DIR': '', 'XDG_DATA_HOME': data}),
          isTrue,
        );
      },
    );

    test('a dangling link (Obsidian removed) is not it', () {
      final apps = p.join(
        home,
        '.local',
        'share',
        'flatpak',
        'exports',
        'share',
        'applications',
      );
      Directory(apps).createSync(recursive: true);
      Link(
        p.join(apps, 'md.obsidian.Obsidian.desktop'),
      ).createSync(p.join(home, 'gone.desktop'));
      expect(
        isFlatpakObsidian(home: home, systemExports: p.join(home, 'none')),
        isFalse,
      );
    });
  });

  group('the URIs (§9.3)', () {
    test('a note: %20 for the spaces, never «+», every part encoded', () {
      final uri = obsidianOpenUri(
        '/home/u/Documents/BrainiacPlus Vault/x y.md',
      );
      expect(
        uri.toString(),
        'obsidian://open?path=%2Fhome%2Fu%2FDocuments%2FBrainiacPlus%20Vault'
        '%2Fx%20y.md',
      );
      expect(uri.toString(), isNot(contains('+')));
      expect(uri.scheme, 'obsidian');
      expect(uri.host, 'open');
    });

    test('what a name may hold reaches Obsidian whole', () {
      const path = '/home/u/Vault/città é/n#1|x+y&z=w?.md';
      final text = obsidianOpenUri(path).toString();
      expect(text, isNot(contains('+')));
      expect(text, isNot(contains(' ')));
      expect(text.split('?').length, 2);
      expect(text, contains('n%231%7Cx%2By%26z%3Dw%3F.md'));
      // Obsidian decodes it with decodeURIComponent.
      expect(Uri.decodeComponent(text.split('path=').last), path);
    });

    test('a Bases view: the file, %23 and the view\'s name', () {
      expect(
        obsidianOpenUri(
          '/home/u/Documents/BrainiacPlus Vault/Esecuzioni.base',
          view: 'Da guardare',
        ).toString(),
        'obsidian://open?path=%2Fhome%2Fu%2FDocuments%2FBrainiacPlus%20Vault'
        '%2FEsecuzioni.base%23Da%20guardare',
      );
    });

    test('the path is the one chosen, not resolved', () {
      final real = Directory(p.join(home, 'real'))..createSync();
      final link = Link(p.join(home, 'link'))..createSync(real.path);
      expect(
        Uri.decodeComponent(
          obsidianOpenUri(p.join(link.path, 'a.md')).toString().split('=').last,
        ),
        p.join(home, 'link', 'a.md'),
      );
    });

    test('the window of the vaults', () {
      expect(obsidianChooseVaultUri.toString(), 'obsidian://choose-vault');
    });
  });

  group('opening', () {
    test('Obsidian first, as an external application; then the default '
        'handler', () async {
      final calls = <(Uri, bool)>[];
      final uri = obsidianOpenUri('/v/a.md');
      expect(
        await launchObsidian(
          uri,
          open: (u, {required external}) async {
            calls.add((u, external));
            return true;
          },
        ),
        isTrue,
      );
      expect(calls, [(uri, true)]);

      calls.clear();
      expect(
        await launchObsidian(
          uri,
          open: (u, {required external}) async {
            calls.add((u, external));
            return !external;
          },
        ),
        isTrue,
      );
      expect(calls, [(uri, true), (uri, false)]);
    });

    test('a launcher that throws: logged, not propagated', () async {
      final logged = <String>[];
      final ok = await launchObsidian(
        obsidianChooseVaultUri,
        open: (u, {required external}) =>
            throw PlatformExceptionLike('no handler'),
        logger: logged.add,
      );
      expect(ok, isFalse);
      expect(logged.single, contains('obsidian://choose-vault'));
      expect(logged.single, contains('no handler'));
    });

    test('nobody opens it: false, and logged', () async {
      final logged = <String>[];
      expect(
        await launchObsidian(
          obsidianChooseVaultUri,
          open: (u, {required external}) async => false,
          logger: logged.add,
        ),
        isFalse,
      );
      expect(logged, hasLength(1));
    });

    test('installed is whether a handler of obsidian:// is there; a check '
        'that throws says no', () async {
      final asked = <Uri>[];
      expect(
        await obsidianInstalled(
          canLaunch: (u) async {
            asked.add(u);
            return true;
          },
        ),
        isTrue,
      );
      expect(asked.single.scheme, 'obsidian');
      expect(await obsidianInstalled(canLaunch: (u) async => false), isFalse);
      expect(
        await obsidianInstalled(canLaunch: (u) => throw StateError('x')),
        isFalse,
      );
    });

    test('openFolder runs xdg-open with the path as its one argument, '
        'never a shell line', () async {
      final started = <(String, List<String>, ProcessStartMode)>[];
      const path = r'/home/u/Documents/BrainiacPlus Vault; rm -rf $HOME';
      final ok = await openFolder(
        path,
        start: (exe, args, {mode = ProcessStartMode.normal}) async {
          started.add((exe, args, mode));
          return _Started();
        },
      );
      expect(ok, isTrue);
      expect(started.single.$1, 'xdg-open');
      expect(started.single.$2, [path]);
      expect(started.single.$3, ProcessStartMode.detached);
    });

    test('openFolder: a relative path or one that reads as an option is '
        'refused; a start that throws is logged', () async {
      var starts = 0;
      Future<Process> count(
        String exe,
        List<String> args, {
        ProcessStartMode mode = ProcessStartMode.normal,
      }) async {
        starts++;
        return _Started();
      }

      expect(await openFolder('Documents', start: count), isFalse);
      expect(await openFolder('--help', start: count), isFalse);
      expect(starts, 0);

      final logged = <String>[];
      expect(
        await openFolder(
          '/home/u/v',
          start: (exe, args, {mode = ProcessStartMode.normal}) =>
              throw const ProcessException('xdg-open', [], 'not found'),
          logger: logged.add,
        ),
        isFalse,
      );
      expect(logged.single, contains('not found'));
    });
  });
}

/// An exception like the plugin's, without the plugin.
class PlatformExceptionLike implements Exception {
  PlatformExceptionLike(this.message);
  final String message;
  @override
  String toString() => 'PlatformExceptionLike($message)';
}
