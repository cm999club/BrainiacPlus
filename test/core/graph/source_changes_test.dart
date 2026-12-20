import 'package:brainiac_plus/core/graph/source_changes.dart';
import 'package:brainiac_plus/core/graph/source_graph_scanner.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('sourceScanReads', () {
    test('a source file outside the folders the walk skips', () {
      expect(sourceScanReads('lib/main.dart'), isTrue);
      expect(sourceScanReads('README.md'), isTrue);
      expect(sourceScanReads('test/a_test.dart'), isTrue);
      expect(sourceScanReads('tool/run.sh'), isTrue);
      // La camminata salta le cartelle col punto, non i file: questi li
      // legge, e una scrittura lì cambia la mappa.
      expect(sourceScanReads('.eslintrc.js'), isTrue);
      expect(sourceScanReads('lib/.config.dart'), isTrue);
    });

    test('the pubspec at the top, which names the package', () {
      expect(sourceScanReads('pubspec.yaml'), isTrue);
      expect(sourceScanReads('packages/x/pubspec.yaml'), isFalse);
    });

    test('nothing the walk never reads', () {
      expect(sourceScanReads('.brainiac/plan.md'), isFalse);
      expect(sourceScanReads('lib/.hidden/a.dart'), isFalse);
      expect(sourceScanReads('build/app.dart'), isFalse);
      expect(sourceScanReads('web/node_modules/x/index.js'), isFalse);
      expect(sourceScanReads('graphify-out/GRAPH_REPORT.md'), isFalse);
      expect(sourceScanReads('assets/logo.png'), isFalse);
      expect(sourceScanReads('.env'), isFalse);
      expect(sourceScanReads(''), isFalse);
    });
  });

  group('SourceChange.concerns', () {
    test('a file the scan of that project reads', () {
      expect(
        const SourceChange.file('/w/p/lib/a.dart').concerns('/w/p'),
        isTrue,
      );
      expect(
        const SourceChange.file('/w/p/pubspec.yaml').concerns('/w/p/'),
        isTrue,
      );
      expect(
        const SourceChange.file('/w/p/lib/../lib/a.dart').concerns('/w/p'),
        isTrue,
      );
    });

    test('not a file of another project, nor one the scan skips', () {
      expect(
        const SourceChange.file('/w/q/lib/a.dart').concerns('/w/p'),
        isFalse,
      );
      // Un prefisso non è una cartella: /w/pq non è dentro /w/p.
      expect(
        const SourceChange.file('/w/pq/lib/a.dart').concerns('/w/p'),
        isFalse,
      );
      expect(
        const SourceChange.file('/w/p/.brainiac/memory.md').concerns('/w/p'),
        isFalse,
      );
      expect(
        const SourceChange.file('/w/p/build/x.dart').concerns('/w/p'),
        isFalse,
      );
      expect(const SourceChange.file('/w/p').concerns('/w/p'), isFalse);
    });

    test('a folder where a command ran: the project, a folder in it, or a '
        'folder that holds it', () {
      expect(const SourceChange.folder('/w/p').concerns('/w/p'), isTrue);
      expect(const SourceChange.folder('/w/p/').concerns('/w/p'), isTrue);
      expect(const SourceChange.folder('/w/p/lib').concerns('/w/p'), isTrue);
      expect(const SourceChange.folder('/w').concerns('/w/p'), isTrue);
      expect(const SourceChange.folder('/w/q').concerns('/w/p'), isFalse);
      expect(const SourceChange.folder('/w/pq').concerns('/w/p'), isFalse);
    });
  });

  group('SourceChanges', () {
    test('tells every listener, until it stops listening', () {
      final changes = SourceChanges();
      final a = <SourceChange>[];
      final b = <SourceChange>[];
      final stopA = changes.listen(a.add);
      changes.listen(b.add);

      changes.wroteFile('/w/p/lib/a.dart');
      changes.ranIn('/w/p');
      expect(a, const [
        SourceChange.file('/w/p/lib/a.dart'),
        SourceChange.folder('/w/p'),
      ]);
      expect(b, a);

      stopA();
      changes.wroteFile('/w/p/lib/b.dart');
      expect(a, hasLength(2));
      expect(b, hasLength(3));
    });

    test('a listener stopped while a change passes does not hear it; the '
        'others all do', () {
      final changes = SourceChanges();
      final heard = <String>[];
      late void Function() stopSecond;
      changes.listen((_) {
        heard.add('first');
        stopSecond();
      });
      stopSecond = changes.listen((_) => heard.add('second'));
      changes.listen((_) => heard.add('third'));

      changes.wroteFile('/w/p/lib/a.dart');
      expect(heard, ['first', 'third']);
      heard.clear();
      changes.wroteFile('/w/p/lib/a.dart');
      expect(heard, ['first', 'third']);
    });
  });
}
