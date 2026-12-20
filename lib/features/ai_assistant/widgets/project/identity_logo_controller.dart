import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:path/path.dart' as p;

import '../../../../core/services/logo_raster.dart';
import '../../../../core/services/svg_to_png.dart';
import '../../services/project_identity_service.dart';

/// A logo file chosen or dropped: its bytes (at most one byte over the
/// 4 MB the Kit accepts, which is how an oversized file is told) and the
/// file's name, which tells an SVG from a raster.
typedef PickedLogo = ({Uint8List bytes, String name});

/// What the form had said about itself before a logo import touched it:
/// put back when the import's own new `identity.json` has to go away again.
typedef IdentitySaveState = ({
  ProjectIdentity baseline,
  bool saved,
  bool failed,
});

/// What a logo operation needs from the outside, read once when it starts —
/// before anything is awaited — so a panel closed meanwhile still writes
/// through the same service and still tells the shared identity.
class IdentityLogoDeps {
  const IdentityLogoDeps({
    required this.projectPath,
    required this.service,
    required this.converter,
    required this.reload,
    required this.persist,
    required this.onSaved,
  });

  final String projectPath;
  final ProjectIdentityService service;
  final SvgToPng converter;

  /// Makes the shared identity read the file again; may throw once nobody
  /// watches it any more.
  final VoidCallback reload;

  /// Writes the form (with the logo and the ledger the disk holds).
  final Future<bool> Function() persist;
  final VoidCallback? onSaved;
}

/// The panel as the logo block sees it: the form's state, which the block
/// reads and, for an import that creates the identity, moves.
abstract interface class IdentityLogoHost {
  IdentityLogoDeps deps();

  /// A save of the form is under way: no logo operation starts meanwhile.
  bool get saving;
  bool get hasUnsavedEdits;
  bool get formOk;

  /// The logo files the shared identity holds now.
  IdentityLogo? get logo;

  /// The test seam of the file chooser; null for the system's.
  Future<PickedLogo?> Function()? get pickOverride;

  IdentitySaveState saveState();
  void restoreSaveState(IdentitySaveState state);

  /// The import wrote the form while creating `identity.json`: it is saved.
  void markSaved();

  /// The question before the last logo file goes; false when declined.
  Future<bool> confirmRemove({required bool both});
}

/// The logo block of the Identity panel: choosing a file (picked or
/// dropped), importing it, converting the SVG to PNG, taking it away, and
/// what the block shows meanwhile — busy, dragging, the message, the SVG's
/// size, whether `rsvg-convert` is there. It owns none of the form.
class IdentityLogoController extends ChangeNotifier {
  /// The language of the messages; the panel sets it at each build.
  AppLocalizations l10n = italianL10n;

  IdentityLogoController(this._host);

  final IdentityLogoHost _host;
  bool _disposed = false;

  static const extensions = ['png', 'jpg', 'jpeg', 'webp', 'svg'];

  bool _busy = false;
  bool _dragging = false;
  String? _message;
  int? _svgBytes;
  String? _rsvg;

  /// A logo operation is under way.
  bool get busy => _busy;

  /// Nothing may start: a logo operation or a save of the form is under way.
  bool get blocked => _busy || _host.saving;

  bool get dragging => _dragging;
  String? get message => _message;
  int? get svgBytes => _svgBytes;

  /// Where `rsvg-convert` is, looked up once per panel open; null without
  /// it, and then there is no «Converti in PNG».
  String? get rsvg => _rsvg;

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  /// Starts again for the panel's project: no message, the SVG's size, the
  /// tool. Silent: the panel builds right after.
  void attach(IdentityLogo? logo) {
    _message = null;
    syncInfo(logo);
    _rsvg = _host.deps().converter.find();
  }

  /// The SVG's size on disk, for its chip; nothing when it cannot be read.
  void syncInfo(IdentityLogo? logo) {
    final svg = logo?.svg;
    int? size;
    if (svg != null) {
      try {
        size = File(
          p.join(_host.deps().projectPath, '.brainiac', svg),
        ).lengthSync();
      } catch (_) {
        // The chip then says nothing about the size.
      }
    }
    _svgBytes = size;
  }

  void setDragging(bool value) {
    if (_dragging == value) return;
    _dragging = value;
    _notify();
  }

  void _say(String? text) {
    _message = text;
    _notify();
  }

  // ── Choosing ─────────────────────────────────────────────────────────

  Future<void> pick() async {
    if (blocked) return;
    PickedLogo? picked;
    try {
      picked = await (_host.pickOverride ?? _systemPick)();
    } catch (_) {
      _say(l10n.idCantReadFile);
      return;
    }
    if (picked == null || _disposed) return;
    await importLogo(picked);
  }

  static Future<PickedLogo?> _systemPick() async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: extensions,
      withData: false,
    );
    final path = result?.files.singleOrNull?.path;
    if (path == null) return null;
    return (bytes: await _readCapped(path), name: p.basename(path));
  }

  /// At most one byte over the Kit's cap: enough to tell a file is too big,
  /// without loading all of it.
  static Future<Uint8List> _readCapped(String path) async {
    final out = BytesBuilder(copy: false);
    await for (final chunk in File(
      path,
    ).openRead(0, LogoRaster.maxInputBytes + 1)) {
      out.add(chunk);
    }
    return out.takeBytes();
  }

  /// A folder, or something with no path, was dropped.
  void refuseDrop() => _say(l10n.idDropImage);

  Future<void> importDropped(String path) async {
    final PickedLogo picked;
    try {
      picked = (bytes: await _readCapped(path), name: p.basename(path));
    } catch (_) {
      _say(l10n.idCantReadFile);
      return;
    }
    if (!_disposed) await importLogo(picked);
  }

  // ── Importing ────────────────────────────────────────────────────────

  /// Stores [logo] as the project's logo. A project with no identity file
  /// yet gets one first, from the form: the logo is a part of the identity.
  ///
  /// The logo is checked before anything is written, so a file that is not
  /// one — a text in a `.png`, an `.ico` — leaves no identity behind; and if
  /// the write fails after all, the identity this import just created goes
  /// away again, with the form's «Salvato» state as it was.
  Future<void> importLogo(PickedLogo logo) async {
    _busy = true;
    _message = null;
    _notify();
    final deps = _host.deps();
    final service = deps.service;
    String? message;
    var wrote = false;
    try {
      final seen = await service.inspectLogo(logo.bytes, fileName: logo.name);
      if (seen.kind == null) {
        message = switch (seen.refusal) {
          LogoRefusal.tooLarge => l10n.idOver4mb,
          LogoRefusal.tooManyPixels => l10n.idTooManyPixels,
          LogoRefusal.tooDetailed => l10n.idTooDetailed,
          _ => l10n.idUnknownFormat,
        };
      } else {
        final before = _host.saveState();
        final identity = await _ensureIdentityFile(deps);
        message = identity.problem;
        if (message == null) {
          wrote = await service.saveLogo(
            deps.projectPath,
            logo.bytes,
            fileName: logo.name,
          );
          if (!wrote) {
            message = l10n.idCantSaveLogo;
            if (identity.created) {
              _deleteIdentityFile(service, deps.projectPath);
              if (!_disposed) _host.restoreSaveState(before);
            }
          }
          _reload(deps);
        }
      }
    } catch (_) {
      message = l10n.idCantSaveLogo;
    }
    if (wrote) deps.onSaved?.call();
    if (_disposed) return;
    _busy = false;
    _say(message);
  }

  /// Nothing to do when the identity it holds has already gone (nobody
  /// watches it any more).
  static void _reload(IdentityLogoDeps deps) {
    try {
      deps.reload();
    } catch (_) {
      // Disposed with the last widget that showed it: no stale state left.
    }
  }

  /// Makes sure `identity.json` exists to hold the logo, writing the form if
  /// it does not. [problem] is what to tell the user when it cannot be done;
  /// [created] says that this call made the file where there was none. The
  /// disk decides, not the shared state: it may be behind.
  Future<({String? problem, bool created})> _ensureIdentityFile(
    IdentityLogoDeps deps,
  ) async {
    final service = deps.service;
    final projectPath = deps.projectPath;
    if (service.load(projectPath) != null) {
      return (problem: null, created: false);
    }
    final reason = service.corruptReason(projectPath);
    if (reason == ProjectIdentityStore.linkReason) {
      return (problem: l10n.idBehindLink, created: false);
    }
    if (reason != null && !_host.hasUnsavedEdits) {
      return (problem: l10n.idUnreadableSaveFirst, created: false);
    }
    if (!_host.formOk) {
      return (problem: l10n.idFixFields, created: false);
    }
    final existed = service.file(projectPath).existsSync();
    if (!await deps.persist()) {
      return (problem: l10n.idCantWriteIdentity, created: false);
    }
    if (!_disposed) _host.markSaved();
    return (problem: null, created: !existed);
  }

  static void _deleteIdentityFile(
    ProjectIdentityService service,
    String projectPath,
  ) {
    try {
      final file = service.file(projectPath);
      if (file.existsSync()) file.deleteSync();
    } catch (_) {
      // Nothing more can be done: the identity stays, saved, and says so.
    }
  }

  // ── Converting ───────────────────────────────────────────────────────

  /// «Converti in PNG»: the SVG logo rendered by `rsvg-convert` at 1024 px
  /// (through [SvgToPng]: an argument list, a temp file under the system's
  /// temp dir) and stored as the PNG logo with `saveLogo`, beside the SVG.
  /// Like an import, it reads what it needs before awaiting, so a panel
  /// closed meanwhile still tells the shared identity.
  Future<void> convertSvg() async {
    final tool = _rsvg;
    if (tool == null || blocked) return;
    final deps = _host.deps();
    final svg = deps.service.assetPath(
      deps.projectPath,
      ProjectIdentityStore.fileNameOf(LogoKind.svg),
    );
    _busy = true;
    _message = null;
    _notify();
    String? message;
    var wrote = false;
    try {
      final png = svg == null ? null : await deps.converter.convert(tool, svg);
      if (png == null) {
        message = l10n.idCantConvertSvg;
      } else {
        wrote = await deps.service.saveLogo(
          deps.projectPath,
          png,
          fileName: 'logo.png',
        );
        if (!wrote) message = l10n.idCantSavePng;
        _reload(deps);
      }
    } catch (_) {
      message = l10n.idCantConvertSvg;
    }
    if (wrote) deps.onSaved?.call();
    if (_disposed) return;
    _busy = false;
    _say(message);
  }

  // ── Removing ─────────────────────────────────────────────────────────

  /// Takes the logo away: with [kind] (the × on a format's chip) that file
  /// alone — at once while the other format stays, after the same question
  /// as «Rimuovi» when it is the last one; with none («Rimuovi») both
  /// formats, once the user said yes. Like an import, it reads what it needs
  /// before the question, so a panel closed meanwhile still tells the shared
  /// identity.
  Future<void> remove({LogoKind? kind}) async {
    if (blocked) return;
    final deps = _host.deps();
    final logo = _host.logo;
    final last = switch (kind) {
      LogoKind.png => logo?.svg == null,
      LogoKind.svg => logo?.png == null,
      null => true,
    };
    if (last) {
      final both = kind == null && logo?.png != null && logo?.svg != null;
      if (!await _host.confirmRemove(both: both)) return;
    }
    final ok = deps.service.removeLogo(deps.projectPath, kind: kind);
    _reload(deps);
    if (ok) deps.onSaved?.call();
    if (_disposed) return;
    _say(ok ? null : l10n.idCantRemoveLogo);
  }
}
