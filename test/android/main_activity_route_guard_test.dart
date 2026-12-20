// Guardia: su Android nessun intent sceglie la schermata. MainActivity è
// esportata (launcher, link brainiacmic://, condivisione): se la rotta
// iniziale venisse dall'intent, un'altra app potrebbe aprire B+ su una rotta
// a sua scelta con l'extra «route» di FlutterActivity. Dal telefono non c'è
// nessuna via verso la plancia: questa è la metà Android di quella regola.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final source = File(
    'android/app/src/main/kotlin/com/cm999club/brainiac_plus/MainActivity.kt',
  ).readAsStringSync();
  // Il codice senza i commenti: la guardia non si accontenta di una frase.
  final code = source
      .split('\n')
      .where((line) => !line.trimLeft().startsWith('//'))
      .join('\n');

  test('la rotta iniziale è sempre «/»', () {
    expect(
      RegExp(
        r'override\s+fun\s+getInitialRoute\(\)\s*:\s*String\??\s*=\s*"/"\s*$',
        multiLine: true,
      ).hasMatch(code),
      isTrue,
      reason: 'getInitialRoute deve rispondere "/" senza leggere l\'intent',
    );
  });

  test('la rotta non passa mai da FlutterActivity, che legge l\'intent', () {
    expect(code.contains('super.getInitialRoute'), isFalse);
  });

  // In Flutter 3.50 il deep linking è acceso se nessuno lo spegne: a ogni
  // intent VIEW ad app aperta il motore spinge i dati come rotta, senza
  // passare da getInitialRoute. Va spento in tutti e due i posti che il
  // motore legge.
  test('il deep linking di Flutter è spento in MainActivity', () {
    expect(
      RegExp(
        r'override\s+fun\s+shouldHandleDeeplinking\(\)\s*:\s*Boolean\s*=\s*false\s*$',
        multiLine: true,
      ).hasMatch(code),
      isTrue,
    );
  });

  test('il deep linking di Flutter è spento nel manifest, dentro '
      'MainActivity', () {
    final manifest = File(
      'android/app/src/main/AndroidManifest.xml',
    ).readAsStringSync();
    final activity = RegExp(
      r'<activity\s[^>]*android:name="\.MainActivity".*?</activity>',
      dotAll: true,
    ).firstMatch(manifest)?.group(0);
    expect(activity, isNotNull);
    expect(
      RegExp(
        r'android:name="flutter_deeplinking_enabled"\s+android:value="false"',
      ).hasMatch(activity!),
      isTrue,
      reason: 'senza la voce a false il deep linking è acceso',
    );
  });

  test('link e testo condiviso entrano solo da un avvio vero, e il link '
      'solo con gli schemi brainiacplus e brainiacmic', () {
    expect(code.contains('dataString'), isFalse);
    // I dati dell'intent si leggono in un posto solo, e lì con lo schema.
    expect('intent?.data'.allMatches(code), hasLength(1));
    expect(
      code.contains('intent?.data?.takeIf { it.scheme in pairingSchemes }'),
      isTrue,
    );
    expect(
      code.contains(
        'private val pairingSchemes = setOf("brainiacplus", "brainiacmic")',
      ),
      isTrue,
    );
    // L'intent di lancio: dentro la guardia dell'avvio vero.
    expect(
      RegExp(
        r'if \(isFreshLaunch\(intent\)\) \{\s*'
        r'pendingLink = pairingLink\(intent\) \?: pendingLink\s*'
        r'pendingShare = sharedText\(intent\) \?: pendingShare\s*\}',
      ).hasMatch(code),
      isTrue,
    );
    expect(code.contains('restored = savedInstanceState != null'), isTrue);
    expect(code.contains('FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY'), isTrue);
    // Ad app aperta: solo il link di appaiamento va al canale.
    expect(code.contains('val link = pairingLink(intent) ?: return'), isTrue);
    expect(code.contains('getCharSequenceExtra(Intent.EXTRA_TEXT)'), isTrue);
  });

  // In debug e profile il motore accetta questi extra da ogni app: gli
  // argomenti arrivano al main() di Dart, dove «multi_window» apre un
  // pannello del PC.
  test('argomenti, punto d\'ingresso e motore non vengono dall\'intent', () {
    for (final pinned in [
      r'override\s+fun\s+getDartEntrypointArgs\(\)\s*:\s*List<String>\?\s*=\s*null\s*$',
      r'override\s+fun\s+getDartEntrypointFunctionName\(\)\s*:\s*String\s*=\s*"main"\s*$',
      r'override\s+fun\s+getCachedEngineId\(\)\s*:\s*String\?\s*=\s*null\s*$',
      r'override\s+fun\s+getCachedEngineGroupId\(\)\s*:\s*String\?\s*=\s*null\s*$',
      r'override\s+fun\s+shouldDestroyEngineWithHost\(\)\s*:\s*Boolean\s*=\s*true\s*$',
    ]) {
      expect(
        RegExp(pinned, multiLine: true).hasMatch(code),
        isTrue,
        reason: pinned,
      );
    }
  });

  test('la finestra-pannello parte solo dove i pannelli esistono', () {
    final main = File('lib/main.dart').readAsStringSync();
    expect(
      main.contains(
        "if (supportsPanelWindows && args.isNotEmpty && "
        "args.first == 'multi_window')",
      ),
      isTrue,
    );
    expect("args.first == 'multi_window'".allMatches(main), hasLength(1));
  });

  test('lo sfondo non viene dall\'intent', () {
    expect(
      RegExp(
        r'override\s+fun\s+getBackgroundMode\(\)\s*:\s*BackgroundMode\s*=\s*'
        r'BackgroundMode\.opaque\s*$',
        multiLine: true,
      ).hasMatch(code),
      isTrue,
    );
  });
}
