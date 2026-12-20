import 'dart:typed_data';

import 'package:path/path.dart' as p;

import '../../../features/ai_assistant/services/project_identity_service.dart';
import 'brand_generator.dart';

/// What «Applica» will do to one file, as the review lists it.
enum KitRowState {
  /// The file is not there: «nuovo».
  added,

  /// The file is there and is replaced: «sovrascrivo».
  overwrite,

  /// A Kit-owned file that is not the Kit's any more — the header is gone,
  /// the user replaced it — or a file of the user's that holds a part of the
  /// Kit (the README region, the keys of `web/manifest.json`) edited since the
  /// last Applica: «salto perché modificato dopo l'ultima applicazione».
  /// Unticked by default; the user may tick it to take the Kit's version back.
  skipped,

  /// The file is removed: «cancello».
  delete,

  /// The file is already exactly what the Kit would write: «identico».
  /// Unticked by default, and counted as applied.
  identical;

  String get label => switch (this) {
    added => 'nuovo',
    overwrite => 'sovrascrivo',
    skipped => 'salto perché modificato dopo l\'ultima applicazione',
    delete => 'cancello',
    identical => 'identico',
  };
}

/// The current bytes of a project-relative path, or null when there is no
/// such file or it cannot be read: how the review tells a binary row that
/// would change nothing.
typedef KitCurrentBytes = Uint8List? Function(String path);

/// Whether the text files [generator] plans are Kit-owned: the tokens files
/// (`flutter.theme` and every `*.tokens`), which carry the GENERATED header.
/// Decided by the generator, not by a path table: a Next project with `app/`
/// in the root has its tokens at `app/brand.css`, wherever the map says.
bool _ownsItsText(BrandGenerator generator) =>
    generator.id == 'flutter.theme' || generator.id.endsWith('.tokens');

/// How the review labels [change], planned by [generator], given the
/// [identity] with its ledger (`applied`; null when there is none) and, for a
/// binary file, [currentBytes] to read what is on disk.
///
///  - a file that is not there is «nuovo», never anything else;
///  - one whose new content is its current content is «identico» (a binary
///    file only if [currentBytes] is given and agrees);
///  - a Kit-owned tokens file that no longer carries the Kit header was taken
///    over by someone: «salto». With the header it is the Kit's, whatever was
///    edited under it: «sovrascrivo»;
///  - the README and `web/manifest.json` hold a part of the Kit among the
///    user's text and have no header. When the generator's ledger entry is the
///    fingerprint the identity has now, what the Kit wrote last time is
///    exactly what it would write now, so a difference is an edit since:
///    «salto». If the identity moved on (or the Kit never wrote it) the
///    difference is the new identity: «sovrascrivo».
KitRowState kitRowState(
  BrandGenerator generator,
  FileChange change,
  ProjectIdentity? identity, {
  KitCurrentBytes? currentBytes,
}) {
  if (change.delete) return KitRowState.delete;
  final bytes = change.bytes;
  if (bytes != null) {
    if (!change.existed) return KitRowState.added;
    final now = currentBytes?.call(change.path);
    return now != null && _sameBytes(now, bytes)
        ? KitRowState.identical
        : KitRowState.overwrite;
  }
  final previous = change.previous;
  if (previous == null) return KitRowState.added;
  if (change.text == previous) return KitRowState.identical;
  if (_ownsItsText(generator)) {
    return hasKitHeader(previous) ? KitRowState.overwrite : KitRowState.skipped;
  }
  if (generator.id == 'readme' || change.path == 'web/manifest.json') {
    final recorded = identity?.applied[generator.id];
    if (recorded != null &&
        recorded == identity!.fingerprintFor(generator.id)) {
      return KitRowState.skipped;
    }
  }
  return KitRowState.overwrite;
}

bool _sameBytes(Uint8List a, Uint8List b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

/// The file a deletion goes with, or null when it is not tied to one. The
/// Kit proposes to delete Next's `<dir>/favicon.ico` because it writes
/// `<dir>/icon.png` in its place: the one is removed only together with the
/// other, or the project ends with no favicon at all.
String? deletionPartner(FileChange change) {
  if (!change.delete || p.posix.basename(change.path) != 'favicon.ico') {
    return null;
  }
  final dir = p.posix.dirname(change.path);
  return dir == '.' ? 'icon.png' : '$dir/icon.png';
}

/// A deletion the Kit only suggests ([FileChange.suggested]): a `favicon.svg`
/// left from an SVG logo the identity no longer has, or the icons made from
/// a PNG logo that was removed — files that may by now be the user's. It
/// starts unticked, and left unticked it holds nothing in the ledger: like an
/// «identico» row, the user chose to keep a file.
bool isSuggestedDeletion(FileChange change) =>
    change.delete && change.suggested;

/// One line of the review: a change, who planned it, how it is labelled.
class KitRow {
  final BrandGenerator generator;
  final FileChange change;
  final KitRowState state;

  /// The index, among the rows, of the row this one only goes with (a
  /// deletion and the icon that replaces it); null when it stands alone.
  final int? partner;

  const KitRow({
    required this.generator,
    required this.change,
    required this.state,
    this.partner,
  });

  String get path => change.path;

  /// Whether the row starts ticked: all but the «salto» ones (the user's
  /// edit stays unless they say so), the «identico» ones (nothing to do) and
  /// a suggested deletion ([isSuggestedDeletion]).
  bool get tickedByDefault =>
      state != KitRowState.skipped &&
      state != KitRowState.identical &&
      !isSuggestedDeletion(change);
}

/// The rows of [plans] in order — generator after generator, change after
/// change — each labelled by [kitRowState]. A deletion is tied to the row
/// that writes its partner file in the same plan, if there is one.
List<KitRow> kitRows(
  List<(BrandGenerator, KitProposal)> plans,
  ProjectIdentity? identity, {
  KitCurrentBytes? currentBytes,
}) {
  final rows = <KitRow>[];
  for (final (generator, proposal) in plans) {
    final first = rows.length;
    for (final change in proposal.changes) {
      int? partner;
      final wanted = deletionPartner(change);
      if (wanted != null) {
        for (var i = first; i < rows.length; i++) {
          if (rows[i].path == wanted && !rows[i].change.delete) {
            partner = i;
            break;
          }
        }
      }
      rows.add(
        KitRow(
          generator: generator,
          change: change,
          state: kitRowState(
            generator,
            change,
            identity,
            currentBytes: currentBytes,
          ),
          partner: partner,
        ),
      );
    }
  }
  return rows;
}

/// The current text of a project-relative path, or null when there is no such
/// file or it cannot be read.
typedef KitCurrentText = String? Function(String path);

/// The indexes of the «identico» [rows] that are no longer so: the file was
/// judged equal to what the Kit writes when the review opened, and now it is
/// not (text compared with [FileChange.text], a binary with
/// [FileChange.bytes]; a file that has gone counts as changed). An «identico»
/// row never goes through the writer, which is what catches a file edited
/// after the plan, so «Applica» asks here before letting the ledger say the
/// files are in line.
List<int> staleIdenticalRows(
  List<KitRow> rows, {
  required KitCurrentText currentText,
  required KitCurrentBytes currentBytes,
}) {
  final stale = <int>[];
  for (var i = 0; i < rows.length; i++) {
    final row = rows[i];
    if (row.state != KitRowState.identical) continue;
    final change = row.change;
    final bytes = change.bytes;
    final same = bytes != null
        ? _sameBytesOrNull(currentBytes(change.path), bytes)
        : currentText(change.path) == change.text;
    if (!same) stale.add(i);
  }
  return stale;
}

bool _sameBytesOrNull(Uint8List? now, Uint8List expected) =>
    now != null && _sameBytes(now, expected);

/// The changes the user has chosen, per generator, in the order of [rows]:
/// the ticked ones, minus a row whose partner is not ticked (it goes only
/// together). A generator with nothing chosen is left out.
List<(BrandGenerator, List<FileChange>)> kitSelected(
  List<KitRow> rows,
  Set<int> ticked,
) {
  final out = <(BrandGenerator, List<FileChange>)>[];
  for (var i = 0; i < rows.length; i++) {
    final row = rows[i];
    if (!ticked.contains(i)) continue;
    final partner = row.partner;
    if (partner != null && !ticked.contains(partner)) continue;
    if (out.isEmpty || out.last.$1 != row.generator) {
      out.add((row.generator, <FileChange>[]));
    }
    out.last.$2.add(row.change);
  }
  return out;
}

/// What the review tells the ledger about the rows it leaves out.
typedef KitLedgerHints = ({Set<String> held, Set<String> inSync});

/// Which generators' ledger entries the review lets move, given the [rows]
/// and the ticks. A row counts as left out when it is not ticked, or when its
/// partner is not (a deletion goes only with its icon).
///
///  - `held`: a generator with a row left out that is not «identico» — the
///    user keeps their «salto» file, or chose not to write a normal row. Its
///    entry keeps the old value, so the Kit card stays stale on purpose;
///  - `inSync`: a generator with nothing chosen whose rows are all «identico».
///    The files are what the identity says, so its entry moves though nothing
///    is written (a changed name makes the icons stale; their bytes do not
///    change).
///
/// A generator with something chosen and nothing else left out is neither:
/// the writer records it if every chosen file was written.
///
/// The all-«identico» generators are in sync only when the ledger has
/// something to catch up: no entry for them, or a stale one. One already
/// current has nothing to record, so a project already in line has nothing
/// to apply. Without [identity] nothing is known, and they are.
///
/// A generator of [plans] that proposed nothing at all — no change, and no
/// note, its own or one another generator said first
/// ([KitProposal.repeated]), but [noPngLogoNote] — is in sync too when
/// [identity]'s ledger has a stale entry for it: there is nothing to write,
/// so the entry catches up instead of staying stale for good. The no-PNG
/// note does not count: an icons generator without a PNG logo has nothing
/// to make, and offers the icons it made before for deletion, so «no change»
/// also means none of them is left on disk. One with no entry, or a current
/// one, has nothing to record.
KitLedgerHints kitLedgerHints(
  List<KitRow> rows,
  Set<int> ticked, {
  List<(BrandGenerator, KitProposal)> plans = const [],
  ProjectIdentity? identity,
}) {
  bool chosen(int i) {
    final partner = rows[i].partner;
    return ticked.contains(i) && (partner == null || ticked.contains(partner));
  }

  final held = <String>{};
  final anyChosen = <String>{};
  final allIdentical = <String, bool>{};
  for (var i = 0; i < rows.length; i++) {
    final id = rows[i].generator.id;
    // A suggested deletion left out is a file kept on purpose, as an
    // «identico» one is.
    final identical =
        rows[i].state == KitRowState.identical ||
        isSuggestedDeletion(rows[i].change);
    allIdentical[id] = (allIdentical[id] ?? true) && identical;
    if (chosen(i)) {
      anyChosen.add(id);
    } else if (!identical) {
      held.add(id);
    }
  }
  bool stale(String id) {
    final recorded = identity?.applied[id];
    return recorded != null && recorded != identity!.fingerprintFor(id);
  }

  bool behind(String id) =>
      identity == null || identity.applied[id] != identity.fingerprintFor(id);
  bool onlyNoPng(List<String> notes) => notes.every((n) => n == noPngLogoNote);

  return (
    held: held,
    inSync: {
      for (final entry in allIdentical.entries)
        if (entry.value && !anyChosen.contains(entry.key) && behind(entry.key))
          entry.key,
      for (final (generator, proposal) in plans)
        if (proposal.changes.isEmpty &&
            onlyNoPng(proposal.notes) &&
            onlyNoPng(proposal.repeated) &&
            stale(generator.id))
          generator.id,
    },
  );
}

/// The size of a PNG, read from its header (the IHDR chunk, right after the
/// 8-byte signature); null for anything that does not start like one or
/// declares no area. The review shows it next to an icon without decoding it.
({int width, int height})? pngSize(Uint8List bytes) {
  if (bytes.length < 24) return null;
  const signature = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A];
  for (var i = 0; i < signature.length; i++) {
    if (bytes[i] != signature[i]) return null;
  }
  const ihdr = [0x49, 0x48, 0x44, 0x52];
  for (var i = 0; i < ihdr.length; i++) {
    if (bytes[12 + i] != ihdr[i]) return null;
  }
  final data = ByteData.sublistView(bytes);
  final width = data.getUint32(16);
  final height = data.getUint32(20);
  if (width == 0 || height == 0) return null;
  return (width: width, height: height);
}
