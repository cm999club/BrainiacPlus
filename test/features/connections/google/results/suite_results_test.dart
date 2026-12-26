import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/features/connections/google/results/google_result.dart';
import 'package:brainiac_plus/features/connections/google/results/suite_results.dart';
import 'package:flutter_test/flutter_test.dart';

/// The answers are what workspace-mcp really writes, on an invented account:
/// `tool/google_results_fixtures.py`.
final _answers =
    (jsonDecode(
              File(
                'test/features/connections/google/results/suite_answers.json',
              ).readAsStringSync(),
            )
            as Map)
        .cast<String, String>();

T _read<T extends GoogleResult>(String name, {bool cut = false}) {
  final parts = name.split('.');
  final result = readSuiteResult(
    parts.first,
    {if (parts.first.startsWith('manage_')) 'action': parts.last},
    _answers[name]!,
    cut: cut,
  );
  expect(result, isA<T>(), reason: name);
  return result! as T;
}

void main() {
  test('events, short and detailed, are the same three', () {
    for (final name in ['get_events', 'get_events.detailed']) {
      final r = _read<GoogleEvents>(name);
      expect(r.events.map((e) => e.title), [
        'Riunione di progetto',
        'Cena',
        'Ferie',
      ], reason: 'a fake event inside a description is not one: $name');
      expect(r.more, isTrue, reason: 'there is another page');
      final first = r.events.first;
      expect((first.start.hour, first.start.minute), (11, 0));
      expect(first.start.zone, 'Europe/Rome');
      expect((first.end!.hour, first.end!.minute), (12, 30));
      expect(first.meet.toString(), 'https://meet.google.com/abc-defg-hij');
      expect(r.events[1].cancelled, isTrue);
      expect(r.events[2].start.allDay, isTrue);
      expect(r.events[2].lastDay, DateTime(2027, 1, 1));
    }
    expect(
      _read<GoogleEvents>('get_events.detailed').events.first.place,
      'Via Roma 1, Milano',
    );
    expect(_read<GoogleEvents>('get_events.detailed').events.first.guests, 2);
  });

  test('one event asked by its id', () {
    final e = _read<GoogleEvents>('get_events.one').events.single;
    expect(e.title, 'Riunione di progetto');
    expect(e.place, 'Via Roma 1, Milano');
    expect(e.guests, 2);
  });

  test('nothing to show: no box', () {
    for (final name in ['get_events.none', 'list_calendars']) {
      expect(
        readSuiteResult(name.split('.').first, const {}, _answers[name]!),
        isNull,
        reason: name,
      );
    }
    expect(readSuiteResult('get_events', const {}, 'Error: no'), isNull);
    expect(readSuiteResult('a_new_tool', const {}, 'Anything'), isNull);
  });

  test('who is busy', () {
    final r = _read<GoogleBusy>('query_freebusy');
    expect(r.calendars, hasLength(2));
    // Google answers in UTC: the box shows the clock of this computer.
    final here = DateTime.utc(2026, 12, 28, 10).toLocal();
    expect(r.calendars.first.busy.single.$1.hour, here.hour);
    expect(r.calendars.last.busy, isEmpty);
  });

  test('changes to the calendar', () {
    final made = _read<GoogleDone>('manage_event.create');
    expect(made.change, GoogleChange.created);
    expect(made.title, 'Riunione di progetto');
    expect(made.start!.hour, 11);
    expect(made.link, isNotNull);
    expect(
      _read<GoogleDone>('manage_event.delete').change,
      GoogleChange.deleted,
    );
  });

  test('mails found', () {
    final r = _read<GoogleMails>('search_gmail_messages');
    expect(r.more, isTrue);
    expect(r.mails, hasLength(2));
    final first = r.mails.first;
    expect(first.subject, 'Preventivo');
    expect(first.unread, isTrue);
    expect(first.text, "Ciao, in allegato il preventivo per l'ufficio.");
    expect(first.date!.toUtc(), DateTime.utc(2026, 12, 26, 10, 12));
    expect(first.link!.host, 'mail.google.com');
    expect(r.mails.last.subject, isNull);
    expect(r.mails.last.unread, isFalse);
  });

  test('a mail and a conversation, opened', () {
    final mail = _read<GoogleLetter>('get_gmail_message_content').mail;
    expect(mail.subject, 'Preventivo');
    expect(mail.text, startsWith('Ciao,\nin allegato'));
    expect(mail.text, isNot(contains('ATTACHMENTS')));
    expect(mail.attachments.single.name, 'preventivo (1).pdf');
    final thread = _read<GoogleMails>('get_gmail_thread_content');
    expect(thread.subject, 'Preventivo');
    expect(thread.mails, hasLength(2));
    expect(thread.mails.first.attachments, hasLength(1));
  });

  test('files of Drive, Docs and Sheets', () {
    final r = _read<GoogleFiles>('search_drive_files');
    expect(r.more, isTrue);
    expect(r.files.map((f) => (f.name, f.kind)), [
      ('Preventivo (bozza), v2', GoogleFileKind.doc),
      ('Foto', GoogleFileKind.folder),
      ('casa.jpg', GoogleFileKind.image),
    ]);
    expect(r.files.last.bytes, 2400000);
    expect(
      _read<GoogleFiles>('search_docs').files.single.kind,
      GoogleFileKind.doc,
    );
    expect(
      _read<GoogleFiles>('list_spreadsheets').files.single.kind,
      GoogleFileKind.sheet,
    );
  });

  test('a range of a sheet', () {
    final r = _read<GoogleTable>('read_sheet_values');
    expect(r.columns, ['Voce', 'Mese', 'Euro']);
    expect(r.rows, hasLength(3));
    expect(r.rows[1].first, 'Luce e gas');
    expect(r.numeric, {2});
    expect(r.more, isFalse);
  });

  test('a sheet read only up to the limit of the server says so', () {
    final text =
        '${_answers['read_sheet_values']!}\n\nNote: Requested range '
        "'Spese!B2:D9000' was clamped to 'Spese!B2:D5' (max 4 rows per read). "
        'Request a later row window to continue.';
    final r = readSuiteResult('read_sheet_values', const {}, text)!;
    expect((r as GoogleTable).rows, hasLength(3));
    expect(r.more, isTrue);
  });

  test('slides, forms and their answers', () {
    final deck = _read<GoogleDeck>('get_presentation');
    expect(deck.title, 'Piano 2027');
    expect(deck.total, 3);
    expect(deck.slides.map((s) => s.title), [
      'Dove siamo',
      null,
      'Prossimi passi',
    ]);
    final form = _read<GoogleForm>('get_form');
    expect(form.title, 'Iscrizione');
    expect(form.questions.map((q) => (q.title, q.required)), [
      ('Come ti chiami?', true),
      ('Hai allergie?', false),
    ]);
    expect(form.answerLink, isNotNull);
    final answers = _read<GoogleTable>('list_form_responses');
    expect(answers.rows.single.first, 'anna.neri@example.com');
  });

  test('tasks with what is under them', () {
    final r = _read<GoogleTasks>('list_tasks');
    expect(r.tasks.map((t) => (t.title, t.done, t.sub)), [
      ("Chiamare l'idraulico", false, false),
      ('Cercare il numero', true, true),
    ]);
    // A due date is a day, whatever the zone of the computer.
    expect(r.tasks.first.due, DateTime(2026, 12, 29));
    expect(
      _read<GoogleDone>('manage_task.create').change,
      GoogleChange.created,
    );
  });

  test('contacts', () {
    final p = _read<GooglePeople>('search_contacts').people.single;
    expect(p.name, 'Anna Neri');
    expect(p.emails, ['anna.neri@example.com', 'anna@example.org']);
    expect(p.phones, ['+39 000 000000']);
  });

  test('a new document', () {
    final r = _read<GoogleDone>('create_doc');
    expect((r.change, r.title), (GoogleChange.created, 'Verbale'));
    expect(r.link!.host, 'docs.google.com');
  });

  test('an answer cut anywhere never breaks, and never passes for whole', () {
    for (final MapEntry(key: name, value: text) in _answers.entries) {
      final parts = name.split('.');
      final args = {
        if (parts.first.startsWith('manage_')) 'action': parts.last,
      };
      for (var end = 0; end < text.length; end += 7) {
        final r = readSuiteResult(
          parts.first,
          args,
          text.substring(0, end),
          cut: true,
        );
        // The questions come twice: whole before the second copy is whole.
        final whole = r is GoogleForm && r.questions.length == 2;
        if (r != null && r is! GoogleDone && !whole) {
          expect(r.more, isTrue, reason: '$name at $end');
        }
      }
    }
  });

  test('only Google addresses can be opened', () {
    for (final bad in [
      'http://mail.google.com/x',
      'https://google.com.example.org/',
      'https://notgoogle.com/',
      'https://user@docs.google.com/',
      'https://www.google.com/url?q=https://example.org',
      'https://www.google.com/amp',
      'javascript:alert(1)',
      '',
      null,
    ]) {
      expect(googleLink(bad), isNull, reason: '$bad');
    }
    final hostile = _answers['get_events']!.replaceAll(
      'https://meet.google.com/abc-defg-hij',
      'https://meet.example.org/abc',
    );
    final r = readSuiteResult('get_events', const {}, hostile)! as GoogleEvents;
    expect(r.events.first.meet, isNull);
  });
}
