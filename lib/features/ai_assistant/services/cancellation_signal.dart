/// Cooperative cancel signal shared between a run's owner (queue / chat
/// controller) and its transport: [cancel] both stops the loop at the next
/// checkpoint and aborts the in-flight model call via [attachAbort].
class CancellationSignal {
  bool _cancelled = false;
  bool _expired = false;
  void Function()? _abort;
  final List<void Function()> _onCancel = [];

  bool get isCancelled => _cancelled;

  /// Il tetto di tempo dell'autopilota è scaduto: la chiamata in corso si
  /// interrompe, ma il compito non è annullato — si ferma a chiedere, con
  /// la trascrizione da riprendere.
  bool get isExpired => _expired;

  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    _abort?.call();
    for (final listener in List.of(_onCancel)) {
      listener();
    }
  }

  /// Interrompe la chiamata in corso SENZA annullare: la run finisce con
  /// `SegmentEndReason.ceiling` e lascia una `SuspendedRun`.
  void expire() {
    if (_expired) return;
    _expired = true;
    _abort?.call();
  }

  /// Chi aspetta (l'autopilota che attende il motore) e vuole sapere subito
  /// di un «Ferma».
  void onCancel(void Function() listener) {
    if (_cancelled) {
      listener();
    } else {
      _onCancel.add(listener);
    }
  }

  /// Registers how to abort the current in-flight call. If the signal is
  /// already cancelled the abort runs immediately (cancel raced the attach).
  void attachAbort(void Function() abort) {
    _abort = abort;
    if (_cancelled) abort();
  }

  void detachAbort() => _abort = null;
}
