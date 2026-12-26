import 'google_result.dart';

/// Reads what the tools of the suite answer (workspace-mcp 2.10.2, the
/// version `google_workspace.dart` pins): plain text for the model, with a
/// steady shape per tool. Its sources were read on 2026-12-26; raising the
/// pin means reading them again. Null for anything else: a sentence that
/// changed gives no box, never a wrong one.
GoogleResult? readSuiteResult(
  String tool,
  Map<String, Object?> args,
  String output, {
  bool cut = false,
}) {
  final text = output.replaceAll('\r\n', '\n');
  final result = switch (tool) {
    'get_events' => _events(text, cut),
    'query_freebusy' => _busy(text, cut),
    'manage_event' ||
    'manage_out_of_office' ||
    'manage_focus_time' => _eventChange(text, args),
    'search_gmail_messages' => _mailSearch(text, cut),
    'get_gmail_message_content' => _letter(text, cut),
    'get_gmail_messages_content_batch' => _mailBatch(text, cut),
    'get_gmail_thread_content' => _thread(text, cut),
    'search_drive_files' ||
    'list_drive_items' ||
    'search_docs' ||
    'list_docs_in_folder' ||
    'list_spreadsheets' => _files(tool, text, cut),
    'get_drive_file_content' || 'get_doc_content' => _document(text, cut),
    'read_sheet_values' => _sheet(text, args, cut),
    'get_presentation' => _deck(text, cut),
    'get_form' => _form(text, cut),
    'list_form_responses' => _answers(text, cut),
    'list_tasks' => _tasks(text, cut),
    'get_task' => _oneTask(text),
    'search_contacts' || 'list_contacts' || 'get_contact' => _people(text, cut),
    'manage_contact' => _contactChange(text),
    _ => null,
  };
  return result ?? _change(tool, args, text);
}

String? _arg(Map<String, Object?> args, String name) => switch (args[name]) {
  final String s when s.trim().isNotEmpty => s.trim(),
  _ => null,
};

/// The first group of [shape] in [text], trimmed; null when it is empty.
String? _in(String text, String shape, {bool dotAll = false}) {
  final m = RegExp(shape, multiLine: true, dotAll: dotAll).firstMatch(text);
  final v = m?.group(1)?.trim();
  return v == null || v.isEmpty ? null : v;
}

/// Long text on one line per paragraph, up to [max] characters.
String clipText(String text, [int max = 1200]) {
  final clean = text
      .replaceAll(
        RegExp(r'[\u200B-\u200F\u202A-\u202E\u2060-\u2069\uFEFF]'),
        '',
      )
      .replaceAll(RegExp(r'[ \t\u00A0]+'), ' ')
      .replaceAll(RegExp(r' ?\n ?'), '\n')
      .replaceAll(RegExp(r'\n{3,}'), '\n\n')
      .trim();
  if (clean.length <= max) return clean;
  return '${String.fromCharCodes(clean.runes.take(max)).trimRight()}…';
}

DateTime? _date(String? iso) =>
    iso == null ? null : DateTime.tryParse(iso)?.toLocal();

const _months = {
  'jan': 1, 'feb': 2, 'mar': 3, 'apr': 4, 'may': 5, 'jun': 6, //
  'jul': 7, 'aug': 8, 'sep': 9, 'oct': 10, 'nov': 11, 'dec': 12,
};

/// The date of a mail header («Sat, 26 Dec 2026 09:12:00 +0100»), on the
/// clock of this computer.
DateTime? mailDate(String? raw) {
  final m = RegExp(
    r'(\d{1,2}) ([A-Za-z]{3})[a-z]* (\d{4}) (\d{1,2}):(\d{2})(?::(\d{2}))?(?: ([+-])(\d{2}):?(\d{2}))?',
  ).firstMatch(raw ?? '');
  final month = _months[m?.group(2)?.toLowerCase()];
  if (m == null || month == null) return null;
  final away = Duration(
    hours: int.parse(m[8] ?? '0'),
    minutes: int.parse(m[9] ?? '0'),
  );
  final there = DateTime.utc(
    int.parse(m[3]!),
    month,
    int.parse(m[1]!),
    int.parse(m[4]!),
    int.parse(m[5]!),
  );
  return (m[7] == '-' ? there.add(away) : there.subtract(away)).toLocal();
}

// ---------------------------------------------------------------- Calendar

final _eventHead = RegExp(r'^- "(.*)" \(Starts: (.+?), Ends: (.+?)\)(.*)$');
final _eventFoot = RegExp(r'ID: \S+ \| Link: (\S+)');

GoogleResult? _events(String text, bool cut) {
  if (text.startsWith('Event Details:')) {
    final start = GoogleMoment.parse(_in(text, r'^- Starts: (.+)$'));
    if (start == null) return null;
    return GoogleEvents([
      _event(
        _in(text, r'^- Title: (.+)$') ?? '',
        start,
        GoogleMoment.parse(_in(text, r'^- Ends: (.+)$')),
        text,
        '- ',
        _in(text, r'^- Link: (\S+)$'),
      ),
    ], more: cut);
  }
  final events = <GoogleEvent>[];
  RegExpMatch? head;
  final body = StringBuffer();
  for (final line in text.split('\n')) {
    if (head == null) {
      head = _eventHead.firstMatch(line);
      body.clear();
      if (head == null) continue;
    }
    body.writeln(line);
    // The line with the ID closes an event: whatever a description says
    // before it stays a description.
    final foot = _eventFoot.firstMatch(line);
    if (foot == null ||
        !(line.startsWith('  ID: ') || line.startsWith('- "'))) {
      continue;
    }
    final start = GoogleMoment.parse(head[2]);
    if (start != null) {
      events.add(
        _event(
          head[1]!,
          start,
          GoogleMoment.parse(head[3]),
          body.toString(),
          '  ',
          foot[1],
        ),
      );
    }
    head = null;
  }
  return events.isEmpty
      ? null
      : GoogleEvents(events, more: cut || text.contains('\nNext page token: '));
}

GoogleEvent _event(
  String title,
  GoogleMoment start,
  GoogleMoment? end,
  String body,
  String prefix,
  String? link,
) {
  final p = RegExp.escape(prefix);
  final place = _in(body, '^${p}Location: (.+)\$');
  final guests = _in(body, '^${p}Attendees: (.+)\$');
  return GoogleEvent(
    title: title == 'No Title' ? '' : title,
    start: start,
    end: end,
    place: place == 'No Location' ? null : place,
    meet: googleLink(
      _in(body, '^${p}Meeting Link: (\\S+)\$') ??
          _in(body, r' Meeting: (\S+) ID: '),
    ),
    link: googleLink(link),
    guests: guests == null || guests == 'None' ? 0 : guests.split(', ').length,
    cancelled:
        RegExp('^${p}Status: cancelled\$', multiLine: true).hasMatch(body) ||
        body.contains(') Status: cancelled'),
  );
}

GoogleResult? _busy(String text, bool cut) {
  if (!text.startsWith('Free/Busy information')) return null;
  final calendars =
      <({String name, List<(GoogleMoment, GoogleMoment)> busy})>[];
  for (final line in text.split('\n')) {
    if (line.startsWith('Calendar: ')) {
      calendars.add((name: line.substring(10), busy: []));
    } else if (RegExp(r'^    - (\S+) to (\S+)$').firstMatch(line) case final m?
        when calendars.isNotEmpty) {
      final from = GoogleMoment.parseLocal(m[1]);
      final to = GoogleMoment.parseLocal(m[2]);
      if (from != null && to != null) calendars.last.busy.add((from, to));
    }
  }
  return calendars.isEmpty ? null : GoogleBusy(calendars, more: cut);
}

GoogleResult? _eventChange(String text, Map<String, Object?> args) {
  final m = RegExp(
    r"^Successfully (created|modified|deleted|updated)\b",
  ).firstMatch(text);
  if (m == null || text.startsWith('Successfully updated RSVP')) return null;
  return GoogleDone(
    switch (m[1]) {
      'created' => GoogleChange.created,
      'deleted' => GoogleChange.deleted,
      _ => GoogleChange.changed,
    },
    title:
        _in(text, r"^Successfully \w+ (?:event )?'(.*)' (?:\(ID|for|from)") ??
        _in(text, r'^- Summary: (.+)$') ??
        _arg(args, 'summary'),
    start: GoogleMoment.parse(
      _in(text, r'^Saved start: (.+)$') ?? _in(text, r'^- Start: (.+)$'),
    ),
    end: GoogleMoment.parse(
      _in(text, r'^Saved end: (.+)$') ?? _in(text, r'^- End: (.+)$'),
    ),
    link: googleLink(_in(text, r'\bLink: (https\S+)')),
  );
}

// ------------------------------------------------------------------- Gmail

GoogleResult? _mailSearch(String text, bool cut) {
  if (!text.startsWith('Found ')) return null;
  final mails = <GoogleMail>[];
  final blocks = text.split(RegExp(r'^  \d+\. Message ID: ', multiLine: true));
  for (final b in blocks.skip(1)) {
    final from = _in(b, r'^     From: (.+)$');
    final subject = _in(b, r'^     Subject: (.+)$');
    // Without the headers there is nothing to show but codes.
    if (from == null && subject == null) continue;
    final labels = _in(b, r'^     Labels: (.+)$')?.split(', ') ?? const [];
    mails.add(
      GoogleMail(
        subject: subject == '(no subject)' ? null : subject,
        from: from,
        date: mailDate(_in(b, r'^     Date: (.+)$')),
        text: switch (_in(b, r'^     Snippet: (.+)$')) {
          final s? => clipText(_entities(s), 300),
          null => null,
        },
        unread: labels.contains('UNREAD'),
        link: googleLink(_in(b, r'^     Web Link: (\S+)$')),
      ),
    );
  }
  return mails.isEmpty
      ? null
      : GoogleMails(mails, more: cut || text.contains('PAGINATION: '));
}

/// Gmail writes its snippets for a page: «l&#39;ordine».
String _entities(String s) => s
    .replaceAllMapped(
      RegExp(r'&#(\d{2,5});'),
      (m) => String.fromCharCode(int.parse(m[1]!)),
    )
    .replaceAll('&quot;', '"')
    .replaceAll('&lt;', '<')
    .replaceAll('&gt;', '>')
    .replaceAll('&nbsp;', ' ')
    .replaceAll('&amp;', '&');

GoogleMail? _mailOf(String text) {
  final at = text.indexOf('\n--- BODY ---');
  final head = at < 0 ? text : text.substring(0, at);
  final from = _in(head, r'^From: (.+)$');
  if (from == null) return null;
  var body = at < 0 ? '' : text.substring(at + 13);
  final files = body.lastIndexOf('\n--- ATTACHMENTS ---');
  final tail = files < 0 ? '' : body.substring(files);
  if (files >= 0) body = body.substring(0, files);
  final subject = _in(head, r'^Subject: (.+)$');
  final to = _in(head, r'^To: (.+)$');
  return GoogleMail(
    subject: subject == '(no subject)' ? null : subject,
    from: from,
    to: to == null || to.startsWith('[not present') ? null : to,
    date: mailDate(_in(head, r'^Date: (.+)$')),
    text: body.contains('[No text/plain body found]') ? null : clipText(body),
    link: googleLink(_in(head, r'^Web Link: (\S+)$')),
    attachments: _attachments(tail),
  );
}

List<({String name, String size})> _attachments(String text) => [
  for (final m in RegExp(
    r'^\d+\. (.+) \(([^()]*), ([\d.]+ KB)\)',
    multiLine: true,
  ).allMatches(text))
    (name: m[1]!, size: m[3]!),
];

GoogleResult? _letter(String text, bool cut) {
  final mail = _mailOf(text);
  if (mail == null) return null;
  return GoogleLetter(mail, more: cut, link: mail.link);
}

GoogleResult? _mailBatch(String text, bool cut) {
  if (!text.startsWith('Retrieved ')) return null;
  final mails = [
    for (final part in text.split(
      RegExp(r'\n---\n\n(?=Message ID: |⚠️ Message )'),
    ))
      ?_mailOf(part),
  ];
  return switch (mails) {
    [] => null,
    [final one] => GoogleLetter(one, more: cut, link: one.link),
    _ => GoogleMails(mails, more: cut),
  };
}

GoogleResult? _thread(String text, bool cut) {
  if (!text.startsWith('Thread ID: ')) return null;
  final parts = text.split(
    RegExp(r'^=== Message \d+.*===\n(?=From: )', multiLine: true),
  );
  final mails = <GoogleMail>[];
  for (final part in parts.skip(1)) {
    // Headers, an empty line, then the body with no title of its own.
    final gap = part.indexOf('\n\n');
    final head = gap < 0 ? part : part.substring(0, gap);
    var body = gap < 0 ? '' : part.substring(gap + 2);
    final files = body.lastIndexOf('--- ATTACHMENTS ---');
    final tail = files < 0 ? '' : body.substring(files);
    if (files >= 0) body = body.substring(0, files);
    mails.add(
      GoogleMail(
        from: _in(head, r'^From: (.+)$'),
        date: mailDate(_in(head, r'^Date: (.+)$')),
        text: clipText(body, 400),
        attachments: _attachments(tail),
      ),
    );
  }
  if (mails.isEmpty) return null;
  final subject = _in(parts.first, r'^Subject: (.+)$');
  return GoogleMails(
    mails,
    subject: subject == '(no subject)' ? '' : subject ?? '',
    more: cut,
  );
}

// ------------------------------------------------------------------- Drive

final _driveFile = RegExp(
  r'^- Name: "(.*)" \(ID: \S+, Type: ([^,)\s]+)(.*?)\)(?: Link: (\S+))?$',
);
final _docFile = RegExp(r'^- (.*) \(ID: \S+\) Modified: (\S+) Link: (\S+)$');
final _sheetFile = RegExp(
  r'^- "(.*)" \(ID: \S+\) \| Modified: (\S+) \| Link: (.+)$',
);

GoogleResult? _files(String tool, String text, bool cut) {
  if (!text.startsWith('Found ') && !text.startsWith('Successfully listed')) {
    return null;
  }
  final files = <GoogleFile>[];
  for (final line in text.split('\n')) {
    if (tool == 'search_drive_files' || tool == 'list_drive_items') {
      if (_driveFile.firstMatch(line) case final m?) {
        final facts = m[3]!;
        files.add(
          GoogleFile(
            name: m[1]!,
            kind: GoogleFileKind.of(m[2]!),
            modified: _date(_in(facts, r'Modified: ([^,\s]+)')),
            bytes: int.tryParse(_in(facts, r'Size: (\d+)') ?? ''),
            shared: facts.contains(', Anyone with link: '),
            link: googleLink(m[4]),
          ),
        );
      }
      continue;
    }
    final sheets = tool == 'list_spreadsheets';
    final m = (sheets ? _sheetFile : _docFile).firstMatch(line);
    if (m == null) continue;
    files.add(
      GoogleFile(
        name: m[1]!,
        kind: sheets ? GoogleFileKind.sheet : GoogleFileKind.doc,
        modified: _date(m[2]),
        link: googleLink(m[3]),
      ),
    );
  }
  return files.isEmpty
      ? null
      : GoogleFiles(files, more: cut || text.contains('\nnextPageToken: '));
}

GoogleResult? _document(String text, bool cut) {
  final m = RegExp(
    r'^File: "(.*)" \(ID: [^\s,]+, Type: ([^,)\s]+).*\)\nLink: (\S+)',
  ).firstMatch(text);
  if (m == null) return null;
  final at = text.indexOf('\n--- CONTENT ---\n');
  final body = at < 0 ? '' : text.substring(at + 17);
  return GoogleDocument(
    name: m[1]!,
    kind: GoogleFileKind.of(m[2]!),
    // «[Binary or unsupported…»: a note for the model, not the document.
    text: body.trimLeft().startsWith('[') ? '' : clipText(body),
    link: googleLink(m[3]),
    more: cut,
  );
}

// ------------------------------------------------------------------ Sheets

final _numberCell = RegExp(r'^[€$£¥]?\s?[+-]?\d[\d.,\u00A0 ]*\s?[%€$£¥]?$');

/// The columns of [rows] where every filled cell is a number.
Set<int> numericColumns(List<List<String>> rows, int columns) => {
  for (var c = 0; c < columns; c++)
    if ([
          for (final r in rows)
            if (c < r.length && r[c].trim().isNotEmpty) r[c].trim(),
        ]
        case final filled
        when filled.isNotEmpty && filled.every(_numberCell.hasMatch))
      c,
};

String _cell(String raw) => raw.replaceAllMapped(
  RegExp(r'\\([tnr\\])'),
  (m) => m[1] == r'\' ? r'\' : ' ',
);

/// 0 → A, 26 → AA.
String columnName(int index) {
  var n = index + 1, name = '';
  while (n > 0) {
    name = String.fromCharCode(65 + (n - 1) % 26) + name;
    n = (n - 1) ~/ 26;
  }
  return name;
}

GoogleResult? _sheet(String text, Map<String, Object?> args, bool cut) {
  final head = RegExp(
    r"^Successfully read (\d+) rows from range '(.*)' in spreadsheet (\S+) for ",
  ).firstMatch(text);
  if (head == null) return null;
  final lines = text.split('\n');
  var first = 0;
  if (RegExp(r'cells from column ([A-Z]+)\.').firstMatch(text) case final m?) {
    for (final c in m[1]!.codeUnits) {
      first = first * 26 + c - 64;
    }
    first -= 1;
  }
  final rows = <List<String>>[];
  var i = lines.indexWhere((l) => l.startsWith('Each line: ')) + 1;
  if (i == 0) return null;
  int? expected;
  for (; i < lines.length; i++) {
    final cells = lines[i].split('\t');
    final number = int.tryParse(cells.first);
    if (number == null || (expected != null && number != expected)) break;
    expected = number + 1;
    rows.add([for (final c in cells.skip(1)) _cell(c)]);
  }
  // The row where the answer was cut may miss some cells.
  if (cut && i >= lines.length - 1 && rows.length > 1) rows.removeLast();
  final width = rows.fold(0, (w, r) => r.length > w ? r.length : w);
  if (width == 0) return null;
  final named =
      rows.length > 1 &&
      rows.first.length == width &&
      rows.first.every(
        (c) => c.trim().isNotEmpty && !_numberCell.hasMatch(c.trim()),
      );
  final data = named ? rows.sublist(1) : rows;
  final total = int.parse(head[1]!) - (named ? 1 : 0);
  return GoogleTable(
    title: head[2],
    columns: named
        ? rows.first
        : [for (var c = 0; c < width; c++) columnName(first + c)],
    rows: data,
    numeric: numericColumns(data, width),
    total: total,
    // A line break inside a cell comes escaped: this note is the server's.
    more:
        cut ||
        data.length < total ||
        text.contains('\n\nNote: Requested range '),
    link: _editLink('spreadsheets', head[3]),
  );
}

Uri? _editLink(String kind, String? id) =>
    id != null && RegExp(r'^[\w-]{10,}$').hasMatch(id)
    ? Uri.https('docs.google.com', '/$kind/d/$id/edit')
    : null;

// ---------------------------------------------------------- Slides e Forms

GoogleResult? _deck(String text, bool cut) {
  final head = RegExp(
    r'^Presentation: (.*)\nID: \S+\nURL: (\S+)\nSlides: (\d+)',
  ).firstMatch(text);
  if (head == null) return null;
  final end = text.indexOf(RegExp(r'^Layouts', multiLine: true));
  final slides = [
    for (final m in RegExp(
      r'^(\d+)\. \S+  (.+)\n   layout ',
      multiLine: true,
    ).allMatches(end < 0 ? text : text.substring(0, end)))
      (number: int.parse(m[1]!), title: m[2] == '(no title)' ? null : m[2]),
  ];
  if (slides.isEmpty) return null;
  final total = int.parse(head[3]!);
  return GoogleDeck(
    title: head[1]!,
    slides: slides,
    total: total,
    more: cut || slides.length < total,
    link: googleLink(head[2]),
  );
}

GoogleResult? _form(String text, bool cut) {
  if (!text.startsWith('Form Details for ')) return null;
  final title = _in(text, r'^- Title: "(.*)"$');
  if (title == null) return null;
  final start = text.indexOf(
    RegExp(r'^- Items \(\d+ total\):', multiLine: true),
  );
  final end = text.indexOf('\n- Items (structured):');
  final items = start < 0
      ? ''
      : text.substring(start, end < start ? text.length : end);
  final about = _in(text, r'^- Description: "(.*?)"\n- ', dotAll: true);
  return GoogleForm(
    title: title,
    description: about == 'No Description' ? null : about,
    questions: [
      for (final m in RegExp(
        r'^\s*\d+\. (.+) \[[^\]]*\]( \(Required\))?$',
        multiLine: true,
      ).allMatches(items))
        (title: m[1]!, required: m[2] != null),
    ],
    more: cut && end < 0,
    link: googleLink(_in(text, r'^- Edit URL: (\S+)$')),
    answerLink: googleLink(_in(text, r'^- Responder URL: (\S+)$')),
  );
}

GoogleResult? _answers(String text, bool cut) {
  if (!text.startsWith('Form Responses for ')) return null;
  final rows = [
    for (final m in RegExp(
      r'^\s*(\d+)\. Response ID: \S+ \| Created: \S+ \| Last Submitted: (\S+) \| Answers: (\d+)(?: \| Respondent: ([^|\n]+?))?(?: \| Score: (\S+))?$',
      multiLine: true,
    ).allMatches(text))
      [m[4] ?? '#${m[1]}', _when(m[2]!), m[3]!, m[5] ?? ''],
  ];
  if (rows.isEmpty) return null;
  final scored = rows.any((r) => r[3].isNotEmpty);
  return GoogleTable(
    columns: ['@who', '@when', '@answers', if (scored) '@score'],
    rows: scored ? rows : [for (final r in rows) r.sublist(0, 3)],
    numeric: {2, if (scored) 3},
    more: cut || text.contains('\nNext page token: '),
    link: switch (_in(text, r'^- Form ID: ([\w-]+)$')) {
      final id? => googleLink('https://docs.google.com/forms/d/$id/edit'),
      null => null,
    },
  );
}

String _when(String iso) {
  final d = _date(iso);
  if (d == null) return iso;
  String two(int n) => '$n'.padLeft(2, '0');
  return '${two(d.day)}/${two(d.month)}/${d.year} ${two(d.hour)}:${two(d.minute)}';
}

// ------------------------------------------------------------------- Tasks

DateTime? _day(String? iso) => GoogleMoment.parse(iso)?.day;

GoogleResult? _tasks(String text, bool cut) {
  if (!text.startsWith('Tasks in list ')) return null;
  final heads = RegExp(
    r'^( *)[-*] (.*) \(ID: [\w-]+\)\n +Status: (needsAction|completed)$',
    multiLine: true,
  ).allMatches(text).toList();
  final tasks = <GoogleTask>[];
  for (final (i, m) in heads.indexed) {
    final body = text.substring(
      m.end,
      i + 1 < heads.length ? heads[i + 1].start : text.length,
    );
    tasks.add(
      GoogleTask(
        title: m[2]!,
        done: m[3] == 'completed',
        sub: m[1]!.isNotEmpty,
        due: _day(_in(body, r'^ +Due: (\S+)$')),
        notes: _in(body, r'^ +Notes: (.+)$'),
      ),
    );
  }
  return tasks.isEmpty
      ? null
      : GoogleTasks(tasks, more: cut || text.contains('Next page token: '));
}

GoogleResult? _oneTask(String text) {
  if (!text.startsWith('Task Details for ')) return null;
  final title = _in(text, r'^- Title: (.+)$');
  if (title == null) return null;
  return GoogleTasks([
    GoogleTask(
      title: title,
      done: _in(text, r'^- Status: (\w+)$') == 'completed',
      due: _day(_in(text, r'^- Due Date: (\S+)$')),
      notes: _in(text, r'^- Notes: (.+)$'),
    ),
  ]);
}

// ---------------------------------------------------------------- Contacts

String _bare(String line) =>
    line.replaceFirst(RegExp(r' \([^()]*\)$'), '').trim();

List<GooglePerson> _persons(String text) {
  final people = <GooglePerson>[];
  final blocks = text.split(RegExp(r'^Contact ID: ', multiLine: true));
  for (final b in blocks.skip(1)) {
    List<String> all(String one, String many) => [
      if (_in(b, '^$one: (.+)\$') case final v?) _bare(v),
      if (RegExp('^$many:\\n((?:  - .+\\n?)+)', multiLine: true).firstMatch(b)
          case final m?)
        for (final l in m[1]!.trim().split('\n'))
          _bare(l.trim().replaceFirst('- ', '')),
    ];
    final emails = all('Email', 'Emails?');
    final phones = all('Phone', 'Phones?');
    final name = _in(b, r'^Name: (.+)$') ?? [...emails, ...phones].firstOrNull;
    if (name == null) continue;
    people.add(
      GooglePerson(
        name: name,
        emails: emails,
        phones: phones,
        work: _in(b, r'^Organization: (.+)$'),
        birthday: _in(b, r'^Birthday: (.+)$'),
      ),
    );
  }
  return people;
}

GoogleResult? _people(String text, bool cut) {
  final people = _persons(text);
  return people.isEmpty
      ? null
      : GooglePeople(people, more: cut || text.contains('Next page token: '));
}

GoogleResult? _contactChange(String text) {
  if (RegExp(r'^Contact \S+ has been deleted').hasMatch(text)) {
    return const GoogleDone(GoogleChange.deleted);
  }
  final m = RegExp(r'^Contact (Created|Updated) for ').firstMatch(text);
  if (m == null) return null;
  final who = _persons(text).firstOrNull;
  return GoogleDone(
    m[1] == 'Created' ? GoogleChange.created : GoogleChange.changed,
    title: who?.name,
    detail: [...?who?.emails, ...?who?.phones].firstOrNull,
  );
}

// ----------------------------------------------------------------- Changes

/// How each tool says that a change went through: the first line that fits
/// wins. The group is the name of what changed, when the sentence has it.
final Map<String, List<(String, GoogleChange)>> _said = {
  'send_gmail_message': [(r'^(?:Email|Draft \S+) sent', GoogleChange.sent)],
  'draft_gmail_message': [
    (r'^Draft (?:created|updated)', GoogleChange.draft),
    (r'^Draft \S+ permanently deleted', GoogleChange.deleted),
  ],
  'get_gmail_attachment_content': [
    (
      r'^Attachment downloaded successfully![\s\S]*?^Filename: (.+)$',
      GoogleChange.saved,
    ),
  ],
  'modify_gmail_message_labels': [
    (r'^Message labels updated successfully', GoogleChange.changed),
  ],
  'create_drive_file': [
    (r"^Successfully created file '(.*)' \(ID", GoogleChange.created),
  ],
  'create_drive_folder': [
    (r"^Successfully created folder '(.*)' \(ID", GoogleChange.created),
  ],
  'copy_drive_file': [
    (r"^Successfully copied[\s\S]*?^New file name: (.+)$", GoogleChange.copied),
  ],
  'update_drive_file': [
    (r'^✅ Successfully updated file: (.+)$', GoogleChange.changed),
  ],
  'manage_drive_access': [
    (r"^Successfully shared '(.*)'$", GoogleChange.shared),
    (
      r"^Successfully (?:updated|removed) permission (?:on|from) '(.*)'$",
      GoogleChange.shared,
    ),
  ],
  'set_drive_file_permissions': [
    (r"^Permission settings updated for '(.*)'$", GoogleChange.shared),
  ],
  'get_drive_file_download_url': [
    (r'^File downloaded successfully![\s\S]*?^File: (.+)$', GoogleChange.saved),
  ],
  'import_to_google_doc': [
    (r"^✅ Successfully imported '(.*)' as ", GoogleChange.created),
  ],
  'import_to_google_slides': [
    (r"^✅ Successfully imported '(.*)' as ", GoogleChange.created),
  ],
  'import_to_google_sheets': [
    (r"^✅ Successfully imported '(.*)' as ", GoogleChange.created),
  ],
  'create_doc': [(r"^Created Google Doc '(.*)' \(ID", GoogleChange.created)],
  'modify_doc_text': [
    (r'^(?:Replaced|Inserted|Applied|Suggested)', GoogleChange.changed),
  ],
  'find_and_replace_doc': [
    (r'^(?!Error)\w+.* occurrence\(s\) of ', GoogleChange.changed),
  ],
  'insert_doc_elements': [(r'^Inserted ', GoogleChange.changed)],
  'insert_doc_image': [(r'^Inserted ', GoogleChange.changed)],
  'batch_update_doc': [(r'^(?!Error).* on document ', GoogleChange.changed)],
  'create_table_with_data': [(r'^SUCCESS: ', GoogleChange.changed)],
  'export_doc_to_pdf': [
    (
      r"^Successfully exported '.*' to PDF and saved to Drive as '(.*)' \(ID",
      GoogleChange.created,
    ),
  ],
  'create_spreadsheet': [
    (r"^Successfully created spreadsheet '(.*)' for ", GoogleChange.created),
  ],
  'modify_sheet_values': [
    (
      r"^Successfully (?:updated|cleared|copied).*? '(.*?)'",
      GoogleChange.changed,
    ),
  ],
  'append_table_rows': [(r'^Successfully appended', GoogleChange.changed)],
  'format_sheet_range': [
    (r"^Applied formatting to range '(.*?)'", GoogleChange.changed),
  ],
  'create_sheet': [
    (
      r"^Successfully (?:created sheet|duplicated '.*' to) '(.*)' \(ID",
      GoogleChange.created,
    ),
  ],
  'create_presentation': [
    (
      r'^Presentation Created Successfully[\s\S]*?^- Title: (.+)$',
      GoogleChange.created,
    ),
  ],
  'batch_update_presentation': [
    (r'^Batch Update Completed', GoogleChange.changed),
  ],
  'create_form': [
    (r"^Successfully created form '(.*)' for ", GoogleChange.created),
  ],
  'batch_update_form': [(r'^Batch Update Completed', GoogleChange.changed)],
  'set_publish_settings': [
    (r'^Successfully updated publish settings', GoogleChange.changed),
  ],
  'manage_task': [
    (r'^Task Created for [\s\S]*?^- Title: (.+)$', GoogleChange.created),
    (
      r'^Task (?:Updated|Moved) for [\s\S]*?^- Title: (.+)$',
      GoogleChange.changed,
    ),
    (r'^Task \S+ has been deleted', GoogleChange.deleted),
  ],
  'manage_task_list': [
    (r'^Task List Created for [\s\S]*?^- Title: (.+)$', GoogleChange.created),
    (r'^Task List Updated for [\s\S]*?^- Title: (.+)$', GoogleChange.changed),
    (r'^Task list \S+ has been deleted', GoogleChange.deleted),
  ],
  'send_message': [(r'^Message sent to space', GoogleChange.sent)],
};

GoogleResult? _change(String tool, Map<String, Object?> args, String text) {
  for (final (shape, change)
      in _said[tool] ?? const <(String, GoogleChange)>[]) {
    final m = RegExp(shape, multiLine: true).firstMatch(text);
    // Only at the very start: what follows can quote anything.
    if (m == null || m.start != 0) continue;
    return GoogleDone(
      change,
      title: (m.groupCount > 0 ? m[1]?.trim() : null) ?? _arg(args, 'subject'),
      detail: switch (tool) {
        'send_gmail_message' || 'draft_gmail_message' => switch (args['to']) {
          final String s when s.trim().isNotEmpty => s,
          final List l when l.isNotEmpty => l.join(', '),
          _ => null,
        },
        'manage_drive_access' => _arg(args, 'share_with'),
        'get_gmail_attachment_content' ||
        'get_drive_file_download_url' => _in(text, r'Saved to: (.+)$'),
        _ => null,
      },
      start: tool == 'manage_task'
          ? GoogleMoment.parse(_in(text, r'^- Due Date: (\d{4}-\d{2}-\d{2})'))
          : null,
      link: googleLink(
        _in(
          text,
          r'\b(?:Link|URL|link|View file|View copied file|PDF): (https://\S+?)[.,]?(?:\s|$)',
        ),
      ),
    );
  }
  return null;
}
