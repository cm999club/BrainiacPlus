/// HTTPS reads and downloads for the ArtCraft feed and the Launcher's
/// AppImage: redirects followed but never away from HTTPS, timeouts on
/// headers and body, Italian errors. The network is one function each, so
/// tests inject their own.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart' as crypto;

import '../../core/services/process_runner.dart';

/// GET [url] as text.
typedef CraftHttpText = Future<String> Function(Uri url);

/// Streams [url] into [target], reporting bytes as they arrive.
typedef CraftDownloader =
    Future<void> Function(
      Uri url,
      File target, {
      void Function(int received, int? total)? onProgress,
    });

/// A network failure, phrased for the user.
class CraftNetworkException implements Exception {
  const CraftNetworkException(this.message);
  final String message;
  @override
  String toString() => message;
}

const _userAgent = 'BrainiacPlus';
const _timeout = Duration(seconds: 20);

const craftInsecureRedirect =
    'Il server ha rimandato a un indirizzo non HTTPS: richiesta rifiutata.';

/// True when [requested] was HTTPS and a hop of [locations] is not. dart:io
/// follows a redirect to `http:` by itself, so its answer must not be used.
bool craftRedirectLeavesHttps(Uri requested, Iterable<Uri> locations) {
  if (requested.scheme != 'https') return false;
  var at = requested;
  for (final location in locations) {
    at = at.resolveUri(location);
    if (at.scheme != 'https') return true;
  }
  return false;
}

/// The default [CraftHttpText].
Future<String> craftHttpGetText(Uri url) async {
  final client = HttpClient()
    ..connectionTimeout = _timeout
    ..userAgent = _userAgent;
  try {
    final req = await client.getUrl(url);
    final res = await req.close().timeout(_timeout);
    if (craftRedirectLeavesHttps(url, res.redirects.map((r) => r.location))) {
      throw const CraftNetworkException(craftInsecureRedirect);
    }
    final text = await res
        .transform(const Utf8Decoder(allowMalformed: true))
        .join()
        .timeout(_timeout);
    if (res.statusCode == HttpStatus.ok) return text;
    throw CraftNetworkException('${url.host} ha risposto ${res.statusCode}.');
  } on TimeoutException {
    throw CraftNetworkException(
      '${url.host} non ha risposto entro ${_timeout.inSeconds} secondi.',
    );
  } on IOException catch (e) {
    final why = e is SocketException ? (e.osError?.message ?? e.message) : e;
    throw CraftNetworkException('${url.host} non raggiungibile ($why).');
  } finally {
    client.close(force: true);
  }
}

/// The default [CraftDownloader]: chunked, 60 s without bytes is a failure.
Future<void> craftHttpDownload(
  Uri url,
  File target, {
  void Function(int received, int? total)? onProgress,
}) async {
  final client = HttpClient()
    ..connectionTimeout = _timeout
    ..userAgent = _userAgent;
  try {
    final request = await client.getUrl(url);
    request.followRedirects = true;
    final response = await request.close().timeout(const Duration(seconds: 60));
    if (craftRedirectLeavesHttps(
      url,
      response.redirects.map((r) => r.location),
    )) {
      throw HttpException(craftInsecureRedirect, uri: url);
    }
    if (response.statusCode != HttpStatus.ok) {
      throw HttpException('HTTP ${response.statusCode}', uri: url);
    }
    final total = response.contentLength >= 0 ? response.contentLength : null;
    final sink = target.openWrite();
    var received = 0;
    try {
      await for (final chunk in response.timeout(const Duration(seconds: 60))) {
        sink.add(chunk);
        received += chunk.length;
        onProgress?.call(received, total);
      }
    } finally {
      await sink.close();
    }
  } finally {
    client.close(force: true);
  }
}

/// Lowercase hex SHA-256 of [file], streamed.
Future<String> craftSha256OfFile(File file) async {
  final digest = await crypto.sha256.bind(file.openRead()).first;
  return digest.toString();
}

/// A fresh temp directory only this user can enter (0700); fails closed.
Future<Directory> craftPrivateTemp({
  ProcessRunner runner = const SystemProcessRunner(),
}) async {
  final dir = await Directory.systemTemp.createTemp('brainiac-craft-');
  String? problem;
  try {
    final r = await runner.run('/bin/chmod', ['700', dir.path]);
    if (!r.ok) problem = r.combined;
  } on Exception catch (e) {
    problem = '$e';
  }
  if (problem == null) return dir;
  await dir.delete(recursive: true);
  throw FileSystemException(
    'i permessi 0700 non sono stati applicati ($problem)',
    dir.path,
  );
}
