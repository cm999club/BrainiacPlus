import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:brainiac_plus/core/providers/linux_desktop_integration_provider.dart';
import 'package:brainiac_plus/core/services/linux_desktop_integration.dart';
import 'package:brainiac_plus/core/theme/app_theme.dart';
import 'package:brainiac_plus/features/ai_assistant/research/notebooklm_client.dart';
import 'package:brainiac_plus/features/ai_assistant/research/research_providers.dart';
import 'package:brainiac_plus/features/ai_assistant/vault/obsidian_app.dart';
import 'package:brainiac_plus/features/ai_assistant/vault/vault_exporter.dart';
import 'package:brainiac_plus/features/ai_assistant/vault/vault_manifest.dart';
import 'package:brainiac_plus/features/ai_assistant/vault/vault_names.dart';
import 'package:brainiac_plus/features/ai_assistant/vault/vault_plan.dart';
import 'package:brainiac_plus/features/ai_assistant/vault/vault_settings.dart';
import 'package:brainiac_plus/features/ai_assistant/vault/vault_sync.dart';
import 'package:brainiac_plus/features/ai_assistant/vault/vault_writer.dart';
import 'package:brainiac_plus/features/ai_assistant/vault/widgets/obsidian_first_open_sheet.dart';
import 'package:brainiac_plus/features/ai_assistant/vault/widgets/vault_settings_card.dart';
import 'package:brainiac_plus/features/dashboard/controllers/projects_provider.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/screens/tabs/tools_tab.dart';
import 'package:brainiac_plus/features/settings/services/extended_settings_storage.dart';
import 'package:brainiac_plus/features/settings/widgets/settings_action.dart';
import 'package:brainiac_plus/features/settings/widgets/settings_spacing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

// F6 spec §10, §3.1, §9.3 and §16 commit 20: the «Vault Obsidian» card
// under Impostazioni → Strumenti, group PROGETTI E MEMORIA (with its own
// «VAULT OBSIDIAN» label elsewhere). Off, only the switch; on, the folder and
// — until the vault exists — the checks of §3.1 with «Crea il vault»;
// then the status, the problems in the words of §10, «Apri in Obsidian»,
// «Rigenera» and «Apri la cartella». The vaults are real, made from the
// invented fixture test/fixtures/vault/memory.json in a temporary folder;
// the queue, Obsidian and the file manager are fakes.
//
// With VAULT_CARD_PNG=<folder> the last group also draws the Strumenti tab
// with the system's fonts, at 800×600 and 1366×768, in three states.

/// The queue, as the card sees it: its state set by the test, its calls
/// recorded. [onCreate] makes the vault, as the real one would.
class FakeSync extends VaultSyncController {
  FakeSync(VaultSyncState initial)
    : super(export: (_) async => null, enabled: () async => true) {
    state = initial;
  }

  final calls = <String>[];
  VaultReport? Function()? onCreate;
  DateTime at = DateTime.utc(2026, 10, 19, 10);

  void set(VaultSyncState next) => state = next;

  @override
  Future<VaultReport?> regenerate() async {
    calls.add('regenerate');
    return state.report;
  }

  @override
  Future<VaultReport?> create() async {
    calls.add('create');
    final report = onCreate?.call();
    if (report != null) state = VaultSyncState(report: report, at: at);
    return report;
  }

  @override
  Future<VaultReport?> relink() async {
    calls.add('relink');
    return state.report;
  }
}

/// A store holding [value].
class MemoryStore implements VaultSettingsStore {
  MemoryStore([this.value]);

  String? value;

  @override
  Future<String?> read() async => value;

  @override
  Future<void> write(String value) async => this.value = value;
}

class _NullStorage extends ExtendedSettingsStorage {
  @override
  Future<ExtendedAppSettings?> load() async => null;
  @override
  Future<void> save(ExtendedAppSettings settings) async {}
}

class _FixedSettings extends ExtendedSettingsController {
  _FixedSettings() : super(_NullStorage()) {
    state = const ExtendedAppSettings(linuxAutostartEnabled: false);
  }
}

class _FixedAutostart extends LinuxAutostartController {
  _FixedAutostart() : super(LinuxDesktopIntegration(), isLinux: true) {
    state = const LinuxAutostartResult(
      outcome: LinuxAutostartOutcome.disabledVerified,
      message: 'Avvio automatico spento.',
    );
  }
}

/// Obsidian is a Flatpak of the system's on this machine: whether it is the
/// Flatpak cannot change in a test.
final systemFlatpakObsidian = File(
  '/var/lib/flatpak/exports/share/applications/md.obsidian.Obsidian.desktop',
).existsSync();

/// Europe/Rome in October 2026, before the 25th.
final rome = fixedOffsetWallClock(const Duration(hours: 2));

const fixtureHome = '/home/utente';
const rete7 = '$fixtureHome/agent_workspace/rete7';
final now = DateTime.utc(2026, 10, 19, 10, 2);

late Map<String, dynamic> fixtureGraph;

void main() {
  late Directory tmp;
  late String home;
  late String documents;
  late String defaultRoot;
  late String memoryFile;
  late List<Uri> launched;
  late List<String> openedFolders;
  late MemoryStore store;
  String? picked;

  setUpAll(() {
    fixtureGraph =
        jsonDecode(File('test/fixtures/vault/memory.json').readAsStringSync())
            as Map<String, dynamic>;
  });

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('vault_card_');
    home = tmp.resolveSymbolicLinksSync();
    documents = p.join(home, 'Documents');
    Directory(documents).createSync();
    defaultRoot = p.join(documents, vaultDefaultFolderName);
    memoryFile = p.join(home, '.brainiac', 'knowledge_graph.json');
    launched = [];
    openedFolders = [];
    store = MemoryStore();
    picked = null;
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  /// A vault at [root] as «Crea il vault» makes it, for [memory].
  VaultReport makeVault(String root, {String? memory, bool create = true}) =>
      exportVaultNow(
        VaultRequest(
          root: root,
          input: VaultInput(
            graph: fixtureGraph,
            memory: memory ?? memoryFile,
            home: fixtureHome,
            projects: const [VaultProject(rete7)],
            agentWorkspace: '$fixtureHome/agent_workspace',
            wallClock: rome,
          ),
          create: create,
          rules: const VaultRootRules(temporary: []),
        ),
      );

  void settingsAre(VaultSettings settings) =>
      store.value = jsonEncode(settings.toJson());

  List<Override> overrides({
    required FakeSync sync,
    bool installed = true,
    bool Function()? installedNow,
    bool supported = true,
    VaultRootContext? context,
    VaultRootContext Function()? contextNow,
    VaultRootRules rules = const VaultRootRules(temporary: []),
    ObsidianVaultKnown known = ObsidianVaultKnown.yes,
  }) => [
    vaultSupportedProvider.overrideWithValue(supported),
    vaultSettingsStoreProvider.overrideWithValue(store),
    vaultSyncProvider.overrideWith((ref) => sync),
    vaultPlacesProvider.overrideWithValue(
      () async => VaultPlaces(
        home: home,
        documents: documents,
        support: p.join(home, '.local', 'share', 'app'),
      ),
    ),
    vaultMemoryPathProvider.overrideWithValue(memoryFile),
    vaultRootContextProvider.overrideWith(
      (ref) async =>
          contextNow?.call() ??
          context ??
          VaultRootContext(
            home: home,
            memory: memoryFile,
            projectRoots: [p.join(home, 'sviluppo')],
            agentWorkspace: p.join(home, 'BrainiacPlus', 'agent_workspace'),
          ),
    ),
    vaultRootRulesProvider.overrideWithValue(rules),
    vaultCardDiskReaderProvider.overrideWithValue(
      (root, memory) async => readVaultCardDisk(root, memory: memory),
    ),
    vaultClockProvider.overrideWithValue(() => now),
    vaultFolderPickerProvider.overrideWithValue(() async => picked),
    obsidianInstalledProvider.overrideWith(
      (ref) async => installedNow?.call() ?? installed,
    ),
    obsidianLauncherProvider.overrideWithValue((uri) async {
      launched.add(uri);
      return true;
    }),
    // What Obsidian knows is the test's: its own registry is not read.
    obsidianVaultKnownProvider.overrideWithValue((vault, home) async => known),
    folderOpenerProvider.overrideWithValue((path) async {
      openedFolders.add(path);
      return true;
    }),
  ];

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.pump();
    }
  }

  /// The section alone on the settings page's background: [section], the
  /// one of Generali by default, with its label.
  Future<FakeSync> pump(
    WidgetTester tester, {
    VaultSyncState state = const VaultSyncState(),
    bool installed = true,
    bool Function()? installedNow,
    bool supported = true,
    VaultRootContext? context,
    VaultRootContext Function()? contextNow,
    VaultRootRules rules = const VaultRootRules(temporary: []),
    ObsidianVaultKnown known = ObsidianVaultKnown.yes,
    Widget section = const VaultSettingsSection(),
  }) async {
    tester.view.physicalSize = const Size(800, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final sync = FakeSync(state);
    await tester.pumpWidget(
      ProviderScope(
        overrides: overrides(
          sync: sync,
          installed: installed,
          installedNow: installedNow,
          supported: supported,
          context: context,
          contextNow: contextNow,
          rules: rules,
          known: known,
        ),
        child: MaterialApp(
          theme: AppTheme.darkTheme,
          home: Scaffold(
            body: DecoratedBox(
              decoration: AppTheme.backgroundGradient(true),
              child: ListView(
                padding: SettingsSpacing.page,
                children: [section],
              ),
            ),
          ),
        ),
      ),
    );
    await settle(tester);
    return sync;
  }

  Finder key(String k) => find.byKey(ValueKey(k));

  SettingsAction action(WidgetTester tester, String k) =>
      tester.widget<SettingsAction>(key(k));

  group('off', () {
    testWidgets('only the switch and its sentence', (tester) async {
      settingsAre(const VaultSettings());
      await pump(tester);

      expect(find.text('VAULT OBSIDIAN'), findsOneWidget);
      expect(key('vault.switch'), findsOneWidget);
      expect(find.text('Vault Obsidian'), findsOneWidget);
      expect(
        find.textContaining('l\'app non legge mai quello che scrivi lì'),
        findsOneWidget,
      );
      for (final k in [
        'vault.folder',
        'vault.create',
        'vault.status',
        'vault.open',
        'vault.regenerate',
        'vault.pointer',
      ]) {
        expect(key(k), findsNothing, reason: k);
      }
      expect(tester.widget<Switch>(find.byType(Switch)).value, isFalse);
    });

    testWidgets('turning it on shows the folder; with a vault there, a full '
        'export runs', (tester) async {
      settingsAre(const VaultSettings());
      makeVault(defaultRoot);
      final sync = await pump(tester);

      await tester.tap(key('vault.switch'));
      await settle(tester);
      expect(key('vault.folder'), findsOneWidget);
      expect(jsonDecode(store.value!)['enabled'], isTrue);
      expect(sync.calls, ['regenerate']);
    });

    testWidgets('turning it on with a vault whose manifest was lost: the '
        'full export that rebuilds it runs too', (tester) async {
      settingsAre(const VaultSettings());
      makeVault(defaultRoot);
      File(vaultManifestPath(defaultRoot)).deleteSync();
      final sync = await pump(tester);

      await tester.tap(key('vault.switch'));
      await settle(tester);
      expect(sync.calls, ['regenerate']);
    });

    testWidgets('on Android there is no section', (tester) async {
      settingsAre(const VaultSettings(enabled: true));
      await pump(tester, supported: false);
      expect(find.text('VAULT OBSIDIAN'), findsNothing);
      expect(key('vault.switch'), findsNothing);
      expect(find.byType(Switch), findsNothing);
    });

    // Strumenti → PROGETTI E MEMORIA: the group's header says where the
    // card is, so no label of its own, and a card's gap above it, not a
    // group's.
    testWidgets('under a group header: the card without its label, a '
        'card\'s gap above', (tester) async {
      settingsAre(const VaultSettings());
      await pump(tester, section: const VaultSettingsSection(label: false));

      expect(find.text('VAULT OBSIDIAN'), findsNothing);
      expect(key('vault.switch'), findsOneWidget);
      final gap = tester.widget<SizedBox>(
        find
            .descendant(
              of: find.byType(VaultSettingsSection),
              matching: find.byType(SizedBox),
            )
            .first,
      );
      expect(gap.height, SettingsSpacing.cardGap);
      expect(
        tester.getTopLeft(find.byType(VaultSettingsCard)).dy,
        SettingsSpacing.page.top + SettingsSpacing.cardGap,
      );
    });

    testWidgets('by default, its label and a group\'s gap', (tester) async {
      settingsAre(const VaultSettings());
      await pump(tester);

      expect(find.text('VAULT OBSIDIAN'), findsOneWidget);
      final gap = tester.widget<SizedBox>(
        find
            .descendant(
              of: find.byType(VaultSettingsSection),
              matching: find.byType(SizedBox),
            )
            .first,
      );
      expect(gap.height, SettingsSpacing.groupGap);
    });
  });

  group('on, before the vault', () {
    testWidgets('the default folder and «Crea il vault»; once made, the '
        'status and the actions', (tester) async {
      settingsAre(const VaultSettings(enabled: true));
      final sync = await pump(tester);

      expect(
        tester.widget<Text>(key('vault.folder')).data,
        '~/Documents/BrainiacPlus Vault',
      );
      expect(
        find.text('La cartella è tua: backup e sincronizzazioni la vedono.'),
        findsOneWidget,
      );
      expect(find.text('Crea il vault'), findsOneWidget);
      expect(action(tester, 'vault.create').onPressed, isNotNull);
      expect(key('vault.check'), findsNothing);
      expect(key('vault.status'), findsNothing);
      expect(key('vault.pointer'), findsOneWidget);

      sync.onCreate = () => makeVault(defaultRoot);
      await tester.tap(key('vault.create'));
      await settle(tester);
      expect(sync.calls, ['create']);
      expect(File(vaultManifestPath(defaultRoot)).existsSync(), isTrue);
      expect(key('vault.create'), findsNothing);
      expect(key('vault.status'), findsOneWidget);
      expect(key('vault.open'), findsOneWidget);
      // Made, the folder is the chosen one: gone later, it says so.
      expect(jsonDecode(store.value!)['root'], defaultRoot);
    });

    testWidgets('«Cambia…» takes the folder chosen', (tester) async {
      settingsAre(const VaultSettings(enabled: true));
      final chosen = p.join(home, 'Vault mio');
      Directory(chosen).createSync();
      picked = chosen;
      await pump(tester);
      await tester.tap(key('vault.change'));
      await settle(tester);
      expect(tester.widget<Text>(key('vault.folder')).data, '~/Vault mio');
      expect(jsonDecode(store.value!)['root'], chosen);
      expect(action(tester, 'vault.create').onPressed, isNotNull);
    });

    // Each check of §3.1: its sentence, and «Crea» disabled.
    final checks =
        <
          String,
          ({
            String Function(String home) root,
            void Function(String home)? before,
            VaultRootContext Function(String home, String memory)? context,
            VaultRootRules Function(String home)? rules,
            String sentence,
          })
        >{
          'temporary': (
            root: (h) => p.join(h, 'tmpx', 'v'),
            before: null,
            context: null,
            rules: (h) => VaultRootRules(temporary: [p.join(h, 'tmpx')]),
            sentence:
                'È una cartella temporanea: Obsidian non la vede e '
                'sparirebbe al riavvio.',
          ),
          'insideProjects': (
            root: (h) => p.join(h, 'sviluppo', 'vault'),
            before: null,
            context: null,
            rules: null,
            sentence:
                'Gli agenti scrivono qui: scegli una cartella fuori dai '
                'progetti.',
          ),
          'insideGit': (
            root: (h) => p.join(h, 'repo', 'vault'),
            before: (h) => Directory(
              p.join(h, 'repo', '.git'),
            ).createSync(recursive: true),
            context: null,
            rules: null,
            sentence: 'È dentro un repository git: finirebbe in git status.',
          ),
          'insideVault': (
            root: (h) => p.join(h, 'vaults', 'mio'),
            before: (h) => Directory(
              p.join(h, 'vaults', '.obsidian'),
            ).createSync(recursive: true),
            context: null,
            rules: null,
            sentence:
                'È dentro un vault Obsidian che usi già. Per ora il vault di '
                'BrainiacPlus è una cartella sua: scegline una fuori.',
          ),
          'flatpakHidden': (
            // Outside the home, where the Flatpak does not look.
            root: (h) => '$h-fuori',
            before: null,
            context: (h, m) =>
                VaultRootContext(home: h, memory: m, flatpak: true),
            rules: null,
            sentence: 'Obsidian non la vedrebbe.',
          ),
          'notAFolder': (
            root: (h) => p.join(h, 'un file'),
            before: (h) => File(p.join(h, 'un file')).writeAsStringSync('x'),
            context: null,
            rules: null,
            sentence: 'È un file, non una cartella.',
          ),
          'notEmpty': (
            root: (h) => p.join(h, 'piena'),
            before: (h) => File(p.join(h, 'piena', 'appunti.md'))
              ..parent.createSync()
              ..writeAsStringSync('miei'),
            context: null,
            rules: null,
            sentence: 'Ci sono già dei file tuoi.',
          ),
        };
    for (final MapEntry(key: name, value: c) in checks.entries) {
      testWidgets('$name: its sentence, and «Crea» disabled', (tester) async {
        c.before?.call(home);
        // A folder picked in the dialog exists.
        final root = c.root(home);
        if (FileSystemEntity.typeSync(root) == FileSystemEntityType.notFound) {
          Directory(root).createSync(recursive: true);
          addTearDown(() {
            if (!p.isWithin(home, root)) Directory(root).deleteSync();
          });
        }
        settingsAre(VaultSettings(enabled: true, root: root));
        await pump(
          tester,
          context: c.context?.call(home, memoryFile),
          rules: c.rules?.call(home) ?? const VaultRootRules(temporary: []),
        );
        expect(find.text(c.sentence), findsOneWidget);
        expect(key('vault.check'), findsOneWidget);
        expect(action(tester, 'vault.create').onPressed, isNull);
      });
    }

    testWidgets('a folder chosen and gone: «La cartella del vault non c\'è '
        'più» with «Ricrea la cartella»', (tester) async {
      final gone = p.join(home, 'Vault sparito');
      settingsAre(VaultSettings(enabled: true, root: gone));
      final sync = await pump(tester);
      expect(find.text('La cartella del vault non c\'è più'), findsOneWidget);
      expect(key('vault.create'), findsNothing);
      await tester.tap(key('vault.problem.missing.action'));
      await settle(tester);
      expect(sync.calls, ['create']);
    });

    testWidgets('a folder gone where it could not be made again: the '
        'sentence, and «Ricrea» disabled', (tester) async {
      final gone = p.join(home, 'tmpx', 'Vault sparito');
      settingsAre(VaultSettings(enabled: true, root: gone));
      await pump(
        tester,
        rules: VaultRootRules(temporary: [p.join(home, 'tmpx')]),
      );
      expect(find.text('La cartella del vault non c\'è più'), findsOneWidget);
      expect(find.textContaining('È una cartella temporanea'), findsOneWidget);
      expect(action(tester, 'vault.problem.missing.action').onPressed, isNull);
    });
  });

  group('on, with the vault', () {
    testWidgets('the status from the manifest and the last report', (
      tester,
    ) async {
      final made = makeVault(defaultRoot);
      // The manifest says when it was written.
      final read = readVaultManifest(defaultRoot) as ManifestLoaded;
      saveVaultManifest(
        defaultRoot,
        read.manifest.copyWith(
          exportedAt: now.subtract(const Duration(minutes: 2)),
        ),
      );
      settingsAre(const VaultSettings(enabled: true));
      await pump(
        tester,
        state: VaultSyncState(
          report: made,
          at: now.subtract(const Duration(minutes: 2)),
        ),
      );
      final disk = readVaultCardDisk(defaultRoot, memory: memoryFile);
      expect(disk.views, 3);
      expect(disk.boards, 1);
      expect(
        tester.widget<Text>(key('vault.status')).data,
        '${disk.notes} note · 3 viste · 1 board · aggiornato 2 min fa',
      );
      expect(find.text('Aggiornato'), findsOneWidget);
      expect(find.byKey(const ValueKey('vault.problem.changed')), findsNothing);
    });

    for (final (status, pill) in [
      (VaultExportStatus.busy, 'Fermo'),
      (VaultExportStatus.failed, 'Non riuscito'),
      (VaultExportStatus.otherMemory, 'Fermo'),
    ]) {
      testWidgets('«aggiornato» is when the vault was last written, the '
          'manifest\'s: an export that wrote nothing (${status.name}) does '
          'not make it «ora»', (tester) async {
        makeVault(
          defaultRoot,
          memory: status == VaultExportStatus.otherMemory
              ? p.join(home, 'altra', '.brainiac', 'knowledge_graph.json')
              : null,
        );
        final read = readVaultManifest(defaultRoot) as ManifestLoaded;
        saveVaultManifest(
          defaultRoot,
          read.manifest.copyWith(
            exportedAt: now.subtract(const Duration(days: 1)),
          ),
        );
        settingsAre(const VaultSettings(enabled: true));
        await pump(
          tester,
          state: VaultSyncState(
            report: VaultReport(status: status),
            at: now,
          ),
        );
        expect(find.text(pill), findsOneWidget);
        expect(
          tester.widget<Text>(key('vault.status')).data,
          endsWith(' · aggiornato 1 g fa'),
        );
      });
    }

    testWidgets('a vault whose manifest was lost is still the vault: the row '
        'says the registry is rebuilt at the next export, and «Rigenera» '
        'does it', (tester) async {
      makeVault(defaultRoot);
      File(vaultManifestPath(defaultRoot)).deleteSync();
      settingsAre(const VaultSettings(enabled: true));
      final sync = await pump(tester);

      expect(key('vault.create'), findsNothing);
      expect(key('vault.check'), findsNothing);
      expect(key('vault.problem.manifest'), findsOneWidget);
      expect(
        find.text(
          'Il registro del vault non c\'è più: lo ricostruisco alla '
          'prossima esportazione',
        ),
        findsOneWidget,
      );
      await tester.tap(key('vault.regenerate'));
      await settle(tester);
      expect(sync.calls, ['regenerate']);
    });

    testWidgets('a vault whose manifest was lost: no counts and no «Mai '
        'scritto» from a registry that is not there, and «Togli le note '
        'dell\'app» waits for «Rigenera» — it would turn the vault off and '
        'remove nothing', (tester) async {
      makeVault(defaultRoot);
      File(vaultManifestPath(defaultRoot)).deleteSync();
      settingsAre(const VaultSettings(enabled: true));
      await pump(tester);

      expect(key('vault.status'), findsNothing);
      expect(find.text('Mai scritto'), findsNothing);
      expect(find.text('Da ricostruire'), findsOneWidget);
      expect(action(tester, 'vault.remove').onPressed, isNull);
      expect(
        find.text(
          'Senza il registro non so quali note sono dell\'app: prima '
          '«Rigenera»',
        ),
        findsOneWidget,
      );
      expect(action(tester, 'vault.regenerate').onPressed, isNotNull);
    });

    testWidgets('a manifest that does not read: no counts either, and the '
        'removal still says why it removed nothing', (tester) async {
      makeVault(defaultRoot);
      File(vaultManifestPath(defaultRoot)).writeAsStringSync('{"schema": 99}');
      settingsAre(const VaultSettings(enabled: true));
      await pump(tester);

      expect(key('vault.status'), findsNothing);
      expect(find.text('Mai scritto'), findsNothing);
      expect(find.text('Da ricostruire'), findsOneWidget);
      expect(action(tester, 'vault.remove').onPressed, isNotNull);
    });

    testWidgets('the problems, in the words of §10; a tap lists the paths', (
      tester,
    ) async {
      makeVault(defaultRoot);
      // Two run notes removed by the user: gone, not written again.
      final runs = Directory(
        p.join(defaultRoot, 'esecuzioni'),
      ).listSync(recursive: true).whereType<File>().toList();
      runs.take(2).forEach((f) => f.deleteSync());
      makeVault(defaultRoot, create: false);

      settingsAre(const VaultSettings(enabled: true));
      await pump(
        tester,
        state: VaultSyncState(
          report: const VaultReport(
            changed: [
              'esecuzioni/2026-10/a.md',
              'esecuzioni/2026-10/b.md',
              'progetti/rete7.md',
              'Esecuzioni.base',
              'Riepiloghi.base',
              'canvas/rete7.canvas',
            ],
            foreign: ['riepiloghi/2026-10-18.md'],
          ),
          at: now,
          codeIssues: const [
            VaultCodeIssue('/home/u/sviluppo/bp', VaultCodeProblem.scanFailed),
          ],
        ),
      );

      for (final (k, text) in [
        ('changed', '3 note cambiate da te: non le aggiorno'),
        ('views', 'Viste personalizzate da te'),
        ('board', 'Board di rete7 sistemata da te'),
        ('foreign', '1 file tuo con lo stesso nome: saltato'),
        ('gone', '2 note tolte da te'),
        ('code', 'Scansione di bp incompleta: non tolgo note'),
      ]) {
        expect(
          find.descendant(
            of: key('vault.problem.$k'),
            matching: find.text(text),
          ),
          findsOneWidget,
          reason: k,
        );
      }
      expect(find.text('esecuzioni/2026-10/a.md'), findsNothing);
      await tester.tap(find.text('3 note cambiate da te: non le aggiorno'));
      await settle(tester);
      expect(find.text('esecuzioni/2026-10/a.md'), findsOneWidget);
      expect(find.text('progetti/rete7.md'), findsOneWidget);
    });

    testWidgets('a vault of another memory: the row says whose, and «Collega» '
        'asks first', (tester) async {
      final other = p.join(home, 'altra', '.brainiac', 'knowledge_graph.json');
      makeVault(defaultRoot, memory: other);
      settingsAre(const VaultSettings(enabled: true));
      final sync = await pump(tester);
      expect(
        find.text(
          'Vault di un\'altra memoria (~/altra/.brainiac); questa istanza '
          'usa ~/.brainiac',
        ),
        findsOneWidget,
      );
      expect(find.text('Fermo'), findsOneWidget);
      await tester.tap(key('vault.problem.otherMemory.action'));
      await settle(tester);
      expect(find.text('Collegare il vault a questa memoria?'), findsOneWidget);
      expect(sync.calls, isEmpty);
      await tester.tap(key('vault.relink.confirm'));
      await settle(tester);
      expect(sync.calls, ['relink']);
    });

    testWidgets('another instance writing, and an export that broke', (
      tester,
    ) async {
      makeVault(defaultRoot);
      settingsAre(const VaultSettings(enabled: true));
      final sync = await pump(
        tester,
        state: const VaultSyncState(
          report: VaultReport(status: VaultExportStatus.busy),
        ),
      );
      expect(find.text('Un\'altra istanza sta scrivendo qui'), findsOneWidget);
      sync.set(const VaultSyncState(error: 'disco pieno'));
      await settle(tester);
      expect(
        find.text('L\'ultima esportazione non è riuscita: disco pieno'),
        findsOneWidget,
      );
      expect(find.text('Non riuscito'), findsOneWidget);
    });

    testWidgets('«Rigenera» with its sentence; «In corso…» while an export '
        'runs', (tester) async {
      makeVault(defaultRoot);
      settingsAre(const VaultSettings(enabled: true));
      final sync = await pump(tester);
      expect(
        find.text(
          'Riscrive le note dell\'app; quelle che hai cambiato restano tue',
        ),
        findsOneWidget,
      );
      await tester.tap(key('vault.regenerate'));
      await settle(tester);
      expect(sync.calls, ['regenerate']);

      sync.set(const VaultSyncState(running: true));
      await settle(tester);
      expect(find.text('In corso…'), findsOneWidget);
      expect(action(tester, 'vault.regenerate').busy, isTrue);
      expect(action(tester, 'vault.change').onPressed, isNull);
    });

    testWidgets('the pointer to Osservabilità', (tester) async {
      makeVault(defaultRoot);
      settingsAre(const VaultSettings(enabled: true));
      await pump(tester);
      expect(
        find.text(
          'Grafana e Prometheus sono in Impostazioni → Sistema → '
          'Osservabilità.',
        ),
        findsOneWidget,
      );
    });

    testWidgets('«Apri in Obsidian» opens the index; «Apri la cartella» the '
        'folder', (tester) async {
      makeVault(defaultRoot);
      settingsAre(const VaultSettings(enabled: true));
      await pump(tester);
      expect(key('vault.openReason'), findsNothing);
      await tester.tap(key('vault.open'));
      await tester.tap(key('vault.openFolder'));
      await settle(tester);
      expect(launched, [
        obsidianOpenUri(p.join(defaultRoot, 'BrainiacPlus.md')),
      ]);
      expect(launched.single.toString(), contains('BrainiacPlus%20Vault'));
      expect(openedFolders, [defaultRoot]);
    });

    // §9.2, commit 21: the card goes the one way of every «Obsidian» button.
    testWidgets('«Apri in Obsidian» on a vault Obsidian does not know yet: '
        'the sheet of the first time, nothing launched', (tester) async {
      makeVault(defaultRoot);
      settingsAre(const VaultSettings(enabled: true));
      await pump(tester, known: ObsidianVaultKnown.no);
      await tester.tap(key('vault.open'));
      await tester.pumpAndSettle();
      expect(key('obsidian.firstOpen'), findsOneWidget);
      expect(
        find.descendant(
          of: key('obsidian.firstOpen.folder'),
          matching: find.text('~/Documents/BrainiacPlus Vault'),
        ),
        findsOneWidget,
      );
      expect(launched, isEmpty);
    });

    testWidgets('without Obsidian «Apri in Obsidian» is disabled, with the '
        'reason; the folder still opens', (tester) async {
      makeVault(defaultRoot);
      settingsAre(const VaultSettings(enabled: true));
      await pump(tester, installed: false);
      expect(action(tester, 'vault.open').onPressed, isNull);
      expect(
        find.text(
          'Obsidian non risulta installato: il vault resta una cartella di '
          'Markdown.',
        ),
        findsOneWidget,
      );
      expect(action(tester, 'vault.openFolder').onPressed, isNotNull);
    });

    testWidgets('Obsidian installed while the app runs: the card opened '
        'again sees it', (tester) async {
      makeVault(defaultRoot);
      settingsAre(const VaultSettings(enabled: true));
      tester.view.physicalSize = const Size(800, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      var installed = false;
      final open = ValueNotifier(true);
      addTearDown(open.dispose);
      await tester.pumpWidget(
        ProviderScope(
          overrides: overrides(
            sync: FakeSync(const VaultSyncState()),
            installedNow: () => installed,
          ),
          child: MaterialApp(
            theme: AppTheme.darkTheme,
            home: Scaffold(
              body: ValueListenableBuilder<bool>(
                valueListenable: open,
                builder: (context, open, _) => open
                    ? ListView(children: const [VaultSettingsSection()])
                    : const SizedBox.shrink(),
              ),
            ),
          ),
        ),
      );
      await settle(tester);
      expect(key('vault.openReason'), findsOneWidget);
      expect(action(tester, 'vault.open').onPressed, isNull);

      // `flatpak install md.obsidian.Obsidian`, then back to the settings.
      open.value = false;
      await settle(tester);
      installed = true;
      open.value = true;
      await settle(tester);
      expect(key('vault.openReason'), findsNothing);
      expect(action(tester, 'vault.open').onPressed, isNotNull);
    });

    testWidgets('Obsidian installed while the card stays open: back to the '
        'window, the card sees it', (tester) async {
      makeVault(defaultRoot);
      settingsAre(const VaultSettings(enabled: true));
      var installed = false;
      await pump(tester, installedNow: () => installed);
      expect(key('vault.openReason'), findsOneWidget);
      expect(action(tester, 'vault.open').onPressed, isNull);

      // `flatpak install md.obsidian.Obsidian` in a terminal, then back to
      // the Settings left open.
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      installed = true;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await settle(tester);
      expect(key('vault.openReason'), findsNothing);
      expect(action(tester, 'vault.open').onPressed, isNotNull);
    });

    testWidgets('the Flatpak installed while the card stays open: back to '
        'the window, the checks of §3.1 know it', (tester) async {
      // Outside the home, where the Flatpak does not look.
      final outside = '$home-fuori';
      Directory(outside).createSync();
      addTearDown(() => Directory(outside).deleteSync());
      settingsAre(VaultSettings(enabled: true, root: outside));
      var flatpak = false;
      await pump(
        tester,
        contextNow: () =>
            VaultRootContext(home: home, memory: memoryFile, flatpak: flatpak),
      );
      expect(key('vault.check'), findsNothing);
      expect(action(tester, 'vault.create').onPressed, isNotNull);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      flatpak = true;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await settle(tester);
      expect(find.text('Obsidian non la vedrebbe.'), findsOneWidget);
      expect(action(tester, 'vault.create').onPressed, isNull);
    });
  });

  group('the folder checks, opened again', () {
    test('whether Obsidian is the Flatpak is asked again when the card '
        'opens again: the checks of §3.1 know a Flatpak installed while the '
        'app runs', () async {
      final c = ProviderContainer(
        overrides: [
          vaultPlacesProvider.overrideWithValue(
            () async => VaultPlaces(
              home: home,
              documents: documents,
              support: p.join(home, '.local', 'share', 'app'),
            ),
          ),
          vaultMemoryPathProvider.overrideWithValue(memoryFile),
          workspaceProjectsProvider.overrideWith((ref) async => const []),
          extendedSettingsProvider.overrideWith((ref) => _FixedSettings()),
        ],
      );
      addTearDown(c.dispose);

      /// The context, as a card opened now reads it; then the card closes.
      Future<VaultRootContext> opened() async {
        final card = c.listen(vaultRootContextProvider.future, (_, _) {});
        final context = await card.read();
        card.close();
        await pumpEventQueue();
        return context;
      }

      expect((await opened()).flatpak, isFalse);
      File(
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
      ).createSync(recursive: true);
      expect((await opened()).flatpak, isTrue);
    }, skip: systemFlatpakObsidian);

    test('a Flatpak installed where XDG_DATA_HOME says is known to the '
        'checks of §3.1', () async {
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
      final c = ProviderContainer(
        overrides: [
          vaultPlacesProvider.overrideWithValue(
            () async => VaultPlaces(
              home: home,
              documents: documents,
              support: p.join(home, '.local', 'share', 'app'),
              environment: {'XDG_DATA_HOME': data},
            ),
          ),
          vaultMemoryPathProvider.overrideWithValue(memoryFile),
          workspaceProjectsProvider.overrideWith((ref) async => const []),
          extendedSettingsProvider.overrideWith((ref) => _FixedSettings()),
        ],
      );
      addTearDown(c.dispose);
      final card = c.listen(vaultRootContextProvider.future, (_, _) {});
      addTearDown(card.close);
      expect((await card.read()).flatpak, isTrue);
    });
  });

  group('the words for one and for many', () {
    VaultCardDisk disk({List<String> gone = const []}) => VaultCardDisk(
      folder: true,
      manifest: VaultCardManifest.loaded,
      gone: gone,
      notes: 1,
      views: 1,
      boards: 0,
    );

    List<String> texts(VaultReport report, {List<String> gone = const []}) => [
      for (final x in vaultProblems(
        disk(gone: gone),
        VaultSyncState(report: report),
        home: '/home/u',
      ))
        x.text,
    ];

    test('one', () {
      expect(
        texts(
          const VaultReport(changed: ['a.md', 'V.base'], foreign: ['x.md']),
          gone: ['g.md'],
        ),
        [
          '1 nota cambiata da te: non la aggiorno',
          'Vista personalizzata da te',
          '1 file tuo con lo stesso nome: saltato',
          '1 nota tolta da te',
        ],
      );
      expect(vaultStatusLine(disk()), '1 nota · 1 vista · 0 board');
    });

    test('many', () {
      expect(
        texts(
          const VaultReport(
            changed: ['canvas/a.canvas', 'canvas/b.canvas', 'canvas/c.canvas'],
            foreign: ['x.md', 'y.md'],
            errors: [VaultIssue('z.md', 'permessi negati')],
          ),
          gone: ['g.md', 'h.md'],
        ),
        [
          '1 file non scritto',
          'Board di a, b e c sistemate da te',
          '2 file tuoi con lo stesso nome: saltati',
          '2 note tolte da te',
        ],
      );
    });

    test('nothing to say: no problem', () {
      expect(texts(const VaultReport()), isEmpty);
    });

    test('«aggiornato» a week ago or more is the local day: the manifest\'s '
        'time is UTC', () {
      // 23:30 UTC is the next day east of Greenwich, 00:30 UTC the day
      // before west of it (on a machine at UTC both read the same).
      var at = DateTime.utc(2026, 10, 10, 23, 30);
      if (at.toLocal().timeZoneOffset.isNegative) {
        at = DateTime.utc(2026, 10, 11, 0, 30);
      }
      final local = at.toLocal();
      expect(
        vaultStatusLine(disk(), at: at, now: DateTime.utc(2026, 10, 25, 12)),
        '1 nota · 1 vista · 0 board · aggiornato '
        '${local.day}/${local.month}/${local.year}',
      );
    });
  });

  // The acceptance PNGs, with the system's fonts: only on request.
  final pngDir = Platform.environment['VAULT_CARD_PNG'];
  group('PNG of the Strumenti tab', () {
    // Linux's typography: Roboto, which this machine does not have, then
    // Ubuntu — what the app draws with here.
    final linux = TargetPlatformVariant.only(TargetPlatform.linux);

    setUpAll(() async {
      Future<void> load(String family, List<String> files) async {
        final loader = FontLoader(family);
        for (final f in files) {
          loader.addFont(
            Future.value(ByteData.sublistView(File(f).readAsBytesSync())),
          );
        }
        await loader.load();
      }

      // flutter_tester answers «Roboto» with its own boxes, and does not
      // look further: Ubuntu's glyphs go under that name too, which is
      // what the app shows on a machine without Roboto. A style with no
      // family at all (the primary button's label) still gets the
      // tester's boxes: its default font cannot be replaced.
      const ubuntu = '/usr/share/fonts/truetype/ubuntu';
      for (final family in ['Roboto', 'Ubuntu']) {
        await load(family, [
          for (final w in ['L', 'R', 'M', 'B']) '$ubuntu/Ubuntu-$w.ttf',
        ]);
      }
      // What Ubuntu has no glyph for («→»), as fontconfig finds it.
      const dejavu = '/usr/share/fonts/truetype/dejavu';
      await load('DejaVu Sans', [
        '$dejavu/DejaVuSans.ttf',
        '$dejavu/DejaVuSans-Bold.ttf',
      ]);
      await load('monospace', [
        '/usr/share/fonts/truetype/dejavu/DejaVuSansMono.ttf',
        '/usr/share/fonts/truetype/dejavu/DejaVuSansMono-Bold.ttf',
      ]);
      final config =
          jsonDecode(File('.dart_tool/package_config.json').readAsStringSync())
              as Map<String, dynamic>;
      final lucide = (config['packages'] as List).cast<Map>().firstWhere(
        (x) => x['name'] == 'lucide_icons_flutter',
      );
      final lucideRoot = Uri.parse(lucide['rootUri'] as String).toFilePath();
      await load('packages/lucide_icons_flutter/Lucide', [
        p.join(lucideRoot, 'assets', 'lucide.ttf'),
      ]);
    });

    Future<void> shoot(
      WidgetTester tester,
      String name,
      Size size, {
      VaultSyncState state = const VaultSyncState(),
    }) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final sync = FakeSync(state);
      const boundary = ValueKey('png');
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            ...overrides(sync: sync),
            extendedSettingsProvider.overrideWith((ref) => _FixedSettings()),
            linuxAutostartControllerProvider.overrideWith(
              (ref) => _FixedAutostart(),
            ),
            // The tab's «Ricerca» probes `nlm` (the user's Google account)
            // and SearXNG as it is built: neither from a test.
            notebookLmClientProvider.overrideWithValue(
              NotebookLmClient(
                run: (_, _) async => ProcessResult(1, 0, '[]', ''),
              ),
            ),
            searxngProbeProvider.overrideWithValue((_) async => false),
          ],
          child: RepaintBoundary(
            key: boundary,
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: AppTheme.darkTheme,
              home: Scaffold(
                body: DecoratedBox(
                  decoration: AppTheme.backgroundGradient(true),
                  child: const ToolsTab(),
                ),
              ),
            ),
          ),
        ),
      );
      await settle(tester);
      // The card's switch at the window's top, as the user scrolls to it:
      // the vault is the tab's last card, under the PROGETTI E MEMORIA
      // header (no label of its own), and the list builds lazily.
      final vault = find.byKey(const ValueKey('vault.switch'));
      await tester.scrollUntilVisible(
        vault,
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.ensureVisible(vault);
      await tester.pumpAndSettle();
      await tester.runAsync(() async {
        final render = tester.renderObject<RenderRepaintBoundary>(
          find.byKey(boundary),
        );
        final image = await render.toImage();
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        File(
          p.join(
            pngDir!,
            '$name-${size.width.toInt()}x${size.height.toInt()}.png',
          ),
        ).writeAsBytesSync(bytes!.buffer.asUint8List());
      });
    }

    for (final size in const [Size(800, 600), Size(1366, 768)]) {
      testWidgets('off at $size', (tester) async {
        settingsAre(const VaultSettings());
        await shoot(tester, 'off', size);
      }, variant: linux);

      testWidgets('just created at $size', (tester) async {
        final made = makeVault(defaultRoot);
        settingsAre(VaultSettings(enabled: true, root: defaultRoot));
        await shoot(
          tester,
          'created',
          size,
          state: VaultSyncState(report: made, at: now),
        );
      }, variant: linux);

      testWidgets('with problems at $size', (tester) async {
        makeVault(defaultRoot);
        final runs = Directory(
          p.join(defaultRoot, 'esecuzioni'),
        ).listSync(recursive: true).whereType<File>().toList();
        runs.take(2).forEach((f) => f.deleteSync());
        makeVault(defaultRoot, create: false);
        settingsAre(VaultSettings(enabled: true, root: defaultRoot));
        await shoot(
          tester,
          'problems',
          size,
          state: VaultSyncState(
            report: const VaultReport(
              changed: [
                'esecuzioni/2026-10/2026-10-14 01.55 rete7.md',
                'esecuzioni/2026-10/2026-10-13 21.17 rete7.md',
                'progetti/rete7.md',
                'Esecuzioni.base',
                'canvas/rete7.canvas',
              ],
              foreign: ['riepiloghi/2026-10-18.md'],
            ),
            at: now.subtract(const Duration(minutes: 2)),
            codeIssues: const [
              VaultCodeIssue(
                '/home/u/sviluppo/verdeurbano',
                VaultCodeProblem.tooManyFiles,
                files: 2341,
                limit: 2000,
              ),
            ],
          ),
        );
      }, variant: linux);
    }
  }, skip: pngDir == null ? 'set VAULT_CARD_PNG=<folder> to draw them' : null);
}
