import 'package:brainiac_plus/features/ai_assistant/vault/vault_nfc.dart';
import 'package:flutter_test/flutter_test.dart';

// F6 spec §3.3, step 1: every vault path component is NFC first, so a name
// typed on Linux and the same name unpacked from a macOS archive (NFD) are
// one name, and the case-insensitive collision check sees them as one.
// Expected values from Python's unicodedata.normalize('NFC', …), the same
// data the table is generated from.

String _hex(String s) => s.runes
    .map((r) => r.toRadixString(16).toUpperCase().padLeft(4, '0'))
    .join(' ');

void main() {
  void nfc(String input, String expectedHex) =>
      expect(_hex(toNfc(input)), expectedHex, reason: _hex(input));

  test('ASCII and already composed text come back as they are', () {
    expect(toNfc(''), '');
    expect(toNfc('lib/main.dart'), 'lib/main.dart');
    expect(toNfc('caffè già città'), 'caffè già città');
    // An emoji outside the BMP, with its surrogate pair, is untouched.
    expect(toNfc('ok \u{1F600}'), 'ok \u{1F600}');
  });

  test('a base letter and its combining mark become the composed letter', () {
    nfc('é', '00E9');
    nfc('Å', '00C5');
    nfc('café', '0063 0061 0066 00E9');
    nfc('ȫ', '022B');
  });

  test('singletons map to their canonical character', () {
    nfc('Å', '00C5'); // ANGSTROM SIGN
    nfc('Ω', '03A9'); // OHM SIGN
  });

  test('marks are put in canonical order before composing', () {
    // acute (230) after dot below (220): the dot below composes first.
    nfc('ạ́', '1EA1 0301');
    nfc('ḍ̇', '1E0D 0307');
    nfc('q̣̇', '0071 0323 0307');
  });

  test('composition exclusions stay decomposed', () {
    nfc('क़', '0915 093C'); // DEVANAGARI LETTER QA
    nfc('\u{1D15E}', '1D157 1D165'); // MUSICAL SYMBOL HALF NOTE
    nfc('̈́', '0308 0301'); // a non-starter decomposition
  });

  test('two starters can compose, and Hangul composes by arithmetic', () {
    nfc('ୋ', '0B4B');
    nfc('각', 'AC01');
    nfc('각', 'AC01');
  });

  test('an unpaired surrogate passes through without breaking the rest', () {
    final s = 'a\uD800é';
    expect(_hex(toNfc(s)), '0061 D800 00E9');
  });
}
