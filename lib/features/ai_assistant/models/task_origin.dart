/// Who started a background task (spec 2026-11-20-cloud-engine-keys,
/// §6.5): the person, or a program. Work a program started — a scheduled
/// automation, an `enqueue_agent` from an external MCP client — stays on
/// the app's local engine even in a project that uses a cloud engine:
/// nobody in BrainiacPlus asked for it, and it must not spend credit.
enum TaskOrigin {
  /// The person, from the chat, a panel, the phone or the voice.
  person,

  /// A scheduled automation.
  automation,

  /// An external program, through the MCP spool.
  mcp,
}

/// The origin a stored task names. None (a task saved before origins
/// existed) is the person's; a name this version does not know (a damaged
/// file, a newer app) is a program's, so the task stays local.
TaskOrigin taskOriginOf(Object? stored) {
  if (stored == null) return TaskOrigin.person;
  for (final o in TaskOrigin.values) {
    if (o.name == stored) return o;
  }
  return TaskOrigin.automation;
}
