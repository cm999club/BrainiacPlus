import 'package:brainiac_plus/core/graph/dart_outline.dart';
import 'package:flutter_test/flutter_test.dart';

/// The outline of [source] as lines: members indented by two spaces.
List<String> _lines(String source) => [
  for (final e in dartOutline(source))
    '${e.owner == null ? '' : '  '}${e.text}',
];

/// The entry of [source]'s outline whose text is [text].
OutlineEntry _entry(String source, String text) =>
    dartOutline(source).firstWhere((e) => e.text == text);

void main() {
  group('dartOutline — declaration kinds', () {
    test(
      'classes with every modifier, mixins, enums, extensions, typedefs',
      () {
        const source = '''
abstract class A {}
sealed class B {}
final class C {}
base class D {}
interface class E {}
abstract interface class F {}
mixin class G {}
abstract base mixin class H {}
mixin M on A {}
base mixin N {}
enum Color { red, green, blue }
extension StringX on String {}
extension type Id(int value) implements Object {}
extension type const Meters._(double value) {}
typedef Json = Map<String, Object?>;
typedef void Callback(int x);
class K<T extends Comparable<T>> extends A with M implements E {}
class Mixed = A with M;
''';
        expect(_lines(source), [
          'abstract class A',
          'sealed class B',
          'final class C',
          'base class D',
          'interface class E',
          'abstract interface class F',
          'mixin class G',
          'abstract base mixin class H',
          'mixin M on A',
          'base mixin N',
          'enum Color { red, green, blue }',
          'extension StringX on String',
          'extension type Id(int value) implements Object',
          'extension type const Meters._(double value)',
          'typedef Json = Map<String, Object?>',
          'typedef void Callback(int x)',
          'class K<T extends Comparable<T>> extends A with M implements E',
          'class Mixed = A with M',
        ]);
        final kinds = {for (final e in dartOutline(source)) e.name: e.kind};
        expect(kinds['A'], OutlineKind.classType);
        expect(kinds['G'], OutlineKind.classType);
        expect(kinds['M'], OutlineKind.mixinType);
        expect(kinds['Color'], OutlineKind.enumType);
        expect(kinds['StringX'], OutlineKind.extension);
        expect(kinds['Id'], OutlineKind.extensionType);
        expect(kinds['Meters'], OutlineKind.extensionType);
        expect(kinds['Json'], OutlineKind.typedef);
        expect(kinds['Callback'], OutlineKind.typedef);
        expect(kinds['Mixed'], OutlineKind.classType);
        expect([
          for (final e in dartOutline(source))
            if (e.declaresType) e.name,
        ], isNot(containsAll(['StringX', 'Json'])));
        expect(_entry(source, 'mixin M on A').declaresType, isTrue);
      },
    );

    test('an enum lists at most 12 values; an enhanced enum its members', () {
      final values = [for (var i = 0; i < 15; i++) 'v$i'].join(', ');
      expect(_lines('enum Big { $values }'), [
        'enum Big { v0, v1, v2, v3, v4, v5, v6, v7, v8, v9, v10, v11, …+3 }',
      ]);
      expect(
        _lines('''
enum Planet<T> with Comparable<Planet> {
  @Deprecated('x') mercury(3.3e23, label: 'a, b'),
  venus.named(4.87e24),
  earth<int>(5.97e24),
  _hidden(0);

  const Planet(this.mass, {this.label = ''});
  const Planet.named(this.mass) : label = '';
  final double mass;
  final String label;
  double get gravity => mass * 2;
  @override
  int compareTo(Planet other) => 0;
}
'''),
        [
          'enum Planet<T> with Comparable<Planet> { mercury, venus, earth }',
          '  const Planet(this.mass, {this.label})',
          '  const Planet.named(this.mass)',
          '  final double mass',
          '  final String label',
          '  double get gravity',
          '  int compareTo(Planet other)',
        ],
      );
    });

    test('top-level functions, getters, setters and variables', () {
      expect(
        _lines('''
int add(int a, int b) => a + b;
Future<void> load() async {
  await Future<void>.delayed(Duration.zero);
}
Stream<int> ticks() async* {}
Iterable<int> range() sync* {}
String get version => '1.0';
set verbose(bool v) {}
const int maxLevel = 12;
final names = <String>['a', 'b'];
var counter = 0, other = 1, _third = 2;
int plain, alsoPlain;
late final String lazy;
external int nativeCall(int x);
T first<T>(List<T> xs) => xs.first;
(int, String) pair() => (1, 'a');
void Function(int) makeCb() => (x) {};
final void Function(int) cb = (x) {};
void main() {}
'''),
        [
          'int add(int a, int b)',
          'Future<void> load()',
          'Stream<int> ticks()',
          'Iterable<int> range()',
          'String get version',
          'set verbose(bool v)',
          'const int maxLevel',
          'final names',
          'var counter, other',
          'int plain, alsoPlain',
          'late final String lazy',
          'external int nativeCall(int x)',
          'T first<T>(List<T> xs)',
          '(int, String) pair()',
          'void Function(int) makeCb()',
          'final void Function(int) cb',
          'void main()',
        ],
      );
      final kinds = {
        for (final e in dartOutline('''
int add(int a) => a;
String get version => '';
set verbose(bool v) {}
const int maxLevel = 12;
'''))
          e.name: e.kind,
      };
      expect(kinds, {
        'add': OutlineKind.function,
        'version': OutlineKind.getter,
        'verbose': OutlineKind.setter,
        'maxLevel': OutlineKind.variable,
      });
    });

    test(
      'class members: constructors, fields, getters, setters, operators',
      () {
        const source = '''
class P {
  const P(this.x, {this.y = 0});
  P.origin() : x = 0, y = 0;
  factory P.parse(String s) => P(int.parse(s));
  factory P.redirect(int x) = Q;
  P._hidden() : x = 1, y = 1;
  factory P._make() => P(0);
  final int x;
  final int y;
  static const P zero = P(0);
  int get sum => x + y;
  set label(String v) {}
  P operator +(P other) => P(x + other.x);
  bool operator ==(Object o) => o is P;
  int operator [](int i) => i;
  void operator []=(int i, int v) {}
  P operator -() => this;
  void move(int dx, [int dy = 0]) {}
  void abstractOne();
  T get<T>(String key) => throw '';
  Future<void> fetch() async {}
  static void helper() {}
  external void native();
  int get hashCode => 0;
}
''';
        expect(_lines(source), [
          'class P',
          '  const P(this.x, {this.y})',
          '  P.origin()',
          '  factory P.parse(String s)',
          '  factory P.redirect(int x)',
          '  final int x',
          '  final int y',
          '  static const P zero',
          '  int get sum',
          '  set label(String v)',
          '  P operator +(P other)',
          '  bool operator ==(Object o)',
          '  int operator [](int i)',
          '  void operator []=(int i, int v)',
          '  P operator -()',
          '  void move(int dx, [int dy])',
          '  void abstractOne()',
          '  T get<T>(String key)',
          '  Future<void> fetch()',
          '  static void helper()',
          '  external void native()',
          '  int get hashCode',
        ]);
        final byText = {for (final e in dartOutline(source)) e.text: e};
        expect(byText['  const P(this.x, {this.y})'], isNull);
        expect(
          byText['const P(this.x, {this.y})']!.kind,
          OutlineKind.constructor,
        );
        expect(byText['const P(this.x, {this.y})']!.name, 'P');
        expect(byText['P.origin()']!.name, 'P.origin');
        expect(
          byText['factory P.parse(String s)']!.kind,
          OutlineKind.constructor,
        );
        expect(byText['final int x']!.kind, OutlineKind.field);
        expect(byText['int get sum']!.kind, OutlineKind.getter);
        expect(byText['set label(String v)']!.kind, OutlineKind.setter);
        expect(
          byText['bool operator ==(Object o)']!.kind,
          OutlineKind.operator,
        );
        expect(byText['bool operator ==(Object o)']!.name, '==');
        expect(byText['void move(int dx, [int dy])']!.kind, OutlineKind.method);
        expect(byText['T get<T>(String key)']!.name, 'get');
        for (final e in dartOutline(source).skip(1)) {
          expect(e.owner, 'P', reason: e.text);
        }
      },
    );

    test('mixins, extensions and extension types carry their members', () {
      expect(
        _lines('''
mixin Logger on Object {
  void log(String m) {}
  String get _tag => '';
}
extension StringX on String {
  bool get isBlank => trim().isEmpty;
  String repeat(int n) => this * n;
}
extension on int {
  int get twice => this * 2;
}
extension type UserId(int raw) {
  UserId.parse(String s) : raw = int.parse(s);
  bool get isValid => raw > 0;
}
'''),
        [
          'mixin Logger on Object',
          '  void log(String m)',
          'extension StringX on String',
          '  bool get isBlank',
          '  String repeat(int n)',
          'extension type UserId(int raw)',
          '  UserId.parse(String s)',
          '  bool get isValid',
        ],
      );
    });
  });

  group('dartOutline — what it skips', () {
    test('privates, bodies, initializer lists, literals, nested functions', () {
      expect(
        _lines(r'''
class _Private {
  void visible() {}
}
int _privateTop() => 0;
final _privVar = 1;
class W {
  W({required this.size, required List<bool> walls})
      : assert(size >= 2, 'size {must} be >= 2'),
        _walls = {for (final w in walls) w},
        _m = {'a': 1},
        _f = ((int x) => x),
        super() {
    void nested() {}
    final inner = () {
      return 1;
    };
    if (size > 2) {
      print('}');
    }
  }
  W.empty()
      : size = 0,
        _walls = <bool>{},
        _m = const {},
        _f = _id;
  final int size;
  final Set<bool> _walls;
  final Map<String, int> _m;
  final int Function(int) _f;
  List<int> get items => [for (var i = 0; i < 3; i++) i];
  final table = const {'k': [1, 2], 'j': {'x': '}'}};
  void run() {
    int localFn(int z) => z;
    final m = {'k': '}'};
    class_like() {}
  }
  static int _id(int x) => x;
}
'''),
        [
          'class W',
          '  W({required this.size, required List<bool> walls})',
          '  W.empty()',
          '  final int size',
          '  List<int> get items',
          '  final table',
          '  void run()',
        ],
      );
    });

    // TQ-13: the branches the other cases do not reach.
    test('a private setter is skipped like any private member', () {
      expect(
        _lines(
          'class A {\n  set _secret(int v) {}\n  set shown(int v) {}\n}\n',
        ),
        ['class A', '  set shown(int v)'],
      );
    });

    test('a raw string ending in a backslash ends at its quote', () {
      expect(
        _lines("const p = r'C:\\'; class After {}\nclass Next {}\n"),
        containsAll(['class After', 'class Next']),
      );
    });

    test('a const literal in an initializer list is not the body', () {
      expect(
        _lines('''
class Foo {
  final Map<String, int> m;
  final int n;
  Foo() : m = const {}, n = 2 {
    bar(n);
  }
  void bar(int y) {}
}
'''),
        [
          'class Foo',
          '  final Map<String, int> m',
          '  final int n',
          '  Foo()',
          '  void bar(int y)',
        ],
      );
    });

    test('a type header past 160 characters is cut with …', () {
      final header =
          'class Wide extends Base with ${[for (var i = 0; i < 30; i++) 'Mixin$i'].join(', ')}';
      final entry = dartOutline('$header {}\n').single;
      expect(entry.text.length, 160);
      expect(entry.text, endsWith('…'));
      expect(entry.text, startsWith('class Wide extends Base with Mixin0'));
    });

    test('annotations, generics with >, records, braces in strings and '
        'comments, part of', () {
      expect(
        _lines(r"""
// A library part.
part of 'lib.dart';

/// Doc with { brace
// comment with } brace
@immutable
@JsonSerializable(explicitToJson: true, name: '{x}')
@Foo<Map<String, int>>()
class R<K, V extends Map<K, List<V>>> {
  /* block { /* nested } */ still comment { */
  final String s = '}';
  final String t = "${map['}']} {";
  final String u = '${f('{')}';
  final String v = 'a$b{';
  final String raw = r'\{';
  final String rawDouble = r"\}";
  final String triple = '''
  } { ${'}'} ''' ;
  ({int a, String b}) get rec => (a: 1, b: '');
  Map<String, List<int>> nested() => {};
  List<List<int>>? maybe() => null;
  void after() {}
}
class AfterR {}
"""),
        [
          'class R<K, V extends Map<K, List<V>>>',
          '  final String s',
          '  final String t',
          '  final String u',
          '  final String v',
          '  final String raw',
          '  final String rawDouble',
          '  final String triple',
          '  ({int a, String b}) get rec',
          '  Map<String, List<int>> nested()',
          '  List<List<int>>? maybe()',
          '  void after()',
          'class AfterR',
        ],
      );
    });

    test('a triple-quoted string with quotes and braces inside', () {
      expect(
        _lines(r'''
class T {
  final String tripleDouble = """
  "{" """;
  final String after = "\" {";
  void last() {}
}
'''),
        [
          'class T',
          '  final String tripleDouble',
          '  final String after',
          '  void last()',
        ],
      );
    });

    test('imports, exports, library and the script tag are not entries', () {
      expect(
        _lines('''
#!/usr/bin/env dart
library demo;

import 'dart:io' show File;
export 'src/a.dart' hide B;
import 'c.dart' if (dart.library.io) 'd.dart';

void main() {}
'''),
        ['void main()'],
      );
    });

    test('comments and line breaks inside a signature are flattened', () {
      expect(
        _lines('''
class Q {
  void run(
    int a, // the first
    /* the second */ int b,
  ) {}
  Map<String,int> tally(  List<String>  words ,) => {};
}
'''),
        [
          'class Q',
          '  void run(int a, int b)',
          '  Map<String, int> tally(List<String> words)',
        ],
      );
    });
  });

  group('dartOutline — parameters', () {
    test('required parameters go first; defaults are dropped', () {
      expect(
        _lines('''
class Q {
  Q({this.a = 1, required int b, String? c, @Deprecated('x') required double d});
  void pos(int a, int b, [int c = 0, int d = 1]) {}
  void legacy({int x: 1, required String y}) {}
  void fnParam(int f(int x), void Function(int, int) g, {int h(int y)?}) {}
  void annotated(@visibleForTesting int a, {@Deprecated('no') int? b}) {}
  Q.sup({super.key, required super.child});
}
'''),
        [
          'class Q',
          '  Q({required int b, required double d, this.a, String? c})',
          '  void pos(int a, int b, [int c, int d])',
          '  void legacy({required String y, int x})',
          '  void fnParam(int f(int x), void Function(int, int) g, {int h(int y)?})',
          '  void annotated(int a, {int? b})',
          '  Q.sup({required super.child, super.key})',
        ],
      );
    });

    test('a signature over 110 characters is cut, naming what is left', () {
      const source = '''
class Q {
  void long({required int firstParameterName, required int secondParameterName, int optionalOne = 0, int optionalTwo = 0, required String thirdRequired}) {}
  void optional(int a, {int optionalNumberOne = 1, int optionalNumberTwo = 2, int optionalNumberThree = 3, int optionalNumberFour = 4}) {}
}
''';
      final lines = _lines(source);
      expect(
        lines[1],
        startsWith('  void long({required int firstParameterName, '),
      );
      expect(
        lines[1],
        endsWith(' params (2 required: secondParameterName, thirdRequired)})'),
      );
      expect(lines[1], contains('…+4 params'));
      expect(
        lines[2],
        startsWith('  void optional(int a, {int optionalNumberOne, '),
      );
      expect(lines[2], matches(RegExp(r'…\+\d params?\}\)$')));
      for (final e in dartOutline(source)) {
        expect(
          e.text.length,
          lessThanOrEqualTo(outlineMaxSignature),
          reason: e.text,
        );
      }
    });

    test('a required parameter never disappears without its name', () {
      final names = [for (var i = 0; i < 12; i++) 'requiredParameterNumber$i'];
      final source =
          'void call({${[for (final n in names) 'required int $n'].join(', ')}}) {}';
      final text = dartOutline(source).single.text;
      expect(text, contains('(12 required: '));
      for (final n in names) {
        expect(text, contains(n));
      }
      // Positional: those cut are required too, and named.
      final positional =
          'void call(${[for (final n in names) 'int $n'].join(', ')}) {}';
      final cut = dartOutline(positional).single.text;
      expect(cut, contains(' required: '));
      for (final n in names) {
        expect(cut, contains(n));
      }
      expect(cut, endsWith(')'));
    });

    test('a short signature is not cut', () {
      expect(
        dartOutline('void f({required int a, int b = 0}) {}').single.text,
        'void f({required int a, int b})',
      );
    });
  });

  group('dartOutline — lines, broken files, caps', () {
    test('every entry carries the line its declaration starts on', () {
      final entries = dartOutline('''
/// Doc.
library;

@immutable
class A {
  const A();

  /// Size.
  final int size = 0;

  @override
  String toString() =>
      'A';
}

int top() => 1;
''');
      expect(
        [for (final e in entries) '${e.line} ${e.name}'],
        ['5 A', '6 A', '9 size', '12 toString', '16 top'],
      );
    });

    test('a truncated file gives the entries read up to the cut', () {
      const whole = '''
class A {
  final int a;
  void run() {
    print('x');
  }
  int get b => 2;
}
class B {}
''';
      final cut = whole.substring(0, whole.indexOf("print('x"));
      expect(_lines(cut), ['class A', '  final int a']);
      final midString = whole.substring(0, whole.indexOf("x');") + 1);
      expect(_lines(midString), ['class A', '  final int a']);
      final midHeader = whole.substring(0, whole.indexOf('get b') + 3);
      expect(_lines(midHeader), ['class A', '  final int a', '  void run()']);
      final unclosedComment = 'class A {}\n/* never closed\nclass B {}';
      expect(_lines(unclosedComment), ['class A']);
      expect(dartOutline(''), isEmpty);
      expect(dartOutline('}}} ))) class A {}'), hasLength(1));
    });

    test('outlineText keeps to 40 entries and 1,600 characters', () {
      final many = StringBuffer();
      for (var i = 0; i < 60; i++) {
        many.writeln('int f$i(int a) => a;');
      }
      final text = outlineText(dartOutline(many.toString()));
      final lines = text.split('\n');
      expect(lines, hasLength(41));
      expect(lines.first, 'int f0(int a)');
      expect(lines.last, '…+20 members: read_file with start_line=41');
      expect(text.length, lessThanOrEqualTo(outlineMaxChars));

      final wide = StringBuffer('class Wide {\n');
      for (var i = 0; i < 30; i++) {
        wide.writeln(
          '  void method$i(int alpha, int beta, int gamma, int delta) {}',
        );
      }
      wide.writeln('}');
      final wideText = outlineText(dartOutline(wide.toString()));
      expect(wideText.length, lessThanOrEqualTo(outlineMaxChars));
      expect(wideText, startsWith('class Wide\n  void method0('));
      final last = wideText.split('\n').last;
      expect(
        last,
        matches(RegExp(r'^…\+\d+ members: read_file with start_line=\d+$')),
      );
      final shown = wideText.split('\n').length - 1;
      expect(last, contains('start_line=${shown + 1}'));

      expect(
        outlineText(dartOutline('class A {\n  int get b => 1;\n}\n')),
        'class A\n  int get b',
      );
      expect(outlineText(const []), '');
      final narrow = outlineText(dartOutline(many.toString()), maxChars: 120);
      expect(narrow.length, lessThanOrEqualTo(120));
      expect(
        narrow,
        endsWith('read_file with start_line=${narrow.split('\n').length}'),
      );
      // F7-AGT-02: after a write the model has the file in its own turn;
      // the cut names what is left, never a read.
      final plain = outlineText(
        dartOutline(many.toString()),
        maxChars: 120,
        readHint: false,
      );
      expect(plain.length, lessThanOrEqualTo(120));
      expect(plain.split('\n').last, matches(RegExp(r'^…\+\d+ members$')));
    });

    test('outlineOfType gives a type and its members only', () {
      final entries = dartOutline('''
class A {
  int get a => 1;
}
class B {
  void b() {}
}
''');
      expect(
        [for (final e in outlineOfType(entries, 'B')) e.text],
        ['class B', 'void b()'],
      );
      expect(outlineOfType(entries, 'C'), isEmpty);
      expect(outlineOfType(entries, 'b'), isEmpty);
    });

    test('1 MB of Dart is read whole', () {
      final big = _megabyte();
      expect(big.length, greaterThanOrEqualTo(1 << 20));
      final entries = dartOutline(big);
      final classes = entries.where((e) => e.kind == OutlineKind.classType);
      expect(classes.length, _megabyteClasses(big));
      expect(entries.last.line, greaterThan(20000));
    });

    test('1 MB of Dart in < 20 ms', () {
      final big = _megabyte();
      for (var i = 0; i < 3; i++) {
        dartOutline(big);
      }
      final times = <int>[];
      for (var i = 0; i < 5; i++) {
        final w = Stopwatch()..start();
        dartOutline(big);
        times.add(w.elapsedMicroseconds);
      }
      times.sort();
      expect(times[2], lessThan(20000), reason: '$times µs');
    }, tags: ['perf']);
  });
}

const _chunk = r'''
/// A widget-ish class, for size.
@immutable
class Sample#### extends Base implements Comparable<Sample####> {
  const Sample####({required this.id, this.name = 'n{', this.tags = const []});

  factory Sample####.fromJson(Map<String, Object?> json) {
    final id = json['id'] as int? ?? 0;
    final name = '${json['name']}'; // a } in a comment
    return Sample####(id: id, name: name, tags: [for (final t in json['tags'] as List) '$t']);
  }

  final int id;
  final String name;
  final List<String> tags;

  /* A block comment with { braces } and /* nesting */ inside. */
  int get score => tags.fold(0, (sum, t) => sum + t.length) + id;

  String describe({bool verbose = false}) {
    if (verbose) {
      return """
Sample $id: $name
  tags: ${tags.join(', ')}
""";
    }
    return 'Sample $id';
  }

  @override
  int compareTo(Sample#### other) => id.compareTo(other.id);

  void _helper() {
    for (var i = 0; i < 10; i++) {
      if (i.isEven) {
        print(r'raw \{ string');
      }
    }
  }
}

''';

/// About 1 MB of Dart: [_chunk] with a fresh class name each time.
String _megabyte() {
  final b = StringBuffer();
  var i = 0;
  while (b.length < (1 << 20)) {
    b.write(_chunk.replaceAll('####', '$i'));
    i++;
  }
  return b.toString();
}

/// How many classes [_megabyte] wrote into [big].
int _megabyteClasses(String big) =>
    '\nclass Sample'.allMatches('\n$big').length;
