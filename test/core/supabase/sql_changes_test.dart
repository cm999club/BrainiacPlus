import 'package:brainiac_plus/core/supabase/sql_changes.dart';
import 'package:flutter_test/flutter_test.dart';

List<String> _said(String sql) => [
  for (final c in SqlChanges.read(sql).changes)
    [
      c.does.name,
      c.what,
      c.name,
      if (c.of != null) 'in ${c.of}',
      if (c.count != null) '${c.count}',
    ].join(' '),
];

void main() {
  test('una tabella nuova: conta le colonne, non i vincoli', () {
    expect(
      _said('''
        -- la tabella dei clienti; con un punto e virgola nel commento
        create table if not exists public.clienti (
          id uuid primary key default gen_random_uuid(),
          nome text not null check (nome <> ''),
          sconto numeric(5, 2),
          constraint nome_unico unique (nome),
          foreign key (id) references altri (id)
        );
      '''),
      ['add table clienti 3'],
    );
    expect(_said('create table copia as select * from clienti'), [
      'add table copia',
    ]);
  });

  test('alter table: una riga per ogni modifica', () {
    expect(
      _said('''
        alter table only public.camere
          add column if not exists vista boolean default false,
          drop column if exists "Note",
          alter column prezzo type numeric(8, 2),
          add constraint prezzo_ok check (prezzo > 0),
          drop constraint vecchio;
        ALTER TABLE camere ENABLE ROW LEVEL SECURITY;
        alter table camere rename to stanze;
      '''),
      [
        'add column vista in camere',
        'remove column Note in camere',
        'change column prezzo in camere',
        'change table camere',
        'change table camere',
        'protect rls camere',
        'change table camere',
      ],
    );
  });

  test('regole, funzioni, indici, righe e cancellazioni', () {
    expect(
      _said(r'''
        create policy "Ognuno il suo" on public.ordini for select using (true);
        create or replace function private.somma() returns int as $$
          begin delete from ordini; return 1; end;
        $$ language plpgsql;
        create unique index concurrently ordini_idx on ordini (id);
        create materialized view totali as select 1;
        insert into ordini values ('drop table ordini;');
        update ordini set x = 1 where id = 2;
        delete from ordini where id = 3;
        drop policy if exists "Vecchia" on ordini;
        drop table if exists bozze cascade;
      '''),
      [
        'protect policy Ognuno il suo in ordini',
        'add function private.somma',
        'add index ordini_idx',
        'add view totali',
        'add rows ordini',
        'data rows ordini',
        'remove rows ordini',
        'remove policy Vecchia in ordini',
        'remove table bozze',
      ],
    );
  });

  test('dice se si perdono dati, e i conti restano interi', () {
    expect(SqlChanges.read('drop table a;').losesData, isTrue);
    expect(SqlChanges.read('create table a (id int);').losesData, isFalse);
    final many = SqlChanges.read(
      [for (var i = 0; i < 60; i++) 'create table t$i (id int);'].join('\n'),
    ).toJson();
    expect(many['total'], 60);
    expect(many['changes'], hasLength(SqlChanges.maxChanges));
  });

  test('una modifica va e torna; una rovinata non si legge', () {
    const c = SqlChange(SqlDoes.add, 'column', 'vista', of: 'camere');
    final back = SqlChange.fromJson(c.toJson())!;
    expect(
      (back.does, back.what, back.name, back.of),
      (SqlDoes.add, 'column', 'vista', 'camere'),
    );
    expect(SqlChange.fromJson({'do': 'boh', 'what': 'x', 'name': 'y'}), isNull);
    expect(SqlChange.fromJson('testo'), isNull);
  });

  test('il nome di una migrazione, anche con le barre di Windows', () {
    expect(
      migrationName('supabase/migrations/20261227101500_crea_clienti.sql'),
      'crea_clienti',
    );
    expect(migrationName(r'C:\x\supabase\migrations\2026_crea.sql'), 'crea');
    expect(migrationName('supabase/seed.sql'), isNull);
    expect(migrationName('lib/main.dart'), isNull);
  });
}
