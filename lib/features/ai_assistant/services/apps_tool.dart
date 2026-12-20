import 'package:path/path.dart' as p;

import '../../craft_apps/craft_suite.dart';
import '../models/execution_policy.dart'
    show ExecutionPolicy, isInside, resolveWithin;

/// L'elenco delle app creative come lo legge il modello: una riga per app,
/// id · nome · a cosa serve · versione. Mai il catalogo intero (estensioni,
/// strumenti MCP): ogni carattere qui è prefill su ds4.
String formatCraftAppList(
  List<CraftApp> apps,
  Map<String, CraftInstall> installed, {
  Set<String> linked = const {},
}) {
  final count = apps.where((a) => installed.containsKey(a.id)).length;
  final buf = StringBuffer(
    'App creative ($count di ${apps.length} installate):\n',
  );
  for (final a in apps) {
    buf.writeln(
      '${a.id} · ${a.name} · ${a.labelIt} · '
      '${installed[a.id]?.version ?? 'non installata'}'
      '${linked.contains(a.id) ? ' · collegata' : ''}',
    );
  }
  return buf.toString().trimRight();
}

/// Il file da aprire, assoluto e normalizzato. Relativo = dalla cartella
/// di lavoro dell'agente, come per read_file; `~/` = la home, perché la
/// persona dice «~/Immagini/foto.png» e il modello lo ripete così com'è.
String resolveAppFilePath(
  String path, {
  required String workspaceRoot,
  String? home,
}) {
  final t = path.trim();
  if (home != null && t.startsWith('~/')) {
    return p.normalize(p.join(home, t.substring(2)));
  }
  return resolveWithin(workspaceRoot, t);
}

/// Perché [file] non va consegnato a un'app creativa; null quando può.
///
/// `--file-forwarding` dà all'app, un Flatpak di terzi, un permesso del
/// portale documenti su quel file, in lettura e scrittura, che resta dopo
/// la run. Un segreto non esce così (CLAUDE.md, «Sicurezza e file
/// locked»): `.env` e `.env.*`, chiavi `.key` e `.pem`, `key.properties`,
/// tutto sotto `~/.ssh` e `~/.gnupg`. Nemmeno quello che la run stessa non
/// può scrivere: i sottoalberi di [ExecutionPolicy.alwaysForbidden] dentro
/// [workspaceRoot] e i [lockedFiles], che l'app potrebbe riscrivere.
///
/// [file] è assoluto e normalizzato. Chi chiama lo controlla anche con i
/// link risolti: all'app arriva il bersaglio, non il nome del link.
String? appFileRefusal(
  String file, {
  required String workspaceRoot,
  String? home,
  Set<String> lockedFiles = const {},
}) {
  final name = p.basename(file).toLowerCase();
  if (name == '.env' || name.startsWith('.env.')) {
    return 'it is an environment file (.env), where secrets live';
  }
  final ext = p.extension(name);
  if (ext == '.key' || ext == '.pem') return 'it is a key file ($ext)';
  if (name == 'key.properties') {
    return 'it is a signing key file (key.properties)';
  }
  if (home != null) {
    for (final dir in const ['.ssh', '.gnupg']) {
      if (isInside(p.join(home, dir), file)) return 'it is inside ~/$dir';
    }
  }
  final root = p.normalize(p.absolute(workspaceRoot));
  for (final forbidden in ExecutionPolicy.alwaysForbidden) {
    if (isInside(p.join(root, forbidden), file)) {
      return 'it is under $forbidden in the workspace, which agent runs '
          'may not touch';
    }
  }
  if (isInside(root, file) &&
      lockedFiles.contains(p.relative(file, from: root))) {
    return 'it is a protected project file';
  }
  return null;
}
