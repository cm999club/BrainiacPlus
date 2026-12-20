# S1 — Il collegamento dei telefoni cifrato anche sulla rete di casa

Data: 2026-10-25 · Stato: automode («Si procedi in automode», dopo il push
di M1) · Roadmap: [`2026-10-25-mobile-roadmap-design.md`](2026-10-25-mobile-roadmap-design.md)

## Perché adesso

Con M1 il telefono ha un token suo, ma lo manda in `ws://`: sulla tailnet
lo cifra WireGuard, sulla sola Wi-Fi di casa no. Chi è sulla stessa rete
(un ospite, un dispositivo compromesso) legge il token e da lì può parlare
al Core, che **esegue**. Va chiuso prima di M2 (chat dal telefono) e M3
(approvazioni).

## Come

- **Identità del desktop**: un certificato autofirmato EC P-256 (10 anni)
  creato una volta con `openssl` in `~/.brainiac/device_link/` (`key.pem`
  0600). L'impronta è lo SHA-256 del certificato DER, in base64url senza
  padding (43 caratteri). Nessuna CA, nessun dominio: vale l'impronta.
- **Il QR porta l'impronta**: `brainiacmic://pair?v=2&…&fp=<impronta>`. Il
  telefono si fida di quel certificato e di nessun altro (pinning), anche
  se l'indirizzo è un IP e il certificato non lo nomina.
- **Il server parla solo TLS** (`HttpServer.bindSecure` su `:9465`). Senza
  identità (openssl assente o fallito) la porta **non si apre** e il foglio
  dice perché: mai un ripiego in chiaro.
- **Telefono**: `wss://` con la verifica fatta a mano sull'impronta salvata
  insieme al token. Impronta diversa = «questo non è il computer del QR»,
  niente token inviato (il TLS si rompe prima di qualunque messaggio).
- **iPhone**: `URLSessionDelegate` confronta lo SHA-256 (CryptoKit) del
  certificato foglia con l'impronta del QR.

## Cosa si perde (scelta mia, dichiarata)

I telefoni collegati col sistema di prima (codice v1, nessuna impronta)
non possono verificare il computer: devono **ricollegarsi una volta** col QR
nuovo. Tenere una porta in chiaro per loro annullerebbe S1. Il pannello li
segna già come «Collegamento di prima: ricollegalo».

## Non-obiettivi

Rotazione del certificato (si rigenera cancellando la cartella, e tutti i
telefoni si ricollegano), revoca, CA locale.

## Esito (2026-10-25)

Fatto: desktop TLS-only con certificato creato solo quando la porta deve
aprirsi, impronta nel QR, pinning su Android e iPhone. Gate verdi (Flutter
10667 test, Swift 54). La revisione indipendente ha trovato due vie
Android verso un certificato qualsiasi (telefoni collegati prima della
cifratura, codice v1) e un'impronta «vista» condivisa fra tentativi: tutte
chiuse — un flusso parte solo con un'impronta, la fiducia al primo uso vale
solo per l'appaiamento scritto a mano e solo all'indirizzo scritto.

Effetto per l'utente: i telefoni collegati prima di S1 vanno **ricollegati
una volta** col QR nuovo. Il certificato vive in
`~/.brainiac/device_link/`; cancellarlo obbliga tutti i telefoni a
ricollegarsi.

Ancora aperto: l'app iPhone non è mai stata compilata (serve `xtool
setup`), quindi il pinning iOS e il comportamento di ATS su `wss://`
autofirmato verso un `100.x` sono da verificare sul telefono.
