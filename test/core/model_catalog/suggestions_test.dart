import 'package:brainiac_plus/core/model_catalog/fit.dart';
import 'package:brainiac_plus/core/model_catalog/image_catalog.dart';
import 'package:brainiac_plus/core/model_catalog/machine_profile.dart';
import 'package:flutter_test/flutter_test.dart';

import 'machine_fixtures.dart';

/// The three readers «Consigliati per questa macchina» shows, as ids: rated
/// on [profile] at [now], with DS4 the chat engine.
List<String> _top(
  MachineProfile profile,
  GpuNow? now, {
  Set<String> installed = const {},
}) {
  final rated = [
    for (final e in readerEntries)
      (e, fitOf(e, profile, now, installed: installed.contains(e.id))),
  ];
  return [
    for (final e in suggestionsFor(
      rated,
      installedIds: installed,
      gpuHeld: now?.holder != null,
    ))
      e.id,
  ];
}

void main() {
  test('DS4 at 22 GB: the light ones that fit beside it first', () {
    expect(_top(r9700, nowDs4At22), [
      'qwen3-vl-4b',
      'glm-ocr-q8',
      'gemma4-12b',
    ]);
  });

  test('DS4 at 29,8 GB: nothing fits now, the lighter tier wins', () {
    expect(_top(r9700, nowDs4At29), [
      'qwen3-vl-4b',
      'glm-ocr-q8',
      'gemma4-12b',
    ]);
  });

  test('Qwen at 24 GB', () {
    expect(_top(r9700, nowQwenAt24), [
      'qwen3-vl-4b',
      'glm-ocr-q8',
      'gemma4-12b',
    ]);
  });

  test('a free GPU: the biggest that fits wins, one per family', () {
    expect(_top(r9700, nowFree), ['gemma4-26b', 'qwen3-vl-8b', 'glm-ocr-q8']);
  });

  test('an 8 GB NVIDIA card', () {
    expect(_top(nvidia8, nowNvidia8), [
      'qwen3-vl-4b',
      'glm-ocr-q8',
      'gemma4-12b',
    ]);
  });

  test('no GPU: CPU readers, the lighter first', () {
    expect(_top(noGpu, null), ['qwen3-vl-4b', 'glm-ocr-q8', 'gemma4-12b']);
  });

  test('an installed reader comes first', () {
    expect(_top(r9700, nowFree, installed: {'qwen3-vl-8b'}), [
      'qwen3-vl-8b',
      'gemma4-26b',
      'glm-ocr-q8',
    ]);
  });

  test('a superseded reader shows only once installed', () {
    expect(_top(r9700, nowFree), isNot(contains('qwen2.5vl-7b')));
    expect(
      _top(r9700, nowFree, installed: {'qwen2.5vl-7b'}),
      contains('qwen2.5vl-7b'),
    );
    expect(
      _top(r9700, nowFree, installed: {'qwen2.5vl-7b'}).first,
      'qwen2.5vl-7b',
    );
  });

  test('a model not for this user never shows, even installed', () {
    final top = _top(r9700, nowFree, installed: {'llama3.2-vision-11b'});
    expect(top, isNot(contains('llama3.2-vision-11b')));
    expect(top, isNot(contains('qwen3.8-27b')));
  });

  test('take caps the list', () {
    final rated = [
      for (final e in readerEntries) (e, fitOf(e, r9700, nowFree)),
    ];
    expect(
      suggestionsFor(rated, installedIds: const {}, gpuHeld: false, take: 1),
      hasLength(1),
    );
  });
}
