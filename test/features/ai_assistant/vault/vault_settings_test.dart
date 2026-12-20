import 'dart:async';
import 'dart:convert';

import 'package:brainiac_plus/features/ai_assistant/vault/vault_settings.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

// F6 spec D15, D16 and §16 commit 17: the vault's settings on their own key
// (`obsidian_vault_v1`), off by default — the vault, every opt-in and the
// code layer of every project. A choice made before the stored value loads
// is kept; an unreadable value reads as the defaults; on Android the
// provider always says off.

/// A store whose stored value arrives when [gate] completes.
class SlowStore implements VaultSettingsStore {
  SlowStore(this.stored);

  final String? stored;
  final gate = Completer<void>();
  final writes = <String>[];

  @override
  Future<String?> read() async {
    await gate.future;
    return stored;
  }

  @override
  Future<void> write(String value) async => writes.add(value);
}

/// A store the disk refuses.
class BrokenStore implements VaultSettingsStore {
  @override
  Future<String?> read() async => throw StateError('il disco non risponde');

  @override
  Future<void> write(String value) async =>
      throw StateError('il disco non risponde');
}

const allKeys = [
  'enabled',
  'root',
  'requests',
  'commands',
  'errors',
  'projectMemory',
  'codeProjects',
];

void main() {
  group('the value', () {
    test('by default: off, no folder chosen, every opt-in off, no code', () {
      const s = VaultSettings();
      expect(s.enabled, isFalse);
      expect(s.root, isNull);
      expect(s.requests, isFalse);
      expect(s.commands, isFalse);
      expect(s.errors, isFalse);
      expect(s.projectMemory, isFalse);
      expect(s.codeProjects, isEmpty);
      final options = s.noteOptions;
      expect([
        options.requests,
        options.commands,
        options.errors,
        options.projectMemory,
      ], everyElement(isFalse));
      // The folder the card proposes until one is chosen (§3.1).
      expect(
        s.rootIn('/home/u/Documents'),
        '/home/u/Documents/BrainiacPlus Vault',
      );
      expect(
        s.copyWith(root: '/home/u/Vault').rootIn('/home/u/Documents'),
        '/home/u/Vault',
      );
    });

    test('its JSON has every key, and reads back the same', () {
      final s = const VaultSettings()
          .copyWith(
            enabled: true,
            root: '/home/u/Documents/BrainiacPlus Vault',
            requests: true,
            commands: true,
            errors: true,
            projectMemory: true,
          )
          .withCodeProject('/home/u/sviluppo/bp', on: true);
      final json = s.toJson();
      expect(json.keys, allKeys);
      expect(json['codeProjects'], ['/home/u/sviluppo/bp']);
      expect(VaultSettings.parse(jsonEncode(json)), s);
      final options = s.noteOptions;
      expect([
        options.requests,
        options.commands,
        options.errors,
        options.projectMemory,
      ], everyElement(isTrue));
    });

    test('the code projects: by folder, normalised, sorted, once each', () {
      final s = const VaultSettings()
          .withCodeProject('/home/u/sviluppo/rete7/', on: true)
          .withCodeProject('/home/u/sviluppo/bp', on: true)
          .withCodeProject('/home/u/sviluppo/./bp', on: true);
      expect(s.codeProjects, ['/home/u/sviluppo/bp', '/home/u/sviluppo/rete7']);
      expect(s.withCodeProject('/home/u/sviluppo/bp', on: false).codeProjects, [
        '/home/u/sviluppo/rete7',
      ]);
      expect(s.hasCode('/home/u/sviluppo/bp/'), isTrue);
    });

    test('an unreadable value reads as the defaults, a wrong field as its '
        'own default', () {
      for (final raw in [
        null,
        '',
        'non è JSON',
        '[1, 2]',
        '"una stringa"',
        '{"enabled": "sì"}',
      ]) {
        expect(VaultSettings.parse(raw), const VaultSettings(), reason: raw);
      }
      final partly = VaultSettings.parse(
        jsonEncode({
          'enabled': true,
          'root': 42,
          'requests': 'no',
          'codeProjects': ['/a', 3, '', '/b'],
        }),
      );
      expect(partly.enabled, isTrue);
      expect(partly.root, isNull);
      expect(partly.requests, isFalse);
      expect(partly.codeProjects, ['/a', '/b']);
      // A relative folder is not one: the vault's path is always whole.
      expect(
        VaultSettings.parse(jsonEncode({'root': 'Documents/V'})).root,
        isNull,
      );
    });
  });

  group('the controller', () {
    test('off by default with nothing stored, and a choice persists on the '
        'obsidian_vault_v1 key with every field', () async {
      SharedPreferences.setMockInitialValues({});
      final c = VaultSettingsController();
      await c.loaded;
      expect(c.state, const VaultSettings());

      await c.update(
        (s) => s
            .copyWith(enabled: true, root: '/home/u/V', errors: true)
            .withCodeProject('/home/u/sviluppo/bp', on: true),
      );
      final raw = (await SharedPreferences.getInstance()).getString(
        vaultSettingsPrefsKey,
      );
      expect(vaultSettingsPrefsKey, 'obsidian_vault_v1');
      final json = jsonDecode(raw!) as Map<String, dynamic>;
      expect(json.keys, allKeys);
      expect(json['enabled'], isTrue);
      expect(json['root'], '/home/u/V');
      expect(json['errors'], isTrue);
      expect(json['requests'], isFalse);
      expect(json['codeProjects'], ['/home/u/sviluppo/bp']);

      // Another instance of the app reads it back.
      final again = VaultSettingsController();
      await again.loaded;
      expect(again.state, c.state);
    });

    test(
      'a choice made before the stored value loads is kept, the rest '
      'comes from the stored value, and nothing is written before it',
      () async {
        final store = SlowStore(
          jsonEncode({
            'enabled': false,
            'root': '/home/u/V',
            'requests': true,
            'codeProjects': ['/home/u/sviluppo/bp'],
          }),
        );
        final c = VaultSettingsController(store: store);
        final choice = c.update((s) => s.copyWith(enabled: true));
        expect(c.state.enabled, isTrue, reason: 'the switch moves at once');
        await Future<void>.delayed(Duration.zero);
        expect(store.writes, isEmpty);

        store.gate.complete();
        await choice;
        expect(c.state.enabled, isTrue);
        expect(c.state.root, '/home/u/V');
        expect(c.state.requests, isTrue);
        expect(c.state.codeProjects, ['/home/u/sviluppo/bp']);
        expect(VaultSettings.parse(store.writes.last), c.state);
      },
    );

    test('an unreadable stored value: the defaults', () async {
      SharedPreferences.setMockInitialValues({
        vaultSettingsPrefsKey: '{"enabled": tru',
      });
      final c = VaultSettingsController();
      await c.loaded;
      expect(c.state, const VaultSettings());
    });

    test('a store that refuses: the defaults, and a choice holds for the '
        'session', () async {
      final c = VaultSettingsController(store: BrokenStore());
      await c.loaded;
      expect(c.state, const VaultSettings());
      await c.update((s) => s.copyWith(enabled: true));
      expect(c.state.enabled, isTrue);
    });

    test('always off on Android: a stored «on» and a choice stay off, and '
        'nothing is written', () async {
      final store = SlowStore(jsonEncode({'enabled': true, 'root': '/V'}))
        ..gate.complete();
      final container = ProviderContainer(
        overrides: [
          vaultSupportedProvider.overrideWithValue(false),
          vaultSettingsStoreProvider.overrideWithValue(store),
        ],
      );
      addTearDown(container.dispose);
      final c = container.read(vaultSettingsProvider.notifier);
      await c.loaded;
      expect(container.read(vaultSettingsProvider).enabled, isFalse);
      await c.update((s) => s.copyWith(enabled: true));
      expect(container.read(vaultSettingsProvider), const VaultSettings());
      expect(store.writes, isEmpty);
    });

    test('on Linux the provider reads the store', () async {
      final store = SlowStore(jsonEncode({'enabled': true}))..gate.complete();
      final container = ProviderContainer(
        overrides: [
          vaultSupportedProvider.overrideWithValue(true),
          vaultSettingsStoreProvider.overrideWithValue(store),
        ],
      );
      addTearDown(container.dispose);
      await container.read(vaultSettingsProvider.notifier).loaded;
      expect(container.read(vaultSettingsProvider).enabled, isTrue);
    });

    test(
      'a value that loads after the controller is gone sets nothing',
      () async {
        final store = SlowStore(jsonEncode({'enabled': true}));
        final c = VaultSettingsController(store: store);
        c.dispose();
        store.gate.complete();
        await c.loaded;
      },
    );
  });
}
