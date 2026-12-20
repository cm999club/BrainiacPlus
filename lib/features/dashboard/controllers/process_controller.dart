import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/platform/shell_service.dart';

class ProcessInfo {
  final String pid;
  final String user;
  final String cpu;
  final String mem;
  final String command;

  /// Resident memory in kB (the RSS column of `ps aux`), 0 when unknown.
  final int rssKb;

  ProcessInfo({
    required this.pid,
    required this.user,
    required this.cpu,
    required this.mem,
    required this.command,
    this.rssKb = 0,
  });

  double get cpuPercent => double.tryParse(cpu) ?? 0.0;
  double get memPercent => double.tryParse(mem) ?? 0.0;

  /// The program's own name: the executable without its folder, so five
  /// rows of `/home/…/flutter/bin/cache/arti...` read as `flutter_tester`,
  /// `dart`, `gen_snapshot`. Kernel threads (`[kworker/0:1]`) stay as they
  /// are: the brackets say what they are.
  String get name => displayName(command);

  static String displayName(String command) {
    final trimmed = command.trim();
    if (trimmed.isEmpty) return 'Sconosciuto';
    if (trimmed.startsWith('[')) return trimmed;
    final executable = trimmed.split(RegExp(r'\s+')).first;
    final slash = executable.lastIndexOf('/');
    final base = slash >= 0 ? executable.substring(slash + 1) : executable;
    // «-bash» è una shell di login: il trattino è un dettaglio di ps.
    final clean = base.startsWith('-') ? base.substring(1) : base;
    return clean.isEmpty ? executable : clean;
  }

  factory ProcessInfo.fromPsLine(String line) {
    final parts = line.trim().split(RegExp(r'\s+'));
    if (parts.length < 11) {
      return ProcessInfo(
        pid: 'N/A',
        user: 'N/A',
        cpu: '0.0',
        mem: '0.0',
        command: 'Unknown',
      );
    }

    return ProcessInfo(
      pid: parts[1],
      user: parts[0],
      cpu: parts[2],
      mem: parts[3],
      command: parts.sublist(10).join(' '),
      rssKb: int.tryParse(parts[5]) ?? 0,
    );
  }
}

/// How a process list is ordered — and which list it is: each order has
/// its own provider, so the CPU page under the RAM page in the stack does
/// not reorder the one on top.
enum ProcessSort {
  cpu('%cpu', '-r'),
  memory('%mem', '-m');

  final String psKey;

  /// The BSD `ps` flag for the same order: macOS has no `--sort`.
  final String bsdFlag;
  const ProcessSort(this.psKey, this.bsdFlag);

  String get command => commandFor(isMac: Platform.isMacOS);

  /// The command on Linux (GNU `ps`) or on a Mac (BSD `ps`, whose `aux`
  /// prints the same eleven columns).
  String commandFor({required bool isMac}) =>
      isMac ? 'ps aux $bsdFlag | head -21' : 'ps aux --sort=-$psKey | head -21';
}

class DiskInfo {
  final String size;
  final String path;

  DiskInfo({required this.size, required this.path});

  factory DiskInfo.fromDuLine(String line) {
    final parts = line.trim().split(RegExp(r'\s+'));
    if (parts.length < 2) {
      return DiskInfo(size: '0', path: 'Unknown');
    }
    return DiskInfo(size: parts[0], path: parts.sublist(1).join(' '));
  }

  double get sizeInGB {
    if (size.isEmpty) return 0.0;
    final value =
        double.tryParse(size.replaceAll(RegExp(r'[^0-9.]'), '')) ?? 0.0;
    if (size.contains('G')) return value;
    if (size.contains('M')) return value / 1024;
    if (size.contains('K')) return value / (1024 * 1024);
    return value;
  }
}

class ProcessController extends StateNotifier<AsyncValue<List<ProcessInfo>>> {
  final ShellService _shellService;

  /// La shell è iniettabile perché l'esito di un `kill` va provato senza
  /// terminare processi veri: il difetto che questo controller aveva —
  /// dichiarare riuscito un kill negato — era invisibile proprio perché
  /// nessun test poteva arrivarci.
  ProcessController({ShellService? shell})
    : _shellService = shell ?? ShellService(),
      super(const AsyncValue.loading());

  /// Loads the top processes by [sort].
  ///
  /// A refresh keeps the rows on screen: the list reloads every few
  /// seconds, and going through «loading» each time made it blink to a
  /// spinner and back. Only the first load (nothing to show yet) waits
  /// visibly.
  Future<void> load(ProcessSort sort) async {
    if (!state.hasValue) state = const AsyncValue.loading();
    try {
      final output = await _shellService.readOutput(sort.command);
      if (!mounted) return;
      state = AsyncValue.data(parsePsOutput(output));
    } catch (e, stack) {
      if (!mounted) return;
      state = AsyncValue.error(e, stack);
    }
  }

  /// The rows of `ps aux`, header skipped — and without the `ps` that
  /// produced them: it was always in the list, at 100 %, because a process
  /// that just started has spent all its short life on the CPU.
  static List<ProcessInfo> parsePsOutput(String output) => output
      .split('\n')
      .skip(1)
      .where((line) => line.trim().isNotEmpty)
      .map(ProcessInfo.fromPsLine)
      .where(
        (p) =>
            !p.command.contains('ps aux --sort=') &&
            !p.command.startsWith('ps aux -r') &&
            !p.command.startsWith('ps aux -m') &&
            !p.command.startsWith('head -21'),
      )
      .toList();

  /// Perché l'ultimo tentativo di terminare un processo non è riuscito,
  /// nelle parole del sistema. Null quando è andata.
  String? lastKillFailure;

  /// Termina un processo e dice la verità sull'esito.
  ///
  /// Prima cercava la parola «error» nell'output: un kill negato dal kernel
  /// («kill: (1234) - Operation not permitted») quella parola non la
  /// contiene, e la schermata annunciava in verde un processo ancora vivo.
  /// L'unico giudice è il codice di uscita.
  ///
  /// Solo un PID vero arriva a `kill`: «0» colpisce l'intero gruppo
  /// dell'app e «-1» ogni processo dell'utente, e la stringa finisce in
  /// una shell.
  Future<bool> killProcess(String pid) async {
    lastKillFailure = null;
    if (!_validPid(pid)) {
      lastKillFailure = 'PID non valido: «$pid».';
      return false;
    }
    try {
      final result = await _shellService.executeSync('kill -- $pid');
      if (result.exitCode == 0) return true;
      // Il motivo arriva dal sistema così com'è: sa cosa non va meglio di
      // qualunque parafrasi.
      final reason = result.combined.trim();
      lastKillFailure = reason.isEmpty
          ? 'Il sistema ha rifiutato (codice ${result.exitCode}).'
          : reason;
      return false;
    } catch (e) {
      lastKillFailure = '$e';
      return false;
    }
  }

  /// Motivo dell'ultima priorità non cambiata, nelle parole del sistema.
  /// Null quando è andata.
  String? lastReniceFailure;

  /// Abbassa la priorità di un processo: `nice` sale di 10, il processo
  /// cede il tempo di CPU agli altri. Solo verso il basso: alzarla vuole
  /// root, e da qui non si chiede.
  ///
  /// Stessa regola di [killProcess]: solo un PID vero arriva alla shell, e
  /// l'esito lo dice il codice di uscita.
  Future<bool> reniceProcess(String pid) async {
    lastReniceFailure = null;
    if (!_validPid(pid)) {
      lastReniceFailure = 'PID non valido: «$pid».';
      return false;
    }
    try {
      final result = await _shellService.executeSync('renice -n 10 -p $pid');
      if (result.exitCode == 0) return true;
      final reason = result.combined.trim();
      lastReniceFailure = reason.isEmpty
          ? 'Il sistema ha rifiutato (codice ${result.exitCode}).'
          : reason;
      return false;
    } catch (e) {
      lastReniceFailure = '$e';
      return false;
    }
  }

  static bool _validPid(String pid) => RegExp(r'^[1-9][0-9]*$').hasMatch(pid);

  @override
  void dispose() {
    _shellService.dispose();
    super.dispose();
  }
}

class DiskController extends StateNotifier<AsyncValue<List<DiskInfo>>> {
  final ShellService _shellService = ShellService();

  DiskController() : super(const AsyncValue.loading());

  Future<void> loadTopDirectories() async {
    state = const AsyncValue.loading();
    try {
      final output = await _shellService.readOutput(
        'du -h --max-depth=1 /home 2>/dev/null | sort -hr | head -20',
      );
      final lines = output.split('\n');
      final directories = lines
          .where((line) => line.trim().isNotEmpty)
          .map((line) => DiskInfo.fromDuLine(line))
          .toList();
      state = AsyncValue.data(directories);
    } catch (e, stack) {
      state = AsyncValue.error(e, stack);
    }
  }

  @override
  void dispose() {
    _shellService.dispose();
    super.dispose();
  }
}

/// The top processes, one list per [ProcessSort]. Disposed with the page
/// that shows it.
final processListProvider = StateNotifierProvider.autoDispose
    .family<ProcessController, AsyncValue<List<ProcessInfo>>, ProcessSort>(
      (ref, sort) => ProcessController(),
    );

final diskControllerProvider =
    StateNotifierProvider<DiskController, AsyncValue<List<DiskInfo>>>((ref) {
      return DiskController();
    });
