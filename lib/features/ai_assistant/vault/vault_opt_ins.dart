// The opt-ins' blocks in the notes (F6 spec §8.4, §10, §11). Pure Dart
// (D20): the export's isolate takes them out of the archive.
//
// What an opt-in adds to a note sits between two comment lines Obsidian
// does not show, `%% brainiac:<block> %%` and `%% brainiac:fine %%`:
// the request (a block of its own), the command lines (inside «Comandi»),
// the error (a block of its own), the project's memory (inside its
// section). The text between them is neutralised (`mdText` escapes `%%`),
// so no line of it can end a block early. Turning an opt-in off takes its
// blocks out of every intact note of the app — the ones the plan writes
// again without them, and the archive's, which it no longer writes.

/// An opt-in of the notes, by the block it adds.
enum VaultOptIn {
  /// «Testo delle richieste».
  requests('richiesta'),

  /// «Comandi».
  commands('comandi'),

  /// «Testo degli errori».
  errors('errore'),

  /// «Memoria dei progetti».
  projectMemory('memoria');

  const VaultOptIn(this.block);

  /// The word of its block.
  final String block;

  /// The line its block starts with.
  String get start => '%% brainiac:$block %%';
}

/// The line every block ends with.
const String vaultOptInEnd = '%% brainiac:fine %%';

/// Whether [text] has a block of [optIn]: its line, on a line of its own.
bool holdsVaultOptIn(String text, VaultOptIn optIn) =>
    text.contains('\n${optIn.start}\n');

/// [text] without the blocks of [optIns], as the note is written with them
/// off: a block of its own goes with the blank line before it, one inside a
/// section with its line break. A block whose next block line is not its
/// end — one the user cut in half — is left as it is.
String withoutVaultOptIns(String text, Iterable<VaultOptIn> optIns) {
  const endLine = '\n$vaultOptInEnd';
  var out = text;
  for (final optIn in optIns) {
    final start = '\n${optIn.start}\n';
    var from = 0;
    while (true) {
      final at = out.indexOf(start, from);
      if (at < 0) break;
      // The line break that ends the start line: an empty block's end
      // follows it at once.
      final next = out.indexOf('\n%% brainiac:', at + start.length - 1);
      final after = next + endLine.length;
      if (next < 0 ||
          !out.startsWith(endLine, next) ||
          (after < out.length && out[after] != '\n')) {
        from = at + 1;
        continue;
      }
      final cut = at > 0 && out[at - 1] == '\n' ? at - 1 : at;
      out = out.substring(0, cut) + out.substring(after);
      from = cut;
    }
  }
  return out;
}
