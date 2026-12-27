// The «Database» page over a fake Supabase, here and in the cloud. With
// DATABASE_PNG=<folder> it is also drawn to PNG, one file per state:
//
//   DATABASE_PNG=/abs/folder flutter test \
//     test/features/dashboard/database/project_database_screen_test.dart
import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/core/supabase/io/supabase_cloud_machine.dart';
import 'package:brainiac_plus/core/supabase/io/supabase_cloud_store.dart';
import 'package:brainiac_plus/core/supabase/io/supabase_machine.dart';
import 'package:brainiac_plus/core/supabase/supabase_cloud.dart';
import 'package:brainiac_plus/core/supabase/supabase_local.dart';
import 'package:brainiac_plus/core/theme/app_theme.dart';
import 'package:brainiac_plus/core/webview/embedded_web_view.dart';
import 'package:brainiac_plus/features/connections/local_services/local_web_screen.dart'
    show localPageBrowserProvider;
import 'package:brainiac_plus/features/dashboard/database/project_database_panel.dart';
import 'package:brainiac_plus/features/dashboard/database/project_database_provider.dart';
import 'package:brainiac_plus/features/dashboard/database/project_database_screen.dart';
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

const _tables = [
  DbTable(name: 'bookings', rows: 128, protected: true),
  DbTable(name: 'guests', rows: 96, protected: false),
  DbTable(name: 'rooms', rows: 1, protected: true),
];

DbOn _on({
  List<DbTable>? tables = _tables,
  List<String>? pending = const [],
  bool open = false,
}) => DbOn(addresses: _here, tables: tables, pending: pending, open: open);

const _shop = CloudProject(
  ref: 'abcdefghijklmnopqrst',
  name: 'Gestionale',
  region: 'eu-central-1',
  status: 'ACTIVE_HEALTHY',
);

const _rooms = DbChange(
  file: '20261226200000_rooms.sql',
  sql: 'create table rooms (id bigint primary key);',
);
const _drop = DbChange(
  file: '20261227090000_drop_notes.sql',
  sql: 'alter table rooms drop column notes;',
);

const _people = ['Anna Verdi', 'Luca Neri', 'Marta Blu'];

List<Map<String, Object?>> _guests() => [
  for (final (i, n) in _people.indexed)
    {'id': i + 1, 'name': n, 'note': i == 1 ? null : 'arrivo dopo le 18'},
];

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
  ) async => _guests();
}

class _Cloud extends SupabaseCloud {
  _Cloud(this.now, {required String home, this.publishes = const [_rooms]})
    : super(_Machine(_on()), store: SupabaseCloudStore(home: home));

  CloudState now;
  final List<DbChange> publishes;
  final done = <String>[];

  @override
  Future<CloudState> look(String project) async => now;
  @override
  Future<DbOutcome> signIn(String token) async {
    done.add('signin $token');
    now = const CloudChoose([_shop]);
    return (ok: true, message: 'Collegato a Supabase.');
  }

  @override
  Future<DbOutcome> signOut() async {
    done.add('signout');
    now = const CloudSignedOut();
    return (ok: true, message: 'Uscito.');
  }

  @override
  Future<DbOutcome> choose(String project, CloudProject? cloud) async {
    done.add('choose ${cloud?.name}');
    now = cloud == null
        ? const CloudChoose([_shop])
        : CloudOn(project: cloud, tables: const [], pending: const ['1']);
    return (ok: true, message: 'Collegato.');
  }

  @override
  Future<({CloudPlan? plan, String message})> plan(
    String project,
    CloudProject to,
  ) async {
    done.add('plan');
    return (
      plan: CloudPlan(to: to, all: publishes, toPublish: publishes),
      message: '',
    );
  }

  @override
  Future<DbOutcome> publish(String project, CloudPlan plan) async {
    done.add('publish ${plan.to.name}: ${plan.toPublish.length}');
    now = CloudOn(project: plan.to, tables: _tables, pending: const []);
    return (ok: true, message: 'In produzione.');
  }

  @override
  Future<String?> publishableKey(CloudProject c) async => 'sb_publishable_c';
  @override
  Future<DbOutcome> connectApp(String project, CloudProject c) async {
    done.add('connect');
    return (ok: true, message: 'Collegata.');
  }

  @override
  Future<List<Map<String, Object?>>?> rows(
    CloudProject c,
    String table,
  ) async => _guests();
}

/// Records where it is sent; never WebKit.
class _View implements EmbeddedWebView {
  final opened = <String>[];
  late bool Function(String) allows;
  void Function(String)? fail;
  int reloads = 0;

  @override
  Widget get view => const ColoredBox(color: Color(0xFF1F1F1F));

  @override
  Future<void> open(
    Uri url, {
    required bool Function(String url) allows,
    required void Function(String url) onLoaded,
    required void Function(String reason) onError,
  }) async {
    opened.add('$url');
    this.allows = allows;
    fail = onError;
  }

  @override
  Future<void> openHtml(
    String html, {
    required void Function(String reason) onError,
  }) async {}
  @override
  Future<Object?> callAsync(String body, Map<String, Object?> args) async =>
      null;
  @override
  Future<void> reload() async => reloads++;
}

void main() {
  final png = Platform.environment['DATABASE_PNG'];
  if (png != null) setUpAll(loadDashboardPngFonts);

  late Directory root;
  late String project;
  late List<_View> views;
  late List<Uri> browser;

  setUp(() {
    root = Directory.systemTemp.createTempSync('db_screen');
    project = '${root.path}/gestionale';
    final migrations = Directory('$project/supabase/migrations')
      ..createSync(recursive: true);
    for (final c in [_rooms, _drop]) {
      File('${migrations.path}/${c.file}').writeAsStringSync(c.sql);
    }
    views = [];
    browser = [];
  });
  tearDown(() => root.deleteSync(recursive: true));

  Future<void> open(
    WidgetTester t,
    _Machine m, {
    CloudState cloud = const CloudSignedOut(),
    _Cloud? account,
    bool web = true,
    Widget? home,
    Size size = const Size(1200, 800),
  }) async {
    t.view.physicalSize = size * 2;
    t.view.devicePixelRatio = 2;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          supabaseMachineProvider.overrideWithValue(m),
          supabaseCloudProvider.overrideWithValue(
            account ?? _Cloud(cloud, home: root.path),
          ),
          databaseWebViewProvider.overrideWithValue(
            web
                ? () {
                    views.add(_View());
                    return views.last;
                  }
                : null,
          ),
          localPageBrowserProvider.overrideWithValue((u) async {
            browser.add(u);
            return true;
          }),
        ],
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: AppTheme.darkTheme,
          builder: (_, child) =>
              RepaintBoundary(key: const ValueKey('png'), child: child),
          home: home ?? ProjectDatabaseScreen(projectPath: project),
        ),
      ),
    );
    await t.pumpAndSettle();
  }

  Future<void> shoot(WidgetTester t, String name) async {
    if (png == null) return;
    await t.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    await t.pump();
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
  Future<void> tap(WidgetTester t, String k) async {
    await t.ensureVisible(key(k));
    await t.tap(key(k));
    await t.pumpAndSettle();
  }

  group('here', () {
    testWidgets('without Docker it offers Docker', (t) async {
      await open(t, _Machine(const DbNeeds('docker')));
      expect(key('db.needs.docker'), findsOneWidget);
      expect(key('db.start'), findsNothing);
    });

    testWidgets('trouble is said as it is', (t) async {
      await open(t, _Machine(const DbTrouble('Docker non risponde')));
      expect(find.text('Docker non risponde'), findsOneWidget);
    });

    testWidgets('a start goes on while the page is closed', (t) async {
      final m = _Machine(const DbOff(prepared: false))
        ..wait = Completer()
        ..then = _on(tables: const []);
      await open(
        t,
        m,
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => openProjectDatabase(context, project),
            child: const Text('apri'),
          ),
        ),
      );
      await t.tap(find.text('apri'));
      await t.pumpAndSettle();
      await shoot(t, '1-spento');
      await t.tap(key('db.start'));
      await t.pump();
      expect(key('db.working'), findsOneWidget);

      Navigator.of(t.element(key('db.start'))).pop();
      await t.pump();
      await t.pump(const Duration(seconds: 1));
      await t.tap(find.text('apri'));
      await t.pump();
      await t.pump(const Duration(seconds: 1));
      expect(key('db.working'), findsOneWidget);
      // Already under way: not twice.
      await t.tap(key('db.start'), warnIfMissed: false);
      expect(m.done, ['start']);

      m.wait!.complete((ok: true, message: 'Database acceso.'));
      await t.pumpAndSettle();
      expect(find.text('Database acceso.'), findsOneWidget);
      expect(key('db.stop'), findsOneWidget);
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

    testWidgets('tables, their rows, back, and the buttons', (t) async {
      final m = _Machine(_on(pending: const ['20261227090000']));
      await open(t, m);
      expect(find.text('Senza protezione'), findsOneWidget);
      expect(find.text('128 righe'), findsOneWidget);
      expect(find.text('1 riga'), findsOneWidget);
      await shoot(t, '2-panoramica-locale');

      await tap(t, 'db.table.guests');
      expect(find.text('Anna Verdi'), findsOneWidget);
      expect(find.text('—'), findsOneWidget);
      await shoot(t, '3-righe');
      await tap(t, 'db.back');

      await t.tap(find.text('Applica'));
      await t.pumpAndSettle();
      await tap(t, 'db.connect');
      await tap(t, 'db.stop');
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

    testWidgets('Supabase\'s own pages open inside, only from here', (t) async {
      final m = _Machine(_on());
      await open(t, m);
      expect(views, isEmpty);
      await tap(t, 'db.page.tables');
      await tap(t, 'db.page.sql');
      expect(views, hasLength(1));
      expect(views.single.opened, [
        'http://127.0.0.1:15003/project/default/editor',
        'http://127.0.0.1:15003/project/default/sql/new',
      ]);
      expect(views.single.allows('http://127.0.0.1:15003/x'), isTrue);
      expect(views.single.allows('http://127.0.0.1:15001/x'), isFalse);
      expect(views.single.allows('https://supabase.com/'), isFalse);

      // Away and back: the page is as it was left.
      await tap(t, 'db.page.home');
      await tap(t, 'db.page.sql');
      expect(views.single.opened, hasLength(2));
      await tap(t, 'db.recheck');
      expect(views.single.reloads, 1);
      await tap(t, 'db.browser');
      expect('${browser.single}', endsWith(':15003/project/default/sql/new'));

      views.single.fail!('connection refused');
      await t.pumpAndSettle();
      expect(key('db.web.problem'), findsOneWidget);
    });

    testWidgets('off, a page of Supabase shows how to turn it on', (t) async {
      await open(t, _Machine(const DbOff(prepared: true)));
      await tap(t, 'db.page.tables');
      expect(key('db.start'), findsOneWidget);
      expect(views, isEmpty);
    });

    testWidgets('where the app draws no page it goes to the browser', (
      t,
    ) async {
      await open(t, _Machine(_on()), web: false);
      await tap(t, 'db.page.tables');
      expect(key('db.in-browser'), findsOneWidget);
      await t.tap(find.text('Apri nel browser'));
      expect('${browser.single}', endsWith('/project/default/editor'));
    });
  });

  group('cloud', () {
    testWidgets('signing in, beside Supabase\'s own page', (t) async {
      final c = _Cloud(const CloudSignedOut(), home: root.path);
      await open(t, _Machine(_on()), account: c);
      expect(views, isEmpty);
      await tap(t, 'db.place.cloud');
      expect(views.single.opened, ['$kSupabaseTokensPage']);
      expect(views.single.allows('https://supabase.com/dashboard'), isTrue);
      expect(views.single.allows('https://example.com/'), isFalse);
      await shoot(t, '4-accesso');

      await t.enterText(key('db.token'), 'sbp_x');
      await tap(t, 'db.signin');
      expect(c.done, ['signin sbp_x']);
      expect(find.text('sbp_x'), findsNothing);
      expect(key('db.cloud.${_shop.ref}'), findsOneWidget);
      await shoot(t, '5-scelta-progetto');

      await tap(t, 'db.cloud.new');
      expect(views.single.opened.last, '$kSupabaseNewProjectPage');
      await tap(t, 'db.cloud.${_shop.ref}');
      expect(c.done.last, 'choose Gestionale');
      expect(find.textContaining('PRODUZIONE'), findsOneWidget);
    });

    testWidgets('a change goes to production only after a yes', (t) async {
      final c = _Cloud(
        const CloudOn(
          project: _shop,
          tables: _tables,
          pending: ['20261226200000'],
        ),
        home: root.path,
      );
      await open(t, _Machine(_on()), account: c);
      await tap(t, 'db.page.changes');
      await shoot(t, '6-modifiche');
      await tap(t, 'db.publish');
      expect(find.textContaining('«Gestionale»?'), findsOneWidget);
      expect(find.textContaining('create table rooms'), findsOneWidget);
      expect(key('db.publish.untried'), findsNothing);
      expect(key('db.publish.loses'), findsNothing);
      await tap(t, 'db.publish.cancel');
      expect(c.done, ['plan']);

      await tap(t, 'db.publish');
      await tap(t, 'db.publish.go');
      expect(c.done, ['plan', 'plan', 'publish Gestionale: 1']);
      expect(find.text('In produzione.'), findsOneWidget);
    });

    testWidgets('one that loses data, or was not tried, says so', (t) async {
      final c = _Cloud(
        const CloudOn(
          project: _shop,
          tables: _tables,
          pending: ['20261227090000'],
        ),
        home: root.path,
        publishes: const [_drop],
      );
      await open(
        t,
        _Machine(_on(pending: const ['20261227090000'])),
        account: c,
      );
      await tap(t, 'db.place.cloud');
      await shoot(t, '7-panoramica-cloud');
      await tap(t, 'db.page.changes');
      await tap(t, 'db.publish');
      expect(key('db.publish.untried'), findsOneWidget);
      expect(key('db.publish.loses'), findsOneWidget);
      await shoot(t, '8-conferma');
    });

    testWidgets('each side keeps its page', (t) async {
      await open(
        t,
        _Machine(_on()),
        cloud: const CloudOn(project: _shop, tables: _tables, pending: []),
      );
      await tap(t, 'db.page.tables');
      await tap(t, 'db.place.cloud');
      expect(views, hasLength(2));
      expect(views.last.opened, [
        'https://supabase.com/dashboard/project/${_shop.ref}/editor',
      ]);
      await tap(t, 'db.place.local');
      expect(views.first.opened, hasLength(1));
    });

    testWidgets('a paused project says how to wake it', (t) async {
      await open(
        t,
        _Machine(_on()),
        web: false,
        cloud: const CloudOn(
          project: CloudProject(
            ref: 'abcdefghijklmnopqrst',
            name: 'Gestionale',
            status: 'INACTIVE',
          ),
          tables: null,
          pending: null,
        ),
      );
      await tap(t, 'db.place.cloud');
      expect(key('db.cloud.asleep'), findsOneWidget);
      await t.tap(find.text('Apri la pagina del progetto'));
      expect('${browser.single}', contains(_shop.ref));
    });
  });

  testWidgets('it fits the smallest window', (t) async {
    await open(
      t,
      _Machine(_on(pending: const ['20261227090000'])),
      cloud: const CloudOn(
        project: _shop,
        tables: _tables,
        pending: ['20261227090000'],
      ),
      size: const Size(800, 600),
    );
    await tap(t, 'db.page.changes');
    await tap(t, 'db.place.cloud');
    await tap(t, 'db.page.home');
    expect(t.takeException(), isNull);
  });

  testWidgets('the panel says how both sides are and opens the page', (
    t,
  ) async {
    await t.runAsync(
      () => SupabaseCloudStore(home: root.path).write(project, _shop),
    );
    await open(
      t,
      _Machine(_on()),
      home: Scaffold(
        body: Center(
          child: SizedBox(
            width: 520,
            height: 420,
            child: ProjectDatabasePanel(projectPath: project),
          ),
        ),
      ),
    );
    expect(find.textContaining('3 tabelle'), findsOneWidget);
    expect(find.text('Gestionale'), findsOneWidget);
    await shoot(t, '0-scheda');
    await tap(t, 'db.open');
    expect(find.byType(ProjectDatabaseScreen), findsOneWidget);
  });
}
