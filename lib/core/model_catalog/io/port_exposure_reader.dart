import 'dart:io';

import 'package:path/path.dart' as p;

import '../port_exposure.dart';

/// Whether ComfyUI's [port] listens on every interface, from
/// `/proc/net/tcp` and `/proc/net/tcp6` (under [procRoot], a temporary
/// folder in tests). Linux only: where those files are missing (macOS) or
/// unreadable they count as empty, and no answer is never an alarm. Read
/// without root, and nothing leaves the machine.
Future<bool> comfyListensEverywhere(
  int port, {
  String procRoot = '/proc',
}) async {
  Future<String> read(String name) async {
    try {
      return await File(p.join(procRoot, 'net', name)).readAsString();
    } on FileSystemException {
      return '';
    }
  }

  final tables = await Future.wait([read('tcp'), read('tcp6')]);
  return listensEverywhere(tables[0], tables[1], port);
}
