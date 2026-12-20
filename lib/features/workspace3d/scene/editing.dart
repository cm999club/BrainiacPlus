/// La geometria della modifica a mano, in Dart puro: la griglia, i passi
/// della rotazione, un posto libero per un oggetto nuovo (o per un gruppo
/// di oggetti, tutti insieme), i posti dell'ufficio, e la compattazione
/// dello strato della persona.
library;

import 'dart:math' as math;

import '../math/vec3.dart';
import '../office/workstation_parts.dart' show kWorkstationSize;
import 'base_room.dart';
import 'components.dart';
import 'entity.dart';
import 'scene_ops.dart';

/// Il passo della griglia della stanza, in metri.
const double kGridStep = 0.25;

/// Il passo della rotazione: 15°.
const double kRotStep = math.pi / 12;

/// Il passo della scala.
const double kScaleStep = 0.05;

/// [v] sul multiplo di [step] più vicino. Il risultato non porta con sé gli
/// errori di arrotondamento dei passi precedenti (0,1 + 0,2 resta 0,3).
double snap(double v, [double step = kGridStep]) {
  final n = (v / step).roundToDouble();
  // Arrotonda a 6 decimali: niente 0.30000000000000004 nei file.
  return ((n * step) * 1e6).roundToDouble() / 1e6;
}

/// [p] spostato e girato sui passi della stanza. Solo quello che cambia va
/// sul passo: un modello appoggiato a terra a 0,15 m resta lì finché non lo
/// si alza. La rotazione resta fra -π e π, la scala mai sotto il passo.
Placement movedBy(
  Placement p, {
  double dx = 0,
  double dy = 0,
  double dz = 0,
  double dRot = 0,
  double scaleBy = 1,
}) {
  double axis(double v, double d) => d == 0 ? v : snap(v + d);
  var rot = p.rotY;
  if (dRot != 0) {
    rot = snap(rot + dRot, kRotStep);
    if (rot > math.pi + 1e-9) rot -= 2 * math.pi;
    if (rot < -math.pi - 1e-9) rot += 2 * math.pi;
    rot = snap(rot, 1e-6);
  }
  return Placement(
    pos: Vec3(axis(p.pos.x, dx), axis(p.pos.y, dy), axis(p.pos.z, dz)),
    rotY: rot,
    scale: scaleBy == 1 ? p.scale : _scaled(p.scale, scaleBy),
  );
}

/// [scale] per [by], sul passo: almeno un passo nella direzione chiesta,
/// così a scale piccole (0,15 × 1,1 = 0,165 → 0,15) il bottone non resta
/// fermo. Mai sotto il passo.
double _scaled(double scale, double by) {
  var next = snap(scale * by, kScaleStep);
  if (by > 1 && next <= scale) next = snap(scale + kScaleStep, kScaleStep);
  if (by < 1 && next >= scale) next = snap(scale - kScaleStep, kScaleStep);
  return math.max(kScaleStep, next);
}

/// Un passo sul pavimento secondo la camera: [right] verso la destra dello
/// schermo, [forward] verso chi guarda (positivi) o il contrario
/// (negativi). [yaw] è quello della camera, portato al quarto di giro più
/// vicino: il passo resta sempre su un asse della griglia, ed è quello più
/// vicino a ciò che si vede. Dal davanti (yaw 0) destra è +x, avanti +z.
({double dx, double dz}) floorStep({
  int right = 0,
  int forward = 0,
  required double yaw,
}) {
  // Destra sul pavimento è (cos a, −sin a), verso chi guarda (sin a,
  // cos a): coi quarti di giro, solo 0 e ±1, senza i decimali di π.
  final quarter = ((yaw / (math.pi / 2)).round() % 4 + 4) % 4;
  final (rx, rz, fx, fz) = switch (quarter) {
    0 => (1, 0, 0, 1),
    1 => (0, -1, 1, 0),
    2 => (-1, 0, 0, -1),
    _ => (0, 1, -1, 0),
  };
  final ix = right * rx + forward * fx;
  final iz = right * rz + forward * fz;
  // Interi per il passo: niente −0,0 nei file.
  return (
    dx: ix == 0 ? 0.0 : ix * kGridStep,
    dz: iz == 0 ? 0.0 : iz * kGridStep,
  );
}

/// Il numero di una copia in fondo a un id (`cubo-3` → 3): da 2 a 999,
/// come li dà [freshId]. Un numero più lungo (`modello-2024`) è del nome.
final _copySuffix = RegExp(r'^(.+)-([2-9]|[1-9][0-9]{1,2})$');

/// Il nome di un oggetto che [freshId] ha messo su [id] invece che su
/// [baseId]: «Cubo», `cubo`, `cubo-3` → «Cubo 3». Con lo stesso id il nome
/// non cambia; senza nome resta senza (si vede l'id). Mai oltre gli 80
/// caratteri del validatore.
String nameForId(String name, String baseId, String id) {
  if (id == baseId || name.isEmpty || !id.startsWith('$baseId-')) return name;
  final n = id.substring(baseId.length + 1);
  if (int.tryParse(n) == null) return name;
  final suffix = ' $n';
  return '${_cut(name, kNameMax - suffix.length).trimRight()}$suffix';
}

/// L'id da cui parte una copia: `cubo-3` → `cubo`, così la copia della
/// copia è `cubo-4` e non `cubo-3-2`.
String copyBaseOf(String id) => _copySuffix.firstMatch(id)?.group(1) ?? id;

/// Il nome da cui parte una copia di [e]: «Cubo 2» di `cubo-2` → «Cubo»
/// (la copia diventa «Cubo 3»). Il numero si toglie solo se è quello del
/// suo id: «Fila 2» di `fila` resta «Fila 2».
String copyNameOf(SceneEntity e) {
  final m = _copySuffix.firstMatch(e.id);
  if (m == null) return e.name;
  final suffix = ' ${m.group(2)}';
  if (!e.name.endsWith(suffix) || e.name.length == suffix.length) {
    return e.name;
  }
  return e.name.substring(0, e.name.length - suffix.length).trimRight();
}

/// Quanto può essere lungo un nome: lo stesso limite del validatore.
const int kNameMax = 80;

final _controls = RegExp(r'[\u0000-\u001F\u007F-\u009F  ]');

/// Un nome scritto dalla persona, pulito: senza caratteri di controllo (a
/// capo e tabulazioni comprese), senza spazi ai lati, al massimo
/// [kNameMax] caratteri. Vuoto → null.
String? cleanName(String raw) {
  final clean = _cut(raw.replaceAll(_controls, '').trim(), kNameMax).trim();
  return clean.isEmpty ? null : clean;
}

/// [s] al massimo lungo [max] unità, senza spezzare un carattere in due
/// (un'emoji sono due unità).
String _cut(String s, int max) {
  if (s.length <= max) return s;
  final out = StringBuffer();
  for (final r in s.runes) {
    final c = String.fromCharCode(r);
    if (out.length + c.length > max) break;
    out.write(c);
  }
  return out.toString();
}

/// Un id libero che comincia con [base]: `cubo`, poi `cubo-2`, `cubo-3`…
/// [base] è già un id valido (minuscole, cifre, trattini).
String freshId(String base, Iterable<String> taken) {
  final used = taken.toSet();
  if (!used.contains(base)) return base;
  for (var n = 2; ; n++) {
    final id = '$base-$n';
    if (!used.contains(id)) return id;
  }
}

/// Il primo posto della griglia dove [fits] dice di sì, partendo da
/// [start] e allargandosi a cerchi: altezza, rotazione e scala restano
/// quelle di [start]. Null se la stanza è piena.
Placement? freeSpot(Placement start, bool Function(Placement) fits) {
  if (fits(start)) return start;
  final limit = kRoomHalf - kGridStep;
  final candidates = <Vec3>[
    for (var x = -limit; x <= limit + 1e-9; x += 2 * kGridStep)
      for (var z = -limit; z <= limit + 1e-9; z += 2 * kGridStep)
        Vec3(snap(x), start.pos.y, snap(z)),
  ];
  double d(Vec3 v) {
    final dx = v.x - start.pos.x, dz = v.z - start.pos.z;
    return dx * dx + dz * dz;
  }

  // A parità di distanza, prima x e poi z: lo stesso risultato ogni volta.
  candidates.sort((a, b) {
    final c = d(a).compareTo(d(b));
    if (c != 0) return c;
    final cx = a.x.compareTo(b.x);
    return cx != 0 ? cx : a.z.compareTo(b.z);
  });
  for (final pos in candidates) {
    final p = Placement(pos: pos, rotY: start.rotY, scale: start.scale);
    if (fits(p)) return p;
  }
  return null;
}

/// Oltre questa distanza dal centro della stanza (in metri) il centro di
/// un gruppo non si cerca di riportarlo dentro: lo fa solo un file scritto
/// a mano, e i passi della ricerca uscirebbero dagli interi.
const double kMaxGroupCentre = 1e6;

/// Lo spostamento sul pavimento per cui [fits] dice di sì, lo stesso per
/// tutti gli oggetti che partono da [starts]: zero se stanno già bene,
/// altrimenti il giro a cerchi di [freeSpot] attorno al loro centro, a
/// passi di mezzo metro (multipli di [kGridStep], così le distanze fra
/// loro non cambiano e chi era sulla griglia ci resta). Il centro del
/// gruppo spostato resta nella stanza. Null se non c'è posto, o senza
/// oggetti, o con un centro lontanissimo o non finito (posizioni di un
/// file scritto a mano: lì il perché lo dice il validatore).
Vec3? groupSpot(List<Placement> starts, bool Function(Vec3 delta) fits) {
  if (starts.isEmpty) return null;
  if (fits(Vec3.zero)) return Vec3.zero;
  var cx = 0.0, cz = 0.0;
  for (final p in starts) {
    cx += p.pos.x;
    cz += p.pos.z;
  }
  cx /= starts.length;
  cz /= starts.length;
  // 1e308 + 1e308 è infinito, e `ceil()` di infinito lancia: un centro così
  // non si porta nella stanza, si rifiuta.
  // (Un NaN fallisce anche il confronto: `!(x <= max)` lo prende.)
  if (!(cx.abs() <= kMaxGroupCentre) || !(cz.abs() <= kMaxGroupCentre)) {
    return null;
  }
  const step = 2 * kGridStep;
  const limit = kRoomHalf - kGridStep;
  List<double> along(double c) => [
    for (
      var i = ((-limit - c) / step).ceil();
      i <= ((limit - c) / step).floor();
      i++
    )
      snap(i * step),
  ];
  final candidates = <Vec3>[
    for (final dx in along(cx))
      for (final dz in along(cz))
        if (dx != 0 || dz != 0) Vec3(dx, 0, dz),
  ];
  // A parità di distanza, prima x e poi z: lo stesso risultato ogni volta.
  candidates.sort((a, b) {
    final c = (a.x * a.x + a.z * a.z).compareTo(b.x * b.x + b.z * b.z);
    if (c != 0) return c;
    final cx = a.x.compareTo(b.x);
    return cx != 0 ? cx : a.z.compareTo(b.z);
  });
  for (final d in candidates) {
    if (fits(d)) return d;
  }
  return null;
}

/// I posti dell'ufficio, sulla pianta: due cerchi attorno al Core, quello
/// interno a 2 m sugli assi, quello esterno a 3,25 m (sulle diagonali
/// 2,25 m per asse, sulla griglia). L'ordine segue quello che si vede
/// dalla camera di partenza: prima i lati e gli angoli, che il Core non
/// copre e che non coprono il Core (i primi otto, il primo — il
/// generalista — accanto al Core); poi il centro davanti, che copre un
/// po' del Core; per ultimi i due dritti dietro, che il Core nasconde
/// (il primo di «Disponi l'ufficio…» lì restava invisibile, scelta di
/// Claude su delega, 2026-11-12). Dodici in tutto, quante le postazioni
/// della stanza: con l'ingombro delle postazioni ruotate nessuna coppia
/// si compenetra.
const List<(double, double)> _officeSpots = [
  (2, 0),
  (-2, 0),
  (2.25, -2.25),
  (-2.25, -2.25),
  (3.25, 0),
  (-3.25, 0),
  (2.25, 2.25),
  (-2.25, 2.25),
  (0, 3.25),
  (0, 2),
  (0, -3.25),
  (0, -2),
];

/// I primi [n] posti dell'ufficio (al più dodici), ognuno girato verso il
/// Core: il davanti della postazione (+z, dove guarda l'agente) punta al
/// centro della stanza. Appoggiati a terra.
List<Placement> officeSeats(int n) => [
  for (final (x, z) in _officeSpots.take(math.max(0, n)))
    Placement(
      pos: Vec3(x, kWorkstationSize.y / 2, z),
      // −x, −z verso il Core: l'angolo che gira +z lì.
      rotY: math.atan2(-x, -z),
    ),
];

/// [ops] più corte e con la stessa stanza risolta. La coda sono le ultime
/// [keepTail] modifiche, ma mai più di [keepTailFlat] contate una per una
/// (i figli di un lotto contano tutti, come per il tetto dello strato):
/// una coda fatta di lotti grandi altrimenti non si accorcerebbe mai, e
/// oltre il tetto ogni modifica, anche togliere, si rifiuterebbe. Nella
/// parte vecchia (tutto il resto) sparisce:
/// - ogni modifica di un oggetto che più avanti, sempre nella parte
///   vecchia, viene aggiunto di nuovo (`AddEntity` lo rimpiazza tutto);
/// - un `SetComponent` quando un altro dello stesso oggetto e tipo arriva
///   più avanti nella parte vecchia (quello dopo vince comunque).
/// - un `RenameEntity` quando un altro dello stesso oggetto arriva più
///   avanti nella parte vecchia (anche lì vince il nome dopo).
/// Si guarda solo dentro la parte vecchia: così la parte vecchia
/// compattata dà da sola la stessa stanza di prima, e annullare le
/// modifiche della coda una per una ripassa per gli stessi stati di sempre. Nella
/// parte vecchia un lotto si apre prima delle regole (non si annulla più
/// in un passo, ma non si annulla nemmeno più); nella coda resta intero.
List<SceneOp> compactOps(
  List<SceneOp> ops, {
  int keepTail = 200,
  int keepTailFlat = 1000,
}) {
  // Da dietro: quante modifiche intere stanno nella coda.
  var tail = 0;
  var flat = 0;
  while (tail < ops.length && tail < keepTail) {
    final n = flatCount([ops[ops.length - 1 - tail]]);
    if (flat + n > keepTailFlat) break;
    flat += n;
    tail++;
  }
  if (tail >= ops.length) return ops;
  final cut = ops.length - tail;
  final old = flatOps(ops.sublist(0, cut)).toList();
  final readded = <String>{};
  final setLater = <String>{};
  final renamedLater = <String>{};
  final kept = <SceneOp>[];
  // Da dietro in avanti: si sa sempre cosa arriva dopo.
  for (var i = old.length - 1; i >= 0; i--) {
    final op = old[i];
    if (readded.contains(op.entityId)) continue;
    if (op is SetComponent) {
      final key = '${op.entityId}\u0000${op.component.kind}';
      if (setLater.contains(key)) continue;
      setLater.add(key);
    }
    if (op is RenameEntity && !renamedLater.add(op.entityId)) continue;
    if (op is AddEntity) readded.add(op.entityId);
    kept.add(op);
  }
  return [...kept.reversed, ...ops.sublist(cut)];
}
