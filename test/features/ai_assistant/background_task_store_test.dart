import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:brainiac_plus/features/ai_assistant/models/background_task.dart';
import 'package:brainiac_plus/features/ai_assistant/services/background_task_store.dart';
import 'package:flutter_test/flutter_test.dart';

BackgroundTask _task(String id) => BackgroundTask(
  id: id,
  prompt: 'do $id',
  projectPath: '/p',
  planMode: false,
  status: TaskStatus.completed,
  createdAt: DateTime.utc(2026, 11, 15, 9),
);

/// The task file, when nothing can be put beside it: the copy and the
/// rename both fail.
class _NoAsideFile implements File {
  _NoAsideFile(this._file);
  final File _file;

  @override
  String get path => _file.path;
  @override
  Uri get uri => _file.uri;
  @override
  Directory get parent => _file.parent;
  @override
  Future<bool> exists() => _file.exists();
  @override
  Future<Uint8List> readAsBytes() => _file.readAsBytes();
  @override
  Future<File> copy(String newPath) async =>
      throw const FileSystemException('disco pieno');
  @override
  Future<File> rename(String newPath) async =>
      throw const FileSystemException('non si sposta');
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late Directory dir;
  late File file;
  late JsonFileBackgroundTaskStore store;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('bg_store_');
    file = File('${dir.path}/background_tasks.json');
    store = JsonFileBackgroundTaskStore(() async => file);
  });

  tearDown(() => dir.deleteSync(recursive: true));

  List<String> badCopies() => [
    for (final f in dir.listSync())
      if (f.path.contains('.bad-')) f.path,
  ];

  test(
    'save then load gives the same tasks, and no temp file is left',
    () async {
      await store.save([_task('a'), _task('b')]);
      final loaded = await store.load();
      expect(loaded.map((t) => t.id), ['a', 'b']);
      expect(dir.listSync().where((e) => e.path.endsWith('.tmp')), isEmpty);
    },
  );

  test('a missing file is an empty history, not a damaged one', () async {
    expect(await store.load(), isEmpty);
    expect(badCopies(), isEmpty);
  });

  test('a truncated file is not an empty history: load throws, and the file is '
      'kept aside as .bad before anything is saved over it', () async {
    final original = '[{"id":"a","prompt":"do a"';
    file.writeAsStringSync(original);
    await expectLater(store.load(), throwsFormatException);
    expect(await store.hasSetAside(), isTrue);
    final copies = badCopies();
    expect(copies, hasLength(1), reason: 'the damaged bytes survive');
    expect(File(copies.single).readAsStringSync(), original);
  });

  test(
    'one bad row among good ones keeps the good rows and the whole file aside',
    () async {
      final good = jsonEncode(_task('a').toJson());
      final original = '[$good, 42]';
      file.writeAsStringSync(original);
      final loaded = await store.load();
      expect(loaded.map((t) => t.id), ['a']);
      final copies = badCopies();
      expect(copies, hasLength(1), reason: 'the file as it was');
      expect(File(copies.single).readAsStringSync(), original);
      // The lost row may have been a waiting question: the sweep is held.
      expect(await store.hasSetAside(), isTrue);
    },
  );

  test('a bad row leaves the file at once: the good rows are written back, '
      'and four launches leave one copy, not four', () async {
    final good = jsonEncode(_task('a').toJson());
    final original = '[$good, {"id":"x","summary":5}]';
    file.writeAsStringSync(original);
    for (var launch = 0; launch < 4; launch++) {
      final loaded = await JsonFileBackgroundTaskStore(() async => file).load();
      expect(loaded.map((t) => t.id), ['a']);
    }
    final rows = jsonDecode(file.readAsStringSync()) as List;
    expect(rows.map((r) => (r as Map)['id']), ['a']);
    final copies = badCopies();
    expect(copies, hasLength(1));
    expect(File(copies.single).readAsStringSync(), original);
  });

  test('a bad row whose copy aside failed stays in the file: nothing is '
      'written over the only place it is in', () async {
    final good = jsonEncode(_task('a').toJson());
    final original = '[$good, 42]';
    file.writeAsStringSync(original);
    final store = JsonFileBackgroundTaskStore(() async => _NoAsideFile(file));
    final loaded = await store.load();
    expect(loaded.map((t) => t.id), ['a']);
    expect(badCopies(), isEmpty);
    expect(file.readAsStringSync(), original);
  });

  test('a truncated file that could not be moved aside is still in its '
      'place: load does not say FormatException, which reads «out of the '
      'way, save»', () async {
    const original = '[{"id":"a","prompt":"do a"';
    file.writeAsStringSync(original);
    final store = JsonFileBackgroundTaskStore(() async => _NoAsideFile(file));
    await expectLater(
      store.load(),
      throwsA(
        isA<FileSystemException>().having(
          (e) => e.message,
          'the rename\'s own error',
          'non si sposta',
        ),
      ),
    );
    expect(badCopies(), isEmpty);
    expect(file.readAsStringSync(), original);
  });
}
