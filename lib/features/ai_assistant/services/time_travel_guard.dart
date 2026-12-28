/// While a project is trying an old version, nothing writes in it (spec
/// 2026-11-10 §6.3, §6.6): one check, in [AgentToolExecutor], that every
/// agent passes through — the chat on the desktop and from the phone, the
/// background queue, automations (they enqueue) and the MCP tools of the
/// ArtCraft apps linked to the project.
library;

import '../../../core/git_history/time_travel_state.dart';
import '../models/agent_tool_call.dart';
import '../models/execution_policy.dart';

/// Why [call] may not run in [workspaceRoot] now, or null.
///
/// [read] defaults to [readTimeTravelSync]: a file check, no process.
String? timeTravelRefusal(
  String workspaceRoot,
  AgentToolCall call, {
  TimeTravelState? Function(String root)? read,
}) {
  if (!_writes(call)) return null;
  final state = (read ?? readTimeTravelSync)(workspaceRoot);
  if (state == null) return null;
  return 'Il progetto è in prova della versione del ${shortMoment(state.at)}: '
      'torna al presente prima di scrivere.';
}

bool _writes(AgentToolCall call) {
  // The phone tool writes in the app's folder on the phone, not here.
  if (call.tool == ToolType.phone) return false;
  // The browser works on the web, never on the project's files.
  if (call.tool == ToolType.browser) return false;
  // A thread is app state; its own rounds pass this guard when they write.
  if (call.tool == ToolType.threads) return false;
  // The room lives in the person's home, never in the project.
  if (call.tool == ToolType.room) return false;
  // WhatsApp lives on the phone and in the person's home, never the project.
  if (call.tool == ToolType.whatsapp) return false;
  // Instagram takes a video from the disk and writes nothing there.
  if (call.tool == ToolType.instagram) return false;
  // The SEO tools read sites (or a folder) and write nothing in the project.
  if (call.tool == ToolType.seo) return false;
  // Guardare il desktop non scrive niente; le altre azioni del Core
  // possono toccare ogni file, il progetto compreso.
  if (call.tool == ToolType.computer &&
      call.action?.trim().toLowerCase() == 'look') {
    return false;
  }
  // Bookkeeping that writes into `.brainiac/` of the project on disk.
  if (call.tool == ToolType.remember || call.tool == ToolType.proposeUpdate) {
    return true;
  }
  if (call.tool == ToolType.run && isReadOnlyCommand(call.command ?? '')) {
    return false;
  }
  return switch (capabilityOfCall(call)) {
    CapabilityClass.fileMutation ||
    CapabilityClass.shellExecution ||
    CapabilityClass.externalTool ||
    CapabilityClass.publication ||
    CapabilityClass.privilegedAction => true,
    _ => false,
  };
}

/// Readers with no option that writes a file (`sort -o`, `tree -o`,
/// `uniq in out`, `rg --pre`, `less -o`, `file -C` are left out on purpose).
const Set<String> _readers = {
  'ls',
  'cat',
  'head',
  'tail',
  'grep',
  'wc',
  'pwd',
  'stat',
  'du',
  'df',
  'find',
  'cut',
  'which',
};

const Set<String> _gitReaders = {
  'status',
  'log',
  'diff',
  'show',
  'rev-parse',
  'ls-files',
  'blame',
  'describe',
  'shortlog',
};

/// A command that only reads: every piped stage is a known reader, no
/// redirection, no command chaining or substitution, `find` without its
/// writing actions, `git` only with reading subcommands.
bool isReadOnlyCommand(String command) {
  final c = command.trim();
  if (c.isEmpty) return false;
  for (final bad in const ['>', '<', '(', ';', '&', '`', r'$', '\n']) {
    if (c.contains(bad)) return false;
  }
  for (final stage in c.split('|')) {
    final words = stage.trim().split(RegExp(r'\s+'));
    if (words.isEmpty || words.first.isEmpty) return false;
    final head = words.first;
    if (head == 'git') {
      final sub = words
          .skip(1)
          .firstWhere((w) => !w.startsWith('-'), orElse: () => '');
      if (!_gitReaders.contains(sub)) return false;
      if (words.any((w) => w.startsWith('--output') || w == '-o')) {
        return false;
      }
      continue;
    }
    if (!_readers.contains(head)) return false;
    if (head == 'find' &&
        words.any(
          (w) => const {
            '-delete',
            '-exec',
            '-execdir',
            '-ok',
            '-okdir',
            '-fprint',
            '-fprint0',
            '-fprintf',
            '-fls',
          }.contains(w),
        )) {
      return false;
    }
  }
  return true;
}
