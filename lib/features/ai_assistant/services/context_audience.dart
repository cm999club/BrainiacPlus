/// Who a project's context is composed for. The blocks are the same for
/// every reader; what differs is what the reader can do about them: the
/// app's own chat and agent change the identity with `propose_update`, an
/// assistant outside the app, reading it through the MCP server, has no such
/// tool and can only ask the user.
enum ContextAudience {
  /// The app's chat and agent runs, which have `propose_update`.
  app,

  /// An external assistant, through the MCP server's `project_context` tool
  /// and resource.
  mcpClient,
}
