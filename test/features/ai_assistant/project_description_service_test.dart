import 'dart:io';

import 'package:brainiac_plus/features/ai_assistant/services/project_description_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory proj;
  const service = ProjectDescriptionService();

  setUp(() => proj = Directory.systemTemp.createTempSync('descsvc'));
  tearDown(() => proj.deleteSync(recursive: true));

  void pubspec(String body) =>
      File('${proj.path}/pubspec.yaml').writeAsStringSync(body);

  test('a bare project has no description and no block', () {
    expect(service.read(proj.path), '');
    expect(service.resolve(proj.path).fromManifest, isFalse);
    expect(service.descriptionBlock(proj.path), '');
  });

  test(
    'falls back to the pubspec description, marked as from the manifest',
    () {
      pubspec('name: app\ndescription: "An app"\n');

      final d = service.resolve(proj.path);
      expect(d.text, 'An app');
      expect(d.fromManifest, isTrue);
      expect(service.read(proj.path), 'An app');
    },
  );

  test('falls back to the package.json description', () {
    File(
      '${proj.path}/package.json',
    ).writeAsStringSync('{"name":"x","description":"Node app"}');

    final d = service.resolve(proj.path);
    expect(d.text, 'Node app');
    expect(d.fromManifest, isTrue);
  });

  test('the canonical file wins over the manifest once saved', () {
    pubspec('name: app\ndescription: An app\n');

    expect(service.save(proj.path, 'Mine'), isTrue);

    final d = service.resolve(proj.path);
    expect(d.text, 'Mine');
    expect(d.fromManifest, isFalse);
    expect(
      File('${proj.path}/.brainiac/description.md').readAsStringSync(),
      'Mine',
    );
  });

  test('saving blank clears the description instead of resurrecting the '
      'manifest one', () {
    pubspec('name: app\ndescription: An app\n');
    service.save(proj.path, 'Mine');

    service.save(proj.path, '');

    final d = service.resolve(proj.path);
    expect(d.text, '');
    expect(d.fromManifest, isFalse);
    expect(service.descriptionBlock(proj.path), '');
  });

  test('save reports failure instead of throwing', () {
    // A FILE where the .brainiac directory should be: createSync fails.
    File('${proj.path}/.brainiac').writeAsStringSync('in the way');
    expect(service.save(proj.path, 'x'), isFalse);
  });

  test('the block is capped at maxChars with an ellipsis', () {
    service.save(proj.path, 'x' * 2000);

    final block = service.descriptionBlock(proj.path);
    const header = 'PROJECT DESCRIPTION: ';
    expect(block, startsWith('PROJECT DESCRIPTION:'));
    expect(
      block.length,
      lessThanOrEqualTo(
        header.length + ProjectDescriptionService.maxChars + '…'.length,
      ),
    );
    expect(block, endsWith('…'));
  });

  test('a short description is injected whole, trimmed, without ellipsis', () {
    service.save(proj.path, '\n  Gestionale per palestre \n');
    expect(
      service.descriptionBlock(proj.path),
      'PROJECT DESCRIPTION: Gestionale per palestre',
    );
  });

  group('template descriptions count as none', () {
    const templates = [
      'A new Flutter project.',
      'A new Flutter package project.',
      'A new Flutter plugin project.',
      'A new Flutter module project.',
      'A sample command-line application.',
      'A starting point for Dart libraries or applications.',
    ];

    for (final template in templates) {
      test(template, () {
        pubspec('name: app\ndescription: "$template"\n');

        expect(manifestDescription(proj.path), isNull);
        final d = service.resolve(proj.path);
        expect(d.text, '');
        expect(d.fromManifest, isFalse);
        expect(service.descriptionBlock(proj.path), '');
      });
    }

    test('unquoted, padded and in package.json too', () {
      pubspec('name: app\ndescription:   A new Flutter project.  \n');
      expect(manifestDescription(proj.path), isNull);

      File('${proj.path}/pubspec.yaml').deleteSync();
      File(
        '${proj.path}/package.json',
      ).writeAsStringSync('{"description":"A new Flutter project."}');
      expect(manifestDescription(proj.path), isNull);
    });

    test('only the exact stock text: a real description that starts the '
        'same way survives', () {
      pubspec('name: app\ndescription: A new Flutter project for gyms.\n');
      expect(manifestDescription(proj.path), 'A new Flutter project for gyms.');
    });

    test('a template pubspec lets package.json answer', () {
      pubspec('name: app\ndescription: A new Flutter project.\n');
      File(
        '${proj.path}/package.json',
      ).writeAsStringSync('{"description":"From npm"}');
      expect(manifestDescription(proj.path), 'From npm');
    });
  });

  group('pubspec parsing', () {
    test('only a top-level key counts, not a nested one', () {
      pubspec(
        'name: app\n'
        'dependencies:\n'
        '  foo:\n'
        '    description: nested one\n',
      );
      expect(manifestDescription(proj.path), isNull);
    });

    test('the top-level key wins over an earlier nested one', () {
      pubspec(
        'name: app\n'
        'dependencies:\n'
        '  foo:\n'
        '    description: nested one\n'
        'description: The real one\n',
      );
      expect(manifestDescription(proj.path), 'The real one');
    });

    for (final indicator in ['>', '|', '>-', '|-', '>+', '|+']) {
      test('a block scalar indicator ($indicator) is not the description', () {
        pubspec('name: app\ndescription: $indicator\n  Spread over lines.\n');
        expect(manifestDescription(proj.path), isNull);
        expect(service.resolve(proj.path).text, '');
      });
    }
  });

  group('manifestDescription', () {
    test('pubspec is read before package.json', () {
      pubspec('name: app\ndescription: From pubspec\n');
      File(
        '${proj.path}/package.json',
      ).writeAsStringSync('{"description":"From npm"}');
      expect(manifestDescription(proj.path), 'From pubspec');
    });

    test('strips one pair of single or double quotes', () {
      pubspec("name: app\ndescription: 'Single quoted'\n");
      expect(manifestDescription(proj.path), 'Single quoted');
    });

    test('null when there is no manifest, no description or bad JSON', () {
      expect(manifestDescription(proj.path), isNull);

      pubspec('name: app\n');
      expect(manifestDescription(proj.path), isNull);

      File('${proj.path}/pubspec.yaml').deleteSync();
      File('${proj.path}/package.json').writeAsStringSync('{not json');
      expect(manifestDescription(proj.path), isNull);
    });

    test('a pubspec without a description lets package.json answer', () {
      pubspec('name: app\n');
      File(
        '${proj.path}/package.json',
      ).writeAsStringSync('{"description":"  From npm  "}');
      expect(manifestDescription(proj.path), 'From npm');
    });
  });
}
