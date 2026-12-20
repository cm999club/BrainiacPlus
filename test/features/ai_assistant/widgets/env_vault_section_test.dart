import 'package:brainiac_plus/core/services/env_vault/env_vault.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/project/env_vault_section.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  Future<List<String>> pump(
    WidgetTester tester,
    VaultStatus? status, {
    bool loading = false,
    String? notice,
    bool? isPublic,
  }) async {
    final taps = <String>[];
    tester.view.physicalSize = const Size(900, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: EnvVaultSection(
            status: status,
            loading: loading,
            notice: notice,
            isPublic: isPublic,
            onInstall: () => taps.add('install'),
            onCreateKey: () => taps.add('create'),
            onImportKey: () => taps.add('import'),
            onShowKey: () => taps.add('show'),
            onRefresh: () => taps.add('refresh'),
            onRestore: () => taps.add('restore'),
            onReplace: () => taps.add('replace'),
          ),
        ),
      ),
    );
    await tester.pump();
    return taps;
  }

  Finder key(String k) => find.byKey(ValueKey(k));

  testWidgets('titolo e lettura', (tester) async {
    await pump(tester, null);
    expect(find.text('COPIA CIFRATA NEL REPO · .env.age'), findsOneWidget);
    expect(find.text('Leggo la copia cifrata…'), findsOneWidget);
  });

  testWidgets('age mancante', (tester) async {
    final taps = await pump(tester, const VaultStatus(VaultState.ageMissing));
    expect(
      find.text('age non è installato: serve per la copia cifrata.'),
      findsOneWidget,
    );
    await tester.tap(key('env-vault-install'));
    expect(taps, ['install']);
    expect(key('env-vault-key'), findsNothing);
  });

  testWidgets('age solo fuori dalle cartelle di sistema: lo dice', (
    tester,
  ) async {
    await pump(
      tester,
      const VaultStatus(
        VaultState.ageMissing,
        error:
            "C'è /home/x/.local/bin/age, ma la copia usa solo quello di sistema",
      ),
    );
    expect(find.textContaining('/home/x/.local/bin/age'), findsOneWidget);
    expect(
      find.text('age non è installato: serve per la copia cifrata.'),
      findsNothing,
    );
  });

  testWidgets('nessuna chiave, nessuna copia', (tester) async {
    final taps = await pump(tester, const VaultStatus(VaultState.noKey));
    expect(find.text('Questo PC non ha la tua chiave.'), findsOneWidget);
    await tester.tap(key('env-vault-create-key'));
    await tester.tap(key('env-vault-import-key'));
    expect(taps, ['create', 'import']);
    expect(find.text('Crea la tua chiave'), findsOneWidget);
  });

  testWidgets('nessuna chiave, una copia: prima «Ho già una chiave»', (
    tester,
  ) async {
    await pump(tester, const VaultStatus(VaultState.noKey, copyExists: true));
    expect(
      find.text(
        "C'è già una copia cifrata: incolla la chiave con cui l'hai creata.",
      ),
      findsOneWidget,
    );
    expect(find.text('Crea una chiave nuova'), findsOneWidget);
    final import = tester.getTopLeft(key('env-vault-import-key'));
    final create = tester.getTopLeft(key('env-vault-create-key'));
    expect(import.dx, lessThan(create.dx));
  });

  testWidgets('nessuna copia', (tester) async {
    final taps = await pump(tester, const VaultStatus(VaultState.noCopy));
    expect(find.text('Nessuna copia cifrata nel repo.'), findsOneWidget);
    await tester.tap(key('env-vault-refresh'));
    await tester.tap(key('env-vault-key'));
    expect(taps, ['refresh', 'show']);
    expect(find.text('Crea la copia cifrata'), findsOneWidget);
  });

  testWidgets('uguale, da fare il commit', (tester) async {
    await pump(
      tester,
      const VaultStatus(
        VaultState.same,
        needsCommit: true,
        copyExists: true,
        envExists: true,
      ),
    );
    expect(
      find.text(
        'Uguale al .env · si apre con la tua chiave · da fare il commit',
      ),
      findsOneWidget,
    );
    expect(key('env-vault-refresh'), findsNothing);
  });

  testWidgets('diversa: aggiorna o ripristina', (tester) async {
    final taps = await pump(
      tester,
      const VaultStatus(
        VaultState.differs,
        diff: EnvNameDiff(back: ['A'], changed: ['B']),
        copyExists: true,
        envExists: true,
      ),
    );
    expect(find.text('Diversa dal .env: 2 nomi'), findsOneWidget);
    await tester.tap(key('env-vault-refresh'));
    await tester.tap(key('env-vault-restore'));
    expect(taps, ['refresh', 'restore']);

    await pump(
      tester,
      const VaultStatus(
        VaultState.differs,
        diff: EnvNameDiff(gone: ['A']),
        copyExists: true,
        envExists: true,
      ),
    );
    expect(find.text('Diversa dal .env: 1 nome'), findsOneWidget);
  });

  // Post-merge review F10: «diversa» by bytes, with the same names.
  testWidgets('diversa solo in commenti, spazi o ordine', (tester) async {
    await pump(
      tester,
      const VaultStatus(
        VaultState.differs,
        diff: EnvNameDiff(),
        copyExists: true,
        envExists: true,
      ),
    );
    expect(find.text('Diversa dal .env: 0 nomi'), findsNothing);
    expect(
      find.text('Diversa dal .env solo in commenti, spazi o ordine'),
      findsOneWidget,
    );
  });

  // Post-merge review vault-8: a .env that is a link is not missing, and
  // a restore would refuse it.
  testWidgets('un .env collegamento: lo dice, niente ripristino', (
    tester,
  ) async {
    await pump(
      tester,
      const VaultStatus(
        VaultState.noEnv,
        diff: EnvNameDiff(back: ['A']),
        copyExists: true,
        envIsLink: true,
      ),
    );
    expect(find.text("Il .env non c'è."), findsNothing);
    expect(
      find.text('Il .env è un collegamento: la copia non lo segue.'),
      findsOneWidget,
    );
    expect(key('env-vault-restore'), findsNothing);
  });

  testWidgets('nessun .env', (tester) async {
    final taps = await pump(
      tester,
      const VaultStatus(
        VaultState.noEnv,
        diff: EnvNameDiff(back: ['A']),
        copyExists: true,
      ),
    );
    expect(find.text("Il .env non c'è."), findsOneWidget);
    await tester.tap(key('env-vault-restore'));
    expect(taps, ['restore']);
  });

  testWidgets('un\'altra chiave: sostituisci solo con un .env', (tester) async {
    final taps = await pump(
      tester,
      const VaultStatus(
        VaultState.foreignKey,
        copyExists: true,
        envExists: true,
      ),
    );
    expect(
      find.text(".env.age è cifrato con un'altra chiave: non lo aggiorno."),
      findsOneWidget,
    );
    await tester.tap(key('env-vault-replace'));
    expect(taps, ['replace']);

    await pump(
      tester,
      const VaultStatus(VaultState.foreignKey, copyExists: true),
    );
    expect(key('env-vault-replace'), findsNothing);
  });

  testWidgets('copia non valida, errore', (tester) async {
    await pump(tester, const VaultStatus(VaultState.invalidCopy));
    expect(
      find.text('.env.age non è una copia valida: non lo tocco.'),
      findsOneWidget,
    );
    await pump(
      tester,
      const VaultStatus(VaultState.failed, error: 'age: error: bad header'),
    );
    expect(find.text('age: error: bad header'), findsOneWidget);
  });

  testWidgets('repo pubblico e avviso', (tester) async {
    await pump(
      tester,
      const VaultStatus(VaultState.noCopy),
      isPublic: true,
      notice: '.env.age resta ignorato da git: controlla il .gitignore.',
    );
    expect(
      find.text(
        'Il repo è pubblico: chiunque scarica la copia cifrata, per sempre.',
      ),
      findsOneWidget,
    );
    expect(
      find.text('.env.age resta ignorato da git: controlla il .gitignore.'),
      findsOneWidget,
    );
    await pump(tester, const VaultStatus(VaultState.noCopy), isPublic: false);
    expect(key('env-vault-public'), findsNothing);
  });
}
