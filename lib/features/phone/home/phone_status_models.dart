// Lo stato del PC come lo mostra la Home del telefono (`status.get`). Il JSON
// si legge qui e da nessun'altra parte; un campo che manca non rompe la Home.
import '../../../core/network/internet_status.dart';

class PhoneCore {
  final bool busy;
  final String? project;
  const PhoneCore({required this.busy, this.project});
}

class PhoneSubagent {
  final String title;
  final String status;
  const PhoneSubagent({required this.title, required this.status});
}

class PhoneAgent {
  final String id;
  final String status;
  final String prompt;
  final String? project;
  final int steps;
  final List<PhoneSubagent> subagents;
  const PhoneAgent({
    required this.id,
    required this.status,
    required this.prompt,
    this.project,
    required this.steps,
    this.subagents = const [],
  });

  bool get running => status == 'running';

  /// Un compito che aspetta la persona («Serve te»): non gira, e va detto.
  bool get needsYou => status == 'needsInput';
}

class PhoneService {
  final String name;
  final bool? up;
  const PhoneService({required this.name, this.up});
}

class PhoneError {
  final DateTime? at;
  final String where;
  final String? project;
  final String? sessionId;
  final String text;
  const PhoneError({
    this.at,
    required this.where,
    this.project,
    this.sessionId,
    required this.text,
  });
}

/// Il motore adesso: sta elaborando, quale modello, e la velocità.
class PhoneEngine {
  final bool busy;
  final String? model;
  final double? tokensPerSecond;
  const PhoneEngine({required this.busy, this.model, this.tokensPerSecond});
}

class PhoneStatus {
  final PhoneCore core;
  final PhoneEngine? engine;
  final List<PhoneAgent> agents;
  final List<PhoneService> services;
  final int? cpu;
  final int? memory;
  final int? disk;
  final List<PhoneError> errors;

  /// Internet del computer; sconosciuto da un computer di prima.
  final InternetStatus internet;

  const PhoneStatus({
    required this.core,
    this.engine,
    this.agents = const [],
    this.services = const [],
    this.cpu,
    this.memory,
    this.disk,
    this.errors = const [],
    this.internet = InternetStatus.unknown,
  });

  /// Senza la parte del Core non c'è stato: nil.
  static PhoneStatus? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final core = raw['core'];
    if (core is! Map) return null;
    String? str(Object? v) => v is String && v.isNotEmpty ? v : null;
    final machine = raw['machine'] is Map ? raw['machine'] as Map : const {};
    final engineRaw = raw['engine'];
    return PhoneStatus(
      internet: InternetStatus.parse(raw['internet']),
      // Stesso contratto di Swift: senza `busy` booleano il blocco non c'è, e
      // una velocità che non è un numero non si legge.
      engine: engineRaw is Map && engineRaw['busy'] is bool
          ? PhoneEngine(
              busy: engineRaw['busy'] as bool,
              model: str(engineRaw['model']),
              tokensPerSecond: engineRaw['tokensPerSecond'] is num
                  ? (engineRaw['tokensPerSecond'] as num).toDouble()
                  : null,
            )
          : null,
      core: PhoneCore(
        busy: core['busy'] == true,
        project: str(core['project']),
      ),
      agents: [
        if (raw['agents'] is List)
          for (final a in raw['agents'] as List)
            if (a is Map && a['id'] != null)
              PhoneAgent(
                id: a['id'].toString(),
                status: a['status']?.toString() ?? '',
                prompt: a['prompt']?.toString() ?? '',
                project: str(a['project']),
                steps: (a['steps'] as num?)?.toInt() ?? 0,
                subagents: [
                  if (a['subagents'] is List)
                    for (final s in a['subagents'] as List)
                      if (s is Map)
                        PhoneSubagent(
                          title: s['title']?.toString() ?? '',
                          status: s['status']?.toString() ?? '',
                        ),
                ],
              ),
      ],
      services: [
        if (raw['services'] is List)
          for (final s in raw['services'] as List)
            if (s is Map && s['name'] != null)
              PhoneService(
                name: s['name'].toString(),
                up: s['up'] is bool ? s['up'] as bool : null,
              ),
      ],
      cpu: (machine['cpu'] as num?)?.toInt(),
      memory: (machine['memory'] as num?)?.toInt(),
      disk: (machine['disk'] as num?)?.toInt(),
      errors: [
        if (raw['errors'] is List)
          for (final e in raw['errors'] as List)
            if (e is Map)
              PhoneError(
                at: DateTime.tryParse(e['at']?.toString() ?? ''),
                where: e['where']?.toString() ?? '',
                project: str(e['project']),
                sessionId: str(e['sessionId']),
                text: e['text']?.toString() ?? '',
              ),
      ],
    );
  }
}
