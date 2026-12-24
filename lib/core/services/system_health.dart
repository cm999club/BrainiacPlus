import 'macos_metrics.dart' show kMacDataVolume;

/// Quale risorsa della macchina sta chiedendo attenzione.
enum HealthResource { disk, memory, swap, cpu }

/// Un verdetto su una risorsa: la misura che l'ha causato, già scritta per
/// una persona.
///
/// La frase non è un aggettivo: contiene sempre il numero e l'unità, perché
/// «disco quasi pieno» non dice se hai un'ora o una settimana, e «/home al
/// 94%: 12 GB liberi su 200» sì.
class HealthVerdict {
  final HealthResource resource;

  /// Identifica la risorsa nel tempo: 'disk:/home', 'memory'. È la chiave
  /// con cui si ricorda che di questa cosa si è già parlato.
  final String key;

  final int percent;

  /// «Disco /home» — il nome della cosa, breve.
  final String subject;

  /// «94% — 12 GB liberi su 200» — la misura per esteso.
  final String measure;

  const HealthVerdict({
    required this.resource,
    required this.key,
    required this.percent,
    required this.subject,
    required this.measure,
  });

  /// Una riga sola, per il Core e per la notifica: stessa frase, due posti.
  String get line => '$subject $measure';
}

/// Cosa fare adesso, dopo un giro di misure.
class HealthStep {
  /// Tutte le risorse sopra soglia in questo momento, la peggiore per
  /// prima: è quello che il Core deve mostrare finché dura.
  final List<HealthVerdict> critical;

  /// Solo quelle che hanno ATTRAVERSATO la soglia adesso: è quello che
  /// merita una notifica. Le altre le stai già vedendo.
  final List<HealthVerdict> toAnnounce;

  /// Le risorse di cui si è già parlato, da riportare al giro dopo.
  final Set<String> armed;

  const HealthStep({
    required this.critical,
    required this.toAnnounce,
    required this.armed,
  });
}

/// La soglia oltre cui una risorsa chiede attenzione.
const healthAlarmAt = 85;

/// Sotto questa si torna tranquilli e si riarma l'avviso.
///
/// Il divario fra le due (l'isteresi) è ciò che impedisce a un disco che
/// oscilla fra 84,9 e 85,1 di notificare venti volte al minuto: entra in
/// allarme a 85, ne esce solo sotto 80.
const healthRearmBelow = 80;

/// Legge un giro di misure e decide cosa dire, ricordando cosa è già stato
/// detto.
///
/// Pura e senza orologio: [armed] entra ed esce, così l'isteresi si prova
/// con una sequenza di chiamate invece che con un'attesa.
HealthStep assessHealth({
  required int cpuPercent,
  required int memoryPercent,
  int? swapPercent,
  required int freeMemoryMB,
  required int totalMemoryMB,
  required List<({String mount, int percent, int freeGB, int totalGB})> disks,
  required Set<String> armed,
  int alarmAt = healthAlarmAt,
  int rearmBelow = healthRearmBelow,
}) {
  final verdicts = <HealthVerdict>[];

  for (final disk in disks) {
    verdicts.add(
      HealthVerdict(
        resource: HealthResource.disk,
        key: 'disk:${disk.mount}',
        percent: disk.percent,
        // Il volume dei dati di un Mac ha un percorso di sistema che non
        // dice niente a chi legge.
        subject: disk.mount == kMacDataVolume
            ? 'Disco del Mac'
            : 'Disco ${disk.mount}',
        measure:
            'al ${disk.percent}% — '
            '${disk.freeGB} GB liberi su ${disk.totalGB}',
      ),
    );
  }

  verdicts.add(
    HealthVerdict(
      resource: HealthResource.memory,
      key: 'memory',
      percent: memoryPercent,
      subject: 'Memoria',
      measure:
          'al $memoryPercent% — '
          '${(freeMemoryMB / 1024).toStringAsFixed(1)} GB liberi su '
          '${(totalMemoryMB / 1024).round()}',
    ),
  );

  if (swapPercent != null) {
    verdicts.add(
      HealthVerdict(
        resource: HealthResource.swap,
        key: 'swap',
        percent: swapPercent,
        subject: 'Swap',
        measure: 'al $swapPercent% — la macchina sta scambiando su disco',
      ),
    );
  }

  verdicts.add(
    HealthVerdict(
      resource: HealthResource.cpu,
      key: 'cpu',
      percent: cpuPercent,
      subject: 'CPU',
      measure: 'al $cpuPercent%',
    ),
  );

  final critical = [
    for (final verdict in verdicts)
      if (verdict.percent >= alarmAt) verdict,
  ]..sort((a, b) => b.percent.compareTo(a.percent));

  // Chi è sopra soglia adesso ma non lo era prima: quello si annuncia.
  final toAnnounce = [
    for (final verdict in critical)
      if (!armed.contains(verdict.key)) verdict,
  ];

  // Il nuovo stato: restano armate quelle sopra soglia, più quelle che non
  // sono ancora RIENTRATE davvero (sopra il livello di riarmo).
  final next = <String>{
    for (final verdict in verdicts)
      if (verdict.percent >= alarmAt ||
          (armed.contains(verdict.key) && verdict.percent >= rearmBelow))
        verdict.key,
  };

  return HealthStep(critical: critical, toAnnounce: toAnnounce, armed: next);
}
