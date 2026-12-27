import 'dart:async';

/// A command an agent has just run in a project, with what it answered.
class AgentCommand {
  /// The folder the agent works in.
  final String root;
  final String command;

  /// Already without secrets: it is the text the model was given.
  final String output;
  final bool ok;

  const AgentCommand({
    required this.root,
    required this.command,
    required this.output,
    required this.ok,
  });
}

/// Where the agents' commands are told, for the project console: the one
/// place that shows everything a project runs. Nobody listening = nothing
/// kept.
class AgentCommandFeed {
  AgentCommandFeed();

  static final AgentCommandFeed instance = AgentCommandFeed();

  final _controller = StreamController<AgentCommand>.broadcast();

  Stream<AgentCommand> get stream => _controller.stream;

  void tell(AgentCommand command) {
    if (_controller.hasListener) _controller.add(command);
  }
}
