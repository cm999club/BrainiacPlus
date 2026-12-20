import 'dart:io';

import 'package:brainiac_plus/features/dashboard/machine/cache_cleaner.dart';
import 'package:brainiac_plus/features/dashboard/machine/machine_format.dart';
import 'package:brainiac_plus/features/dashboard/widgets/machine/disk_cache_card.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// Una cache finta: elenca cartelle date, e registra cosa si svuota.
class _FakeCleaner extends CacheCleaner {
  final List<CacheEntry> entries;
  final cleared = <String>[];

  _FakeCleaner(this.entries) : super(Directory('/nonexistent/.cache'));

  @override
  Future<List<CacheEntry>> list({int limit = 12}) async => [...entries];

  @override
  Future<CacheClearResult> clear(CacheEntry entry) async {
    cleared.add(entry.name);
    entries.removeWhere((e) => e.name == entry.name);
    return CacheClearResult.done(entry.bytes);
  }
}

void main() {
  const pip = CacheEntry(
    name: 'pip',
    path: '/x/.cache/pip',
    bytes: 1048576 * 300,
  );
  const npm = CacheEntry(
    name: 'npm',
    path: '/x/.cache/npm',
    bytes: 1048576 * 2,
  );

  Future<void> pump(WidgetTester tester, CacheCleaner cleaner) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(child: DiskCacheCard(cleaner: cleaner)),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('elenca le cartelle con il peso, la più pesante per prima', (
    tester,
  ) async {
    await pump(tester, _FakeCleaner([pip, npm]));

    expect(find.text('pip'), findsOneWidget);
    expect(find.text('npm'), findsOneWidget);
    expect(find.text(itBytesFromMB(300)), findsOneWidget);
    expect(find.text(itBytesFromMB(2)), findsOneWidget);
  });

  testWidgets('«Svuota» chiede conferma, e «Annulla» non tocca niente', (
    tester,
  ) async {
    final cleaner = _FakeCleaner([pip]);
    await pump(tester, cleaner);

    await tester.tap(find.byKey(const ValueKey('disk.cache.clear.pip')));
    await tester.pumpAndSettle();
    expect(find.text('Svuotare pip?'), findsOneWidget);

    await tester.tap(find.text('Annulla'));
    await tester.pumpAndSettle();
    expect(cleaner.cleared, isEmpty);
  });

  testWidgets('confermato, svuota la cartella e ricarica l\'elenco', (
    tester,
  ) async {
    final cleaner = _FakeCleaner([pip, npm]);
    await pump(tester, cleaner);

    await tester.tap(find.byKey(const ValueKey('disk.cache.clear.pip')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('disk.cache.confirm')));
    await tester.pumpAndSettle();

    expect(cleaner.cleared, ['pip']);
    expect(find.text('pip'), findsNothing);
    expect(find.text('npm'), findsOneWidget);
  });
}
