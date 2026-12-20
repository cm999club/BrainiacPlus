import 'dart:math' as math;
import 'dart:typed_data';

/// The knobs of [ForceLayout]. Defaults are d3-force's, plus a gentle pull
/// toward the origin so the many components of a code graph stay in one
/// picture instead of drifting apart.
class ForceLayoutParams {
  const ForceLayoutParams({
    this.chargeStrength = -30,
    this.theta = 0.9,
    this.distanceMin = 1,
    this.distanceMax = double.infinity,
    this.linkDistance = 30,
    this.linkStrength,
    this.linkIterations = 1,
    this.gravity = 0.05,
    this.alphaMin = 0.001,
    this.alphaDecay = defaultAlphaDecay,
    this.alphaTarget = 0,
    this.velocityDecay = 0.4,
    this.detachedGravity = 1,
  });

  /// d3's `1 - pow(0.001, 1 / 300)`: from 1, alpha drops below 0.001 in
  /// exactly 300 ticks.
  static const double defaultAlphaDecay = 0.02276277904418933;

  /// Many-body strength of each node; negative repels (d3 manyBody, -30).
  final double chargeStrength;

  /// Barnes-Hut accuracy: a cell of width w at distance d acts as one body
  /// when w/d < theta; 0 is the exact O(n²) sum.
  final double theta;

  /// Distances below this are clamped, so near-coincident nodes do not
  /// fling each other away.
  final double distanceMin;

  /// Bodies farther apart than this do not repel; infinity = no cut-off.
  final double distanceMax;

  /// Rest length of a link.
  final double linkDistance;

  /// Stiffness of every link; null = d3's 1 / min(degree(s), degree(t)),
  /// so links around hubs give way.
  final double? linkStrength;

  /// Link passes per tick: more = stiffer links, slower ticks.
  final int linkIterations;

  /// Pull toward the origin on each axis (d3 forceX/forceY strength); 0
  /// turns it off.
  final double gravity;

  /// The layout counts as settled once alpha is below this.
  final double alphaMin;

  /// How fast alpha approaches its target each tick (the cooling rate).
  final double alphaDecay;

  /// Where alpha heads at rest: 0 cools down to a stop.
  final double alphaTarget;

  /// Share of velocity lost each tick (friction; d3 semantics, 0.4 keeps
  /// 60%).
  final double velocityDecay;

  /// The [gravity] of a node outside the largest connected component, as
  /// a multiple of everyone else's; 1 (d3) pulls every node alike.
  ///
  /// Such a node has no link into the main cluster, so the cluster's
  /// charge alone pushes it out: the units without arcs end in a far ring
  /// that sets the fit and leaves the cluster small on screen (spec F3
  /// §4.4). A factor above 1 brings the ring in. Nothing changes where no
  /// component is larger than every other (one component, no links, two
  /// of the same size).
  final double detachedGravity;

  /// These params with [detachedGravity] = [factor] (the same object when
  /// it already is).
  ForceLayoutParams withDetachedGravity(double factor) =>
      factor == detachedGravity
      ? this
      : ForceLayoutParams(
          chargeStrength: chargeStrength,
          theta: theta,
          distanceMin: distanceMin,
          distanceMax: distanceMax,
          linkDistance: linkDistance,
          linkStrength: linkStrength,
          linkIterations: linkIterations,
          gravity: gravity,
          alphaMin: alphaMin,
          alphaDecay: alphaDecay,
          alphaTarget: alphaTarget,
          velocityDecay: velocityDecay,
          detachedGravity: factor,
        );

  // Per valore: il canvas passa i parametri nuovi al layout acceso solo se
  // sono davvero diversi.
  @override
  bool operator ==(Object other) =>
      other is ForceLayoutParams &&
      other.chargeStrength == chargeStrength &&
      other.theta == theta &&
      other.distanceMin == distanceMin &&
      other.distanceMax == distanceMax &&
      other.linkDistance == linkDistance &&
      other.linkStrength == linkStrength &&
      other.linkIterations == linkIterations &&
      other.gravity == gravity &&
      other.alphaMin == alphaMin &&
      other.alphaDecay == alphaDecay &&
      other.alphaTarget == alphaTarget &&
      other.velocityDecay == velocityDecay &&
      other.detachedGravity == detachedGravity;

  @override
  int get hashCode => Object.hash(
    chargeStrength,
    theta,
    distanceMin,
    distanceMax,
    linkDistance,
    linkStrength,
    linkIterations,
    gravity,
    alphaMin,
    alphaDecay,
    alphaTarget,
    velocityDecay,
    detachedGravity,
  );
}

/// A force-directed layout for graphs up to ~10k nodes: a port of d3-force
/// (`forceLink` + `forceManyBody` with Barnes-Hut + `forceX`/`forceY`
/// toward the origin, d3's alpha schedule and velocity decay), pure Dart so
/// it runs in an isolate and under `dart run`.
///
/// Deterministic on purpose: the seed is d3's phyllotaxis by node index
/// (the caller orders the nodes, e.g. by sorted id) and every random nudge
/// comes from d3's seeded LCG, so the same graph always lands on the same
/// picture, bit for bit.
///
/// Senza oggetti per nodo: posizioni, velocità e quadtree vivono in liste
/// tipizzate allocate una volta (il quadtree cresce solo se serve, e il
/// buffer resta), così un tick sul grafo intero non alloca niente.
class ForceLayout {
  /// Lays out [nodeCount] nodes linked by `edgeSources[k]`–`edgeTargets[k]`.
  ///
  /// Self-loops and indices out of range are ignored; duplicate edges are
  /// kept (they pull twice, as in d3). [initialPositions] (`[x0, y0, x1,
  /// …]`) carries an earlier layout over: finite pairs are kept exactly, a
  /// node with NaN lands next to its first placed neighbour (breadth-first
  /// from the carried nodes), and one with no placed neighbour gets the
  /// phyllotaxis seed. Così il grafo che cresce non rimescola i nodi che
  /// l'utente ha già visto.
  ForceLayout(
    this.nodeCount,
    Int32List edgeSources,
    Int32List edgeTargets, {
    ForceLayoutParams params = const ForceLayoutParams(),
    Float32List? initialPositions,
  }) : _params = params,
       _pos = Float64List(2 * nodeCount),
       _vel = Float64List(2 * nodeCount),
       _fixed = Float64List(2 * nodeCount)
         ..fillRange(0, 2 * nodeCount, double.nan),
       _positions = Float32List(2 * nodeCount),
       _next = Int32List(nodeCount),
       // Celle interne: ~n per punti sparsi; cresce se servono di più.
       _child = Int32List(4 * (2 * nodeCount + 16)),
       _cell = Float64List(4 * (2 * nodeCount + 16)),
       alphaTarget = params.alphaTarget {
    if (nodeCount < 0) {
      throw ArgumentError.value(nodeCount, 'nodeCount', 'negative');
    }
    if (edgeSources.length != edgeTargets.length) {
      throw ArgumentError(
        'edgeSources has ${edgeSources.length} entries, '
        'edgeTargets ${edgeTargets.length}',
      );
    }
    if (initialPositions != null && initialPositions.length != 2 * nodeCount) {
      throw ArgumentError(
        'initialPositions has ${initialPositions.length} entries, '
        'expected ${2 * nodeCount}',
      );
    }
    _initLinks(edgeSources, edgeTargets);
    _seed(initialPositions);
    _syncPositions();
  }

  /// d3's phyllotaxis seed: node i at radius 10·√(0.5 + i), angle i·φ.
  static const double _initialRadius = 10;
  static final double _initialAngle = math.pi * (3 - math.sqrt(5));

  /// Il quadtree non scende oltre: due punti più vicini di
  /// larghezza/2^64 si trattano come coincidenti (e niente loop infiniti
  /// quando la media di due double non li separa più).
  static const int _maxDepth = 64;

  final int nodeCount;

  /// The knobs in use; [updateParams] swaps them on a running layout.
  ForceLayoutParams get params => _params;
  ForceLayoutParams _params;

  // Interleaved [x0, y0, x1, y1, …]; NaN in _fixed = not pinned.
  final Float64List _pos;
  final Float64List _vel;
  final Float64List _fixed;
  final Float32List _positions;
  bool _dirty = false;

  // La tenuta di [hold]: 1 = nodo tenuto da lei (non da un pin del
  // chiamante), e i tick che restano prima di lasciarli.
  Uint8List? _held;
  int _holdLeft = 0;

  // Archi accettati (niente self-loop, niente indici fuori range).
  late final Int32List _linkSource;
  late final Int32List _linkTarget;
  late final Float64List _linkBias;
  late final Float64List _linkStrength;
  // d3's 1 / min(degree) of each link, from the degrees at the start: what
  // «Automatica» gives back after [updateParams].
  late final Float64List _linkAuto;

  // d3's lcg(): s = (1664525·s + 1013904223) mod 2^32, seeded with 1.
  int _lcg = 1;

  // Quadtree di Barnes-Hut, ricostruito a ogni tick sugli stessi buffer.
  // _child[4c + q] è il quadrante q della cella c: -1 vuoto, ≥ 0 un'altra
  // cella, ≤ -2 una foglia col punto -(v + 2) in testa a una catena di
  // punti coincidenti (_next, -1 = fine). _cell[4c ..] = centro di massa
  // x, y, carica totale, larghezza. Le celle figlie hanno sempre indice
  // maggiore del padre: scorrere all'indietro è una visita post-order.
  Int32List _child;
  Float64List _cell;
  final Int32List _next;
  int _cellCount = 0;
  double _rootX0 = 0;
  double _rootY0 = 0;
  // Visita in profondità: al più 3 celle in attesa per livello + 4.
  final Int32List _stack = Int32List(3 * _maxDepth + 8);

  /// Links actually simulated (self-loops and out-of-range edges dropped).
  int get edgeCount => _linkSource.length;

  /// The simulation's heat: forces are scaled by it, and it moves toward
  /// [alphaTarget] by [ForceLayoutParams.alphaDecay] each tick. Settable
  /// like d3's `simulation.alpha(value)`: e.g. 0.3 to resettle after the
  /// graph changed, without a full restart.
  double alpha = 1;

  /// Where alpha is heading; see [reheat] and [cool].
  double alphaTarget;

  /// True once alpha is below [ForceLayoutParams.alphaMin] and is not
  /// being pulled back up (a reheat keeps the layout awake).
  bool get isSettled =>
      alpha < params.alphaMin && alphaTarget < params.alphaMin;

  /// Current positions, `[x0, y0, x1, y1, …]`. The same buffer every time,
  /// rewritten by the next tick: copy it to keep a snapshot.
  Float32List get positions {
    if (_dirty) _syncPositions();
    return _positions;
  }

  /// The box around every node; null for an empty graph.
  ({double minX, double minY, double maxX, double maxY})? get bounds {
    if (nodeCount == 0) return null;
    final p = _pos;
    var minX = p[0], maxX = p[0], minY = p[1], maxY = p[1];
    for (var i = 2; i < p.length; i += 2) {
      final x = p[i], y = p[i + 1];
      if (x < minX) minX = x;
      if (x > maxX) maxX = x;
      if (y < minY) minY = y;
      if (y > maxY) maxY = y;
    }
    return (minX: minX, minY: minY, maxX: maxX, maxY: maxY);
  }

  /// Holds [node] exactly at ([x], [y]) with zero velocity until [unpin]
  /// (d3's fx/fy): it still pulls and pushes the others.
  ///
  /// A node held by [hold] becomes the caller's: the end of the hold no
  /// longer lets it go.
  void pin(int node, double x, double y) {
    RangeError.checkValidIndex(node, _next, 'node', nodeCount);
    _held?[node] = 0;
    _fixed[2 * node] = x;
    _fixed[2 * node + 1] = y;
    _pos[2 * node] = x;
    _pos[2 * node + 1] = y;
    _vel[2 * node] = 0;
    _vel[2 * node + 1] = 0;
    _dirty = true;
  }

  /// Lets [node] move again from where it is (a node held by [hold] too).
  void unpin(int node) {
    RangeError.checkValidIndex(node, _next, 'node', nodeCount);
    _held?[node] = 0;
    _fixed[2 * node] = double.nan;
    _fixed[2 * node + 1] = double.nan;
  }

  bool isPinned(int node) => !_fixed[2 * node].isNaN;

  /// Holds every node whose entry in [nodes] is non-zero where it is now,
  /// for the next [ticks] ticks, then lets it go (spec F3 §4.4): the nodes
  /// the user already sees stay put while the new ones spread around
  /// them, and only then resettle, at the lower alpha the schedule has
  /// reached by then. A held node pulls and pushes the others like a
  /// pinned one.
  ///
  /// The hold ends early when the layout settles, so a settled layout
  /// never keeps one, and at a [reheat]. A node pinned already is not held (its pin stays
  /// after the hold), and [pin] or [unpin] on a held node takes it out of
  /// the hold. A new call replaces the hold in course, which lets its
  /// nodes go; [ticks] ≤ 0 holds nothing. Throws [ArgumentError] when
  /// [nodes] is not one entry per node.
  void hold(Uint8List nodes, {required int ticks}) {
    if (nodes.length != nodeCount) {
      throw ArgumentError(
        'nodes has ${nodes.length} entries, expected $nodeCount',
        'nodes',
      );
    }
    _release();
    if (ticks <= 0) return;
    final held = Uint8List(nodeCount);
    var any = false;
    for (var i = 0; i < nodeCount; i++) {
      if (nodes[i] == 0 || isPinned(i)) continue;
      pin(i, _pos[2 * i], _pos[2 * i + 1]);
      held[i] = 1;
      any = true;
    }
    if (!any) return;
    _held = held;
    _holdLeft = ticks;
  }

  /// Ends the hold in course: its nodes move again from where they are.
  void _release() {
    final held = _held;
    if (held == null) return;
    _held = null;
    _holdLeft = 0;
    for (var i = 0; i < nodeCount; i++) {
      if (held[i] == 0) continue;
      _fixed[2 * i] = double.nan;
      _fixed[2 * i + 1] = double.nan;
    }
  }

  /// d3's drag start (`alphaTarget(0.3).restart()`): alpha climbs toward
  /// [target] so the layout follows the hand instead of freezing. It ends
  /// a [hold]: the hand takes over the whole map.
  void reheat({double target = 0.3}) {
    _release();
    alphaTarget = target;
  }

  /// d3's drag end: back to the resting target, the layout cools and
  /// settles again.
  void cool() => alphaTarget = params.alphaTarget;

  /// Runs ticks until the layout settles, [maxTicks] are done or [budget]
  /// is spent (checked after each tick, so at least one runs when the
  /// layout is awake). Returns the ticks done: a view steps a frame's worth
  /// at a time, a test or a bench runs to the end.
  int tickFor({int maxTicks = 1000, Duration? budget}) {
    final watch = budget == null ? null : (Stopwatch()..start());
    var done = 0;
    while (done < maxTicks && !isSettled) {
      tick();
      done++;
      if (watch != null && watch.elapsed >= budget!) break;
    }
    return done;
  }

  /// One step of the simulation, exactly d3's: alpha moves toward its
  /// target, the forces (link, charge, gravity, in this order) add to the
  /// velocities, and the velocities decay into the positions. The tick
  /// that ends a [hold] lets its nodes go after it.
  void tick() {
    _step();
    if (_held != null && (--_holdLeft <= 0 || isSettled)) _release();
  }

  void _step() {
    alpha += (alphaTarget - alpha) * params.alphaDecay;
    if (_linkSource.isNotEmpty) _applyLinks(alpha);
    if (params.chargeStrength != 0 && nodeCount > 1) _applyCharge(alpha);
    if (params.gravity != 0) _applyGravity(alpha);

    final pos = _pos;
    final vel = _vel;
    final fixed = _fixed;
    final keep = 1 - params.velocityDecay;
    for (var k = 0; k < pos.length; k++) {
      final f = fixed[k];
      if (f.isNaN) {
        pos[k] += vel[k] *= keep;
      } else {
        pos[k] = f;
        vel[k] = 0;
      }
    }
    _dirty = true;
  }

  void _initLinks(Int32List sources, Int32List targets) {
    final n = nodeCount;
    var m = 0;
    for (var k = 0; k < sources.length; k++) {
      if (_validLink(sources[k], targets[k], n)) m++;
    }
    final s = Int32List(m);
    final t = Int32List(m);
    final count = Int32List(n);
    var e = 0;
    for (var k = 0; k < sources.length; k++) {
      final a = sources[k], b = targets[k];
      if (!_validLink(a, b, n)) continue;
      s[e] = a;
      t[e] = b;
      count[a]++;
      count[b]++;
      e++;
    }
    final bias = Float64List(m);
    final auto = Float64List(m);
    for (var k = 0; k < m; k++) {
      final cs = count[s[k]], ct = count[t[k]];
      bias[k] = cs / (cs + ct);
      auto[k] = 1 / math.min(cs, ct);
    }
    _linkSource = s;
    _linkTarget = t;
    _linkBias = bias;
    _linkAuto = auto;
    _linkStrength = Float64List(m);
    _setLinkStrengths();
  }

  void _setLinkStrengths() {
    final fixed = _params.linkStrength;
    final strength = _linkStrength;
    for (var k = 0; k < strength.length; k++) {
      strength[k] = fixed ?? _linkAuto[k];
    }
  }

  /// New knobs for the layout as it runs (the «Forze» panel): the link
  /// strengths are worked out again from the degrees the layout started
  /// with; positions, velocities, pins, [alpha] and [alphaTarget] stay.
  /// Equal params change nothing. Like d3, the caller reheats it
  /// (`alpha(0.3).restart()`) to see the new forces act.
  void updateParams(ForceLayoutParams next) {
    if (next == _params) return;
    _params = next;
    _setLinkStrengths();
  }

  /// Each simulated link's stiffness, in link order (a copy).
  Float64List get linkStrengths => Float64List.fromList(_linkStrength);

  static bool _validLink(int s, int t, int n) =>
      s != t && s >= 0 && t >= 0 && s < n && t < n;

  void _seed(Float32List? initial) {
    final n = nodeCount;
    final pos = _pos;
    if (initial == null) {
      for (var i = 0; i < n; i++) {
        _phyllotaxis(i);
      }
      return;
    }
    // I nodi con una posizione la tengono alla lettera; gli altri entrano
    // in coda dietro ai loro vicini già piazzati, in ampiezza.
    final placed = Uint8List(n);
    final queue = Int32List(n);
    var tail = 0;
    for (var i = 0; i < n; i++) {
      final x = initial[2 * i], y = initial[2 * i + 1];
      if (x.isFinite && y.isFinite) {
        pos[2 * i] = x;
        pos[2 * i + 1] = y;
        placed[i] = 1;
        queue[tail++] = i;
      }
    }
    if (tail > 0 && tail < n && _linkSource.isNotEmpty) {
      final adj = _adjacency();
      final offsets = adj.offsets;
      final neighbours = adj.neighbours;
      for (var head = 0; head < tail; head++) {
        final u = queue[head];
        for (var k = offsets[u]; k < offsets[u + 1]; k++) {
          final v = neighbours[k];
          if (placed[v] != 0) continue;
          final angle = v * _initialAngle;
          pos[2 * v] = pos[2 * u] + _initialRadius * math.cos(angle);
          pos[2 * v + 1] = pos[2 * u + 1] + _initialRadius * math.sin(angle);
          placed[v] = 1;
          queue[tail++] = v;
        }
      }
    }
    for (var i = 0; i < n; i++) {
      if (placed[i] == 0) _phyllotaxis(i);
    }
  }

  void _phyllotaxis(int i) {
    final radius = _initialRadius * math.sqrt(0.5 + i);
    final angle = i * _initialAngle;
    _pos[2 * i] = radius * math.cos(angle);
    _pos[2 * i + 1] = radius * math.sin(angle);
  }

  /// Undirected CSR of the accepted links, in edge order (only to seed).
  ({Int32List offsets, Int32List neighbours}) _adjacency() {
    final n = nodeCount;
    final s = _linkSource, t = _linkTarget;
    final offsets = Int32List(n + 1);
    for (var k = 0; k < s.length; k++) {
      offsets[s[k] + 1]++;
      offsets[t[k] + 1]++;
    }
    for (var i = 0; i < n; i++) {
      offsets[i + 1] += offsets[i];
    }
    final neighbours = Int32List(offsets[n]);
    final cursor = Int32List.fromList(offsets.sublist(0, n));
    for (var k = 0; k < s.length; k++) {
      neighbours[cursor[s[k]]++] = t[k];
      neighbours[cursor[t[k]]++] = s[k];
    }
    return (offsets: offsets, neighbours: neighbours);
  }

  void _syncPositions() {
    final pos = _pos;
    final out = _positions;
    for (var k = 0; k < pos.length; k++) {
      out[k] = pos[k];
    }
    _dirty = false;
  }

  /// d3's jiggle: a seeded nudge of about a millionth, to give a direction
  /// to two nodes that sit on the same coordinate.
  double _jiggle() {
    _lcg = (1664525 * _lcg + 1013904223) & 0xFFFFFFFF;
    return (_lcg / 4294967296.0 - 0.5) * 1e-6;
  }

  /// d3 forceLink: each link nudges its ends toward [linkDistance], read
  /// at the positions they are about to reach (position + velocity), the
  /// lighter end (fewer links) moving more.
  void _applyLinks(double alpha) {
    final pos = _pos;
    final vel = _vel;
    final src = _linkSource;
    final dst = _linkTarget;
    final bias = _linkBias;
    final strength = _linkStrength;
    final distance = params.linkDistance;
    for (var pass = 0; pass < params.linkIterations; pass++) {
      for (var k = 0; k < src.length; k++) {
        final s2 = 2 * src[k], t2 = 2 * dst[k];
        var dx = pos[t2] + vel[t2] - pos[s2] - vel[s2];
        if (dx == 0) dx = _jiggle();
        var dy = pos[t2 + 1] + vel[t2 + 1] - pos[s2 + 1] - vel[s2 + 1];
        if (dy == 0) dy = _jiggle();
        final len = math.sqrt(dx * dx + dy * dy);
        final f = (len - distance) / len * alpha * strength[k];
        dx *= f;
        dy *= f;
        final b = bias[k];
        vel[t2] -= dx * b;
        vel[t2 + 1] -= dy * b;
        vel[s2] += dx * (1 - b);
        vel[s2 + 1] += dy * (1 - b);
      }
    }
  }

  /// d3 forceX + forceY toward (0, 0), same strength on both axes; the
  /// nodes outside the largest component pull [detachedGravity] times as
  /// hard.
  void _applyGravity(double alpha) {
    final pos = _pos;
    final vel = _vel;
    final k = params.gravity * alpha;
    final outside = params.detachedGravity == 1 ? null : _outside;
    if (outside == null) {
      for (var i = 0; i < pos.length; i++) {
        vel[i] -= pos[i] * k;
      }
      return;
    }
    final far = k * params.detachedGravity;
    for (var n = 0; n < nodeCount; n++) {
      final kn = outside[n] == 0 ? k : far;
      vel[2 * n] -= pos[2 * n] * kn;
      vel[2 * n + 1] -= pos[2 * n + 1] * kn;
    }
  }

  /// 1 for every node outside the largest connected component, when one
  /// is larger than every other and some node is outside it; else null.
  /// The links never change, so it is worked out once, when first needed.
  late final Uint8List? _outside = _outsideLargest();

  Uint8List? _outsideLargest() {
    final n = nodeCount;
    final parent = Int32List(n);
    for (var i = 0; i < n; i++) {
      parent[i] = i;
    }
    int root(int x) {
      while (parent[x] != x) {
        parent[x] = parent[parent[x]];
        x = parent[x];
      }
      return x;
    }

    for (var k = 0; k < _linkSource.length; k++) {
      final a = root(_linkSource[k]), b = root(_linkTarget[k]);
      if (a != b) parent[a] = b;
    }
    final size = Int32List(n);
    for (var i = 0; i < n; i++) {
      size[root(i)]++;
    }
    var largest = -1;
    var best = 0;
    var tied = false;
    for (var i = 0; i < n; i++) {
      if (size[i] > best) {
        best = size[i];
        largest = i;
        tied = false;
      } else if (size[i] == best) {
        tied = true;
      }
    }
    if (tied || best < 2 || best == n) return null;
    final outside = Uint8List(n);
    for (var i = 0; i < n; i++) {
      if (root(i) != largest) outside[i] = 1;
    }
    return outside;
  }

  /// d3 forceManyBody with the Barnes-Hut approximation.
  void _applyCharge(double alpha) {
    _buildTree();
    _accumulate();

    final pos = _pos;
    final vel = _vel;
    final next = _next;
    final child = _child;
    final cell = _cell;
    final stack = _stack;
    final charge = params.chargeStrength;
    final distMin2 = params.distanceMin * params.distanceMin;
    final distMax2 = params.distanceMax * params.distanceMax;
    // w²/θ² < l  ⇔  w² · (1/θ²) < l; θ = 0 → +∞: never approximate.
    final invTheta2 = 1 / (params.theta * params.theta);

    for (var i = 0; i < nodeCount; i++) {
      final xi = pos[2 * i], yi = pos[2 * i + 1];
      var vx = vel[2 * i], vy = vel[2 * i + 1];
      var sp = 0;
      stack[sp++] = 0;
      while (sp > 0) {
        final c = stack[--sp];
        final c4 = 4 * c;
        final value = cell[c4 + 2];
        if (value == 0) continue;
        var dx = cell[c4] - xi, dy = cell[c4 + 1] - yi;
        var l = dx * dx + dy * dy;
        final w = cell[c4 + 3];
        if (w * w * invTheta2 < l) {
          // Far enough: the whole cell pushes as one body at its centre.
          if (l < distMax2) {
            if (dx == 0) {
              dx = _jiggle();
              l += dx * dx;
            }
            if (dy == 0) {
              dy = _jiggle();
              l += dy * dy;
            }
            if (l < distMin2) l = math.sqrt(distMin2 * l);
            final f = value * alpha / l;
            vx += dx * f;
            vy += dy * f;
          }
          continue;
        }
        // Too close: open the cell. Sub-cells go on the stack (the first
        // quadrant on top, as d3 visits them); leaves are summed here.
        for (var q = 3; q >= 0; q--) {
          final ch = child[c4 + q];
          if (ch >= 0) {
            stack[sp++] = ch;
            continue;
          }
          if (ch == -1) continue;
          final p = -ch - 2;
          var lx = pos[2 * p] - xi, ly = pos[2 * p + 1] - yi;
          var ll = lx * lx + ly * ly;
          if (ll >= distMax2) continue;
          if (p != i || next[p] != -1) {
            if (lx == 0) {
              lx = _jiggle();
              ll += lx * lx;
            }
            if (ly == 0) {
              ly = _jiggle();
              ll += ly * ly;
            }
            if (ll < distMin2) ll = math.sqrt(distMin2 * ll);
          }
          for (var o = p; o != -1; o = next[o]) {
            if (o == i) continue;
            final f = charge * alpha / ll;
            vx += lx * f;
            vy += ly * f;
          }
        }
      }
      vel[2 * i] = vx;
      vel[2 * i + 1] = vy;
    }
  }

  /// Rebuilds the quadtree over the current positions: a square root cell
  /// around every node, points inserted in index order (d3's `add`).
  void _buildTree() {
    final pos = _pos;
    var minX = pos[0], maxX = pos[0], minY = pos[1], maxY = pos[1];
    for (var k = 2; k < pos.length; k += 2) {
      final x = pos[k], y = pos[k + 1];
      if (x < minX) minX = x;
      if (x > maxX) maxX = x;
      if (y < minY) minY = y;
      if (y > maxY) maxY = y;
    }
    var size = math.max(maxX - minX, maxY - minY);
    if (!(size > 0)) size = 1;
    _rootX0 = minX;
    _rootY0 = minY;
    _cellCount = 0;
    _newCell(size);
    for (var p = 0; p < nodeCount; p++) {
      _insert(p);
    }
  }

  int _newCell(double width) {
    if (4 * (_cellCount + 1) > _child.length) {
      // Cresce di rado (punti molto ammassati), e il buffer poi resta.
      final child = Int32List(2 * _child.length)..setAll(0, _child);
      final cell = Float64List(2 * _cell.length)..setAll(0, _cell);
      _child = child;
      _cell = cell;
    }
    final c = _cellCount++;
    final c4 = 4 * c;
    _child[c4] = -1;
    _child[c4 + 1] = -1;
    _child[c4 + 2] = -1;
    _child[c4 + 3] = -1;
    _cell[c4 + 3] = width;
    return c;
  }

  void _insert(int p) {
    final px = _pos[2 * p], py = _pos[2 * p + 1];
    var cell = 0;
    var x0 = _rootX0, y0 = _rootY0;
    var width = _cell[3];
    var depth = 0;
    while (true) {
      // Scende nel quadrante di p; `width` diventa quella del quadrante.
      width *= 0.5;
      var q = 0;
      if (px >= x0 + width) {
        q |= 1;
        x0 += width;
      }
      if (py >= y0 + width) {
        q |= 2;
        y0 += width;
      }
      depth++;
      var slot = 4 * cell + q;
      final occupant = _child[slot];
      if (occupant == -1) {
        _child[slot] = -(p + 2);
        _next[p] = -1;
        return;
      }
      if (occupant >= 0) {
        cell = occupant;
        continue;
      }
      // A leaf: same spot → join its chain; otherwise split the quadrant
      // until the two points part ways.
      final o = -occupant - 2;
      final ox = _pos[2 * o], oy = _pos[2 * o + 1];
      if ((ox == px && oy == py) || depth >= _maxDepth) {
        _next[p] = o;
        _child[slot] = -(p + 2);
        return;
      }
      while (true) {
        final split = _newCell(width);
        _child[slot] = split;
        width *= 0.5;
        final mx = x0 + width, my = y0 + width;
        final qp = (px >= mx ? 1 : 0) | (py >= my ? 2 : 0);
        final qo = (ox >= mx ? 1 : 0) | (oy >= my ? 2 : 0);
        depth++;
        if (qp != qo) {
          _child[4 * split + qo] = occupant;
          _child[4 * split + qp] = -(p + 2);
          _next[p] = -1;
          return;
        }
        if (depth >= _maxDepth) {
          _next[p] = o;
          _child[4 * split + qp] = -(p + 2);
          return;
        }
        if (qp & 1 != 0) x0 = mx;
        if (qp & 2 != 0) y0 = my;
        slot = 4 * split + qp;
      }
    }
  }

  /// Post-order (children first): each cell gets its total charge and its
  /// centre of charge, weighted by |charge| as in d3.
  void _accumulate() {
    final pos = _pos;
    final next = _next;
    final child = _child;
    final cell = _cell;
    final charge = params.chargeStrength;
    for (var c = _cellCount - 1; c >= 0; c--) {
      final c4 = 4 * c;
      var value = 0.0, weight = 0.0, sx = 0.0, sy = 0.0;
      for (var q = 0; q < 4; q++) {
        final ch = child[c4 + q];
        if (ch == -1) continue;
        double v, x, y;
        if (ch >= 0) {
          final h4 = 4 * ch;
          v = cell[h4 + 2];
          x = cell[h4];
          y = cell[h4 + 1];
        } else {
          final p = -ch - 2;
          var count = 1;
          for (var o = next[p]; o != -1; o = next[o]) {
            count++;
          }
          v = count * charge;
          x = pos[2 * p];
          y = pos[2 * p + 1];
        }
        final a = v.abs();
        if (a == 0) continue;
        value += v;
        weight += a;
        sx += a * x;
        sy += a * y;
      }
      cell[c4 + 2] = value;
      if (weight > 0) {
        cell[c4] = sx / weight;
        cell[c4 + 1] = sy / weight;
      }
    }
  }
}
