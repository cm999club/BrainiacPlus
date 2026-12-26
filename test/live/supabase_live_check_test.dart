// The database of a project with the real programs: Docker, npx and
// Supabase's own. Slow the first time (about 2 GB to download) and off by
// default:
//
//   SUPABASE_LIVE=1 flutter test test/live/supabase_live_check_test.dart
import 'dart:io';

import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/core/supabase/io/supabase_machine.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final live = Platform.environment['SUPABASE_LIVE'] == '1';

  test(
    'two projects: prepared, on, migrated, read, connected, off',
    () async {
      final root = Directory.systemTemp.createTempSync('supabase_live');
      // The same folder name twice: their data must stay apart.
      final a = Directory('${root.path}/uno/app')..createSync(recursive: true);
      final b = Directory('${root.path}/due/app')..createSync(recursive: true);
      File('${a.path}/package.json').writeAsStringSync('{"x":{"vite":"8"}}');
      final m = SupabaseMachine(runner: const KillOnTimeoutProcessRunner());
      final docker = m.dockerPath!;
      Future<void> clean(Directory d) async {
        await m.stop(d.path);
        final id = RegExp('"project_id": "([^"]+)"').firstMatch(
          File('${d.path}/supabase/config.jsonc').readAsStringSync(),
        )![1]!;
        final v = await Process.run(docker, [
          'volume',
          'ls',
          '-q',
          '--filter',
          'label=com.supabase.cli.project=$id',
        ]);
        for (final name in '${v.stdout}'.trim().split('\n')) {
          if (name.contains(id)) {
            await Process.run(docker, ['volume', 'rm', name]);
          }
        }
      }

      try {
        expect(await m.look(a.path), isA<DbOff>());
        for (final d in [a, b]) {
          final r = await m.start(d.path);
          expect(r.ok, isTrue, reason: r.message);
        }
        File('${a.path}/supabase/migrations/20260101000000_rooms.sql')
          ..createSync(recursive: true)
          ..writeAsStringSync(
            'create table rooms (id int primary key, name text);'
            'alter table rooms enable row level security;'
            "insert into rooms values (1, 'Uno'), (2, 'Due');"
            'create table "Strano ""nome" (n int);',
          );
        final before = await m.look(a.path) as DbOn;
        expect(before.open, isFalse);
        expect(before.tables, isEmpty);
        expect(before.pending, ['20260101000000']);

        final applied = await m.applyChanges(a.path);
        expect(applied.ok, isTrue, reason: applied.message);
        final on = await m.look(a.path) as DbOn;
        expect(on.pending, isEmpty);
        expect([
          for (final t in on.tables!) '${t.name} ${t.rows} ${t.protected}',
        ], unorderedEquals(['rooms 2 true', 'Strano "nome 0 false']));
        expect(await m.rows(a.path, 'rooms'), [
          {'id': 1, 'name': 'Uno'},
          {'id': 2, 'name': 'Due'},
        ]);
        expect(await m.rows(a.path, 'Strano "nome'), isEmpty);

        final other = await m.look(b.path) as DbOn;
        expect(other.tables, isEmpty);
        expect(other.addresses.api, isNot(on.addresses.api));

        // Not from the network: every address of this computer but 127.0.0.1.
        for (final i in await NetworkInterface.list(
          type: InternetAddressType.IPv4,
        )) {
          for (final address in i.addresses) {
            await expectLater(
              Socket.connect(
                address,
                on.addresses.api.port,
                timeout: const Duration(seconds: 2),
              ),
              throwsA(isA<SocketException>()),
            );
          }
        }

        final c = await m.connectApp(a.path, on.addresses);
        expect(c.ok, isTrue, reason: c.message);
        final env = File('${a.path}/.env').readAsStringSync();
        expect(env, contains('VITE_SUPABASE_URL='));
        expect(env, isNot(contains('sb_secret_')));

        expect((await m.stop(a.path)).ok, isTrue);
        expect((await m.look(a.path) as DbOff).prepared, isTrue);
        expect((await m.start(a.path)).ok, isTrue);
        final again = await m.look(a.path) as DbOn;
        expect(again.tables, hasLength(2), reason: 'the data stay');
      } finally {
        await clean(a);
        await clean(b);
        root.deleteSync(recursive: true);
      }
    },
    skip: live ? false : 'SUPABASE_LIVE=1',
    timeout: const Timeout(Duration(minutes: 30)),
  );
}
