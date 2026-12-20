import 'dart:io';
import 'dart:math';

import 'app_type.dart';
import 'recipe.dart';

/// PostgreSQL for a new project, in Docker: one `db` service bound to
/// 127.0.0.1 on the project's own port, its credentials in the project's
/// `.env` (a random development password, never committed). «Avvia» loads
/// `.env`, starts the database, then the app.
///
/// The image is the one already on this machine, so creating a project
/// doesn't wait on a download.
const postgresImage = 'postgres:16-alpine';

/// Only for things that serve: an API or a full-stack app.
bool supportsPostgres(Recipe r) =>
    r.shape == RunShape.server &&
    (r.type == AppType.api || r.type == AppType.fullstack);

/// 24 letters and digits from a secure source: safe unquoted in a shell,
/// in a URL and in YAML.
String devPassword({Random? random}) {
  const chars =
      'abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789';
  final r = random ?? Random.secure();
  return [for (var i = 0; i < 24; i++) chars[r.nextInt(chars.length)]].join();
}

/// Role and database name. Fixed, not the project's slug: PostgreSQL
/// refuses role names starting with «pg_» (a project called pg_live failed
/// initdb, seen live).
const postgresUser = 'app';

/// The files the add-on writes into a project.
Map<String, String> postgresFiles({
  required int port,
  required String password,
}) {
  const u = postgresUser;
  final url = 'postgresql://$u:$password@127.0.0.1:$port/$u';
  return {
    'compose.yaml':
        '# PostgreSQL for development, reachable only from this machine.\n'
        '# Credentials come from .env (never committed).\n'
        'services:\n'
        '  db:\n'
        '    image: $postgresImage\n'
        '    environment:\n'
        '      POSTGRES_USER: \${POSTGRES_USER}\n'
        '      POSTGRES_PASSWORD: \${POSTGRES_PASSWORD}\n'
        '      POSTGRES_DB: \${POSTGRES_DB}\n'
        '    ports:\n'
        '      - "127.0.0.1:\${DB_PORT}:5432"\n'
        '    volumes:\n'
        '      - db-data:/var/lib/postgresql/data\n'
        '    healthcheck:\n'
        '      test: ["CMD-SHELL", "pg_isready -U \$\${POSTGRES_USER} -d \$\${POSTGRES_DB}"]\n'
        '      interval: 2s\n'
        '      timeout: 3s\n'
        '      retries: 15\n'
        'volumes:\n'
        '  db-data:\n',
    '.env':
        '# Development only. Never commit this file.\n'
        'POSTGRES_USER=$u\n'
        'POSTGRES_PASSWORD=$password\n'
        'POSTGRES_DB=$u\n'
        'DB_PORT=$port\n'
        'DATABASE_URL=$url\n',
    '.env.example':
        'POSTGRES_USER=$u\n'
        'POSTGRES_PASSWORD=change-me\n'
        'POSTGRES_DB=$u\n'
        'DB_PORT=$port\n'
        'DATABASE_URL=postgresql://$u:change-me@127.0.0.1:$port/$u\n',
  };
}

/// [run] preceded by loading `.env` and starting the database (waiting for
/// it to accept connections).
String runWithDatabase(String run) =>
    'set -a && . ./.env && set +a && docker compose up -d --wait db && $run';

/// What the agent is told about the database (it can't read `.env`).
const postgresAgentNotes =
    'PostgreSQL runs in Docker (compose.yaml, service `db`), started by '
    'the app before the server. Connect with the DATABASE_URL environment '
    'variable; never hard-code credentials and never read or write .env. '
    'Schema changes go in migration files committed with the code.';

/// Makes sure `.gitignore` in [projectPath] ignores `.env`.
void ignoreDotEnv(String projectPath) {
  final f = File('$projectPath/.gitignore');
  final lines = f.existsSync() ? f.readAsLinesSync() : const <String>[];
  final covered = lines.any((l) {
    final t = l.trim();
    return t == '.env' || t == '.env*' || t == '/.env' || t == '*.env';
  });
  if (covered) return;
  final text = f.existsSync() ? f.readAsStringSync() : '';
  f.writeAsStringSync(
    '$text${text.isEmpty || text.endsWith('\n') ? '' : '\n'}.env\n',
  );
}
