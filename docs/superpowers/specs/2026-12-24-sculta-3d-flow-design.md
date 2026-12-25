# Il flusso 3D: Sculta per la forma, Blender per il resto

Data: 2026-12-24 · Richiesta dell'utente: Sculta come flusso principale di
tutti i progetti 3D, per modellare più in fretta, e poi texture, resa,
animazione ed effetti. Segue `2026-12-07-blender-sculta-mcp-design.md`, che ha
portato i due server MCP.

## Cosa fa Sculta e cosa no (0.5.0, provata)

| | Sculta 0.5.0 | Blender |
|---|---|---|
| Forma, booleane, smussi, copie | sì, da un file di testo | non serve più |
| Controllo della forma | sì: rifiuta le superfici che si incrociano, dice la riga | no |
| Materiali PBR | colore e parametri, per nome | ricette complete, rumore, rilievo |
| Texture a immagine o procedurali | no | sì |
| Animazione, effetti, camera | no | sì |
| Resa realistica | no: solo un'anteprima da studio | Cycles |

Quindi non sostituisce Blender: gli toglie la modellazione. Il passaggio fra i
due è un `.glb`, e il **nome del materiale** dato in Sculta sceglie la ricetta
in Blender.

## Scelte

- **Una ricetta, `creative.3d`**, nel progetto creativo: si crea da Ctrl+N e
  dalla chat. Dal telefono no: lì solo ricette senza programmi da avere.
- **Un comando solo**, `node flusso3d.mjs`, uguale sui tre sistemi: trova
  Blender dove ogni sistema lo mette, monta l'MP4 con Blender stesso (ffmpeg
  non serve), riprende una resa interrotta e non mescola fotogrammi di versioni
  diverse.
- **Blender non è un requisito della creazione**: il progetto nasce e si
  modella senza. Quando serve, il comando dice dove prenderlo. Dalla 4.2 in su.
- **Le dieci impostazioni di resa** dell'utente (rumore, normal, ruvidità,
  occlusione, ombra morbida, subsurface, riflesso planare, caustiche,
  controluce, nebbia) stanno in `IMPOSTAZIONI`, ognuna accesa o spenta col
  perché, e finiscono in `exports/scheda-resa.json`.
- **Anche i video partono da qui** (scelta dell'utente, 2026-12-25, dopo un
  film di 23 secondi reso così): `creative.video` ha gli stessi file e gli
  stessi comandi, più le app per montaggio e audio. Non chiede Node alla
  creazione, così si crea anche dal telefono e un girato non ne ha bisogno.
- **`STACCHI`** spegne il mosso attorno a un cambio di inquadratura: in quel
  film i due fotogrammi dello stacco erano venuti strisciati.
- **La grafica integrata resta fuori** quando c'è una scheda video vera.
- **La versione di Sculta sta in un posto**, `scultaPackage`: la leggono la
  ricetta, il modello MCP e la libreria MCP.
- **Licenza**: Sculta è GPL-3.0-or-later. Solo programma esterno via `npx`; i
  file del progetto sono nostri.

## Sistemi

- Linux: creazione, modello, prova e montaggio provati, con Blender 4.2.23 e
  5.3.1, sul processore.
- macOS e Windows: creazione e modello provati dai workflow
  (`test/macos/`, `test/windows/`); la resa lì non è provata.
- Schede video (HIP, OptiX, CUDA, Metal, oneAPI): scritte, non provate.

## Fuori da qui

Hullyeah (retopologia, UV), BoneDry (scheletri) e Jolteon (resa) dello stesso
autore: letti, non provati.
