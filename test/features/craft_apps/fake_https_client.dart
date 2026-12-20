import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// One redirect hop as dart:io records it: the Location header as sent,
/// not resolved (it may be relative).
class FakeRedirect implements RedirectInfo {
  const FakeRedirect(this.location);

  FakeRedirect.to(String location) : this(Uri.parse(location));

  @override
  final Uri location;

  @override
  int get statusCode => HttpStatus.found;

  @override
  String get method => 'GET';
}

/// An [HttpClient] that never opens a socket: every GET answers 200 with
/// [body], as if it had already followed [redirects]. A loopback test
/// server cannot speak TLS, so this is how the default HTTP functions are
/// driven with an `https://` URL. Install it with [HttpOverrides.runZoned].
class FakeHttpsClient implements HttpClient {
  FakeHttpsClient({this.redirects = const [], this.body = 'ok'});

  final List<RedirectInfo> redirects;
  final String body;

  /// The URLs asked, in order.
  final requested = <Uri>[];
  bool closed = false;

  @override
  Duration? connectionTimeout;

  @override
  String? userAgent;

  @override
  Future<HttpClientRequest> getUrl(Uri url) async {
    requested.add(url);
    return _FakeRequest(this);
  }

  @override
  void close({bool force = false}) => closed = true;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeRequest implements HttpClientRequest {
  _FakeRequest(this._client);

  final FakeHttpsClient _client;

  @override
  bool followRedirects = true;

  @override
  final HttpHeaders headers = _FakeHeaders();

  @override
  Future<HttpClientResponse> close() async =>
      _FakeResponse(_client.redirects, utf8.encode(_client.body));

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeResponse extends Stream<List<int>> implements HttpClientResponse {
  _FakeResponse(this.redirects, this._bytes);

  final List<int> _bytes;

  @override
  final List<RedirectInfo> redirects;

  @override
  int get statusCode => HttpStatus.ok;

  @override
  int get contentLength => _bytes.length;

  @override
  final HttpHeaders headers = _FakeHeaders();

  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int> event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => Stream<List<int>>.value(_bytes).listen(
    onData,
    onError: onError,
    onDone: onDone,
    cancelOnError: cancelOnError,
  );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeHeaders implements HttpHeaders {
  final _values = <String, String>{};

  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) =>
      _values[name.toLowerCase()] = '$value';

  @override
  String? value(String name) => _values[name.toLowerCase()];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
