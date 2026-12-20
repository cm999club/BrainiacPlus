# Agente primo prototipo

_Conversazione d'esempio · modalità **Agente** · progetto Rete7_

**Tu:** Fammi un prototipo: un campo, due squadre da 7 pallini, la palla che rimbalza sui bordi.

> - `strumento` read_file pubspec.yaml → progetto Dart, nessun motore di gioco.
> - `strumento` ask → «Vuoi usare Flame o disegno a mano con CustomPainter?» · scelta: Flame
> - `conferma` Aggiungere la dipendenza flame (MIT, publisher verificato)? → Sì
> - `strumento` write_file lib/game/field.dart, lib/game/ball.dart, lib/game/team.dart
> - `strumento` run flutter test → 4 test verdi

**BrainiacPlus:** Fatto. Il campo è 70×50 unità, le squadre partono in 3-2-1 + portiere, la palla perde il 2 % di velocità a ogni rimbalzo. Ho scritto 4 test sui rimbalzi. Prossimo passo del piano: il portiere che segue la palla.
