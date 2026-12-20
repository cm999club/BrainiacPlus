# Telefoni senza Tailscale: punto d'incontro su Cloudflare

Data: 2026-12-08 · Stato: approvato dall'utente («procedi con tutto il piano»,
2026-12-08 17:25) · Ricerca: artefatto «Collegare i dispositivi senza
Tailscale» (copia in `/mnt/project-files/ricerche/collegamento-dispositivi/`)

## Intento

Fuori casa il telefono deve raggiungere il PC senza che la persona installi
Tailscale né apra porte del router. Oggi il collegamento (porta `9465`, solo
TLS, impronta del certificato nel QR, invito monouso, token per dispositivo)
arriva fuori casa solo attraverso una tailnet.

Tre tappe, ognuna utile da sola:

1. **Punto d'incontro** (questa spec, prima PR): un Worker Cloudflare con un
   Durable Object per PC. PC e telefono gli aprono un WebSocket *in uscita*;
   lui accoppia i due e passa i byte. Dentro viaggia il TLS di sempre, col
   pinning: Cloudflare vede IP, orari e quantità, mai il contenuto.
2. **Scoperta in casa** (mDNS): il telefono trova il PC senza indirizzi
   scritti. Spec a parte.
3. **Diretto fuori casa** (WebRTC/ICE, segnalazione sul punto d'incontro,
   TURN di Cloudflare): per i file grandi. Spec a parte.

Tailscale resta supportato per chi lo usa; smette di essere richiesto.

Anti-obiettivi: il PC che ascolta su Internet; un relay che può leggere o
fingersi il PC; un relay che, se cade, rompe il collegamento di casa.

## Il trucco: due ponti sul loopback, nessun cambio al protocollo

- **Sul PC** (`RelayHostBridge`): quando il relay chiede di aprire un flusso,
  il PC apre un WebSocket «accept» verso il relay e una connessione TCP a
  `127.0.0.1:<porta del server>`, e copia i byte nei due sensi. Il
  `DeviceLinkServer` vede una connessione locale come quella di un emulatore:
  TLS, handshake, budget e limiti restano i suoi.
- **Sul telefono** (`RelayPhoneBridge`): un `ServerSocket` su
  `127.0.0.1:0`; ogni connessione accettata apre un WebSocket «connect»
  verso il relay e copia i byte. Il client di sempre prova questo indirizzo
  per ultimo, con la stessa impronta: il pinning non guarda il nome.

Così l'handshake, i token, le sessioni dati, l'audio e i file non cambiano,
e non c'è un secondo TLS da scrivere.

## Protocollo del relay (v1)

Base: `https://<worker>/v1/`. La **stanza** è un identificativo casuale di
128 bit (22 caratteri base64url) che il PC genera e tiene; arriva al
telefono solo nel QR (`relay=<url base>`, `room=<id>`). Non è l'impronta:
una stanza trapelata si cambia senza cambiare certificato.

| Chi | Richiesta | Note |
|---|---|---|
| PC | `GET /v1/rooms/<room>/host` (WebSocket) con `x-brainiac-host-key` | Il primo PC che si presenta fissa lo SHA-256 della chiave (fiducia al primo uso); poi chiave diversa = 403. Un nuovo host con la chiave giusta sostituisce il vecchio. |
| Telefono | `GET /v1/rooms/<room>/connect` (WebSocket) | PC assente = 503 prima dell'upgrade. Il relay manda al PC `{"t":"incoming","id":"<16 hex>"}` sul controllo. |
| PC | `GET /v1/rooms/<room>/accept/<id>` (WebSocket) con la chiave | Accoppia col telefono in attesa; da lì solo frame binari, in entrambi i sensi. |

- Il controllo del PC porta solo testo JSON (`incoming`, `ping`/`pong`);
  i flussi solo binario. Un frame di testo su un flusso lo chiude.
- Chiusura di un lato = chiusura dell'altro.
- Un telefono non accettato entro 15 s viene chiuso (1013).
- Limiti per stanza: 16 flussi aperti, 4 in attesa, frame ≤ 1 MiB,
  e un tetto giornaliero di byte (`ROOM_DAILY_BYTES`, predefinito 2 GiB)
  che protegge il piano gratuito; superato, il flusso si chiude con 1013 e
  il motivo `daily-budget`.
- API di ibernazione dei WebSocket: un PC collegato e fermo non costa.

## Costi (piano gratuito, misure in `ricerca`)

100.000 richieste al giorno (un messaggio in arrivo vale 1/20), 13.000 GB-s
al giorno di tempo attivo (circa 28 ore di voce passata dal relay, in
totale), traffico senza costi. Oltre il limite le chiamate falliscono fino
a mezzanotte UTC: il tetto per stanza lo rende prevedibile.

## Lato app

- `lib/core/services/device_link/relay/relay_protocol.dart` (Dart puro):
  stanza, URL, messaggi di controllo, validazione.
- `relay_host_bridge.dart`: controllo con riconnessione (1·2·4·…·60 s),
  flussi pipati sul loopback, mai più di 16.
- `relay_phone_bridge.dart`: il ponte locale del telefono.
- Impostazioni: `ExtendedAppSettings.relayUrl` (vuoto = spento; l'URL del
  Worker pubblicato diventa il predefinito), la stanza e la chiave in
  `~/.brainiac/device_link/relay.json` (cartella già fra quelle segrete:
  tmpfs dentro `run`, rifiutata dagli strumenti dei file).
- Il ponte del PC è acceso solo quando la porta lo è (stessa regola del
  consenso: un invito o un telefono collegato).
- QR: `relay` e `room` in più; un telefono vecchio li ignora.
- L'app iPhone (SwiftUI) segue in una PR a parte.

## Codice del Worker

`relay/` nel repository: TypeScript, `wrangler` e `vitest` come sole
dipendenze di sviluppo (Cloudflare, MIT/Apache). La logica della stanza è
pura (`src/room_logic.ts`) e si prova senza workerd; il Durable Object la
collega ai WebSocket. Pubblicazione: `npx wrangler deploy` dall'account
Cloudflare della persona.
