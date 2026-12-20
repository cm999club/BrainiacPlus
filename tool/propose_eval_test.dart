// Measures how often the local model's «Proponi un piano» lands on the
// right type of project, against a running OpenAI-compatible endpoint.
//
//   EVAL_URL=http://127.0.0.1:8081 EVAL_MODEL=qwen3.8-27b \
//     flutter test tool/propose_eval_test.dart
//
// (`flutter test`, not `dart run`: OllamaService needs Flutter's
// foundation library. It lives in tool/, so the normal gate never runs it.)
// A hit = the expected type, a recipe the model named itself (not the
// fallback), and at least one feature. One request at a time: the GPU
// serves one inference.
import 'dart:io';

import 'package:brainiac_plus/core/model_params/model_params_resolver.dart';
import 'package:brainiac_plus/core/model_params/model_profile.dart';
import 'package:brainiac_plus/core/project_recipes/app_type.dart';
import 'package:brainiac_plus/core/services/ollama_service.dart';
import 'package:brainiac_plus/features/dashboard/services/project_architect.dart';
import 'package:flutter_test/flutter_test.dart';

const _cases = <(String, AppType)>[
  ('un bot che mi ricorda le bollette ogni mese', AppType.api),
  (
    'un\'app per il telefono per segnare gli allenamenti in palestra',
    AppType.mobile,
  ),
  ('una dashboard nel browser che mostra le vendite del negozio', AppType.web),
  ('un servizio REST per gestire le prenotazioni del ristorante', AppType.api),
  (
    'un programma desktop per catalogare la mia collezione di vinili',
    AppType.desktop,
  ),
  ('un posto dove tenere le note sulle idee per il romanzo', AppType.other),
  (
    'una app android per la lista della spesa condivisa in famiglia',
    AppType.mobile,
  ),
  ('un backend che riceve i dati dei sensori di casa e li salva', AppType.api),
  ('un sito interattivo per pianificare i turni del team', AppType.web),
  ('un gestionale per linux per le fatture della mia ditta', AppType.desktop),
  ('un\'API che converte valute con i cambi del giorno', AppType.api),
  ('un\'interfaccia web per cercare tra le mie ricette', AppType.web),
  (
    'un\'app per smartphone che legge i codici a barre dei libri',
    AppType.mobile,
  ),
  ('un timer pomodoro con finestra sul desktop', AppType.desktop),
  ('una raccolta di appunti per il corso di chimica', AppType.other),
  ('un endpoint che genera PDF dalle fatture', AppType.api),
  ('una web app kanban per i miei progetti', AppType.web),
  ('un\'app mobile per il diario dell\'umore', AppType.mobile),
  ('un client desktop per monitorare i container docker', AppType.desktop),
  ('una cartella per organizzare i documenti del mutuo', AppType.other),
];

void main() {
  test('propose() hit rate', _eval, timeout: Timeout.none);
}

Future<void> _eval() async {
  final env = Platform.environment;
  final url = env['EVAL_URL'] ?? 'http://127.0.0.1:11434';
  final model = env['EVAL_MODEL'] ?? 'qwen3:32b';
  final architect = ProjectArchitect(
    ollama: OllamaService(baseUrl: url, model: model),
    // The profile's parameters, with the 3 minutes this measure has always
    // waited instead of the wizard's 90 s.
    params: () => resolveModelParams(
      ModelProfiles.defaults,
      ModelUse.architect,
    ).copyWith(timeLimit: const Duration(minutes: 3)),
  );
  var hits = 0;
  final watch = Stopwatch()..start();
  for (final (intent, want) in _cases) {
    final t = Stopwatch()..start();
    final out = await architect.propose(intent);
    final p = out.proposal;
    final hit =
        p != null &&
        p.type == want &&
        !p.recipeWasDefaulted &&
        p.features.isNotEmpty;
    if (hit) hits++;
    stdout.writeln(
      '${hit ? 'OK ' : 'NO '} ${t.elapsed.inSeconds.toString().padLeft(3)}s  '
      '${want.name.padRight(7)} -> '
      '${p == null ? out.failure!.name : '${p.recipe.id}${p.recipeWasDefaulted ? ' (default)' : ''} · ${p.features.length} funzioni'}'
      '  «$intent»',
    );
  }
  stdout.writeln(
    '\n$model @ $url: $hits/${_cases.length} '
    'in ${watch.elapsed.inSeconds}s',
  );
}
