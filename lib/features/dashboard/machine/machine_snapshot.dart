import 'machine_part.dart';

/// A titled group of lines of a [MachineSnapshot].
class SnapshotSection {
  final String title;
  final List<String> lines;

  const SnapshotSection(this.title, this.lines);
}

/// What one part of the machine looks like right now, in plain lines.
///
/// One snapshot serves three readers: the expert, the agent that
/// investigates, and «Copia istantanea». The model reads exactly what the
/// user can read — nothing is sent that the panel does not show.
class MachineSnapshot {
  final MachinePart part;
  final DateTime takenAt;
  final List<SnapshotSection> sections;

  const MachineSnapshot({
    required this.part,
    required this.takenAt,
    required this.sections,
  });

  String toText() {
    final time =
        '${_two(takenAt.hour)}:${_two(takenAt.minute)}:${_two(takenAt.second)}';
    final out = StringBuffer('# ${part.title}: istantanea delle $time\n');
    for (final s in sections) {
      out.writeln('\n## ${s.title}');
      if (s.lines.isEmpty) {
        out.writeln('- (niente)');
      }
      for (final line in s.lines) {
        out.writeln('- $line');
      }
    }
    return out.toString();
  }

  static String _two(int n) => n.toString().padLeft(2, '0');
}

/// Minimum, mean and maximum of a series; null when empty.
({double min, double mean, double max})? seriesStats(List<double> values) {
  if (values.isEmpty) return null;
  var min = values.first;
  var max = values.first;
  var sum = 0.0;
  for (final v in values) {
    if (v < min) min = v;
    if (v > max) max = v;
    sum += v;
  }
  return (min: min, mean: sum / values.length, max: max);
}
