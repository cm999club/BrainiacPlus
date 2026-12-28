import 'dart:convert';

import '../../../../core/google/google_remote_mcp.dart';
import 'google_result.dart';
import 'suite_results.dart' show clipText, numericColumns;

/// Reads what the servers Google keeps online answer: JSON, one shape per
/// tool, as their `tools/list` described it on 2026-12-26. Null for
/// anything else.
GoogleResult? readHostedResult(
  GoogleRemoteService service,
  String tool,
  Map<String, Object?> args,
  String output, {
  bool cut = false,
}) {
  final json = cut ? decodeCutJson(output) : _decode(output);
  if (json is! Map<String, dynamic>) return null;
  return switch ((service, tool)) {
    (GoogleRemoteService.notebook, 'ask_notebook') => _cited(json, cut),
    (GoogleRemoteService.notebook, 'list_notebooks') => _rows(
      cut || _more(json),
      [for (final n in _maps(json['notebooks'])) _notebook(n)],
    ),
    (GoogleRemoteService.notebook, 'get_notebook') => _rows(cut, [
      _notebook(json),
    ]),
    (GoogleRemoteService.notebook, 'create_notebook') => GoogleDone(
      GoogleChange.created,
      title: _text(json['displayName']),
    ),
    (GoogleRemoteService.notebook, 'update_notebook') => GoogleDone(
      GoogleChange.changed,
      title: _text(json['displayName']),
    ),
    (GoogleRemoteService.notebook, 'list_sources') => _rows(
      cut || _more(json),
      [for (final s in _maps(json['sources'])) _notebookSource(s)],
    ),
    (GoogleRemoteService.notebook, 'get_source') => _rows(cut, [
      _notebookSource(json),
    ]),
    (GoogleRemoteService.notebook, 'create_source' || 'upload_source') =>
      switch (_notebookSource(json)) {
        final s => GoogleDone(
          GoogleChange.saved,
          title: s.title.isEmpty ? null : s.title,
          detail: s.detail,
        ),
      },
    (GoogleRemoteService.colab, 'execute_code') => _run(json, cut),
    (GoogleRemoteService.colab, 'list_runtimes') => _rows(cut, [
      for (final r in _maps(json['runtimes'])) _runtime(r),
    ]),
    (GoogleRemoteService.colab, 'create_runtime') => GoogleDone(
      GoogleChange.started,
      title: _runtime(json).title,
    ),
    (GoogleRemoteService.colab, 'delete_runtime') => const GoogleDone(
      GoogleChange.stopped,
    ),
    (GoogleRemoteService.maps, 'search_places') => _places(json, cut),
    (GoogleRemoteService.maps, 'compute_routes') => _routes(json, args),
    (GoogleRemoteService.maps, 'lookup_weather') => _weather(json, args),
    (GoogleRemoteService.analytics, 'run_report' || 'run_realtime_report') =>
      _report(json, cut),
    (
      GoogleRemoteService.bigquery,
      'execute_sql' || 'execute_sql_readonly' || 'get_query_results',
    ) =>
      _query(json, cut),
    (GoogleRemoteService.bigquery, 'list_dataset_ids') =>
      _rows(cut || _more(json), [
        for (final d in _maps(json['datasets']))
          (title: _last(d['id']), detail: _text(d['location']), link: null),
      ]),
    (GoogleRemoteService.bigquery, 'list_table_ids') =>
      _rows(cut || _more(json), [
        for (final t in _maps(json['tables']))
          (title: _last(t['id']), detail: _text(t['type']), link: null),
      ]),
    (GoogleRemoteService.cloudRun, 'list_services') => _rows(cut, [
      for (final s in _maps(json['services']))
        (title: _last(s['name']), detail: _text(s['uri']), link: null),
    ]),
    (GoogleRemoteService.cloudRun, 'get_service') => _rows(cut, [
      (title: _last(json['name']), detail: _text(json['uri']), link: null),
    ]),
    (GoogleRemoteService.cloudStorage, 'list_buckets') => _rows(
      cut || _more(json),
      switch (_maps(json['buckets'])) {
        [] => [
          for (final b in _list(json['bucketNames']))
            (title: _last(b), detail: null, link: null),
        ],
        final buckets => [
          for (final b in buckets)
            (
              title: _last(b['bucketName']),
              detail: _text(b['location']),
              link: null,
            ),
        ],
      },
    ),
    (GoogleRemoteService.cloudStorage, 'list_objects') => _objects(json, cut),
    (GoogleRemoteService.cloudStorage, 'write_text') => GoogleDone(
      GoogleChange.saved,
      title: _text(json['objectName']),
      detail: _text(json['bucketName']),
    ),
    (GoogleRemoteService.cloudStorage, 'create_bucket') => GoogleDone(
      GoogleChange.created,
      title: _text(args['bucketName']),
    ),
    (GoogleRemoteService.cloudStorage, 'delete_bucket' || 'delete_object') =>
      GoogleDone(
        GoogleChange.deleted,
        title: _text(args['objectName']) ?? _text(args['bucketName']),
      ),
    (GoogleRemoteService.developerDocs, 'search_documents') => _docs([
      for (final r in _maps(json['results'])) (r['parent'], r['content']),
    ], cut),
    (GoogleRemoteService.developerDocs, 'answer_query') => _docs([
      for (final r in _list(json['references'])) (r, null),
    ], cut),
    (GoogleRemoteService.developerDocs, 'get_documents') => _docs([
      for (final d in _maps(json['documents']))
        (d['name'], d['title'] ?? d['content']),
    ], cut),
    _ => null,
  };
}

Object? _decode(String text) {
  try {
    return jsonDecode(text);
  } on FormatException {
    return null;
  }
}

/// A JSON text that was cut somewhere: what came before the cut, closed
/// after its last whole element. Null when nothing can be saved.
Object? decodeCutJson(String text) {
  final open = <String>[];
  var inText = false, escaped = false;
  var keep = -1;
  var closing = '';
  for (var i = 0; i < text.length; i++) {
    final c = text[i];
    if (inText) {
      if (escaped) {
        escaped = false;
      } else if (c == r'\') {
        escaped = true;
      } else if (c == '"') {
        inText = false;
      }
      continue;
    }
    switch (c) {
      case '"':
        inText = true;
      case '{':
        open.add('}');
      case '[':
        open.add(']');
      case '}' || ']':
        if (open.isEmpty) return null;
        open.removeLast();
        keep = i + 1;
        closing = open.reversed.join();
        if (open.isEmpty) return _decode(text.substring(0, keep));
      case ',':
        keep = i;
        closing = open.reversed.join();
    }
  }
  return keep < 0 ? null : _decode(text.substring(0, keep) + closing);
}

List<Object?> _list(Object? v) => v is List ? v : const [];

List<Map<String, dynamic>> _maps(Object? v) => [
  for (final e in _list(v))
    if (e is Map<String, dynamic>) e,
];

Map<String, dynamic> _map(Object? v) =>
    v is Map<String, dynamic> ? v : const {};

String? _text(Object? v) => switch (v) {
  final String s when s.trim().isNotEmpty => s.trim(),
  final num n => '$n',
  _ => null,
};

double? _num(Object? v) => switch (v) {
  final num n => n.toDouble(),
  final String s => double.tryParse(s),
  _ => null,
};

/// «projects/p/locations/l/services/shop» and «project:dataset.table» both
/// end with the name a person knows.
String _last(Object? v) =>
    (_text(v) ?? '').split(RegExp(r'[/:]')).last.split('.').last;

bool _more(Map<String, dynamic> json) => _text(json['nextPageToken']) != null;

GoogleResult? _rows(
  bool more,
  List<({String title, String? detail, Uri? link})> rows,
) {
  final named = [
    for (final r in rows)
      if (r.title.isNotEmpty) r,
  ];
  return named.isEmpty ? null : GoogleRows(named, more: more);
}

// --------------------------------------------------------------- Notebook

({String title, String? detail, Uri? link}) _notebook(Map<String, dynamic> n) {
  final id = _last(n['name']);
  return (
    title: _text(n['displayName']) ?? id,
    detail: null,
    link: id.isEmpty
        ? null
        : googleLink('https://notebook.google.com/notebook/$id'),
  );
}

({String title, String? detail, Uri? link}) _notebookSource(
  Map<String, dynamic> s,
) {
  final url = _text(s['originalUrl']) ?? _text(_map(s['webContent'])['url']);
  final title = _text(s['displayName']);
  return (
    title: title ?? url ?? '',
    detail: title == null ? null : url,
    link: null,
  );
}

/// The sources an answer leans on, each once: the answer itself is in the
/// chat's own words above.
GoogleResult? _cited(Map<String, dynamic> json, bool cut) {
  final seen = <Object?>{};
  return _rows(cut, [
    for (final c in _maps(_map(json['groundingMetadata'])['groundingChunks']))
      if (_map(c['sourceReference']) case final s
          when s.isNotEmpty && seen.add(s['source']))
        _notebookSource(s),
  ]);
}

// ------------------------------------------------------------------- Colab

/// A machine by its hardware. Its `connectionInfo` holds a key: it is not
/// read here.
({String title, String? detail, Uri? link}) _runtime(Map<String, dynamic> r) {
  final spec = _map(r['runtimeSpec']);
  final chip = _text(spec['accelerator']);
  final kind = (_text(spec['variant']) ?? '').replaceFirst('VARIANT_', '');
  return (
    title: chip == null || chip == 'NONE' ? 'CPU' : '$kind $chip'.trim(),
    detail: _last(r['name']),
    link: null,
  );
}

GoogleResult? _run(Map<String, dynamic> json, bool cut) {
  final failure = _map(json['executionError']);
  final error = [?_text(failure['name']), ?_text(failure['value'])].join(': ');
  final output = [
    for (final key in const ['stdout', 'result'])
      if (json[key] case final String s when s.trim().isNotEmpty) s.trimRight(),
  ].join('\n');
  if (output.isEmpty && error.isEmpty) return null;
  // The end of a long output is where the result is.
  final lines = output.split('\n');
  final tail = lines.length > 200 ? lines.sublist(lines.length - 200) : lines;
  return GoogleRun(
    output: tail.join('\n'),
    error: error.isEmpty ? null : clipText(error, 400),
    more: cut || json['outputTruncated'] == true || tail.length < lines.length,
  );
}

// -------------------------------------------------------------------- Maps

GoogleResult? _places(Map<String, dynamic> json, bool cut) {
  final summary = (_text(json['summary']) ?? '').split(
    RegExp(r'\n+|(?<=\])\.? (?=[A-Z*])'),
  );
  final places = <GooglePlace>[];
  for (final (i, p) in _maps(json['places']).indexed) {
    final links = _map(p['googleMapsLinks']);
    // The summary says «… [0]»: the number is the place in the list.
    final said = summary.where((s) => s.contains('[$i]')).firstOrNull;
    final name = RegExp(r'\*\*(.+?)\*\*').firstMatch(said ?? '')?.group(1);
    final about = said
        ?.replaceAll(RegExp(r'\s*\[\d+(?:, ?\d+)*\]'), '')
        .replaceAll('**', '')
        .replaceFirst(RegExp(r'^[-*•\d.\s]+'), '');
    places.add(
      GooglePlace(
        name: name?.replaceAll(RegExp(r'[:.]$'), ''),
        about: about == null ? null : clipText(about, 260),
        link: googleLink(_text(links['placeUrl'])),
        directions: googleLink(_text(links['directionsUrl'])),
      ),
    );
  }
  return places.isEmpty ? null : GooglePlaces(places, more: cut);
}

String? _spot(Object? v) {
  final m = _map(v);
  return _text(m['address']) ?? (v is String ? _text(v) : null);
}

GoogleResult? _routes(Map<String, dynamic> json, Map<String, Object?> args) {
  final routes = [
    for (final r in _maps(json['routes']))
      if ((
            _num(r['distanceMeters']),
            double.tryParse((_text(r['duration']) ?? '').replaceFirst('s', '')),
          )
          case (final meters?, final seconds?))
        (meters: meters.round(), time: Duration(seconds: seconds.round())),
  ];
  if (routes.isEmpty) return null;
  final from = _spot(args['origin']), to = _spot(args['destination']);
  return GoogleRoutes(
    routes,
    from: from,
    to: to,
    link: from == null || to == null
        ? null
        : Uri.https('www.google.com', '/maps/dir/', {
            'api': '1',
            'origin': from,
            'destination': to,
            'travelmode': ?switch (_text(args['travelMode'])) {
              'WALK' => 'walking',
              'BICYCLE' => 'bicycling',
              'TRANSIT' => 'transit',
              'DRIVE' => 'driving',
              _ => null,
            },
          }),
  );
}

GoogleResult? _weather(Map<String, dynamic> json, Map<String, Object?> args) {
  double? degrees(String key) => _num(_map(json[key])['degrees']);
  final now = degrees('temperature');
  final max = degrees('maxTemperature');
  if (now == null && max == null) return null;
  final speed = _map(_map(json['wind'])['speed']);
  final chance = _map(_map(json['precipitation'])['probability'])['percent'];
  return GoogleWeather(
    place: _spot(json['returnedLocation']) ?? _spot(args['location']),
    sky: _text(_map(_map(json['weatherCondition'])['description'])['text']),
    now: now,
    max: max,
    min: degrees('minTemperature'),
    feels: degrees('feelsLikeTemperature'),
    rain: _num(chance)?.round(),
    humidity: _num(json['relativeHumidity'])?.round(),
    wind: switch (_num(speed['value'])) {
      final v? =>
        '${v.round()} ${speed['unit'] == 'MILES_PER_HOUR' ? 'mph' : 'km/h'}',
      null => null,
    },
    fahrenheit:
        _map(json[now == null ? 'maxTemperature' : 'temperature'])['unit'] ==
        'FAHRENHEIT',
    link: googleLink(_text(_map(json['attribution'])['url'])),
  );
}

// ------------------------------------------------- Analytics and BigQuery

GoogleResult? _report(Map<String, dynamic> json, bool cut) {
  final names = [
    for (final h in _maps(json['dimensionHeaders'])) _text(h['name']) ?? '',
  ];
  final metrics = [
    for (final h in _maps(json['metricHeaders'])) _text(h['name']) ?? '',
  ];
  final width = names.length + metrics.length;
  final rows = [
    for (final r in _maps(json['rows']))
      if ([
            for (final (i, v) in _maps(r['dimensionValues']).indexed)
              _dimension(names.elementAtOrNull(i), _text(v['value']) ?? ''),
            for (final v in _maps(r['metricValues']))
              _figure(_text(v['value']) ?? ''),
          ]
          case final cells when cells.length == width)
        cells,
  ];
  if (rows.isEmpty) return null;
  final total = _num(json['rowCount'])?.round();
  return GoogleTable(
    columns: [
      for (final n in [...names, ...metrics]) _spaced(n),
    ],
    rows: rows,
    numeric: {for (var i = names.length; i < width; i++) i},
    total: total,
    bars: names.length == 1 && rows.length > 1 && metrics.isNotEmpty,
    more: cut || (total != null && total > rows.length),
  );
}

/// Analytics writes the day as «20261226».
String _dimension(String? name, String value) =>
    name == 'date' && RegExp(r'^\d{8}$').hasMatch(value)
    ? '${value.substring(0, 4)}-${value.substring(4, 6)}-${value.substring(6)}'
    : value;

/// «activeUsers» → «active users».
String _spaced(String name) => name.replaceAllMapped(
  RegExp(r'(?<=[a-z])[A-Z]'),
  (m) => ' ${m[0]!.toLowerCase()}',
);

/// 0.4666666666 → 0.47; «20261226» stays.
String _figure(String raw) => RegExp(r'^-?\d+\.\d{3,}$').hasMatch(raw)
    ? double.parse(raw).toStringAsFixed(2)
    : raw;

GoogleResult? _query(Map<String, dynamic> json, bool cut) {
  final columns = [
    for (final f in _maps(_map(json['schema'])['fields']))
      _text(f['name']) ?? '',
  ];
  if (columns.isEmpty) {
    final touched = _num(json['numDmlAffectedRows'])?.round();
    return touched == null
        ? null
        : GoogleDone(GoogleChange.changed, detail: '$touched');
  }
  final rows = <List<String>>[];
  for (final r in _maps(json['rows'])) {
    // BigQuery's own shape is {f: [{v: …}]}; a plain object by name is read
    // too.
    final cells = r['f'] is List
        ? [for (final c in _maps(r['f'])) _value(c['v'])]
        : [for (final c in columns) _value(r[c])];
    if (cells.length == columns.length) rows.add(cells);
  }
  if (rows.isEmpty) return null;
  final total = _num(json['totalRows'])?.round();
  return GoogleTable(
    columns: columns,
    rows: rows,
    numeric: numericColumns(rows, columns.length),
    total: total,
    more:
        cut ||
        _text(json['pageToken']) != null ||
        (total != null && total > rows.length),
  );
}

String _value(Object? v) => switch (v) {
  null => '',
  final String s => _figure(s),
  final num n => _figure('$n'),
  final bool b => '$b',
  _ => jsonEncode(v),
};

// ------------------------------------------------ Cloud Storage and pages

GoogleResult? _objects(Map<String, dynamic> json, bool cut) {
  final folders = [
    for (final p in _list(json['prefixes']))
      if (_text(p) case final name?)
        GoogleFile(name: name, kind: GoogleFileKind.folder),
  ];
  final objects = switch (_maps(json['objects'])) {
    [] => [
      for (final n in _list(json['objectNames']))
        if (_text(n) case final name?)
          GoogleFile(name: name, kind: GoogleFileKind.other),
    ],
    final found => [
      for (final o in found)
        if (_text(o['objectName']) case final name?)
          GoogleFile(
            name: name,
            kind: GoogleFileKind.of(_text(o['contentType']) ?? ''),
            bytes: _num(o['size'])?.round(),
            modified: DateTime.tryParse(
              _text(o['timeLastModified']) ?? '',
            )?.toLocal(),
          ),
    ],
  };
  final files = [...folders, ...objects];
  return files.isEmpty ? null : GoogleFiles(files, more: cut || _more(json));
}

/// Where Google keeps its documentation: the only pages these results name.
const _docHosts = {
  'google.com', 'flutter.dev', 'dart.dev', 'android.com', 'firebase.google.com',
  'go.dev', 'chrome.com', 'web.dev', 'tensorflow.org', 'kotlinlang.org', //
};

Uri? _docLink(String name) {
  final uri = Uri.tryParse('https://${name.replaceFirst('documents/', '')}');
  if (uri == null || uri.userInfo.isNotEmpty) return null;
  return _docHosts.any((h) => uri.host == h || uri.host.endsWith('.$h'))
      ? uri
      : null;
}

/// The pages, once each, in the order Google gave them.
GoogleResult? _docs(List<(Object?, Object?)> found, bool cut) {
  final rows = <String, ({String title, String? detail, Uri? link})>{};
  for (final (parent, content) in found) {
    final name = _text(parent);
    if (name == null || rows.containsKey(name)) continue;
    final page = name.replaceFirst('documents/', '');
    final heading = clipText(
      (_text(content) ?? '').split('\n').first.replaceFirst(RegExp('^#+ '), ''),
      90,
    );
    rows[name] = (
      title: heading.isEmpty ? page : heading,
      detail: heading.isEmpty ? null : page,
      link: _docLink(name),
    );
  }
  return _rows(cut, rows.values.toList());
}
