import 'dart:async';

import '../../craft_apps/craft_mcp.dart' show isCraftServer;
import '../../craft_apps/craft_suite.dart' show craftAppById;
import '../../craft_apps/craft_window_link.dart';
import '../mcp/mcp_client.dart' show McpTool;
import '../mcp/mcp_registry.dart';
import '../mcp/mcp_server_config.dart';
import '../models/agent_tool_call.dart';
import '../services/outgoing_scrub.dart';
import 'blender_overlay.dart';
import 'operation_words.dart';
import 'tool_activity.dart';

/// Follows one call to an MCP server from the request to the answer, for the
/// card in the chat and for the signs inside the program itself. It only
/// looks: no call is made, refused or changed because of it, save for a
/// read-only picture of the document it has just changed.
class ToolWatch {
  ToolWatch._(this._registry, this._name, this._config, this._words, this._op);

  /// Null when nobody would see it (no run) or no server would get the call.
  static ToolWatch? open(
    McpRegistry registry,
    AgentToolCall call,
    String name, {
    required bool asks,
    ToolActivity? feed,
  }) {
    if (registry.refusalFor(name) != null) return null;
    final (server, tool) = McpRegistry.splitToolName(name)!;
    final args = McpRegistry.decodeArguments(call.mcpArguments ?? '').arguments;
    final words = describeOperation(tool, args ?? const {});
    final op = (feed ?? ToolActivity.instance).begin(
      call,
      server: server,
      words: words,
      waiting: asks,
    );
    if (op == null) return null;
    return ToolWatch._(registry, name, registry.configFor(name), words, op);
  }

  final McpRegistry _registry;
  final String _name;
  final McpServerConfig? _config;
  final OperationWords _words;
  final OperationHandle _op;

  void refused() => _op.refused();

  /// Makes the call, with the signs around it.
  Future<({String output, bool ok})> run(
    String rawArguments, {
    int? maxChars,
  }) async {
    _op.running();
    final overlay = _isBlender ? BlenderOverlay.of(_config!.env) : null;
    // The label leaves the app: like every text that does, no secret in it.
    final label = overlay == null ? '' : scrubSecretValues(_words.line);
    final shown = await overlay?.begin(label) ?? false;
    if (shown) _op.place(WorkPlace.openWindow);

    var pictured = false;
    ({String output, bool ok})? result;
    try {
      result = await _registry.call(
        _name,
        rawArguments,
        maxChars: maxChars,
        onProgress: _op.progress,
        onImage: (bytes) {
          pictured = true;
          _op.image(bytes);
        },
      );
      return result;
    } finally {
      final ok = result?.ok ?? false;
      _op.finished(ok: ok);
      if (shown) unawaited(overlay!.end(label, ok: ok));
      if (ok) unawaited(_findWindow());
      if (ok && !pictured) unawaited(_picture());
    }
  }

  /// A Craft app does the work in its open window or out of sight, and only
  /// a real connection to that window tells which.
  Future<void> _findWindow() async {
    final config = _config;
    if (config == null || !isCraftServer(config)) return;
    if (await craftWindowInUse(craftAppById(config.name)!)) {
      _op.place(WorkPlace.openWindow);
    }
  }

  bool get _isBlender =>
      _config != null &&
      !_config.isRemote &&
      _config.command.toLowerCase().contains('blender-mcp');

  /// How long the program must be left alone before it is asked for a
  /// picture: a burst of operations gets one, at the end.
  static const _quiet = Duration(milliseconds: 500);

  Future<void> _picture() async {
    final config = _config;
    if (config == null || !(_isBlender || isCraftServer(config))) return;
    if (_registry.saysReadOnly(_name)) return;
    await Future<void>.delayed(_quiet);
    if (!_op.isLast) return;
    final bytes = await _registry.picture(_name, pictureCallOf);
    if (bytes != null) _op.image(bytes);
  }
}

/// How a program is asked for a picture of its document: a tool of its own
/// that changes nothing and needs no argument. Null when it has none.
({String tool, Map<String, dynamic> arguments})? pictureCallOf(
  List<McpTool> tools,
) {
  const names = [
    'render_preview',
    'render_page',
    'render_slide',
    'get_viewport_screenshot',
    'screenshot',
  ];
  for (final name in names) {
    for (final t in tools) {
      if (t.name != name) continue;
      // BlenderMCP does not say it, but only takes the picture.
      if (!t.readOnly && name != 'get_viewport_screenshot') continue;
      if (t.inputSchema['required'] case final List needed
          when needed.isNotEmpty) {
        continue;
      }
      final takes = t.inputSchema['properties'];
      final size = takes is! Map
          ? null
          : ['max_side', 'max_size'].where(takes.containsKey).firstOrNull;
      return (tool: name, arguments: size == null ? {} : {size: 720});
    }
  }
  return null;
}
