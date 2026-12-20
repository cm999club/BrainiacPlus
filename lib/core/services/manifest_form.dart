import '../project_recipes/recipe.dart';

/// The pure rules behind the «Impostazioni» form of `.brainiac/project.json`:
/// how a stored command is shown and written back, what a port field may
/// say, and when a run command can never reach the end of its chain. No
/// widgets, no disk — the panel only asks.

/// Where the project's port stands in a command, as the form shows it.
const portPlaceholder = '{port}';

/// The label of how a project is seen running.
extension RunShapeLabel on RunShape {
  String get label => switch (this) {
    RunShape.server => 'Server su una porta',
    RunShape.window => 'Finestra',
    RunShape.device => 'Dispositivo o emulatore',
    RunShape.oneShot => 'Una volta, nella console',
    RunShape.none => 'Niente da avviare',
  };
}

/// [stored] as the form shows it: the manifest holds commands with the port
/// already in them (`go run . -addr 127.0.0.1:5123`), the form shows where
/// it stands (`…:{port}`), so changing «Porta» changes every place a
/// command used it. Only the whole number counts — not 51230, not a dotted
/// 10.5123 — and with no [port] nothing changes.
String? commandToTemplate(String? stored, int? port) {
  if (stored == null || port == null) return stored;
  return stored.replaceAll(RegExp('(?<![\\d.])$port(?!\\d)'), portPlaceholder);
}

/// The command the form's [text] stands for: trimmed, null when blank
/// («not available»), `{port}` filled. With no [port] the placeholder stays
/// (see [usesPortPlaceholder]: the form refuses to save it).
String? commandFromTemplate(String text, int? port) {
  final t = text.trim();
  if (t.isEmpty) return null;
  return port == null ? t : t.replaceAll(portPlaceholder, '$port');
}

/// Whether [text] has a `{port}` in it.
bool usesPortPlaceholder(String text) => text.contains(portPlaceholder);

/// What the «Porta» field says: [port] null with [error] null for an empty
/// field (a project may have none), [error] for anything that is not a port
/// an unprivileged server can take.
({int? port, String? error}) parsePortField(String text) {
  final t = text.trim();
  if (t.isEmpty) return (port: null, error: null);
  final n = int.tryParse(t);
  if (n == null || n < 1024 || n > 65535) {
    return (port: null, error: 'Un numero da 1024 a 65535');
  }
  return (port: n, error: null);
}

/// Commands that start a dev server whatever port they are given.
final _serverVerbs = RegExp(
  r'http\.server|uvicorn|gunicorn|fastapi\s+(?:dev|run)|runserver|flask\s+run|'
  r'(?:npm|pnpm|yarn|bun)\s+(?:run\s+)?(?:dev|start|serve)\b|'
  r'next\s+(?:dev|start)|vite\b|astro\s+dev|bootRun|spring-boot:run',
);

/// The warning for a run command of a server-shaped project whose server is
/// followed by `&&`: a server does not return, so what comes after it never
/// starts. Null when the chain is fine — the server last, or none in it.
///
/// A step is a server when it names the project's [port] (or `{port}`), or
/// one of the usual dev-server commands. Simple on purpose: it reads the
/// text, not the shell.
String? serverChainWarning(String? run, {required RunShape shape, int? port}) {
  if (shape != RunShape.server || run == null) return null;
  final steps = run.split('&&');
  if (steps.length < 2) return null;
  final names = RegExp(
    '${port == null ? '' : '(?<![\\d.])$port(?!\\d)|'}'
    '${RegExp.escape(portPlaceholder)}',
  );
  for (final step in steps.take(steps.length - 1)) {
    if (_serverVerbs.hasMatch(step) || names.hasMatch(step)) {
      return 'Un server in catena && non ritorna: ciò che segue non parte '
          'mai. Mettilo per ultimo.';
    }
  }
  return null;
}
