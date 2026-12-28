import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/services/project_manifest.dart' show isLoopbackUrl;
import 'notebooklm_client.dart';

/// NotebookLM as the project's sources, the research and the Settings
/// «Ricerca» section use it. A Provider so tests never reach the real one (it
/// is the person's Google account).
final notebookLmClientProvider = Provider<NotebookLmClient>(
  (ref) => NotebookLmClient(),
);

/// Where the account stands, as the last check found it.
enum NlmPhase { unchecked, checking, ready, notConnected, authExpired, failed }

/// The outcome of a check of NotebookLM: [notebooks] when [phase] is
/// [NlmPhase.ready], [message] (Italian, fit to show) when it failed.
class NotebookLmStatus {
  final NlmPhase phase;
  final String message;
  final List<NlmNotebook> notebooks;

  const NotebookLmStatus(
    this.phase, {
    this.message = '',
    this.notebooks = const [],
  });
}

/// The last check of NotebookLM, kept for the session. The app never asks on
/// its own: [check] runs when the user presses «Controlla NotebookLM» or
/// «Ricontrolla», and whatever it found stays here, so opening Settings again
/// shows it without another call to the Google account.
class NotebookLmStatusController extends StateNotifier<NotebookLmStatus> {
  final NotebookLmClient Function() _client;

  NotebookLmStatusController(this._client)
    : super(const NotebookLmStatus(NlmPhase.unchecked));

  Future<void> check() async {
    if (state.phase == NlmPhase.checking) return;
    state = const NotebookLmStatus(NlmPhase.checking);
    NotebookLmStatus found;
    try {
      final notebooks = await _client().listNotebooks();
      found = NotebookLmStatus(NlmPhase.ready, notebooks: notebooks);
    } on NlmException catch (e) {
      found = NotebookLmStatus(switch (e.failure) {
        NlmFailure.notConnected => NlmPhase.notConnected,
        NlmFailure.authExpired => NlmPhase.authExpired,
        _ => NlmPhase.failed,
      }, message: e.message);
    } catch (e) {
      found = NotebookLmStatus(NlmPhase.failed, message: '$e');
    }
    // The answer of a call that outlived the app's state is dropped.
    if (mounted) state = found;
  }
}

final notebookLmStatusProvider =
    StateNotifierProvider<NotebookLmStatusController, NotebookLmStatus>(
      (ref) =>
          NotebookLmStatusController(() => ref.read(notebookLmClientProvider)),
    );

/// Whether the SearXNG at an address answers. Injected in tests.
typedef SearxngProbe = Future<bool> Function(String endpoint);

final searxngProbeProvider = Provider<SearxngProbe>((ref) => probeSearxng);

/// `GET <endpoint>/healthz` with [timeout] on connecting and on answering;
/// true on a 200. Never throws: an address that fails reads as «spento».
/// Only the loopback is ever called (the same rule as the search itself);
/// any other address is false without a connection.
Future<bool> probeSearxng(
  String endpoint, {
  Duration timeout = const Duration(seconds: 2),
}) async {
  final base = endpoint.trim();
  if (!isLoopbackUrl(base)) return false;
  final client = HttpClient()
    ..connectionTimeout = timeout
    // A proxy of the environment has nothing to do with a local container.
    ..findProxy = ((_) => 'DIRECT');
  try {
    final trimmed = base.endsWith('/')
        ? base.substring(0, base.length - 1)
        : base;
    final request = await client
        .getUrl(Uri.parse('$trimmed/healthz'))
        .timeout(timeout);
    final response = await request.close().timeout(timeout);
    await response.drain<void>().timeout(timeout);
    return response.statusCode == 200;
  } catch (_) {
    return false;
  } finally {
    client.close(force: true);
  }
}
