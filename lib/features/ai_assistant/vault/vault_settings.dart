import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import 'vault_run_note.dart';

// The vault's settings (F6 spec D15, D16, §10, §16 commit 17): one key of
// their own, `obsidian_vault_v1`, not `ExtendedSettings` — Settings → AI is
// another session's — with the schema of `MetricsProjectLabelsController`.
// Everything is off by default: the vault, the four opt-ins, the code layer
// of every project. On Android there is no vault (D16): the provider
// always says off.
//
// Not pure Dart, like vault_sync.dart and widgets/: it is read on the UI
// thread, and the export's isolate gets plain values from it (§8.7). No
// pure file of vault/ imports it; the purity guard says so.

/// Where the settings live: one JSON object.
const vaultSettingsPrefsKey = 'obsidian_vault_v1';

/// The folder the card proposes until one is chosen, in the documents
/// folder (§3.1): Obsidian shows the vault by the folder's name.
const vaultDefaultFolderName = 'BrainiacPlus Vault';

/// What the user chose for the vault.
class VaultSettings {
  const VaultSettings({
    this.enabled = false,
    this.root,
    this.requests = false,
    this.commands = false,
    this.errors = false,
    this.projectMemory = false,
    this.codeProjects = const [],
  });

  /// The vault is written (§8.5).
  final bool enabled;

  /// The vault's folder, absolute, once chosen; until then the card
  /// proposes [rootIn] the documents folder.
  final String? root;

  /// «Testo delle richieste».
  final bool requests;

  /// «Comandi».
  final bool commands;

  /// «Testo degli errori».
  final bool errors;

  /// «Memoria dei progetti».
  final bool projectMemory;

  /// The projects whose code layer is on (§12), by folder: normalised,
  /// sorted, once each.
  final List<String> codeProjects;

  /// The vault's folder: the chosen one, or [vaultDefaultFolderName] in
  /// [documents].
  String rootIn(String documents) =>
      root ?? p.join(documents, vaultDefaultFolderName);

  /// The opt-ins, as the notes take them.
  VaultNoteOptions get noteOptions => VaultNoteOptions(
    requests: requests,
    commands: commands,
    errors: errors,
    projectMemory: projectMemory,
  );

  /// Whether the code layer of the project at [folder] is on.
  bool hasCode(String folder) => codeProjects.contains(p.normalize(folder));

  VaultSettings copyWith({
    bool? enabled,
    String? root,
    bool? requests,
    bool? commands,
    bool? errors,
    bool? projectMemory,
  }) => VaultSettings(
    enabled: enabled ?? this.enabled,
    root: root ?? this.root,
    requests: requests ?? this.requests,
    commands: commands ?? this.commands,
    errors: errors ?? this.errors,
    projectMemory: projectMemory ?? this.projectMemory,
    codeProjects: codeProjects,
  );

  /// The code layer of the project at [folder] turned [on] or off.
  VaultSettings withCodeProject(String folder, {required bool on}) {
    final path = p.normalize(folder);
    final projects = {...codeProjects};
    on ? projects.add(path) : projects.remove(path);
    return VaultSettings(
      enabled: enabled,
      root: root,
      requests: requests,
      commands: commands,
      errors: errors,
      projectMemory: projectMemory,
      codeProjects: List.unmodifiable(projects.toList()..sort()),
    );
  }

  Map<String, Object?> toJson() => {
    'enabled': enabled,
    'root': root,
    'requests': requests,
    'commands': commands,
    'errors': errors,
    'projectMemory': projectMemory,
    'codeProjects': codeProjects,
  };

  /// [raw] as stored, read field by field: what is not there, or is not
  /// what the field holds, is that field's default; a value that is not a
  /// JSON object is the defaults. Never throws.
  static VaultSettings parse(String? raw) {
    if (raw == null) return const VaultSettings();
    final Object? json;
    try {
      json = jsonDecode(raw);
    } on FormatException {
      return const VaultSettings();
    }
    if (json is! Map) return const VaultSettings();
    final Map<dynamic, dynamic> map = json;
    bool flag(String key) => map[key] == true;
    final root = map['root'];
    final code = map['codeProjects'];
    final projects = <String>{
      if (code is List)
        for (final c in code)
          if (c is String && p.isAbsolute(c)) p.normalize(c),
    };
    return VaultSettings(
      enabled: flag('enabled'),
      root: root is String && p.isAbsolute(root) ? p.normalize(root) : null,
      requests: flag('requests'),
      commands: flag('commands'),
      errors: flag('errors'),
      projectMemory: flag('projectMemory'),
      codeProjects: List.unmodifiable(projects.toList()..sort()),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is VaultSettings &&
      other.enabled == enabled &&
      other.root == root &&
      other.requests == requests &&
      other.commands == commands &&
      other.errors == errors &&
      other.projectMemory == projectMemory &&
      _sameList(other.codeProjects, codeProjects);

  @override
  int get hashCode => Object.hash(
    enabled,
    root,
    requests,
    commands,
    errors,
    projectMemory,
    Object.hashAll(codeProjects),
  );

  @override
  String toString() => 'VaultSettings(${jsonEncode(toJson())})';
}

bool _sameList(List<String> a, List<String> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

/// Where the settings are kept: a seam for the tests.
abstract class VaultSettingsStore {
  /// The stored value, or null when there is none.
  Future<String?> read();

  Future<void> write(String value);
}

/// The settings in the app's preferences, on [vaultSettingsPrefsKey].
class PrefsVaultSettingsStore implements VaultSettingsStore {
  const PrefsVaultSettingsStore();

  @override
  Future<String?> read() async =>
      (await SharedPreferences.getInstance()).getString(vaultSettingsPrefsKey);

  @override
  Future<void> write(String value) async =>
      (await SharedPreferences.getInstance()).setString(
        vaultSettingsPrefsKey,
        value,
      );
}

/// The vault's settings: the defaults until the stored value is in, then
/// that value. A choice made before it loads is replayed on top of it — so
/// it is kept, and the fields it did not touch come from the stored value
/// — and nothing is written before it loads, so a choice never overwrites
/// the stored fields with defaults. Where the vault is not [supported]
/// (Android, D16) it stays at the defaults, off, and never writes.
class VaultSettingsController extends StateNotifier<VaultSettings> {
  VaultSettingsController({
    VaultSettingsStore store = const PrefsVaultSettingsStore(),
    bool supported = true,
  }) : _store = store,
       _supported = supported,
       super(const VaultSettings()) {
    loaded = supported ? _load() : Future.value();
  }

  final VaultSettingsStore _store;
  final bool _supported;

  /// Completes once the stored value is in (or could not be read).
  late final Future<void> loaded;

  var _ready = false;
  final _pending = <VaultSettings Function(VaultSettings)>[];

  Future<void> _load() async {
    var stored = const VaultSettings();
    try {
      stored = VaultSettings.parse(await _store.read());
    } catch (_) {
      // Unreadable: the defaults.
    }
    var replayed = stored;
    for (final change in _pending) {
      replayed = change(replayed);
    }
    _pending.clear();
    _ready = true;
    if (mounted) state = replayed;
  }

  /// Applies [change] now and saves the result once the stored value is
  /// in. Where the vault is not supported, nothing changes.
  Future<void> update(VaultSettings Function(VaultSettings) change) async {
    if (!_supported) return;
    if (!_ready) _pending.add(change);
    state = change(state);
    await loaded;
    if (!mounted) return;
    try {
      await _store.write(jsonEncode(state.toJson()));
    } catch (_) {
      // The choice still holds for this session.
    }
  }
}

/// Whether this platform has a vault: only Linux (D16).
final vaultSupportedProvider = Provider<bool>((ref) => Platform.isLinux);

/// Where the settings are kept.
final vaultSettingsStoreProvider = Provider<VaultSettingsStore>(
  (ref) => const PrefsVaultSettingsStore(),
);

final vaultSettingsProvider =
    StateNotifierProvider<VaultSettingsController, VaultSettings>(
      (ref) => VaultSettingsController(
        store: ref.watch(vaultSettingsStoreProvider),
        supported: ref.watch(vaultSupportedProvider),
      ),
    );
