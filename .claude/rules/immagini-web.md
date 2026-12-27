---
paths:
  - "lib/core/web_images/**"
  - "lib/features/ai_assistant/services/images_tool.dart"
---

# Immagini dal web

Lo strumento `images` della chat e della coda: cerca foto libere, legge quelle
di una pagina che la persona indica, le salva nel progetto e controlla che si
vedano. Crearle con la scheda video è `immagini.md`.

## Da non rompere

- **Mai aggirare un blocco**: accessi, CAPTCHA, controlli anti-robot. Un sito
  che rifiuta si dice, e si propone alla persona di salvare le foto dal suo
  browser in una cartella del progetto (`save` con `source`). L'app si
  presenta col suo nome (`kWebImageAgent`), mai come un browser.
- **Mai una pagina senza immagini in silenzio** (2026-12-26: un sito
  consegnato con quattro indirizzi che davano errore). A fine run
  `pictureTrouble` guarda le pagine scritte: la prima volta torna al modello,
  poi lo legge la persona. Senza rete non giudica e non blocca.
- Una foto presa da una pagina è una **bozza**: va bene sul computer, prima di
  andare online si sostituisce o si autorizza. Lo dice la conferma di push,
  pubblicazione e deploy (`draftImagesNote`); la toglie solo il clic della
  persona (`clear`).
- Origine, autore e licenza stanno in `.brainiac/images.json`, scritto solo
  dallo strumento: un agente non può dire libera una foto che non lo è. Se non
  si scrive, le foto non restano.
- Si salva solo ciò che si decodifica davvero, riscritto senza dati nascosti
  (GPS compreso). Niente SVG: può portare codice.
- Solo indirizzi pubblici, a ogni rimando (`refusePrivate`).

## Dove sta cosa

| Pezzo | File |
|---|---|
| Wikimedia Commons e Openverse | `image_sources.dart` |
| Le immagini di una pagina | `page_images.dart` |
| Controllo e riduzione (1920 px) | `image_prepare.dart` |
| Origine e bozze | `image_credits.dart` |
| Immagini nominate nelle pagine | `image_refs.dart` |
| Rete | `io/web_image_fetch.dart` |
| Azioni dello strumento | `images_tool.dart`, `_images` in `agent_tool_executor.dart` |

- Openverse senza account dà 10 ricerche al giorno: viene dopo Commons, che a
  volte risponde «occupato» con esito 200 (`commonsFailed`).

## Sistemi

- Dart puro, uguale su Linux, macOS e Windows; nel registro i percorsi hanno
  sempre `/`.

## Prove

- `test/core/web_images/`, `test/features/ai_assistant/images_tool_test.dart`.
- Dal vivo, con la rete: `WEB_IMAGES_LIVE=1 flutter test
  test/live/web_images_live_check_test.dart`.

## Perché

- `docs/superpowers/specs/2026-12-26-web-images-design.md`.
