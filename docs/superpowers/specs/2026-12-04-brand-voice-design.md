# Voce del brand nell'app (Bram + voce locale)

Data: 2026-12-04 · Decisione dell'utente: «Bram fisso + voce locale simile».

## Perché due voci

- **Bram** è la voce della campagna «Il cervello è tuo» (ElevenLabs, preset
  della libreria, generato tramite Higgsfield). Non può girare in locale: ogni
  frase dal vivo andrebbe al cloud di ElevenLabs, contro la promessa del
  prodotto, e i termini di ElevenLabs vietano di usarne l'audio per clonarla o
  addestrare altri modelli. Quindi Bram entra nell'app **solo come audio
  registrato** per frasi fisse.
- Le **risposte dal vivo** restano a piper (`VoiceOutputService`, tutto in
  locale). Si aggiunge una voce piper nuova, «nuvola», con lo stesso carattere
  di Bram (maschile, calda, rilassata, un po' sorniona) ma **non** una sua
  copia: la si progetta da una descrizione scritta con Qwen3-TTS VoiceDesign
  (Apache 2.0) e la si addestra come voce piper.

## Fase 1 · Frasi fisse con Bram (questa PR)

- File in `assets/audio/brand_voice/it/<chiave>.wav` (mono, 22 kHz, 16 bit:
  ~1,1 MB in tutto), uno per frase. WAV e non Opus perché `aplay`, l'ultimo
  riproduttore di riserva, legge solo WAV. Testi e chiavi in un registro solo, `brand_voice_lines.dart`.
- `BrandVoicePlayer` (`lib/core/services/brand_voice_player.dart`): copia
  l'asset in un file temporaneo e lo suona col riproduttore che usa già piper
  (`pw-play` / `paplay` / `aplay`). Una frase per volta; tace se il Core sta
  parlando. Nessuna dipendenza nuova.
- Dove parla: un passo del wizard iniziale ciascuno (benvenuto, cervello, voce,
  telefono, postazione) e «Fatto. Ti faccio vedere casa.» all'ingresso in
  plancia (non con «Salta», che zittisce). La prima frase aspetta le
  impostazioni salvate (`ExtendedSettingsController.ready`). Sotto
  `flutter test` il riproduttore non trova nessun programma: tace. Interruttore in testata al
  wizard e in Impostazioni → Voce («Voce di benvenuto»), acceso di default,
  salvato in `ExtendedAppSettings.brandVoiceEnabled`.
- Lingue: solo italiano per ora. Nelle altre lingue l'app non suona niente.

Licenza: audio generato con un piano Higgsfield a pagamento; da verificare
nei termini di Higgsfield/ElevenLabs prima della beta pubblica.

## Fase 2 · Voce locale «nuvola» per piper

1. 3 voci progettate con Qwen3-TTS VoiceDesign, la persona sceglie.
2. Dataset: ~1500 frasi italiane lette dalla voce scelta (clonazione Qwen3-TTS
   Base dal campione scelto, per tenerla identica).
3. Fine-tuning piper (checkpoint `it_IT-paola-medium` o uno medium inglese) →
   `it_IT-nuvola-medium.onnx` + `.json`.
4. L'app la mette prima nei `voiceCandidates`; in Impostazioni → Voce si
   sceglie fra nuvola e paola.

I passi 2 e 3 sono lunghi e chiedono la GPU: girano dove dice la memoria del
progetto per i lavori lunghi.
