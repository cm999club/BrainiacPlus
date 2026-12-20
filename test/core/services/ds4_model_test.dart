import 'dart:convert';

import 'package:brainiac_plus/core/services/ds4_model.dart';
import 'package:brainiac_plus/core/services/model_maker.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('the catalog: six DwarfStar models, with the server id and the '
      'download target of each', () {
    final byTarget = {for (final m in Ds4Model.catalog) m.target: m};
    expect(byTarget.keys, [
      'ds4f-q2',
      'ds41f-q2',
      'pro-q2-imatrix',
      'glm53-q2',
      'glm-antirez-q2',
      'qwen38-q2',
    ]);
    expect(
      {for (final m in Ds4Model.catalog) m.target: m.serverId},
      {
        'ds4f-q2': 'deepseek-v4-flash',
        'ds41f-q2': 'deepseek-v4.1-flash',
        'pro-q2-imatrix': 'deepseek-v4-pro',
        'glm53-q2': 'glm-5.3-flash',
        'glm-antirez-q2': 'glm-5.2',
        'qwen38-q2': 'qwen3.8-flash-next',
      },
    );
    expect(byTarget['ds4f-q2']!.diskSize, '81 GiB');
    expect(byTarget['ds41f-q2']!.diskSize, '341 GiB');
    expect(byTarget['pro-q2-imatrix']!.diskSize, '430 GB');
    expect(byTarget['glm53-q2']!.diskSize, '90 GiB');
    expect(byTarget['glm-antirez-q2']!.diskSize, '262 GB');
    expect(byTarget['qwen38-q2']!.diskSize, '137 GiB');
  });

  test('what runs on ROCm, as upstream says', () {
    final rocm = {for (final m in Ds4Model.catalog) m.target: m.rocm};
    expect(rocm, {
      'ds4f-q2': Ds4Rocm.yes,
      'ds41f-q2': Ds4Rocm.textStreaming,
      'pro-q2-imatrix': Ds4Rocm.unknown,
      'glm53-q2': Ds4Rocm.yes,
      'glm-antirez-q2': Ds4Rocm.yes,
      'qwen38-q2': Ds4Rocm.no,
    });
  });

  test('each model has its maker', () {
    final makers = {for (final m in Ds4Model.catalog) m.target: m.maker};
    expect(makers['ds4f-q2'], ModelMaker.deepseek);
    expect(makers['ds41f-q2'], ModelMaker.deepseek);
    expect(makers['pro-q2-imatrix'], ModelMaker.deepseek);
    expect(makers['glm53-q2'], ModelMaker.zai);
    expect(makers['glm-antirez-q2'], ModelMaker.zai);
    expect(makers['qwen38-q2'], ModelMaker.qwen);
  });

  test('a file is recognized by its name, current or previous release', () {
    // The file on this machine: the release before Flash 0731, no suffix.
    expect(
      Ds4Model.fromFile(
        'DeepSeek-V4-Flash-IQ2XXS-w2Q2K-AProjQ8-SExpQ8-OutQ8-chat-v2-'
        'imatrix.gguf',
      ),
      Ds4Model.flashQ2,
    );
    expect(
      Ds4Model.fromFile(
        'DeepSeek-V4-Flash-IQ2XXS-w2Q2K-AProjQ8-SExpQ8-OutQ8-chat-v2-'
        'imatrix-0731.gguf',
      ),
      Ds4Model.flashQ2,
    );
    expect(Ds4Model.fromFile('gguf/GLM-5.3-Flash-Q2.gguf')?.target, 'glm53-q2');
    expect(
      Ds4Model.fromFile('/home/u/ai/ds4/gguf/glm-5.3-flash-q2.GGUF')?.target,
      'glm53-q2',
    );
    expect(Ds4Model.fromFile('foo.gguf'), isNull);
    expect(Ds4Model.fromFile(''), isNull);
    expect(Ds4Model.fromFile(null), isNull);
  });

  test('a server id names its model', () {
    expect(Ds4Model.fromServerId('glm-5.2')?.target, 'glm-antirez-q2');
    expect(Ds4Model.fromServerId('deepseek-v4-flash'), Ds4Model.flashQ2);
    expect(Ds4Model.fromServerId('nope'), isNull);
    expect(Ds4Model.fromServerId(null), isNull);
  });

  test('the command downloads its target', () {
    expect(
      Ds4Model.fromServerId('glm-5.3-flash')!.command,
      './download_model.sh glm53-q2',
    );
  });

  // DS4 tells a GGUF's family by `general.architecture`; a build that does
  // not carry the name cannot load it. The July build in ~/ai/ds4 knows
  // only DeepSeek V4 (review, 2026-11-20).
  test('each model names the family DS4 loads it as', () {
    expect(
      {for (final m in Ds4Model.catalog) m.target: m.arch},
      {
        'ds4f-q2': 'deepseek4',
        'ds41f-q2': 'deepseek41',
        'pro-q2-imatrix': 'deepseek4',
        'glm53-q2': 'glm5-next',
        'glm-antirez-q2': 'glm-dsa',
        'qwen38-q2': 'qwen4exp',
      },
    );
  });

  test('a build loads the families its binary names, and DeepSeek V4 '
      'always', () {
    List<int> binary(String text) => latin1.encode(text);
    // The July build: only DeepSeek V4's own keys.
    expect(
      Ds4Model.loadableArchs(binary('x\u0000deepseek4.block_count\u0000y')),
      {'deepseek4'},
    );
    // A newer one: the family as a string, or as the prefix of its keys.
    expect(
      Ds4Model.loadableArchs(
        binary(
          'glm-dsa\u0000glm5-next.block_count\u0000'
          'deepseek41.sliding_window\u0000qwen4exp\u0000',
        ),
      ),
      {'deepseek4', 'deepseek41', 'glm-dsa', 'glm5-next', 'qwen4exp'},
    );
    // A longer word is not the family.
    expect(Ds4Model.loadableArchs(binary('glm-dsax\u0000qwen4expy')), {
      'deepseek4',
    });
  });

  test('without knowing the build, nothing is ruled out', () {
    final glm = Ds4Model.catalog.firstWhere((m) => m.target == 'glm53-q2');
    expect(glm.loadsWith(null), isTrue);
    expect(glm.loadsWith(const {'deepseek4'}), isFalse);
    expect(glm.loadsWith(const {'deepseek4', 'glm5-next'}), isTrue);
  });
}
