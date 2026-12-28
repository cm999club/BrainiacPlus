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
import base64, json, sys, time, types
import bpy
call = json.loads(base64.b64decode('__CALL__'))
m = sys.modules.setdefault('brainiacplus_overlay', types.ModuleType('brainiacplus_overlay'))
if not hasattr(m, 'draw'):
    if bpy.app.version < (3, 4):
        raise RuntimeError('Blender too old for the overlay')
    import blf, gpu
    from bpy_extras.view3d_utils import location_3d_to_region_2d
    from gpu_extras.batch import batch_for_shader
    from mathutils import Vector
    m.label, m.until, m.targets, m.watching, m.handle = '', 0, set(), False, None
    VIOLET, NIGHT, TAG = (.78, .36, 1, 1), (.13, .05, .25, .95), (.45, .13, .75, .95)

    def uid(block):
        # Blender 4.2 renamed it.
        return getattr(block, 'session_uid', None) or getattr(block, 'session_uuid', None) or block.name

    def box(x0, y0, x1, y1, color, t=None):
        shader = gpu.shader.from_builtin('UNIFORM_COLOR')
        shader.bind()
        shader.uniform_float('color', color)
        bars = [(x0, y0, x1, y1)] if t is None else [
            (x0, y0, x1, y0 + t), (x0, y1 - t, x1, y1),
            (x0, y0, x0 + t, y1), (x1 - t, y0, x1, y1)]
        for a, b, c, d in bars:
            batch_for_shader(shader, 'TRI_FAN', {'pos': [(a, b), (c, b), (c, d), (a, d)]}).draw(shader)

    def text(x, y, size, words, back, s):
        blf.size(0, size * s)
        w, h = blf.dimensions(0, words)
        box(x, y, x + w + 20 * s, y + h + 16 * s, back)
        blf.color(0, 1, 1, 1, 1)
        blf.position(0, x + 10 * s, y + 8 * s, 0)
        blf.draw(0, words)
        return (x, y, x + w + 20 * s, y + h + 16 * s)

    def draw():
        if time.time() > m.until:
            return
        region, view = bpy.context.region, bpy.context.region_data
        s = bpy.context.preferences.system.ui_scale
        gpu.state.blend_set('ALPHA')
        box(2 * s, 2 * s, region.width - 2 * s, region.height - 2 * s, VIOLET, 3 * s)
        tags = []
        # By id, not by name: a new object is often renamed right after.
        for o in [o for o in bpy.context.view_layer.objects if uid(o) in m.targets][:12]:
            if not o.visible_get():
                continue
            at = [location_3d_to_region_2d(region, view, o.matrix_world @ Vector(c)) for c in o.bound_box]
            at = [p for p in at if p]
            if not at:
                continue
            x0, x1 = min(p.x for p in at) - 8 * s, max(p.x for p in at) + 8 * s
            y0, y1 = min(p.y for p in at) - 8 * s, max(p.y for p in at) + 8 * s
            box(x0, y0, x1, y1, VIOLET, 2 * s)
            tags.append((x0, y1 + 4 * s, o.name))
        placed = []
        for x, y, name in sorted(tags, key=lambda g: g[1])[:6]:
            while any(abs(x - a) < 140 * s and b - 26 * s < y < d + 2 * s for a, b, c, d in placed):
                y += 6 * s
            placed.append(text(x, y, 12, name, TAG, s))
        text(16 * s, 16 * s, 14, m.label, NIGHT, s)
        gpu.state.blend_set('NONE')

    def refresh():
        for window in bpy.context.window_manager.windows:
            for area in window.screen.areas:
                if area.type == 'VIEW_3D':
                    area.tag_redraw()

    def tick():
        refresh()
        if time.time() <= m.until:
            return .5
        if m.handle is not None:
            bpy.types.SpaceView3D.draw_handler_remove(m.handle, 'WINDOW')
            m.handle = None
        return None

    def changed(scene, graph):
        if not m.watching:
            return
        for u in graph.updates:
            if isinstance(u.id, bpy.types.Object) and (u.is_updated_transform or u.is_updated_geometry):
                m.targets.add(uid(u.id.original))
    m.draw, m.refresh, m.tick, m.changed = draw, refresh, tick, changed

m.label = call['label']
if call['step'] == 'begin':
    bpy.context.view_layer.update()
    m.targets, m.watching, m.until = set(), True, time.time() + 130
    if m.changed not in bpy.app.handlers.depsgraph_update_post:
        bpy.app.handlers.depsgraph_update_post.append(m.changed)
else:
    bpy.context.view_layer.update()
    m.watching, m.until = False, time.time() + 6
    if m.changed in bpy.app.handlers.depsgraph_update_post:
        bpy.app.handlers.depsgraph_update_post.remove(m.changed)
if m.handle is None:
    m.handle = bpy.types.SpaceView3D.draw_handler_add(m.draw, (), 'WINDOW', 'POST_PIXEL')
if not bpy.app.timers.is_registered(m.tick):
    bpy.app.timers.register(m.tick)
m.refresh()
''';
