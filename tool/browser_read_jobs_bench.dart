// Misura a mano la lettura fuori dall'isolate dell'interfaccia (spec
// 2026-11-23 lettura in isolate, §8 e §10): ogni lettura salvata passa da
// `readJob` in linea e nell'isolate, venti volte per modo. Le uscite dei due
// modi devono essere uguali; il tempo di lavoro dell'isolate dice quanto
// margine lascia il tetto di 10 s. Fuori dal gate: le letture sono pagine
// web vere e non stanno nel repo.
//
//   dart run tool/browser_read_jobs_bench.dart <cartella>
//
// La cartella è quella di `tool/browser_read_bench.dart`: una lettura per
// file, `playwright-<pagina>.txt` e `devtools-<pagina>.txt`. Esce con 1 se
// i due modi danno uscite diverse o una lettura non riesce.
import 'dart:io';

import 'package:brainiac_plus/core/browser/browser_backend.dart';
import 'package:brainiac_plus/core/browser/browser_job.dart';
import 'package:brainiac_plus/features/ai_assistant/services/browser_interaction.dart';
import 'package:brainiac_plus/features/ai_assistant/services/browser_jobs.dart';

Future<void> main(List<String> args) async {
  if (args.length != 1) {
    stderr.writeln(
      'uso: dart run tool/browser_read_jobs_bench.dart <cartella>',
    );
    exit(2);
  }
  final files = Directory(args.single).listSync().whereType<File>().where((f) {
    final n = f.uri.pathSegments.last;
    return (n.startsWith('devtools-') || n.startsWith('playwright-')) &&
        n.endsWith('.txt') &&
        !n.contains('stderr');
  }).toList()..sort((a, b) => a.path.compareTo(b.path));
  final all = <int>[];
  var bad = 0;
  for (final f in files) {
    final name = f.uri.pathSegments.last;
    final text = f.readAsStringSync();
    final backend = name.startsWith('devtools')
        ? kBrowserBackendChromeDevtools
        : kBrowserBackendPlaywright;
    String? first;
    final work = <int>[];
    for (var i = 0; i < 20; i++) {
      for (final jobs in [
        const InlineBrowserJobs() as BrowserJobs,
        const IsolateBrowserJobs(),
      ]) {
        final end = await jobs
            .start(
              readJob,
              ReadJobInput(
                reply: DecodedBrowserReply(text: text, isError: false),
                backend: backend,
                room: 12000,
                secretCheck: false,
              ),
              // Il controllo dei campi fallito: ogni campo si copre.
              answer: (_) async => (verdicts: null, dialog: false),
            )
            .end;
        final done = end is BrowserJobDone<ReadJobResult> ? end : null;
        final page = done?.value;
        if (done == null || page is! ReadPage) {
          stdout.writeln('$name: ${end.runtimeType}');
          bad++;
          continue;
        }
        final out = '${page.body}\n${_shape(page.elements)}';
        if ((first ??= out) != out) bad++;
        if (jobs is IsolateBrowserJobs) work.add(done.work.inMicroseconds);
      }
    }
    if (work.isEmpty) continue;
    work.sort();
    all.addAll(work);
    stdout.writeln(
      '$name, ${(text.length / 1024).round()} KB: lavoro mediano '
      '${_ms(work[work.length ~/ 2])}, P95 ${_ms(_p95(work))}',
    );
  }
  if (all.isEmpty) {
    stdout.writeln('Nessuna lettura in ${args.single}.');
    exit(1);
  }
  all.sort();
  stdout.writeln(
    'In tutto ${all.length} letture nell\'isolate: P95 ${_ms(_p95(all))}, '
    'massimo ${_ms(all.last)}; uscite diverse o fallite: $bad.',
  );
  if (bad > 0) exit(1);
}

int _p95(List<int> sorted) => sorted[((sorted.length - 1) * 0.95).round()];

String _ms(int micros) => '${(micros / 1000).toStringAsFixed(1)} ms';

String _shape(Map<String, BrowserElement> els) => [
  for (final e in els.values)
    '${e.ref}|${e.role}|${e.label}|${e.inForm}|${e.doubtful}|${e.frame}|'
        '${e.password}|${e.passwordUnknown}',
].join('\n');
