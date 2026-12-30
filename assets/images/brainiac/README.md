# Brainiac («lei»)

Pose di Brainiac, la figura del logo sveglia: il volto del Core
(`lib/core/widgets/brainiac/`).

- `idle_corti`, `saluto_corti`: quando appare o aspetta, capelli corti
  (taglio cosmico viola). `pensiero_capelli`, `divina_capelli`: quando
  lavora, la nuvola dei capelli lunghi. Vale in chat libera e dentro un
  progetto (scelta dell'utente, 2026-12-19; la versione calva non c'è più).
  Quale immagine per quale posa lo dice `brainiacLookOf`.
  Render Cycles del suo rig 3D (24 ossa, corpo a gradiente arancio →
  lampone del logo), vista frontale ortografica, fondo trasparente,
  237 × 560 px, tutte sullo stesso riquadro.
- `riposo`: il logo rifatto in 3D (lei rannicchiata sotto il cervello),
  420 × 279 px.

Fatte in Blender (bpy 5.0.1) dai modelli dell'autore del progetto, senza
servizi esterni. Capelli corti: la nuvola del rig stretta verso la testa
(centro (0, −0,005, 1,585), raggio 0,122, fattore 0,18). Per rifarle: posa
le ossa del rig, rendi a 600 × 900 con `film_transparent`, ritaglia
(127, 48, 473, 866), riduci a 237 × 560, WebP qualità 90.
- `cervello`: il logo 3D v3 senza orbita, 320 × 320 px: il Core chiuso nella
  sua finestra su macOS e Windows (`lib/features/companion/window/`). È lo
  stesso `core-brain.png` dell'estensione GNOME.
