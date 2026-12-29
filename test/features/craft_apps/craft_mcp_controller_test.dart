import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_server_config.dart';
import 'package:brainiac_plus/features/craft_apps/craft_appimage_cli.dart';
import 'package:brainiac_plus/features/craft_apps/craft_mcp.dart';
import 'package:brainiac_plus/features/craft_apps/craft_mcp_controller.dart';
import 'package:brainiac_plus/features/craft_apps/craft_suite.dart';
import 'package:brainiac_plus/features/craft_apps/craft_suite_provider.dart';
import 'package:brainiac_plus/features/craft_apps/craft_suite_service.dart';
import 'package:brainiac_plus/features/dashboard/controllers/projects_provider.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/services/extended_settings_storage.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// La chiave di ExtendedSettingsStorage: il file delle impostazioni vero,
/// letto e scritto attraverso il mock di SharedPreferences.
const _key = 'extended_app_settings';

const _home = '/home/u';

/// Un server che l'utente ha aggiunto a mano: la suite non deve toccarlo.
const _git = McpServerConfig(
  name: 'git',
  command: 'uvx',
  args: ['mcp-server-git'],
  trusted: true,
);

CraftApp _app(String id) => craftAppById(id)!;

/// Un disco che non accetta scritture: le letture passano dal mock.
class _ReadOnlyStorage extends ExtendedSettingsStorage {
  @override
  Future<void> save(ExtendedAppSettings settings) async =>
      throw Exception('disco pieno');
}

/// Le app che ci sono su questo computer, già lette.
class _Installed extends CraftSuiteController {
  _Installed(this.apps) : super(CraftSuiteService());

  final Map<String, CraftInstall> apps;

  @override
  Future<void> refresh() async =>
      state = CraftSuiteState(loaded: true, installed: apps);
}

/// Mai le app del computer che esegue la prova: ne cambierebbero l'esito.
final _noApps = craftSuiteProvider.overrideWith((ref) => _Installed(const {}));

/// Un container con [settings] già lette dal disco, come all'avvio.
Future<ProviderContainer> _loaded(ExtendedAppSettings settings) async {
  SharedPreferences.setMockInitialValues({_key: jsonEncode(settings.toJson())});
  final container = ProviderContainer(overrides: [_noApps]);
  addTearDown(container.dispose);
  container.read(extendedSettingsProvider);
  await Future<void>.delayed(Duration.zero);
  expect(container.read(extendedSettingsProvider.notifier).isLoaded, isTrue);
  return container;
}

List<McpServerConfig> _servers(ProviderContainer c) =>
    c.read(extendedSettingsProvider).mcpServers;

/// Quello che è finito sul disco, riletto come lo rileggerà l'app.
Future<List<McpServerConfig>> _saved() async {
  final prefs = await SharedPreferences.getInstance();
  final raw = prefs.getString(_key)!;
  return ExtendedAppSettings.fromJson(
    jsonDecode(raw) as Map<String, dynamic>,
  ).mcpServers;
}

void main() {
  group('setCraftAgentEnabled', () {
    test('accesa: il server della suite si aggiunge in coda, con le radici '
        'dei progetti, ed è salvato su disco', () async {
      final c = await _loaded(const ExtendedAppSettings(mcpServers: [_git]));

      final clashes = await setCraftAgentEnabled(
        c.read,
        'photocraft',
        true,
        home: _home,
      );

      expect(clashes, isEmpty);
      final expected = craftMcpServer(
        _app('photocraft'),
        effectiveProjectRoots(home: _home),
      );
      expect(_servers(c), [_git, expected]);
      expect(expected.trusted, isFalse);
      expect(enabledCraftIds(_servers(c)), {'photocraft'});
      expect(await _saved(), [_git, expected]);
    });

    test(
      'le radici aggiunte nelle impostazioni diventano --filesystem',
      () async {
        final c = await _loaded(
          const ExtendedAppSettings(projectRoots: ['/srv/lavori']),
        );

        await setCraftAgentEnabled(c.read, 'gridcraft', true, home: _home);

        expect(
          _servers(c).single.args,
          containsAll([
            '--filesystem=$_home/BrainiacPlus/agent_workspace',
            '--filesystem=$_home/sviluppo',
            '--filesystem=/srv/lavori',
          ]),
        );
      },
    );

    test('spenta: toglie solo quel server; gli altri della suite e quelli '
        'dell\'utente restano, la fiducia data compresa', () async {
      final roots = effectiveProjectRoots(home: _home);
      final c = await _loaded(
        ExtendedAppSettings(
          mcpServers: [
            craftMcpServer(_app('photocraft'), roots, trusted: true),
            _git,
            craftMcpServer(_app('wordcraft'), roots),
          ],
        ),
      );

      final clashes = await setCraftAgentEnabled(
        c.read,
        'wordcraft',
        false,
        home: _home,
      );

      expect(clashes, isEmpty);
      expect(_servers(c), [
        craftMcpServer(_app('photocraft'), roots, trusted: true),
        _git,
      ]);
      expect(await _saved(), _servers(c));
    });

    test(
      'accesa e poi spenta: gli altri server della suite restano come '
      'sono, anche quello spento in Impostazioni con la sua fiducia',
      () async {
        // Il server parcheggiato in Impostazioni (spento, fidato) usciva alla
        // prima scrittura dello switch di un'altra app, e la fiducia con lui.
        final roots = effectiveProjectRoots(home: _home);
        final stored = [
          craftMcpServer(_app('photocraft'), roots, trusted: true),
          craftMcpServer(
            _app('gridcraft'),
            roots,
            trusted: true,
          ).copyWith(enabled: false),
          _git,
        ];
        final c = await _loaded(ExtendedAppSettings(mcpServers: stored));

        await setCraftAgentEnabled(c.read, 'wordcraft', true, home: _home);

        expect(_servers(c), [
          ...stored,
          craftMcpServer(_app('wordcraft'), roots),
        ]);
        expect(await _saved(), _servers(c));

        await setCraftAgentEnabled(c.read, 'wordcraft', false, home: _home);

        expect(_servers(c), stored);
        expect(await _saved(), stored);
      },
    );

    test('un server dell\'utente con lo stesso nome: lo dice, non lo tocca '
        'e non scrive niente', () async {
      const mine = McpServerConfig(
        name: 'photocraft',
        command: 'npx',
        args: ['photo-mcp'],
      );
      final c = await _loaded(const ExtendedAppSettings(mcpServers: [mine]));
      final before = _servers(c);

      final clashes = await setCraftAgentEnabled(
        c.read,
        'photocraft',
        true,
        home: _home,
      );

      expect(clashes, ['photocraft']);
      expect(identical(_servers(c), before), isTrue);
      expect(await _saved(), [mine]);
    });

    test('prima che le impostazioni siano lette dal disco: errore, e niente '
        'scritto sopra quelle salvate', () async {
      // La lista sarebbe fatta dai valori di default: salvarla cancellerebbe
      // i server dell'utente.
      SharedPreferences.setMockInitialValues({
        _key: jsonEncode(
          const ExtendedAppSettings(mcpServers: [_git]).toJson(),
        ),
      });
      final c = ProviderContainer(overrides: [_noApps]);
      addTearDown(c.dispose);

      await expectLater(
        setCraftAgentEnabled(c.read, 'photocraft', true, home: _home),
        throwsStateError,
      );
      await Future<void>.delayed(Duration.zero);

      expect(c.read(extendedSettingsProvider.notifier).isLoaded, isTrue);
      expect(_servers(c), [_git]);
      expect(await _saved(), [_git]);
    });

    test('il launcher e un nome ignoto non hanno un server MCP: errore, '
        'niente scritto', () async {
      final c = await _loaded(const ExtendedAppSettings(mcpServers: [_git]));

      await expectLater(
        setCraftAgentEnabled(c.read, craftLauncher.id, true, home: _home),
        throwsArgumentError,
      );
      await expectLater(
        setCraftAgentEnabled(c.read, 'nessuna', true, home: _home),
        throwsArgumentError,
      );
      expect(_servers(c), [_git]);
    });
  });

  group('craftMcpRootsSyncProvider', () {
    // Il provider usa la HOME vera, come la scansione dei progetti.
    final home = Platform.environment['HOME'] ?? Directory.current.path;

    test('cambiare le radici dei progetti riscrive i server della suite e '
        'lascia com\'è quello dell\'utente', () async {
      final roots = effectiveProjectRoots(home: home);
      final c = await _loaded(
        ExtendedAppSettings(
          mcpServers: [
            _git,
            craftMcpServer(_app('photocraft'), roots, trusted: true),
          ],
        ),
      );
      c.read(craftMcpRootsSyncProvider);

      final settings = c.read(extendedSettingsProvider);
      await c
          .read(extendedSettingsProvider.notifier)
          .setSettings(settings.copyWith(projectRoots: ['/srv/lavori']));
      await Future<void>.delayed(Duration.zero);

      final newRoots = effectiveProjectRoots(
        home: home,
        extra: ['/srv/lavori'],
      );
      expect(_servers(c), [
        _git,
        craftMcpServer(_app('photocraft'), newRoots, trusted: true),
      ]);
      expect(_servers(c).last.args, contains('--filesystem=/srv/lavori'));
      expect(_servers(c).last.hint, contains('/srv/lavori'));
      expect(await _saved(), _servers(c));
    });

    test('leggere le impostazioni dal disco non è un cambio di radici: '
        'niente si riscrive, niente si accende o si toglie', () async {
      final roots = effectiveProjectRoots(home: home);
      // gridcraft: spento dall'utente e fidato. Se il caricamento contasse
      // come un cambio di radici (la lista letta è un'altra istanza, e qui
      // anche un altro valore) il giro lo ricostruirebbe sulle radici di
      // oggi, e una scrittura "della suite" lo toglierebbe del tutto.
      final stored = [
        craftMcpServer(_app('photocraft'), roots),
        craftMcpServer(
          _app('gridcraft'),
          roots,
          trusted: true,
        ).copyWith(enabled: false),
      ];
      SharedPreferences.setMockInitialValues({
        _key: jsonEncode(
          ExtendedAppSettings(
            projectRoots: const ['/srv/lavori'],
            mcpServers: stored,
          ).toJson(),
        ),
      });
      final c = ProviderContainer(overrides: [_noApps]);
      addTearDown(c.dispose);

      // Si ascolta PRIMA che il disco risponda: è l'ordine dell'avvio.
      c.read(craftMcpRootsSyncProvider);
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);

      expect(c.read(extendedSettingsProvider.notifier).isLoaded, isTrue);
      expect(c.read(extendedSettingsProvider).projectRoots, ['/srv/lavori']);
      expect(_servers(c), stored);
      expect(await _saved(), stored);
    });

    test('un cambio vero di radici non accende né spegne: il server spento '
        'e fidato resta tale, con --filesystem e avviso nuovi', () async {
      final roots = effectiveProjectRoots(home: home);
      final c = await _loaded(
        ExtendedAppSettings(
          mcpServers: [
            craftMcpServer(_app('photocraft'), roots),
            craftMcpServer(
              _app('gridcraft'),
              roots,
              trusted: true,
            ).copyWith(enabled: false),
          ],
        ),
      );
      c.read(craftMcpRootsSyncProvider);

      final settings = c.read(extendedSettingsProvider);
      await c
          .read(extendedSettingsProvider.notifier)
          .setSettings(settings.copyWith(projectRoots: ['/srv/lavori']));
      await Future<void>.delayed(Duration.zero);

      final newRoots = effectiveProjectRoots(
        home: home,
        extra: ['/srv/lavori'],
      );
      final grid = _servers(c).last;
      expect(_servers(c), hasLength(2));
      expect(grid.name, 'gridcraft');
      expect(grid.enabled, isFalse);
      expect(grid.trusted, isTrue);
      expect(grid.args, contains('--filesystem=/srv/lavori'));
      expect(grid.hint, contains('/srv/lavori'));
      expect(_servers(c), [
        craftMcpServer(_app('photocraft'), newRoots),
        craftMcpServer(
          _app('gridcraft'),
          newRoots,
          trusted: true,
        ).copyWith(enabled: false),
      ]);
      expect(await _saved(), _servers(c));
    });

    test(
      'un salvataggio che fallisce non diventa un errore non gestito',
      () async {
        // La riscrittura gira in un microtask staccato: senza un catchError il
        // suo errore non arrivava a nessuno (e qui farebbe fallire il test).
        final roots = effectiveProjectRoots(home: home);
        SharedPreferences.setMockInitialValues({
          _key: jsonEncode(
            ExtendedAppSettings(
              mcpServers: [craftMcpServer(_app('photocraft'), roots)],
            ).toJson(),
          ),
        });
        final c = ProviderContainer(
          overrides: [
            _noApps,
            extendedSettingsStorageProvider.overrideWithValue(
              _ReadOnlyStorage(),
            ),
          ],
        );
        addTearDown(c.dispose);
        c.read(craftMcpRootsSyncProvider);
        await Future<void>.delayed(Duration.zero);
        expect(c.read(extendedSettingsProvider.notifier).isLoaded, isTrue);

        final settings = c.read(extendedSettingsProvider);
        await expectLater(
          c
              .read(extendedSettingsProvider.notifier)
              .setSettings(settings.copyWith(projectRoots: ['/srv/lavori'])),
          throwsException,
        );
        await Future<void>.delayed(Duration.zero);

        // La riscrittura è avvenuta; è il suo salvataggio a non esserci.
        expect(_servers(c).single.args, contains('--filesystem=/srv/lavori'));
      },
    );

    test('senza server della suite non riscrive la lista', () async {
      final c = await _loaded(const ExtendedAppSettings(mcpServers: [_git]));
      c.read(craftMcpRootsSyncProvider);
      final before = _servers(c);

      final settings = c.read(extendedSettingsProvider);
      await c
          .read(extendedSettingsProvider.notifier)
          .setSettings(settings.copyWith(projectRoots: ['/srv/lavori']));
      await Future<void>.delayed(Duration.zero);

      expect(identical(_servers(c), before), isTrue);
    });

    // La guardia propria del listener: senza, il giro dopo la riscriverebbe
    // comunque, e l'uguaglianza della riscrittura nasconderebbe la sua
    // assenza. Qui i server sono di radici vecchie apposta.
    test('una lista nuova con le stesse radici non fa nessun giro', () async {
      final c = await _loaded(
        ExtendedAppSettings(
          projectRoots: const ['/srv/lavori'],
          mcpServers: [
            craftMcpServer(_app('pdfcraft'), const ['/radice/di/ieri']),
          ],
        ),
      );
      c.read(craftMcpRootsSyncProvider);
      final before = _servers(c);

      final settings = c.read(extendedSettingsProvider);
      await c
          .read(extendedSettingsProvider.notifier)
          .setSettings(settings.copyWith(projectRoots: ['/srv/lavori']));
      await Future<void>.delayed(Duration.zero);

      expect(identical(_servers(c), before), isTrue);
    });

    test('con le radici già giuste non riscrive la lista', () async {
      final roots = effectiveProjectRoots(home: home, extra: ['/srv/lavori']);
      final c = await _loaded(
        ExtendedAppSettings(
          projectRoots: const ['/srv/lavori'],
          mcpServers: [craftMcpServer(_app('pdfcraft'), roots)],
        ),
      );
      c.read(craftMcpRootsSyncProvider);
      final before = _servers(c);

      // Una scrittura diversa («/srv/lavori/» con lo slash) delle stesse
      // radici effettive: il listener scatta, il risultato è identico, e
      // non si salva.
      final settings = c.read(extendedSettingsProvider);
      await c
          .read(extendedSettingsProvider.notifier)
          .setSettings(settings.copyWith(projectRoots: ['/srv/lavori/']));
      await Future<void>.delayed(Duration.zero);

      expect(identical(_servers(c), before), isTrue);
    });

    test('le app lette dal computer: il server salvato con un preset vecchio '
        'si rifà, dalla AppImage se il Launcher l\'ha installata così; '
        'un\'app che non c\'è resta com\'era', () async {
      final folder = Directory.systemTemp.createTempSync('craft');
      addTearDown(() => folder.deleteSync(recursive: true));
      final image = File('${folder.path}/WordCraft.AppImage')
        ..writeAsStringSync('app');
      final roots = effectiveProjectRoots(home: home);
      McpServerConfig old(String id) => craftMcpServer(
        _app(id),
        roots,
        trusted: true,
      ).copyWith(args: ['run', _app(id).flatpakId, 'mcp', '--vecchio']);
      SharedPreferences.setMockInitialValues({
        _key: jsonEncode(
          ExtendedAppSettings(
            mcpServers: [old('vectorcraft'), old('wordcraft'), old('pdfcraft')],
          ).toJson(),
        ),
      });
      final c = ProviderContainer(
        overrides: [
          craftSuiteProvider.overrideWith(
            (ref) => _Installed({
              'vectorcraft': const CraftInstall(
                version: '0.27.0',
                installation: 'user',
              ),
              'wordcraft': CraftInstall(
                version: '0.22.0',
                installation: 'user',
                kind: CraftInstallKind.appImage,
                path: image.path,
              ),
            }),
          ),
          craftAppImageCliProvider.overrideWithValue(
            (_) => CraftAppImageCli(
              home: folder.path,
              bwrap: image.path,
              run: (_, args, dir) async {
                File('$dir/squashfs-root/${args.last}')
                  ..createSync(recursive: true)
                  ..writeAsStringSync('cli');
                return ProcessResult(0, 0, '', '');
              },
            ),
          ),
        ],
      );
      addTearDown(c.dispose);
      c.read(craftMcpRootsSyncProvider);
      bool done() => _servers(c).any((s) => s.command == kCraftBwrap);
      for (var i = 0; i < 50 && !done(); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }

      final [vector, word, pdf] = _servers(c);
      expect(vector, craftMcpServer(_app('vectorcraft'), roots, trusted: true));
      expect(word.command, kCraftBwrap);
      expect(
        word.args,
        contains('${folder.path}/.brainiac/craft_cli/wordcraft/wordcraft-cli'),
      );
      expect(word.trusted, isTrue);
      expect(pdf.args, contains('--vecchio'));
    });
  });
}
