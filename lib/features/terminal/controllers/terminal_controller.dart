import 'dart:async';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/platform/shell_service.dart';
import '../../activity/controllers/activity_log_controller.dart';
import '../../activity/models/activity_entry.dart';
import '../services/command_guard.dart';

class TerminalSession {
  final String id;
  final String name;
  final List<String> output;
  final bool isProcessRunning;

  /// Il codice di uscita dell'ultimo comando, come lo ha dato il sistema.
  /// Null se non è ancora stato eseguito niente, se è in corso, o se il
  /// processo non è mai partito.
  final int? lastExitCode;

  TerminalSession({
    required this.id,
    required this.name,
    this.output = const [],
    this.isProcessRunning = false,
    this.lastExitCode,
  });

  TerminalSession copyWith({
    String? id,
    String? name,
    List<String>? output,
    bool? isProcessRunning,
    int? lastExitCode,
    bool clearExitCode = false,
  }) {
    return TerminalSession(
      id: id ?? this.id,
      name: name ?? this.name,
      output: output ?? this.output,
      isProcessRunning: isProcessRunning ?? this.isProcessRunning,
      lastExitCode: clearExitCode ? null : (lastExitCode ?? this.lastExitCode),
    );
  }
}

class TerminalController extends StateNotifier<List<TerminalSession>> {
  final ShellService _shellService;
  final CommandGuard _guard = CommandGuard();

  /// Reports executed commands to the app-wide activity log.
  final void Function(ActivityEntry entry)? onActivity;

  int _sessionCounter = 0;
  StreamSubscription? _outputSubscription;

  /// Dangerous command awaiting confirm-by-repeat, if any.
  String? _pendingDangerousCommand;

  TerminalController({ShellService? shellService, this.onActivity})
    : _shellService = shellService ?? ShellService(),
      super([]) {
    _createNewSession();
    _listenToOutput();
  }

  void _listenToOutput() {
    _outputSubscription = _shellService.outputStream.listen((output) {
      if (state.isNotEmpty) {
        final currentSession = state.last;
        final newOutput = [...currentSession.output, output];
        final updatedSession = currentSession.copyWith(output: newOutput);
        final newState = [...state];
        newState[newState.length - 1] = updatedSession;
        state = newState;
      }
    });
  }

  void _createNewSession() {
    _sessionCounter++;
    final session = TerminalSession(
      id: 'session_$_sessionCounter',
      name: 'Terminal $_sessionCounter',
      output: [
        'Welcome to BrainiacPlus Terminal\n',
        'Type your commands below\n\n',
      ],
    );
    state = [...state, session];
  }

  Future<void> executeCommand(String command) async {
    if (state.isEmpty) return;

    // Destructive commands require confirm-by-repeat: the first attempt is
    // blocked with a warning, typing the exact same command again runs it.
    final check = _guard.assess(command);
    if (check.isDangerous && command != _pendingDangerousCommand) {
      _pendingDangerousCommand = command;
      _appendToCurrentSession(
        '\$ $command\n'
        '⚠️ Potentially destructive command blocked (${check.reason}).\n'
        'Repeat the exact same command to confirm execution.\n',
      );
      return;
    }
    _pendingDangerousCommand = null;

    final currentSession = state.last;
    final newOutput = [...currentSession.output, '\$ $command\n'];
    final updatedSession = currentSession.copyWith(
      output: newOutput,
      isProcessRunning: true,
      clearExitCode: true,
    );

    final newState = [...state];
    newState[newState.length - 1] = updatedSession;
    state = newState;

    final code = await _shellService.executeCommand(command);

    if (state.isNotEmpty) {
      final session = state.last.copyWith(
        isProcessRunning: false,
        lastExitCode: code,
        clearExitCode: code == null,
      );
      final updatedState = [...state];
      updatedState[updatedState.length - 1] = session;
      state = updatedState;
    }

    // Il registro attività si scrive DOPO, con l'esito. Prima diceva
    // «Command executed» nell'istante in cui il comando partiva: un comando
    // che falliva, o che non partiva affatto, risultava eseguito lo stesso.
    onActivity?.call(
      ActivityEntry(
        type: ActivityType.terminal,
        title: switch (code) {
          0 => 'Command executed',
          null => 'Command did not start',
          _ => 'Command failed',
        },
        description: switch (code) {
          0 || null => command,
          _ => '$command (exit $code)',
        },
        timestamp: DateTime.now(),
      ),
    );
  }

  void _appendToCurrentSession(String text) {
    if (state.isEmpty) return;
    final session = state.last;
    final newState = [...state];
    newState[newState.length - 1] = session.copyWith(
      output: [...session.output, text],
    );
    state = newState;
  }

  List<String> getHistory() => _shellService.history;

  void killProcess() {
    _shellService.killProcess();
    if (state.isNotEmpty) {
      final session = state.last.copyWith(isProcessRunning: false);
      final newState = [...state];
      newState[newState.length - 1] = session;
      state = newState;
    }
  }

  void clearOutput() {
    if (state.isEmpty) return;
    final session = state.last.copyWith(output: []);
    final newState = [...state];
    newState[newState.length - 1] = session;
    state = newState;
  }

  @override
  void dispose() {
    _outputSubscription?.cancel();
    _shellService.dispose();
    super.dispose();
  }
}

final terminalProvider =
    StateNotifierProvider<TerminalController, List<TerminalSession>>((ref) {
      return TerminalController(
        onActivity: (entry) =>
            ref.read(activityLogProvider.notifier).log(entry),
      );
    });
