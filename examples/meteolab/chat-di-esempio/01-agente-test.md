# Agente test

_Conversazione d'esempio · modalità **Agente** · progetto MeteoLab_

**Tu:** Aggiungi i test per media_mobile e falli passare.

> - `strumento` write_file tests/test_analisi.py
> - `strumento` run pytest → 1 fallito: min_periods mancante
> - `strumento` edit_file meteolab/analisi.py
> - `strumento` run pytest → 3 verdi

**BrainiacPlus:** Tre test verdi. Il primo giro falliva sui primi giorni della serie: ora la media parte dal primo valore invece di dare NaN.
