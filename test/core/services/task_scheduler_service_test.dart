import 'dart:async';

import 'package:brainiac_plus/core/services/task_scheduler_service.dart';
import 'package:brainiac_plus/features/automation/models/automation.dart';
import 'package:brainiac_plus/features/automation/models/automation_enums.dart';
import 'package:flutter_test/flutter_test.dart';

/// A clock the test owns: schedules are registered, then fired on demand.
class _FakeBackend implements SchedulerBackend {
  final Map<Object, Future<void> Function()> tasks = {};
  final List<String> registered = [];
  var closed = false;
  var _next = 0;

  /// Expressions this backend rejects, to model a cron typo.
  final Set<String> invalidExpressions;

  _FakeBackend({this.invalidExpressions = const {}});

  @override
  Object schedule(String cronExpression, Future<void> Function() task) {
    if (invalidExpressions.contains(cronExpression)) {
      throw FormatException('bad cron: $cronExpression');
    }
    registered.add(cronExpression);
    final handle = Object();
    tasks[handle] = task;
    _next++;
    return handle;
  }

  @override
  void cancel(Object handle) => tasks.remove(handle);

  @override
  void close() => closed = true;

  int get liveCount => tasks.length;
  int get everScheduled => _next;

  /// Fires every live schedule once.
  Future<void> tick() async {
    for (final task in tasks.values.toList()) {
      await task();
    }
  }
}

Automation _auto(
  String id, {
  String? cron = '*/5 * * * *',
  bool isActive = true,
  bool isTemplate = false,
  AutomationStatus status = AutomationStatus.scheduled,
}) => Automation(
  id: id,
  name: 'auto-$id',
  description: '',
  category: AutomationCategory.monitoring,
  service: ServiceProvider.github,
  preferredMode: AutomationMode.api,
  triggerType: TriggerType.scheduled,
  status: status,
  config: const {},
  cronSchedule: cron,
  createdAt: DateTime(2026),
  updatedAt: DateTime(2026),
  isActive: isActive,
  isTemplate: isTemplate,
);

void main() {
  group('schedulableAutomations', () {
    test('solo automazioni vere, attive, non in pausa, con un cron', () {
      final all = [
        _auto('ok'),
        _auto('template', isTemplate: true),
        _auto('spenta', isActive: false),
        _auto('in-pausa', status: AutomationStatus.paused),
        _auto('senza-cron', cron: null),
        _auto('cron-vuoto', cron: '   '),
      ];
      expect(schedulableAutomations(all).map((a) => a.id), ['ok']);
    });
  });

  group('sync: riconciliazione', () {
    test('aggiunge, mantiene e cancella seguendo lo stato', () {
      final backend = _FakeBackend();
      final s = TaskSchedulerService(backend: backend);
      Future<void> noop(String _) async {}

      s.sync([_auto('a'), _auto('b')], onFire: noop);
      expect(s.scheduledIds.toSet(), {'a', 'b'});

      // 'b' messa in pausa, 'c' nuova: una sola operazione per differenza.
      s.sync([
        _auto('a'),
        _auto('b', status: AutomationStatus.paused),
        _auto('c'),
      ], onFire: noop);
      expect(s.scheduledIds.toSet(), {'a', 'c'});
      expect(
        backend.everScheduled,
        3,
        reason: '"a" non deve essere rischedulata: non è cambiata',
      );
    });

    test('un cron cambiato viene rischedulato, non lasciato al vecchio', () {
      final backend = _FakeBackend();
      final s = TaskSchedulerService(backend: backend);
      Future<void> noop(String _) async {}

      s.sync([_auto('a', cron: '0 * * * *')], onFire: noop);
      s.sync([_auto('a', cron: '*/10 * * * *')], onFire: noop);
      expect(backend.registered, ['0 * * * *', '*/10 * * * *']);
      expect(backend.liveCount, 1);
    });

    test('un cron non valido non esplode e resta visibile', () {
      final backend = _FakeBackend(invalidExpressions: {'non-un-cron'});
      final s = TaskSchedulerService(backend: backend);
      s.sync([_auto('rotta', cron: 'non-un-cron')], onFire: (_) async {});
      expect(s.isScheduled('rotta'), isFalse);
      expect(s.invalid['rotta'], contains('bad cron'));
    });
  });

  group('allo scatto', () {
    test(
      'esegue davvero — la regressione storica era che stampava e basta',
      () async {
        final backend = _FakeBackend();
        final s = TaskSchedulerService(backend: backend);
        final fired = <String>[];

        s.sync([_auto('a'), _auto('b')], onFire: (id) async => fired.add(id));
        await backend.tick();

        expect(fired..sort(), ['a', 'b']);
      },
    );

    test(
      'niente run sovrapposte: un tick durante una run lenta è saltato',
      () async {
        final backend = _FakeBackend();
        final s = TaskSchedulerService(backend: backend);
        var starts = 0;
        final gate = Completer<void>();

        s.sync(
          [_auto('lenta')],
          onFire: (_) async {
            starts++;
            await gate.future;
          },
        );

        final first = backend.tick(); // parte e resta appesa
        await Future<void>.delayed(Duration.zero);
        await backend.tick(); // il tick successivo deve essere saltato
        expect(
          starts,
          1,
          reason: 'due esecuzioni in parallelo della stessa automazione',
        );

        gate.complete();
        await first;
        // Finita quella, un nuovo tick riparte.
        await backend.tick();
        expect(starts, 2);
      },
    );

    test('un fallimento non uccide la pianificazione', () async {
      final backend = _FakeBackend();
      final s = TaskSchedulerService(backend: backend);
      var attempts = 0;

      s.sync(
        [_auto('fragile')],
        onFire: (_) async {
          attempts++;
          throw StateError('boom');
        },
      );

      await backend.tick();
      await backend.tick();
      expect(attempts, 2, reason: 'la schedule deve sopravvivere a un errore');
      expect(s.isScheduled('fragile'), isTrue);
    });
  });

  test('dispose chiude tutto', () {
    final backend = _FakeBackend();
    final s = TaskSchedulerService(backend: backend)
      ..sync([_auto('a')], onFire: (_) async {});
    s.dispose();
    expect(backend.liveCount, 0);
    expect(backend.closed, isTrue);
  });

  group('job groups', () {
    Future<void> noop(String _) async {}
    ScheduledJob job(String id, [String cron = '0 */3 * * *']) =>
        (id: id, cron: cron);

    test('a sync of one group leaves the others alone', () {
      final backend = _FakeBackend();
      final s = TaskSchedulerService(backend: backend);

      s.syncGroup('news', [job('n1')], onFire: noop);
      // «Solo su richiesta» syncs an empty automation list.
      s.sync(const [], onFire: noop);

      expect(s.scheduledIdsIn('news'), ['n1']);
      expect(backend.liveCount, 1);

      // And the other way round: the news syncing nothing keeps automations.
      s.sync([_auto('a')], onFire: noop);
      s.syncGroup('news', const [], onFire: noop);

      expect(s.scheduledIdsIn('news'), isEmpty);
      expect(s.scheduledIds, ['a']);
      expect(backend.liveCount, 1);
    });

    test('a group reconciles by difference', () {
      final backend = _FakeBackend();
      final s = TaskSchedulerService(backend: backend);

      s.syncGroup('news', [job('a'), job('b')], onFire: noop);
      s.syncGroup('news', [job('b'), job('c')], onFire: noop);

      expect(s.scheduledIdsIn('news').toSet(), {'b', 'c'});
      expect(backend.liveCount, 2);
      expect(
        backend.everScheduled,
        3,
        reason: '"b" non deve essere rischedulata: non è cambiata',
      );
    });

    test('a changed cron in a group is rescheduled, not left to the old', () {
      final backend = _FakeBackend();
      final s = TaskSchedulerService(backend: backend);

      s.syncGroup('news', [job('n1', '0 */3 * * *')], onFire: noop);
      s.syncGroup('news', [job('n1', '0 */6 * * *')], onFire: noop);

      expect(backend.registered, ['0 */3 * * *', '0 */6 * * *']);
      expect(backend.liveCount, 1);
      expect(s.scheduledIdsIn('news'), ['n1']);
    });

    test('the same id in two groups is two jobs', () async {
      final backend = _FakeBackend();
      final s = TaskSchedulerService(backend: backend);
      final gate = Completer<void>();
      var starts = 0;

      Future<void> slow(String _) async {
        starts++;
        await gate.future;
      }

      s.syncGroup('news', [job('x')], onFire: slow);
      s.syncGroup('github', [job('x')], onFire: slow);

      expect(backend.liveCount, 2);
      expect(s.scheduledIdsIn('news'), ['x']);
      expect(s.scheduledIdsIn('github'), ['x']);
      expect(s.activeTaskCount, 2, reason: 'activeTaskCount conta ogni gruppo');

      // The running guard is per (group, id): a slow «x» of one group does
      // not make the other group's «x» skip its tick.
      final fired = [for (final t in backend.tasks.values.toList()) t()];
      await Future<void>.delayed(Duration.zero);
      expect(starts, 2);
      gate.complete();
      await Future.wait(fired);

      // Dropping one group's «x» leaves the other's.
      s.syncGroup('news', const [], onFire: noop);
      expect(s.scheduledIdsIn('news'), isEmpty);
      expect(s.scheduledIdsIn('github'), ['x']);
      expect(backend.liveCount, 1);
    });

    test('an invalid cron in a group stays visible', () {
      final backend = _FakeBackend(invalidExpressions: {'non-un-cron'});
      final s = TaskSchedulerService(backend: backend);

      s.syncGroup('news', [job('n1', 'non-un-cron')], onFire: noop);

      expect(s.invalidIn('news'), contains('n1'));
      expect(s.invalidIn('news')['n1'], contains('bad cron'));
      expect(s.scheduledIdsIn('news'), isEmpty);
      expect(s.invalidIn('github'), isEmpty);
      expect(s.invalid, isEmpty, reason: 'le automazioni sono un altro gruppo');
    });

    test('an invalid cron is forgotten once its job is no longer wanted', () {
      final backend = _FakeBackend(invalidExpressions: {'non-un-cron'});
      final s = TaskSchedulerService(backend: backend);

      s.syncGroup('news', [job('n1', 'non-un-cron')], onFire: noop);
      s.syncGroup('news', [job('n1', '0 */3 * * *')], onFire: noop);
      expect(s.invalidIn('news'), isEmpty, reason: 'corretto: non è più rotto');

      s.syncGroup('news', [job('n2', 'non-un-cron')], onFire: noop);
      s.syncGroup('news', const [], onFire: noop);
      expect(s.invalidIn('news'), isEmpty, reason: 'tolto: niente fantasmi');
    });

    test('firing a group job runs its own onFire with its own id', () async {
      final backend = _FakeBackend();
      final s = TaskSchedulerService(backend: backend);
      final news = <String>[];
      final automations = <String>[];

      s.syncGroup('news', [job('n1')], onFire: (id) async => news.add(id));
      s.sync([_auto('a')], onFire: (id) async => automations.add(id));
      await backend.tick();

      expect(news, ['n1']);
      expect(automations, ['a']);
    });

    test('dispose closes every group', () {
      final backend = _FakeBackend();
      final s = TaskSchedulerService(backend: backend);

      s.syncGroup('news', [job('n1')], onFire: noop);
      s.syncGroup('github', [job('g1')], onFire: noop);
      s.sync([_auto('a')], onFire: noop);
      expect(backend.liveCount, 3);

      s.dispose();

      expect(backend.liveCount, 0);
      expect(backend.closed, isTrue);
      expect(s.activeTaskCount, 0);
      expect(s.scheduledIdsIn('news'), isEmpty);
    });
  });
}
