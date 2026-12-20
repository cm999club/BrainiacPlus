import 'package:flutter/widgets.dart';

import 'chat_artifact.dart';

/// Cosa è aperto nel pannello della chat: un artefatto della risposta
/// oppure un file vero del disco (un allegato, un file scritto da una run,
/// un percorso citato). Uno solo alla volta.
///
/// Stato della vista e basta: gli artefatti vivono nel testo delle
/// risposte, i file sul disco. Le modifiche a un artefatto (le bozze)
/// restano qui finché la chat è aperta: si copiano o si salvano in un file,
/// non riscrivono la risposta del modello.
class ArtifactController extends ChangeNotifier {
  ChatArtifact? _open;
  ChatArtifact? get open => _open;

  String? _openFile;

  /// Il percorso assoluto del file aperto, se il pannello mostra un file.
  String? get openFile => _openFile;

  bool get hasPanel => _open != null || _openFile != null;

  /// Vero quando la finestra è larga abbastanza da tenere il pannello
  /// accanto alla chat; falso, la card apre l'artefatto a pagina intera.
  /// Lo scrive la chat a ogni disegno, senza avvisare nessuno.
  bool dockable = false;

  /// Dove galleggia il pannello, nelle coordinate della chat; null quando
  /// sta agganciato a destra (la chat gli fa posto). Si stacca trascinando
  /// la sua maniglia e si riaggancia col pulsante o con un doppio clic.
  Rect? _floating;
  Rect? get floating => _floating;

  final Map<String, String> _drafts = {};

  /// La chiave della bozza di un artefatto e quella di un file.
  static String artifactKey(ChatArtifact artifact) => 'artifact:${artifact.id}';
  static String fileKey(String path) => 'file:$path';

  /// Il testo modificato a mano (un artefatto o un file non ancora
  /// salvato), se c'è: chiudere il pannello o aprirne un altro non lo
  /// perde finché la chat è aperta.
  String? draft(String key) => _drafts[key];

  /// [text] null toglie la bozza (salvata, scartata, uguale all'originale).
  void setDraft(String key, String? text) {
    if (text == null) {
      if (_drafts.remove(key) != null) notifyListeners();
      return;
    }
    final had = _drafts.containsKey(key);
    _drafts[key] = text;
    // Solo la prima modifica cambia qualcosa per gli altri (la riga dice
    // «modificato»): non ridisegnare la chat a ogni tasto.
    if (!had) notifyListeners();
  }

  void show(ChatArtifact artifact) {
    _open = artifact;
    _openFile = null;
    notifyListeners();
  }

  void showFile(String path) {
    _openFile = path;
    _open = null;
    notifyListeners();
  }

  void close() {
    if (!hasPanel) return;
    _open = null;
    _openFile = null;
    notifyListeners();
  }

  /// Il pannello si stacca (o si sposta) in [rect].
  void moveTo(Rect rect) {
    if (_floating == rect) return;
    _floating = rect;
    notifyListeners();
  }

  /// Il pannello torna a destra, accanto alla chat.
  void dock() {
    if (_floating == null) return;
    _floating = null;
    notifyListeners();
  }

  /// Una card ridisegnata con una versione più nuova dell'artefatto aperto
  /// (la risposta sta ancora arrivando): il pannello la segue. Una card
  /// vecchia, finita, non riporta indietro un pannello già finito.
  void follow(ChatArtifact artifact) {
    final current = _open;
    if (current == null || current.id != artifact.id) return;
    if (current.complete && artifact.complete) return;
    if (current.content == artifact.content &&
        current.complete == artifact.complete) {
      return;
    }
    _open = artifact;
    notifyListeners();
  }
}

/// Mette il [ArtifactController] della chat a disposizione delle card.
class ArtifactScope extends InheritedNotifier<ArtifactController> {
  const ArtifactScope({
    super.key,
    required ArtifactController controller,
    required super.child,
  }) : super(notifier: controller);

  /// Null fuori dalla chat (un pannello dell'esperto della macchina): la
  /// card allora apre l'artefatto a pagina intera.
  static ArtifactController? maybeOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<ArtifactScope>()?.notifier;

  /// Come [maybeOf], ma ridisegna chi lo chiede quando cambia l'artefatto
  /// aperto (la card aperta si accende). Solo dentro un build.
  static ArtifactController? watch(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ArtifactScope>()?.notifier;
}
