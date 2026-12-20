import 'dart:async';
import 'package:brainiac_plus/core/navigation/leave_guards.dart';
import 'package:brainiac_plus/core/services/env_vault/age_cli.dart';
import 'package:brainiac_plus/core/services/env_vault/env_vault.dart';
import 'package:brainiac_plus/core/services/env_vault/env_vault_key_store.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/project/env_vault_key_dialog.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/project/env_vault_ops.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Shape-valid fake: not a real key.
final _secret = 'AGE-SECRET-KEY-1${'Q' * 58}';
final _public = 'age1${'q' * 58}';

class _Ops implements EnvVaultOps {
  int creates = 0;
  Object? createError;
  String? line;
  final pasted = <String>[];
  String? Function(String)? importAnswer;

  /// When set, a key is made only once it completes.
  Completer<void>? hold;

  @override
  Future<AgeIdentity> createKey() async {
    creates++;
    await hold?.future;
    if (createError != null) throw createError!;
    line = _secret;
    return AgeIdentity(
      fileText: '$_secret\n',
      secretKey: _secret,
      recipient: _public,
    );
  }

  @override
  Future<String?> importKey(String p) async {
    pasted.add(p);
    return importAnswer?.call(p);
  }

  @override
  String? keyLine() => line;

  @override
  Future<VaultStatus> status(String projectPath) async =>
      const VaultStatus(VaultState.noKey);
  @override
  Future<VaultRefreshResult> refresh(
    String projectPath, {
    bool replaceForeign = false,
    bool onlyExisting = false,
    Set<String>? allowDrop,
  }) async => const VaultRefreshResult(VaultRefresh.unchanged);
  @override
  Future<VaultOpened> open(String projectPath) => throw UnimplementedError();
  @override
  Future<String?> restore(String projectPath, VaultOpened opened) async => null;
  @override
  Future<bool> installAge() async => false;
}

void main() {
  String? copied;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    copied = null;
  });

  Future<List<bool>> open(
    WidgetTester tester,
    _Ops ops,
    VaultKeyMode mode, {
    bool copyExists = false,
  }) async {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String?;
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    final results = <bool>[];
    tester.view.physicalSize = const Size(1000, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () async => results.add(
                  await showEnvVaultKeyDialog(
                    context,
                    ops: ops,
                    mode: mode,
                    copyExists: copyExists,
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

  /// A RoomAction's key is on the subtree around its button.
  VoidCallback? onPressed(WidgetTester tester, String key) => tester
      .widget<ButtonStyleButton>(
        find.descendant(
          of: find.byKey(ValueKey(key)),
          matching: find.byWidgetPredicate((w) => w is ButtonStyleButton),
        ),
      )
      .onPressed;

  testWidgets('create: the key once, «Fatto» only after the check', (
    tester,
  ) async {
    final ops = _Ops();
    final results = await open(tester, ops, VaultKeyMode.create);
    expect(ops.creates, 1);
    expect(find.text(_secret), findsOneWidget);
    expect(find.text(kVaultKeyWarning), findsOneWidget);
    expect(onPressed(tester, 'env-vault-done'), isNull);

    await tester.tap(find.byKey(const ValueKey('env-vault-copy')));
    await tester.pump();
    expect(copied, _secret);

    // ✕ does not close it before the check: the key would be lost.
    await tester.tap(find.byKey(const ValueKey('workspace3d.panel.close')));
    await tester.pumpAndSettle();
    expect(find.text(_secret), findsOneWidget);
    expect(results, isEmpty);

    await tester.tap(find.byKey(const ValueKey('env-vault-kept')));
    await tester.pump();
    expect(onPressed(tester, 'env-vault-done'), isNotNull);
    await tester.tap(find.byKey(const ValueKey('env-vault-done')));
    await tester.pumpAndSettle();
    expect(results, [true]);
  });

  // Post-merge review F9: a jump from anywhere (voice, phone, «Esci»)
  // asks too while the key is shown and not kept.
  testWidgets('a jump away asks while the new key is not kept', (tester) async {
    await open(tester, _Ops(), VaultKeyMode.create);
    final guards = ProviderScope.containerOf(
      tester.element(find.text('La tua chiave')),
    ).read(leaveGuardsProvider);
    expect(guards.isEmpty, isFalse);
    await tester.tap(find.byKey(const ValueKey('env-vault-kept')));
    await tester.pumpAndSettle();
    expect(await guards.mayLeave(), isTrue);
  });

  // Review of 7a8aa9c6, vault-f9-question-words and f9-test-coverage: the
  // question says the key is saved already, it is asked while the key is
  // made too, and not over a key that was not made.
  LeaveGuards guardsOf(WidgetTester tester) => ProviderScope.containerOf(
    tester.element(find.text('La tua chiave')),
  ).read(leaveGuardsProvider);

  testWidgets('a jump over a key not kept asks, in the key\'s words', (
    tester,
  ) async {
    await open(tester, _Ops(), VaultKeyMode.create);
    final leaving = guardsOf(tester).mayLeave();
    await tester.pumpAndSettle();
    expect(find.textContaining('già salvata su questo PC'), findsOneWidget);
    expect(
      find.text('Quello che hai cambiato qui non viene applicato.'),
      findsNothing,
    );
    await tester.tap(find.byKey(const ValueKey('discard-cancel')));
    await tester.pumpAndSettle();
    expect(await leaving, isFalse);
    expect(find.text('La tua chiave'), findsOneWidget);
  });

  testWidgets('a jump while the key is made asks too', (tester) async {
    final ops = _Ops()..hold = Completer<void>();
    await open(tester, ops, VaultKeyMode.create);
    expect(find.text('Creo la chiave…'), findsOneWidget);
    final leaving = guardsOf(tester).mayLeave();
    await tester.pumpAndSettle();
    expect(find.textContaining('Sto creando la chiave'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('discard-cancel')));
    await tester.pumpAndSettle();
    expect(await leaving, isFalse);
    ops.hold!.complete();
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('env-vault-kept')), findsOneWidget);
  });

  testWidgets('a key that was not made lets a jump go unasked', (tester) async {
    final ops = _Ops()..createError = const AgeMissing();
    await open(tester, ops, VaultKeyMode.create);
    final leaving = guardsOf(tester).mayLeave();
    await tester.pumpAndSettle();
    expect(find.textContaining('Scartare'), findsNothing);
    expect(await leaving, isTrue);
  });

  testWidgets('the same guard holds after «Crea comunque»', (tester) async {
    await open(tester, _Ops(), VaultKeyMode.create, copyExists: true);
    await tester.tap(find.byKey(const ValueKey('env-vault-create-anyway')));
    await tester.pumpAndSettle();
    final guards = ProviderScope.containerOf(
      tester.element(find.text('La tua chiave')),
    ).read(leaveGuardsProvider);
    expect(guards.isEmpty, isFalse);
  });

  testWidgets('create over a copy asks first', (tester) async {
    final ops = _Ops();
    final results = await open(
      tester,
      ops,
      VaultKeyMode.create,
      copyExists: true,
    );
    expect(ops.creates, 0);
    expect(
      find.text(
        "La copia che c'è non si aprirà con la nuova chiave. Se l'hai creata "
        'tu su un altro PC, incolla quella chiave.',
      ),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('env-vault-key-cancel')));
    await tester.pumpAndSettle();
    expect(results, [false]);
    expect(ops.creates, 0);

    await tester.tap(find.text('apri'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('env-vault-create-anyway')));
    await tester.pumpAndSettle();
    expect(ops.creates, 1);
    expect(find.text(_secret), findsOneWidget);
  });

  testWidgets('create says when a key is there or age is missing', (
    tester,
  ) async {
    final ops = _Ops()..createError = const KeyAlreadyThere();
    final results = await open(tester, ops, VaultKeyMode.create);
    expect(find.text("Su questo PC c'è già una chiave."), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('env-vault-done')));
    await tester.pumpAndSettle();
    expect(results, [false]);

    ops.createError = const AgeMissing();
    await tester.tap(find.text('apri'));
    await tester.pumpAndSettle();
    expect(find.text('age non è installato.'), findsOneWidget);
  });

  testWidgets('paste: a refusal stays, a key closes', (tester) async {
    final ops = _Ops()
      ..importAnswer = (p) =>
          p.contains('AGE-SECRET') ? null : 'Non è una chiave di age.';
    final results = await open(tester, ops, VaultKeyMode.paste);
    final field = tester.widget<TextField>(
      find.byKey(const ValueKey('env-vault-paste')),
    );
    expect(field.obscureText, isTrue);
    await tester.enterText(
      find.byKey(const ValueKey('env-vault-paste')),
      'ciao',
    );
    await tester.tap(find.byKey(const ValueKey('env-vault-save')));
    await tester.pumpAndSettle();
    expect(find.text('Non è una chiave di age.'), findsOneWidget);
    expect(results, isEmpty);

    await tester.enterText(
      find.byKey(const ValueKey('env-vault-paste')),
      _secret,
    );
    await tester.tap(find.byKey(const ValueKey('env-vault-save')));
    await tester.pumpAndSettle();
    expect(ops.pasted, ['ciao', _secret]);
    expect(results, [true]);
  });

  // Post-merge review F1: the obscured field holds one line, so a pasted
  // key file arrives with its lines glued together; the key in it counts.
  testWidgets('paste: the whole key file, glued by the field, is a key', (
    tester,
  ) async {
    final ops = _Ops()..importAnswer = pastedKeyProblem;
    final results = await open(tester, ops, VaultKeyMode.paste);
    await tester.enterText(
      find.byKey(const ValueKey('env-vault-paste')),
      '# created: 2026-11-24T10:00:00+01:00\n'
      '# public key: $_public\n'
      '$_secret\n',
    );
    await tester.tap(find.byKey(const ValueKey('env-vault-save')));
    await tester.pumpAndSettle();
    expect(ops.pasted.single, isNot(contains('\n')));
    expect(find.textContaining('parte pubblica'), findsNothing);
    expect(results, [true]);
  });

  testWidgets('show: masked, then the line, and copy', (tester) async {
    final ops = _Ops()..line = _secret;
    await open(tester, ops, VaultKeyMode.show);
    expect(find.text(_secret), findsNothing);
    expect(find.text('AGE-SECRET-KEY-1••••••••'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('env-vault-reveal')));
    await tester.pump();
    expect(find.text(_secret), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('env-vault-copy')));
    await tester.pump();
    expect(copied, _secret);
  });

  testWidgets('show without a key', (tester) async {
    await open(tester, _Ops(), VaultKeyMode.show);
    expect(find.text("Su questo PC non c'è una chiave."), findsOneWidget);
  });
}
