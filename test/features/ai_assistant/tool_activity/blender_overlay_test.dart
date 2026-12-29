import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/features/ai_assistant/tool_activity/blender_overlay.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('only a Blender on this machine', () {
    expect(BlenderOverlay.of(const {})!.port, 9876);
    expect(BlenderOverlay.of(const {'BLENDER_PORT': '9900'})!.port, 9900);
    expect(BlenderOverlay.of(const {'BLENDER_PORT': 'x'})!.port, 9876);
    expect(BlenderOverlay.of(const {'BLENDER_HOST': '192.168.1.5'}), isNull);
  });

  test('no text of the agent can become code', () {
    const nasty = "'); import os; os.system('x') #";
    final script = blenderOverlayScript('begin', nasty);
    expect(script, isNot(contains('os.system')));
    final sent = RegExp(r"b64decode\('([^']+)'\)").firstMatch(script)![1]!;
    expect(jsonDecode(utf8.decode(base64Decode(sent))), {
      'step': 'begin',
      'label': 'BrainiacPlus · $nasty',
    });
  });

  Future<(ServerSocket, List<Map>)> addon(String? answer) async {
    final asked = <Map>[];
    final server = await ServerSocket.bind('127.0.0.1', 0);
    addTearDown(server.close);
    server.listen((s) {
      final text = StringBuffer();
      s.listen((bytes) {
        text.write(utf8.decode(bytes, allowMalformed: true));
        try {
          asked.add(jsonDecode('$text') as Map);
        } on FormatException {
          return;
        }
        if (answer == null) return;
        // In two parts, as a real socket may.
        s.write(answer.substring(0, 5));
        Timer(const Duration(milliseconds: 20), () {
          s.write(answer.substring(5));
        });
      }, onError: (_) {});
    });
    return (server, asked);
  }

  test('asks the addon and believes its answer', () async {
    final (server, asked) = await addon('{"status": "success"}');
    final overlay = BlenderOverlay(port: server.port);
    expect(await overlay.begin('cube'), isTrue);
    expect(await overlay.end('cube', ok: true), isTrue);
    expect(asked.map((a) => a['type']), ['execute_code', 'execute_code']);
  });

  test('an error, a silence or a closed port is a no', () async {
    final (refuses, _) = await addon('{"status": "error"}');
    expect(await BlenderOverlay(port: refuses.port).begin('x'), isFalse);
    final (silent, _) = await addon(null);
    expect(await BlenderOverlay(port: silent.port).begin('x'), isFalse);
    final (gone, _) = await addon(null);
    final port = gone.port;
    await gone.close();
    expect(await BlenderOverlay(port: port).begin('x'), isFalse);
  });
}
