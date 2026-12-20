/// Why a line typed in the shell box is not sent. The text is in Italian,
/// the one the panel shows.
class PhoneShellRefused implements Exception {
  final String reason;

  const PhoneShellRefused(this.reason);

  @override
  String toString() => reason;
}

/// Characters that end one command and start another, or that group or
/// redirect in the device shell. adb joins the words of `adb shell` with
/// spaces and the device shell reads the result, so any of these would run
/// more than one command: they are refused wherever they sit in the line.
const _separators = [';', '&', '|', '`', '(', ')', '<', '>', '\n', '\r'];

/// Splits one line typed by the user into the words that follow
/// `adb -s SERIAL shell`, one argument each. No shell reads the line: the
/// words go to adb as an argument list.
///
/// Throws [PhoneShellRefused] for an empty line and for any line that has a
/// command separator, at the start or anywhere else.
List<String> splitShellLine(String line) {
  final text = line.trim();
  if (text.isEmpty) {
    throw const PhoneShellRefused('il comando è vuoto');
  }
  for (final s in _separators) {
    if (text.startsWith(s)) {
      throw PhoneShellRefused(
        'il comando non può iniziare con «${_shown(s)}»: ogni comando è una '
        'sola riga senza separatori',
      );
    }
  }
  for (final s in _separators) {
    if (text.contains(s)) {
      throw PhoneShellRefused(
        'il comando contiene «${_shown(s)}»: un separatore farebbe partire '
        'un secondo comando sul telefono',
      );
    }
  }
  return text.split(RegExp(r'\s+'));
}

String _shown(String separator) => switch (separator) {
  '\n' => 'a capo',
  '\r' => 'ritorno a capo',
  _ => separator,
};
