import 'dart:io';
import 'dart:math';

import 'package:brainiac_plus/core/project_recipes/catalogue.dart';
import 'package:brainiac_plus/core/project_recipes/postgres_addon.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('only servers that are APIs or full-stack apps get the option', () {
    expect(supportsPostgres(recipeById('api.fastapi')!), isTrue);
    expect(supportsPostgres(recipeById('api.go')!), isTrue);
    expect(supportsPostgres(recipeById('fullstack.next')!), isTrue);
    expect(supportsPostgres(recipeById('cli.python')!), isFalse);
    expect(supportsPostgres(recipeById('web.vite-react')!), isFalse);
    expect(supportsPostgres(recipeById('other.blank')!), isFalse);
  });

  test('the database listens on the loopback only, credentials from .env', () {
    final f = postgresFiles(port: 5133, password: 'pw123');
    final compose = f['compose.yaml']!;
    expect(compose, contains('image: $postgresImage'));
    expect(compose, contains('"127.0.0.1:\${DB_PORT}:5432"'));
    expect(compose, isNot(contains('pw123')));
    expect(compose, contains(r'pg_isready -U $${POSTGRES_USER}'));
    expect(
      f['.env'],
      contains('DATABASE_URL=postgresql://app:pw123@127.0.0.1:5133/app'),
    );
    expect(f['.env'], contains('DB_PORT=5133'));
    expect(f['.env.example'], isNot(contains('pw123')));
  });

  test('a development password: 24 letters and digits, never the same', () {
    final a = devPassword();
    expect(a, matches(RegExp(r'^[A-Za-z0-9]{24}$')));
    expect(devPassword(), isNot(a));
    expect(devPassword(random: Random(1)), devPassword(random: Random(1)));
  });

  test('«Avvia» loads .env and starts the database first', () {
    expect(
      runWithDatabase('uv run app'),
      'set -a && . ./.env && set +a && docker compose up -d --wait db && '
      'uv run app',
    );
  });

  group('ignoreDotEnv', () {
    late Directory dir;
    setUp(() => dir = Directory.systemTemp.createTempSync('dotenv'));
    tearDown(() => dir.deleteSync(recursive: true));
    String ignore() => File('${dir.path}/.gitignore').readAsStringSync();

    test('creates .gitignore when there is none', () {
      ignoreDotEnv(dir.path);
      expect(ignore(), '.env\n');
    });

    test('appends to an existing one, once', () {
      File('${dir.path}/.gitignore').writeAsStringSync('node_modules');
      ignoreDotEnv(dir.path);
      ignoreDotEnv(dir.path);
      expect(ignore(), 'node_modules\n.env\n');
    });

    test('leaves a file that already covers it', () {
      File('${dir.path}/.gitignore').writeAsStringSync('.env*\n');
      ignoreDotEnv(dir.path);
      expect(ignore(), '.env*\n');
    });
  });
}
