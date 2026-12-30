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
import 'document_marks.dart';
import 'operation_words.dart';
import 'tool_activity.dart';
import 'window_pointer.dart';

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
    final before = await _before();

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
      final inWindow = ok ? _findWindow() : Future.value(false);
      if (ok && !pictured) {
        unawaited(_picture(before, inWindow));
      } else {
        unawaited(_baselines.remove(_burst));
      }
    }
  }

  /// The page as it was before the first operation of a burst, by run and
  /// server: what differs at the end of the burst is what the agent touched.
  static final _baselines = <(int, String), Future<DocumentLayout?>>{};

  (int, String) get _burst => (_op.scope, _op.server);

  /// How long an operation may wait for the page to be described. A bigger
  /// document gets its picture without marks.
  static const _patience = Duration(milliseconds: 900);

  Future<DocumentLayout?> _before() async {
    final config = _config;
    if (config == null || !isCraftServer(config)) return null;
    if (_registry.saysReadOnly(_name)) return null;
    return _baselines.putIfAbsent(
      _burst,
      () => _layout().timeout(_patience, onTimeout: () => null),
    );
  }

  Future<DocumentLayout?> _layout() async {
    final seen = await _registry.look(_name, (tools) {
      final reading = [
        for (final t in tools)
          if (t.readOnly) t.name,
      ];
      final tool = inspectToolOf(reading);
      return tool == null ? null : (tool: tool, arguments: const {});
    });
    // A description this long is a document nobody can follow by eye.
    if (seen == null || seen.text.length > 2000000) return null;
    return documentLayoutOf(seen.text);
  }

  /// A Craft app does the work in its open window or out of sight, and only
  /// a real connection to that window tells which.
  Future<bool> _findWindow() async {
    final config = _config;
    if (config == null || !isCraftServer(config)) return false;
    if (!await craftWindowInUse(craftAppById(config.name)!)) return false;
    _op.place(WorkPlace.openWindow);
    return true;
  }

  bool get _isBlender =>
      _config != null &&
      !_config.isRemote &&
      _config.command.toLowerCase().contains('blender-mcp');

  /// How long the program must be left alone before it is asked for a
  /// picture: a burst of operations gets one, at the end.
  static const _quiet = Duration(milliseconds: 500);

  Future<void> _picture(DocumentLayout? before, Future<bool> inWindow) async {
    final config = _config;
    // Any other program too, once the person trusts its server: the picture
    // is one more call to it, that nobody is asked about.
    if (config == null ||
        !(_isBlender || isCraftServer(config) || _registry.isTrusted(_name))) {
      return;
    }
    if (_registry.saysReadOnly(_name)) return;
    await Future<void>.delayed(_quiet);
    if (!_op.isLast) return;
    // From here on another operation starts a burst of its own.
    unawaited(_baselines.remove(_burst));
    final after = before == null ? null : await _layout();
    final changed = before == null || after == null
        ? const <DocumentItem>[]
        : changedItems(before, after);
    if (changed.isNotEmpty && await inWindow) unawaited(_point(changed));
    final bytes = (await _registry.look(
      _name,
      (tools) => pictureCallOf(tools, known: isCraftServer(config)),
    ))?.image;
    if (bytes == null) return;
    _op.image(
      bytes,
      marks: before == null || after == null
          ? const []
          : samePage(before, after)
          ? null
          : marksOnPicture(changed, after, pngSize(bytes)),
    );
  }

  /// The pointer over the open window of the program, where it says it shows
  /// what has changed.
  Future<void> _point(List<DocumentItem> changed) async {
    final seen = await _registry.look(
      _name,
      (tools) => tools.any((t) => t.name == 'ui_inspect' && t.readOnly)
          ? (tool: 'ui_inspect', arguments: const {})
          : null,
    );
    final view = seen == null ? null : windowViewOf(seen.text);
    if (view == null) return;
    await WindowPointer.show(
      craftAppById(_config!.name)!,
      view,
      changed,
      label: 'BrainiacPlus · ${_words.line}',
    );
  }
}

/// How a program is asked for a picture of its document: a tool of its own
/// that changes nothing and needs no argument. Null when it has none.
///
/// The Craft apps are [known]: some of their tools say they may write, for
/// the file they are asked for and only then.
({String tool, Map<String, dynamic> arguments})? pictureCallOf(
  List<McpTool> tools, {
  bool known = false,
}) {
  const names = [
    'render_preview',
    'render_page',
    'render_slide',
    'render',
    'get_viewport_screenshot',
    'viewport_screenshot',
    'view_screenshot',
    'anicraft_render',
    'screenshot',
    'ui_screenshot',
    'take_screenshot',
    'get_screenshot',
    'get_screenshot_of_window_as_image',
  ];
  // Their servers do not say it, but these only take the picture.
  const silent = {
    'get_viewport_screenshot',
    'viewport_screenshot',
    'view_screenshot',
    'ui_screenshot',
    'get_screenshot_of_window_as_image',
  };
  for (final name in names) {
    for (final t in tools) {
      if (t.name != name) continue;
      if (!t.readOnly && !known && !silent.contains(name)) continue;
      if (t.inputSchema['required'] case final List needed
          when needed.isNotEmpty) {
        continue;
      }
      final takes = t.inputSchema['properties'];
      final size = takes is! Map
          ? null
          : [
              'max_side',
              'max_size',
              'maxSize',
            ].where(takes.containsKey).firstOrNull;
      return (tool: name, arguments: size == null ? {} : {size: 720});
    }
  }
  return null;
}
