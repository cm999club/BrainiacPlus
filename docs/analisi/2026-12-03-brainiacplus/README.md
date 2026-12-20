# Analisi completa di BrainiacPlus (3 dicembre 2026)

[`BrainiacPlus_analisi_completa.pptx`](BrainiacPlus_analisi_completa.pptx):
38 slide in stile Neon cosmico con schede di vetro, in sette tappe (il
cervello, tool e integrazioni, pagella dell'implementazione, architettura
con RAM e GPU per sistema, mercato e domanda, dataset e Unsloth, la rotta).
Ogni tappa si apre con una slide animata: le animazioni si vedono in
modalità presentazione.

Fotografia del 3/12/2026 (main `ffcabf2e`): conteggi con git e grep, test Go
eseguiti nel cloud. Le fonti di mercato sono nell'ultima slide; posizioni dei
concorrenti e modello di prezzo sono giudizi, non misure.

## Ricostruirla

In una cartella di lavoro fuori dal repository:

```bash
cp sorgente/* . && cp ../../../linux/assets/icon.png logo.png
npm install pptxgenjs react-icons react react-dom sharp
python3 bg.py                       # sfondi e sfera di vetro
node build.js                       # raw.pptx
python3 anim.py raw.pptx deck.pptx  # transizioni p14 e animazioni d'ingresso
node <skill pptx>/scripts/apply_theme.js deck.pptx theme.json
```

`anim.py` anima le forme che si chiamano `anim_orb`, `anim_logo`,
`anim_num`, `anim_title`, `anim_sub`.
