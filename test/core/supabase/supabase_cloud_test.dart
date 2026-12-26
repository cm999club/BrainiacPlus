import 'package:brainiac_plus/core/supabase/supabase_cloud.dart';
import 'package:brainiac_plus/core/supabase/supabase_local.dart';
import 'package:flutter_test/flutter_test.dart';

const _shop = CloudProject(ref: 'abcdefghijklmnopqrst', name: 'Gestionale');

void main() {
  test('every command names its project; only one changes it', () {
    final all = [
      cloudKeys(_shop),
      cloudRead(_shop, 'select 1'),
      cloudPreview(_shop),
      cloudPush(_shop),
    ];
    for (final c in all) {
      expect(c, contains('--remote=${_shop.ref}'));
      // Never the secret keys, sample data, or changes out of order.
      expect(
        c,
        isNot(
          anyOf(
            contains('--reveal'),
            contains('--include-seed'),
            contains('--include-all'),
            contains('reset'),
          ),
        ),
      );
    }
    expect(all.where((c) => c.contains('--yes')), [cloudPush(_shop)]);
    expect(cloudRead(_shop, 'x'), contains('--read-only'));
    expect(cloudPreview(_shop), contains('--dry-run'));
    expect(cloudPush(_shop), contains('--skip-vault'));
  });

  test('a project is read only with a real code', () {
    final all = parseCloudProjects(
      supabaseJson(
        '{"projects":[{"ref":"abcdefghijklmnopqrst","name":"Gestionale",'
        '"region":"eu-central-1","status":"INACTIVE"},'
        '{"ref":"--password=x","name":"no"},{"name":"no"}],"message":""}',
      ),
    );
    expect(all!.single.name, 'Gestionale');
    expect(all.single.asleep, isTrue);
    expect(
      '${all.single.page('/editor')}',
      'https://supabase.com/dashboard/project/abcdefghijklmnopqrst/editor',
    );
    expect(parseCloudProjects(const {'error': {}}), isNull);
  });

  test('of the keys only the public one', () {
    expect(
      parsePublishableKey(const {
        'keys': [
          {'type': 'secret', 'name': 'default', 'api_key': 'sb_secret_z'},
          {'type': 'legacy', 'name': 'service_role', 'api_key': 'eyJs'},
          {'type': 'legacy', 'name': 'anon', 'api_key': 'eyJa'},
          {
            'type': 'publishable',
            'name': 'default',
            'api_key': 'sb_publishable_a',
          },
        ],
      }),
      'sb_publishable_a',
    );
    expect(
      parsePublishableKey(const {
        'keys': [
          {'type': 'legacy', 'name': 'service_role', 'api_key': 'eyJs'},
        ],
      }),
      isNull,
    );
  });

  test('what a preview says, and an error is not «nothing»', () {
    // As CLI 3.8.0 printed it on 2026-12-26.
    const said =
        'Target: custom Postgres\nWould push these migrations:\n'
        '{"upToDate":false,"dryRun":true,'
        '"migrations":["20261226200000_rooms.sql"],"seeds":[],"roles":[],'
        '"message":"Finished supabase db push."}';
    expect(parsePushed(supabaseJson(said)), ['20261226200000_rooms.sql']);
    expect(
      parsePushed(
        supabaseJson('{"_tag":"Error","error":{"code":"DbPushApplyError"}}'),
      ),
      isNull,
    );
  });

  test('signed out', () {
    expect(
      isSignedOut(const {
        'error': {'code': 'AccessTokenRequiredError', 'message': ''},
      }),
      isTrue,
    );
    expect(
      isSignedOut(const {
        'error': {
          'code': 'ProjectsListUnexpectedStatusError',
          'message': 'x: {"message":"Invalid access token"}',
        },
      }),
      isTrue,
    );
    expect(
      isSignedOut(const {
        'error': {'code': 'Offline', 'message': 'no network'},
      }),
      isFalse,
    );
    expect(isSignedOut(null), isFalse);
  });

  test('a change: its number, its name, its day', () {
    const c = DbChange(file: '20261226200000_guest_notes.sql', sql: '');
    expect(c.version, '20261226200000');
    expect(c.title, 'Guest notes');
    expect(c.at, DateTime.utc(2026, 12, 26, 20));
  });

  test('changes that can lose data', () {
    for (final sql in [
      'DROP TABLE rooms;',
      'alter table rooms drop column notes;',
      'alter table rooms\n  drop notes;',
      'truncate rooms;',
      'delete from rooms where id = 1;',
    ]) {
      expect(sqlLosesData(sql), isTrue, reason: sql);
    }
    for (final sql in [
      'create table rooms (id int);',
      '-- drop table rooms\nselect 1;',
      '/* truncate */ select 1;',
      'alter table rooms drop constraint c;',
      'alter table rooms alter column a drop not null;',
      'drop policy p on rooms;',
    ]) {
      expect(sqlLosesData(sql), isFalse, reason: sql);
    }
  });

  test('which addresses open inside the app', () {
    for (final u in [
      'https://supabase.com/dashboard',
      'https://api.supabase.com/x',
      'https://github.com/login',
      'about:blank',
    ]) {
      expect(supabasePageAllows(u), isTrue, reason: u);
    }
    for (final u in [
      'http://supabase.com/',
      'https://supabase.com.example.com/',
      'https://notsupabase.com/',
      'https://supabase.com@example.com/',
      'https://user@supabase.com/',
      'https://supabase.com:8443/',
      'http://127.0.0.1:9466/',
      'file:///etc/passwd',
      'javascript:alert(1)',
    ]) {
      expect(supabasePageAllows(u), isFalse, reason: u);
    }
  });
}
