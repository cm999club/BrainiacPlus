import 'dart:io';

import 'package:flutter/services.dart';

import 'system_open.dart';

/// Azioni sui file che escono dall'app: copia del percorso, copia del file
/// negli appunti (incollabile in un file manager) e trascinamento verso
/// un'altra app. Il canale nativo `brainiac/files` esiste solo nel runner
/// Linux: altrove ogni chiamata dà false, mai un'eccezione.
class FileTransfer {
  FileTransfer._();

  static const MethodChannel _channel = MethodChannel('brainiac/files');

  /// True solo dove c'è il runner che sa copiare file e trascinarli.
  static bool get nativeHere => Platform.isLinux;

  /// Copia il percorso come testo. False se gli appunti rifiutano.
  static Future<bool> copyPath(String path) async {
    try {
      await Clipboard.setData(ClipboardData(text: path));
      return true;
    } on PlatformException {
      return false;
    }
  }

  /// Mette i file negli appunti come `text/uri-list`: un file manager li
  /// incolla con Ctrl+V. False se il runner non c'è o rifiuta.
  static Future<bool> copyFiles(List<String> paths) =>
      _invoke('copyFileUris', {'paths': paths});

  /// Avvia un trascinamento del file verso un'altra app, dal gesto in corso.
  /// False se il runner non c'è o non trova il premere che lo ha iniziato.
  static Future<bool> startDrag(String path) =>
      _invoke('startFileDrag', {'path': path});

  /// Apre la cartella del file nel file manager del sistema.
  static Future<bool> revealFolder(String path) =>
      openWithSystem(File(path).parent.path);

  static Future<bool> _invoke(String method, Map<String, Object?> args) async {
    if (!nativeHere) return false;
    try {
      return await _channel.invokeMethod<bool>(method, args) ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }
}
