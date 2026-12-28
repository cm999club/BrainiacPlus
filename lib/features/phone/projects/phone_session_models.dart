import 'dart:convert';
import 'dart:typed_data';

import 'package:brainiac_plus/core/l10n/l10n.dart';

import '../../../core/project_recipes/project_outcome.dart';
import '../../ai_assistant/models/interaction.dart';

/// Quello che il computer racconta al telefono, come lo mostra la UI.
/// Il JSON del protocollo si legge qui e da nessun'altra parte: un campo
/// che cambia cambia in un posto.
class PhoneProject {
  final String path;
  final String name;
  final String kind;

  /// Cosa si sta creando («reel»), se il computer lo dice e questo telefono
  /// lo conosce.
  final ProjectOutcome? outcome;
  final String? description;

  /// Il progetto ha un logo sul PC: la miniatura si chiede con project.logo.
  final bool hasLogo;

  const PhoneProject({
    required this.path,
    required this.name,
    required this.kind,
    this.outcome,
    this.description,
    this.hasLogo = false,
  });

  static PhoneProject? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final path = raw['path']?.toString() ?? '';
    if (path.isEmpty) return null;
    return PhoneProject(
      path: path,
      name: raw['name']?.toString() ?? path.split('/').last,
      kind: raw['kind']?.toString() ?? '',
      outcome: outcomeById(raw['outcome']?.toString()),
      description: raw['description']?.toString(),
      hasLogo: raw['logo'] == true,
    );
  }
}

class PhoneChat {
  final String id;
  final String title;
  final DateTime? updatedAt;

  /// La prima riga non vuota dell'ultimo messaggio (l'anteprima), o null se la
  /// chat è vuota.
  final String? preview;

  /// La chat sta rispondendo adesso sul PC (solo quella che il PC mostra).
  final bool running;

  const PhoneChat({
    required this.id,
    required this.title,
    this.updatedAt,
    this.preview,
    this.running = false,
  });

  static PhoneChat? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id']?.toString() ?? '';
    if (id.isEmpty) return null;
    final preview = raw['preview'];
    return PhoneChat(
      id: id,
      title: raw['title']?.toString() ?? 'Chat',
      updatedAt: DateTime.tryParse(raw['updatedAt']?.toString() ?? ''),
      preview: preview is String && preview.isNotEmpty ? preview : null,
      running: raw['running'] == true,
    );
  }

  /// Cerca nel titolo e nell'anteprima, senza distinguere maiuscole e accenti.
  bool matches(String query) {
    final q = foldSearch(query.trim());
    if (q.isEmpty) return true;
    return foldSearch(title).contains(q) ||
        (preview != null && foldSearch(preview!).contains(q));
  }
}

/// Testo pronto a confrontarsi in una ricerca: minuscole e lettere accentate
/// dell'italiano senza accento, così «citta» trova «città».
String foldSearch(String text) {
  const from = 'àáâäãèéêëìíîïòóôöõùúûüçñ';
  const to = 'aaaaaeeeeiiiiooooouuuucn';
  final buf = StringBuffer();
  for (final r in text.toLowerCase().runes) {
    final c = String.fromCharCode(r);
    final i = from.indexOf(c);
    buf.write(i < 0 ? c : to[i]);
  }
  return buf.toString();
}

/// Le chat per l'elenco: più recenti prima, senza data in fondo.
List<PhoneChat> sortedChats(List<PhoneChat> chats) => [...chats]
  ..sort((a, b) {
    final au = a.updatedAt, bu = b.updatedAt;
    if (au == null && bu == null) return 0;
    if (au == null) return 1;
    if (bu == null) return -1;
    return bu.compareTo(au);
  });

class PhoneMessage {
  final String id;
  final String role;
  final String content;
  final DateTime? at;
  final bool isError;

  /// Che parte ha in una run dell'agente (`messageRunPart` sul computer):
  /// `step`, `note`, `report`, `question`, `added`. Null per un messaggio
  /// normale e da un computer che non lo dice ancora.
  final String? run;

  /// Quanto ci ha messo la risposta, in millisecondi.
  final int? ms;

  /// Gli argomenti delle chiamate di un passo, uno per risultato: servono ai
  /// box (a chi va una mail, cosa cambia nel database).
  final List<Map<String, Object?>>? args;

  /// Una domanda con la risposta che ha avuto.
  final InteractionRecord? interaction;

  const PhoneMessage({
    required this.id,
    required this.role,
    required this.content,
    this.at,
    this.isError = false,
    this.run,
    this.ms,
    this.args,
    this.interaction,
  });

  bool get isUser => role == 'user';

  PhoneMessage withContent(String text) => PhoneMessage(
    id: id,
    role: role,
    content: text,
    at: at,
    isError: isError,
    run: run,
    ms: ms,
    args: args,
    interaction: interaction,
  );

  static PhoneMessage? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id']?.toString() ?? '';
    if (id.isEmpty) return null;
    return PhoneMessage(
      id: id,
      role: raw['role']?.toString() ?? 'assistant',
      content: raw['content']?.toString() ?? '',
      at: DateTime.tryParse(raw['at']?.toString() ?? ''),
      isError: raw['error'] == true,
      run: raw['run'] is String ? raw['run'] as String : null,
      ms: (raw['ms'] as num?)?.toInt(),
      args: switch (raw['args']) {
        final List list => [
          for (final a in list)
            a is Map ? {for (final e in a.entries) '${e.key}': e.value} : {},
        ],
        _ => null,
      },
      interaction: _record(id, raw['interaction']),
    );
  }

  /// La forma del protocollo è quella del computer senza ciò che resta suo:
  /// si rimettono le parti che qui non servono.
  static InteractionRecord? _record(String id, Object? raw) {
    if (raw is! Map) return null;
    return InteractionRecord.fromJson({
      'request': {
        'id': id,
        'kind': raw['kind'],
        'title': raw['title'],
        'questions': [
          if (raw['questions'] case final List questions)
            for (final q in questions)
              if (q is Map) {...q, 'options': const []},
        ],
      },
      'answer': raw['answer'],
    });
  }
}

/// Dove una chat sta: un progetto del computer, o `null` per le chat libere.
typedef PhoneScope = String?;

/// «5 min fa», detto come lo direbbe una persona.
String sinceLabel(DateTime at, DateTime now, [AppLocalizations? l10n]) {
  final t = l10n ?? italianL10n;
  final gap = now.difference(at);
  if (gap.inMinutes < 1) return t.pslNow;
  if (gap.inMinutes < 60) return t.pslMinutes(gap.inMinutes);
  if (gap.inHours < 24) return t.pslHours(gap.inHours);
  if (gap.inDays == 1) return t.pslYesterday;
  return t.pslDays(gap.inDays);
}

/// Una sezione della lettura della macchina: un titolo e le sue righe.
class PhoneMachineSection {
  final String title;
  final List<String> lines;

  const PhoneMachineSection({required this.title, required this.lines});

  static PhoneMachineSection? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final title = raw['title']?.toString() ?? '';
    final lines = raw['lines'];
    return PhoneMachineSection(
      title: title,
      lines: [
        if (lines is List)
          for (final l in lines) l.toString(),
      ],
    );
  }
}

/// Una parte della macchina del PC (`machine.get`), come la mostra il telefono.
class PhoneMachineReading {
  final String part;
  final String title;
  final DateTime? takenAt;
  final List<PhoneMachineSection> sections;

  /// Barre con un valore in percentuale (0–100) e il suo testo.
  final List<PhoneMachineGauge> gauges;

  /// Dati in riga: etichetta e valore già scritti.
  final List<PhoneMachineFact> facts;

  /// Serie per i grafici: un'etichetta, un'unità e le letture (vecchie → nuove).
  final List<PhoneMachineSeries> series;

  const PhoneMachineReading({
    required this.part,
    required this.title,
    required this.takenAt,
    required this.sections,
    this.gauges = const [],
    this.facts = const [],
    this.series = const [],
  });

  static PhoneMachineReading? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final part = raw['part']?.toString() ?? '';
    if (part.isEmpty) return null;
    final sections = raw['sections'];
    final figures = raw['figures'];
    final f = figures is Map ? figures : const <Object?, Object?>{};
    return PhoneMachineReading(
      part: part,
      title: raw['title']?.toString() ?? part,
      takenAt: DateTime.tryParse(raw['takenAt']?.toString() ?? ''),
      sections: [
        if (sections is List)
          for (final s in sections) ?PhoneMachineSection.fromJson(s),
      ],
      gauges: [
        if (f['gauges'] is List)
          for (final g in f['gauges'] as List) ?PhoneMachineGauge.fromJson(g),
      ],
      facts: [
        if (f['facts'] is List)
          for (final x in f['facts'] as List) ?PhoneMachineFact.fromJson(x),
      ],
      series: [
        if (f['series'] is List)
          for (final x in f['series'] as List) ?PhoneMachineSeries.fromJson(x),
      ],
    );
  }
}

/// Una barra: un valore 0–100 con il suo testo.
class PhoneMachineGauge {
  final String label;
  final double percent;
  final String text;

  const PhoneMachineGauge({
    required this.label,
    required this.percent,
    required this.text,
  });

  static PhoneMachineGauge? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final p = raw['percent'];
    if (p is! num) return null;
    return PhoneMachineGauge(
      label: raw['label']?.toString() ?? '',
      percent: p.toDouble().clamp(0, 100).toDouble(),
      text: raw['text']?.toString() ?? '${p.round()} %',
    );
  }
}

class PhoneMachineFact {
  final String label;
  final String value;

  const PhoneMachineFact({required this.label, required this.value});

  static PhoneMachineFact? fromJson(Object? raw) {
    if (raw is! Map) return null;
    return PhoneMachineFact(
      label: raw['label']?.toString() ?? '',
      value: raw['value']?.toString() ?? '',
    );
  }
}

class PhoneMachineSeries {
  final String label;
  final String unit;
  final List<double> values;

  const PhoneMachineSeries({
    required this.label,
    required this.unit,
    required this.values,
  });

  static PhoneMachineSeries? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final v = raw['values'];
    return PhoneMachineSeries(
      label: raw['label']?.toString() ?? '',
      unit: raw['unit']?.toString() ?? '',
      values: [
        if (v is List)
          for (final x in v)
            if (x is num) x.toDouble(),
      ],
    );
  }
}

/// Un'attività pianificata del PC (`automations.list`), come la mostra il telefono.
class PhoneAutomation {
  final String id;
  final String name;
  final String description;
  final bool active;
  final String status;

  /// Il motivo per cui il PC non la fa partire, se ce n'è uno. `unconfirmed`:
  /// creata dal telefono, il computer non l'ha ancora confermata.
  final String? blocked;
  final String cron;
  final DateTime? nextRun;
  final DateTime? lastRun;
  final int successCount;
  final int failureCount;

  const PhoneAutomation({
    required this.id,
    required this.name,
    required this.description,
    required this.active,
    required this.status,
    required this.blocked,
    required this.cron,
    required this.nextRun,
    required this.lastRun,
    required this.successCount,
    required this.failureCount,
  });

  /// Creata dal telefono e non ancora confermata sul computer: non parte.
  bool get awaitsConfirmation => blocked == 'unconfirmed';

  /// Accesa, come la conta il PC in «Attive». Anche una accesa ma ferma per
  /// un blocco lo è; l'attesa di conferma no.
  bool get scheduled => active && !awaitsConfirmation;

  /// Spenta, come la conta il PC in «In pausa».
  bool get paused => !active;

  /// La parola di stato del PC (`stateWord`), dal motivo che il PC manda: una
  /// spenta o `status` 'paused' è In pausa; poi il blocco, se c'è.
  String get stateWord => switch (stateId) {
    'paused' => 'In pausa',
    'active' => 'Attiva',
    'confirm' => 'Da confermare',
    'manual' => 'Solo a mano',
    'fix' => 'Da sistemare',
    _ => 'Ferma',
  };

  /// Lo stato come id (`paused`, `active`, `confirm`, `manual`, `fix`,
  /// `stopped`): la parola nella lingua dell'app la sceglie chi la mostra.
  String get stateId {
    if (!active || status == 'paused') return 'paused';
    return switch (blocked) {
      null => 'active',
      'unconfirmed' => 'confirm',
      'manualOnly' => 'manual',
      'noInstruction' || 'invalidSchedule' => 'fix',
      // autonomy, switchedOff, featureOff, e un motivo nuovo che il telefono
      // non conosce: non parte, e si dice solo questo.
      _ => 'stopped',
    };
  }

  static PhoneAutomation? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id']?.toString() ?? '';
    if (id.isEmpty) return null;
    int count(Object? v) => v is num ? v.toInt() : 0;
    return PhoneAutomation(
      id: id,
      name: raw['name']?.toString() ?? 'Attività',
      description: raw['description']?.toString() ?? '',
      active: raw['active'] == true,
      status: raw['status']?.toString() ?? '',
      blocked: raw['blocked']?.toString(),
      cron: raw['cron']?.toString() ?? '',
      nextRun: DateTime.tryParse(raw['nextRun']?.toString() ?? ''),
      lastRun: DateTime.tryParse(raw['lastRun']?.toString() ?? ''),
      successCount: count(raw['successCount']),
      failureCount: count(raw['failureCount']),
    );
  }
}

/// Una skill del progetto come la mostra il telefono: nome e prima riga. Il
/// corpo non c'è: si legge solo quando la persona sceglie «Usa».
class PhoneSkill {
  final String name;
  final String description;

  const PhoneSkill({required this.name, required this.description});

  static PhoneSkill? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final name = raw['name']?.toString() ?? '';
    if (name.isEmpty) return null;
    return PhoneSkill(
      name: name,
      description: raw['description']?.toString() ?? '',
    );
  }
}

/// Il corpo di una skill per «Usa»: il telefono lo mette nel campo di scrittura,
/// non lo invia. [truncated]: il PC l'ha tagliato, e il telefono lo dice.
class PhoneSkillBody {
  final String name;
  final String content;
  final bool truncated;

  const PhoneSkillBody({
    required this.name,
    required this.content,
    required this.truncated,
  });

  static PhoneSkillBody? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final content = raw['content'];
    if (content is! String) return null;
    return PhoneSkillBody(
      name: raw['name']?.toString() ?? '',
      content: content,
      truncated: raw['truncated'] == true,
    );
  }
}

/// Una richiesta in attesa del computer. Una domanda ha [questions] e il
/// telefono risponde; un'approvazione ([isApproval]) no: si legge soltanto.
class PhoneInteraction {
  final String id;
  final bool isApproval;
  final String title;
  final PhoneScope project;
  final String? sessionId;

  /// Le stesse del computer, senza ciò che resta suo (l'immagine di un
  /// account).
  final List<InteractionQuestion> questions;

  /// An approval this phone may decide too: a WhatsApp send (F4).
  final bool phoneDecides;

  /// The message of a WhatsApp send, as the person will send it.
  final String? detail;

  /// L'agente passa il browser del computer alla persona; null per ogni
  /// altra richiesta.
  final PhoneHandoff? handoff;

  /// Il computer accetta anche «Salta: decidi tu».
  final bool canSkip;

  const PhoneInteraction({
    required this.id,
    required this.isApproval,
    required this.title,
    this.project,
    this.sessionId,
    this.questions = const [],
    this.phoneDecides = false,
    this.detail,
    this.handoff,
    this.canSkip = false,
  });

  /// La stessa domanda, come la disegna il modulo della chat.
  InteractionRequest get asRequest => InteractionRequest(
    id: id,
    kind: isApproval ? InteractionKind.approval : InteractionKind.question,
    title: title,
    questions: questions,
  );

  /// Il telefono può rispondere solo a una domanda con almeno una domanda
  /// dentro: il resto si legge.
  bool get answerable => !isApproval && questions.isNotEmpty;

  static PhoneInteraction? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id']?.toString() ?? '';
    if (id.isEmpty) return null;
    final questions = raw['questions'];
    return PhoneInteraction(
      id: id,
      isApproval: raw['kind'] != 'question',
      title: raw['title']?.toString() ?? '',
      project: raw['project'] as String?,
      sessionId: raw['sessionId'] as String?,
      questions: [
        if (questions is List)
          for (final q in questions) ?InteractionQuestion.fromJson(q),
      ],
      phoneDecides: raw['phoneDecides'] == true,
      detail: raw['detail'] is String ? raw['detail'] as String : null,
      handoff: PhoneHandoff.fromJson(raw['handoff']),
      canSkip: raw['canSkip'] == true,
    );
  }
}

/// Il passaggio di controllo del browser: il sito, e se la pagina si può
/// usare anche da qui.
class PhoneHandoff {
  final String site;
  final bool remote;

  const PhoneHandoff({required this.site, required this.remote});

  static PhoneHandoff? fromJson(Object? raw) => raw is! Map
      ? null
      : PhoneHandoff(
          site: raw['site']?.toString() ?? '',
          remote: raw['remote'] == true,
        );
}

/// Una foto della pagina del computer (`browser.view`): i tocchi si mandano
/// nelle misure [width] × [height].
class PhoneBrowserView {
  final Uint8List jpeg;
  final double width;
  final double height;
  final String site;
  final bool secure;

  /// Sotto il cursore: `password`, `text` o niente.
  final String? field;

  const PhoneBrowserView({
    required this.jpeg,
    required this.width,
    required this.height,
    required this.site,
    required this.secure,
    this.field,
  });

  static PhoneBrowserView? fromJson(Map<String, Object?> raw) {
    final (jpeg, w, h) = (raw['jpeg'], raw['width'], raw['height']);
    if (jpeg is! String || w is! num || h is! num || w <= 0 || h <= 0) {
      return null;
    }
    try {
      return PhoneBrowserView(
        jpeg: base64Decode(jpeg),
        width: w.toDouble(),
        height: h.toDouble(),
        site: raw['site']?.toString() ?? '',
        secure: raw['secure'] == true,
        field: raw['field'] as String?,
      );
    } on FormatException {
      return null;
    }
  }
}

/// Un colore dell'identità come il telefono lo mostra: il suo hex, `#RRGGBB`.
/// Un valore che non è un colore resta testo, e la UI lo mostra grigio.
class PhoneIdentityPair {
  final String light;
  final String dark;

  const PhoneIdentityPair({required this.light, required this.dark});

  static PhoneIdentityPair? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final light = raw['light']?.toString() ?? '';
    final dark = raw['dark']?.toString() ?? '';
    if (light.isEmpty || dark.isEmpty) return null;
    return PhoneIdentityPair(light: light, dark: dark);
  }
}

/// L'identità di un progetto in sola lettura: nome, tagline, colori, font, e se
/// ci sono i file del logo (i byte non arrivano al telefono).
class PhoneIdentity {
  final String name;
  final String tagline;
  final String primary;
  final String? secondary;
  final String? accent;
  final String schemes;
  final PhoneIdentityPair? background;
  final PhoneIdentityPair? surface;
  final PhoneIdentityPair? text;
  final String? fontDisplay;
  final String? fontBody;
  final String? fontMono;
  final bool hasPngLogo;
  final bool hasSvgLogo;

  const PhoneIdentity({
    required this.name,
    required this.tagline,
    required this.primary,
    this.secondary,
    this.accent,
    required this.schemes,
    this.background,
    this.surface,
    this.text,
    this.fontDisplay,
    this.fontBody,
    this.fontMono,
    this.hasPngLogo = false,
    this.hasSvgLogo = false,
  });

  bool get hasLogo => hasPngLogo || hasSvgLogo;

  static PhoneIdentity? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final name = raw['name']?.toString() ?? '';
    final primary = raw['primary']?.toString() ?? '';
    if (name.isEmpty || primary.isEmpty) return null;
    final colors = raw['colors'] is Map ? raw['colors'] as Map : const {};
    final fonts = raw['fonts'] is Map ? raw['fonts'] as Map : const {};
    final logo = raw['logo'] is Map ? raw['logo'] as Map : const {};
    String? str(Object? v) => v is String && v.isNotEmpty ? v : null;
    return PhoneIdentity(
      name: name,
      tagline: raw['tagline']?.toString() ?? '',
      primary: primary,
      secondary: str(raw['secondary']),
      accent: str(raw['accent']),
      schemes: raw['schemes']?.toString() ?? 'both',
      background: PhoneIdentityPair.fromJson(colors['background']),
      surface: PhoneIdentityPair.fromJson(colors['surface']),
      text: PhoneIdentityPair.fromJson(colors['text']),
      fontDisplay: str(fonts['display']),
      fontBody: str(fonts['body']),
      fontMono: str(fonts['mono']),
      hasPngLogo: logo['png'] == true,
      hasSvgLogo: logo['svg'] == true,
    );
  }
}

/// Cosa si è fermato con `chat.stop`: «task», «reply», o null se il computer
/// non stava rispondendo.
String? phoneStoppedWhat(Map<Object?, Object?> result) =>
    result['stopped']?.toString();

/// Il titolo che il computer salva per una chat dopo la rinomina.
String? phoneChatTitle(Map<Object?, Object?> result) =>
    result['title']?.toString();

/// Il logo di un progetto, decodificato. Null se manca o non è base64 valido.
Uint8List? phoneLogoBytes(Object? result) {
  if (result is! Map) return null;
  final logo = result['logo'];
  if (logo is! Map || logo['base64'] is! String) return null;
  try {
    return base64Decode(logo['base64'] as String);
  } on FormatException {
    return null;
  }
}

/// L'evento `busy`: il computer lavora sulla chat, o ha smesso.
bool phoneBusyEvent(Map<Object?, Object?> data) => data['running'] == true;
