import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'ai_chat_controller.dart';

/// The chat's scope — «Chat libera» (null) or a project path — is the
/// single [activeProjectProvider]. These helpers make every change of it
/// deliberate: the selector saves an explicit choice, and a project page
/// borrows the scope only while it is open.

const _savedScopeKey = 'chat_scope_v1';

Future<void> saveChatScope(String? path) async {
  try {
    final prefs = await SharedPreferences.getInstance();
    if (path == null) {
      await prefs.remove(_savedScopeKey);
    } else {
      await prefs.setString(_savedScopeKey, path);
    }
  } catch (_) {}
}

Future<String?> loadSavedChatScope() async {
  try {
    return (await SharedPreferences.getInstance()).getString(_savedScopeKey);
  } catch (_) {
    return null;
  }
}

/// Quanti compiti agente della chat sono in corso: di solito zero o uno.
/// Un contatore e non un sì/no perché il passo successivo del Piano parte
/// dal listener di fine del precedente, prima che questo chiuda il suo
/// `finally`: con un sì/no, quella chiusura abbassava la guardia mentre il
/// nuovo passo lavorava già.
final chatTasksInFlightProvider = StateProvider<int>((ref) => 0);

/// Un compito agente della chat sta lavorando: la chat resta dov'è.
final chatTaskRunningProvider = Provider<bool>(
  (ref) => ref.watch(chatTasksInFlightProvider) > 0,
);

/// Uno scope chiesto mentre un compito lavorava, applicato quando finisce.
/// Una classe e non il percorso nudo: «torna alla chat libera» (null) e
/// «nessuna richiesta» devono restare due cose diverse.
class PendingChatScope {
  final String? path;
  const PendingChatScope(this.path);
}

final pendingChatScopeProvider = StateProvider<PendingChatScope?>(
  (ref) => null,
);

/// Legge un provider: `ref.read` di un widget come di un provider.
typedef ChatScopeReader = T Function<T>(ProviderListenable<T> provider);

/// L'unica strada per cambiare lo scope della chat.
///
/// Prima ogni cambio — uscire dalla pagina del progetto, aprirne un altro,
/// una conversazione a voce — ricostruiva il controller della chat anche a
/// metà di un compito: la run restava viva senza nessun «Ferma» a schermo,
/// scriveva file e alla fine sovrascriveva la chat con la sua lista
/// vecchia. Ora, finché un compito lavora, la richiesta aspetta e si
/// applica quando il compito finisce.
///
/// Tiene i controller e non un `ref`: chi la usa può sopravvivere al
/// provider che l'ha creata (la chat chiusa a metà compito, una pagina
/// che esce), e i controller restano validi finché vive il contenitore.
class ChatScopeGate {
  final StateController<String?> scope;
  final StateController<int> inFlight;
  final StateController<PendingChatScope?> pending;

  const ChatScopeGate({
    required this.scope,
    required this.inFlight,
    required this.pending,
  });

  factory ChatScopeGate.read(ChatScopeReader read) => ChatScopeGate(
    scope: read(activeProjectProvider.notifier),
    inFlight: read(chatTasksInFlightProvider.notifier),
    pending: read(pendingChatScopeProvider.notifier),
  );

  bool get _alive => scope.mounted && inFlight.mounted && pending.mounted;

  bool get running => _alive && inFlight.state > 0;

  /// Dove la chat sarà quando il compito in corso avrà finito: la richiesta
  /// in attesa se c'è, altrimenti lo scope di adesso.
  String? get effective {
    final next = pending.state;
    return next != null ? next.path : scope.state;
  }

  /// Chiede lo scope [path]: vero se applicato subito, falso se aspetta la
  /// fine del compito. L'ultima richiesta vince; chiedere lo scope in cui
  /// il compito già lavora ritira quella in attesa.
  bool request(String? path) {
    if (!_alive) return false;
    if (inFlight.state > 0) {
      pending.state = path == scope.state ? null : PendingChatScope(path);
      return false;
    }
    pending.state = null;
    scope.state = path;
    return true;
  }

  void taskStarted() {
    if (_alive) inFlight.state = inFlight.state + 1;
  }

  /// Il compito ha finito: se era l'ultimo, la richiesta in attesa si
  /// applica adesso.
  void taskEnded() {
    if (!_alive) return;
    inFlight.state = inFlight.state > 0 ? inFlight.state - 1 : 0;
    if (inFlight.state > 0) return;
    final next = pending.state;
    if (next == null) return;
    pending.state = null;
    scope.state = next.path;
  }
}

/// Chiede lo scope [path] attraverso [ChatScopeGate]: vero se applicato.
bool requestChatScope(ChatScopeReader read, String? path) =>
    ChatScopeGate.read(read).request(path);

/// A scope picked from the selector: applied (or, while a task runs, kept
/// for when it ends) and remembered across restarts.
void chooseChatScope(WidgetRef ref, String? path) {
  requestChatScope(ref.read, path);
  saveChatScope(path);
}

/// Restores the last scope chosen from the selector, once per app run.
/// A project folder that no longer exists is not restored.
///
/// It runs when the first unlocked chat panel appears, and that can be
/// after a task has started in the global chat: the dashboard's composer
/// sends, then opens the overlay. The restore wrote the scope directly,
/// past [ChatScopeGate], so the chat was rebuilt and the task stopped. A
/// task working in the chat now keeps it, and the restore is dropped, not
/// queued: when the task ends, its report stays on screen.
final savedChatScopeRestoredProvider = FutureProvider<void>((ref) async {
  final saved = await loadSavedChatScope();
  if (saved == null || !Directory(saved).existsSync()) return;
  final gate = ChatScopeGate.read(ref.read);
  if (gate.running || gate.effective != null) return;
  gate.request(saved);
});

/// A project page holding the chat's scope while it is open.
///
/// Entering sets the scope to the project and remembers the one before;
/// leaving puts that back — unless something else (the agent opening
/// another project, the user) changed the scope meanwhile. Before this the
/// scope stayed hanging on the last project visited, and the dashboard chat
/// kept working «in» it without anyone having chosen so.
///
/// Both moves go through [ChatScopeGate]: while an agent task works, the
/// page changes nothing under it, and the scope settles when it ends. The
/// scope remembered on entry is the one the chat is headed to, not the one
/// a task holds it in: leaving a task's page and opening another must not
/// unwind back into the first.
class ProjectScopeLease {
  final ChatScopeGate _gate;
  final String path;
  final String? _previous;

  ProjectScopeLease.enter(this._gate, this.path) : _previous = _gate.effective {
    _gate.request(path);
  }

  void leave() {
    // The app (or a test) may already have torn the providers down.
    if (!_gate.scope.mounted || !_gate.pending.mounted) return;
    if (_gate.effective == path) _gate.request(_previous);
  }
}
