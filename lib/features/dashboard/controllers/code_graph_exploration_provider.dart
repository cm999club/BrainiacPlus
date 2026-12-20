import 'package:flutter/painting.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/graph/code_graph_view.dart';

/// The root of a code graph's Vicinato (spec F3 §5): the key of the unit
/// it was asked on, the name the strip gives it, and the files (paths) and
/// libraries (names) it starts from — a folder starts from its files, a
/// symbol from its file.
class CodeLocalRoot {
  const CodeLocalRoot({
    required this.key,
    required this.label,
    this.files = const [],
    this.libraries = const [],
  });

  final String key;
  final String label;
  final List<String> files;
  final List<String> libraries;
}

/// Where the user was in a project's code graph (spec F3 §2.3, UX-09):
/// the level, the folders opened and the files showing their symbols, the
/// Vicinato and its depth, the node selected, the camera and where every
/// node was. ⤢ again, or «Apri nell'editor» and back, finds
/// the same view, laid out from the same places.
///
/// Per progetto e per la sessione dell'app: non si scrive su disco (le
/// impostazioni del grafo sì, in `.brainiac/graph.json`). La schermata lo
/// legge all'apertura e lo riscrive mentre l'utente esplora e quando se ne
/// va; è un contenitore, non uno stato che qualcuno osserva, così scriverlo
/// mentre la pagina si chiude non ricostruisce niente.
class CodeGraphExploration {
  /// The levels of detail; null = never opened in this session.
  CodeViewState? state;

  /// The level the project started at, for «Azzera».
  CodeLevel startLevel = CodeLevel.folders;

  /// The selected node's key, if any.
  String? selectedKey;

  /// The file (project-relative) of the selected node: a file's own, a
  /// symbol's; null for a folder, a library or no selection. ⤢ on this
  /// file (as after «Apri nell'editor» on it) finds the view as it was.
  String? selectedFile;

  /// The Vicinato the map showed; null = the levels.
  CodeLocalRoot? local;

  /// The Vicinato's depth as the map's «1|2» opened it, until the user
  /// picked one; null = the saved one.
  int? localDepth;

  /// The view transform when the user left; null = it followed the fit.
  ({double scale, Offset offset})? camera;

  /// Where every node was when the user left, by key.
  Map<String, Offset> positions = const {};

  bool get isEmpty => state == null;
}

/// One [CodeGraphExploration] per project path, for as long as the app
/// runs (not auto-disposed).
final codeGraphExplorationProvider =
    Provider.family<CodeGraphExploration, String>(
      (ref, projectPath) => CodeGraphExploration(),
    );
