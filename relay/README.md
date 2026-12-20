# Il tuo punto d'incontro su Cloudflare

Il punto d'incontro porta i telefoni al tuo computer quando non siete sulla
stessa rete (dati mobili, un altro Wi-Fi). È un piccolo servizio su
Cloudflare, un Worker con un Durable Object per stanza: computer e telefono
lo chiamano in uscita, e lui passa solo byte già cifrati con la chiave del
QR. Non vede cosa vi dite, e sul tuo router non si apre nessuna porta.

BrainiacPlus parte con un punto d'incontro già pronto. Con il tuo, il
traffico passa dal tuo account Cloudflare e nessun altro ne decide i limiti.
Ci vogliono una decina di minuti, e il piano gratuito basta.

## Cosa serve

- Un account Cloudflare, gratuito: <https://dash.cloudflare.com/sign-up>.
  Nessuna carta, nessun dominio.
- Node.js 20 o più recente, con `npm` (Wrangler, lo strumento di Cloudflare,
  vuole una versione di Node ancora mantenuta). Su Ubuntu:
  `sudo apt install nodejs npm`, oppure nvm.
- Questa cartella. Nell'app: Impostazioni → Telefoni → «Fuori casa» →
  «Usa il tuo Cloudflare» → **Prepara la cartella**, che la scrive in
  `~/brainiac-relay`.

## I passi

Apri un terminale e incolla (nell'app, **Copia i comandi** li mette negli
appunti già con la cartella giusta):

```bash
cd ~/brainiac-relay
npm ci
npx wrangler login
npx wrangler deploy
```

1. `npm ci` scarica Wrangler e TypeScript alle versioni fissate in
   `package-lock.json`. Restano in `node_modules`, dentro la cartella.
2. `npx wrangler login` apre il browser: entra in Cloudflare e premi
   **Allow**. Wrangler tiene l'accesso sul tuo computer, non nell'app.
3. `npx wrangler deploy` pubblica il Worker. La prima volta Cloudflare può
   chiederti di scegliere il tuo sottodominio `workers.dev` (un nome tuo,
   per esempio il tuo nickname): scegline uno e conferma.

Alla fine Wrangler scrive l'indirizzo, così:

```
https://brainiac-relay.<il-tuo-sottodominio>.workers.dev
```

## Controlla che risponda

Apri nel browser `https://brainiac-relay.<il-tuo-sottodominio>.workers.dev/v1/health`.
Deve rispondere:

```
brainiac-relay v1
```

Un indirizzo appena creato può metterci un minuto a rispondere.

## Mettilo nell'app

Impostazioni → Telefoni → «Fuori casa»: incolla l'indirizzo (senza
`/v1/health`) e premi **Salva**. La riga sotto dice quando il computer si è
collegato.

- I telefoni collegati prima lo imparano da soli la prossima volta che si
  collegano in casa.
- Un telefono nuovo lo prende dal QR.

## Quanto costa

Niente, nel piano gratuito di Cloudflare (Workers Free, Durable Objects con
SQLite). Il piano gratuito ha tetti giornalieri, che si azzerano a
mezzanotte UTC: per un uso personale (chat, comandi, file piccoli) bastano.
Se un giorno li superi, il punto d'incontro si ferma fino alla mezzanotte
UTC; in casa i telefoni continuano a funzionare.

Il Worker ha un suo tetto in più: al massimo 2 GiB al giorno per stanza, in
`wrangler.toml` (`ROOM_DAILY_BYTES`, in byte). Puoi cambiarlo e ripubblicare
con `npx wrangler deploy`.

## Aggiornarlo

Quando l'app si aggiorna, premi di nuovo **Prepara la cartella** (riscrive
solo i file del Worker) e poi, nel terminale:

```bash
cd ~/brainiac-relay
npm ci
npx wrangler deploy
```

L'indirizzo resta lo stesso.

## Toglierlo

```bash
cd ~/brainiac-relay
npx wrangler delete
```

Poi nell'app svuota il campo di «Fuori casa» e premi **Salva**: fuori casa i
telefoni non raggiungeranno più il computer, in casa sì.

## Se qualcosa non va

- **`npm ci` dice che manca `npm` o che Node è vecchio**: installa una
  versione mantenuta di Node.js e riprova.
- **`wrangler login` non apre il browser**: copia l'indirizzo che scrive nel
  terminale e aprilo a mano, sullo stesso computer.
- **La card dice «questa stanza è di un altro computer»**: la stanza è
  legata al primo computer che l'ha usata. Succede se hai reinstallato o
  cambiato computer: ricollega i telefoni col QR.
- **`/v1/health` non risponde**: controlla nella dashboard di Cloudflare,
  Workers & Pages, che `brainiac-relay` ci sia, e che l'indirizzo sia scritto
  giusto.

Cosa c'è qui: `src/index.ts` instrada ogni stanza al suo Durable Object,
`src/room.ts` è la stanza, `src/room_logic.ts` le regole (nomi, limiti).
Il disegno completo è nella spec
`docs/superpowers/specs/2026-12-08-device-relay-cloudflare-design.md` del
repository di BrainiacPlus.
