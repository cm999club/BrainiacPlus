import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';
import '../models/extended_settings.dart';

class ExtendedSettingsStorage {
  static const String _storageKey = 'extended_app_settings';

  /// Where [load] keeps a copy of a settings value it could not read. The
  /// controller then runs on the defaults and its first save writes them
  /// over [_storageKey]: the copy is what is left of the user's settings,
  /// to recover by hand. One copy, the latest unreadable value.
  static const String unreadableBackupKey = 'extended_app_settings.unreadable';

  /// Credentials of the removed «Servizi collegati» (2026-10-01) and two
  /// never-used cloud API keys. They were saved here IN PLAIN TEXT; the
  /// model no longer has them, and [load] deletes them from disk the first
  /// time it finds them, instead of waiting for the next settings change.
  static const Set<String> retiredKeys = {
    'higgsfieldApiKey',
    'openaiApiKey',
    'instagramAccessToken',
    'instagramUserId',
    'instagramUsername',
    'instagramTokenExpiry',
    'facebookAccessToken',
    'facebookUserId',
    'facebookTokenExpiry',
    'twitterApiKey',
    'twitterApiSecret',
    'twitterAccessToken',
    'twitterAccessSecret',
    'tiktokAccessToken',
    'tiktokTokenExpiry',
    'linkedinAccessToken',
    'linkedinTokenExpiry',
    'youtubeApiKey',
    'youtubeAccessToken',
    'notionApiKey',
    'notionWorkspaceId',
    'googleAccessToken',
    'googleRefreshToken',
    'googleTokenExpiry',
    'slackBotToken',
    'slackWorkspaceId',
    'discordBotToken',
    'discordServerId',
    'telegramBotToken',
    'telegramChatId',
    'githubAccessToken',
    'githubUsername',
  };

  Future<ExtendedAppSettings?> load() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_storageKey);
    if (raw == null || raw.isEmpty) return null;

    final Map<String, dynamic> decoded;
    final ExtendedAppSettings settings;
    try {
      decoded = jsonDecode(raw) as Map<String, dynamic>;
      settings = ExtendedAppSettings.fromJson(decoded);
    } catch (_) {
      // Never scrub here: rewriting after a failed parse could wipe the
      // user's whole settings. Copy it aside instead, before any save can
      // overwrite it.
      // The retired credentials come out of the copy too: they were in plain
      // text, and the scrub below only runs on a value that parses.
      final copy = scrubRetiredKeys(raw);
      try {
        if (prefs.getString(unreadableBackupKey) != copy) {
          await prefs.setString(unreadableBackupKey, copy);
        }
      } catch (_) {
        // The copy is a courtesy: failing to write it must not make load()
        // throw where it never threw before.
      }
      return null;
    }
    if (decoded.keys.any(retiredKeys.contains)) {
      // Only the retired keys go; everything else is written back as it
      // was read, so nothing the user set is touched.
      decoded.removeWhere((key, _) => retiredKeys.contains(key));
      await prefs.setString(_storageKey, jsonEncode(decoded));
    }
    return settings;
  }

  Future<void> save(ExtendedAppSettings settings) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = jsonEncode(settings.toJson());
    await prefs.setString(_storageKey, raw);
  }

  /// [raw] with every `"retiredKey": value` pair taken out, as text: the
  /// value does not parse, so this works on what is there, a value cut
  /// short (`"facebookAccessToken": "EAA`) included.
  static String scrubRetiredKeys(String raw) {
    final keys = retiredKeys.map(RegExp.escape).join('|');
    return raw.replaceAll(
      RegExp('"(?:$keys)"\\s*:\\s*(?:"(?:[^"\\\\]|\\\\.)*"?|[^,}]*),?'),
      '',
    );
  }

  Future<void> clear() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_storageKey);
    // A reset forgets the copy of an unreadable value as well.
    await prefs.remove(unreadableBackupKey);
  }
}
