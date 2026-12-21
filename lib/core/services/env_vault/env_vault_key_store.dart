/// The person's age key (spec 2026-11-23-env-github, §6.5): one per person,
/// the same on every PC of theirs, in
/// `~/.brainiac/env_vault/brainiac-env-key.txt` (file 0600, folder 0700).
/// Never in a project, never overwritten: a key replaced by mistake would
/// lose every copy it opened.
library;

import 'dart:io';

import '../cloud/project_env_store.dart' show dropStaleTemps, replaceFileSafely;
import '../trusted_tools.dart';
import 'age_cli.dart';
import 'package:brainiac_plus/core/platform/user_home.dart';

/// The key file's name: a `run` that names it is refused
/// (`kAppStateFileNames`).
const String kEnvVaultKeyFileName = 'brainiac-env-key.txt';

/// [EnvVaultKeyStore.write] found a key (or a link) already there.
class KeyAlreadyThere implements Exception {
  const KeyAlreadyThere();
}

class EnvVaultKeyStore {
  const EnvVaultKeyStore({this.home, this.onTemp});

  /// Null = `$HOME`.
  final String? home;

  /// Sees the finished temporary key just before it is renamed into place:
  /// for tests (a link swapped in, a key written meanwhile).
  final void Function(File tmp)? onTemp;

  Directory get dir =>
      Directory('${home ?? userHomeDir() ?? ''}/.brainiac/env_vault');

  File get file => File('${dir.path}/$kEnvVaultKeyFileName');

  /// Something is at the key's path (a link counts).
  bool get exists =>
      FileSystemEntity.typeSync(file.path, followLinks: false) !=
      FileSystemEntityType.notFound;

  /// The key's folder is a link: it would put the key wherever it points
  /// (a project, say), so it is neither written nor read.
  bool get _dirIsLink => FileSystemEntity.isLinkSync(dir.path);

  /// The key file's text; null when missing, a link (or in a linked
  /// folder), or unreadable.
  String? readText() {
    try {
      if (_dirIsLink) return null;
      _dropLeftovers();
      if (FileSystemEntity.typeSync(file.path, followLinks: false) !=
          FileSystemEntityType.file) {
        return null;
      }
      return file.readAsStringSync();
    } on FileSystemException {
      return null;
    }
  }

  /// A temporary key a crash left (review of 90b28ea0,
  /// vault2-key-temp-leftover): once a key exists every write stops before
  /// [replaceFileSafely], so its sweep never came. A read or a refused write
  /// removes those a minute old.
  void _dropLeftovers() {
    if (!_dirIsLink && dir.existsSync()) {
      dropStaleTemps(dir.path, kEnvVaultKeyFileName);
    }
  }

  /// Writes [identityText] as the key: the folder 0700, then
  /// [replaceFileSafely] (post-merge review vault-1): a temporary file with
  /// a random name, 0600 from its creation and written by the descriptor
  /// that created it, then a rename. Nothing opens a path a second time, so
  /// a link swapped in never receives the key. Throws [KeyAlreadyThere]
  /// when a key (or a link) is there, also one that appeared while the key
  /// was being written: the rename would replace it.
  Future<void> write(String identityText) async {
    if (_dirIsLink) {
      throw FileSystemException('la cartella della chiave è un link', dir.path);
    }
    _dropLeftovers();
    if (exists) throw const KeyAlreadyThere();
    dir.createSync(recursive: true);
    // On Windows the folder is private by the profile's ACL: no chmod.
    final chmod = Platform.isWindows ? null : trustedTool('chmod');
    if (!Platform.isWindows &&
        (chmod == null ||
            Process.runSync(chmod, ['700', dir.path]).exitCode != 0)) {
      throw FileSystemException('la cartella non diventa privata', dir.path);
    }
    await replaceFileSafely(
      dir.path,
      kEnvVaultKeyFileName,
      identityText,
      mode: 0x180,
      onTemp: (tmp) {
        onTemp?.call(tmp);
        if (exists) throw const KeyAlreadyThere();
      },
    );
  }
}

const String _bech32 = 'qpzry9x8gf2tvdw0s3jn54khce6mua7l';

/// A secret key that ends the text or meets a character no key holds.
final RegExp _gluedKey = RegExp(
  'AGE-SECRET-KEY-1[$_bech32]{58}(?![$_bech32])',
  caseSensitive: false,
);

/// The secret key in what the person pasted, upper-case; null when there
/// is none. A line that is only the key counts (the key alone, the file
/// age-keygen writes, the app's own key file). So does a key where the
/// lines were glued together (post-merge review F1): an obscured field
/// holds one line, and pasting the file there drops its newlines.
String? pastedSecretKey(String pasted) =>
    secretKeyLineIn(pasted) ??
    _gluedKey.firstMatch(pasted)?.group(0)!.toUpperCase();

/// Why [pasted] is not a key to save, or null when it holds one.
String? pastedKeyProblem(String pasted) {
  if (pastedSecretKey(pasted) != null) return null;
  final publicOnly = pasted
      .split(RegExp(r'\s+'))
      .any((w) => isAgeRecipient(w.trim()) || w.trim().startsWith('age1'));
  return publicOnly
      ? 'Questa è la parte pubblica (age1…): serve la chiave segreta, '
            'AGE-SECRET-KEY-1…'
      : 'Non è una chiave di age: deve cominciare con AGE-SECRET-KEY-1';
}

/// The key file written for a pasted key line.
String identityFileFor(String secretKeyLine) =>
    '# chiave della copia cifrata del .env (BrainiacPlus)\n$secretKeyLine\n';
