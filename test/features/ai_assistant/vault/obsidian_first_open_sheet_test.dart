import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:brainiac_plus/core/theme/app_theme.dart';
import 'package:brainiac_plus/features/ai_assistant/vault/obsidian_app.dart';
import 'package:brainiac_plus/features/ai_assistant/vault/vault_settings.dart';
import 'package:brainiac_plus/features/ai_assistant/vault/vault_sync.dart';
import 'package:brainiac_plus/features/ai_assistant/vault/vault_writer.dart';
import 'package:brainiac_plus/features/ai_assistant/vault/widgets/obsidian_first_open_sheet.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

// F6 spec §9.2, §9.3 and §16 commit 21: the one way every «Obsidian» button
// goes. A vault Obsidian knows opens the note; one it does not know yet
// gets the sheet that says how to open the folder once («Apri Obsidian»,
// «Copia il percorso», «Riprova»); an unreadable registry adds «Prova
// comunque»; a note not on disk yet is written first. The registry is
// real — Obsidian's Flatpak file, in a temporary home — and read only;
// the queue and the launcher are fakes.
//
// With VAULT_SHEET_PNG=<folder> the last group also draws the sheet with
// the system's fonts, at 800×600 and 1366×768: the folder unknown, after a
// «Riprova» that still did not find it, and with the registry unreadable.

/// The queue: [flush] recorded, and [onFlush] doing what an export would.
class FakeSync extends VaultSyncController {
  FakeSync() : super(export: (_) async => null, enabled: () async => true);

  final calls = <String>[];
  void Function()? onFlush;

  @override
  Future<VaultReport?> flush() async {
    calls.add('flush');
    onFlush?.call();
    return null;
  }
}

class MemoryStore implements VaultSettingsStore {
  MemoryStore(this.value);

  String? value;

  @override
  Future<String?> read() async => value;

  @override
  Future<void> write(String value) async => this.value = value;
}

/// Obsidian is a Flatpak of the system's on this machine: a registry under
/// `~/.var/app` is then never a leftover.
final systemFlatpakObsidian = File(
  '/var/lib/flatpak/exports/share/applications/md.obsidian.Obsidian.desktop',
).existsSync();

void main() {
  late Directory tmp;
  late String home;
  late String documents;
  late String vault;
  late List<String> events;
  late FakeSync sync;
  late int placesReads;
  late int placesFailures;

  /// What says Obsidian is the Flatpak (§9.1), in the invented home.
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

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('obsidian_first_open_');
    home = tmp.resolveSymbolicLinksSync();
    documents = p.join(home, 'Documents');
    vault = p.join(documents, vaultDefaultFolderName);
    Directory(vault).createSync(recursive: true);
    File(
      p.join(vault, 'BrainiacPlus.md'),
    ).writeAsStringSync('# BrainiacPlus\n');
    events = [];
    sync = FakeSync();
    placesReads = 0;
    placesFailures = 0;
    // Obsidian is the Flatpak, as on the machine of §1.4: its exported
    // .desktop, the user's.
    flatpakDesktop().createSync(recursive: true);
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  /// Obsidian's registry, where the Flatpak keeps it, in the invented home.
  File registry() => File(
    p.join(
      home,
      '.var',
      'app',
      'md.obsidian.Obsidian',
      'config',
      'obsidian',
      'obsidian.json',
    ),
  );

  void registryKnows(List<String> paths) => registry()
    ..parent.createSync(recursive: true)
    ..writeAsStringSync(
      jsonEncode({
        'vaults': {
          for (final (i, path) in paths.indexed)
            'v$i': {'path': path, 'ts': 1792315155369 + i},
        },
      }),
    );

  Future<void> pump(
    WidgetTester tester, {
    required String note,
    String? view,
  }) async {
    sync.calls.clear();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          vaultSupportedProvider.overrideWithValue(true),
          vaultSettingsStoreProvider.overrideWithValue(
            MemoryStore(
              jsonEncode(const VaultSettings(enabled: true).toJson()),
            ),
          ),
          vaultPlacesProvider.overrideWithValue(() async {
            placesReads++;
            if (placesFailures > 0) {
              placesFailures--;
              throw const ProcessException('xdg-user-dir', [
                'DOCUMENTS',
              ], 'Resource temporarily unavailable');
            }
            return VaultPlaces(
              home: home,
              documents: documents,
              support: p.join(home, '.local', 'share', 'app'),
            );
          }),
          vaultSyncProvider.overrideWith((ref) => sync),
          obsidianLauncherProvider.overrideWithValue((uri) async {
            events.add('launch $uri');
            return true;
          }),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: Consumer(
              builder: (context, ref, _) => TextButton(
                onPressed: () => openInObsidian(context, ref, note, view: view),
                child: const Text('apri'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  /// Taps «apri» and lets the checks and the sheet's animation run.
  Future<void> open(WidgetTester tester) async {
    await tester.tap(find.text('apri'));
    await tester.pumpAndSettle();
  }

  Finder key(String k) => find.byKey(ValueKey(k));

  String launchOf(String path, {String? view}) =>
      'launch ${obsidianOpenUri(path, view: view)}';

  testWidgets('a vault Obsidian knows opens the note, with no sheet', (
    tester,
  ) async {
    registryKnows(['/altro', vault]);
    await pump(tester, note: 'BrainiacPlus.md');
    await open(tester);
    expect(key('obsidian.firstOpen'), findsNothing);
    expect(events, [launchOf(p.join(vault, 'BrainiacPlus.md'))]);
    expect(events.single, contains('BrainiacPlus%20Vault'));
    expect(sync.calls, isEmpty);
  });

  testWidgets('the places are read once: a second click does not ask for '
      'the documents folder again (§8.7 — it is `xdg-user-dir`, run with '
      '`Process.runSync` on the UI isolate)', (tester) async {
    registryKnows([vault]);
    await pump(tester, note: 'BrainiacPlus.md');
    await open(tester);
    await open(tester);
    expect(events, [
      launchOf(p.join(vault, 'BrainiacPlus.md')),
      launchOf(p.join(vault, 'BrainiacPlus.md')),
    ]);
    expect(placesReads, 1);
  });

  testWidgets('a reading of the places that failed is not kept: the next '
      'click reads them again and opens the note', (tester) async {
    registryKnows([vault]);
    placesFailures = 1;
    await pump(tester, note: 'BrainiacPlus.md');
    await open(tester);
    expect(events, isEmpty);
    await open(tester);
    expect(events, [launchOf(p.join(vault, 'BrainiacPlus.md'))]);
    expect(placesReads, 2);
  });

  testWidgets('a registry left by an uninstalled Flatpak does not hide the '
      'Obsidian in use: the note opens, with no sheet', (tester) async {
    // `flatpak uninstall md.obsidian.Obsidian` keeps ~/.var/app, and with
    // it the old registry, which knows only the user's old vault.
    flatpakDesktop().deleteSync();
    registryKnows([p.join(home, 'Note')]);
    // The Obsidian in use (here the Snap) knows the vault.
    File(
        p.join(
          home,
          'snap',
          'obsidian',
          'current',
          '.config',
          'obsidian',
          'obsidian.json',
        ),
      )
      ..parent.createSync(recursive: true)
      ..writeAsStringSync(
        jsonEncode({
          'vaults': {
            'v': {'path': vault},
          },
        }),
      );
    await pump(tester, note: 'BrainiacPlus.md');
    await open(tester);
    expect(key('obsidian.firstOpen'), findsNothing);
    expect(events, [launchOf(p.join(vault, 'BrainiacPlus.md'))]);
  }, skip: systemFlatpakObsidian);

  testWidgets('a view of a Bases file goes with its name', (tester) async {
    registryKnows([vault]);
    File(p.join(vault, 'Esecuzioni.base')).writeAsStringSync('views: []\n');
    await pump(tester, note: 'Esecuzioni.base', view: 'Da guardare');
    await open(tester);
    expect(events, [
      launchOf(p.join(vault, 'Esecuzioni.base'), view: 'Da guardare'),
    ]);
    expect(events.single, endsWith('Esecuzioni.base%23Da%20guardare'));
  });

  testWidgets('a vault Obsidian does not know yet gets the sheet, and '
      'nothing is launched', (tester) async {
    registryKnows(['/altro/vault']);
    await pump(tester, note: 'BrainiacPlus.md');
    await open(tester);
    expect(key('obsidian.firstOpen'), findsOneWidget);
    expect(find.text('Obsidian non conosce ancora questo vault'), findsOne);
    expect(find.textContaining('Open folder as vault'), findsOne);
    expect(find.textContaining('Apri cartella come vault'), findsOne);
    expect(find.text('~/Documents/BrainiacPlus Vault'), findsOne);
    expect(find.textContaining('premi «Riprova»'), findsOne);
    expect(key('obsidian.firstOpen.anyway'), findsNothing);
    expect(events, isEmpty);
    // Never written (D10).
    expect(jsonDecode(registry().readAsStringSync())['vaults'], hasLength(1));
  });

  testWidgets('«Copia il percorso» copies the folder, whole', (tester) async {
    final copied = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied.add((call.arguments as Map)['text'] as String);
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    registryKnows([]);
    await pump(tester, note: 'BrainiacPlus.md');
    await open(tester);
    await tester.tap(key('obsidian.firstOpen.copy'));
    await tester.pump();
    expect(copied, [vault]);
    expect(find.text('Copiato'), findsOne);
  });

  testWidgets('«Apri Obsidian» opens its window of the vaults', (tester) async {
    registryKnows([]);
    await pump(tester, note: 'BrainiacPlus.md');
    await open(tester);
    await tester.tap(key('obsidian.firstOpen.chooseVault'));
    await tester.pump();
    expect(events, ['launch obsidian://choose-vault']);
    // The sheet stays: the user comes back to it for «Riprova».
    expect(key('obsidian.firstOpen'), findsOneWidget);
  });

  testWidgets('«Riprova» reads the registry again: still unknown, it says '
      'so; once Obsidian knows the folder, the note opens', (tester) async {
    registryKnows([]);
    await pump(tester, note: 'BrainiacPlus.md');
    await open(tester);

    await tester.tap(key('obsidian.firstOpen.retry'));
    await tester.pumpAndSettle();
    expect(key('obsidian.firstOpen'), findsOneWidget);
    expect(key('obsidian.firstOpen.notYet'), findsOneWidget);
    expect(events, isEmpty);

    // The user opened the folder as a vault: Obsidian wrote its registry.
    registryKnows([vault]);
    await tester.tap(key('obsidian.firstOpen.retry'));
    await tester.pumpAndSettle();
    expect(key('obsidian.firstOpen'), findsNothing);
    expect(events, [launchOf(p.join(vault, 'BrainiacPlus.md'))]);
  });

  testWidgets('an unreadable registry offers «Prova comunque», which opens '
      'the note', (tester) async {
    registry()
      ..parent.createSync(recursive: true)
      ..writeAsStringSync('{"vaults": {');
    await pump(tester, note: 'BrainiacPlus.md');
    await open(tester);
    expect(key('obsidian.firstOpen'), findsOneWidget);
    expect(key('obsidian.firstOpen.unknown'), findsOneWidget);
    await tester.tap(key('obsidian.firstOpen.anyway'));
    await tester.pumpAndSettle();
    expect(key('obsidian.firstOpen'), findsNothing);
    expect(events, [launchOf(p.join(vault, 'BrainiacPlus.md'))]);
  });

  testWidgets('«Chiudi» closes the sheet and opens nothing', (tester) async {
    registryKnows([]);
    await pump(tester, note: 'BrainiacPlus.md');
    await open(tester);
    await tester.tap(key('obsidian.firstOpen.close'));
    await tester.pumpAndSettle();
    expect(key('obsidian.firstOpen'), findsNothing);
    expect(events, isEmpty);
  });

  testWidgets('a note not written yet: the queue writes it first, then it '
      'opens', (tester) async {
    registryKnows([vault]);
    const note = 'esecuzioni/2026-10/2026-10-19 10.02 rete7.md';
    final path = p.join(vault, note);
    sync.onFlush = () {
      events.add('flush');
      File(path)
        ..parent.createSync(recursive: true)
        ..writeAsStringSync('---\ntipo: esecuzione\n---\n');
    };
    await pump(tester, note: note);
    await open(tester);
    expect(sync.calls, ['flush']);
    expect(events, ['flush', launchOf(path)]);
  });

  testWidgets('without the documents folder nothing opens, and nothing '
      'throws at the screen', (tester) async {
    registryKnows([vault]);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          vaultSettingsStoreProvider.overrideWithValue(
            MemoryStore(
              jsonEncode(const VaultSettings(enabled: true).toJson()),
            ),
          ),
          vaultPlacesProvider.overrideWithValue(
            () async => throw const FileSystemException('no documents'),
          ),
          vaultSyncProvider.overrideWith((ref) => sync),
          obsidianLauncherProvider.overrideWithValue((uri) async {
            events.add('launch $uri');
            return true;
          }),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: Consumer(
              builder: (context, ref, _) => TextButton(
                onPressed: () =>
                    openInObsidian(context, ref, 'BrainiacPlus.md'),
                child: const Text('apri'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('apri'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(events, isEmpty);
  });

  final pngDir = Platform.environment['VAULT_SHEET_PNG'];
  group('PNG of the sheet', () {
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

      // As the card's PNGs: Ubuntu under «Roboto» (this machine has no
      // Roboto) and under the tester's own default, «FlutterTest», which
      // a style without a family (the primary button's) falls to.
      const ubuntu = '/usr/share/fonts/truetype/ubuntu';
      for (final family in ['Roboto', 'Ubuntu', 'FlutterTest']) {
        await load(family, [
          for (final w in ['L', 'R', 'M', 'B']) '$ubuntu/Ubuntu-$w.ttf',
        ]);
      }
      const dejavu = '/usr/share/fonts/truetype/dejavu';
      await load('DejaVu Sans', [
        '$dejavu/DejaVuSans.ttf',
        '$dejavu/DejaVuSans-Bold.ttf',
      ]);
      await load('monospace', [
        '$dejavu/DejaVuSansMono.ttf',
        '$dejavu/DejaVuSansMono-Bold.ttf',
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
      bool retry = false,
    }) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      const boundary = ValueKey('png');
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            vaultSupportedProvider.overrideWithValue(true),
            vaultSettingsStoreProvider.overrideWithValue(
              MemoryStore(
                jsonEncode(const VaultSettings(enabled: true).toJson()),
              ),
            ),
            vaultPlacesProvider.overrideWithValue(
              () async => VaultPlaces(
                home: home,
                documents: documents,
                support: p.join(home, '.local', 'share', 'app'),
              ),
            ),
            vaultSyncProvider.overrideWith((ref) => sync),
            obsidianLauncherProvider.overrideWithValue((uri) async => true),
          ],
          child: RepaintBoundary(
            key: boundary,
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: AppTheme.darkTheme,
              home: Scaffold(
                body: DecoratedBox(
                  decoration: AppTheme.backgroundGradient(true),
                  child: Consumer(
                    builder: (context, ref, _) => Center(
                      child: TextButton(
                        onPressed: () =>
                            openInObsidian(context, ref, 'BrainiacPlus.md'),
                        child: const Text('apri'),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.tap(find.text('apri'));
      await tester.pumpAndSettle();
      if (retry) {
        await tester.tap(key('obsidian.firstOpen.retry'));
        await tester.pumpAndSettle();
      }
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
      testWidgets('unknown folder at $size', (tester) async {
        registryKnows(['/altro/vault']);
        await shoot(tester, 'sheet-no', size);
      }, variant: linux);

      testWidgets('after «Riprova» at $size', (tester) async {
        registryKnows(['/altro/vault']);
        await shoot(tester, 'sheet-retried', size, retry: true);
      }, variant: linux);

      testWidgets('unreadable registry at $size', (tester) async {
        registry()
          ..parent.createSync(recursive: true)
          ..writeAsStringSync('{');
        await shoot(tester, 'sheet-unknown', size);
      }, variant: linux);
    }
  }, skip: pngDir == null ? 'set VAULT_SHEET_PNG=<folder> to draw them' : null);
}
