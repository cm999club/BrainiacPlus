/// A project's Supabase in the cloud (spec
/// 2026-12-26-project-database-design, tappe 3): what the app asks, reads
/// and lets through. Pure Dart; running things is io/supabase_machine.dart.
///
/// Every argument list that leaves this computer is in this file, and names
/// the cloud project by its own code ([CloudProject.ref]): nothing here
/// works on «whatever is linked». Only [cloudPush] changes something, and
/// the machine runs it after the person confirmed that project and those
/// files.
library;

import 'package:path/path.dart' as p;

/// Where the person makes the access token this app signs in with.
final Uri kSupabaseTokensPage = Uri.parse(
  'https://supabase.com/dashboard/account/tokens',
);

/// Supabase's own page for a new project: region, password and price are
/// asked there, by Supabase.
final Uri kSupabaseNewProjectPage = Uri.parse(
  'https://supabase.com/dashboard/new',
);

/// The variable the program reads the token from: never an argument, which
/// every process of the computer can read.
const kSupabaseTokenEnv = 'SUPABASE_ACCESS_TOKEN';

/// Whether [text] has the shape of an access token.
bool looksLikeSupabaseToken(String text) =>
    RegExp(r'^sbp_(?:[A-Za-z0-9]+_)?[A-Za-z0-9]{40,}$').hasMatch(text);

/// A project of the person's account.
class CloudProject {
  const CloudProject({
    required this.ref,
    required this.name,
    this.region = '',
    this.status = '',
  });

  /// Its code: twenty lowercase letters, also in its address.
  final String ref;
  final String name;
  final String region;
  final String status;

  /// A free project sleeps after a week without use: it answers nothing
  /// until it is woken on Supabase's page.
  bool get asleep => status == 'INACTIVE' || status == 'PAUSED';

  Uri get api => Uri.parse('https://$ref.supabase.co');

  Uri page(String path) =>
      Uri.parse('https://supabase.com/dashboard/project/$ref$path');

  static CloudProject? tryParse(Object? json) {
    if (json is! Map) return null;
    final ref = json['ref'] ?? json['id'];
    final name = json['name'];
    if (ref is! String || !_ref.hasMatch(ref)) return null;
    return CloudProject(
      ref: ref,
      name: name is String && name.trim().isNotEmpty ? name.trim() : ref,
      region: json['region'] is String ? json['region'] as String : '',
      status: json['status'] is String ? json['status'] as String : '',
    );
  }
}

/// The code becomes part of an argument and of an address: letters only.
final _ref = RegExp(r'^[a-z]{20}$');

const cloudLogin = ['login'];
const cloudLogout = ['logout', '--yes'];
const cloudProjects = ['projects', 'list'];

/// The keys as the program shows them. `--reveal`, which prints the secret
/// ones, is never passed.
List<String> cloudKeys(CloudProject c) => [
  'projects',
  'api-keys',
  '--remote=${c.ref}',
];

/// [sql] in a read-only transaction on [c].
List<String> cloudRead(CloudProject c, String sql) => [
  'db',
  'query',
  '--remote=${c.ref}',
  '--read-only',
  sql,
];

/// Which files of `supabase/migrations` [c] does not have yet; changes
/// nothing.
List<String> cloudPreview(CloudProject c) => [
  'db',
  'push',
  '--dry-run',
  '--skip-vault',
  '--remote=${c.ref}',
];

/// Applies them on [c]. The program asks nothing once it has `--yes`: the
/// question is the app's. Sample data, roles and vault secrets stay here.
List<String> cloudPush(CloudProject c) => [
  'db',
  'push',
  '--skip-vault',
  '--yes',
  '--remote=${c.ref}',
];

/// The projects of the account; null when the answer is not a list.
List<CloudProject>? parseCloudProjects(Map<String, Object?>? json) {
  final all = json?['projects'];
  if (all is! List) return null;
  return [for (final x in all) ?CloudProject.tryParse(x)];
}

/// The key made to be in the browser. The secret ones are not looked at.
String? parsePublishableKey(Map<String, Object?>? json) {
  final all = json?['keys'];
  if (all is! List) return null;
  String? legacy;
  for (final k in all) {
    if (k is! Map || k['api_key'] is! String) continue;
    final key = k['api_key'] as String;
    if (k['type'] == 'publishable' && key.startsWith('sb_publishable_')) {
      return key;
    }
    if (k['type'] == 'legacy' && k['name'] == 'anon') legacy = key;
  }
  return legacy;
}

/// The files a [cloudPreview] or a [cloudPush] names, by their file name;
/// null when it failed.
List<String>? parsePushed(Map<String, Object?>? json) {
  final all = json?['migrations'];
  if (all is! List || json?['upToDate'] is! bool) return null;
  return [
    for (final f in all)
      if (f is String) p.basename(f),
  ];
}

/// Whether the account is not signed in here, by the program's own code.
bool isSignedOut(Map<String, Object?>? json) => switch (json?['error']) {
  {'code': 'AccessTokenRequiredError' || 'InvalidAccessTokenError'} => true,
  {'message': final String m} => m.contains('Invalid access token'),
  _ => false,
};

/// A change of the project: a file of `supabase/migrations`.
class DbChange {
  const DbChange({required this.file, required this.sql});

  /// `20261226200000_rooms.sql`.
  final String file;
  final String sql;

  /// The number it is known by in a database.
  String get version => file.split('_').first.replaceAll('.sql', '');

  /// Its name, readable.
  String get title {
    final at = file.indexOf('_');
    final name = p.basenameWithoutExtension(file);
    final text = (at < 0 ? name : name.substring(at + 1))
        .replaceAll(RegExp('[_-]+'), ' ')
        .trim();
    return text.isEmpty ? file : text[0].toUpperCase() + text.substring(1);
  }

  DateTime? get at {
    final m = RegExp(
      r'^(\d{4})(\d\d)(\d\d)(\d\d)(\d\d)(\d\d)',
    ).firstMatch(version);
    if (m == null) return null;
    return DateTime.utc(
      int.parse(m[1]!),
      int.parse(m[2]!),
      int.parse(m[3]!),
      int.parse(m[4]!),
      int.parse(m[5]!),
      int.parse(m[6]!),
    );
  }

  bool get losesData => sqlLosesData(sql);
}

/// Whether [sql] can take data away: a table or a column dropped, rows
/// deleted or emptied. A warning for the person, not a judge: what it does
/// not recognise is still in the file they can read.
bool sqlLosesData(String sql) =>
    RegExp(
      r'\bdrop\s+(?:table|column|schema|type|materialized\s+view)\b'
      r'|\btruncate\b|\bdelete\s+from\b'
      r'|\balter\s+table\b[^;]*\bdrop\s+(?!(?:constraint|default|not|policy|identity|expression)\b)',
      caseSensitive: false,
    ).hasMatch(
      sql
          .replaceAll(RegExp(r'--[^\n]*'), '')
          .replaceAll(RegExp(r'/\*[\s\S]*?\*/'), ''),
    );

/// What Supabase's pages inside the app may open: Supabase itself, and what
/// its sign-in and payments load. Any other address stays closed; it opens
/// in the browser.
bool supabasePageAllows(String url) {
  final u = Uri.tryParse(url.trim());
  if (u == null) return false;
  if (u.scheme == 'about') return u.path == 'blank' || u.path == 'srcdoc';
  if (u.scheme != 'https' || u.port != 443 || u.userInfo.isNotEmpty) {
    return false;
  }
  return _hosts.any((h) => u.host == h || u.host.endsWith('.$h'));
}

const _hosts = {
  'supabase.com',
  // «Continue with GitHub».
  'github.com',
  // The captcha of the sign-in.
  'hcaptcha.com',
  'challenges.cloudflare.com',
  // Changing plan.
  'stripe.com',
  'stripe.network',
};
