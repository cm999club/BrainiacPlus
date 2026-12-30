import '../mcp/mcp_server_config.dart';
import 'agent_tool_call.dart';

/// Whether a server of a [WorkKit] acts by itself or asks the person.
enum KitServerMode {
  /// The person said yes once, choosing it: every call runs.
  auto,

  /// Only what a trusted server declares as reading runs by itself; any
  /// other call waits for a yes on the card.
  ask,
}

/// One MCP server a job may use, by the name it has in the settings.
class KitServer {
  const KitServer({
    required this.name,
    this.tools,
    this.mode = KitServerMode.ask,
  });

  final String name;

  /// The tools it may call, by the server's own names; null: all of them.
  final List<String>? tools;
  final KitServerMode mode;

  String get slug => McpServerConfig.slugOf(name);

  KitServer copyWith({
    List<String>? tools,
    bool allTools = false,
    KitServerMode? mode,
  }) => KitServer(
    name: name,
    tools: allTools ? null : (tools ?? this.tools),
    mode: mode ?? this.mode,
  );

  Map<String, Object?> toJson() => {
    'name': name,
    'tools': ?tools,
    'mode': mode.name,
  };
}

/// One WhatsApp chat a job may open. The id decides; the name is for people.
typedef KitChat = ({String id, String name});

/// The person's WhatsApp in a job: the chosen chats and nothing else.
class KitWhatsapp {
  const KitWhatsapp({this.chats = const [], this.write = false});

  final List<KitChat> chats;

  /// May propose messages: each one waits for a yes. Never on its own.
  final bool write;

  KitWhatsapp copyWith({List<KitChat>? chats, bool? write}) =>
      KitWhatsapp(chats: chats ?? this.chats, write: write ?? this.write);

  Map<String, Object?> toJson() => {
    'chats': [
      for (final c in chats) {'id': c.id, 'name': c.name},
    ],
    'write': write,
  };
}

/// A skill a job follows from its first step: a file of [projectPath], or a
/// prompt of the MCP server with the slug [server].
class KitSkill {
  const KitSkill.project(this.name, String this.projectPath) : server = null;
  const KitSkill.prompt(this.name, String this.server) : projectPath = null;

  final String name;
  final String? projectPath;
  final String? server;

  /// Tells two skills with the same name apart.
  String get key =>
      server == null ? 'file:$projectPath:$name' : 'mcp:$server:$name';

  Map<String, Object?> toJson() => {
    'name': name,
    'project': ?projectPath,
    'server': ?server,
  };
}

/// What the person lets one automation use (spec
/// 2026-12-30-automation-kit-design): the MCP servers and which of their
/// tools, the WhatsApp chats, the skills. Only the editor on the computer
/// writes one: a model, a phone or a template never grants itself anything.
///
/// Pure data. An automation without one (null) is as before: the trusted
/// servers, no WhatsApp, nobody asked.
class WorkKit {
  const WorkKit({
    this.servers = const [],
    this.whatsapp,
    this.skills = const [],
    this.owner = '',
    this.readable = true,
  });

  /// A saved kit this build cannot read: the job fails instead of running
  /// with more than what was chosen.
  static const unreadable = WorkKit(readable: false);

  final List<KitServer> servers;
  final KitWhatsapp? whatsapp;
  final List<KitSkill> skills;

  /// The automation's name, for the cards; set when a run starts.
  final String owner;
  final bool readable;

  bool get isEmpty =>
      readable && servers.isEmpty && whatsapp == null && skills.isEmpty;

  /// The servers are the chosen ones only. A kit of skills alone leaves
  /// them as they were.
  bool get limitsServers => !readable || servers.isNotEmpty || whatsapp != null;

  KitServer? serverBySlug(String slug) {
    for (final s in servers) {
      if (s.slug == slug) return s;
    }
    return null;
  }

  bool allowsServer(String slug) =>
      !limitsServers || serverBySlug(slug) != null;

  bool allowsTool(String slug, String tool) {
    if (!limitsServers) return true;
    final s = serverBySlug(slug);
    return s != null && (s.tools == null || s.tools!.contains(tool));
  }

  /// How the server's calls are judged; null: the usual trust rule.
  KitServerMode? modeOf(String slug) => serverBySlug(slug)?.mode;

  /// Tools a job loses once other people's messages reach its model: the
  /// ones that could carry them out of the computer, run what they ask, or
  /// keep it for later runs.
  static const besideMessages = {
    ToolType.run,
    ToolType.verify,
    ToolType.fetch,
    ToolType.search,
    ToolType.images,
    ToolType.github,
    ToolType.browser,
    ToolType.remember,
    ToolType.schedule,
  };

  /// The built-in tools the job keeps; null: all of them.
  Set<ToolType>? get builtInTools => whatsapp == null
      ? null
      : ToolType.values.toSet().difference(besideMessages);

  WorkKit copyWith({
    List<KitServer>? servers,
    KitWhatsapp? whatsapp,
    bool clearWhatsapp = false,
    List<KitSkill>? skills,
    String? owner,
  }) => WorkKit(
    servers: servers ?? this.servers,
    whatsapp: clearWhatsapp ? null : (whatsapp ?? this.whatsapp),
    skills: skills ?? this.skills,
    owner: owner ?? this.owner,
    readable: readable,
  );

  Map<String, Object?> toJson() => {
    'version': 1,
    if (!readable) 'unreadable': true,
    if (servers.isNotEmpty) 'servers': [for (final s in servers) s.toJson()],
    if (whatsapp != null) 'whatsapp': whatsapp!.toJson(),
    if (skills.isNotEmpty) 'skills': [for (final s in skills) s.toJson()],
    if (owner.isNotEmpty) 'owner': owner,
  };

  /// Null when there is none; [unreadable] when there is one that does not
  /// read, in any of its parts.
  static WorkKit? fromJson(Object? json) {
    if (json == null) return null;
    try {
      return _read(json as Map);
    } catch (_) {
      return unreadable;
    }
  }

  static WorkKit _read(Map<Object?, Object?> json) {
    if (json['version'] != 1 || json['unreadable'] == true) return unreadable;
    final wa = json['whatsapp'] as Map?;
    return WorkKit(
      servers: [
        for (final s in (json['servers'] as List? ?? const []).cast<Map>())
          KitServer(
            name: _text(s['name']),
            tools: (s['tools'] as List?)?.cast<String>().toList(),
            mode: KitServerMode.values.byName(s['mode'] as String),
          ),
      ],
      whatsapp: wa == null
          ? null
          : KitWhatsapp(
              chats: [
                for (final c in (wa['chats'] as List).cast<Map>())
                  (id: _text(c['id']), name: c['name'] as String? ?? ''),
              ],
              write: wa['write'] as bool,
            ),
      skills: [
        for (final s in (json['skills'] as List? ?? const []).cast<Map>())
          s['server'] == null
              ? KitSkill.project(_text(s['name']), _text(s['project']))
              : KitSkill.prompt(_text(s['name']), _text(s['server'])),
      ],
      owner: json['owner'] as String? ?? '',
    );
  }

  static String _text(Object? value) => switch (value) {
    final String s when s.trim().isNotEmpty => s,
    _ => throw const FormatException('empty name in a kit'),
  };
}
