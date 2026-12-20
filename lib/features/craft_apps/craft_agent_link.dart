import 'craft_context_block.dart'
    show CraftContextSnapshot, craftRootsSee, kCraftUnseenWarning;
import 'craft_suite.dart';
import 'project_craft_link.dart' show kCraftLinkUnwritable;
import 'providers/project_craft_provider.dart';

/// `apps link|unlink` on [project] through the card's [notifier]. A file
/// that cannot be written is a refusal, never «Collegata»; a server that
/// does not start is still a link, said so.
Future<({bool ok, String message})> linkCraftAppInProject(
  ProjectCraftController notifier,
  String project,
  CraftApp app, {
  required bool link,
}) async {
  const unwritable = 'Refused: $kCraftLinkUnwritable';
  if (!link) {
    if (!await notifier.unlink(app.id)) return (ok: false, message: unwritable);
    return (ok: true, message: 'Tolta ${app.name} dal progetto.');
  }
  try {
    if (!await notifier.link(app.id)) return (ok: false, message: unwritable);
  } catch (e) {
    return (
      ok: true,
      message:
          'Collegata ${app.name} al progetto, ma il suo server per '
          'l\'agente non si è acceso: $e',
    );
  }
  final roots = CraftContextSnapshot.current.roots;
  final unseen = roots.isNotEmpty && !craftRootsSee(project, roots);
  return (
    ok: true,
    message:
        'Collegata ${app.name} al progetto. I suoi strumenti arrivano '
        'dalla prossima richiesta, se il server era spento.'
        '${unseen ? ' $kCraftUnseenWarning' : ''}',
  );
}
