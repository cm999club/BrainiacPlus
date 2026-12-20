import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'local_ai_presets.dart';

// Pulling a model through Ollama's own API (`POST /api/pull`, streamed):
// real progress and a cancel, where `ollama pull` through a process gave
// neither and dumped its output at the end. No shell, loopback only, and
// nothing is loaded into the GPU after the pull.

/// How far a pull is: Ollama's last status, and the bytes of every layer
/// seen so far.
class PullProgress {
  const PullProgress({
    required this.status,
    required this.doneBytes,
    this.totalBytes,
    this.baseBytes = 0,
  });

  /// Ollama's words: «pulling manifest», «pulling» and a layer's digest,
  /// «verifying sha256 digest», «writing manifest».
  final String status;
  final int doneBytes;

  /// Null until the first layer is announced.
  final int? totalBytes;

  /// Of [doneBytes], what Ollama already had when this pull began: the
  /// `completed` of each layer's first line (a retried pull starts from
  /// the part it kept). The pace counts only the rest.
  final int baseBytes;

  @override
  String toString() => 'PullProgress($status, $doneBytes/$totalBytes)';
}

/// How a pull ended.
sealed class PullOutcome {
  const PullOutcome();
}

/// Ollama said «success»: the model is on disk.
class PullDone extends PullOutcome {
  const PullDone();

  @override
  String toString() => 'PullDone';
}

/// It stopped, and [reason] says why, in Italian.
class PullFailed extends PullOutcome {
  const PullFailed(this.reason);

  final String reason;

  @override
  String toString() => 'PullFailed($reason)';
}

/// The user cancelled it. Ollama keeps the layers it finished.
class PullCancelled extends PullOutcome {
  const PullCancelled();

  @override
  String toString() => 'PullCancelled';
}

/// One line of the stream, read.
sealed class PullEvent {
  const PullEvent();
}

class PullStatus extends PullEvent {
  const PullStatus(this.progress);

  final PullProgress progress;
}

class PullSucceeded extends PullEvent {
  const PullSucceeded();
}

class PullError extends PullEvent {
  const PullError(this.message);

  /// Ollama's own words.
  final String message;
}

/// Reads `/api/pull`'s NDJSON as it arrives, chunk by chunk.
///
/// A line cut between two chunks waits for its end. Ollama announces each
/// layer by its digest with `total`, and repeats it with `completed` as the
/// bytes come: the progress is the sum over every digest seen. A line
/// without a digest («pulling manifest», «writing manifest») changes only
/// the status.
class PullNdjson {
  String _partial = '';
  String _status = '';
  final _total = <String, int>{};
  final _done = <String, int>{};
  final _first = <String, int>{};

  List<PullEvent> feed(String chunk) {
    final lines = '$_partial$chunk'.split('\n');
    _partial = lines.removeLast();
    final events = <PullEvent>[];
    for (final raw in lines) {
      final line = raw.trim();
      if (line.isEmpty) continue;
      final Object? json;
      try {
        json = jsonDecode(line);
      } catch (_) {
        continue;
      }
      if (json is! Map) continue;
      final error = json['error'];
      if (error != null) {
        events.add(PullError('$error'));
        continue;
      }
      final status = json['status'];
      if (status == 'success') {
        events.add(const PullSucceeded());
        continue;
      }
      if (status is String) _status = status;
      final digest = json['digest'];
      if (digest is String && digest.isNotEmpty) {
        final total = json['total'];
        final completed = json['completed'];
        if (total is num) _total[digest] = total.toInt();
        // Ollama leaves `completed` out while it is 0.
        _first.putIfAbsent(
          digest,
          () => completed is num ? completed.toInt() : 0,
        );
        if (completed is num) {
          _done[digest] = completed.toInt();
        } else {
          _done.putIfAbsent(digest, () => 0);
        }
      }
      events.add(
        PullStatus(
          PullProgress(
            status: _status,
            doneBytes: _sum(_done),
            totalBytes: _total.isEmpty ? null : _sum(_total),
            baseBytes: _sum(_first),
          ),
        ),
      );
    }
    return events;
  }

  static int _sum(Map<String, int> bytes) =>
      bytes.values.fold(0, (sum, b) => sum + b);
}

/// One pull under way: its progress, how it ends, and its cancel.
class OllamaPull {
  OllamaPull._();

  // Single-subscription: what arrives before someone listens is kept.
  final _progress = StreamController<PullProgress>();
  final _outcome = Completer<PullOutcome>();
  HttpClient? _client;

  /// Every progress line, in order; closed when the pull ends.
  Stream<PullProgress> get progress => _progress.stream;

  /// How it ended; completes once.
  Future<PullOutcome> get outcome => _outcome.future;

  bool get isFinished => _outcome.isCompleted;

  /// Closes the connection now: Ollama stops, and the pull is cancelled.
  /// After the end it changes nothing.
  void cancel() => _finish(const PullCancelled());

  void _emit(PullProgress progress) {
    if (!_outcome.isCompleted) _progress.add(progress);
  }

  void _finish(PullOutcome outcome) {
    if (_outcome.isCompleted) return;
    _outcome.complete(outcome);
    unawaited(_progress.close());
    _client?.close(force: true);
  }
}

/// Pulls models through the local Ollama's `POST /api/pull`.
class OllamaPullClient {
  OllamaPullClient({
    this.baseUrl = LocalAiPresets.ollamaBaseUrl,
    HttpClient Function()? newClient,
    this.connectTimeout = const Duration(seconds: 5),
    this.idle = const Duration(minutes: 2),
  }) : _newClient = newClient ?? HttpClient.new;

  final String baseUrl;
  final HttpClient Function() _newClient;
  final Duration connectTimeout;

  /// How long Ollama may send nothing before the pull counts as stalled.
  final Duration idle;

  static const _loopbackHosts = {'127.0.0.1', 'localhost', '::1'};

  static const _stalled =
      'Ollama non manda più niente: lo scaricamento si è fermato';
  static const _halfway = 'Ollama ha chiuso lo scaricamento a metà';

  /// Starts pulling [model] (an Ollama tag, «qwen3-vl:4b»). Only to an
  /// Ollama on this machine: any other address fails without a request.
  OllamaPull pull(String model) {
    final pull = OllamaPull._();
    final base = Uri.tryParse(baseUrl.trim());
    if (base == null ||
        !(base.isScheme('http') || base.isScheme('https')) ||
        !_loopbackHosts.contains(base.host)) {
      pull._finish(const PullFailed('Ollama si scarica solo dal loopback'));
      return pull;
    }
    final client = _newClient()..connectionTimeout = connectTimeout;
    pull._client = client;
    unawaited(_run(pull, client, base, model));
    return pull;
  }

  Future<void> _run(
    OllamaPull pull,
    HttpClient client,
    Uri base,
    String model,
  ) async {
    final host = base.host.contains(':') ? '[${base.host}]' : base.host;
    final where = '$host:${base.port}';
    final path = base.path.replaceAll(RegExp(r'/+$'), '');
    final url = base.replace(path: '$path/api/pull');
    // Never 'insecure': only what the registry serves over TLS.
    final body = utf8.encode(jsonEncode({'model': model, 'stream': true}));

    final HttpClientResponse response;
    try {
      final request = await client.postUrl(url);
      request.headers.contentType = ContentType.json;
      request.contentLength = body.length;
      request.add(body);
      response = await request.close().timeout(idle);
    } on TimeoutException {
      pull._finish(const PullFailed(_stalled));
      return;
    } catch (_) {
      pull._finish(PullFailed('Ollama non risponde su $where'));
      return;
    }

    if (response.statusCode != 200) {
      String? error;
      try {
        final json = jsonDecode(
          await response.transform(utf8.decoder).join().timeout(idle),
        );
        final e = json is Map ? json['error'] : null;
        if (e is String && e.trim().isNotEmpty) error = e.trim();
      } catch (_) {
        // Not JSON, or not whole: the code says enough.
      }
      pull._finish(
        PullFailed(
          'Ollama ha risposto ${response.statusCode}'
          '${error == null ? '' : ': $error'}',
        ),
      );
      return;
    }

    final parser = PullNdjson();
    PullOutcome? read(List<PullEvent> events) {
      for (final event in events) {
        switch (event) {
          case PullStatus(:final progress):
            pull._emit(progress);
          case PullSucceeded():
            return const PullDone();
          case PullError(:final message):
            return PullFailed('Ollama: $message');
        }
      }
      return null;
    }

    try {
      await for (final chunk
          in response.transform(utf8.decoder).timeout(idle)) {
        final end = read(parser.feed(chunk));
        if (end != null) {
          pull._finish(end);
          return;
        }
      }
      // A last line without its newline.
      pull._finish(read(parser.feed('\n')) ?? const PullFailed(_halfway));
    } on TimeoutException {
      pull._finish(const PullFailed(_stalled));
    } catch (_) {
      // The connection dropped mid-way, or cancel() closed it (then the
      // outcome is already «cancelled»).
      pull._finish(const PullFailed(_halfway));
    }
  }
}
