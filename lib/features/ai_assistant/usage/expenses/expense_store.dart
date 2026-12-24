import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' show sha256;
import 'package:path/path.dart' as p;

import '../../../../core/services/trusted_tools.dart';
import 'expense.dart';

/// What was read from the disk.
class ExpenseBook {
  const ExpenseBook(
    this.expenses, {
    this.readOnly = false,
    this.damaged = false,
  });

  final List<Expense> expenses;

  /// Written by a newer version of the app: shown, never written over.
  final bool readOnly;

  /// Something in the file was not understood: the first save keeps a copy.
  final bool damaged;
}

/// The person's expenses and the copies of their bills, in
/// `~/.brainiac/expenses`: readable only by the person, closed to the
/// agent's file tools and to its commands (`isGatewaySecretPath`,
/// `RunSandbox.tokenFolderNames`), never in a project.
class ExpenseStore {
  ExpenseStore(
    String home, {
    Future<bool> Function(String path, String mode)? chmod,
  }) : dir = Directory('$home/.brainiac/expenses'),
       _chmod =
           chmod ??
           ((path, mode) async =>
               Platform.isWindows || await trustedChmod(path, mode));

  /// 2 has the incomes. A file without them stays at 1, so that an app of
  /// before still opens it; with them that app only looks at it.
  static const schemaVersion = 2;
  static const _maxBytes = 16 * 1024 * 1024;

  final Directory dir;
  final Future<bool> Function(String path, String mode) _chmod;

  File get file => File('${dir.path}/expenses.json');
  Directory get _bills => Directory('${dir.path}/bills');

  Future<ExpenseBook> read() async {
    final type = FileSystemEntity.typeSync(file.path, followLinks: false);
    if (type == FileSystemEntityType.notFound) return const ExpenseBook([]);
    // A link, a folder, or too much to be a list of expenses: not ours.
    if (type != FileSystemEntityType.file || file.lengthSync() > _maxBytes) {
      return const ExpenseBook([], readOnly: true);
    }
    final Object? json;
    try {
      json = jsonDecode(await file.readAsString());
    } on FormatException {
      return const ExpenseBook([], damaged: true);
    }
    final rows = json is Map ? json['expenses'] : null;
    if (json is! Map || rows is! List) {
      return const ExpenseBook([], damaged: true);
    }
    final version = json['schemaVersion'];
    final expenses = [for (final r in rows) ?Expense.fromJson(r)];
    return ExpenseBook(
      expenses,
      readOnly: version is int && version > schemaVersion,
      damaged: expenses.length != rows.length,
    );
  }

  Future<void> write(List<Expense> expenses) => _put(
    dir,
    'expenses.json',
    utf8.encode(
      const JsonEncoder.withIndent(' ').convert({
        'schemaVersion': expenses.any((e) => e.kind.isIncome) ? 2 : 1,
        'expenses': [for (final e in expenses) e.toJson()],
      }),
    ),
  );

  /// Keeps a file that was not all understood, before it is written over.
  Future<void> keepDamaged(int stamp) async {
    if (FileSystemEntity.typeSync(file.path, followLinks: false) ==
        FileSystemEntityType.file) {
      await _put(dir, 'expenses.json.bad-$stamp', await file.readAsBytes());
    }
  }

  /// Keeps a copy of a bill and answers its name.
  Future<String> saveBill(Uint8List pdf) async {
    final name = billName(pdf);
    await _privateDir(dir);
    await _put(_bills, name, pdf);
    return name;
  }

  static String billName(Uint8List pdf) => '${sha256.convert(pdf)}.pdf';

  /// Where the copy [name] is; null when it is not there.
  String? billPath(String name) {
    final path = p.normalize(p.absolute(_bills.path, name));
    return FileSystemEntity.typeSync(path, followLinks: false) ==
            FileSystemEntityType.file
        ? path
        : null;
  }

  Future<void> removeBill(String name) async {
    final path = billPath(name);
    if (path != null) await File(path).delete();
  }

  Future<void> _privateDir(Directory folder) async {
    final type = FileSystemEntity.typeSync(folder.path, followLinks: false);
    if (type == FileSystemEntityType.notFound) {
      folder.createSync(recursive: true);
    }
    if (FileSystemEntity.typeSync(folder.path, followLinks: false) !=
        FileSystemEntityType.directory) {
      throw FileSystemException('non è una cartella vera', folder.path);
    }
    if (!await _chmod(folder.path, '700')) {
      throw FileSystemException('permessi non applicati', folder.path);
    }
  }

  /// A new private file, then renamed over the old one: a crash half way
  /// leaves the old list, and a link in its place is replaced, not followed.
  Future<void> _put(Directory folder, String name, List<int> bytes) async {
    await _privateDir(folder);
    final tmp = File(
      '${folder.path}/$name.${Random.secure().nextInt(1 << 32)}.tmp',
    )..createSync(exclusive: true);
    try {
      if (!await _chmod(tmp.path, '600')) {
        throw FileSystemException('permessi non applicati', tmp.path);
      }
      await tmp.writeAsBytes(bytes, flush: true);
      await tmp.rename('${folder.path}/$name');
    } catch (_) {
      if (tmp.existsSync()) tmp.deleteSync();
      rethrow;
    }
  }
}
