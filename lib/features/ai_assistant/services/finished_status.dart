import '../models/agent_tool_call.dart';
import 'agentic_runner.dart';
import 'background_agent_queue.dart' show isChangingCall;
import 'instagram_tool.dart' show InstagramAsk;

/// Come finisce la riga «✅ Fatto» di una run che non ha scritto file.
const kNoFilesTail = ", nessun file scritto dall'agente.";

/// La riga «✅ Fatto» di una run finita senza file scritti dall'agente, o
/// null se non ha fatto niente che conti: allora il resoconto resta «ha
/// descritto invece di fare».
///
/// Conta i risultati riusciti degli strumenti che cambiano qualcosa senza
/// scrivere file: lo stesso [isChangingCall] del verdetto della run, così
/// resoconto e verdetto non danno due giudizi diversi. Prima contava solo
/// `run`, e una run di soli `package`, `schedule`, `mcp` o `apps` link
/// finiva in «ha descritto la modifica invece di farla».
///
/// Fuori dal conto:
/// - `write_file`/`edit_file`: i file hanno le loro righe nel resoconto;
/// - `verify`: per il verdetto è una traccia, ma non cambia niente; una run
///   che ha solo verificato non è «Fatto»;
/// - le simulazioni del piano (`PLAN:`) e, tranne che per i comandi, le
///   scritture che hanno trovato tutto già così ([ToolResult.unchanged]).
///   I comandi restano contati come prima, qualunque cosa stampino;
/// - `github status`: legge account, repo e commit da pushare, non cambia
///   niente;
/// - le azioni di sola lettura che in chat riescono con ok ma non cambiano
///   niente ([_readOnlyActions]): `projects list`, `apps list`/`tools`,
///   `phone info`/`list`/`read`. Per `apps` contano dunque `open` (apre
///   una finestra), `link`/`unlink` (scrivono `.brainiac/craft.json`).
///   Solo qui: [isChangingCall] e il verdetto non cambiano.
///
/// `mcp_script` resta contato qualunque cosa faccia; `mcp` anche, salvo gli
/// strumenti che [readOnlyMcp] riconosce di sola lettura (lo dichiara il
/// loro server fidato, `McpRegistry.isReadOnly`): una ricerca o un profilo
/// letti non sono «azioni completate».
///
/// Un `publish` o un `push` di `github` sono comandi anche loro
/// ([_isCommand]): con soli `run` e `github` la frase è quella di sempre
/// («eseguiti N comandi»).
String? finishedWithoutFilesStatus(
  Iterable<AgentStep> steps, {
  bool Function(AgentToolCall call)? readOnlyMcp,
}) {
  var count = 0;
  var onlyRun = true;
  final tools = <ToolType>{};
  for (final step in steps) {
    for (final r in step.results) {
      final tool = r.call.tool;
      if (!r.ok ||
          r.output.startsWith('PLAN:') ||
          !isChangingCall(r.call) ||
          tool == ToolType.writeFile ||
          tool == ToolType.editFile ||
          tool == ToolType.generate ||
          tool == ToolType.images ||
          tool == ToolType.verify ||
          _isReadOnlyAction(r.call) ||
          _isReadOnlyMcp(r.call, readOnlyMcp) ||
          (!_isCommand(tool) && r.unchanged)) {
        continue;
      }
      count++;
      if (!_isCommand(tool)) onlyRun = false;
      tools.add(tool);
    }
  }
  if (count == 0) return null;
  if (onlyRun) {
    return '✅ **Fatto:** '
        '${count == 1 ? 'eseguito 1 comando' : 'eseguiti $count comandi'}'
        '$kNoFilesTail';
  }
  final names = tools.map((t) => '`${AgentToolCall.nameOf(t)}`').join(', ');
  return '✅ **Fatto:** '
      '${count == 1 ? '1 azione completata' : '$count azioni completate'}'
      ' ($names)$kNoFilesTail';
}

/// Com'è finito il post per Instagram con cui si è chiusa una run fermata, o
/// null se non ne stava mandando uno. Dopo «Ferma compito» la prima cosa da
/// sapere è se qualcuno lo vede. Quando è uscito lo dice già il suo riquadro.
String? unsentPostStatus(List<AgentStep> steps) {
  for (final r in steps.lastOrNull?.results.reversed ?? <ToolResult>[]) {
    if (r.call.tool != ToolType.instagram) continue;
    final sending = InstagramAsk.parse(r.call).ask?.publishes ?? false;
    return sending && !r.ok ? r.output.split('\n').first : null;
  }
  return null;
}

/// Vero se la run ha usato strumenti di sola lettura (browser, read_file,
/// search…, cioè quelli che [isChangingCall] non conta come cambiamenti) e
/// nessuno che cambi qualcosa. Un compito così finito con `done` ha il suo
/// riassunto come risposta: dire «nessun file cambiato» sarebbe rumore.
///
/// Una run senza nessuno strumento (solo parole) resta fuori: lì la nota
/// «ha descritto invece di fare» serve davvero.
bool onlyReadTools(
  Iterable<AgentStep> steps, {
  bool Function(AgentToolCall call)? readOnlyMcp,
}) {
  var readOnly = false;
  for (final step in steps) {
    for (final r in step.results) {
      // `done` chiude il compito: non è una lettura né un cambiamento.
      if (!r.ok || r.call.tool == ToolType.done) continue;
      if (isChangingCall(r.call) && !_isReadOnlyMcp(r.call, readOnlyMcp)) {
        return false;
      }
      readOnly = true;
    }
  }
  return readOnly;
}

/// Le azioni di sola lettura di strumenti che [isChangingCall] conta come
/// cambiamenti, coi nomi di `AgentToolExecutor` (`_projects`, `_apps`,
/// `_phone`).
const _readOnlyActions = <ToolType, Set<String>>{
  ToolType.projects: {'list'},
  // `tools` carica nel catalogo gli strumenti di un'app: niente resta dopo.
  ToolType.apps: {'list', 'tools'},
  ToolType.phone: {'info', 'list', 'read'},
  ToolType.threads: {'list'},
  ToolType.room: {'describe'},
  ToolType.whatsapp: {'chats', 'unread', 'read'},
  ToolType.instagram: InstagramAsk.readActions,
  // `status` legge account, repo e commit; `publish` e `push` cambiano GitHub.
  ToolType.github: {'status'},
};

/// Gli strumenti la cui riuscita si racconta come «comando eseguito»: `run`
/// e, come prima del conto per strumento, `github` publish/push (lanciano
/// `gh repo create` o `git push`).
bool _isCommand(ToolType tool) =>
    tool == ToolType.run || tool == ToolType.github;

/// Una chiamata `mcp` a uno strumento che [readOnlyMcp] dice di sola lettura.
bool _isReadOnlyMcp(
  AgentToolCall call,
  bool Function(AgentToolCall call)? readOnlyMcp,
) => call.tool == ToolType.mcp && (readOnlyMcp?.call(call) ?? false);

/// L'azione normalizzata come la legge l'esecutore (trim + minuscole).
bool _isReadOnlyAction(AgentToolCall call) =>
    _readOnlyActions[call.tool]?.contains(
      call.action?.trim().toLowerCase() ?? '',
    ) ??
    false;
