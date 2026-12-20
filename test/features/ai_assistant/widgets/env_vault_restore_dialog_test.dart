import 'dart:async';
import 'dart:convert';

import 'package:brainiac_plus/core/services/cloud/project_env_file.dart';
import 'package:brainiac_plus/core/services/env_vault/age_cli.dart';
import 'package:brainiac_plus/core/services/env_vault/env_vault.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/project/env_vault_ops.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/project/env_vault_restore_dialog.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Ops implements EnvVaultOps {
  _Ops(this.opened, {this.openError, this.restoreAnswer});

  final VaultOpened? opened;
  final Object? openError;
  final String? restoreAnswer;
  final restored = <List<int>>[];

  /// When set, a restore waits for it.
  Completer<void>? hold;

  @override
  Future<VaultOpened> open(String projectPath) async {
    if (openError != null) throw openError!;
    return opened!;
  }

  @override
  Future<String?> restore(String projectPath, VaultOpened opened) async {
    await hold?.future;
    restored.add(opened.plaintext);
    return restoreAnswer;
  }

  @override
  Future<VaultStatus> status(String projectPath) async =>
      const VaultStatus(VaultState.differs);
  @override
  Future<VaultRefreshResult> refresh(
    String projectPath, {
    bool replaceForeign = false,
    bool onlyExisting = false,
    Set<String>? allowDrop,
  }) async => const VaultRefreshResult(VaultRefresh.unchanged);
  @override
  Future<AgeIdentity> createKey() => throw UnimplementedError();
  @override
  Future<String?> importKey(String pasted) async => null;
  @override
  String? keyLine() => null;
  @override
  Future<bool> installAge() async => false;
}

final _plain = utf8.encode('A=1\nB=2\n');

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<List<bool>> open(WidgetTester tester, _Ops ops) async {
    final results = <bool>[];
    tester.view.physicalSize = const Size(1000, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () async => results.add(
                  await showEnvVaultRestoreDialog(
                    context,
                    ops: ops,
                    projectPath: '/p',
                  ),
                ),
                child: const Text('apri'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('apri'));
    await tester.pumpAndSettle();
    return results;
  }

  testWidgets('the three lines, then the restore', (tester) async {
    final ops = _Ops(
      VaultOpened(
        plaintext: _plain,
        diff: const EnvNameDiff(back: ['A', 'B'], changed: ['C'], gone: ['D']),
        envExists: true,
        envBytes: null,
      ),
    );
    final results = await open(tester, ops);
    expect(
      find.text('Ripristinare il .env dalla copia cifrata?'),
      findsOneWidget,
    );
    expect(find.text('Tornano: A, B'), findsOneWidget);
    expect(find.text('Cambiano: C'), findsOneWidget);
    expect(
      find.text('Spariscono: D (i loro valori si perdono)'),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('env-vault-restore-go')));
    await tester.pumpAndSettle();
    expect(ops.restored, [_plain]);
    expect(results, [true]);
  });

  // Post-merge review F5: once «Ripristina» is pressed the .env is being
  // written; «Annulla» cannot pretend nothing happened.
  testWidgets('«Annulla» is off while the restore writes', (tester) async {
    final ops = _Ops(
      VaultOpened(
        plaintext: _plain,
        diff: const EnvNameDiff(gone: ['B']),
        envExists: true,
        envBytes: utf8.encode('A=1\nB=2\n'),
      ),
    )..hold = Completer<void>();
    final results = await open(tester, ops);
    await tester.tap(find.byKey(const ValueKey('env-vault-restore-go')));
    await tester.pump();
    await tester.tap(
      find.byKey(const ValueKey('env-vault-restore-cancel')),
      warnIfMissed: false,
    );
    await tester.pump();
    expect(results, isEmpty);
    ops.hold!.complete();
    await tester.pumpAndSettle();
    expect(results, [true]);
  });

  // Post-merge review F10: «uguale» is byte for byte; the same names and
  // values with other comments, spaces or order are not the same file.
  testWidgets('same names, other bytes: said, and «Ripristina» works', (
    tester,
  ) async {
    final ops = _Ops(
      VaultOpened(
        plaintext: utf8.encode('A=1\n'),
        diff: const EnvNameDiff(),
        envExists: true,
        envBytes: utf8.encode('# nota\nA=1\n'),
      ),
    );
    final results = await open(tester, ops);
    expect(find.text('La copia è uguale al .env.'), findsNothing);
    expect(
      find.text(
        'Stessi nomi e valori: cambiano solo commenti, spazi o ordine.',
      ),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('env-vault-restore-go')));
    await tester.pumpAndSettle();
    expect(ops.restored, [utf8.encode('A=1\n')]);
    expect(results, [true]);
  });

  // Review of 7a8aa9c6, vault-f10: «Stessi nomi e valori» was said, and a
  // value over several lines was deleted unlisted.
  testWidgets('a value over several lines the copy lacks is listed as lost', (
    tester,
  ) async {
    const env =
        'A=1\nK="-----BEGIN PRIVATE KEY-----\nMIIEmadeup\n'
        '-----END PRIVATE KEY-----"\n';
    final ops = _Ops(
      VaultOpened(
        plaintext: utf8.encode('A=1\n'),
        diff: diffNames(
          ProjectEnvFile.parse(env),
          ProjectEnvFile.parse('A=1\n'),
        ),
        envExists: true,
        envBytes: utf8.encode(env),
      ),
    );
    await open(tester, ops);
    expect(find.textContaining('Stessi nomi'), findsNothing);
    expect(
      find.text(
        'Spariscono: K '
        '(i loro valori si perdono)',
      ),
      findsOneWidget,
    );
  });

  testWidgets('a copy equal byte for byte cannot be restored', (tester) async {
    final same = utf8.encode('A=1\n');
    await open(
      tester,
      _Ops(
        VaultOpened(
          plaintext: same,
          diff: const EnvNameDiff(),
          envExists: true,
          envBytes: same,
        ),
      ),
    );
    expect(find.text('La copia è uguale al .env.'), findsOneWidget);
  });

  testWidgets('no .env: it is created with N variables', (tester) async {
    await open(
      tester,
      _Ops(
        VaultOpened(
          plaintext: _plain,
          diff: const EnvNameDiff(back: ['A', 'B']),
          envExists: false,
          envBytes: null,
        ),
      ),
    );
    expect(
      find.text("Il .env non c'è: lo crea con 2 variabili."),
      findsOneWidget,
    );
  });

  testWidgets('a refusal stays visible', (tester) async {
    final ops = _Ops(
      VaultOpened(
        plaintext: _plain,
        diff: const EnvNameDiff(changed: ['A']),
        envExists: true,
        envBytes: null,
      ),
      restoreAnswer:
          'Il .env è nel repository: smetti di tracciarlo prima di '
          'ripristinare.',
    );
    final results = await open(tester, ops);
    await tester.tap(find.byKey(const ValueKey('env-vault-restore-go')));
    await tester.pumpAndSettle();
    expect(
      find.text(
        'Il .env è nel repository: smetti di tracciarlo prima di '
        'ripristinare.',
      ),
      findsOneWidget,
    );
    expect(results, isEmpty);
  });

  testWidgets('a key that does not open it', (tester) async {
    final ops = _Ops(null, openError: const AgeNoMatch());
    await open(tester, ops);
    expect(find.text('La tua chiave non apre questa copia.'), findsOneWidget);
    await tester.tap(
      find.byKey(const ValueKey('env-vault-restore-go')),
      warnIfMissed: false,
    );
    await tester.pumpAndSettle();
    expect(ops.restored, isEmpty);
  });
}
