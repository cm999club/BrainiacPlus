import 'dart:io';
import 'project_file_io.dart';

/// One step of a project's plan.
class PlanStep {
  final String text;
  final bool done;

  const PlanStep(this.text, {this.done = false});

  PlanStep copyWith({String? text, bool? done}) =>
      PlanStep(text ?? this.text, done: done ?? this.done);
}

/// A project's plan as a checklist. Lives in `.brainiac/plan.md` as plain
/// Markdown (`- [ ] passo`): readable, versionable, editable by hand, and
/// the same text the agent reads as context.
class PlanChecklist {
  final String? goal;
  final List<PlanStep> steps;

  const PlanChecklist({required this.goal, required this.steps});

  /// Index of the first step not done yet, or null when all are.
  int? get nextOpen {
    for (var i = 0; i < steps.length; i++) {
      if (!steps[i].done) return i;
    }
    return null;
  }

  int get doneCount => steps.where((s) => s.done).length;

  PlanChecklist _with(List<PlanStep> next) =>
      PlanChecklist(goal: goal, steps: List.unmodifiable(next));

  PlanChecklist toggled(int i) => _with([
    for (var j = 0; j < steps.length; j++)
      j == i ? steps[j].copyWith(done: !steps[j].done) : steps[j],
  ]);

  PlanChecklist markedDone(int i) => _with([
    for (var j = 0; j < steps.length; j++)
      j == i ? steps[j].copyWith(done: true) : steps[j],
  ]);

  PlanChecklist edited(int i, String text) => _with([
    for (var j = 0; j < steps.length; j++)
      j == i ? steps[j].copyWith(text: text.trim()) : steps[j],
  ]);

  PlanChecklist added(String text) => _with([...steps, PlanStep(text.trim())]);

  /// The step [step] put back (or in) at [i].
  PlanChecklist inserted(int i, PlanStep step) =>
      _with([...steps]..insert(i.clamp(0, steps.length), step));

  PlanChecklist withGoal(String? text) => PlanChecklist(
    goal: text == null || text.trim().isEmpty ? null : text.trim(),
    steps: steps,
  );

  PlanChecklist removed(int i) => _with([...steps]..removeAt(i));

  PlanChecklist moved(int from, int to) {
    final next = [...steps];
    final step = next.removeAt(from);
    next.insert(to.clamp(0, next.length), step);
    return _with(next);
  }

  static final _item = RegExp(r'^\s*[-*]\s+\[( |x|X)\]\s+(.+?)\s*$');
  static final _goal = RegExp(r'^\s*Obiettivo:\s*(.+?)\s*$');

  factory PlanChecklist.parse(String markdown) {
    String? goal;
    final steps = <PlanStep>[];
    for (final line in markdown.split('\n')) {
      final g = _goal.firstMatch(line);
      if (g != null) {
        goal = g.group(1);
        continue;
      }
      final m = _item.firstMatch(line);
      if (m != null) {
        steps.add(PlanStep(m.group(2)!, done: m.group(1) != ' '));
      }
    }
    return PlanChecklist(goal: goal, steps: List.unmodifiable(steps));
  }

  String toMarkdown() {
    final b = StringBuffer('# Piano\n\n');
    if (goal != null && goal!.trim().isNotEmpty) {
      b.writeln('Obiettivo: ${goal!.trim()}\n');
    }
    for (final s in steps) {
      b.writeln('- [${s.done ? 'x' : ' '}] ${s.text}');
    }
    return b.toString();
  }
}

/// The steps of the last list in a model reply: numbered (`1.` / `1)`),
/// checkbox or bullet. The plan preamble asks the model to end with one;
/// if it wrote several lists, the last is the plan. Fewer than two items
/// is not a plan.
List<String> extractPlanSteps(String reply) {
  final item = RegExp(r'^\s*(?:\d+[.)]|[-*](?:\s+\[[ xX]\])?)\s+(.+?)\s*$');
  final lists = <List<String>>[];
  var current = <String>[];
  for (final line in reply.split('\n')) {
    final m = item.firstMatch(line);
    if (m != null) {
      current.add(m.group(1)!);
    } else if (line.trim().isNotEmpty || current.isNotEmpty) {
      // A blank line inside a list keeps it open only until the next text.
      if (line.trim().isEmpty) continue;
      if (current.isNotEmpty) lists.add(current);
      current = <String>[];
    }
  }
  if (current.isNotEmpty) lists.add(current);
  final last = lists.isEmpty ? const <String>[] : lists.last;
  return last.length >= 2 ? last : const [];
}

final _bullet = RegExp(r'^\s*(?:\d+[.)]|[-*•](?:\s+\[( |x|X)\])?)\s+');

/// The steps in what somebody typed or pasted: one per line, without the
/// numbers, dots and ticks of the list it came from (a ticked line stays
/// ticked).
List<PlanStep> planStepsIn(String text) => [
  for (final line in text.split('\n'))
    if (line.replaceFirst(_bullet, '').trim() case final words
        when words.isNotEmpty)
      PlanStep(
        words,
        done: _bullet.firstMatch(line)?.group(1)?.toLowerCase() == 'x',
      ),
];

/// Reads and writes `<project>/.brainiac/plan.md`.
class ProjectPlanService {
  const ProjectPlanService();

  File _file(String projectPath) => File('$projectPath/.brainiac/plan.md');

  PlanChecklist? load(String projectPath) {
    try {
      final text = readProjectFileText(_file(projectPath).path);
      if (text == null) return null;
      final plan = PlanChecklist.parse(text);
      return plan.steps.isEmpty ? null : plan;
    } catch (_) {
      return null;
    }
  }

  void save(String projectPath, PlanChecklist plan) {
    writeBookkeepingFile(_file(projectPath).path, plan.toMarkdown());
  }

  /// The plan as agent context, so a run knows where the work stands.
  String planBlock(String projectPath) {
    final plan = load(projectPath);
    if (plan == null) return '';
    final b = StringBuffer(
      'PIANO DEL PROGETTO (.brainiac/plan.md — [x] = fatto, '
      '${plan.doneCount}/${plan.steps.length}):\n',
    );
    if (plan.goal != null) b.writeln('Obiettivo: ${plan.goal}');
    for (final s in plan.steps) {
      b.writeln('- [${s.done ? 'x' : ' '}] ${s.text}');
    }
    return b.toString().trimRight();
  }
}

/// What a finished plan-step run leaves behind: the step ticked when the
/// run ended well, and — when chaining («Esegui i prossimi») — the next
/// open step to run. A run that didn't end well stops the chain: the user
/// looks before anything else is touched.
({PlanChecklist? plan, int? next}) afterPlanStep(
  PlanChecklist? plan,
  int step, {
  required bool ok,
  required bool chain,
}) {
  if (plan == null || step < 0 || step >= plan.steps.length) {
    return (plan: plan, next: null);
  }
  final updated = ok ? plan.markedDone(step) : plan;
  return (plan: updated, next: ok && chain ? updated.nextOpen : null);
}

/// A step's run ended well when the agent's closing message says so.
bool planStepSucceeded(String? lastMessage, {bool isError = false}) =>
    !isError && (lastMessage?.trimLeft().startsWith('✅') ?? false);
