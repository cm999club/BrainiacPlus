import 'dart:convert';

import 'package:brainiac_plus/core/network/internet_status.dart';
import 'package:brainiac_plus/features/ai_assistant/models/background_task.dart';
import 'package:brainiac_plus/features/devices/phone_api/phone_status.dart';
import 'package:flutter_test/flutter_test.dart';

BackgroundTask _task(
  String id, {
  required TaskStatus status,
  String prompt = 'Sistema il login',
  DateTime? created,
  String? error,
  DateTime? finished,
  List<TeamSubtaskState>? team,
}) => BackgroundTask(
  id: id,
  prompt: prompt,
  projectPath: '/work/rete7',
  planMode: false,
  status: status,
  createdAt: created ?? DateTime.utc(2026, 11, 16, 9),
  finishedAt: finished,
  error: error,
  teamSubtasks: team,
);

void main() {
  test(
    'stato del Core, agenti in esecuzione prima della coda, sottoagenti',
    () {
      final json = phoneStatusJson(
        PhoneStatusInput(
          coreBusy: true,
          coreProject: '/work/rete7',
          tasks: [
            _task(
              'coda',
              status: TaskStatus.queued,
              created: DateTime.utc(2026, 11, 16, 8),
            ),
            _task(
              'run',
              status: TaskStatus.running,
              team: const [
                TeamSubtaskState(
                  title: 'Analizza',
                  agentId: 'dev',
                  status: TeamSubtaskStatus.running,
                ),
                TeamSubtaskState(
                  title: 'Testa',
                  agentId: 'qa',
                  status: TeamSubtaskStatus.pending,
                ),
              ],
            ),
            _task('fine', status: TaskStatus.completed),
          ],
        ),
      );
      expect(json['core'], {'busy': true, 'project': '/work/rete7'});
      final agents = json['agents'] as List;
      expect([for (final a in agents) (a as Map)['id']], ['run', 'coda']);
      final subs = (agents.first as Map)['subagents'] as List;
      expect(subs, [
        {'title': 'Analizza', 'status': 'running'},
        {'title': 'Testa', 'status': 'pending'},
      ]);
      expect(json['errors'], isEmpty);
    },
  );

  test(
    'servizi: un motore non noto non compare; la riserva compare solo se nota',
    () {
      final json = phoneStatusJson(
        const PhoneStatusInput(coreBusy: false, enginePrimary: false),
      );
      expect(json['services'], [
        {'name': 'Motore principale', 'up': false},
      ]);
    },
  );

  test(
    'errori: compiti falliti e errori di chat, più recenti prima, tagliati',
    () {
      final json = phoneStatusJson(
        PhoneStatusInput(
          coreBusy: false,
          // Fissato: senza, la finestra di 24 ore parte da oggi e gli errori
          // del 16 novembre ne escono.
          now: DateTime.utc(2026, 11, 16, 13),
          tasks: [
            _task(
              'rotto',
              status: TaskStatus.failed,
              error: 'Il motore non risponde\nriprova più tardi',
              finished: DateTime.utc(2026, 11, 16, 11),
            ),
          ],
          chatErrors: [
            PhoneErrorRow(
              at: DateTime.utc(2026, 11, 16, 12),
              where: 'Chat',
              project: '/work/sito',
              sessionId: 's1',
              text: 'x' * 400,
            ),
          ],
        ),
      );
      final errors = [for (final e in json['errors'] as List) e as Map];
      expect(
        [for (final e in errors) e['where']],
        ['Chat', 'Compito dell\'agente'],
      );
      expect(errors.first['sessionId'], 's1');
      expect((errors.first['text'] as String).length, 161, reason: '160 più …');
      // Un compito fallito non porta il suo testo interno: solo che si è interrotto.
      expect(errors.last['text'], contains('sono sul computer'));
    },
  );

  test('internet del computer: null se non lo sa', () {
    Object? internet(InternetStatus s) => phoneStatusJson(
      PhoneStatusInput(coreBusy: false, internet: s),
    )['internet'];
    expect(internet(InternetStatus.unknown), isNull);
    expect(internet(InternetStatus.limited), 'limited');
  });

  test('machine: percentuali arrotondate, o null se non lette', () {
    final json = phoneStatusJson(
      const PhoneStatusInput(coreBusy: false, cpuPercent: 42.6),
    );
    expect(json['machine'], {'cpu': 43, 'memory': null, 'disk': null});
  });

  test('errori: un compito seguito da un successo sullo stesso progetto '
      'non compare; uno più vecchio di 24 ore nemmeno', () {
    final json = phoneStatusJson(
      PhoneStatusInput(
        coreBusy: false,
        now: DateTime.utc(2026, 11, 16, 13),
        tasks: [
          _task(
            'vecchio',
            status: TaskStatus.failed,
            finished: DateTime.utc(2026, 11, 14, 9),
          ),
          _task(
            'risolto',
            status: TaskStatus.failed,
            finished: DateTime.utc(2026, 11, 16, 9),
          ),
          _task(
            'ok',
            status: TaskStatus.completed,
            created: DateTime.utc(2026, 11, 16, 10),
            finished: DateTime.utc(2026, 11, 16, 10, 30),
          ),
        ],
      ),
    );
    expect(json['errors'], isEmpty);
  });

  test('errori di chat: percorsi e URL del computer non escono', () {
    final json = phoneStatusJson(
      PhoneStatusInput(
        coreBusy: false,
        now: DateTime.utc(2026, 11, 16, 13),
        chatErrors: [
          PhoneErrorRow(
            at: DateTime.utc(2026, 11, 16, 12),
            where: 'Chat',
            text:
                'Motore http://127.0.0.1:8000/v1 non risponde, vedi /home/u/ai/log.txt',
          ),
        ],
      ),
    );
    final text = ((json['errors'] as List).single as Map)['text'] as String;
    expect(text, isNot(contains('127.0.0.1')));
    expect(text, isNot(contains('/home/u')));
    expect(text, contains('non risponde'));
  });

  test('status.get: il prompt dei compiti esce solo con canRunAgent', () {
    final status = phoneStatusJson(
      PhoneStatusInput(
        coreBusy: true,
        tasks: [_task('run', status: TaskStatus.running)],
      ),
    );
    final withPerm = phoneStatusForDevice(status, canRunAgent: true);
    expect(((withPerm['agents'] as List).single as Map)['prompt'], isNotNull);
    final without = phoneStatusForDevice(status, canRunAgent: false);
    final agent = (without['agents'] as List).single as Map;
    expect(agent['prompt'], isNull);
    expect(agent['id'], 'run');
  });

  test('status.get: senza canRunAgent nemmeno i titoli dei sottoagenti '
      'escono, solo quanti sono e come stanno', () {
    final status = phoneStatusJson(
      PhoneStatusInput(
        coreBusy: true,
        tasks: [
          _task(
            'run',
            status: TaskStatus.running,
            prompt: 'Ruota le chiavi di produzione',
            team: const [
              TeamSubtaskState(
                title: 'Ruota la chiave AWS di prod',
                agentId: 'ops',
                status: TeamSubtaskStatus.running,
              ),
              TeamSubtaskState(
                title: 'Aggiorna il vault',
                agentId: 'ops',
                status: TeamSubtaskStatus.pending,
              ),
            ],
          ),
        ],
      ),
    );

    final without = phoneStatusForDevice(status, canRunAgent: false);
    final agent = (without['agents'] as List).single as Map;
    expect(agent['subagents'], [
      {'title': 'Sottoagente 1', 'status': 'running'},
      {'title': 'Sottoagente 2', 'status': 'pending'},
    ]);
    final sent = jsonEncode(without);
    for (final secret in ['chiavi', 'AWS', 'vault']) {
      expect(sent, isNot(contains(secret)), reason: secret);
    }

    final withPerm = phoneStatusForDevice(status, canRunAgent: true);
    final mine = (withPerm['agents'] as List).single as Map;
    expect((mine['subagents'] as List).first, {
      'title': 'Ruota la chiave AWS di prod',
      'status': 'running',
    });
  });

  test('engine: motore, modello e velocità, mai l\'indirizzo del server', () {
    final json = phoneStatusJson(
      const PhoneStatusInput(
        coreBusy: true,
        engine: PhoneEngineInput(
          busy: true,
          model: 'qwen3.8-27b',
          tokensPerSecond: 67.26,
        ),
      ),
    );
    final engine = json['engine'] as Map;
    expect(engine, {
      'busy': true,
      'model': 'qwen3.8-27b',
      'tokensPerSecond': 67.3,
    });
    expect(engine.keys, isNot(contains('url')));
    expect(engine.keys, isNot(contains('backendUrl')));
  });

  test('engine assente: la chiave c\'è e vale null', () {
    final json = phoneStatusJson(const PhoneStatusInput(coreBusy: false));
    expect(json['engine'], isNull);
  });

  test('engine: da fermo la velocità non esce; un modello con un percorso o un '
      'URL viene ripulito; un tasso non finito non fa fallire lo stato', () {
    final idle = phoneStatusJson(
      const PhoneStatusInput(
        coreBusy: false,
        engine: PhoneEngineInput(
          busy: false,
          model: 'qwen3.8-27b',
          tokensPerSecond: 67,
        ),
      ),
    );
    expect((idle['engine'] as Map)['tokensPerSecond'], isNull);

    final dirty = phoneStatusJson(
      const PhoneStatusInput(
        coreBusy: true,
        engine: PhoneEngineInput(
          busy: true,
          model: '/home/u/ai/modelli/segreto.gguf su http://127.0.0.1:8081',
          tokensPerSecond: 12,
        ),
      ),
    );
    final model = (dirty['engine'] as Map)['model'] as String;
    expect(model, isNot(contains('/home/u')));
    expect(model, isNot(contains('127.0.0.1')));

    // Non finito: lo stato intero deve restare leggibile.
    final inf = phoneStatusJson(
      const PhoneStatusInput(
        coreBusy: true,
        engine: PhoneEngineInput(
          busy: true,
          model: 'm',
          tokensPerSecond: double.infinity,
        ),
      ),
    );
    expect((inf['engine'] as Map)['tokensPerSecond'], isNull);
    expect(inf['core'], isNotNull);
  });

  test('status.get: con venti compiti che aspettano la persona, il compito in '
      'esecuzione c\'è ancora, e dopo di lui il più nuovo che aspetta', () {
    final json = phoneStatusJson(
      PhoneStatusInput(
        coreBusy: true,
        tasks: [
          for (var i = 0; i < maxStatusAgents; i++)
            _task(
              'attesa$i',
              status: TaskStatus.needsInput,
              created: DateTime.utc(2026, 11, 16, 8, i),
            ),
          _task(
            'run',
            status: TaskStatus.running,
            created: DateTime.utc(2026, 11, 16, 7),
          ),
        ],
      ),
    );
    final ids = [for (final a in json['agents'] as List) (a as Map)['id']];
    expect(ids, hasLength(maxStatusAgents));
    expect(ids.first, 'run');
    expect(ids[1], 'attesa${maxStatusAgents - 1}');
  });

  test('status.get: il prompt di un compito che aspetta esce solo con '
      'canRunAgent', () {
    final status = phoneStatusJson(
      PhoneStatusInput(
        coreBusy: false,
        tasks: [_task('attesa', status: TaskStatus.needsInput)],
      ),
    );
    final withPerm = phoneStatusForDevice(status, canRunAgent: true);
    expect(
      ((withPerm['agents'] as List).single as Map)['prompt'],
      'Sistema il login',
    );
    final without = phoneStatusForDevice(status, canRunAgent: false);
    final agent = (without['agents'] as List).single as Map;
    expect(agent['prompt'], isNull);
    expect(agent['status'], 'needsInput');
  });
}
