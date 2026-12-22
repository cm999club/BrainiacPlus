# Lophius in BrainiacPlus — design

Data: 2026-12-22. Richiesta dell'utente: «poi vorrei integrare anche un altro
progetto lophius».

## Cos'è Lophius

[p-e-w/lophius](https://github.com/p-e-w/lophius) 1.0.0 (PyPI, 2026-08-09),
dello stesso autore di Heretic, AGPL-3.0-or-later, Python 3.10–3.14. Si dà un
modello transformers in safetensors (un nome di Hugging Face o una cartella,
non un GGUF) e ne mostra la struttura, i pesi, il vocabolario, le attivazioni
su una domanda, e una chat. Non ha un programma né una pagina web: è una
libreria che disegna i suoi pannelli **in un quaderno Jupyter**.

## La scelta

L'app installa Lophius e JupyterLab in un ambiente a parte e avvia un server
suo sul loopback; il quaderno si apre dentro l'app. Scartate:

- **Rifare i pannelli in Flutter**: sarebbe un altro programma, e copiare il
  codice AGPL nell'app non si può.
- **Usare il Jupyter della persona**: configurazione, estensioni e password
  sue, imprevedibili. Il nostro non le legge e non le scrive.

## Cosa fa l'app

1. **Installa** in `~/ai/lophius/.venv`: ambiente, pip, PyTorch per la
   macchina, poi `lophius==1.0.0` e `jupyterlab==4.6.7`, con le librerie dei
   pannelli alle versioni con cui Lophius è nato (con Panel 1.12 il pannello
   delle risposte resta vuoto). Argomenti fissi, nessuna shell, log in
   `~/ai/lophius/lophius.log`.
2. **Apre** un quaderno sul modello scelto, creato solo se manca, in
   `~/ai/lophius/notebooks`: struttura, due domande, chat.
3. **Chiude** il server e i kernel, e il modello di testo torna.

| | PyTorch | Dove si vede |
|---|---|---|
| Linux | ROCm, CUDA o CPU | nell'app |
| macOS (Apple Silicon) | Metal | nel browser |
| macOS (Intel) | non c'è più: la card lo dice | — |
| Windows | CUDA o CPU | nel browser |

## La scheda video

Lophius prova lotti sempre più grandi finché la memoria finisce. Accanto a un
modello di testo riempirebbe la scheda, e una scheda piena ha bloccato il PC.
Quindi finché è aperto la scheda è sua (`GenerationHandover`,
`workbench: true`): il modello di testo va in pausa e torna da solo, la chat
dice perché aspetta, immagini e video si rifiutano col motivo. Il kernel non
può usare l'ultimo decimo della memoria.

## Sicurezza

Un server Jupyter esegue codice per chi ne ha il token.

- Ascolta solo su `127.0.0.1`, senza terminali, token nuovo a ogni apertura.
- Il token passa su stdin: non è negli argomenti, nell'ambiente, nei file né
  nel log. Su macOS e Windows, e con «Nel browser», è nell'indirizzo che il
  browser riceve.
- Le chiavi dei kernel, su Linux, stanno dove `run` non legge.
- Lo stdin legato all'app chiude tutto quando l'app se ne va.

**Rete.** I modelli vengono da Hugging Face. Le pagine di Lophius chiedono
caratteri e stili a Google Fonts e jsDelivr: la card lo dice.

## Limiti noti

- Un quaderno eseguito è codice della persona: gira coi suoi permessi, fuori
  dalla sandbox dell'agente. L'agente non ha strumenti per Lophius.
- Il limite del 90 % vale per CUDA e ROCm, non per Metal.
- Una pagina aperta da ComfyUI, fuori dall'app, non sa che la scheda è presa.
