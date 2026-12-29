import '../../../core/services/env_vault/env_vault_key_store.dart'
    show kEnvVaultKeyFileName;

/// Un comando della `run` non legge un file con credenziali (fix del
/// 2026-11-19: un agente ha fatto `grep` su un `.env` e il valore è finito
/// in chat e nel modello). Il perimetro dei percorsi (`ExecutionPolicy`)
/// copre gli strumenti di file, non la shell: questo controllo copre il
/// comando.
///
/// È volutamente stretto, e guarda i **nomi**, non il contenuto:
/// - un token è un file se ha un punto o una cartella (`secret` da solo è
///   una parola, il termine di una `grep`, e passa);
/// - il nome senza cartelle è di un file con credenziali se inizia per
///   `credenzial`, contiene `credential` o `secret`, oppure è uno dei file
///   di stato dell'app in [kAppStateFileNames].
///
/// I `.env` non sono più qui: dal 2026-11-21 (decisione dell'utente) gli
/// agenti li vedono e li modificano sempre, e le chiavi dei motori cloud non
/// arrivano al modello perché l'esecutore le oscura in ogni uscita.
///
/// Limiti noti, da decidere con la persona: un termine di ricerca a forma di
/// nome (`grep "client.secret"`) passa per un file; un file con credenziali
/// senza punto né cartella (`credenziali`) non si riconosce.
///
/// Il testo che il modello legge quando il comando è rifiutato: il prefisso
/// è quello dei rifiuti del perimetro, così l'autopilota lo conta come
/// rifiuto e non lo fa ritentare.
const String kCredentialRefusalPrefix =
    'Rifiutato dal perimetro della run: file con credenziali';

/// Il separatore dei token di un comando: spazi, operatori di shell e le
/// virgolette, che in `cat ".env"` non fanno parte del nome.
final RegExp _commandSeparators = RegExp(r'''[\s;&|()<>`'"=,]+''');

/// I file di BrainiacPlus che una run non nomina mai: la scelta del motore
/// cloud di ogni progetto e il registro della sua spesa
/// (`~/.brainiac/`). Riscriverli accenderebbe il cloud o azzererebbe il
/// tetto. E il registro di cosa è partito per GitHub
/// (`github_env_sync.json`, spec 2026-11-23-env-github): riscritto,
/// direbbe «aggiornato» a un segreto che non lo è. E la chiave della copia
/// cifrata del `.env` ([kEnvVaultKeyFileName]): letta, aprirebbe la copia
/// che sta nel repo.
const Set<String> kAppStateFileNames = {
  'cloud_engines.json',
  'cloud_spend.jsonl',
  'github_env_sync.json',
  kEnvVaultKeyFileName,
  // Docker per progetto e le approvazioni «sempre»: riscriverli darebbe
  // all'agente più poteri (difesa in più dove la sandbox non parte).
  'agent_sandbox.json',
  'approvals.json',
};

/// I file dei token del gateway (`~/.brainiac/gateway`) e dei social
/// (`~/.brainiac/social`): li legge e li scrive solo l'app (spec §6.7).
/// Stessa regola dei nomi sopra: da soli, senza punto né cartella, sono una
/// parola (`grep ig_token lib/` passa); `claude-desktop.token`, `desktop.token` (il
/// file vecchio dei ponti 1.1.0/1.2.0) e `claude-code.token` hanno il punto e si riconoscono ovunque.
const Set<String> kGatewayTokenFileNames = {
  'claude-desktop.token',
  'desktop.token',
  'claude-code.token',
  'instagram.key',
  'ig_token',
  'fb_token',
  'app_secret',
};

/// Le cartelle dei token, nominate in un comando: `.brainiac/gateway` o
/// `.brainiac/social`, intere (`.brainiac/gateway-notes` è un'altra cosa),
/// anche come si scrivono su Windows (`.brainiac\social`).
final RegExp _tokenFolders = RegExp(
  r'''\.brainiac[/\\]+(?:gateway|social|github|mcp_oauth|whatsapp|n8n|google|echo|git_hosts)(?=$|[/\\\s;&|()<>`'"=,])''',
  caseSensitive: false,
);

/// Il nome (senza cartelle) di un file che sembra contenere credenziali.
///
/// I `.env` non lo sono più (decisione dell'utente del 2026-11-21: gli
/// agenti li vedono e li modificano sempre); li riconosce
/// [isDotenvFileName].
bool isCredentialFileName(String name) {
  final n = name.toLowerCase();
  if (n.isEmpty) return false;
  if (kAppStateFileNames.contains(n)) return true;
  if (kGatewayTokenFileNames.contains(n)) return true;
  return n.startsWith('credenzial') ||
      n.contains('credential') ||
      n.contains('secret');
}

/// Il nome (senza cartelle) di un file dotenv: `.env`, `*.env`, `.env.*`,
/// salvo i modelli senza valori `*.env.example` e `*.env.sample`.
bool isDotenvFileName(String name) {
  final n = name.toLowerCase();
  final envFile = n.endsWith('.env') || n.contains('.env.');
  return envFile && !n.endsWith('.env.example') && !n.endsWith('.env.sample');
}

/// Il primo file con credenziali che [command] nomina, per nome; null se
/// nessuno. Il controllo non legge il file: un comando che lo nomina non
/// si esegue, qualunque cosa ne faccia.
String? credentialFileNamedIn(String command) {
  final folder = _tokenFolders.firstMatch(command);
  if (folder != null) return folder.group(0);
  for (final token in command.split(_commandSeparators)) {
    // The key of the encrypted .env copy: its folder and its name are
    // refused in any form, a glob (`env_vault/*`) or a near name
    // (`brainiac-env-key.tx?`) included, which reach the key without
    // naming the file.
    final lower = token.toLowerCase();
    if (lower.contains('env_vault') || lower.contains('brainiac-env-key')) {
      return token;
    }
    final slash = token.lastIndexOf('/');
    final name = token.substring(slash + 1);
    if (name.isEmpty) continue;
    // Senza un punto né una cartella è una parola, non un file.
    if (slash < 0 && !name.contains('.')) continue;
    if (isCredentialFileName(name)) return name;
  }
  return null;
}

/// Il motivo del rifiuto per [command], null se può andare: il testo che
/// torna al modello, con il nome del file.
String? credentialFileRefusal(String command) {
  final name = credentialFileNamedIn(command);
  if (name == null) return null;
  return '$kCredentialRefusalPrefix: non si legge in chat ($name).';
}
