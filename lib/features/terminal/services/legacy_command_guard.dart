import 'command_guard.dart';

/// La guardia di prima, parola per parola: spezza su ogni `;`/`&`/`|` senza
/// guardare le virgolette, pela i wrapper di allora e giudica la prima
/// parola.
///
/// [CommandGuard] la tiene come pavimento: quello che questa blocca resta
/// bloccato, anche dove la lettura nuova — più fedele a bash — sbagliasse.
/// Per questo non va migliorata: ogni sua correzione cambierebbe il
/// pavimento. I suoi falsi allarmi restano con lei (`git push --dry-run
/// --force`, un `--force` scritto in un commento).
CommandCheck legacyCommandCheck(String command) {
  final normalized = command.trim().toLowerCase();
  if (normalized.isEmpty) return const CommandCheck.safe();

  for (final rawSegment in normalized.split(RegExp(r'[;&|]+'))) {
    final segment = _legacyUnwrap(rawSegment);
    if (segment.isEmpty) continue;
    final word = segment.split(RegExp(r'\s+')).first.split('/').last;

    if (word == 'rm' &&
        RegExp(r'\s-[a-z]*(rf|fr)[a-z]*(\s|$)').hasMatch(segment)) {
      return const CommandCheck.dangerous('recursive forced delete (rm)');
    }
    if (word == 'dd' && segment.contains('of=/dev/')) {
      return const CommandCheck.dangerous('dd onto a device');
    }
    if (word.startsWith('mkfs')) {
      return const CommandCheck.dangerous('filesystem format (mkfs)');
    }
    if (const {'shutdown', 'reboot', 'poweroff', 'halt'}.contains(word)) {
      return const CommandCheck.dangerous('system power command');
    }
    if (segment.startsWith('git push') &&
        RegExp(r'\s(--force|-f)(\s|$)').hasMatch(segment)) {
      return const CommandCheck.dangerous('git force push');
    }
    if (RegExp(r'^chmod\s+-r\s+777\s+/\s*$').hasMatch(segment)) {
      return const CommandCheck.dangerous('recursive 777 on root');
    }
  }
  return const CommandCheck.safe();
}

String _legacyUnwrap(String segment) {
  final tokens = _legacyTokens(segment.trim());
  var i = 0;
  const valueOptions = <String, Set<String>>{
    'sudo': {'-u', '-g', '-p', '-h', '-C', '-R', '-D', '-U', '-r', '-t', '-T'},
    'doas': {'-u', '-C', '-a'},
    'pkexec': {'--user'},
    'run0': {'--user', '--unit', '--property'},
    'env': {'-u', '-S', '-C', '-P', '--unset', '--chdir', '--split-string'},
    'nice': {'-n', '--adjustment'},
    'ionice': {'-c', '-n', '-p'},
    'stdbuf': {'-i', '-o', '-e'},
    'nohup': <String>{},
    'command': <String>{},
    'time': <String>{},
  };

  while (i < tokens.length) {
    final head = tokens[i].split('/').last;
    final takesValue = valueOptions[head];
    if (takesValue == null) break;
    i++;
    while (i < tokens.length) {
      final token = tokens[i];
      final isAssignment = RegExp(r"^[A-Za-z_][A-Za-z0-9_]*=").hasMatch(token);
      if (token.startsWith('-')) {
        i++;
        final bare = token.split('=').first;
        if (takesValue.contains(bare) &&
            !token.contains('=') &&
            i < tokens.length) {
          i++;
        }
      } else if (isAssignment) {
        i++;
      } else {
        break;
      }
    }
  }
  return tokens.sublist(i).join(' ');
}

List<String> _legacyTokens(String input) {
  final tokens = <String>[];
  final current = StringBuffer();
  String? quote;
  for (var i = 0; i < input.length; i++) {
    final c = input[i];
    if (quote != null) {
      current.write(c);
      if (c == quote) quote = null;
    } else if (c == '"' || c == "'") {
      quote = c;
      current.write(c);
    } else if (c == ' ' || c == '\t') {
      if (current.isNotEmpty) {
        tokens.add(current.toString());
        current.clear();
      }
    } else {
      current.write(c);
    }
  }
  if (current.isNotEmpty) tokens.add(current.toString());
  return tokens;
}
