/// I valori vivi della stanza: cosa leggono i mobili collegati
/// (`DataBinding`) e come si vedono
/// (docs/superpowers/specs/2026-11-12-workspace-office-design.md, tappa O6;
/// piano `2026-11-12-workspace-office-o4-o6-o7.md`, «Letture vive»).
///
/// Derivati e mai salvati: nessuna lettura entra nella scena, nel registro
/// o in `user.json`. Le letture si riducono a secchi (un livello 0..10 e
/// parole arrotondate), così chi disegna si ridisegna solo quando un
/// secchio cambia, non a ogni misura. Ogni aspetto ha le sue parole: uno
/// stato vivo non si dice mai solo col colore o con l'altezza.
///
/// Dart puro: niente Flutter, niente `dart:io`.
library;

import '../scene/components.dart';
import '../scene/entity.dart';

/// Quello che l'app misura adesso, per le sole sorgenti collegate.
///
/// Una percentuale null vuol dire «non si legge» (nessuna gpu, metriche
/// non ancora arrivate, o sorgente che nessun mobile mostra): mai 0.
class LiveReadings {
  final double? cpu;
  final double? memory;
  final double? disk;
  final double? gpu;

  /// Compiti in esecuzione nella coda (al massimo uno: la GPU è una).
  final int agentsRunning;

  /// Compiti in fila che aspettano il lavoratore.
  final int agentsQueued;

  /// Il compito al lavoro aspetta che la chat lasci il modello.
  final bool waitingForChat;

  /// Il modello ha una chiamata aperta, di chiunque (chat compresa).
  final bool generating;

  const LiveReadings({
    this.cpu,
    this.memory,
    this.disk,
    this.gpu,
    this.agentsRunning = 0,
    this.agentsQueued = 0,
    this.waitingForChat = false,
    this.generating = false,
  });

  @override
  bool operator ==(Object other) =>
      other is LiveReadings &&
      other.cpu == cpu &&
      other.memory == memory &&
      other.disk == disk &&
      other.gpu == gpu &&
      other.agentsRunning == agentsRunning &&
      other.agentsQueued == agentsQueued &&
      other.waitingForChat == waitingForChat &&
      other.generating == generating;

  @override
  int get hashCode => Object.hash(
    cpu,
    memory,
    disk,
    gpu,
    agentsRunning,
    agentsQueued,
    waitingForChat,
    generating,
  );

  @override
  String toString() =>
      'LiveReadings(cpu: $cpu, memory: $memory, disk: $disk, gpu: $gpu, '
      'running: $agentsRunning, queued: $agentsQueued, '
      'waitingForChat: $waitingForChat, generating: $generating)';
}

/// Gli estremi di partenza di ogni sorgente, quando si collega un mobile:
/// le percentuali su 0–100, un agente al lavoro su 0–1 (ce n'è al massimo
/// uno), la coda su 0–5, il modello che genera su 0–1.
const Map<BindingSource, ({double min, double max})> kBindingDefaults = {
  BindingSource.cpu: (min: 0, max: 100),
  BindingSource.memory: (min: 0, max: 100),
  BindingSource.disk: (min: 0, max: 100),
  BindingSource.gpu: (min: 0, max: 100),
  BindingSource.agentsRunning: (min: 0, max: 1),
  BindingSource.agentsQueued: (min: 0, max: 5),
  BindingSource.generating: (min: 0, max: 1),
};

/// Il collegamento di [e] che conta: nessuno su una postazione (lo stato
/// vivo di una postazione è quello del suo agente, e il validatore lo
/// rifiuta).
DataBinding? _bindingOf(SceneEntity e) =>
    e.get<Workstation>() != null ? null : e.get<DataBinding>();

/// Le sorgenti che almeno un mobile di [entities] mostra: un bit per
/// sorgente (`1 << BindingSource.index`). Chi legge le misure guarda solo
/// queste.
int boundSourcesMask(Iterable<SceneEntity> entities) {
  var mask = 0;
  for (final e in entities) {
    final b = _bindingOf(e);
    if (b != null) mask |= 1 << b.source.index;
  }
  return mask;
}

/// Come appare un mobile collegato adesso: su cosa agisce ([target]), il
/// livello 0..10 (null = la sorgente non si legge, e il mobile resta
/// com'è salvato) e le parole per Orca, l'Elenco e la scritta.
class BindingLook {
  final BindingTarget target;
  final int? level;
  final String words;

  const BindingLook({required this.target, this.level, required this.words});

  @override
  bool operator ==(Object other) =>
      other is BindingLook &&
      other.target == target &&
      other.level == level &&
      other.words == words;

  @override
  int get hashCode => Object.hash(target, level, words);

  @override
  String toString() => 'BindingLook($target, $level, «$words»)';
}

/// Il valore grezzo di [s] in [r]; null se non si legge.
double? _valueOf(BindingSource s, LiveReadings r) {
  final v = switch (s) {
    BindingSource.cpu => r.cpu,
    BindingSource.memory => r.memory,
    BindingSource.disk => r.disk,
    BindingSource.gpu => r.gpu,
    BindingSource.agentsRunning => r.agentsRunning.toDouble(),
    BindingSource.agentsQueued => r.agentsQueued.toDouble(),
    BindingSource.generating => r.generating ? 1.0 : 0.0,
  };
  return v != null && v.isFinite ? v : null;
}

/// L'aspetto di [b] con le letture [r]: il valore riportato fra `min` e
/// `max`, fermato a 0..1 e diviso in undici livelli. Un collegamento con
/// estremi rovinati (min ≥ max) non si legge, come una sorgente assente.
BindingLook bindingLook(DataBinding b, LiveReadings r) {
  final v = _valueOf(b.source, r);
  final span = b.max - b.min;
  int? level;
  if (v != null && b.min.isFinite && b.max.isFinite && span > 0) {
    level = (((v - b.min) / span).clamp(0.0, 1.0) * 10).round();
  }
  return BindingLook(
    target: b.target,
    level: level,
    words: bindingWords(b.source, r),
  );
}

/// Il nome di una sorgente, come lo dicono le sue parole vive: «CPU»,
/// «In coda»… Per scegliere cosa collegare e per dire cosa è collegato.
String bindingSourceName(BindingSource s) => switch (s) {
  BindingSource.cpu => 'CPU',
  BindingSource.memory => 'Memoria',
  BindingSource.disk => 'Disco',
  BindingSource.gpu => 'GPU',
  BindingSource.agentsRunning => 'Agenti al lavoro',
  BindingSource.agentsQueued => 'In coda',
  BindingSource.generating => 'Il modello genera',
};

/// Le sorgenti che si leggono in percentuale.
bool _isPercent(BindingSource s) => switch (s) {
  BindingSource.cpu ||
  BindingSource.memory ||
  BindingSource.disk ||
  BindingSource.gpu => true,
  _ => false,
};

/// Il nome di una sorgente in percentuale.
String? _percentName(BindingSource s) =>
    _isPercent(s) ? bindingSourceName(s) : null;

/// Cosa fa il valore al mobile: un verbo breve (piano dei dialoghi
/// 2026-11-13, task 3). «Si abbassa» dice che restringe soltanto: un mobile
/// collegato non cresce mai oltre la misura validata. Il valore scritto
/// sopra il mobile non si chiama «Scritta»: quella è la scritta della
/// persona («Altro → Scritta…»), un'altra cosa.
String bindingTargetName(BindingTarget t) => switch (t) {
  BindingTarget.scaleY => 'Si abbassa',
  BindingTarget.emissive => 'Si illumina',
  BindingTarget.visible => 'Appare e sparisce',
  BindingTarget.labelText => 'Mostra il valore',
};

/// Un numero come lo scrive la stanza: intero senza virgola, se no con la
/// virgola e al massimo due decimali.
String _number(double v) {
  if (v == v.roundToDouble()) return v.round().toString();
  var s = v.toStringAsFixed(2);
  while (s.endsWith('0')) {
    s = s.substring(0, s.length - 1);
  }
  return s.replaceAll('.', ',');
}

/// Gli estremi di [s] a parole: «da 0 a 100 %», «da 0 a 5».
String bindingRangeWords(BindingSource s, double min, double max) =>
    'da ${_number(min)} a ${_number(max)}${_isPercent(s) ? ' %' : ''}';

/// Una sorgente come soggetto di una frase, con l'articolo.
String _subject(BindingSource s) => switch (s) {
  BindingSource.cpu => 'la CPU',
  BindingSource.memory => 'la memoria in uso',
  BindingSource.disk => 'il disco occupato',
  BindingSource.gpu => 'la GPU',
  BindingSource.agentsRunning => 'gli agenti al lavoro',
  BindingSource.agentsQueued => 'i compiti in coda',
  BindingSource.generating => 'il lavoro del modello',
};

/// La soglia sotto cui «Appare e sparisce» nasconde il mobile: un
/// ventesimo dell'intervallo, il livello 0 di [bindingLook]. «il 5 %»,
/// «0,25».
String bindingThresholdWords(DataBinding b) => _thresholdWords(b);

String _thresholdWords(DataBinding b) {
  final v = b.min + (b.max - b.min) / 20;
  return _isPercent(b.source) ? 'il ${_number(v)} %' : _number(v);
}

/// Un collegamento in una frase, con gli estremi veri: «Si illumina quanto
/// la CPU, da 0 a 100 %.» Per il dialogo, gli esiti e Orca.
String bindingSentence(DataBinding b) {
  final who = _subject(b.source);
  final range = bindingRangeWords(b.source, b.min, b.max);
  return switch (b.target) {
    BindingTarget.scaleY => 'Si abbassa quando $who scende, $range.',
    BindingTarget.emissive => 'Si illumina quanto $who, $range.',
    BindingTarget.visible =>
      'Appare con $who e sparisce sotto ${_thresholdWords(b)} ($range).',
    BindingTarget.labelText =>
      'Mostra sopra il mobile «${bindingSourceName(b.source)}» col suo '
          'valore.',
  };
}

/// Un collegamento in breve, per la barra e i sottotitoli: «CPU · si
/// illumina».
String bindingShort(DataBinding b) {
  final effect = bindingTargetName(b.target);
  return '${bindingSourceName(b.source)} · '
      '${effect[0].toLowerCase()}${effect.substring(1)}';
}

/// Le parole di [s] in [r]: l'unica tabella, per la scritta, l'Elenco e
/// Orca. Le percentuali si arrotondano a 5, così le parole non cambiano a
/// ogni misura (sotto il 5 % lo dicono); ciò che non si legge lo dice,
/// mai «0 %».
String bindingWords(BindingSource s, LiveReadings r) {
  final percent = _percentName(s);
  if (percent != null) {
    final v = _valueOf(s, r);
    if (v == null) return '$percent: non si legge';
    // Sotto il 5 % non si arrotonda in su: lì «Si vede solo se c'è» su
    // 0–100 nasconde il mobile, e «5 %» accanto a «nascosto» si
    // contraddirebbe.
    if (v > 0 && v < 5) return '$percent sotto il 5 %';
    final rounded = ((v / 5).round() * 5).clamp(0, 100);
    return '$percent $rounded %';
  }
  return switch (s) {
    BindingSource.agentsRunning =>
      'Agenti al lavoro: ${r.agentsRunning}'
          '${r.waitingForChat && r.agentsRunning > 0 ? ' (aspetta la chat)' : ''}',
    BindingSource.agentsQueued => 'In coda: ${r.agentsQueued}',
    BindingSource.generating =>
      r.generating
          ? 'Il modello genera (anche per la chat)'
          : 'Il modello è fermo',
    _ => throw StateError('sorgente senza parole: $s'),
  };
}

/// Gli aspetti vivi della stanza, per id dell'oggetto. Uguali (`==`) se
/// tutti i secchi sono uguali: è questo che tiene ferma la stanza fra due
/// misure dello stesso secchio.
class BindingLooks {
  final Map<String, BindingLook> byEntity;

  const BindingLooks(this.byEntity);

  static const empty = BindingLooks({});

  /// What the room draws: the target and the level of every look, and the
  /// words only where they are drawn (the `labelText` over the object).
  /// The words are rounded to 5 % while the level moves at 10 %: a room
  /// that watched the words would rebuild at every word, with nothing new
  /// to paint. The Elenco and Orca read the whole look, words included.
  BindingLooks get drawn {
    if (byEntity.isEmpty) return empty;
    return BindingLooks(
      Map.unmodifiable({
        for (final MapEntry(:key, :value) in byEntity.entries)
          key: value.target == BindingTarget.labelText
              ? value
              : BindingLook(
                  target: value.target,
                  level: value.level,
                  words: '',
                ),
      }),
    );
  }

  @override
  bool operator ==(Object other) {
    if (other is! BindingLooks) return false;
    if (identical(other.byEntity, byEntity)) return true;
    if (other.byEntity.length != byEntity.length) return false;
    for (final MapEntry(:key, :value) in byEntity.entries) {
      if (other.byEntity[key] != value) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hashAllUnordered(
    byEntity.entries.map((e) => Object.hash(e.key, e.value)),
  );

  @override
  String toString() => 'BindingLooks($byEntity)';
}

/// Gli aspetti dei mobili collegati di [entities] con le letture [r]. Le
/// postazioni restano fuori: il loro stato è quello del loro agente.
BindingLooks bindingLooks(Iterable<SceneEntity> entities, LiveReadings r) {
  final looks = <String, BindingLook>{
    for (final e in entities)
      if (_bindingOf(e) case final b?) e.id: bindingLook(b, r),
  };
  return looks.isEmpty
      ? BindingLooks.empty
      : BindingLooks(Map.unmodifiable(looks));
}
