import 'dart:convert';

import 'package:brainiac_plus/features/automation/models/automation_enums.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/services/extended_settings_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('no real service is «configured» any more — only custom', () {
    const settings = ExtendedAppSettings();
    for (final service in ServiceProvider.values) {
      expect(
        settings.isServiceConfigured(service),
        service == ServiceProvider.custom,
        reason: service.name,
      );
    }
    expect(settings.configuredServices, [ServiceProvider.custom]);
  });

  test('settings JSON never carries a credential', () {
    final keys = const ExtendedAppSettings().toJson().keys.toSet();
    expect(keys.intersection(ExtendedSettingsStorage.retiredKeys), isEmpty);
  });

  test('an old settings file with tokens still loads', () {
    final settings = ExtendedAppSettings.fromJson({
      'facebookAccessToken': 'EAAsecret',
      'slackBotToken': 'xoxb-secret',
      'aiBackendPreset': 'ds4',
    });
    expect(settings.aiBackendPreset, 'ds4');
  });

  group('plain-text tokens on disk are scrubbed on load', () {
    test('retired keys are deleted, everything else stays as it was', () async {
      SharedPreferences.setMockInitialValues({
        'extended_app_settings': jsonEncode({
          'aiBackendPreset': 'llamacpp',
          'facebookAccessToken': 'EAAsecret',
          'instagramTokenExpiry': '2026-01-01T00:00:00.000',
          'githubAccessToken': 'ghp_secret',
          'futureKeyFromANewerBuild': 7,
        }),
      });

      final loaded = await ExtendedSettingsStorage().load();
      expect(loaded!.aiBackendPreset, 'llamacpp');

      final prefs = await SharedPreferences.getInstance();
      final onDisk =
          jsonDecode(prefs.getString('extended_app_settings')!)
              as Map<String, dynamic>;
      expect(
        onDisk.keys.toSet().intersection(ExtendedSettingsStorage.retiredKeys),
        isEmpty,
      );
      expect(onDisk['aiBackendPreset'], 'llamacpp');
      expect(onDisk['futureKeyFromANewerBuild'], 7);
      expect(jsonEncode(onDisk), isNot(contains('secret')));
    });

    test('a clean file is not rewritten', () async {
      const raw = '{"aiBackendPreset":"ds4"}';
      SharedPreferences.setMockInitialValues({'extended_app_settings': raw});
      await ExtendedSettingsStorage().load();
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('extended_app_settings'), raw);
    });

    test('an unreadable file is left alone, never wiped', () async {
      const raw = '{"facebookAccessToken": "EAA';
      SharedPreferences.setMockInitialValues({'extended_app_settings': raw});
      expect(await ExtendedSettingsStorage().load(), isNull);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('extended_app_settings'), raw);
    });

    test(
      'an unreadable file survives the first save as a backup copy',
      () async {
        // The controller stays on the defaults when load() gives up, and
        // its first setSettings writes them over the key: without a copy,
        // the settings the user had are gone.
        const raw = '{"aiBackendPreset": "ds4", "refreshInterval": 5.0, ';
        SharedPreferences.setMockInitialValues({'extended_app_settings': raw});
        final storage = ExtendedSettingsStorage();
        expect(await storage.load(), isNull);

        await storage.save(const ExtendedAppSettings());

        final prefs = await SharedPreferences.getInstance();
        expect(
          prefs.getString(ExtendedSettingsStorage.unreadableBackupKey),
          raw,
        );
        expect(prefs.getString('extended_app_settings'), isNot(raw));
      },
    );

    test('the copy keeps no retired credential, not even one cut short', () {
      const raw =
          '{"aiBackendPreset": "ds4", "githubAccessToken": "ghp_x\\"y", '
          '"slackBotToken": 12, "facebookAccessToken": "EAA';
      final copy = ExtendedSettingsStorage.scrubRetiredKeys(raw);
      // The exact text: an escaped quote must not leave the tail of the
      // token behind, and the number goes with its key.
      expect(
        copy.replaceAll(RegExp(r'\s+'), ' '),
        '{"aiBackendPreset": "ds4", ',
      );
      expect(copy, contains('"aiBackendPreset": "ds4"'));
      for (final secret in [
        'ghp_x',
        'githubAccessToken',
        'slackBotToken',
        'EAA',
      ]) {
        expect(copy, isNot(contains(secret)), reason: secret);
      }
    });

    test(
      'through the controller: the first save after an unreadable load keeps '
      'the copy, and a reset removes it',
      () async {
        const raw =
            '{"aiBackendPreset": "ds4", "telegramBotToken": "123:abc", ';
        SharedPreferences.setMockInitialValues({'extended_app_settings': raw});
        final controller = ExtendedSettingsController(
          ExtendedSettingsStorage(),
        );
        await Future<void>.delayed(Duration.zero);
        await pumpEventQueue();
        expect(controller.isLoaded, isTrue);

        await controller.setSettings(controller.state);

        final prefs = await SharedPreferences.getInstance();
        final copy = prefs.getString(
          ExtendedSettingsStorage.unreadableBackupKey,
        );
        expect(copy, contains('"aiBackendPreset": "ds4"'));
        expect(copy, isNot(contains('123:abc')));

        await controller.clear();
        expect(
          prefs.containsKey(ExtendedSettingsStorage.unreadableBackupKey),
          isFalse,
        );
      },
    );

    test('a readable file leaves no backup behind', () async {
      SharedPreferences.setMockInitialValues({
        'extended_app_settings': '{"aiBackendPreset":"ds4"}',
      });
      await ExtendedSettingsStorage().load();
      final prefs = await SharedPreferences.getInstance();
      expect(
        prefs.containsKey(ExtendedSettingsStorage.unreadableBackupKey),
        isFalse,
      );
    });
  });
}
