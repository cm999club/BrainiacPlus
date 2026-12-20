import 'dart:async';

/// What opened the scope: the chip names the origin of a call that is not
/// this chat's («· in background», «· ricerca», «· notizie», «· altra chat»).
enum ScopeKind { chat, task, research, background, news }

/// Attribution by zone (D3): a call begun inside `run` or under `bind`
/// belongs to this scope, so a card shows only its own run's calls. The
/// [owner] is the chat controller that opened it, or null.
///
/// Pure Dart on purpose: `InferenceCallSnapshot` names the scope, and that
/// snapshot travels with `AnswerStats` into the chat history the MCP
/// server reads — a closure that must reach no Flutter. The meter itself
/// (`inference_activity.dart`) re-exports this file, so an importer of the
/// meter sees the scope where the design puts it.
class InferenceScope {
  InferenceScope(this.kind, {this.owner}) : id = ++_lastId;

  static int _lastId = 0;
  static final Object _key = Object();

  final int id;
  final ScopeKind kind;
  final Object? owner;

  /// The scope of the current zone, if any.
  static InferenceScope? get current => Zone.current[_key] as InferenceScope?;

  /// Runs [body] with this scope as the zone value: every `begin` inside,
  /// however deep, is attributed here.
  Future<T> run<T>(Future<T> Function() body) =>
      runZoned(body, zoneValues: {_key: this});

  /// Listens to [stream] inside the scope's zone and forwards it. An
  /// `async*` body runs in the zone where it is *listened*, not where it
  /// was created, so the subscription is made inside `runZoned`; pause,
  /// resume and cancel are forwarded, and cancel awaits the inner one, so
  /// the generator's `finally` runs inside the scope when the consumer
  /// leaves its `await for`.
  ///
  /// Cancel is forwarded only while the source is still live. Once it has
  /// delivered its done there is nothing left to await, and the future a
  /// finished `async*` returns from `cancel` is the SDK's shared null
  /// future, born in the root zone: handing it back would move the
  /// consumer's done out of its zone — under a fake clock it never came.
  Stream<T> bind<T>(Stream<T> stream) {
    StreamSubscription<T>? subscription;
    var done = false;
    late final StreamController<T> controller;
    controller = StreamController<T>(
      sync: true,
      onListen: () {
        subscription = runZoned(
          () => stream.listen(
            controller.add,
            onError: controller.addError,
            onDone: () {
              done = true;
              controller.close();
            },
          ),
          zoneValues: {_key: this},
        );
      },
      onPause: () => subscription?.pause(),
      onResume: () => subscription?.resume(),
      onCancel: () {
        final live = subscription;
        subscription = null;
        if (live == null || done) return null;
        return live.cancel();
      },
    );
    return controller.stream;
  }

  @override
  String toString() =>
      'InferenceScope#$id(${kind.name}${owner == null ? '' : ', owned'})';
}
