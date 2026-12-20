import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/config/app_version.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/graph_recorder.dart';
import 'package:brainiac_plus/features/ai_assistant/observability/metrics_http_server.dart';
import 'package:brainiac_plus/features/ai_assistant/observability/metrics_registry.dart';
import 'package:flutter_test/flutter_test.dart';

/// The sample lines of [metric] (no HELP/TYPE), e.g. `x_total{a="v"} 0`.
List<String> _lines(String render, String metric) => [
  for (final l in render.split('\n'))
    if (l.startsWith('$metric{') || l.startsWith('$metric ')) l,
];

void main() {
  group('MetricsRegistry', () {
    test('counter renders HELP/TYPE and labeled series', () {
      final r = MetricsRegistry();
      final c = r.counter('x_total', 'help text', labelNames: ['a']);
      c.inc(labels: {'a': 'v'});
      c.inc(labels: {'a': 'v'}, by: 2);
      final out = r.render();
      expect(out, contains('# HELP x_total help text\n'));
      expect(out, contains('# TYPE x_total counter\n'));
      expect(out, contains('x_total{a="v"} 3'));
    });

    test('label values are escaped (backslash, quote, newline)', () {
      final r = MetricsRegistry();
      r.gauge('g', 'h', labelNames: ['p']).set(1, labels: {'p': 'a"b\\c\nd'});
      expect(r.render(), contains(r'g{p="a\"b\\c\nd"} 1'));
    });

    test('histogram renders cumulative buckets, +Inf, sum and count', () {
      final r = MetricsRegistry();
      final h = r.histogram('d_seconds', 'h', buckets: [1, 5]);
      h.observe(0.5);
      h.observe(3);
      h.observe(60);
      final out = r.render();
      expect(out, contains('d_seconds_bucket{le="1"} 1'));
      expect(out, contains('d_seconds_bucket{le="5"} 2'));
      expect(out, contains('d_seconds_bucket{le="+Inf"} 3'));
      expect(out, contains('d_seconds_sum 63.5'));
      expect(out, contains('d_seconds_count 3'));
    });

    test('series without observations render nothing but HELP/TYPE', () {
      final r = MetricsRegistry();
      r.counter('never_total', 'h', labelNames: ['a']);
      expect(r.render(), isNot(contains('never_total{')));
    });
  });

  group('BrainiacMetrics', () {
    RunMeta meta({String outcome = 'completed', int? pTok, int? cTok}) =>
        RunMeta(
          outcome: outcome,
          startedAt: DateTime(2026, 8, 24),
          durationMs: 2500,
          iterations: 3,
          source: 'background',
          planMode: false,
          promptTokens: pTok,
          completionTokens: cTok,
        );

    test('onRun increments runs_total and observes histograms', () {
      final m = BrainiacMetrics();
      m.onRun(meta());
      final out = m.registry.render();
      expect(
        out,
        contains(
          'brainiacplus_runs_total{outcome="completed",plan_mode="false",source="background"} 1',
        ),
      );
      expect(
        out,
        contains(
          'brainiacplus_run_duration_seconds_bucket{le="5",source="background"} 1',
        ),
      );
      expect(
        out,
        contains(
          'brainiacplus_run_iterations_bucket{le="4",source="background"} 1',
        ),
      );
    });

    test('tokens only counted when present', () {
      final m = BrainiacMetrics();
      m.onRun(meta());
      // Declared at zero from the start (they used to be absent until the
      // first run that reported usage); a run without usage leaves them 0.
      expect(
        m.registry.render(),
        contains('brainiacplus_run_tokens_total{direction="prompt"} 0'),
      );
      expect(
        m.registry.render(),
        contains('brainiacplus_run_tokens_total{direction="completion"} 0'),
      );
      m.onRun(meta(pTok: 10, cTok: 20));
      expect(
        m.registry.render(),
        contains('brainiacplus_run_tokens_total{direction="prompt"} 10'),
      );
      expect(
        m.registry.render(),
        contains('brainiacplus_run_tokens_total{direction="completion"} 20'),
      );
    });

    test('gauges: queue, backend_up, failover, build_info', () {
      final m = BrainiacMetrics();
      m.setQueueDepth(queued: 2, running: 1);
      m.setBackendUp('ds4', true);
      m.setBackendUp('ollama', false);
      m.setFailover(true);
      final out = m.registry.render();
      expect(out, contains('brainiacplus_queue_depth{state="queued"} 2'));
      expect(out, contains('brainiacplus_queue_depth{state="running"} 1'));
      expect(out, contains('brainiacplus_backend_up{backend="ds4"} 1'));
      expect(out, contains('brainiacplus_backend_up{backend="ollama"} 0'));
      expect(out, contains('brainiacplus_failover_active 1'));
      expect(
        out,
        contains('brainiacplus_build_info{version="$kAppVersion"} 1'),
      );
    });
  });

  group('declared label values', () {
    test('a cartesian declaration starts every series at zero', () {
      final r = MetricsRegistry();
      r.counter(
        'x_total',
        'h',
        labels: {
          'a': ['v', 'w'],
          'b': ['1', '2', '3'],
        },
      );
      final lines = _lines(r.render(), 'x_total');
      expect(lines, hasLength(6));
      expect(lines, everyElement(endsWith(' 0')));
      expect(lines, contains('x_total{a="w",b="3"} 0'));
    });

    test('a metric declared with no labels starts as one series at '
        'zero', () {
      final r = MetricsRegistry();
      final c = r.counter('pruned_total', 'h', labels: const {});
      expect(_lines(r.render(), 'pruned_total'), ['pruned_total 0']);
      c.inc(by: 2);
      expect(_lines(r.render(), 'pruned_total'), ['pruned_total 2']);
    });

    test('a declaration that disagrees with itself fires the assert', () {
      final r = MetricsRegistry();
      expect(
        () => r.counter(
          'x_total',
          'h',
          labelNames: ['a'],
          labels: {
            'b': ['v'],
          },
        ),
        throwsA(isA<AssertionError>()),
      );
      expect(
        () => r.counter(
          'y_total',
          'h',
          labels: {
            'a': ['v'],
          },
          series: [
            {'a': 'w'},
          ],
        ),
        throwsA(isA<AssertionError>()),
      );
    });

    test('a declared gauge starts at zero too', () {
      final r = MetricsRegistry();
      final g = r.gauge(
        'nodes',
        'h',
        labels: {
          'type': ['task', 'file'],
        },
      );
      expect(_lines(r.render(), 'nodes'), [
        'nodes{type="file"} 0',
        'nodes{type="task"} 0',
      ]);
      g.set(7, labels: {'type': 'task'});
      expect(r.render(), contains('nodes{type="task"} 7'));
    });

    test('explicit tuples declare only those series', () {
      final r = MetricsRegistry();
      final c = r.counter(
        'e_total',
        'h',
        series: [
          {'s': 'task', 't': 'file', 'rel': 'wrote'},
          {'s': 'task', 't': 'command', 'rel': 'ran'},
        ],
      );
      expect(_lines(r.render(), 'e_total'), [
        'e_total{rel="ran",s="task",t="command"} 0',
        'e_total{rel="wrote",s="task",t="file"} 0',
      ]);
      c.inc(labels: {'s': 'task', 't': 'file', 'rel': 'wrote'});
      expect(r.render(), contains('e_total{rel="wrote",s="task",t="file"} 1'));
    });

    test('labels plus tuples: values checked against the labels, only the '
        'tuples start at zero', () {
      final r = MetricsRegistry();
      final c = r.counter(
        'k_total',
        'h',
        labels: {
          'a': ['x', 'y', 'z'],
        },
        series: [
          {'a': 'x'},
        ],
      );
      expect(_lines(r.render(), 'k_total'), ['k_total{a="x"} 0']);
      c.inc(labels: {'a': 'z'}); // in the set: no assert
      expect(r.render(), contains('k_total{a="z"} 1'));
    });

    test('an out-of-set value goes to other, and the assert fires in '
        'debug', () {
      final r = MetricsRegistry();
      final c = r.counter(
        'x_total',
        'h',
        labels: {
          'a': ['v', 'w'],
        },
      );
      expect(
        () => c.inc(labels: {'a': '/home/u/secret "prompt"\n'}),
        throwsA(isA<AssertionError>()),
      );
      final out = r.render();
      // Recorded as other, before the assert: release builds count it.
      expect(out, contains('x_total{a="other"} 1'));
      expect(out, isNot(contains('secret')));
      expect(out, contains('x_total{a="v"} 0'));
    });

    test('other is not started at zero unless declared, and a declared '
        'other takes values without an assert', () {
      final r = MetricsRegistry();
      r.counter(
        'x_total',
        'h',
        labels: {
          'a': ['v'],
        },
      );
      expect(r.render(), isNot(contains('a="other"')));
      final c = r.counter(
        'p_total',
        'h',
        labels: {
          'p': ['rete7', 'other', 'none'],
        },
      );
      expect(r.render(), contains('p_total{p="other"} 0'));
      c.inc(labels: {'p': 'other'});
      expect(r.render(), contains('p_total{p="other"} 1'));
    });

    test('wrong label keys fire the assert; extra keys are dropped and '
        'missing ones read other', () {
      final r = MetricsRegistry();
      final c = r.counter(
        'x_total',
        'h',
        labels: {
          'a': ['v'],
          'b': ['1'],
        },
      );
      expect(
        () => c.inc(labels: {'a': 'v', 'b': '1', 'prompt': 'leak'}),
        throwsA(isA<AssertionError>()),
      );
      expect(r.render(), contains('x_total{a="v",b="1"} 1'));
      expect(r.render(), isNot(contains('leak')));
      expect(() => c.inc(labels: {'a': 'v'}), throwsA(isA<AssertionError>()));
      expect(r.render(), contains('x_total{a="v",b="other"} 1'));
    });

    test('keys are checked on undeclared (labelNames) metrics too', () {
      final r = MetricsRegistry();
      final g = r.gauge('g', 'h', labelNames: ['backend']);
      expect(
        () => g.set(1, labels: {'url': 'http://127.0.0.1:11434'}),
        throwsA(isA<AssertionError>()),
      );
      expect(r.render(), isNot(contains('11434')));
      final plain = r.counter('plain_total', 'h');
      expect(
        () => plain.inc(labels: {'a': 'b'}),
        throwsA(isA<AssertionError>()),
      );
      expect(r.render(), contains('plain_total 1'));
    });

    test('a declared histogram starts each series empty, every bucket '
        'at zero', () {
      final r = MetricsRegistry();
      final h = r.histogram(
        'd_seconds',
        'h',
        buckets: [1, 5],
        labels: {
          's': ['a', 'b'],
        },
      );
      final out = r.render();
      expect(out, contains('d_seconds_bucket{le="1",s="a"} 0'));
      expect(out, contains('d_seconds_bucket{le="+Inf",s="b"} 0'));
      expect(out, contains('d_seconds_sum{s="a"} 0'));
      expect(out, contains('d_seconds_count{s="b"} 0'));
      h.observe(3, labels: {'s': 'b'});
      expect(r.render(), contains('d_seconds_bucket{le="5",s="b"} 1'));
      expect(r.render(), contains('d_seconds_count{s="a"} 0'));
      expect(
        () => h.observe(3, labels: {'s': 'zzz'}),
        throwsA(isA<AssertionError>()),
      );
      expect(r.render(), contains('d_seconds_count{s="other"} 1'));
    });
  });

  group('BrainiacMetrics from the start', () {
    RunMeta run({String outcome = 'completed', String source = 'inline'}) =>
        RunMeta(
          outcome: outcome,
          startedAt: DateTime(2026, 10, 12),
          durationMs: 1000,
          iterations: 1,
          source: source,
          planMode: false,
        );

    test('render() before any onRun already has all 30 runs_total series '
        'at 0; after one onRun exactly one series is 1', () {
      final m = BrainiacMetrics();
      final before = _lines(m.registry.render(), 'brainiacplus_runs_total');
      expect(before, hasLength(30));
      expect(before, everyElement(endsWith(' 0')));

      m.onRun(run());
      final after = _lines(m.registry.render(), 'brainiacplus_runs_total');
      expect(after, hasLength(30));
      expect(after.where((l) => l.endsWith(' 1')), [
        'brainiacplus_runs_total{outcome="completed",plan_mode="false",source="inline"} 1',
      ]);
      expect(after.where((l) => l.endsWith(' 0')), hasLength(29));
    });

    test('the histograms by source and the token directions start at '
        'zero too', () {
      final out = BrainiacMetrics().registry.render();
      for (final s in ['inline', 'background', 'team']) {
        expect(
          out,
          contains('brainiacplus_run_duration_seconds_count{source="$s"} 0'),
        );
        expect(
          out,
          contains('brainiacplus_run_iterations_count{source="$s"} 0'),
        );
      }
      expect(_lines(out, 'brainiacplus_run_tokens_total'), [
        'brainiacplus_run_tokens_total{direction="completion"} 0',
        'brainiacplus_run_tokens_total{direction="prompt"} 0',
      ]);
    });

    test('an unknown outcome or source is counted as other, never as '
        'itself', () {
      final m = BrainiacMetrics();
      expect(
        () => m.onRun(run(outcome: 'exploded "\n" /tmp/x', source: 'mcp')),
        throwsA(isA<AssertionError>()),
      );
      final out = m.registry.render();
      expect(
        out,
        contains(
          'brainiacplus_runs_total{outcome="other",plan_mode="false",source="other"} 1',
        ),
      );
      expect(out, isNot(contains('exploded')));
      // `tool="mcp"` is a tool type of its own; as a source, mcp is other.
      expect(out, isNot(contains('source="mcp"')));
    });

    test('served from the start: a scrape right after startup has the zero '
        'series', () async {
      final m = BrainiacMetrics();
      final server = MetricsHttpServer(m.registry.render, port: 0);
      final status = await server.start();
      addTearDown(server.stop);
      expect(status.running, isTrue);
      final client = HttpClient();
      addTearDown(client.close);
      final req = await client.get('127.0.0.1', server.boundPort!, '/metrics');
      final body = await (await req.close()).transform(utf8.decoder).join();
      final runs = _lines(body, 'brainiacplus_runs_total');
      expect(runs, hasLength(30));
      expect(runs, everyElement(endsWith(' 0')));
    });
  });
}
