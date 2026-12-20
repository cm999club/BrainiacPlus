import 'comfy_templates.dart' show NodeFacts;
import 'io/comfy_container.dart'
    show
        ComfyContainerControl,
        ComfyContainerInfo,
        ContainerLookup,
        ContainerVerdict;

/// What the app is doing to ComfyUI right now, if anything. The first three
/// replace the state; [freeing] and [repairing] run on a ComfyUI that
/// answers, so it stays «acceso».
enum ComfyActivity {
  starting('Avvio…'),
  stopping('Arresto…'),
  restarting('Riavvio…'),
  freeing('Libero la VRAM…'),
  repairing('Installo le dipendenze…');

  const ComfyActivity(this.label);
  final String label;
}

/// What ComfyUI is, as every card says it: one rule, so the pill, the
/// buttons and Orca never disagree.
enum ComfyState {
  checking,
  on,

  /// The container runs but ComfyUI does not answer yet.
  launching,

  /// ComfyUI exited and Docker restarts it by its policy (`restart:
  /// unless-stopped` on this machine): Docker says it runs meanwhile, so
  /// it read «Si avvia» for as long as it kept dying ([comfyRestartsLine]).
  dockerRestarts,
  off,
  notInstalled,
  dockerDown,
  starting,
  stopping,
  restarting,
}

/// The state of ComfyUI: the app's own [activity] first (starting, stopping,
/// restarting), then whether it [answers] (null: no answer yet), then what
/// the [container] lookup says about why it is silent. A container that
/// runs is one Docker restarts when Docker says so (`State.Restarting`) or
/// has restarted it since it was last started by hand (`RestartCount`,
/// which `docker start` sets back to 0): ComfyUI exited by itself, and the
/// port is silent.
ComfyState comfyStateOf({
  required bool? answers,
  ContainerLookup? container,
  ComfyActivity? activity,
}) {
  switch (activity) {
    case ComfyActivity.starting:
      return ComfyState.starting;
    case ComfyActivity.stopping:
      return ComfyState.stopping;
    case ComfyActivity.restarting:
      return ComfyState.restarting;
    case ComfyActivity.freeing:
    case ComfyActivity.repairing:
    case null:
      break;
  }
  if (answers == true) return ComfyState.on;
  if (answers == null || container == null) return ComfyState.checking;
  final info = container.info;
  return switch (container.verdict) {
    ContainerVerdict.dockerUnavailable => ComfyState.dockerDown,
    ContainerVerdict.missing ||
    ContainerVerdict.noDocker => ComfyState.notInstalled,
    ContainerVerdict.ours || ContainerVerdict.notOurs =>
      info == null || !info.running
          ? ComfyState.off
          : info.restarting || (info.restartCount ?? 0) > 0
          ? ComfyState.dockerRestarts
          : ComfyState.launching,
  };
}

/// What the card says of a container Docker restarts
/// ([ComfyState.dockerRestarts]): how ComfyUI exited — its code only while
/// Docker waits to start it again: once it runs again, Docker no longer
/// says it — and how many times Docker restarted it since it was last
/// started by hand. «ComfyUI si è fermato (codice 1) e Docker lo ha
/// riavviato 3 volte: guarda il log.» The pointer to the log only where the
/// card offers one ([pointsToLog]); otherwise the sentence just ends.
String comfyRestartsLine(ComfyContainerInfo info, {bool pointsToLog = true}) {
  final code = info.exitCode;
  final times = info.restartCount ?? 0;
  final stopped = code == null
      ? 'ComfyUI si è fermato'
      : 'ComfyUI si è fermato (codice $code)';
  final restarted = times <= 0
      ? 'Docker lo riavvia'
      : times == 1
      ? 'Docker lo ha riavviato una volta'
      : 'Docker lo ha riavviato $times volte';
  return '$stopped e $restarted${pointsToLog ? ': guarda il log.' : '.'}';
}

/// The state as the text of the pill.
String comfyStateLabel(ComfyState s) => switch (s) {
  ComfyState.checking => 'Controllo…',
  ComfyState.on => 'Acceso',
  ComfyState.launching => 'Si avvia',
  ComfyState.dockerRestarts => 'Si riavvia da solo',
  ComfyState.off => 'Spento',
  ComfyState.notInstalled => 'Non installato',
  ComfyState.dockerDown => 'Docker non risponde',
  ComfyState.starting => ComfyActivity.starting.label,
  ComfyState.stopping => ComfyActivity.stopping.label,
  ComfyState.restarting => ComfyActivity.restarting.label,
};

/// The state in a sentence, lowercase: what Orca reads.
String comfyStateWord(ComfyState s) => switch (s) {
  ComfyState.checking => 'controllo in corso',
  ComfyState.on => 'acceso',
  ComfyState.launching => 'si avvia',
  ComfyState.dockerRestarts => 'si riavvia da solo',
  ComfyState.off => 'spento',
  ComfyState.notInstalled => 'non installato',
  ComfyState.dockerDown => 'Docker non risponde',
  ComfyState.starting => 'in avvio',
  ComfyState.stopping => 'in arresto',
  ComfyState.restarting => 'in riavvio',
};

/// The folder of ComfyUI-GGUF in `custom_nodes`.
const ggufPack = 'ComfyUI-GGUF';

/// The node ComfyUI-GGUF brings: ComfyUI has it only when the pack loaded.
const ggufLoaderNode = 'UnetLoaderGGUF';

/// Whether ComfyUI-GGUF is on the disk but did not load (spec §8.5): its
/// folder is among [folders] (`custom_nodes`) and ComfyUI, whose nodes are
/// [facts], has no [ggufLoaderNode]. False while the nodes are not known:
/// a ComfyUI that does not answer says nothing of its packs.
bool ggufBroken({required List<String> folders, required NodeFacts? facts}) =>
    facts != null &&
    folders.contains(ggufPack) &&
    !facts.nodes.contains(ggufLoaderNode);

/// Why ComfyUI-GGUF does not load, as the container's [log] says it: the
/// package `gguf` is missing from the venv. Null when the log does not say
/// (empty, unread, or another reason).
String? ggufReason(String log) => log.contains("No module named 'gguf'")
    ? 'manca il pacchetto Python gguf'
    : null;

/// How many lines of our container's [log] (`docker logs --timestamps`,
/// in time order) are errors (`Traceback` or `[ERROR]`) since its last
/// start (spec §9): the lines Docker stamped at or after [startedAt], the
/// container's `State.StartedAt`; a line without a stamp goes with the one
/// before it. What it broke before the current run is history, not a
/// problem now. The whole log when the start is not known.
///
/// The start is the container's, not a line of the log (review ORD-4): at
/// each start the entrypoint updates ComfyUI (git, pip), then ComfyUI loads
/// its custom nodes — a pack that fails to import, as ComfyUI-GGUF without
/// its `gguf`, prints its traceback then — and only after them prints
/// «Starting server»; neither the entrypoint nor ComfyUI prints a line of
/// its own first at every start.
int comfyLogErrors(String log, {DateTime? startedAt}) {
  var counting = startedAt == null;
  var n = 0;
  for (final line in log.split('\n')) {
    final at = startedAt == null ? null : ComfyContainerControl.stampOf(line);
    if (at != null) counting = !at.isBefore(startedAt!);
    if (counting && (line.contains('Traceback') || line.contains('[ERROR]'))) {
      n++;
    }
  }
  return n;
}
