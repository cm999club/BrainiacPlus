# Guida: `lib/features/devices/` — i telefoni, visti dal PC

Il lato **computer** del collegamento coi telefoni: invitare e collegare un
telefono, il pannello dei dispositivi, il punto d'incontro «Fuori casa», il
selettore PC/telefono e l'API che risponde alle sessioni dati del telefono.
Il lato **telefono** (app Android) sta in `lib/features/phone/`; il trasporto
(TLS, inviti, token, relay, P2P) sta in `lib/core/services/device_link/`.

Porte, protocollo, limiti e scelte dell'utente sono in
`.claude/rules/telefoni.md`. Qui: dove sta cosa.

## Come stanno insieme i pezzi

```
telefono (features/phone) ──TLS :9465──► core/services/device_link (DeviceLinkServer)
                                             │  handshake «session»
                                             ▼
                          phone_api/phone_session_api.dart (PhoneSessionApi)
                          ├─ legge: stato, progetti, Hub, thread, attività
                          ├─ scrive: phone_chat_actions.dart (passa da ChatScopeGate)
                          └─ spinge eventi: phone_event_bridge.dart
```

- Ogni richiesta del telefono è un metodo JSON (`project.overview`,
  `threads.list`, `chat.send`…); li instrada `routePhoneRequest` (`providers/device_link_providers.dart`), gli errori
  hanno i codici di `PhoneApiError` (`badProject`, `badSession`, `badText`,
  `unknownMethod`, `busy`).
- Il telefono **non** scrive mai direttamente: crea chat e messaggi attraverso
  gli stessi controller della chat del PC. In Agente lavora solo con
  `LinkedDevice.canRunAgent`.
- `phone_api/` è quasi tutto Dart puro: riceve lo stato già letto dal PC e
  restituisce il JSON del protocollo. Nessun percorso assoluto esce.

## Da dove entrare

| Vuoi… | Comincia da |
|---|---|
| Aggiungere un metodo che il telefono può chiamare | `routePhoneRequest` in `providers/device_link_providers.dart` (instradamento) e `phone_api/phone_session_api.dart` (errori), poi un file accanto se è un'area nuova; il client sta in `features/phone/` |
| Cambiare cosa il telefono vede di un progetto | `phone_api/phone_project_hub.dart` |
| Cambiare cosa può fare il telefono sulla chat | `phone_api/phone_chat_actions.dart`, `phone_api/phone_interactions.dart` |
| Cambiare il foglio «Collega un telefono» | `widgets/link_device_sheet.dart`, stato in `providers/device_link_providers.dart` |
| Cambiare «Fuori casa» | `widgets/relay_card.dart`, `providers/relay_providers.dart`; il Worker sta in `relay/` alla radice |
| Cambiare «Usa il tuo Cloudflare» | `widgets/relay_own_cloudflare.dart`, `relay_worker_kit.dart`; la guida è `relay/README.md` |
| Cambiare dove lavora l'agente (PC o telefono) | `target/device_target.dart`, `widgets/device_target_selector.dart` |

## Mappa dei file

### `phone_api/` — le risposte al telefono
- `phone_session_api.dart` — `PhoneSessionApi`: i metodi in lettura e il vocabolario degli errori.
- `phone_chat_actions.dart` — aprire una chat e scriverci, sopra i controller della chat del PC.
- `phone_event_bridge.dart` — gli eventi spinti al telefono (chat in primo piano, cambi).
- `phone_interactions.dart` — domande e approvazioni in attesa: le domande si rispondono, le approvazioni no.
- `phone_boxes.dart` — i box di una risposta già letti (Google, WhatsApp, database, web, GitHub) per l'app di iPhone e iPad, che non ha i lettori del computer.
- `phone_agent_access.dart` — il permesso chiesto dal telefono: la domanda sullo schermo del computer e il passaggio ad Agente (`agent.access`, `agent.access.ask`, `agent.mode`).
- `phone_status.dart` — la Home del telefono: Core, agenti, servizi, errori recenti.
- `phone_project_hub.dart` — l'«Hub del progetto»: riepilogo, file in sola lettura, anteprime.
- `phone_brand.dart` — la pagina «Brand»: identità e file del brand, immagini in miniatura, le modifiche campo per campo (`project.brand`, `.image`, `.set`).
- `phone_browser.dart` — la pagina del browser che l'agente ha passato alla persona: foto, tocchi, testo (`browser.view`, `browser.input`).
- `phone_models.dart` — i modelli AI del computer: elenco, scaricare, caricare, eliminare, motori accesi e spenti (`models.*`, `engine.*`).
- `phone_threads.dart` — i thread di un progetto (`threads.list|get|message|resolve`).
- `phone_project_create.dart` — la galleria per il telefono e la richiesta di creare un progetto, letta e controllata.
- `phone_project_creations.dart` — la creazione in corso, una per volta: chi crea davvero e a che punto è.
- `phone_project_engine.dart` — il motore del progetto, in sola lettura e senza chiavi.
- `automation_rows.dart` — le righe di «Attività» con lo stato derivato del PC.
- `machine_figures.dart` — i numeri di una parte della macchina per i grafici del telefono.

### `providers/`
- `device_link_providers.dart` — inviti, identità TLS, porta, dispositivi collegati, orologio iniettabile e `routePhoneRequest`, che smista le richieste del telefono.
- `relay_providers.dart` — stanza e chiave sul punto d'incontro (`~/.brainiac/device_link/relay.json`) e lo stato del ponte.
- `phone_screen_providers.dart` — lo schermo del telefono nelle impostazioni («Dal vivo»: ogni quanto chiederlo, quanto aspettare).
- `local_name_provider.dart` — il nome `<nome>.local` per il QR, se c'è Avahi.
- `ios_toolchain_provider.dart` — cosa serve per installare BrainiacMic sull'iPhone (xtool, SDK).

### `target/`
- `device_target.dart` — il bersaglio unico e condiviso: dove lavorano gli strumenti dell'agente.

### `widgets/`
- `link_device_sheet.dart` — il foglio «Collega un telefono», per piattaforma.
- `linked_devices_panel.dart` — il pannello dei dispositivi, con «visto 5 min fa» e `canRunAgent`.
- `allow_agent_dialog.dart` — «Può far lavorare l'agente»: la conferma, dal pannello o quando lo chiede il telefono.
- `device_target_selector.dart` — il selettore PC/telefono della testata e della chat.
- `relay_card.dart` — «Fuori casa».
- `relay_own_cloudflare.dart` — «Usa il tuo Cloudflare (gratis)» dentro «Fuori casa»: i passi, «Apri Cloudflare», «Prepara la cartella», «Copia i comandi».
- `tailnet_health_note.dart` — quello che l'app sa della tailnet e non direbbe da sola.
- `phone_get_app_card.dart` — dove prendere l'app per il telefono.
- `phone_screen_preview.dart` — l'anteprima dello schermo del telefono.
- `phone_facts.dart` — i dettagli di un telefono collegato: modello, sistema, schermo, file, da quando è collegato.

### Alla radice
- `relay_worker_kit.dart` — i file del Worker (asset `relay/…`) scritti in `~/brainiac-relay` per pubblicarlo sul proprio Cloudflare, e i comandi da incollare.
- `store_links.dart` — i link dei negozi che entrano nei QR solo quando sono pubblici.

## Test

- `test/features/devices/` (stessa struttura).
- Il protocollo vive nelle fixture JSON di `mobile/brainiacplus_ios/Tests/BrainiacLinkTests/Fixtures/`, lette dai test Dart e Swift.
- Dal telefono non c'è nessuna via verso la plancia: guardia in `test/features/phone/phone_shell_test.dart`.

## Per approfondire

- `docs/superpowers/specs/2026-10-25-device-link-v2-design.md` — inviti e token
- `docs/superpowers/specs/2026-10-25-device-link-tls-design.md` — TLS e pinning
- `docs/superpowers/specs/2026-10-26-phone-projects-chats-design.md` — sessioni dati
- `docs/superpowers/specs/2026-11-05-device-target-design.md` — il selettore PC/telefono
- `docs/superpowers/specs/2026-12-08-device-relay-cloudflare-design.md` — «Fuori casa» e strada diretta
