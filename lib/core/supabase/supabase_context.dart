import 'dart:io';

import 'package:path/path.dart' as p;

import 'supabase_local.dart';

/// The configuration of the project's Supabase; null when it has none.
File? supabaseConfigFile(String projectPath) {
  for (final name in supabaseConfigNames) {
    final f = File(p.joinAll([projectPath, ...name.split('/')]));
    if (f.existsSync()) return f;
  }
  return null;
}

/// What the assistant is told about the database of a project that has a
/// Supabase; empty otherwise.
///
/// Its commands run where Docker is out of reach: it writes the changes,
/// and the person applies them from the «Database» page.
String supabaseContextBlock(String projectPath) {
  if (supabaseConfigFile(projectPath) == null) return '';
  final package = File(p.join(projectPath, 'package.json'));
  String? json;
  try {
    if (package.existsSync()) json = package.readAsStringSync();
  } on FileSystemException {
    json = null;
  }
  final names = supabaseEnvNames(json);
  return 'PROJECT DATABASE: Supabase (PostgreSQL, sign-in, storage), running '
      'on this computer; the person turns it on and off from the project\'s '
      '«Database» page, which can also publish to their Supabase cloud.\n'
      '- Change the schema only with a new file '
      'supabase/migrations/<YYYYMMDDHHMMSS>_<name>.sql (UTC time). Never edit '
      'one that already exists: write another.\n'
      '- Do not run `supabase` or `docker`: they are out of your reach. When '
      'the file is ready, tell the person to open «Database» → «Modifiche», '
      'try it with «Applica in locale» and, when it works, put it in '
      'production there. Only the person does either.\n'
      '- Every table: `alter table … enable row level security` and the '
      'policies that say who reads and writes, in the same file.\n'
      '- The app reads ${names.url} and ${names.key}. The secret key '
      '(service_role, sb_secret_…) never goes in browser code, in the '
      'repository or in the chat.\n'
      '- A migration that deletes or rewrites data: say so and ask first.';
}
