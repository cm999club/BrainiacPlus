/// L'unico controllo della stanza: lo stesso per le modifiche della
/// persona, per le proposte dell'agente e per ogni file letto dal disco.
///
/// Deterministico e in Dart puro. È il confine di sicurezza: la grammatica
/// del modello aiuta, ma quello che entra nella stanza passa da qui. Gli
/// errori sono frasi in italiano che il modello può leggere e correggere.
library;

import 'wall_panels.dart';
import 'dart:math' as math;

import '../../ai_assistant/models/agent_ref.dart';
import '../math/vec3.dart';
import '../office/body_spec.dart';
import '../office/workstation_parts.dart';
import 'base_room.dart';
import 'components.dart';
import 'editing.dart' show cleanName, kNameMax;
import 'entity.dart';
import 'layers.dart';
import 'scene_ops.dart';

/// Cosa sa fare chi disegna: decide alcune regole.
class RendererCaps {
  /// Con uno z-buffer due oggetti possono compenetrarsi; senza, il disegno
  /// li ordina per distanza e una compenetrazione si vedrebbe sbagliata.
  final bool depthBuffer;

  /// Sa disegnare i modelli 3D della libreria.
  final bool meshes;

  const RendererCaps({required this.depthBuffer, required this.meshes});
}

/// Il disegno su Canvas di oggi (R1): i modelli della libreria sì, la
/// profondità per pixel no.
const kCanvasCaps = RendererCaps(depthBuffer: false, meshes: true);

/// Quello che il validatore sa di un modello della libreria: le misure del
/// file (in metri, scala 1) e quanti triangoli disegna.
class AssetShape {
  final Vec3 size;
  final int triangles;

  const AssetShape(this.size, this.triangles);
}

class SceneBudgets {
  final int entities;
  final int panels;
  final int opsPerProposal;

  /// I triangoli dei modelli in tutta la stanza: su Canvas ogni triangolo
  /// si ordina e si disegna a ogni fotogramma della camera.
  final int meshTriangles;

  /// Le postazioni dell'ufficio, dentro gli [entities].
  final int workstations;

  /// Gli oggetti con un valore vivo (`DataBinding`): ognuno è una misura
  /// da leggere e un aspetto da ricalcolare a ogni cambio di secchio.
  final int bindings;

  const SceneBudgets({
    this.entities = 64,
    this.panels = 8,
    this.opsPerProposal = 24,
    this.meshTriangles = 40000,
    this.workstations = 12,
    this.bindings = 16,
  });
}

/// Quale limite della stanza intera è superato.
enum SceneBudget { entities, panels, meshTriangles, workstations, bindings }

class SceneIssue {
  /// L'oggetto in questione; null per un limite della stanza intera.
  final String? entityId;
  final String message;

  /// Il limite superato, per un problema della stanza intera.
  final SceneBudget? budget;

  const SceneIssue(this.entityId, this.message, {this.budget});

  @override
  String toString() => entityId == null ? message : '«$entityId»: $message';
}

/// Una scatola allineata agli assi, in metri.
class Aabb {
  final Vec3 min;
  final Vec3 max;

  const Aabb(this.min, this.max);

  /// Si compenetrano: toccarsi su una faccia non conta.
  bool overlaps(Aabb o, {double eps = 1e-6}) =>
      min.x < o.max.x - eps &&
      max.x > o.min.x + eps &&
      min.y < o.max.y - eps &&
      max.y > o.min.y + eps &&
      min.z < o.max.z - eps &&
      max.z > o.min.z + eps;

  /// La distanza da [p] al punto più vicino della scatola (0 se dentro).
  double distanceTo(Vec3 p) {
    final dx = math.max(0.0, math.max(min.x - p.x, p.x - max.x));
    final dy = math.max(0.0, math.max(min.y - p.y, p.y - max.y));
    final dz = math.max(0.0, math.max(min.z - p.z, p.z - max.z));
    return math.sqrt(dx * dx + dy * dy + dz * dz);
  }

  Vec3 get center => min.lerp(max, 0.5);
}

/// Il lato del cubo che si disegna al posto di un oggetto senza forma
/// (un pannello, un modello che il disegno non sa fare).
const kPlaceholderSize = 0.5;

/// Il modello della libreria che [e] disegna: il suo `MeshRef`, se non ha
/// una postazione, un arredo né una forma (vincono loro) e se il modello è
/// in [assets].
AssetShape? meshShapeOf(SceneEntity e, Map<String, AssetShape> assets) {
  if (e.get<Workstation>() != null ||
      e.get<Furniture>() != null ||
      e.get<Shape>() != null) {
    return null;
  }
  final mesh = e.get<MeshRef>();
  return mesh == null ? null : assets[mesh.assetId];
}

/// Le misure di [e] prima della scala: una postazione ha il suo ingombro
/// fisso (vince su tutto), poi l'ingombro dell'arredo, la forma, il
/// modello della libreria, il cubo segnaposto.
Vec3 baseSizeOf(SceneEntity e, Map<String, AssetShape> assets) {
  if (e.get<Workstation>() != null) return kWorkstationSize;
  // Un pannello è uno schermo sottile, largo quanto dice lui.
  if (e.get<WallPanel>() case final panel?) return panelSizeOf(panel);
  return e.get<Furniture>()?.size ??
      e.get<Shape>()?.size ??
      meshShapeOf(e, assets)?.size ??
      const Vec3(kPlaceholderSize, kPlaceholderSize, kPlaceholderSize);
}

/// La scatola che contiene [e], ruotata compresa; null se i numeri non
/// sono finiti. Un modello della libreria ha le misure del suo file, una
/// postazione il suo ingombro fisso.
Aabb? aabbOf(SceneEntity e, {Map<String, AssetShape> assets = const {}}) {
  final place = e.get<Placement>() ?? const Placement();
  final size = baseSizeOf(e, assets);
  if (!place.pos.isFinite ||
      !size.isFinite ||
      !place.rotY.isFinite ||
      !place.scale.isFinite) {
    return null;
  }
  // Un piano è sottile ma occupa: 2 mm, così un tappeto a 5 mm da terra
  // sta nella stanza e due piani alla stessa quota si compenetrano.
  final hy = math.max(size.y, 0.002) * place.scale / 2;
  final hx = size.x * place.scale / 2;
  final hz = size.z * place.scale / 2;
  final c = math.cos(place.rotY).abs();
  final s = math.sin(place.rotY).abs();
  final rx = c * hx + s * hz;
  final rz = s * hx + c * hz;
  final p = place.pos;
  return Aabb(
    Vec3(p.x - rx, p.y - hy, p.z - rz),
    Vec3(p.x + rx, p.y + hy, p.z + rz),
  );
}

/// Cosa non va in [f], se qualcosa: il perché, e se tocca lo spazio
/// ([geometry]: misure o parti fuori dall'ingombro, e allora i controlli
/// di spazio si saltano). Le parti stanno dentro l'ingombro (eps 1e-6) e
/// si toccano soltanto: senza z-buffer due parti che si compenetrano si
/// vedrebbero sbagliate, e una parte fuori uscirebbe dalla scatola che il
/// validatore guarda.
({String why, bool geometry})? furnitureProblem(Furniture f) {
  final size = f.size;
  if (!size.isFinite ||
      size.x <= 0 ||
      size.z <= 0 ||
      size.y < 0 ||
      [size.x, size.y, size.z].any((v) => v > 2 * kRoomHalf)) {
    return (
      why:
          'le misure dell\'arredo non vanno: positive e al massimo '
          '${2 * kRoomHalf} m.',
      geometry: true,
    );
  }
  final parts = f.parts;
  if (parts.isEmpty || parts.length > kFurnitureMaxParts) {
    return (
      why: 'un arredo ha da 1 a $kFurnitureMaxParts parti.',
      geometry: true,
    );
  }
  const eps = 1e-6;
  final half = size * 0.5;
  final boxes = <Aabb>[];
  for (final p in parts) {
    final s = p.size;
    if (!s.isFinite || !p.offset.isFinite || s.x <= 0 || s.z <= 0 || s.y < 0) {
      return (
        why: 'le misure di una parte non vanno: positive e finite.',
        geometry: true,
      );
    }
    final box = Aabb(p.offset - s * 0.5, p.offset + s * 0.5);
    if (box.min.x < -half.x - eps ||
        box.min.y < -half.y - eps ||
        box.min.z < -half.z - eps ||
        box.max.x > half.x + eps ||
        box.max.y > half.y + eps ||
        box.max.z > half.z + eps) {
      return (
        why:
            'una parte esce dall\'ingombro: ogni parte sta dentro le misure '
            'dell\'arredo.',
        geometry: true,
      );
    }
    boxes.add(box);
  }
  for (final p in parts) {
    if (!p.emissive.isFinite || p.emissive < 0 || p.emissive > 1) {
      return (
        why: 'la luce propria di una parte dev\'essere fra 0 e 1.',
        geometry: false,
      );
    }
  }
  for (var i = 0; i < boxes.length; i++) {
    for (var j = i + 1; j < boxes.length; j++) {
      if (boxes[i].overlaps(boxes[j])) {
        return (
          why:
              'due parti si compenetrano: le parti di un arredo si toccano '
              'soltanto.',
          geometry: false,
        );
      }
    }
  }
  return null;
}

final _sha256 = RegExp(r'^[0-9a-f]{64}$');
final _control = RegExp(r'[\u0000-\u001F\u007F]');

/// Tutto quello che non va in [scene]. Vuoto = la stanza è buona.
List<SceneIssue> validateScene(
  ResolvedScene scene, {
  required Set<String> tileTypes,
  RendererCaps caps = kCanvasCaps,
  SceneBudgets budgets = const SceneBudgets(),
  Map<String, AssetShape> assets = const {},
}) {
  final issues = <SceneIssue>[];
  final boxes = <String, Aabb>{};
  var objects = 0;
  var panels = 0;
  var triangles = 0;
  var bindings = 0;
  // Le postazioni per agente, in ordine di id: la prima tiene il posto.
  final seats = <AgentRef, List<String>>{};

  for (final e in scene.entities.values) {
    if (e.id == 'core') continue;
    objects++;
    // Forma o posizione sbagliate: niente scatola, niente controlli di
    // spazio. Gli altri errori (una scritta lunga) non tolgono l'oggetto
    // dallo spazio: occupa comunque il suo posto.
    var badGeometry = false;
    void issue(String m) => issues.add(SceneIssue(e.id, m));

    if (!isValidEntityId(e.id)) {
      issue('id non valido: usa minuscole, cifre e trattini, al massimo 40.');
    }
    if (e.name.length > 80 || _control.hasMatch(e.name)) {
      issue('il nome è troppo lungo o ha caratteri di controllo.');
    }

    for (final c in e.components.values) {
      switch (c) {
        case Placement(:final pos, :final rotY, :final scale):
          if (!pos.isFinite || !rotY.isFinite || !scale.isFinite) {
            badGeometry = true;
            issue('la posizione ha numeri non validi.');
          } else if (scale < 0.05 || scale > 4) {
            badGeometry = true;
            issue('la scala dev\'essere fra 0,05 e 4 (è $scale).');
          }
        case Shape(:final size):
          if (!size.isFinite ||
              size.x <= 0 ||
              size.z <= 0 ||
              size.y < 0 ||
              [size.x, size.y, size.z].any((v) => v > 2 * kRoomHalf)) {
            badGeometry = true;
            issue(
              'le misure della forma non vanno: positive e al massimo '
              '${2 * kRoomHalf} m.',
            );
          }
        case Finish(:final emissive):
          if (!emissive.isFinite || emissive < 0 || emissive > 1) {
            issue('la luce propria dev\'essere fra 0 e 1.');
          }
        case MeshRef(:final assetId):
          if (!_sha256.hasMatch(assetId)) {
            issue('il riferimento al suo modello non è valido.');
          } else if (!caps.meshes) {
            issue(
              'questo disegno non sa fare i modelli 3D: usa una forma '
              '(«shape»).',
            );
          } else if (!assets.containsKey(assetId)) {
            issue(
              'il modello ${assetId.substring(0, 8)}… non è nella libreria: '
              'importalo dal Catalogo, o usa una forma.',
            );
          } else if (meshShapeOf(e, assets) case final m?) {
            triangles += m.triangles;
          }
        case WallPanel(:final tileType, :final width):
          panels++;
          if (tileType == 'core' || !tileTypes.contains(tileType)) {
            issue(
              '«$tileType» non è un widget della plancia. Disponibili: '
              '${(tileTypes.toList()
                ..remove('core')
                ..sort()).join(', ')}.',
            );
          }
          if (!width.isFinite || width < 0.3 || width > 4) {
            issue('un pannello è largo fra 0,3 e 4 m.');
          }
        case Label3d(:final text):
          if (text.length > 80) issue('la scritta supera 80 caratteri.');
          if (_control.hasMatch(text)) {
            issue('la scritta ha caratteri di controllo (a capo, tab…).');
          }
        case DataBinding(:final min, :final max):
          bindings++;
          if (!min.isFinite || !max.isFinite || min >= max) {
            issue('il collegamento vuole min < max, numeri finiti.');
          }
          // Lo stato vivo di una postazione è quello del suo agente: un
          // valore in più la farebbe mentire su chi sta lavorando.
          if (e.get<Workstation>() != null) {
            issue(
              'una postazione mostra già lo stato del suo agente: niente '
              'collegamenti.',
            );
          }
        case final Furniture furniture:
          if (furnitureProblem(furniture) case (:final why, :final geometry)?) {
            issue(why);
            if (geometry) badGeometry = true;
          }
        case Workstation(:final agent, :final body):
          (seats[agent] ??= []).add(e.id);
          if (!agent.isValid) {
            issue(
              'la postazione ha un agente non valido: percorso assoluto, '
              'senza «..», al massimo ${AgentRef.maxPathChars} caratteri; '
              'l\'id del sottoagente fatto di minuscole, cifre, «.», «_» e '
              '«-», solo per un sottoagente.',
            );
          }
          if (body.accessories.length > BodySpec.maxAccessories) {
            issue(
              'un corpo ha al massimo ${BodySpec.maxAccessories} accessori.',
            );
          }
          if (!body.stature.isFinite ||
              body.stature < BodySpec.minStature ||
              body.stature > BodySpec.maxStature) {
            issue('la statura del corpo dev\'essere fra 0,8 e 1.');
          }
        case UnknownComponent():
          break;
      }
    }

    if (badGeometry) continue;
    final box = aabbOf(e, assets: assets);
    if (box == null) continue;
    if (box.min.x < -kRoomHalf ||
        box.max.x > kRoomHalf ||
        box.min.z < -kRoomHalf ||
        box.max.z > kRoomHalf ||
        box.min.y < 0 ||
        box.max.y > kRoomHeight) {
      issue(
        'esce dalla stanza: x e z fra -$kRoomHalf e $kRoomHalf, y fra 0 '
        'e $kRoomHeight (al centro dell\'oggetto, misure comprese).',
      );
      continue;
    }
    if (box.distanceTo(kCorePosition) < kCoreKeepOut) {
      issue(
        'è troppo vicino al Core: tieni almeno $kCoreKeepOut m dal '
        'centro (0; 1,4; 0).',
      );
      continue;
    }
    boxes[e.id] = box;
  }

  for (final ids in seats.values) {
    if (ids.length < 2) continue;
    ids.sort();
    for (final extra in ids.skip(1)) {
      issues.add(
        SceneIssue(
          extra,
          'c\'è già una postazione per questo agente: «${ids.first}». '
          'Un agente ha una postazione sola.',
        ),
      );
    }
  }

  if (!caps.depthBuffer) {
    // Le coppie costano n²: oltre il limite di oggetti si guardano solo i
    // primi per id, quelli che si disegnano. Un file con cinquantamila
    // oggetti minuscoli non blocca l'app.
    final ids = (boxes.keys.toList()..sort()).take(budgets.entities).toList();
    for (var i = 0; i < ids.length; i++) {
      for (var j = i + 1; j < ids.length; j++) {
        if (boxes[ids[i]]!.overlaps(boxes[ids[j]]!)) {
          issues.add(
            SceneIssue(
              ids[j],
              'si compenetra con «${ids[i]}»: '
              'spostalo, gli oggetti non possono intersecarsi.',
            ),
          );
        }
      }
    }
  }

  if (objects > budgets.entities) {
    issues.add(
      SceneIssue(
        null,
        'troppi oggetti: $objects, al massimo '
        '${budgets.entities}.',
        budget: SceneBudget.entities,
      ),
    );
  }
  if (panels > budgets.panels) {
    issues.add(
      SceneIssue(
        null,
        'troppi pannelli: $panels, al massimo '
        '${budgets.panels}.',
        budget: SceneBudget.panels,
      ),
    );
  }
  final stations = seats.values.fold(0, (n, ids) => n + ids.length);
  if (stations > budgets.workstations) {
    issues.add(
      SceneIssue(
        null,
        'troppe postazioni: $stations, al massimo '
        '${budgets.workstations}.',
        budget: SceneBudget.workstations,
      ),
    );
  }
  if (bindings > budgets.bindings) {
    issues.add(
      SceneIssue(
        null,
        'troppi collegamenti: $bindings, al massimo ${budgets.bindings}.',
        budget: SceneBudget.bindings,
      ),
    );
  }
  if (triangles > budgets.meshTriangles) {
    issues.add(
      SceneIssue(
        null,
        'troppi triangoli nei modelli: $triangles, al massimo '
        '${budgets.meshTriangles}. Togli un modello o usane uno più '
        'semplice.',
        budget: SceneBudget.meshTriangles,
      ),
    );
  }
  return issues;
}

/// Le postazioni dell'ufficio in [s].
int workstationsIn(ResolvedScene s) =>
    s.entities.values.where((e) => e.get<Workstation>() != null).length;

/// Gli oggetti di [s] con un valore vivo.
int bindingsIn(ResolvedScene s) =>
    s.entities.values.where((e) => e.get<DataBinding>() != null).length;

/// Se [op] tocca una postazione: ne aggiunge, cambia o toglie una, o
/// lavora su un oggetto di [before] che ne ha una. Per tipo (`kind`), così
/// conta anche una postazione arrivata come componente sconosciuto.
bool touchesWorkstation(SceneOp op, ResolvedScene before) {
  bool has(SceneEntity? e) =>
      e != null && e.components.containsKey(Workstation.kindName);
  if (has(before.entities[op.entityId])) return true;
  return switch (op) {
    AddEntity(:final entity) => has(entity),
    SetComponent(:final component) => component.kind == Workstation.kindName,
    RemoveComponent(:final kind) => kind == Workstation.kindName,
    RemoveEntity() => false,
    // Il nome di una postazione è quello del suo agente: rinominarla è
    // toccarla, e lo dice già [has] su [before].
    RenameEntity() => false,
    // Un lotto tocca una postazione se la tocca uno dei suoi figli.
    GroupOp(:final ops) => ops.any((o) => touchesWorkstation(o, before)),
  };
}

/// I triangoli dei modelli della libreria in [s].
int meshTrianglesIn(ResolvedScene s, Map<String, AssetShape> assets) => s
    .entities
    .values
    .fold(0, (n, e) => n + (meshShapeOf(e, assets)?.triangles ?? 0));

/// Quanto della stanza è usato: gli oggetti (tutto tranne il Core, le
/// postazioni comprese), le postazioni e i triangoli dei modelli.
typedef RoomUsage = ({int objects, int stations, int triangles});

/// Quanto di [s] è usato, contato come lo conta il validatore.
RoomUsage usageOf(ResolvedScene s, Map<String, AssetShape> assets) => (
  objects: s.entities.keys.where((id) => id != 'core').length,
  stations: workstationsIn(s),
  triangles: meshTrianglesIn(s, assets),
);

/// [n] con le migliaia separate da uno spazio: «12 000».
String groupedNumber(int n) {
  final digits = n.abs().toString();
  final out = StringBuffer(n < 0 ? '-' : '');
  for (var i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 == 0) out.write(' ');
    out.write(digits[i]);
  }
  return out.toString();
}

/// I limiti della stanza in una riga, ognuno col suo tetto: «Postazioni 3
/// di 12 · oggetti 9 di 64 · triangoli 12 000 di 40 000».
String usageLine(RoomUsage u, [SceneBudgets b = const SceneBudgets()]) =>
    'Postazioni ${u.stations} di ${b.workstations} · '
    'oggetti ${u.objects} di ${b.entities} · '
    'triangoli ${groupedNumber(u.triangles)} di '
    '${groupedNumber(b.meshTriangles)}';

/// Cosa non va in [ops] applicate a [state]: come proposta dell'agente
/// (`fromAgent`, uno strato sotto le modifiche della persona) o come
/// modifiche della persona. Solo i problemi che le [ops] causano: la
/// stanza com'era non si rimprovera a chi propone. Tutte insieme: si
/// guarda lo stato finale (un lotto che aggiunge e poi toglie lo stesso
/// oggetto va bene), e i lotti si aprono ([flatOps]) per ogni controllo
/// sugli oggetti toccati.
List<SceneIssue> validateOps(
  WorkspaceState state,
  List<SceneOp> ops, {
  required bool fromAgent,
  required Set<String> tileTypes,
  RendererCaps caps = kCanvasCaps,
  SceneBudgets budgets = const SceneBudgets(),
  Map<String, AssetShape> assets = const {},
}) {
  final issues = <SceneIssue>[];
  final before = resolve(state);
  // Una proposta dell'agente è già un lotto (uno strato che si toglie
  // intero): un gruppo dentro non serve, e non entra.
  if (fromAgent && ops.any((o) => o is GroupOp)) {
    return const [
      SceneIssue(null, 'una proposta è già un lotto: niente gruppi dentro.'),
    ];
  }
  // Un lotto fatto a mano storto come uno letto da un file storto.
  for (final g in ops.whereType<GroupOp>()) {
    final why = g.ops.isEmpty
        ? 'un lotto vuoto non è una modifica'
        : g.ops.length > kMaxGroupOps
        ? 'un lotto ha al massimo $kMaxGroupOps modifiche'
        : g.ops.any((o) => o is GroupOp)
        ? 'un lotto non sta dentro un altro lotto'
        : groupLabelProblem(g.label);
    if (why != null) issues.add(SceneIssue(null, '$why.'));
  }
  if (issues.isNotEmpty) return issues;
  if (fromAgent && ops.length > budgets.opsPerProposal) {
    issues.add(
      SceneIssue(
        null,
        'troppe modifiche in una proposta: '
        '${ops.length}, al massimo ${budgets.opsPerProposal}.',
      ),
    );
  }
  // Dentro i lotti: un blocco o una postazione non si aggirano in gruppo.
  for (final op in flatOps(ops)) {
    if (isLockedId(op.entityId)) {
      issues.add(
        SceneIssue(
          op.entityId,
          'è bloccato: il Core e la stanza '
          'base non si cambiano.',
        ),
      );
    } else if (fromAgent && touchesWorkstation(op, before)) {
      // L'agente non decide il proprio aspetto né i propri legami: le
      // postazioni le scrive solo la persona.
      issues.add(
        SceneIssue(
          op.entityId,
          'è una postazione dell\'ufficio: la aggiunge, la cambia o la '
          'toglie solo la persona.',
        ),
      );
    } else if (op is AddEntity && !isValidEntityId(op.entityId)) {
      issues.add(
        SceneIssue(
          op.entityId,
          'id non valido: usa minuscole, '
          'cifre e trattini, al massimo 40.',
        ),
      );
    } else if (op is RenameEntity && cleanName(op.name) != op.name) {
      // Lo stesso filtro di «Rinomina…»: quello che la persona non può
      // scrivere non entra nemmeno da un file o da una proposta.
      issues.add(
        SceneIssue(
          op.entityId,
          'nome non valido: da 1 a $kNameMax caratteri, senza a capo, '
          'caratteri di controllo né spazi ai lati.',
        ),
      );
    }
  }
  if (issues.isNotEmpty) return issues;

  const probe = '_proposta';
  final probeLayer = SceneLayer(
    id: probe,
    origin: const UserOrigin(),
    ops: ops,
  );
  final after = resolveLayers([
    kBaseRoom,
    ...state.agentLayers.where((l) => l.enabled),
    if (fromAgent) probeLayer,
    state.user,
    if (!fromAgent) probeLayer,
  ]);
  for (final s in after.skipped) {
    if (s.contains('strato $probe')) {
      issues.add(SceneIssue(null, s.replaceAll(' (strato $probe)', '')));
    }
  }
  final touched = {for (final o in flatOps(ops)) o.entityId};
  int objectsIn(ResolvedScene s) => s.entities.length - 1;
  int panelsIn(ResolvedScene s) =>
      s.entities.values.where((e) => e.get<WallPanel>() != null).length;
  final was = {
    for (final i in validateScene(
      before,
      tileTypes: tileTypes,
      caps: caps,
      budgets: budgets,
      assets: assets,
    ))
      i.toString(),
  };
  for (final i in validateScene(
    after,
    tileTypes: tileTypes,
    caps: caps,
    budgets: budgets,
    assets: assets,
  )) {
    // Un limite si rimprovera solo a chi aggiunge: togliere da una stanza
    // già oltre il limite è proprio quello che serve.
    final mine = switch (i.budget) {
      SceneBudget.entities => objectsIn(after) > objectsIn(before),
      SceneBudget.panels => panelsIn(after) > panelsIn(before),
      SceneBudget.meshTriangles =>
        meshTrianglesIn(after, assets) > meshTrianglesIn(before, assets),
      SceneBudget.workstations =>
        workstationsIn(after) > workstationsIn(before),
      SceneBudget.bindings => bindingsIn(after) > bindingsIn(before),
      null =>
        !was.contains(i.toString()) &&
            (touched.contains(i.entityId) ||
                touched.any((t) => i.message.contains('«$t»'))),
    };
    if (mine) issues.add(i);
  }
  return issues;
}
