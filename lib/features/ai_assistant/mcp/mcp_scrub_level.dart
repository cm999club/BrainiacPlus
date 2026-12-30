/// Il «livello di scrub» del server MCP stdio (`build/brainiac-mcp`).
///
/// Un binario compilato non cambia quando cambia il codice: uno costruito
/// prima che ogni risposta passasse da `scrubOutgoing` serve ancora i token
/// e le chiavi in chiaro, a Codex CLI, Cursor e come riserva del ponte di
/// Claude Desktop e Claude Code. Il binario porta il suo livello nei byte,
/// come testo `brainiac-mcp scrub=N` (`--version` lo stampa per le persone).
/// La pagina Connessioni lo cerca nel file **senza eseguirlo** e, se manca o
/// dichiara un livello più basso di questo, chiede di ricostruire e non
/// mette quel binario in nessun comando. Nessun file accanto al binario
/// decide niente.
///
/// **Alza il numero ogni volta che cambia cosa nasconde il server.** Dart
/// puro: lo importa anche il binario.
library;

/// - 1 = nessuno scrub (prima del 2026-11-24);
/// - 2 = `scrubOutgoing` su ogni risposta, risorsa e errore;
/// - 3 = `scrubOutgoing` nasconde anche le forme note (`sk-…`, `AIza…`,
///   `ghp_…`, JWT, chiave privata PEM), il titolo delle chat nell'elenco
///   delle risorse passa dallo stesso filtro, e le righe aggiunte in fondo
///   a un file di token non contano (si legge la prima);
/// - 4 = come il 3, ma cambia anche cosa il server conosce da nascondere: il
///   lettore dei file dei token prende la prima riga e ignora una coda (anche
///   lunga o non UTF-8), quindi i valori dei token noti sono quelli giusti
///   anche dopo un `remember` di un binario vecchio; e il livello sta nei byte
///   del binario (il marcatore), che la pagina legge senza eseguirlo. Va di
///   pari passo con l'estensione 1.4.0;
/// - 5 = come il 4, ma la regola delle righe delle chiavi cloud vale anche
///   dopo il prefisso di grep (`path:N: NOME=…`) e per `NOME: valore`; la
///   chiave di una virgoletta rimasta aperta si nasconde anche senza la
///   virgoletta; i valori diversi di uno stesso nome hanno ognuno il suo
///   segnaposto numerato (`[valore nascosto: NOME (n)]`). Va di pari passo
///   con l'estensione 1.4.1;
/// - 6 = come il 5, più i token di GitHub per forma (`ghu_…`, `ghr_…`,
///   `gho_…`, `ghs_…`, `github_pat_…`) e il valore del token della GitHub
///   App di BrainiacPlus (`~/.brainiac/github/app_token.json`) fra quelli
///   noti (2026-11-29);
/// - 7 = come il 6, ma la regola delle righe delle chiavi cloud legge come
///   node anche lo spazio unificatore e il BOM, i valori su più righe
///   (`NOME:` col valore sotto, `NOME=` con le virgolette sotto, una
///   virgoletta che si chiude righe dopo) e il valore oltre un U+2028; è
///   lineare; e `read_chat` filtra ogni messaggio prima di `[ruolo] `
///   (review di 31e8935a, cks-2, cks-3, cks-4; 2026-11-29);
/// - 8 = come il 7, più le chiavi di Supabase per forma (`sbp_…` dell'account,
///   `sb_secret_…` di un progetto; 2026-12-26);
/// - 9 = come l'8, più le chiavi di Meta per forma (`EAA…`, `IGAA…`, `IGQ…`)
///   e la chiave di Instagram dell'app (`~/.brainiac/social`) fra i valori
///   noti (2026-12-28);
/// - 10 = come il 9, più i token di GitLab per forma (`glpat-…`, `gloas-…` e
///   gli altri `gl…-`) e quelli dei server Git collegati
///   (`~/.brainiac/git_hosts`) fra i valori noti (2026-12-29).
const int kMcpScrubLevel = 10;

/// Il marcatore che il binario porta nei suoi byte e che `--version`
/// stampa. La pagina Connessioni lo cerca nel file senza eseguirlo
/// (`mcp_binary_stamp.dart`): è una costante, così finisce nel binario
/// compilato come testo intero.
const String mcpScrubMarker = 'brainiac-mcp scrub=$kMcpScrubLevel';
