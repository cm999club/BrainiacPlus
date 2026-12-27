/// What a Google service answered, read from the text of its tool: the
/// shapes the boxes of the chat draw. Pure Dart.
sealed class GoogleResult {
  const GoogleResult({this.more = false, this.link});

  /// Not everything is here: the service has more pages, or the answer was
  /// cut on the way to the chat.
  final bool more;

  /// Where to see it on Google. Only addresses [googleLink] lets through.
  final Uri? link;
}

/// [raw] as a link a box may open: https and a Google address, nothing
/// else. What comes out of a mail or an invitation was written by others.
Uri? googleLink(String? raw) {
  final uri = Uri.tryParse(raw?.trim() ?? '');
  if (uri == null || !uri.isScheme('https') || uri.userInfo.isNotEmpty) {
    return null;
  }
  final host = uri.host.toLowerCase();
  // google.com/url sends on to any address it is given.
  if (uri.path == '/url' || uri.path == '/amp') return null;
  const others = {'goo.gl', 'maps.app.goo.gl', 'forms.gle'};
  return host == 'google.com' ||
          host.endsWith('.google.com') ||
          others.contains(host)
      ? uri
      : null;
}

/// One end of an event or of a busy time, with the clock of its calendar:
/// it is shown as Google wrote it, not moved to this computer's zone.
class GoogleMoment {
  const GoogleMoment(this.day, {this.hour, this.minute, this.zone});

  /// Midnight of the day.
  final DateTime day;
  final int? hour;
  final int? minute;

  /// «Europe/Rome», when Google says it.
  final String? zone;

  bool get allDay => hour == null;

  /// [raw] when it is in UTC («…Z»), on the clock of this computer: with no
  /// calendar behind it there is no other clock to show.
  static GoogleMoment? parseLocal(String? raw) {
    final at = DateTime.tryParse(raw?.trim() ?? '');
    if (at == null || !at.isUtc) return parse(raw);
    final here = at.toLocal();
    return GoogleMoment(
      DateTime(here.year, here.month, here.day),
      hour: here.hour,
      minute: here.minute,
    );
  }

  static final _shape = RegExp(
    r'^(\d{4})-(\d{2})-(\d{2})(?:T(\d{2}):(\d{2}))?[^\[]*(?:\[([A-Z]\w+/[\w/+-]+))?',
  );

  static GoogleMoment? parse(String? raw) {
    final m = _shape.firstMatch(raw?.trim() ?? '');
    if (m == null) return null;
    return GoogleMoment(
      DateTime(int.parse(m[1]!), int.parse(m[2]!), int.parse(m[3]!)),
      hour: int.tryParse(m[4] ?? ''),
      minute: int.tryParse(m[5] ?? ''),
      zone: m[6],
    );
  }
}

class GoogleEvent {
  const GoogleEvent({
    required this.title,
    required this.start,
    this.end,
    this.place,
    this.meet,
    this.link,
    this.guests = 0,
    this.cancelled = false,
  });

  final String title;
  final GoogleMoment start;
  final GoogleMoment? end;
  final String? place;
  final Uri? meet;
  final Uri? link;
  final int guests;
  final bool cancelled;

  /// The last day it covers. Google closes an all-day event on the day
  /// after.
  DateTime get lastDay {
    final e = end;
    if (e == null) return start.day;
    if (!e.allDay) return e.day;
    final last = DateTime(e.day.year, e.day.month, e.day.day - 1);
    return last.isBefore(start.day) ? start.day : last;
  }
}

class GoogleEvents extends GoogleResult {
  const GoogleEvents(this.events, {super.more});
  final List<GoogleEvent> events;
}

/// Who is busy and when.
class GoogleBusy extends GoogleResult {
  const GoogleBusy(this.calendars, {super.more});
  final List<({String name, List<(GoogleMoment, GoogleMoment)> busy})>
  calendars;
}

class GoogleMail {
  const GoogleMail({
    this.subject,
    this.from,
    this.to,
    this.date,
    this.text,
    this.link,
    this.unread = false,
    this.attachments = const [],
  });

  final String? subject;

  /// As in the header: «Name <address>», or one of the two.
  final String? from;
  final String? to;
  final DateTime? date;

  /// The snippet, or the start of the body.
  final String? text;
  final Uri? link;
  final bool unread;
  final List<({String name, String size})> attachments;
}

/// The name of a mail header, without the address when there is one.
String mailName(String? header) {
  final raw = (header ?? '').trim();
  final m = RegExp(r'^"?(.*?)"?\s*<([^>]+)>$').firstMatch(raw);
  final name = m?.group(1)?.trim() ?? '';
  return name.isNotEmpty ? name : m?.group(2) ?? raw;
}

/// Mails found, or the messages of one conversation ([subject]).
class GoogleMails extends GoogleResult {
  const GoogleMails(this.mails, {this.subject, super.more});
  final List<GoogleMail> mails;
  final String? subject;
}

/// One mail, opened.
class GoogleLetter extends GoogleResult {
  const GoogleLetter(this.mail, {super.more, super.link});
  final GoogleMail mail;
}

enum GoogleFileKind {
  folder,
  doc,
  sheet,
  slides,
  form,
  pdf,
  image,
  video,
  audio,
  other;

  static GoogleFileKind of(String mime) => switch (mime) {
    'application/vnd.google-apps.folder' => folder,
    'application/vnd.google-apps.document' => doc,
    'application/vnd.google-apps.spreadsheet' => sheet,
    'application/vnd.google-apps.presentation' => slides,
    'application/vnd.google-apps.form' => form,
    'application/pdf' => pdf,
    _ when mime.startsWith('image/') => image,
    _ when mime.startsWith('video/') => video,
    _ when mime.startsWith('audio/') => audio,
    _ when mime.contains('wordprocessingml') || mime == 'application/msword' =>
      doc,
    _ when mime.contains('spreadsheetml') || mime == 'text/csv' => sheet,
    _ when mime.contains('presentationml') => slides,
    _ => other,
  };
}

class GoogleFile {
  const GoogleFile({
    required this.name,
    required this.kind,
    this.modified,
    this.bytes,
    this.link,
    this.shared = false,
  });

  final String name;
  final GoogleFileKind kind;
  final DateTime? modified;
  final int? bytes;
  final Uri? link;

  /// Anyone with the link can open it.
  final bool shared;
}

class GoogleFiles extends GoogleResult {
  const GoogleFiles(this.files, {super.more});
  final List<GoogleFile> files;
}

/// A document, opened: its name and how it begins.
class GoogleDocument extends GoogleResult {
  const GoogleDocument({
    required this.name,
    required this.kind,
    this.text = '',
    super.more,
    super.link,
  });

  final String name;
  final GoogleFileKind kind;
  final String text;
}

/// Rows and columns: a range of Sheets, a report, a query.
class GoogleTable extends GoogleResult {
  const GoogleTable({
    required this.columns,
    required this.rows,
    this.title,
    this.total,
    this.numeric = const {},
    this.bars = false,
    super.more,
    super.link,
  });

  final String? title;
  final List<String> columns;
  final List<List<String>> rows;

  /// How many rows there are in all, when the service says it.
  final int? total;

  /// The columns that hold numbers.
  final Set<int> numeric;

  /// The first number column is worth a bar (a report by dimension).
  final bool bars;
}

class GoogleDeck extends GoogleResult {
  const GoogleDeck({
    required this.title,
    required this.slides,
    required this.total,
    super.more,
    super.link,
  });

  final String title;
  final List<({int number, String? title})> slides;
  final int total;
}

class GoogleForm extends GoogleResult {
  const GoogleForm({
    required this.title,
    required this.questions,
    this.description,
    this.answerLink,
    super.more,
    super.link,
  });

  final String title;
  final String? description;
  final List<({String title, bool required})> questions;

  /// The page where people answer.
  final Uri? answerLink;
}

class GoogleTask {
  const GoogleTask({
    required this.title,
    this.done = false,
    this.due,
    this.notes,
    this.sub = false,
  });

  final String title;
  final bool done;
  final DateTime? due;
  final String? notes;
  final bool sub;
}

class GoogleTasks extends GoogleResult {
  const GoogleTasks(this.tasks, {super.more});
  final List<GoogleTask> tasks;
}

class GooglePerson {
  const GooglePerson({
    required this.name,
    this.emails = const [],
    this.phones = const [],
    this.work,
    this.birthday,
  });

  final String name;
  final List<String> emails;
  final List<String> phones;
  final String? work;
  final String? birthday;
}

class GooglePeople extends GoogleResult {
  const GooglePeople(this.people, {super.more});
  final List<GooglePerson> people;
}

/// What a change came to, in the words the box puts on it.
enum GoogleChange {
  created,
  changed,
  deleted,
  sent,
  draft,
  shared,
  copied,
  saved,
  started,
  stopped,
}

/// Something was written on Google, and Google confirmed it.
class GoogleDone extends GoogleResult {
  const GoogleDone(
    this.change, {
    this.title,
    this.detail,
    this.start,
    this.end,
    super.link,
  });

  final GoogleChange change;
  final String? title;
  final String? detail;

  /// For an event: when it is.
  final GoogleMoment? start;
  final GoogleMoment? end;
}

class GooglePlace {
  const GooglePlace({this.name, this.about, this.link, this.directions});
  final String? name;
  final String? about;
  final Uri? link;
  final Uri? directions;
}

class GooglePlaces extends GoogleResult {
  const GooglePlaces(this.places, {super.more});
  final List<GooglePlace> places;
}

class GoogleRoutes extends GoogleResult {
  const GoogleRoutes(this.routes, {this.from, this.to, super.link});
  final List<({int meters, Duration time})> routes;
  final String? from;
  final String? to;
}

class GoogleWeather extends GoogleResult {
  const GoogleWeather({
    this.place,
    this.sky,
    this.now,
    this.feels,
    this.max,
    this.min,
    this.rain,
    this.humidity,
    this.wind,
    this.fahrenheit = false,
    super.link,
  });

  final String? place;

  /// «Partly cloudy», in the language that was asked.
  final String? sky;
  final double? now;
  final double? feels;
  final double? max;
  final double? min;

  /// Chance of rain, 0-100.
  final int? rain;
  final int? humidity;

  /// «12 km/h».
  final String? wind;
  final bool fahrenheit;
}

/// Code that ran on Colab.
class GoogleRun extends GoogleResult {
  const GoogleRun({this.output = '', this.error, super.more});
  final String output;

  /// The exception, when the code stopped on one.
  final String? error;
}

/// Names with a line under them: machines, services, buckets, tables,
/// pages of documentation, forms answered.
class GoogleRows extends GoogleResult {
  const GoogleRows(this.rows, {super.more});
  final List<({String title, String? detail, Uri? link})> rows;
}
