import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// Shows in the Blender the person has open what the agent is doing there: a
/// frame around the 3D view, a label with the operation, and the objects the
/// operation really changed (Blender's own dependency graph says which).
///
/// It talks to the BlenderMCP addon, the same one the agent uses, on this
/// machine only. It draws over the view and never touches the scene: nothing
/// to undo, nothing saved in the file, and it goes away by itself.
class BlenderOverlay {
  const BlenderOverlay({this.host = '127.0.0.1', this.port = 9876});

  /// Where [environment] says the addon listens (`BLENDER_HOST`,
  /// `BLENDER_PORT`, as blender-mcp reads them). Null off this machine.
  static BlenderOverlay? of(Map<String, String> environment) {
    final host = environment['BLENDER_HOST'] ?? '127.0.0.1';
    if (!const {'127.0.0.1', 'localhost', '::1'}.contains(host)) return null;
    return BlenderOverlay(
      host: host,
      port: int.tryParse(environment['BLENDER_PORT'] ?? '') ?? 9876,
    );
  }

  final String host;
  final int port;

  /// Before the operation: the frame and [label]. False when Blender is
  /// closed or the addon does not answer: then nobody claims to be in it.
  Future<bool> begin(String label) =>
      _send('begin', label, const Duration(milliseconds: 700));

  /// After it: what changed stays marked for a few seconds.
  Future<bool> end(String label, {required bool ok}) =>
      _send(ok ? 'end' : 'failed', label, const Duration(seconds: 5));

  Future<bool> _send(String step, String label, Duration limit) async {
    Socket? socket;
    try {
      return await () async {
        final s = socket = await Socket.connect(host, port, timeout: limit);
        s.write(
          jsonEncode({
            'type': 'execute_code',
            'params': {'code': blenderOverlayScript(step, label)},
          }),
        );
        await s.flush();
        final reply = StringBuffer();
        await for (final part in utf8.decoder.bind(s)) {
          reply.write(part);
          try {
            final said = jsonDecode('$reply');
            return said is Map && said['status'] == 'success';
          } on FormatException {
            // Not whole yet.
          }
        }
        return false;
      }().timeout(limit);
    } on Exception {
      // Closed, busy, another program on the port: the work goes on.
      return false;
    } finally {
      socket?.destroy();
    }
  }
}

/// The Python that [BlenderOverlay] runs. The label travels as base64 of
/// JSON, so no text of the agent's can become code.
String blenderOverlayScript(String step, String label) => _script.replaceFirst(
  '__CALL__',
  base64Encode(
    utf8.encode(jsonEncode({'step': step, 'label': 'BrainiacPlus · $label'})),
  ),
);

const _script = r'''
import base64, json, math, sys, time, types
import bpy
call = json.loads(base64.b64decode('__CALL__'))
m = sys.modules.setdefault('brainiacplus_overlay_2', types.ModuleType('brainiacplus_overlay_2'))
if not hasattr(m, 'draw'):
    if bpy.app.version < (3, 4):
        raise RuntimeError('Blender too old for the overlay')
    import blf, gpu
    from bpy_extras.view3d_utils import location_3d_to_region_2d
    from gpu_extras.batch import batch_for_shader
    from mathutils import Vector
    m.label, m.until, m.targets, m.watching, m.handle = '', 0, [], False, None
    m.working, m.since, m.at = False, 0, {}
    VIOLET, PINK, WHITE = (.66, .33, 1), (.96, .35, .86), (1, 1, 1)
    NIGHT = (.07, .04, .14)
    # One stop of the pointer: the way there, then the press.
    TRAVEL, STAY, STOPS = .55, .35, 8

    def uid(block):
        # Blender 4.2 renamed it.
        return getattr(block, 'session_uid', None) or getattr(block, 'session_uuid', None) or block.name

    def fill(points, color, alpha=1):
        shader = gpu.shader.from_builtin('UNIFORM_COLOR')
        shader.bind()
        shader.uniform_float('color', (*color, alpha))
        batch_for_shader(shader, 'TRIS', {'pos': points}).draw(shader)

    def line(points, color, alpha=1, width=2):
        # The polyline shader smooths its own edges.
        shader = gpu.shader.from_builtin('POLYLINE_UNIFORM_COLOR')
        shader.bind()
        shader.uniform_float('viewportSize', gpu.state.viewport_get()[2:])
        shader.uniform_float('lineWidth', width)
        shader.uniform_float('color', (*color, alpha))
        batch_for_shader(shader, 'LINE_STRIP', {'pos': [(x, y, 0) for x, y in points]}).draw(shader)

    def rounded(x0, y0, x1, y1, r):
        r = max(0, min(r, (x1 - x0) / 2, (y1 - y0) / 2))
        out = []
        for cx, cy, a in ((x1 - r, y1 - r, 0), (x0 + r, y1 - r, 90), (x0 + r, y0 + r, 180), (x1 - r, y0 + r, 270)):
            for i in range(9):
                t = math.radians(a + i * 11.25)
                out.append((cx + r * math.cos(t), cy + r * math.sin(t)))
        return out + out[:1]

    def circle(x, y, r):
        return [(x + r * math.cos(i * math.pi / 16), y + r * math.sin(i * math.pi / 16)) for i in range(33)]

    def solid(points, color, alpha=1):
        # Any of our shapes seen from inside is a fan around its middle.
        cx = sum(p[0] for p in points) / len(points)
        cy = sum(p[1] for p in points) / len(points)
        fill([q for a, b in zip(points, points[1:]) for q in ((cx, cy), a, b)], color, alpha)

    def pill(x, y, words, size, s, back, alpha=1, dot=None):
        blf.size(0, size * s)
        w, h = blf.dimensions(0, words)[0], size * .74 * s
        lead = 16 * s if dot is not None else 0
        x1, y1 = x + w + lead + 22 * s, y + h + 14 * s
        for grow, a in ((5, .06), (3, .10), (1, .14)):
            g = grow * s
            solid(rounded(x - g, y - g - 2 * s, x1 + g, y1 + g - 2 * s, 99 * s), (0, 0, 0), a * alpha)
        shape = rounded(x, y, x1, y1, 10 * s)
        solid(shape, back, .94 * alpha)
        line(shape, WHITE, .22 * alpha, 1.2 * s)
        if dot is not None:
            solid(circle(x + 14 * s, (y + y1) / 2, 3.6 * s), PINK, alpha)
            line(circle(x + 14 * s, (y + y1) / 2, (3.6 + 5 * dot) * s), PINK, (1 - dot) * alpha, 1.4 * s)
        blf.color(0, 1, 1, 1, alpha)
        blf.position(0, x + 11 * s + lead, y + 7 * s, 0)
        blf.draw(0, words)
        # Drawing text leaves its own blending behind.
        gpu.state.blend_set('ALPHA')
        return (x, y, x1, y1)

    # A mouse arrow with soft corners, its tip in the origin.
    CORNERS = [(0, 0), (4.6, -20.4), (9.4, -12.2), (18.6, -10.2)]

    def arrow(x, y, s):
        out, n = [], len(CORNERS)
        for i, (px, py) in enumerate(CORNERS):
            for (qx, qy), way in ((CORNERS[i - 1], 1), (CORNERS[(i + 1) % n], -1)):
                d = math.hypot(qx - px, qy - py)
                k = 2.6 / d
                end = (px + (qx - px) * k, py + (qy - py) * k)
                curve = [((1 - t) ** 2 * end[0] + 2 * (1 - t) * t * px + t * t * (px + end[0]) / 2,
                          (1 - t) ** 2 * end[1] + 2 * (1 - t) * t * py + t * t * (py + end[1]) / 2)
                         for t in (0, .33, .66, .9)]
                out += curve if way == 1 else curve[::-1]
        out.append(out[0])
        return [(x + a * s, y + b * s) for a, b in out]

    def pointer(x, y, s, press):
        k = s * 1.25 * (1 - .12 * press)
        for d, a in ((4, .07), (2.4, .10), (1, .12)):
            line(arrow(x, y - 3 * s, k), (0, 0, 0), a, (3 + d * 2) * s)
        shape = arrow(x, y, k)
        solid_arrow(shape, VIOLET)
        line(shape, WHITE, 1, 2.2 * s)

    def solid_arrow(points, color):
        # Not convex: a fan from the inner corner reaches every edge.
        hub = points[len(points) // 4 * 2 + 4]
        fill([q for a, b in zip(points, points[1:]) for q in (hub, a, b)], color)

    def ease(t):
        return 1 - (1 - min(max(t, 0), 1)) ** 3

    def frame_of(o, region, view, s):
        at = [location_3d_to_region_2d(region, view, o.matrix_world @ Vector(c)) for c in o.bound_box]
        at = [p for p in at if p]
        if not at:
            return None
        pad = 9 * s
        return (min(p.x for p in at) - pad, min(p.y for p in at) - pad,
                max(p.x for p in at) + pad, max(p.y for p in at) + pad)

    def draw():
        now = time.time()
        if now > m.until:
            return
        region, view = bpy.context.region, bpy.context.region_data
        s = bpy.context.preferences.system.ui_scale
        pulse = (now * .9) % 1
        gpu.state.blend_set('ALPHA')
        edge = rounded(4 * s, 4 * s, region.width - 4 * s, region.height - 4 * s, 14 * s)
        for w, a in ((14, .07), (8, .12)):
            line(edge, VIOLET, a, w * s)
        line(edge, VIOLET, .95, 2.4 * s)

        # By id, not by name: a new object is often renamed right after.
        by = {uid(o): o for o in bpy.context.view_layer.objects if o.visible_get()}
        seen = []
        for i, key in enumerate(m.targets[-STOPS:]):
            f = frame_of(by[key], region, view, s) if key in by else None
            if f:
                seen.append((i, by[key].name, f))
        # The pointer goes over what changed, in the order it changed.
        t = now - m.since
        step = TRAVEL + STAY
        stop = min(int(t / step), len(seen) - 1) if seen and not m.working else -1
        placed = []
        for n, (i, name, (x0, y0, x1, y1)) in enumerate(seen):
            shown = ease((t - n * step - TRAVEL * .7) / .25) if not m.working else 1
            if shown <= 0:
                continue
            now_here = n == stop
            shape = rounded(x0, y0, x1, y1, 12 * s)
            if now_here:
                solid(shape, VIOLET, .10 * shown)
                line(shape, VIOLET, .16 * shown, 9 * s)
            line(shape, VIOLET, (1 if now_here else .6) * shown, 2.2 * s)
            x, y = x0, y1 + 7 * s
            while any(abs(x - a) < 130 * s and b - 26 * s < y < d + 4 * s for a, b, c, d in placed):
                y += 6 * s
            placed.append(pill(x, y, name, 11, s, VIOLET, shown))

        home = (region.width * .5, 112 * s)
        old = m.at.get(region.as_pointer(), home)
        if stop >= 0:
            x0, y0, x1, y1 = seen[stop][2]
            goal = ((x0 + x1) / 2, (y0 + y1) / 2)
            if stop:
                x0, y0, x1, y1 = seen[stop - 1][2]
                old = ((x0 + x1) / 2, (y0 + y1) / 2)
            k = ease((t - stop * step) / TRAVEL)
            here = (old[0] + (goal[0] - old[0]) * k, old[1] + (goal[1] - old[1]) * k)
            after = t - stop * step - TRAVEL
            if stop == len(seen) - 1 and after > STAY:
                m.at[region.as_pointer()] = goal
            press = math.sin(min(max(after / STAY, 0), 1) * math.pi)
            if 0 < after < .6:
                line(circle(*goal, (8 + 34 * ease(after / .6)) * s), PINK, 1 - after / .6, 3 * s)
        else:
            here, press = old, 0
        here = (min(max(here[0], 12 * s), region.width - 30 * s), min(max(here[1], 40 * s), region.height - 12 * s))
        pointer(*here, s, press)
        pill(here[0] + 20 * s, here[1] - 44 * s, 'BrainiacPlus', 11, s, VIOLET)
        blf.size(0, 13 * s)
        wide = blf.dimensions(0, m.label)[0] + 38 * s
        pill(max(16 * s, (region.width - wide) / 2), 18 * s, m.label, 13, s, NIGHT, 1, pulse if m.working else 0)
        gpu.state.blend_set('NONE')

    def refresh():
        for window in bpy.context.window_manager.windows:
            for area in window.screen.areas:
                if area.type == 'VIEW_3D':
                    area.tag_redraw()

    def tick():
        refresh()
        now = time.time()
        if now <= m.until:
            moving = m.working or now - m.since < min(len(m.targets), STOPS) * (TRAVEL + STAY) + .7
            return 1 / 40 if moving else .5
        if m.handle is not None:
            bpy.types.SpaceView3D.draw_handler_remove(m.handle, 'WINDOW')
            m.handle = None
        return None

    def changed(scene, graph):
        if not m.watching:
            return
        for u in graph.updates:
            if isinstance(u.id, bpy.types.Object) and (u.is_updated_transform or u.is_updated_geometry):
                key = uid(u.id.original)
                if key not in m.targets:
                    m.targets.append(key)
    m.draw, m.refresh, m.tick, m.changed = draw, refresh, tick, changed
    m.stops, m.stop_time = STOPS, TRAVEL + STAY

m.label = call['label']
bpy.context.view_layer.update()
if call['step'] == 'begin':
    m.targets, m.watching, m.working, m.until = [], True, True, time.time() + 130
    if m.changed not in bpy.app.handlers.depsgraph_update_post:
        bpy.app.handlers.depsgraph_update_post.append(m.changed)
else:
    m.watching, m.working, m.since = False, False, time.time()
    m.until = m.since + 6 + min(len(m.targets), m.stops) * m.stop_time
    if m.changed in bpy.app.handlers.depsgraph_update_post:
        bpy.app.handlers.depsgraph_update_post.remove(m.changed)
if m.handle is None:
    m.handle = bpy.types.SpaceView3D.draw_handler_add(m.draw, (), 'WINDOW', 'POST_PIXEL')
if not bpy.app.timers.is_registered(m.tick):
    bpy.app.timers.register(m.tick)
m.refresh()
''';
