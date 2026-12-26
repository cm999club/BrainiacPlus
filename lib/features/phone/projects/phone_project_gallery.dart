import '../../../core/project_recipes/project_outcome.dart';
import '../phone_session_client.dart';
import 'phone_uploads.dart' show PhonePickedFile;

/// Una cosa che si può creare dal telefono.
class PhoneGalleryItem {
  final ProjectOutcome outcome;

  /// Per crearla il computer esegue dei comandi, e questo telefono non ha il
  /// permesso: si vede, e un tocco dice come averlo.
  final bool locked;

  /// Come la chiama un computer di prima: ricetta e modello.
  final Map<String, Object?>? legacy;

  const PhoneGalleryItem(this.outcome, {this.locked = false, this.legacy});
}

/// Cosa sa creare il computer per questo telefono (`project.recipes`). Le
/// parole e i disegni sono quelli del telefono, nella sua lingua; di una voce
/// che questa versione non conosce si fa a meno.
class PhoneGallery {
  final List<PhoneGalleryItem> items;

  /// Il computer capisce anche di cosa parla il progetto, il formato, il tono.
  /// Uno di prima crea solo progetti di file, dal nome e da un modello.
  final bool detailed;

  const PhoneGallery(this.items, {this.detailed = true});

  factory PhoneGallery.fromJson(Map<String, Object?> raw) {
    final outcomes = raw['outcomes'];
    if (outcomes is! List) return PhoneGallery._old(raw['recipes']);
    final canRun = raw['canRunAgent'] == true;
    return PhoneGallery([
      for (final o in outcomes)
        if (o is Map)
          if (outcomeById(_string(o['id'])) case final outcome?)
            PhoneGalleryItem(outcome, locked: o['runs'] == true && !canRun),
    ]);
  }

  factory PhoneGallery._old(Object? recipes) => PhoneGallery([
    if (recipes is List)
      for (final r in recipes)
        if (r is Map) ..._ofRecipe(r),
  ], detailed: false);

  /// Le voci di una ricetta: una per modello; senza modelli, quella che la
  /// rappresenta.
  static List<PhoneGalleryItem> _ofRecipe(Map<Object?, Object?> raw) {
    final id = _string(raw['id']);
    final templates = raw['templates'];
    final made = [
      for (final o in projectOutcomes)
        if (o.creative && o.recipeId == id) o,
    ];
    final known = [
      if (templates is List)
        for (final t in templates)
          if (t is Map)
            ?made.where((o) => o.id == _string(t['id'])).firstOrNull,
    ];
    if (known.isNotEmpty) {
      return [
        for (final o in known)
          PhoneGalleryItem(o, legacy: {'recipe': id, 'template': o.id}),
      ];
    }
    final one = made.where((o) => o.plain).firstOrNull ?? made.firstOrNull;
    return [
      if (one != null) PhoneGalleryItem(one, legacy: {'recipe': id}),
    ];
  }

  PhoneGalleryItem? of(ProjectOutcome outcome) =>
      items.where((i) => i.outcome == outcome).firstOrNull;
}

String? _string(Object? raw) => raw is String ? raw : null;

/// Quanto accetta il computer: un nome e una descrizione più lunghi li
/// rifiuta (`phone_project_create.dart`).
const phoneProjectNameLimit = 80;
const phoneProjectAboutLimit = 4000;

/// Cosa ha deciso la persona per il progetto, prima di «Crea».
class PhoneIdea {
  final String description;

  /// Il nome scritto dalla persona; null = quello che propone l'app.
  final String? name;

  /// Le scelte rapide toccate: scelta → opzione.
  final Map<String, String> choices;

  /// Il materiale: parte appena il progetto c'è.
  final List<PhonePickedFile> files;

  /// L'assistente comincia da solo appena il progetto c'è.
  final bool start;

  const PhoneIdea({
    this.description = '',
    this.name,
    this.choices = const {},
    this.files = const [],
    this.start = true,
  });

  PhoneIdea copyWith({
    String? description,
    String? Function()? name,
    Map<String, String>? choices,
    List<PhonePickedFile>? files,
    bool? start,
  }) => PhoneIdea(
    description: description ?? this.description,
    name: name == null ? this.name : name(),
    choices: choices ?? this.choices,
    files: files ?? this.files,
    start: start ?? this.start,
  );

  /// `project.create` per [item], col nome [proposed] se la persona non ne ha
  /// scritto uno.
  Map<String, Object?> request(
    PhoneGalleryItem item, {
    required String proposed,
  }) {
    final said = name?.trim() ?? '';
    final named = said.isEmpty ? proposed : said;
    if (item.legacy case final legacy?) return {'name': named, ...legacy};
    final o = item.outcome;
    return {
      'outcome': o.id,
      'name': named,
      'autoName': said.isEmpty,
      'description': description.trim(),
      'choices': {
        for (final c in o.choices)
          c.id: (c.option(choices[c.id]) ?? c.initial).id,
      },
      if (!o.creative) 'start': start && description.trim().isNotEmpty,
    };
  }
}

/// Il progetto appena creato sul computer; [chat] se la persona è già
/// entrata a chiedere qualcosa.
typedef PhoneCreatedProject = ({
  String path,
  String name,
  ({String id, String title})? chat,
});

/// Com'è messa una creazione sul computer.
sealed class PhoneCreation {
  const PhoneCreation();
}

class PhoneCreationRunning extends PhoneCreation {
  /// Da 0 a 1; null finché il computer non sa quanti passi sono.
  final double? progress;

  /// Il passo in corso, nelle parole del computer.
  final String? step;

  /// Il computer non risponde: si riprova da soli.
  final bool waiting;

  const PhoneCreationRunning({this.progress, this.step, this.waiting = false});
}

class PhoneCreationDone extends PhoneCreation {
  final String path;
  final String name;

  /// L'assistente ha già cominciato.
  final bool agent;

  const PhoneCreationDone(this.path, this.name, {this.agent = false});
}

class PhoneCreationFailed extends PhoneCreation {
  /// Il motivo del computer; null se non si sa com'è finita.
  final String? reason;

  const PhoneCreationFailed(this.reason);
}

/// Quanto può lavorare un computer di prima su `project.create`: cartella,
/// file, git e il primo controllo, tutto in una risposta.
const phoneProjectCreateTimeout = Duration(minutes: 2);

/// Ogni quanto si chiede a che punto è.
const phoneCreationPoll = Duration(seconds: 1);

/// Crea sul computer e racconta com'è messo, fino alla fine. Chi smette di
/// ascoltare non ferma il computer: il progetto si ritrova nell'elenco.
Stream<PhoneCreation> createOnComputer(
  PhoneSessionClient client,
  Map<String, Object?> request,
) async* {
  yield const PhoneCreationRunning();
  final Map<String, Object?> answer;
  try {
    answer = await client.call(
      'project.create',
      request,
      phoneProjectCreateTimeout,
    );
  } on PhoneApiException catch (e) {
    // Scaduta la risposta, il progetto può esserci o no.
    yield PhoneCreationFailed(e.code == 'timeout' ? null : e.reason);
    return;
  }
  final id = answer['creation'];
  if (id == null) {
    yield _done(answer);
    return;
  }
  while (true) {
    final Map<String, Object?> status;
    try {
      status = await client.call('project.creation', {'creation': id});
    } on PhoneApiException catch (e) {
      if (e.code != 'offline' && e.code != 'timeout') {
        yield PhoneCreationFailed(e.reason);
        return;
      }
      yield const PhoneCreationRunning(waiting: true);
      await Future<void>.delayed(phoneCreationPoll * 2);
      continue;
    }
    switch (status['phase']) {
      case 'done':
        yield _done(status);
        return;
      case 'failed':
        yield PhoneCreationFailed(_string(status['message']));
        return;
      case 'running':
        yield _running(status);
      default:
        yield const PhoneCreationFailed(null);
        return;
    }
    await Future<void>.delayed(phoneCreationPoll);
  }
}

PhoneCreationRunning _running(Map<String, Object?> status) {
  final done = status['done'], total = status['total'];
  return PhoneCreationRunning(
    progress: done is num && total is num && total > 0
        ? (done / total).clamp(0, 1).toDouble()
        : null,
    step: _string(status['step']),
  );
}

PhoneCreation _done(Map<String, Object?> answer) {
  final path = _string(answer['path']);
  if (path == null) return const PhoneCreationFailed(null);
  return PhoneCreationDone(
    path,
    _string(answer['name']) ?? path.split('/').last,
    agent: answer['agent'] == true,
  );
}
