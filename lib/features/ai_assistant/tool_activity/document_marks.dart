/// What an operation changed in a document, and where: read from the
/// program's own description of it, before and after the call.
///
/// Pure, and strict on purpose: a mark says «the agent touched this, here».
/// When the position is not certain (another document, more than one
/// artboard, a picture of something else) there is no mark at all.
library;

import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show Offset, Rect, Size;

import 'package:flutter/foundation.dart' show immutable;

/// One thing the agent touched. [at] is a share of the page, 0 to 1.
@immutable
class WorkMark {
  const WorkMark(this.name, this.at);

  final String name;
  final Rect at;

  @override
  bool operator ==(Object other) =>
      other is WorkMark && other.name == name && other.at == at;

  @override
  int get hashCode => Object.hash(name, at);
}

typedef DocumentItem = ({String name, Rect at, String looks});

/// The page in front of the person and what lies on it.
@immutable
class DocumentLayout {
  const DocumentLayout({required this.page, required this.items, this.key});

  /// Which document (and slide): two layouts compare only with the same one.
  final String? key;

  /// Null when only the picture knows it (DeckCraft's slide).
  final Rect? page;
  final Map<int, DocumentItem> items;
}

/// The tool that describes the page shown, by the ones a program has.
String? inspectToolOf(Iterable<String> tools) => [
  // DeckCraft has inspect_document too, but the shapes are in the slide.
  'inspect_slide',
  'doc_inspect',
  'inspect_document',
].where(tools.contains).firstOrNull;

/// Null for a description that does not say where things are.
DocumentLayout? documentLayoutOf(String text) {
  final Object? json;
  try {
    json = jsonDecode(text);
  } on FormatException {
    return null;
  }
  if (json is! Map) return null;
  final items = <int, DocumentItem>{};

  void add(Object? entry, String boundsKey, {bool corners = false}) {
    if (entry is! Map) return;
    final id = entry['id'];
    var at = _rect(entry[boundsKey]);
    // DesignCraft writes the two corners, not a corner and a size.
    if (corners && at != null) {
      at = Rect.fromLTRB(at.left, at.top, at.width, at.height);
    }
    if (id is! int || at == null || at.isEmpty) return;
    items[id] = (
      name: _nameOf(entry),
      at: at,
      // Being selected, or having a child changed, is not a change of its own.
      looks: jsonEncode({
        for (final e in entry.entries)
          if (!const {'selected', 'children', 'expanded'}.contains(e.key))
            '${e.key}': e.value,
      }),
    );
  }

  void tree(Object? list) {
    if (list is! List) return;
    for (final entry in list) {
      if (entry is! Map) continue;
      final children = entry['children'];
      if (children is List && children.isNotEmpty) {
        tree(children);
      } else {
        add(entry, 'bounds');
      }
    }
  }

  switch (json) {
    // DeckCraft.
    case {'shapes': final List shapes, 'id': final int slide}:
      for (final s in shapes) {
        add(s, 'box');
      }
      return DocumentLayout(key: 'slide $slide', page: null, items: items);
    // DesignCraft: the picture is of the first page.
    case {'spreads': [final Map spread, ...], 'title': final title}:
      final pages = spread['pages'];
      final page = pages is List && pages.isNotEmpty && pages.first is Map
          ? _rect((pages.first as Map)['bounds'])
          : null;
      if (page == null) return null;
      for (final i in (spread['items'] as List?) ?? const []) {
        add(i, 'bounds', corners: true);
      }
      return DocumentLayout(key: '$title', page: page, items: items);
    // VectorCraft: with more artboards the picture may be of any of them.
    case {'artboards': final List artboards, 'layers': final layers}:
      if (artboards.length != 1) return null;
      final page = _rect(artboards.single);
      if (page == null) return null;
      tree(layers);
      return DocumentLayout(
        key: '${json['fileInfoTitle']}',
        page: page,
        items: items,
      );
    // PhotoCraft.
    case {
      'width': final num width,
      'height': final num height,
      'layers': final layers,
    }:
      if (width <= 0 || height <= 0) return null;
      tree(layers);
      return DocumentLayout(
        key: '${json['name']}',
        page: Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
        items: items,
      );
  }
  return null;
}

String _nameOf(Map entry) {
  for (final key in const ['name', 'text', 'kind']) {
    final value = entry[key];
    if (value is! String) continue;
    // «<Rectangle>» is how some of them say «no name of its own».
    final clean = value.replaceAll(RegExp('[<>]'), '').trim();
    if (clean.isNotEmpty) {
      return clean.length > 28 ? '${clean.substring(0, 27)}…' : clean;
    }
  }
  return '';
}

/// `{x, y, width, height}` or `[x, y, width, height]`.
Rect? _rect(Object? value) {
  final parts = switch (value) {
    {
      'x': final num x,
      'y': final num y,
      'width': final num w,
      'height': final num h,
    } =>
      [x, y, w, h],
    [final num x, final num y, final num w, final num h] => [x, y, w, h],
    _ => null,
  };
  if (parts == null || parts.any((n) => !n.isFinite)) return null;
  return Rect.fromLTWH(
    parts[0].toDouble(),
    parts[1].toDouble(),
    parts[2].toDouble(),
    parts[3].toDouble(),
  );
}

/// Whether nothing on the page moved: a save, or a change of selection. The
/// document may have got another name by it.
bool samePage(DocumentLayout before, DocumentLayout after) =>
    before.page == after.page &&
    before.items.length == after.items.length &&
    after.items.entries.every(
      (e) => before.items[e.key]?.looks == e.value.looks,
    );

/// The pointer stops here at most this many times for one picture.
const kMaxMarks = 8;

/// What is new or different in [after], oldest object first, in the
/// document's own units. Empty when the two are not of the same page.
List<DocumentItem> changedItems(DocumentLayout before, DocumentLayout after) {
  if (before.key != after.key || before.page != after.page) return const [];
  final ids = [
    for (final e in after.items.entries)
      if (before.items[e.key]?.looks != e.value.looks) e.key,
  ]..sort();
  return [
    for (final id in ids.skip(math.max(0, ids.length - kMaxMarks)))
      after.items[id]!,
  ];
}

/// [items] as shares of the [picture] of the page. Empty when the picture
/// has not the shape of the page: it shows something else.
List<WorkMark> marksOnPicture(
  List<DocumentItem> items,
  DocumentLayout layout,
  Size? picture,
) {
  if (picture == null || picture.isEmpty) return const [];
  // Without a page of its own the picture is taken at one pixel per point.
  final page = layout.page ?? Offset.zero & picture;
  if (page.isEmpty) return const [];
  final ratio = (page.width / page.height) / (picture.width / picture.height);
  if ((ratio - 1).abs() > 0.02) return const [];
  const whole = Rect.fromLTWH(0, 0, 1, 1);
  return [
    for (final item in items)
      if (Rect.fromLTRB(
            (item.at.left - page.left) / page.width,
            (item.at.top - page.top) / page.height,
            (item.at.right - page.left) / page.width,
            (item.at.bottom - page.top) / page.height,
          )
          case final at when at.overlaps(whole))
        WorkMark(item.name, at.intersect(whole)),
  ];
}

/// The size written in a PNG; null for any other file.
Size? pngSize(Uint8List bytes) {
  const signature = [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a];
  if (bytes.length < 24) return null;
  for (var i = 0; i < signature.length; i++) {
    if (bytes[i] != signature[i]) return null;
  }
  final data = ByteData.sublistView(bytes);
  return Size(data.getUint32(16).toDouble(), data.getUint32(20).toDouble());
}

/// Where the open window of a program shows its document.
@immutable
class WindowView {
  const WindowView({
    required this.window,
    required this.canvas,
    required this.center,
    required this.zoom,
  });

  /// In the window's own points.
  final Size window;
  final Rect canvas;

  /// The point of the document in the middle of [canvas].
  final ({double x, double y}) center;
  final double zoom;

  /// [at], from the document to the window. Null when it is out of sight.
  Rect? place(Rect at) {
    final seen = Rect.fromLTRB(
      canvas.center.dx + (at.left - center.x) * zoom,
      canvas.center.dy + (at.top - center.y) * zoom,
      canvas.center.dx + (at.right - center.x) * zoom,
      canvas.center.dy + (at.bottom - center.y) * zoom,
    );
    return seen.overlaps(canvas) ? seen.intersect(canvas) : null;
  }
}

/// Read from the `ui_inspect` of VectorCraft and DesignCraft. Null for a
/// turned canvas, a second document window, a dialog in front, or a program
/// that does not say it (PhotoCraft does not say where its canvas is).
WindowView? windowViewOf(String text) {
  final Object? json;
  try {
    json = jsonDecode(text);
  } on FormatException {
    return null;
  }
  if (json case {
    'window': [final num w, final num h],
    // x, y, width and height, measured against the real window.
    'canvasRect': final List canvasRect,
    'view': {
      'center': {'x': final num x, 'y': final num y},
      'zoom': final num zoom,
      'rotation': 0 || 0.0,
    },
  } when zoom > 0) {
    final canvas = _rect(canvasRect);
    if (canvas == null || canvas.isEmpty) return null;
    return WindowView(
      window: Size(w.toDouble(), h.toDouble()),
      canvas: canvas,
      center: (x: x.toDouble(), y: y.toDouble()),
      zoom: zoom.toDouble(),
    );
  }
  // DesignCraft: the point of the spread in the corner of the canvas. Only
  // the first page, the one the marks speak of.
  if (json case {
    'window': [final num w, final num h],
    'canvasRect': final List canvasRect,
    'currentPage': 0,
    'dialog': null,
    'view': {
      'origin': {'x': final num x, 'y': final num y},
      'zoom': final num zoom,
      'rotation': 0 || 0.0,
    },
  } when zoom > 0) {
    final canvas = _rect(canvasRect);
    if (canvas == null || canvas.isEmpty) return null;
    return WindowView(
      window: Size(w.toDouble(), h.toDouble()),
      canvas: canvas,
      center: (x: x + canvas.width / 2 / zoom, y: y + canvas.height / 2 / zoom),
      zoom: zoom.toDouble(),
    );
  }
  return null;
}
