import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:brainiac_plus/core/platform/user_home.dart';

/// Il punto d'incontro sul Cloudflare della persona: i file del Worker
/// (`relay/` del repository) viaggiano con l'app come asset, e «Prepara la
/// cartella» li scrive in [relayWorkerFolder], pronti per
/// `npx wrangler deploy`. Il repository è privato: senza questi file chi
/// installa la beta non avrebbe niente da pubblicare.
///
/// Solo i file del Worker: niente test, niente `node_modules`.
const kRelayWorkerFiles = [
  'README.md',
  'package.json',
  'package-lock.json',
  'tsconfig.json',
  'wrangler.toml',
  'src/index.ts',
  'src/room.ts',
  'src/room_logic.ts',
];

/// Dove la cartella va, nella home della persona: in vista, fuori da
/// `~/.brainiac` (lì `run` è in sola lettura) e fuori da `~/BrainiacPlus`
/// (dove vivono le copie dei thread e, su un PC di sviluppo, il repository).
String relayWorkerFolder({String? home}) =>
    p.join(home ?? userHomeDir() ?? Directory.current.path, 'brainiac-relay');

/// I comandi da incollare nel terminale, nell'ordine: le dipendenze dal
/// lock (versioni fissate), l'accesso a Cloudflare, la pubblicazione.
String relayWorkerCommands(String folder) => [
  "cd '$folder'",
  'npm ci',
  'npx wrangler login',
  'npx wrangler deploy',
].join('\n');

/// Scrive i [kRelayWorkerFiles] in [folder], leggendoli con [load] (gli
/// asset nell'app, il disco nei test). Riscrive i file del Worker, così una
/// versione nuova dell'app aggiorna la cartella; non tocca nient'altro
/// (`node_modules`, `.wrangler`, file della persona). Una cartella che è un
/// link, o un file del Worker che lo è, viene rifiutata: si scriverebbe
/// dove dice il link.
Future<void> prepareRelayWorker(
  String folder,
  Future<String> Function(String file) load,
) async {
  _refuseLink(folder);
  await Directory(folder).create(recursive: true);
  for (final file in kRelayWorkerFiles) {
    final target = p.join(folder, file);
    await Directory(p.dirname(target)).create(recursive: true);
    _refuseLink(p.dirname(target));
    _refuseLink(target);
    await File(target).writeAsString(await load(file), flush: true);
  }
}

void _refuseLink(String path) {
  if (FileSystemEntity.isLinkSync(path)) {
    throw FileSystemException('È un link: non ci scrivo', path);
  }
}
