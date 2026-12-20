# Telefono M4 — uno sguardo alla macchina (2026-11-21)

Riferimento: `docs/superpowers/specs/2026-10-25-mobile-roadmap-design.md`, tappa M4.

## Cosa chiede M4

Lo stato della postazione in una schermata: CPU/RAM/GPU, coda agenti, modello
caricato, velocità. Sola lettura.

## Cosa c'è già sul ramo di partenza (`origin/main` 8ebfac29)

- CPU, memoria, disco e coda agenti in Home (`status.get`), e anelli in Macchina.
- Servizi (motore principale e riserva, su/giù).
- Nessun dato del motore: modello e velocità non arrivano al telefono.

## Cosa aggiunge questo giro

1. `status.get` riceve un blocco `engine`: `busy`, `model` (il modello della
   chiamata in corso o dell'ultima finita), `tokensPerSecond` (un decimale).
   Letto da `inferenceActivityProvider`. Mai l'indirizzo del server.
2. La Home mostra una card «Motore»: «Elabora adesso · <modello> · N token/s»
   oppure «Fermo · …».
3. Swift legge il blocco `engine` (`PhoneEngineItem`), fixture `session_status`
   estesa, letta da Dart e Swift.

## Fuori da questo giro (e perché)

- GPU nell'anello: la scheda grafica non ha lettura nello stato (serve una
  sonda nuova). Resta «—».
- Modello caricato anche a motore fermo: la misura conosce solo le chiamate
  avvenute. Resta vuoto a motore spento.
- Coda agenti già in Home: nessun cambio.

## Gate

`dart format`, `flutter analyze`, test di `phone_status_test`,
`phone/home`, `phone_protocol_fixtures_test`, `swift test`, poi suite
completa a basso carico.
