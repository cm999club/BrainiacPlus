import 'package:brainiac_plus/core/services/inference_activity.dart';
import 'package:brainiac_plus/core/services/inference_telemetry_service.dart';
import 'package:brainiac_plus/core/services/system_metrics_service.dart';
import 'package:brainiac_plus/features/ai_assistant/services/system_status_report.dart';
import 'package:brainiac_plus/features/dashboard/controllers/process_controller.dart';
import 'package:flutter_test/flutter_test.dart';

RealtimeSystemMetrics metrics({
  double cpu = 12.5,
  double memory = 41.0,
  int freeMemoryMB = 18000,
  int totalMemoryMB = 32000,
  int swapTotalMB = 8000,
  double swap = 3.0,
  List<double> load = const [0.8, 0.6, 0.5],
}) => RealtimeSystemMetrics(
  cpuUsagePercent: cpu,
  loadAverages: load,
  totalMemoryMB: totalMemoryMB,
  usedMemoryMB: totalMemoryMB - freeMemoryMB,
  freeMemoryMB: freeMemoryMB,
  memoryUsagePercent: memory,
  swapTotalMB: swapTotalMB,
  swapUsedMB: (swapTotalMB * swap / 100).round(),
  swapUsagePercent: swap,
  totalDiskGB: 1000,
  usedDiskGB: 400,
  freeDiskGB: 600,
  diskUsagePercent: 40,
  cpuCores: 16,
  cpuModel: 'AMD',
  hasGpu: true,
  gpuMemoryMB: 32000,
  lastUpdate: DateTime(2026, 9, 6),
  osName: 'Linux',
);

ProcessInfo proc(String command, {String cpu = '9.1', String mem = '4.2'}) =>
    ProcessInfo(pid: '1', user: 'x', cpu: cpu, mem: mem, command: command);

void main() {
  test('racconta CPU, memoria, swap e carico', () {
    final report = formatSystemStatus(metrics: metrics());

    expect(report, contains('CPU: 12.5%'));
    expect(report, contains('16 cores'));
    expect(report, contains('load 0.80 0.60 0.50'));
    expect(report, contains('Memory: 41.0%'));
    expect(report, contains('18000 MB free'));
    expect(report, contains('Swap: 3.0%'));
  });

  test('una macchina senza swap non riporta «0%»', () {
    // Zero swap non è una misura: è l'assenza di swap.
    final report = formatSystemStatus(
      metrics: metrics(swapTotalMB: 0, swap: 0),
    );

    expect(report, contains('Swap: none configured'));
    expect(report, isNot(contains('Swap: 0.0%')));
  });

  test('i dischi montati si elencano uno per uno', () {
    final report = formatSystemStatus(
      metrics: metrics(),
      disks: const [
        (mount: '/', percent: 40, freeGB: 120, totalGB: 200),
        (mount: '/home', percent: 71, freeGB: 58, totalGB: 200),
      ],
    );

    expect(report, contains('Disk /: 40%'));
    expect(report, contains('Disk /home: 71%'));
  });

  test('un disco oltre soglia porta con sé il verdetto del guardiano', () {
    final report = formatSystemStatus(
      metrics: metrics(),
      disks: const [(mount: '/home', percent: 94, freeGB: 12, totalGB: 200)],
    );

    // Lo stesso verdetto della plancia, non una percentuale da interpretare.
    expect(report, contains('Over threshold'));
    expect(report, contains('/home'));
    expect(report, contains('94%'));
  });

  test('sotto soglia non si inventa un allarme', () {
    final report = formatSystemStatus(
      metrics: metrics(),
      disks: const [(mount: '/', percent: 40, freeGB: 120, totalGB: 200)],
    );

    expect(report, isNot(contains('Over threshold')));
  });

  test('i primi processi si dicono col nome corto', () {
    final report = formatSystemStatus(
      metrics: metrics(),
      topCpu: [
        proc('/usr/lib/firefox/firefox --contentproc -childID 7'),
        proc('ollama serve', cpu: '5.0'),
      ],
      topMemory: [proc('brainiac_plus', mem: '11.3')],
    );

    // Una riga di ps completa di argomenti riempirebbe il contesto.
    expect(report, contains('firefox (9.1%)'));
    expect(report, isNot(contains('--contentproc')));
    expect(report, contains('ollama (5.0%)'));
    expect(report, contains('brainiac_plus (11.3%)'));
  });

  test('senza processi non compare una sezione fantasma', () {
    final report = formatSystemStatus(metrics: metrics());

    expect(report, isNot(contains('Top CPU')));
    expect(report, isNot(contains('Top memory')));
  });

  test('GPU e inferenza restano nel rapporto', () {
    final report = formatSystemStatus(
      metrics: metrics(),
      gpuLine: 'GPU card0: busy 12%, VRAM 900/32000 MB, temp 41°C',
      inferenceLine: 'Inference: 42.0 tok/s',
    );

    expect(report, contains('GPU card0'));
    expect(report, contains('42.0 tok/s'));
  });

  group('inferenceStatusLine: the agent\'s status tool reads the meter', () {
    // The tool's text stays English (D18); the line used to print the
    // per-scrape gauge, which read 0 between answers.
    var now = DateTime(2026, 10, 21, 12);
    InferenceActivity meter() =>
        InferenceActivity(now: () => now, frame: Duration.zero);

    InferenceCall stream(
      InferenceActivity m, {
      int tokens = 21,
      Duration gap = const Duration(milliseconds: 50),
    }) {
      final call = m.begin(url: 'http://127.0.0.1:8081', model: 'qwen3.8-27b');
      for (var i = 0; i < tokens; i++) {
        call.onEvent({
          'choices': [
            {
              'delta': {'content': 'x'},
            },
          ],
        });
        now = now.add(gap);
      }
      return call;
    }

    test('the last answer, with how its speed was taken', () {
      final m = meter();
      var call = stream(m);
      call.onEvent({
        'choices': const [],
        'timings': {'predicted_n': 21, 'predicted_per_second': 47.0},
      });
      call.end(CallEnd.ok);
      expect(
        inferenceStatusLine(m.value, null),
        'Inference: last answer 47.0 tok/s on qwen3.8-27b (server-measured)',
      );

      call = stream(m);
      call.onEvent({
        'choices': const [],
        'usage': {'prompt_tokens': 10, 'completion_tokens': 21},
      });
      call.end(CallEnd.ok);
      expect(
        inferenceStatusLine(m.value, null),
        'Inference: last answer 21.0 tok/s on qwen3.8-27b '
        '(measured by the app)',
      );

      call = stream(m);
      call.end(CallEnd.ok);
      expect(
        inferenceStatusLine(m.value, null),
        matches(
          RegExp(
            r'^Inference: last answer \d+\.\d tok/s on qwen3\.8-27b '
            r'\(estimated\)$',
          ),
        ),
      );
    });

    test('no answer yet: the server\'s average since it started', () {
      final t = InferenceTelemetryService.parse(
        'llamacpp:tokens_predicted_total 90321\n'
        'llamacpp:tokens_predicted_seconds_total 1888.43\n',
      );
      expect(
        inferenceStatusLine(meter().value, t),
        'Inference: llama.cpp average since server start 47.8 tok/s',
      );
    });

    test('nothing measured: it says so, never a zero', () {
      expect(
        inferenceStatusLine(meter().value, null),
        'Inference: local LLM speed unknown',
      );
      final idle = InferenceTelemetryService.parse(
        'llamacpp:requests_processing 0\n',
      );
      expect(
        inferenceStatusLine(meter().value, idle),
        'Inference: local LLM speed unknown',
      );

      // Under InferenceCall.minRate a speed is not a number (D4), here as
      // in the chip: a 0.04 tok/s from the server would print «0.0 tok/s»
      // and the agent would believe the engine stalled.
      final noZero = isNot(matches(RegExp(r'\b0([.,]0)? tok/s')));
      final m = meter();
      var call = stream(m);
      call.onEvent({
        'choices': const [],
        'timings': {'predicted_n': 21, 'predicted_per_second': 0.04},
      });
      call.end(CallEnd.ok);
      expect(m.value.lastCompleted?.finalTokensPerSecond, 0.04);
      var line = inferenceStatusLine(m.value, null);
      expect(line, noZero);
      expect(line, isNot(startsWith('Inference: last answer')));
      expect(line, 'Inference: local LLM speed unknown');

      // Four tokens in ten seconds, measured by the app: 0.4 tok/s.
      call = stream(m, tokens: 4, gap: const Duration(seconds: 10) ~/ 3);
      call.end(CallEnd.ok);
      expect(m.value.lastCompleted?.finalTokensPerSecond, closeTo(0.4, 0.01));
      line = inferenceStatusLine(m.value, null);
      expect(line, noZero);
      expect(line, isNot(startsWith('Inference: last answer')));

      // A sub-floor last answer falls through to the server's average…
      final healthy = InferenceTelemetryService.parse(
        'llamacpp:tokens_predicted_total 90321\n'
        'llamacpp:tokens_predicted_seconds_total 1888.43\n',
      );
      expect(
        inferenceStatusLine(m.value, healthy),
        'Inference: llama.cpp average since server start 47.8 tok/s',
      );
      // …and a sub-floor average is absent too, never «0.2 tok/s».
      final crawling = InferenceTelemetryService.parse(
        'llamacpp:tokens_predicted_total 2\n'
        'llamacpp:tokens_predicted_seconds_total 10\n',
      );
      line = inferenceStatusLine(m.value, crawling);
      expect(line, noZero);
      expect(line, 'Inference: local LLM speed unknown');
    });

    test('busy: the app\'s open calls, else a request from outside', () {
      final m = meter();
      final a = stream(m);
      expect(
        inferenceStatusLine(m.value, null),
        endsWith('; busy: 1 call open'),
      );
      final b = m.begin(url: 'http://127.0.0.1:8081', model: 'qwen3.8-27b');
      expect(
        inferenceStatusLine(m.value, null),
        endsWith('; busy: 2 calls open'),
      );
      a.end(CallEnd.ok);
      b.end(CallEnd.ok);

      final outside = InferenceTelemetryService.parse(
        'llamacpp:requests_processing 1\n',
      );
      expect(
        inferenceStatusLine(m.value, outside),
        endsWith('; llama.cpp busy with a request from outside the app'),
      );
      expect(inferenceStatusLine(m.value, null), isNot(contains('busy')));
    });
  });

  group('parseDiskUsage sull\'output vero di df', () {
    // Copiato dal `df` di questa macchina, non inventato.
    const real = '''
Mounted on                Use% Avail 1G-blocks
/                          39%  2151      3664
/sys/firmware/efi/efivars  60%     1         1
/boot                       9%     2         2
/boot/efi                   1%     2         2
''';

    test('legge i mount reali', () {
      final disks = parseDiskUsage(real);

      expect(disks.map((d) => d.mount), containsAll(['/', '/boot']));
      final root = disks.firstWhere((d) => d.mount == '/');
      expect(root.percent, 39);
      expect(root.freeGB, 2151);
      expect(root.totalGB, 3664);
    });

    test('scarta le pseudo-partizioni', () {
      final disks = parseDiskUsage(real);

      // /sys/firmware/efi/efivars riempie l'elenco e non è spazio che si
      // possa liberare.
      expect(
        disks.map((d) => d.mount),
        isNot(contains('/sys/firmware/efi/efivars')),
      );
    });

    test('un output vuoto o illeggibile è una lista vuota, non un errore', () {
      expect(parseDiskUsage(''), isEmpty);
      expect(parseDiskUsage('df: command not found'), isEmpty);
    });

    test('i mount letti arrivano al rapporto e ai verdetti', () {
      final report = formatSystemStatus(
        metrics: metrics(),
        disks: parseDiskUsage('''
Mounted on   Use% Avail 1G-blocks
/home         94%    12       200
'''),
      );

      expect(report, contains('Disk /home: 94%'));
      expect(report, contains('Over threshold'));
    });
  });
}
