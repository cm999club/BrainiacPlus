/// Project history, live check (spec 2026-11-10 §8): «In breve» and
/// «✦ Spiega» on a real commit of this repository, through the real
/// local model (Qwen on llama.cpp), and «Prova questa versione» there and
/// back on a real clone with unsaved work.
///
/// Skipped unless `HISTORY_LIVE=1`, so the normal suite ignores it:
///
///   HISTORY_LIVE=1 flutter test test/live/history_live_check_test.dart
///
/// It needs the GPU free (no agent live check, no Qwen slot busy) and
/// fails rather than wait.
@Tags(['live'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/git_history/ai_context.dart';
import 'package:brainiac_plus/core/git_history/history_reader.dart';
import 'package:brainiac_plus/core/git_history/time_travel.dart';
import 'package:brainiac_plus/core/git_history/time_travel_state.dart';
import 'package:brainiac_plus/core/model_params/model_params_resolver.dart';
import 'package:brainiac_plus/core/model_params/model_profile.dart';
import 'package:brainiac_plus/core/services/github/project_repo.dart';
import 'package:brainiac_plus/core/services/local_ai_presets.dart';
import 'package:brainiac_plus/core/services/ollama_service.dart';
import 'package:brainiac_plus/features/ai_assistant/services/inference_gate.dart';
import 'package:brainiac_plus/features/dashboard/history/history_explainer.dart';
import 'package:brainiac_plus/features/dashboard/history/widgets/commit_detail.dart';
import 'package:flutter_test/flutter_test.dart';

import 'live_guards.dart';

const String _skipReason =
    'live check — HISTORY_LIVE=1 flutter test test/live/history_live_check_test.dart';

final bool _live = Platform.environment['HISTORY_LIVE'] == '1';
const String _qwen = LocalAiPresets.llamacppBaseUrl;

// ignore: avoid_print
void _log(String line) => print('HISTORY-LIVE $line');

Future<bool> _answers(String url) async {
  try {
    final c = HttpClient()..connectionTimeout = const Duration(seconds: 3);
    final r = await (await c.getUrl(Uri.parse(url))).close();
    c.close();
    return r.statusCode == 200;
  } catch (_) {
    return false;
  }
}

Future<Object?> _getJson(String url) async {
  final c = HttpClient();
  final r = await (await c.getUrl(Uri.parse(url))).close();
  final body = await r.transform(utf8.decoder).join();
  c.close();
  return jsonDecode(body);
}

void main() {
  test(
    'In breve and Spiega on a real commit, trial there and back',
    () async {
      await requireNoAgentRun();
      await requireQwenIdle(
        answers: () => _answers('$_qwen/health'),
        slots: () => _getJson('$_qwen/slots'),
      );

      // A clone of this repository: real history, nothing touched here.
      final tmp = Directory.systemTemp.createTempSync('history_live');
      addTearDown(() => tmp.deleteSync(recursive: true));
      final root = '${tmp.path}/repo';
      final clone = await Process.run('git', [
        'clone',
        '-q',
        '--no-local',
        '--depth',
        '30',
        'file://${Directory.current.path}',
        root,
      ]);
      expect(clone.exitCode, 0, reason: '${clone.stderr}');
      for (final kv in const [
        ['user.name', 'Prova'],
        ['user.email', 'prova@example.it'],
      ]) {
        await Process.run('git', ['-C', root, 'config', kv[0], kv[1]]);
      }

      final reader = HistoryReader(runGit);
      final page = await reader.page(root, count: 30);
      expect(page, isNotEmpty);
      final commit = page.firstWhere((c) => !c.isMerge);
      final files = await reader.files(
        root,
        await reader.parentOf(root, commit.sha),
        commit.sha,
      );
      final context = await commitContext(reader, root, commit, files);
      _log(
        'commit ${commit.short} «${commit.subject}», ${files.length} file, '
        'context ${context.length} chars',
      );

      final explainer = HistoryExplainer(
        llm: OllamaService(
          baseUrl: LocalAiPresets.llamacppBaseUrl,
          model: LocalAiPresets.llamacppModel,
        ),
        params: () => resolveModelParams(
          ModelProfiles.defaults,
          ModelUse.historyExplainer,
        ),
        gate: InferenceGate(),
      );

      final watch = Stopwatch()..start();
      final summary = await explainer.summarize(context).join();
      _log('In breve in ${watch.elapsed.inMilliseconds} ms:\n$summary');
      expect(summary.trim(), isNotEmpty);
      expect(parseRisk(summary), isNot(Risk.unknown), reason: summary);

      final d = await reader.fileDiff(
        root,
        await reader.parentOf(root, commit.sha),
        commit.sha,
        files.firstWhere((f) => !f.binary),
      );
      final block = d!.hunks.first.lines
          .where((l) => l.kind.name != 'context')
          .map((l) => '${l.kind.name == 'added' ? '+' : '-'}${l.text}')
          .join('\n');
      watch.reset();
      final explained = await explainer.explainBlock(context, block).join();
      _log('Spiega in ${watch.elapsed.inMilliseconds} ms:\n$explained');
      expect(explained.trim(), isNotEmpty);

      // Trial there and back with unsaved and untracked work.
      File('$root/README.md').writeAsStringSync('modifica non salvata\n');
      File('$root/nuovo_file.txt').writeAsStringSync('non tracciato\n');
      final before = await Process.run('git', [
        '-C',
        root,
        'status',
        '--porcelain',
      ]);
      final travel = TimeTravel(runGit);
      final older = page.length > 5 ? page[5] : page.last;
      expect(await travel.enter(root, older.sha), isA<TravelOk>());
      expect(readTimeTravelSync(root)!.trialSha, older.sha);
      expect(await travel.returnToPresent(root), isA<TravelOk>());
      final after = await Process.run('git', [
        '-C',
        root,
        'status',
        '--porcelain',
      ]);
      expect(after.stdout, before.stdout);
      expect(
        File('$root/README.md').readAsStringSync(),
        'modifica non salvata\n',
      );
      expect(File('$root/nuovo_file.txt').existsSync(), isTrue);
      expect(readTimeTravelSync(root), isNull);
    },
    skip: _live ? false : _skipReason,
    timeout: const Timeout(Duration(minutes: 10)),
  );
}
