# Catalogo MCP e server remoti — design

Data: 2026-12-08. Richiesta dell'utente: «Possiamo includere tutta la
libreria di MCP di Claude?». La libreria dei connettori di Claude non ha un
elenco pubblico da copiare; la scelta dell'utente (cartellino del
2026-12-08) è **il catalogo del Registry MCP ufficiale e anche i server
remoti con accesso OAuth**.

## 1. Catalogo

- Fonte: `https://registry.modelcontextprotocol.io/v0/servers`
  (`version=latest`, `search`, `cursor`, `limit=30`). Client in
  `lib/features/ai_assistant/mcp/mcp_catalog.dart` (Dart puro, GET
  iniettabile, mai un rimando seguito, corpo al più 4 MiB).
- Si legge **solo** quando la persona cerca (pagina «Catalogo MCP»,
  `features/settings/screens/pages/mcp_catalog_page.dart`). Esce solo il
  testo cercato. Le icone del Registry **non** si caricano (un'immagine da un
  host qualunque gli direbbe l'indirizzo della persona): l'icona la disegna
  la regola `mcpBrandOf`.
- Il Registry è aperto: chiunque pubblica. Per questo:
  - si mostra il nome completo (`io.github.owner/server`: chi l'ha
    pubblicato) e un avviso;
  - ogni server diventa una **bozza** nel modulo «Aggiungi», niente parte
    prima del clic della persona;
  - versione **fissata** (`npx -y pkg@x.y.z`, `uvx pkg==x.y.z`); un
    intervallo non è una versione e il server non si offre;
  - entra **non fidato**, come ogni server;
  - i valori obbligatori (`isRequired`) vuoti bloccano «Aggiungi»; un
    argomento che il catalogo non sa riempire resta `<valore>` e blocca
    anche lui.
- Avviabili: npm, PyPI con trasporto stdio; i remoti Streamable HTTP su
  https. Non ancora: OCI/Docker (gli argomenti di runtime pubblicano porte e
  montano cartelle), NuGet, MCPB, SSE, indirizzi con `{variabili}`.

## 2. Server remoti

- `McpServerConfig.url` + `headers` (segreti come `env`: la card ne mostra
  i nomi). `remoteUrlRefusal`: solo `https`, o `http` verso il loopback;
  mai utente e password nell'indirizzo. Un file delle impostazioni con un
  indirizzo che non passa non produce un server.
- Trasporto `HttpMcpTransport` (`mcp_http_transport.dart`, revisione
  2025-06-18): POST per messaggio, risposta JSON o SSE, `Mcp-Session-Id`,
  `MCP-Protocol-Version` dopo l'handshake, DELETE della sessione alla
  chiusura, 404 con sessione = chiuso (il registro ricollega), nessun
  rimando seguito, nessun cookie, 16 MiB al messaggio. Niente GET per i
  messaggi spinti dal server (gli strumenti si rileggono a ogni
  connessione).
- **Ciò che esce**: gli argomenti di ogni chiamata a un server remoto
  passano da `scrubSecretValues` (`scrubMcpArguments` nel registro), come
  ogni testo che lascia il cuore. I risultati tornano dal filtro già
  esistente sulle risposte MCP.
- «Incolla configurazione» accetta i server `url` su https (non `sse`).

## 3. Accesso OAuth

`mcp_oauth.dart`, MCP authorization 2025-06-18:

1. `initialize` senza token → 401 con `resource_metadata` (altrimenti gli
   indirizzi well-known, col percorso e alla radice);
2. metadati del server di autorizzazione (RFC 8414, poi OpenID);
   PKCE S256 obbligatorio se il server elenca i metodi;
3. registrazione dinamica (RFC 7591) come client pubblico
   (`token_endpoint_auth_method: none`), redirect
   `http://127.0.0.1:<porta>/callback` su una porta libera;
4. browser aperto sulla pagina del server (`launchUrl`, solo su clic di
   «Accedi»), `state` controllato, `resource` (RFC 8707) in ogni richiesta;
5. token in `~/.brainiac/mcp_oauth/tokens.json`, cartella 0700 e file 0600,
   temporaneo esclusivo + rinomina, un link al posto del file non si legge;
   rinnovo col refresh token un minuto prima della scadenza.

Ogni indirizzo del flusso passa `remoteUrlRefusal`. `mcp_oauth` è una
**cartella segreta** come `gateway`, `social`, `github`: tmpfs dentro
`run` (`RunSandbox.tokenFolderNames`), rifiutata dagli strumenti dei file
(`isGatewaySecretPath`) e dalla guardia testuale
(`credential_file_guard.dart`), e ogni token è un valore noto degli
scrubber (`gatewayKnownSecrets`).

## 4. Pagina

Card con l'icona del servizio remoto (riconosciuto dall'host), riga
«Accedi»/«Esci» per i remoti, intestazioni nei dettagli; nel modulo la scelta
«Programma locale · Server remoto»; nella panoramica «Sfoglia il catalogo».

## 5. Limiti noti

- Nessun server remoto con trasporto SSE (deprecato dalla revisione
  2025-03-26).
- Nessun server OCI dal catalogo.
- Un server che non permette la registrazione dinamica chiede una chiave
  nelle intestazioni.
- Provato in cloud con server finti e col Registry vero; l'accesso OAuth con
  un servizio vero va provato sul PC (serve il browser della persona).
