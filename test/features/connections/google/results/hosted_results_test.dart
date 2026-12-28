import 'dart:convert';

import 'package:brainiac_plus/core/google/google_remote_mcp.dart';
import 'package:brainiac_plus/features/connections/google/results/google_result.dart';
import 'package:brainiac_plus/features/connections/google/results/hosted_results.dart';
import 'package:flutter_test/flutter_test.dart';

import 'hosted_answers.dart';

T _read<T extends GoogleResult>(HostedAnswer a) {
  final r = readHostedResult(a.service, a.tool, a.args, jsonEncode(a.json));
  expect(r, isA<T>(), reason: a.tool);
  return r! as T;
}

void main() {
  test('code on Colab, with the error it stopped on', () {
    final r = _read<GoogleRun>(colabRun);
    expect(r.output, contains('epoch 3'));
    expect(r.error, "NameError: name 'modello' is not defined");
  });

  test('the key of a Colab machine never reaches the box', () {
    for (final (tool, json) in [
      ('list_runtimes', colabRuntimes.json),
      (
        'create_runtime',
        (colabRuntimes.json['runtimes']! as List).first as Map<String, Object?>,
      ),
    ]) {
      final r = readHostedResult(
        GoogleRemoteService.colab,
        tool,
        const {},
        jsonEncode(json),
      );
      final said = switch (r) {
        GoogleRows(:final rows) => rows.join(),
        GoogleDone(:final title, :final detail) => '$title $detail',
        _ => fail('$tool: $r'),
      };
      expect(said, isNot(contains('segreto')));
      expect(said, contains('GPU'));
    }
  });

  test('an answer of a notebook shows each source it cites once', () {
    final r = _read<GoogleRows>(notebookAnswer);
    expect(r.rows.map((s) => s.title), [
      'Programma dei lavori.pdf',
      'Avviso del comune',
    ]);
    expect(r.rows.last.detail, 'https://comune.example.org/avviso');
  });

  test('notebooks open on their page, a new source says its name', () {
    final list = _read<GoogleRows>(notebookList);
    expect(
      list.rows.first.link,
      Uri.parse('https://notebook.google.com/notebook/nb-1'),
    );
    expect(list.more, isTrue);
    final done = _read<GoogleDone>(notebookSource);
    expect(done.change, GoogleChange.saved);
    expect(done.title, 'Avviso del comune');
  });

  test('places with what the summary says of each', () {
    final r = _read<GooglePlaces>(mapsPlaces);
    expect(r.places.map((p) => p.name), ['Trattoria Esempio', 'Osteria Prova']);
    expect(r.places.first.link!.host, 'maps.google.com');
    expect(r.places.first.directions, isNotNull);
  });

  test('a route and the weather', () {
    final route = _read<GoogleRoutes>(mapsRoute);
    expect(route.routes.first.time, const Duration(seconds: 6120));
    expect(route.link!.queryParameters['travelmode'], 'driving');
    final w = _read<GoogleWeather>(mapsWeather);
    expect((w.now, w.sky, w.rain, w.humidity), (8.4, 'Pioggia debole', 70, 81));
    expect(w.wind, '12 km/h');
  });

  test('a report by one dimension has bars', () {
    final r = _read<GoogleTable>(analyticsReport);
    expect(r.bars, isTrue);
    expect(r.columns, ['country', 'active users']);
    expect(r.rows.first, ['Italy', '812']);
    expect(r.more, isTrue, reason: '5 rows of 9');
  });

  test('the day of a report is readable', () {
    final r = readHostedResult(
      GoogleRemoteService.analytics,
      'run_report',
      const {},
      jsonEncode({
        'dimensionHeaders': [
          {'name': 'date'},
        ],
        'metricHeaders': [
          {'name': 'sessions'},
        ],
        'rows': [
          {
            'dimensionValues': [
              {'value': '20261226'},
            ],
            'metricValues': [
              {'value': '20261226'},
            ],
          },
        ],
      }),
    );
    expect((r! as GoogleTable).rows.single, ['2026-12-26', '20261226']);
  });

  test('a query, in both shapes BigQuery has', () {
    final plain = _read<GoogleTable>(bigQueryRows);
    expect(plain.columns, ['mese', 'ordini', 'incasso']);
    expect(plain.numeric, {1, 2});
    final own = readHostedResult(
      GoogleRemoteService.bigquery,
      'execute_sql',
      const {},
      jsonEncode({
        'schema': bigQueryRows.json['schema'],
        'rows': [
          {
            'f': [
              {'v': 'ottobre'},
              {'v': '4'},
              {'v': '120.5'},
            ],
          },
        ],
      }),
    );
    expect((own! as GoogleTable).rows.single, ['ottobre', '4', '120.5']);
  });

  test('files of Cloud Storage and pages of documentation', () {
    final files = _read<GoogleFiles>(storageObjects);
    expect(files.files.map((f) => f.kind), [
      GoogleFileKind.folder,
      GoogleFileKind.image,
    ]);
    final docs = _read<GoogleRows>(developerDocs);
    expect(docs.rows.first.link!.host, 'docs.flutter.dev');
    expect(docs.rows.last.link, isNull, reason: 'not a site of Google');
  });

  test('a JSON cut anywhere gives a part or nothing', () {
    for (final a in hostedAnswers) {
      final text = jsonEncode(a.json);
      for (var end = 0; end < text.length; end += 5) {
        final r = readHostedResult(
          a.service,
          a.tool,
          a.args,
          text.substring(0, end),
          cut: true,
        );
        if (r is GoogleTable || r is GoogleRows || r is GoogleFiles) {
          expect(r!.more, isTrue, reason: '${a.tool} at $end');
        }
      }
    }
  });
}
