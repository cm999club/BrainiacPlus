// Dati finti, ma verosimili, per le PNG di revisione delle schede del
// telefono.
import '../projects/phone_session_fakes.dart';

FakeSessionClient pngClient({bool hot = false, bool noAutomations = false}) {
  final c = FakeSessionClient();
  var reads = 0;
  // Ogni lettura un po' diversa: l'andamento degli anelli ha una forma.
  const wave = [0, 6, 3, 11, 8, 15, 9, 4, 12, 7];
  c.handlers['status.get'] = (_) async {
    final w = wave[reads++ % wave.length];
    return {
      'core': {'busy': true, 'project': '/work/rete7'},
      'agents': [],
      'services': [],
      'machine': hot
          ? {'cpu': 84 + w, 'memory': 86 + w ~/ 4, 'disk': 61}
          : {'cpu': 15 + w, 'memory': 55 + w ~/ 3, 'disk': 71},
      'engine': {'busy': false, 'model': 'qwen3.8-27b'},
      'errors': [],
    };
  };
  c.handlers['machine.get'] = (p) async => {
    'part': p['part'],
    'title': 'Processore',
    'takenAt': '2026-12-16T10:00:00.000Z',
    'figures': {
      'gauges': [
        {'label': 'Carico', 'percent': hot ? 96.0 : 34.0, 'text': '34 %'},
        {'label': 'Core più carico', 'percent': 71.0, 'text': '71 %'},
        {'label': 'Temperatura', 'percent': 58.0, 'text': '58 °C'},
      ],
      'facts': [
        {'label': 'Modello', 'value': 'AMD Ryzen 9 7950X'},
        {'label': 'Thread', 'value': '32'},
        {'label': 'Frequenza', 'value': '4,7 GHz'},
        {'label': 'Acceso da', 'value': '3 g 4 h'},
      ],
      'series': [
        {
          'label': 'Carico',
          'unit': '%',
          'values': [12.0, 18.0, 25.0, 40.0, 31.0, 28.0, 34.0, 52.0, 34.0],
        },
      ],
    },
    'sections': [
      {
        'title': 'Adesso',
        'lines': ['Carico 34 %', 'Temperatura 58 °C'],
      },
      {
        'title': 'Processi più pesanti',
        'lines': ['llama-server 18 %', 'brainiac_plus 6 %', 'firefox 4 %'],
      },
    ],
  };
  c.handlers['automations.list'] = (_) async => {
    'canCreate': true,
    'canPause': true,
    'automations': noAutomations
        ? <Object?>[]
        : [
            {
              'id': 'a1',
              'name': 'Riepilogo mattutino',
              'description':
                  'Ogni mattina leggo le notizie e ti scrivo tre righe.',
              'active': true,
              'status': 'scheduled',
              'cron': '0 8 * * *',
              'nextRun': '2026-12-17T08:00:00.000Z',
              'lastRun': '2026-12-16T08:00:00.000Z',
              'successCount': 12,
              'failureCount': 1,
            },
            {
              'id': 'a2',
              'name': 'Backup dei progetti',
              'description':
                  'Copia le cartelle dei progetti sul disco esterno.',
              'active': true,
              'status': 'failed',
              'cron': '30 22 * * 1-5',
              'nextRun': '2026-12-16T22:30:00.000Z',
              'lastRun': '2026-12-15T22:30:00.000Z',
              'successCount': 20,
              'failureCount': 3,
            },
            {
              'id': 'a3',
              'name': 'Post del venerdì',
              'description': 'Prepara la bozza del post per Instagram.',
              'active': false,
              'status': 'paused',
              'cron': '0 12 * * 5',
              'nextRun': null,
              'lastRun': null,
              'successCount': 0,
              'failureCount': 0,
            },
          ],
  };
  c.handlers['projects.list'] = (_) async => {
    'projects': [
      {
        'path': '/work/rete7',
        'name': 'rete7',
        'kind': 'flutter',
        'description': 'Il gioco di calcetto.',
      },
      {
        'path': '/work/sito',
        'name': 'sito',
        'kind': 'node',
        'outcome': 'site',
        'description': 'Il sito del club.',
      },
      {'path': '/work/manifesti', 'name': 'manifesti', 'kind': 'creative'},
    ],
  };
  c.handlers['chats.list'] = (_) async => {
    'activeId': 'a',
    'sessions': [
      {
        'id': 'b',
        'title': 'Correggi il livello 3',
        'createdAt': '2026-12-15T09:00:00.000Z',
        'updatedAt': '2026-12-16T09:30:00.000Z',
      },
      {
        'id': 'a',
        'title': 'Nuova schermata dei punteggi',
        'createdAt': '2026-12-10T09:00:00.000Z',
        'updatedAt': '2026-12-12T09:00:00.000Z',
      },
    ],
  };
  c.handlers['focus.get'] = (_) async => {
    'project': '/work/rete7',
    'sessionId': 'b',
    'busy': false,
  };
  c.handlers['interactions.list'] = (_) async => {'interactions': []};
  return c;
}
