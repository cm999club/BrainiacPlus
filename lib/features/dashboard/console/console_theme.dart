import 'package:material_ui/material_ui.dart';

import '../../../core/widgets/cosmic/cosmic_backdrop.dart';
import 'console_log.dart';
import 'console_service.dart';
import 'project_console.dart' show ConsoleSource;

/// The look of the console: BrainiacPlus's night, almost black, with its
/// soft violet and orange where a terminal would have green.
abstract final class ConsoleInk {
  static const night = Color(0xFF050308);
  static const raised = Color(0xFF110A1E);
  static const line = Color(0x337D44F1);

  static const text = Color(0xFFE4DAFF);
  static const dim = Color(0xFF9A8DC2);

  /// For the time of a line: there, but not in the way. 4.6:1 on [night].
  static const faint = Color(0xFF7F74A3);
  static const violet = Neon.lilac;
  static const orange = Color(0xFFFFB88A);
  static const good = Neon.peach;
  static const warning = Color(0xFFFFD166);
  static const error = Color(0xFFFF8097);

  static const pink = Color(0xFFF3A6FF);
  static const periwinkle = Neon.periwinkle;

  /// A colour for whoever writes, the same in its chip and beside its lines.
  static Color ofSource(ConsoleSource source) => switch (source) {
    ConsoleSource.service => orange,
    ConsoleSource.command => violet,
    ConsoleSource.packages => pink,
    ConsoleSource.sdk => warning,
    ConsoleSource.agent => periwinkle,
  };

  static Color of(LineTone tone) => switch (tone) {
    LineTone.plain => text,
    LineTone.dim => dim,
    LineTone.command => orange,
    LineTone.good => good,
    LineTone.warning => warning,
    LineTone.error => error,
  };

  /// The sign beside a line: who does not tell red from yellow reads it.
  static String? markOf(LineTone tone) => switch (tone) {
    LineTone.command => '›',
    LineTone.good => '✓',
    LineTone.warning => '▲',
    LineTone.error => '✕',
    _ => null,
  };

  /// Fixed width on every system: the first of these that is there.
  static const mono = TextStyle(
    fontFamily: 'JetBrains Mono',
    fontFamilyFallback: [
      'Ubuntu Sans Mono',
      'Ubuntu Mono',
      'DejaVu Sans Mono',
      'Menlo',
      'Cascadia Mono',
      'Consolas',
      'monospace',
    ],
    fontSize: 12.5,
    height: 1.45,
    color: text,
  );
}

/// The name of a service, as its makers write it. Null for the two that
/// have only a common name (the screen says it in the person's language).
String? serviceName(ServiceKind kind) => switch (kind) {
  ServiceKind.vite => 'Vite',
  ServiceKind.next => 'Next.js',
  ServiceKind.nuxt => 'Nuxt',
  ServiceKind.astro => 'Astro',
  ServiceKind.angular => 'Angular',
  ServiceKind.node => 'Node.js',
  ServiceKind.flutter => 'Flutter',
  ServiceKind.dart => 'Dart',
  ServiceKind.python => 'Python',
  ServiceKind.java => 'Java',
  ServiceKind.go => 'Go',
  ServiceKind.rust => 'Rust',
  ServiceKind.blood => 'Blood',
  ServiceKind.docker => 'Docker',
  ServiceKind.site || ServiceKind.other => null,
};

IconData serviceIcon(ServiceKind kind) => switch (kind) {
  ServiceKind.vite => Icons.bolt,
  ServiceKind.next ||
  ServiceKind.nuxt ||
  ServiceKind.astro ||
  ServiceKind.angular ||
  ServiceKind.site => Icons.language,
  ServiceKind.flutter => Icons.flutter_dash,
  ServiceKind.docker => Icons.view_in_ar,
  ServiceKind.python || ServiceKind.java => Icons.code,
  ServiceKind.other => Icons.terminal,
  _ => Icons.hexagon_outlined,
};
