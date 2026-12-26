// The «Database» panel over a fake machine. With DATABASE_PNG=<folder> it is
// also drawn to PNG, one file per state, to look at it:
//
//   DATABASE_PNG=/abs/folder flutter test \
//     test/features/dashboard/database/project_database_panel_test.dart
import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/core/supabase/io/supabase_machine.dart';
import 'package:brainiac_plus/core/supabase/supabase_local.dart';
import 'package:brainiac_plus/core/theme/app_theme.dart';
import 'package:brainiac_plus/features/dashboard/database/project_database_panel.dart';
import 'package:brainiac_plus/features/dashboard/database/project_database_provider.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/hud_theme.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../dashboard_png.dart';

final _here = SupabaseAddresses(
  api: Uri.parse('http://127.0.0.1:15001'),
  studio: Uri.parse('http://127.0.0.1:15003'),
  publishableKey: 'sb_publishable_x',
);

DbOn _on({
  List<DbTable>? tables = const [
    DbTable(name: 'bookings', rows: 128, protected: true),
    DbTable(name: 'guests', rows: 96, protected: false),
    DbTable(name: 'rooms', rows: 1, protected: true),
  ],
  List<String>? pending = const [],
  bool open = false,
}) => DbOn(addresses: _here, tables: tables, pending: pending, open: open);

class _Machine extends SupabaseMachine {
  _Machine(this.now) : super(runner: const SystemProcessRunner());

  DbState now;
  final done = <String>[];

  /// Held until completed, as a first start is.
  Completer<DbOutcome>? wait;
  DbState? then;

  Future<DbOutcome> _do(String what) async {
    done.add(what);
    final r =
        await (wait?.future ?? Future.value((ok: true, message: 'Fatto.')));
    now = then ?? now;
    return r;
  }

  @override
  Future<DbState> look(String project) async => now;
  @override
  Future<DbOutcome> start(String project) => _do('start');
  @override
  Future<DbOutcome> stop(String project) => _do('stop');
  @override
  Future<DbOutcome> restart(String project) => _do('restart');
  @override
  Future<DbOutcome> applyChanges(String project) => _do('apply');
  @override
  Future<DbOutcome> connectApp(String project, SupabaseAddresses a) =>
      _do('connect');
  @override
  Future<List<Map<String, Object?>>?> rows(
    String project,
    String table,
  ) async => [
    for (final (i, n) in ['Anna Verdi', 'Luca Neri', 'Marta Blu'].indexed)
      {
        'id': i + 1,
        'name': n,
        'email': '${n.split(' ').first.toLowerCase()}@example.com',
        'arrives': '2027-04-0${i + 2}',
        'note': i == 1 ? null : 'arrivo dopo le 18',
      },
  ];
}

void main() {
  final png = Platform.environment['DATABASE_PNG'];
  if (png != null) setUpAll(loadDashboardPngFonts);

  Widget page(_Machine m, {bool shown = true}) => ProviderScope(
    overrides: [supabaseMachineProvider.overrideWithValue(m)],
    child: MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: AppTheme.darkTheme,
      home: RepaintBoundary(
        key: const ValueKey('png'),
        child: Scaffold(
          backgroundColor: HudTheme.panel,
          body: shown
              ? const ProjectDatabasePanel(projectPath: '/p')
              : const SizedBox(),
        ),
      ),
    ),
  );

  Future<void> open(WidgetTester t, _Machine m) async {
    t.view.physicalSize = const Size(1040, 1200);
    t.view.devicePixelRatio = 2;
    addTearDown(t.view.reset);
    await t.pumpWidget(page(m));
    await t.pumpAndSettle();
  }

  Future<void> shoot(WidgetTester t, String name) async {
    if (png == null) return;
    await t.runAsync(() async {
      final image = await t
          .renderObject<RenderRepaintBoundary>(
            find.byKey(const ValueKey('png')),
          )
          .toImage(pixelRatio: 2);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      File('$png/$name.png').writeAsBytesSync(bytes!.buffer.asUint8List());
    });
  }

  Finder key(String k) => find.byKey(ValueKey(k));

  testWidgets('without Docker it offers Docker', (t) async {
    await open(t, _Machine(const DbNeeds('docker')));
    expect(key('db.needs.docker'), findsOneWidget);
    expect(key('db.start'), findsNothing);
    await shoot(t, 'needs-docker');
  });

  testWidgets('trouble is said as it is', (t) async {
    await open(t, _Machine(const DbTrouble('Docker non risponde')));
    expect(find.text('Docker non risponde'), findsOneWidget);
  });

  testWidgets('a start goes on while the panel is closed', (t) async {
    final m = _Machine(const DbOff(prepared: false))
      ..wait = Completer()
      ..then = _on(tables: const []);
    await open(t, m);
    await shoot(t, 'off');
    await t.tap(key('db.start'));
    await t.pump();
    expect(key('db.working'), findsOneWidget);
    await shoot(t, 'starting');

    await t.pumpWidget(page(m, shown: false));
    await t.pumpWidget(page(m));
    await t.pump();
    expect(key('db.working'), findsOneWidget);
    // Already under way: not twice.
    await t.tap(key('db.start'), warnIfMissed: false);
    expect(m.done, ['start']);

    m.wait!.complete((ok: true, message: 'Database acceso.'));
    await t.pumpAndSettle();
    expect(find.text('Database acceso.'), findsOneWidget);
    expect(key('db.studio'), findsOneWidget);
    await shoot(t, 'on-empty');
  });

  testWidgets('a failure is shown and the button comes back', (t) async {
    final m = _Machine(const DbOff(prepared: true))..wait = Completer();
    await open(t, m);
    await t.tap(key('db.start'));
    m.wait!.complete((ok: false, message: 'port is taken'));
    await t.pumpAndSettle();
    expect(find.text('port is taken'), findsOneWidget);
    expect(key('db.start'), findsOneWidget);
  });

  testWidgets('tables, their rows and back', (t) async {
    final m = _Machine(_on(pending: const ['20260101000000']));
    await open(t, m);
    expect(find.text('Senza protezione'), findsOneWidget);
    expect(find.text('128 righe'), findsOneWidget);
    expect(find.text('1 riga'), findsOneWidget);
    await shoot(t, 'on');

    await t.tap(key('db.table.guests'));
    await t.pumpAndSettle();
    expect(find.text('Anna Verdi'), findsOneWidget);
    expect(find.text('—'), findsOneWidget);
    await shoot(t, 'rows');
    await t.tap(key('db.back'));
    await t.pumpAndSettle();
    expect(key('db.table.rooms'), findsOneWidget);

    await t.tap(find.text('Applica'));
    await t.pumpAndSettle();
    await t.tap(key('db.connect'));
    await t.pumpAndSettle();
    await t.tap(key('db.stop'));
    await t.pumpAndSettle();
    expect(m.done, ['apply', 'connect', 'stop']);
  });

  testWidgets('one open to the network says so and closes', (t) async {
    final m = _Machine(_on(open: true))..then = _on();
    await open(t, m);
    expect(key('db.open-to-network'), findsOneWidget);
    await t.tap(find.text('Chiudilo alla rete'));
    await t.pumpAndSettle();
    expect(m.done, ['restart']);
    expect(key('db.open-to-network'), findsNothing);
  });

  testWidgets('what could not be read is not shown as empty', (t) async {
    await open(t, _Machine(_on(tables: null, pending: null)));
    expect(find.textContaining('Non riesco a leggere'), findsNWidgets(2));
  });
}
