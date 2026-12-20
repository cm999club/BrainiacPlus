/// I modelli d'esempio dei progetti creativi che il telefono offre: per
/// ogni ricetta qualche punto di partenza (un reel, uno spot, un logo…),
/// che diventa il `brief.md` del progetto. Dart puro: li legge
/// `project.recipes` e li controlla `project.create`.
library;

/// Un punto di partenza: cosa si fa, in che formato, e il brief che scrive.
class PhoneProjectTemplate {
  final String id;
  final String label;
  final String blurb;

  /// Il formato in due parole, sull'anteprima («9:16», «A4»).
  final String format;

  /// Cosa deve venire fuori, una riga per punto del brief.
  final List<String> goals;

  /// Dove va il lavoro finito, in una riga.
  final String delivery;

  const PhoneProjectTemplate({
    required this.id,
    required this.label,
    required this.blurb,
    required this.format,
    required this.goals,
    required this.delivery,
  });

  /// Il `brief.md` del progetto creato da questo modello.
  String brief() {
    final out = StringBuffer()
      ..writeln('# Brief · $label')
      ..writeln()
      ..writeln('$blurb Formato: $format.')
      ..writeln()
      ..writeln('## Cosa deve venire fuori')
      ..writeln();
    for (final g in goals) {
      out.writeln('- $g');
    }
    out
      ..writeln()
      ..writeln('## Per chi')
      ..writeln()
      ..writeln('[Il pubblico, in una riga]')
      ..writeln()
      ..writeln('## Materiale')
      ..writeln()
      ..writeln('I file mandati dal telefono sono in `inbox/`.')
      ..writeln()
      ..writeln('## Consegna')
      ..writeln()
      ..writeln('In `exports/`: $delivery');
    return out.toString();
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'label': label,
    'blurb': blurb,
    'format': format,
  };
}

/// I modelli di ogni ricetta creativa, per id. Una ricetta senza voce
/// (`creative.custom`) parte dal brief vuoto.
const Map<String, List<PhoneProjectTemplate>> phoneProjectTemplates = {
  'creative.video': [
    PhoneProjectTemplate(
      id: 'reel',
      label: 'Reel social',
      blurb: 'Un video verticale per Instagram e TikTok.',
      format: '9:16, 15–60 s',
      goals: [
        'Un gancio nei primi 2 secondi',
        'Sottotitoli sempre leggibili',
        'Una chiamata all\'azione alla fine',
      ],
      delivery: 'MP4 verticale 1080×1920.',
    ),
    PhoneProjectTemplate(
      id: 'spot',
      label: 'Spot',
      blurb: 'Uno spot per le inserzioni.',
      format: '16:9, 30 s',
      goals: [
        'Il messaggio in una frase',
        'Il marchio negli ultimi 3 secondi',
        'Una versione da 15 secondi',
      ],
      delivery: 'MP4 1920×1080 da 30 s e da 15 s.',
    ),
    PhoneProjectTemplate(
      id: 'tutorial',
      label: 'Tutorial',
      blurb: 'Una spiegazione passo per passo, schermo e voce.',
      format: '16:9',
      goals: [
        'I passi in ordine, uno per scena',
        'Voce pulita, senza rumore di fondo',
        'Sottotitoli',
      ],
      delivery: 'MP4 1920×1080 con i sottotitoli a parte.',
    ),
    PhoneProjectTemplate(
      id: 'vlog',
      label: 'Vlog',
      blurb: 'Un racconto più lungo dal girato grezzo.',
      format: '16:9, 5–15 min',
      goals: [
        'Una scaletta dal girato',
        'Tagli dei tempi morti',
        'Musica di sottofondo e titoli',
      ],
      delivery: 'MP4 1920×1080.',
    ),
  ],
  'creative.brand': [
    PhoneProjectTemplate(
      id: 'logo',
      label: 'Logo e marchio',
      blurb: 'Il segno del marchio e le sue varianti.',
      format: 'SVG e PNG',
      goals: [
        'Tre proposte di logo',
        'Versione chiara, scura e solo simbolo',
        'Colori e caratteri del marchio',
      ],
      delivery: 'SVG, PNG trasparenti e una pagina di guida.',
    ),
    PhoneProjectTemplate(
      id: 'social-kit',
      label: 'Kit social',
      blurb: 'Copertine, post e storie con lo stesso stile.',
      format: '1:1 e 9:16',
      goals: [
        'Un modello di post e uno di storia',
        'Immagine del profilo e copertina',
        'Colori e caratteri del marchio',
      ],
      delivery: 'PNG pronti da pubblicare.',
    ),
    PhoneProjectTemplate(
      id: 'launch',
      label: 'Lancio prodotto',
      blurb: 'I materiali per far conoscere un prodotto nuovo.',
      format: 'Social e stampa',
      goals: [
        'Una frase che dice cosa fa il prodotto',
        'Immagini per i social',
        'Un volantino stampabile',
      ],
      delivery: 'PNG per i social e un PDF di stampa.',
    ),
  ],
  'creative.photo': [
    PhoneProjectTemplate(
      id: 'shoot',
      label: 'Servizio fotografico',
      blurb: 'Dalla scelta degli scatti alla consegna.',
      format: 'RAW → JPG',
      goals: [
        'Una selezione dei migliori scatti',
        'Uno sviluppo coerente su tutta la serie',
        'Ritocco leggero dei volti',
      ],
      delivery: 'JPG ad alta risoluzione e una versione per il web.',
    ),
    PhoneProjectTemplate(
      id: 'product',
      label: 'Foto prodotto',
      blurb: 'Prodotti puliti per un negozio online.',
      format: '1:1, fondo bianco',
      goals: [
        'Fondo bianco uniforme',
        'Colori fedeli al prodotto',
        'Stesso taglio per tutte le foto',
      ],
      delivery: 'JPG 2000×2000.',
    ),
  ],
  'creative.docs': [
    PhoneProjectTemplate(
      id: 'deck',
      label: 'Presentazione',
      blurb: 'Slide per raccontare un\'idea o un risultato.',
      format: '16:9',
      goals: [
        'Una slide per ogni idea',
        'Numeri in grafici, non in tabelle',
        'Una slide finale con la richiesta',
      ],
      delivery: 'PDF e il file delle slide.',
    ),
    PhoneProjectTemplate(
      id: 'report',
      label: 'Report',
      blurb: 'Un documento ordinato da dati e appunti.',
      format: 'A4, PDF',
      goals: [
        'Un riassunto in testa',
        'I dati in tabelle e grafici',
        'Le fonti in fondo',
      ],
      delivery: 'PDF A4.',
    ),
    PhoneProjectTemplate(
      id: 'quote',
      label: 'Preventivo',
      blurb: 'Un\'offerta chiara per un cliente.',
      format: 'A4, PDF',
      goals: ['Cosa si fa e cosa no', 'Tempi e prezzo', 'Condizioni'],
      delivery: 'PDF A4 da firmare.',
    ),
  ],
  'creative.cad': [
    PhoneProjectTemplate(
      id: 'floor-plan',
      label: 'Pianta',
      blurb: 'La pianta quotata di una stanza o di una casa.',
      format: 'Scala 1:50',
      goals: ['Misure prese dalle foto', 'Quote e superfici', 'Arredi'],
      delivery: 'PDF in scala e il file di disegno.',
    ),
    PhoneProjectTemplate(
      id: 'part',
      label: 'Pezzo',
      blurb: 'Un pezzo da stampare o da far produrre.',
      format: 'Quotato',
      goals: ['Le viste del pezzo', 'Quote e tolleranze', 'Materiale'],
      delivery: 'PDF quotato e il file di disegno.',
    ),
  ],
};
