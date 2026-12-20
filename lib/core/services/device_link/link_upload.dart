/// Dove finiscono i byte di un file mandato da un telefono collegato.
///
/// Il server del collegamento ([DeviceLinkServer]) parla col socket e
/// conta i byte; chi apre il [LinkUploadSink] decide dove vanno (il
/// progetto, il nome sicuro, il file parziale da cui riprendere). Così il
/// server resta senza percorsi e il posto dei file si prova da solo.
library;

/// Un file in arrivo. Le chiamate arrivano in fila: [write] non viene mai
/// chiamata prima che la precedente sia finita, [finish] e [abandon] una
/// volta sola, alla fine.
abstract class LinkUploadSink {
  /// I byte che il computer ha già di questo file (un invio interrotto):
  /// il telefono riprende da qui.
  int get offset;

  /// Aggiunge [bytes] in fondo.
  Future<void> write(List<int> bytes);

  /// Tutti i byte sono arrivati: il file va al suo posto. Torna il percorso
  /// relativo al progetto (`inbox/video.mp4`).
  Future<String> finish();

  /// L'invio si è fermato prima della fine (socket caduto, errore): il
  /// parziale resta, per riprendere.
  Future<void> abandon();
}

/// Apre il posto di un file che il telefono [deviceId] manda al progetto
/// [project] col nome [name] e [size] byte. Un rifiuto è una
/// `SessionRequestError` col suo codice e il motivo per la persona.
typedef LinkUploadOpener =
    Future<LinkUploadSink> Function(
      String deviceId,
      String project,
      String name,
      int size,
    );
