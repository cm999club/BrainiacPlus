import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/google/data_portability.dart';
import '../../../../core/google/gmail_receipts.dart';
import '../../../../core/pdf/pdf_text.dart';
import '../../../connections/github_app_login.dart' show githubOpenUrlProvider;
import '../../../connections/google/google_card.dart' show googleHomeProvider;
import 'expense.dart';
import 'expense_store.dart';
import 'google_subscriptions.dart';
import 'play_receipts.dart';

final expenseStoreProvider = Provider<ExpenseStore>(
  (ref) => ExpenseStore(ref.watch(googleHomeProvider)),
);

class ExpensesState {
  const ExpensesState({
    this.expenses = const [],
    this.loaded = false,
    this.readOnly = false,
    this.damaged = false,
  });

  final List<Expense> expenses;
  final bool loaded;
  final bool readOnly;
  final bool damaged;
}

/// A random name for a new expense: never its content.
String newExpenseId() {
  final r = Random.secure();
  return List.generate(
    8,
    (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
}

class ExpensesNotifier extends StateNotifier<ExpensesState> {
  ExpensesNotifier(this._store) : super(const ExpensesState()) {
    _ready = _load();
  }

  final ExpenseStore _store;
  late final Future<void> _ready;

  /// One write at a time: two changes in a row must not undo each other.
  Future<void> _last = Future.value();

  Future<void> _load() async {
    ExpenseBook book;
    try {
      book = await _store.read();
    } on Object {
      // Not readable now: showing an empty list and then saving over it
      // would lose everything.
      book = const ExpenseBook([], readOnly: true);
    }
    if (!mounted) return;
    state = ExpensesState(
      expenses: book.expenses,
      loaded: true,
      readOnly: book.readOnly,
      damaged: book.damaged,
    );
  }

  /// Applies [change] and writes it. False when it could not be saved: the
  /// list on the screen goes back to what is on the disk.
  Future<bool> _change(List<Expense> Function(List<Expense>) change) {
    final done = _last.then((_) async {
      await _ready;
      if (!mounted || state.readOnly) return false;
      final before = state;
      final next = change(before.expenses);
      try {
        if (before.damaged) {
          await _store.keepDamaged(DateTime.now().millisecondsSinceEpoch);
        }
        await _store.write(next);
      } on Object {
        return false;
      }
      if (mounted) state = ExpensesState(expenses: next, loaded: true);
      return true;
    });
    _last = done;
    return done;
  }

  /// Adds [changed], or puts each in the place of the one with its id.
  Future<bool> save(List<Expense> changed) => _change((all) {
    final byId = {for (final e in changed) e.id: e};
    return [for (final e in all) byId.remove(e.id) ?? e, ...byId.values];
  });

  Future<bool> remove(Expense expense) async {
    final done = await _change(
      (all) => [
        for (final e in all)
          if (e.id != expense.id) e,
      ],
    );
    final pdf = expense.bill?.pdf;
    if (done && pdf != null && !state.expenses.any((e) => e.bill?.pdf == pdf)) {
      try {
        await _store.removeBill(pdf);
      } on Object {
        // The copy stays: it is private and nothing points to it.
      }
    }
    return done;
  }
}

final expensesProvider = StateNotifierProvider<ExpensesNotifier, ExpensesState>(
  (ref) => ExpensesNotifier(ref.watch(expenseStoreProvider)),
);

typedef PickedFile = ({String name, Uint8List bytes});

/// Reads a file the person chose, up to one byte over the limit.
Future<PickedFile> readPicked(String path) async {
  final out = BytesBuilder(copy: false);
  await for (final part in File(path).openRead(0, kPdfMaxBytes + 1)) {
    out.add(part);
  }
  return (name: path.split(RegExp(r'[/\\]')).last, bytes: out.takeBytes());
}

/// The system's «open a file», a seam for the tests.
final pickFilesProvider =
    Provider<
      Future<List<PickedFile>> Function(List<String> extensions, bool many)
    >(
      (_) => (extensions, many) async {
        final result = await FilePicker.platform.pickFiles(
          type: FileType.custom,
          allowedExtensions: extensions,
          allowMultiple: many,
        );
        return [
          for (final f in result?.files ?? const <PlatformFile>[])
            if (f.path case final path?) await readPicked(path),
        ];
      },
    );

/// Reads the words of a bill, a seam for the tests.
final billTextProvider = Provider<Future<PdfText> Function(Uint8List)>(
  (_) => readPdfText,
);

final dataPortabilityProvider = Provider<DataPortability>((ref) {
  final p = DataPortability(
    home: ref.watch(googleHomeProvider),
    openUrl: ref.watch(githubOpenUrlProvider),
  );
  ref.onDispose(p.close);
  return p;
});

enum GoogleImportStep { idle, signingIn, waiting, ready, error }

class GoogleImportState {
  const GoogleImportState(this.step, {this.found = const [], this.problem});

  final GoogleImportStep step;

  /// What Google sent, until the person looks at it.
  final List<GoogleSubscription> found;
  final PortabilityException? problem;
}

/// The export of the subscriptions, from the sign-in to the list. Google
/// asks to look every 5 minutes at most; the first look comes sooner because
/// a small export is often ready at once.
class GoogleImportNotifier extends StateNotifier<GoogleImportState> {
  GoogleImportNotifier(this._api)
    : super(
        GoogleImportState(
          _api.waiting ? GoogleImportStep.waiting : GoogleImportStep.idle,
        ),
      ) {
    if (_api.waiting) unawaited(look());
  }

  final DataPortability _api;
  Timer? _timer;
  bool _looking = false;

  Future<void> start(String page) async {
    if (state.step == GoogleImportStep.signingIn) return;
    state = const GoogleImportState(GoogleImportStep.signingIn);
    try {
      await _api.start(page: page);
    } on PortabilityException catch (e) {
      return _fail(e);
    } on Object {
      return _fail(const PortabilityException(PortabilityProblem.failed));
    }
    if (!mounted) return;
    state = const GoogleImportState(GoogleImportStep.waiting);
    _again(const Duration(minutes: 1));
  }

  Future<void> look() async {
    if (_looking) return;
    _looking = true;
    _timer?.cancel();
    try {
      final files = await _api.check();
      if (!mounted) return;
      if (files == null) return _again(const Duration(minutes: 5));
      final found = <GoogleSubscription>[];
      for (final f in files) {
        found.addAll(readGoogleExport(f));
      }
      state = GoogleImportState(GoogleImportStep.ready, found: found);
    } on PortabilityException catch (e) {
      // Google not answering is not the end of the export.
      if (e.problem == PortabilityProblem.network && _api.waiting) {
        return _again(const Duration(minutes: 5));
      }
      _fail(e);
    } on Object {
      _fail(const PortabilityException(PortabilityProblem.failed));
    } finally {
      _looking = false;
    }
  }

  Future<void> cancel() async {
    _timer?.cancel();
    await _api.cancel();
    if (mounted) state = const GoogleImportState(GoogleImportStep.idle);
  }

  /// The person has seen the list, or the error.
  void done() => state = const GoogleImportState(GoogleImportStep.idle);

  void _again(Duration after) {
    if (!mounted) return;
    _timer?.cancel();
    _timer = Timer(after, () => unawaited(look()));
  }

  void _fail(PortabilityException e) {
    if (mounted) state = GoogleImportState(GoogleImportStep.error, problem: e);
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }
}

final googleImportProvider =
    StateNotifierProvider<GoogleImportNotifier, GoogleImportState>(
      (ref) => GoogleImportNotifier(ref.watch(dataPortabilityProvider)),
    );

/// Reads the mails of Google Play, with its own connection. A seam for the
/// tests.
final gmailReceiptsProvider =
    Provider<
      Future<List<PlayMail>> Function(
        void Function(int done, int total) onProgress,
      )
    >((ref) {
      final home = ref.watch(googleHomeProvider);
      return (onProgress) async {
        final gmail = GmailReceipts(home: home);
        try {
          return await gmail.read(onProgress: onProgress);
        } finally {
          gmail.close();
        }
      };
    });

class PlayReceiptsState {
  const PlayReceiptsState({
    this.reading = false,
    this.done = 0,
    this.total = 0,
    this.last,
    this.problem,
  });

  final bool reading;
  final int done;
  final int total;

  /// What the last reading found.
  final PlayReading? last;
  final GmailProblem? problem;
}

/// The receipts of Google Play, read when the person asks. In memory only:
/// of a mail nothing is written to the disk.
class PlayReceiptsNotifier extends StateNotifier<PlayReceiptsState> {
  PlayReceiptsNotifier(this._read) : super(const PlayReceiptsState());

  final Future<List<PlayMail>> Function(void Function(int, int)) _read;

  /// What was found; null when it did not work, and [state] says why.
  Future<PlayReading?> read(DateTime now) async {
    if (state.reading) return null;
    state = const PlayReceiptsState(reading: true);
    GmailProblem problem;
    try {
      final mails = await _read((done, total) {
        if (!mounted) return;
        state = PlayReceiptsState(reading: true, done: done, total: total);
      });
      final reading = readPlayReceipts(mails, now);
      if (!mounted) return null;
      state = PlayReceiptsState(last: reading);
      return reading;
    } on GmailException catch (e) {
      problem = e.problem;
    } on Object {
      problem = GmailProblem.offline;
    }
    if (mounted) state = PlayReceiptsState(problem: problem);
    return null;
  }
}

final playReceiptsProvider =
    StateNotifierProvider<PlayReceiptsNotifier, PlayReceiptsState>(
      (ref) => PlayReceiptsNotifier(ref.watch(gmailReceiptsProvider)),
    );
