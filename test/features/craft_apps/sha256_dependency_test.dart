import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';

/// `package:crypto` è una dipendenza diretta perché l'aggiornamento delle
/// app Craft verifica lo SHA-256 dei bundle Flatpak scaricati prima di
/// installarli. Il vettore è quello di FIPS 180-2 per "abc".
void main() {
  test('sha256 di "abc" è il vettore noto di FIPS 180-2', () {
    expect(
      sha256.convert(utf8.encode('abc')).toString(),
      'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad',
    );
  });

  test('a pezzi (come uno stream da file) dà lo stesso digest', () async {
    final chunks = Stream<List<int>>.fromIterable([
      utf8.encode('a'),
      utf8.encode('bc'),
    ]);
    final digest = await sha256.bind(chunks).first;
    expect(
      digest.toString(),
      'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad',
    );
  });
}
