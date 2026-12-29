// Writes the table of docs/DIPENDENZE.md from `kDependencies` and
// `kInstallables`: the document and the app can't say two things.
//
//   dart run tool/dependency_map.dart          # exit 1 if it is out of date
//   dart run tool/dependency_map.dart --write

import 'dart:io';

import 'package:brainiac_plus/core/platform/dependencies.dart';
import 'package:brainiac_plus/core/platform/host_os_kind.dart';

const _groups = {
  DependencyGroup.base: 'Le fondamenta',
  DependencyGroup.ai: 'Motori AI e servizi',
  DependencyGroup.tools: 'Strumenti dell\'agente',
  DependencyGroup.media: 'Voce, video e 3D',
  DependencyGroup.code: 'Linguaggi e compilatori',
  DependencyGroup.phone: 'Telefono',
};

const kDependencyMapBegin =
    '<!-- tabella: dart run tool/dependency_map.dart --write -->';
const kDependencyMapEnd = '<!-- fine tabella -->';

String dependencyTable() {
  final b = StringBuffer();
  for (final MapEntry(key: group, value: title) in _groups.entries) {
    b
      ..writeln('\n### $title\n')
      ..writeln('| Programma | A cosa serve | Linux | macOS | Windows |')
      ..writeln('|---|---|---|---|---|');
    for (final d in kDependencies.where((d) => d.group == group)) {
      final cells = [
        d.basic ? '**${d.name}**' : d.name,
        d.serves,
        // The page of kInstallables is for whoever has no apt or systemd.
        for (final os in [HostOs.linux, HostOs.macos, HostOs.windows])
          switch ((d.id, os)) {
            ('docker', HostOs.linux) =>
              'app, con apt: docker.io, '
                  'docker-compose-v2',
            ('lychee', HostOs.linux) => 'app, dalla pagina SEO',
            ('ollama', HostOs.linux) => 'app, col suo installer ufficiale',
            _ => recipeInWords(d.on(os)),
          },
      ];
      b.writeln('| ${cells.join(' | ')} |');
    }
  }
  return '$b';
}

/// [doc] with its table as it should be.
String withDependencyTable(String doc) {
  final begin = doc.indexOf(kDependencyMapBegin);
  final end = doc.indexOf(kDependencyMapEnd);
  if (begin < 0 || end < begin) {
    throw const FormatException('docs/DIPENDENZE.md: mancano i segni.');
  }
  return '${doc.substring(0, begin + kDependencyMapBegin.length)}\n'
      '${dependencyTable()}\n${doc.substring(end)}';
}

void main(List<String> args) {
  final file = File('docs/DIPENDENZE.md');
  final doc = file.readAsStringSync();
  final fresh = withDependencyTable(doc);
  if (args.contains('--write')) {
    file.writeAsStringSync(fresh);
  } else if (doc != fresh) {
    stderr.writeln('docs/DIPENDENZE.md non è aggiornato: --write');
    exitCode = 1;
  }
}
