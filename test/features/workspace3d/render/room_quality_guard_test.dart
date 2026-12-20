// La guardia del costo adattivo (piano «giro dei concorrenti», task 3):
// i numeri della qualità stanno in una tabella sola,
// `render/room_quality.dart`, come quelli del modello stanno in
// `ModelProfiles.defaults`. Nessuno spicchio scritto a mano nelle forme,
// nessun ritmo dello strato vivo o del Core scritto altrove.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

const _root = 'lib/features/workspace3d';

/// [source] senza le righe di commento: una riga che spiega la regola la
/// può nominare.
String _code(String source) =>
    source.split('\n').where((l) => !l.trimLeft().startsWith('//')).join('\n');

/// Le chiamate a [fn] con un letterale numerico fra gli argomenti.
final _literalTessellation = RegExp(
  r'_(cylinder|sphere|torus)\(([^()]|\([^()]*\))*\b\d+(\.\d+)?\b',
);

/// `liveFps:` o `coreFps:` seguiti da un numero.
final _literalFps = RegExp(r'\b(liveFps|coreFps)\s*:\s*\d');

/// Una costante di fotogrammi al secondo della stanza scritta fuori dalla
/// tabella (com'era `kRoomCoreFps = 30`).
final _fpsConstant = RegExp(r'\bconst\s+k\w*Fps\s*=\s*\d');

List<String> tessellationViolations(String source) => [
  for (final m in _literalTessellation.allMatches(_code(source))) m[0]!,
];

List<String> fpsViolations(String source) {
  final code = _code(source);
  return [
    for (final m in _literalFps.allMatches(code)) m[0]!,
    for (final m in _fpsConstant.allMatches(code)) m[0]!,
  ];
}

void main() {
  test('la guardia riconosce quello che vieta', () {
    expect(tessellationViolations('_cylinder(shape.size, 24)'), isNotEmpty);
    expect(tessellationViolations('_sphere(s, 16, 10)'), isNotEmpty);
    expect(tessellationViolations('_torus(s, d.major, 10)'), isNotEmpty);
    expect(
      tessellationViolations('_cylinder(shape.size, detail.cylinder)'),
      isEmpty,
    );
    expect(tessellationViolations('// _sphere(s, 16, 10)'), isEmpty);
    expect(fpsViolations('liveFps: 30,'), isNotEmpty);
    expect(fpsViolations('const kRoomCoreFps = 30;'), isNotEmpty);
    expect(fpsViolations('liveFps: spec.liveFps,'), isEmpty);
  });

  test('le forme leggono spicchi e anelli solo dal livello', () {
    final source = File('$_root/render/shape_mesh.dart').readAsStringSync();
    expect(tessellationViolations(source), isEmpty);
  });

  test('i fotogrammi al secondo della stanza stanno solo nella tabella', () {
    final found = <String>[];
    for (final f in Directory(_root).listSync(recursive: true)) {
      if (f is! File || !f.path.endsWith('.dart')) continue;
      if (f.path.endsWith('render/room_quality.dart')) continue;
      for (final v in fpsViolations(f.readAsStringSync())) {
        found.add('${f.path}: $v');
      }
    }
    expect(found, isEmpty);
  });
}
