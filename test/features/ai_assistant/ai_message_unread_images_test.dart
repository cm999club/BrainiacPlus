// A user message remembers which of its images no model read, and why
// (spec 2026-11-20-images-settings, phase 3): reason codes, never labels,
// so a change of copy never rewrites history; files written before load
// unchanged.
import 'dart:convert';

import 'package:brainiac_plus/features/ai_assistant/models/ai_message.dart';
import 'package:brainiac_plus/features/ai_assistant/models/unread_image.dart';
import 'package:flutter_test/flutter_test.dart';

/// What a chat file holds after a trip through the disk.
Map<String, dynamic> _wire(AiMessage m) =>
    jsonDecode(jsonEncode(m.toJson())) as Map<String, dynamic>;

void main() {
  test('the reasons survive the history file', () {
    final asked = userMessage(
      'cosa vedi?',
      filesPaths: const ['/a/x.png'],
      unreadImages: const {'/a/x.png': UnreadImageReason.noReader},
    );
    final json = _wire(asked);
    expect(json['unreadImages'], {'/a/x.png': 'noReader'});
    final back = AiMessage.fromJson(json);
    expect(back.unreadImages, {'/a/x.png': UnreadImageReason.noReader});
    expect(back.filesPaths, ['/a/x.png']);
  });

  test('every reason round-trips by its name', () {
    final asked = userMessage(
      'guarda',
      unreadImages: {
        for (final r in UnreadImageReason.values) '/a/${r.name}.png': r,
      },
    );
    expect(AiMessage.fromJson(_wire(asked)).unreadImages, asked.unreadImages);
  });

  test('a message written before has none, and writes none', () {
    final old = AiMessage.fromJson({
      'id': '1',
      'role': 'user',
      'content': 'ciao',
      'timestamp': '2026-11-01T10:00:00.000',
      'filesPaths': ['/a/x.png'],
    });
    expect(old.unreadImages, isNull);
    expect(old.toJson().containsKey('unreadImages'), isFalse);
    expect(userMessage('ciao').toJson().containsKey('unreadImages'), isFalse);
  });

  test('a reason this build does not know is dropped', () {
    final back = AiMessage.fromJson({
      'id': '1',
      'role': 'user',
      'content': 'guarda',
      'timestamp': '2026-11-20T10:00:00.000',
      'unreadImages': {
        '/a/x.png': 'noReader',
        '/a/y.png': 'blurry',
        '/a/z.png': 42,
      },
    });
    expect(back.unreadImages, {'/a/x.png': UnreadImageReason.noReader});
  });

  test('nothing readable left: no map', () {
    final back = AiMessage.fromJson({
      'id': '1',
      'role': 'user',
      'content': 'guarda',
      'timestamp': '2026-11-20T10:00:00.000',
      'unreadImages': {'/a/y.png': 'blurry'},
    });
    expect(back.unreadImages, isNull);
    final notAMap = AiMessage.fromJson({
      'id': '1',
      'role': 'user',
      'content': 'guarda',
      'timestamp': '2026-11-20T10:00:00.000',
      'unreadImages': ['noReader'],
    });
    expect(notAMap.unreadImages, isNull);
  });
}
