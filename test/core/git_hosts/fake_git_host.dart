// A Git server made of answers written down: every request is kept, so a
// test can say what was asked and where the token went.
import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

typedef Answer = FutureOr<http.Response> Function(http.Request r);

class FakeGitHost {
  FakeGitHost(this.answers);

  /// `METHOD /path` → the answer; the path as it travels, without the query.
  final Map<String, Answer> answers;
  final List<http.Request> asked = [];

  http.Client open() => MockClient((r) async {
    asked.add(r);
    final a = answers['${r.method} ${r.url.path}'];
    return a == null ? page(404) : await a(r);
  });

  List<String> get lines => [
    for (final r in asked)
      '${r.method} ${r.url.path}${r.url.hasQuery ? '?${r.url.query}' : ''}',
  ];
}

Answer json(Object? body, {int status = 200}) =>
    (_) => http.Response.bytes(
      utf8.encode(jsonEncode(body)),
      status,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );

http.Response page(int status) =>
    http.Response('<html>', status, headers: {'content-type': 'text/html'});
