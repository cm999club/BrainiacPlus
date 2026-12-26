import 'dart:io';

import 'package:brainiac_plus/core/supabase/supabase_context.dart';
import 'package:brainiac_plus/core/supabase/supabase_local.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  /// What `supabase init` 3.8.0 writes, as it is.
  final generated = File(
    'test/core/supabase/fixtures/config-3.8.0.jsonc',
  ).readAsStringSync();

  test('no command can reach the cloud or delete the data', () {
    final all = [
      supabaseInit,
      supabaseStart,
      supabaseStop,
      supabaseStatus,
      supabaseMigrations,
      supabaseMigrate,
      supabaseRead(kTablesSql),
    ];
    for (final c in all) {
      final args = supabaseArgs('/p', c);
      expect(args.take(2), ['-y', kSupabasePackage]);
      expect(args, containsAllInOrder(['--workdir', '/p']));
      for (final no in ['--remote', '--no-backup', '--linked', '--db-url']) {
        expect(args, isNot(contains(no)));
      }
    }
    expect(supabaseRead('x'), contains('--read-only'));
    expect(
      supabaseStart,
      containsAllInOrder(['--network-id', kSupabaseNetwork]),
    );
    expect(
      dockerNetworkCreate.join(' '),
      contains('host_binding_ipv4=127.0.0.1'),
    );
  });

  test('a new configuration takes the project\'s name and ports', () {
    final own = ownConfig(generated, projectPath: '/x/My App', base: 15120)!;
    expect(projectIdIn(own), supabaseProjectId('/x/My App'));
    expect(own, isNot(matches(RegExp(r'"\w*port"\s*:\s*5432[0-479]'))));
    for (final port in supabasePorts(15120)) {
      expect(own, contains(': $port'));
    }
    expect(usesExperimentalStack(own), isFalse);
  });

  test('a configuration we do not know is refused', () {
    expect(ownConfig('{}', projectPath: '/x', base: 15000), isNull);
    expect(
      ownConfig(
        generated.replaceFirst('54321', '9999'),
        projectPath: '/x',
        base: 15000,
      ),
      isNull,
    );
  });

  test('ports and names: from the path, steady, inside the range', () {
    for (final path in ['/a/app', '/b/app', r'C:\lavoro\app']) {
      for (final attempt in [0, 1, 399]) {
        final base = supabasePortBase(path, attempt: attempt);
        expect(base, inInclusiveRange(15000, 18990));
        expect(base % 10, 0);
      }
    }
    expect(supabaseProjectId('/a/app'), startsWith('app-'));
    expect(supabaseProjectId(r'C:\lavoro\app'), startsWith('app-'));
    expect(supabaseProjectId('/a/app'), isNot(supabaseProjectId('/b/app')));
    expect(supabaseProjectId('/a/日本'), startsWith('progetto-'));
  });

  test('the project name is read from TOML and JSON', () {
    expect(projectIdIn('# x\nproject_id = "uno"\n'), 'uno');
    expect(projectIdIn('{\n  "project_id": "due",\n}'), 'due');
    expect(projectIdIn('nothing'), isNull);
  });

  test('a port open to the network is seen, one of this computer is not', () {
    expect(isOpenToNetwork('db 127.0.0.1:15002->5432/tcp'), isFalse);
    expect(isOpenToNetwork('db 5432/tcp'), isFalse);
    expect(isOpenToNetwork('db 0.0.0.0:54322->5432/tcp'), isTrue);
    expect(isOpenToNetwork('db [::]:54322->5432/tcp'), isTrue);
    expect(isOpenToNetwork('db :::54322->5432/tcp'), isTrue);
    expect(
      isOpenToNetwork(
        'a 127.0.0.1:1->1/tcp\nb 127.0.0.1:2->2/tcp, 192.168.1.4:3->3/tcp',
      ),
      isTrue,
    );
  });

  test('the experimental way of starting is seen, not in a comment', () {
    expect(usesExperimentalStack('[experimental]\nstack = true'), isTrue);
    expect(
      usesExperimentalStack('[experimental.stack]\nenabled = true'),
      isTrue,
    );
    expect(
      usesExperimentalStack('{"experimental": {"stack": {"enabled": true}}}'),
      isTrue,
    );
    expect(usesExperimentalStack('[experimental]\n# stack = true'), isFalse);
  });

  test('addresses only on this computer', () {
    Map<String, Object?> json(String api) => {
      'API_URL': api,
      'STUDIO_URL': 'http://127.0.0.1:15003',
      'PUBLISHABLE_KEY': 'sb_publishable_x',
    };
    expect(
      SupabaseAddresses.tryParse(json('http://127.0.0.1:15001'))?.api.port,
      15001,
    );
    expect(SupabaseAddresses.tryParse(json('https://x.supabase.co')), isNull);
    expect(SupabaseAddresses.tryParse(null), isNull);
  });

  test('answers are read through the notes around them', () {
    final tables = parseTables(
      supabaseJson(
        'Connecting…\n{"rows":[{"name":"a","rows":"3","protected":true}]}\nok',
      ),
    )!;
    expect(tables.single.rows, 3);
    expect(tables.single.protected, isTrue);
    expect(supabaseJson('no'), isNull);
    expect(parseTables(null), isNull);
    expect(
      parsePending({
        'migrations': [
          {'local': '1', 'remote': '1'},
          {'local': '2', 'remote': ''},
          {'local': '', 'remote': '3'},
        ],
      }),
      ['2'],
    );
  });

  test('a table name cannot leave its quotes', () {
    expect(rowsSql('a"; drop'), contains('public."a""; drop" limit'));
  });

  test('the names an app reads follow its framework', () {
    expect(supabaseEnvNames('{"vite":1}').url, 'VITE_SUPABASE_URL');
    expect(supabaseEnvNames('{"next":1}').key, startsWith('NEXT_PUBLIC_'));
    expect(supabaseEnvNames(null).url, 'SUPABASE_URL');
  });

  test('the assistant hears of the database only when there is one', () {
    final dir = Directory.systemTemp.createTempSync('sb_context');
    addTearDown(() => dir.deleteSync(recursive: true));
    expect(supabaseContextBlock(dir.path), isEmpty);
    File('${dir.path}/supabase/config.jsonc')
      ..createSync(recursive: true)
      ..writeAsStringSync(generated);
    File('${dir.path}/package.json').writeAsStringSync('{"vite":1}');
    final block = supabaseContextBlock(dir.path);
    expect(block, contains('VITE_SUPABASE_URL'));
    expect(block, contains('row level security'));
  });
}
