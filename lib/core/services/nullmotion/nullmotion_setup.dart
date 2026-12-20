/// Lo strumento esterno NullMotion, lanciato dall'hub del brand per le bozze
/// di annunci video (piano 2026-11-15, uso «b»). Il repo sta fuori dal
/// progetto dell'utente, in `~/.brainiac/tools/NullMotion`; questo file
/// decide solo cosa manca e come avviarlo. Niente rete, niente installazioni:
/// quelle le fa l'utente, con il suo ok.
class NullMotionSetup {
  /// La versione minima di Node.js: il repo dichiara `engines.node >=22`.
  static const int minNodeMajor = 22;

  /// Porta di default: non la 8080 (container Docker llamacpp), né la 8081 (llama.cpp).
  static const int defaultPort = 4343;

  /// Scritta a chi esporta: l'export MP4 usa WebCodecs, che c'è solo in
  /// Chrome e in Edge.
  static const String browserNote =
      "L'export MP4 funziona solo in Chrome o in Edge (WebCodecs): "
      'negli altri browser si vede l\'anteprima, non si esporta.';

  final String repoPath;
  final int port;

  /// Il percorso di `node` da usare. Di default il nome nudo, cioè il PATH
  /// del processo; l'hub passa il percorso trovato (vedi [nodeCandidates]).
  final String node;

  const NullMotionSetup({
    required this.repoPath,
    this.port = defaultPort,
    this.node = 'node',
  });

  /// Il comando e la cartella del server: `node server.js` nel repo.
  List<String> get command => [node, 'server.js'];

  /// Le variabili del processo: sempre loopback, sulla porta scelta.
  Map<String, String> get environment => {'HOST': '127.0.0.1', 'PORT': '$port'};

  /// L'indirizzo dove si apre lo strumento.
  Uri get url => Uri.parse('http://127.0.0.1:$port/');

  /// Il numero maggiore di [nodeVersionOutput] (per esempio `v24.15.0`), o
  /// null se non si legge.
  static int? nodeMajor(String? nodeVersionOutput) {
    final match = RegExp(
      r'^v?(\d+)\.',
    ).firstMatch((nodeVersionOutput ?? '').trim());
    return match == null ? null : int.tryParse(match.group(1)!);
  }

  /// I percorsi dove cercare `node`, in ordine: prima il PATH del processo,
  /// poi le versioni di nvm dalla più nuova, poi i prefissi di sistema.
  ///
  /// Il PATH di un'app avviata dal desktop non ha quello della shell: nvm lo
  /// aggiunge solo nel `.bashrc`, quindi `node` può esserci per il terminale
  /// e non per l'app. Non controlla che i file esistano: una voce sbagliata
  /// fallisce alla sonda e si salta.
  static List<String> nodeCandidates({
    required List<String> pathDirs,
    required List<String> nvmVersions,
    required String home,
  }) {
    final sorted = [...nvmVersions]..sort((a, b) => _compareVersions(b, a));
    final candidates = <String>[
      for (final dir in pathDirs)
        if (dir.isNotEmpty) '$dir/node',
      for (final version in sorted)
        '$home/.nvm/versions/node/$version/bin/node',
      '/usr/local/bin/node',
      '/usr/bin/node',
    ];
    return candidates.toSet().toList();
  }

  static int _compareVersions(String a, String b) {
    final pa = _versionParts(a);
    final pb = _versionParts(b);
    for (var i = 0; i < 3; i++) {
      final diff = pa[i].compareTo(pb[i]);
      if (diff != 0) return diff;
    }
    return 0;
  }

  /// `v24.15.0` → [24, 15, 0]; una parte che non si legge vale 0.
  static List<int> _versionParts(String version) {
    final numbers = RegExp(
      r'\d+',
    ).allMatches(version).map((m) => int.tryParse(m.group(0)!) ?? 0).toList();
    while (numbers.length < 3) {
      numbers.add(0);
    }
    return numbers;
  }

  /// Cosa manca per lanciare lo strumento, una riga per voce, in italiano.
  /// Lista vuota = pronto. [nodeVersion] è null se `node` non c'è.
  static List<String> missing({
    required String? nodeVersion,
    required bool ffmpeg,
    required bool repo,
  }) {
    final gaps = <String>[];
    final major = nodeMajor(nodeVersion);
    if (major == null || major < minNodeMajor) {
      gaps.add(
        major == null
            ? 'Node.js $minNodeMajor o superiore (non trovato).'
            : 'Node.js $minNodeMajor o superiore (trovato: '
                  '${nodeVersion!.trim()}).',
      );
    }
    if (!ffmpeg) {
      gaps.add('FFmpeg nel PATH (serve per estrarre l\'audio).');
    }
    if (!repo) {
      gaps.add(
        'Il repo NullMotion in ~/.brainiac/tools/NullMotion '
        '(clonalo da GitHub con il tuo ok).',
      );
    }
    return gaps;
  }
}
