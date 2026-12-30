import 'dart:convert';

import '../services/project_kind.dart';

/// The files a bare skeleton for [kind] gets (the catalogue's hidden
/// `legacy.*` recipes, which the chat's `projects create toolchain=` uses):
/// the markers [detectProjectKind] and the per-kind commands understand.
///
/// Toolchains whose CLI is the generator (flutter, dart, cargo) write no
/// files of their own here.
Map<String, String> legacyFilesFor({
  required String slug,
  required ProjectKind kind,
  String description = '',
}) {
  final desc = description.trim().isEmpty
      ? 'Creato da BrainiacPlus'
      : description.trim();

  switch (kind) {
    case ProjectKind.flutter:
      return const {};
    case ProjectKind.dart:
      return const {};
    case ProjectKind.rust:
    // Has one recipe, `cli.blood`, and no bare skeleton.
    case ProjectKind.blood:
      return const {};
    case ProjectKind.go:
      return {
        'main.go':
            'package main\n\n'
            'import "fmt"\n\n'
            'func main() {\n\tfmt.Println("$slug")\n}\n',
      };
    case ProjectKind.node:
      // jsonEncode sull'intera mappa: una descrizione con virgolette non
      // deve né rompere il manifest né potervi iniettare chiavi
      // («x", "dependencies": {...}» era JSON valido con dipendenze
      // arbitrarie, accettato in silenzio).
      final manifest = const JsonEncoder.withIndent('  ').convert({
        'name': slug,
        'version': '0.1.0',
        'description': desc,
        'main': 'index.js',
        // A test script from the start: the QA gate runs `npm test`, and
        // without one npm exits 1 («Missing script: test») on a project
        // nobody has touched yet. node --test is built in: no dependency.
        'scripts': {'start': 'node index.js', 'test': 'node --test'},
      });
      return {
        'package.json': '$manifest\n',
        'index.js': "console.log('$slug');\n",
        'test/smoke.test.js':
            // CommonJS, like the manifest (no "type": "module"): runs
            // on any Node that has node:test, not only ones that sniff
            // ES module syntax.
            "const { test } = require('node:test');\n"
            "const assert = require('node:assert/strict');\n\n"
            "test('the project runs its tests', () => {\n"
            '  assert.equal(1 + 1, 2);\n'
            '});\n',
      };
    case ProjectKind.python:
      return {
        'pyproject.toml':
            '[project]\n'
            'name = "$slug"\n'
            'version = "0.1.0"\n'
            // Escape TOML: backslash prima, poi le virgolette.
            'description = "${desc.replaceAll(r'\', r'\\').replaceAll('"', r'\"')}"\n',
        'main.py': 'print("$slug")\n',
        // unittest style: pytest collects it too, and it runs where
        // pytest isn't installed (this machine's python has none).
        'tests/__init__.py': '',
        'tests/test_smoke.py':
            'import unittest\n\n\n'
            'class SmokeTest(unittest.TestCase):\n'
            '    def test_the_project_runs_its_tests(self):\n'
            '        self.assertEqual(1 + 1, 2)\n\n\n'
            'if __name__ == "__main__":\n'
            '    unittest.main()\n',
      };
    case ProjectKind.cpp:
      return {
        'CMakeLists.txt':
            'cmake_minimum_required(VERSION 3.16)\n'
            'project($slug)\n'
            'add_executable($slug main.cpp)\n',
        'main.cpp':
            '#include <iostream>\n\n'
            'int main() {\n  std::cout << "$slug\\n";\n  return 0;\n}\n',
      };
    case ProjectKind.java:
      return {
        'pom.xml':
            '<?xml version="1.0" encoding="UTF-8"?>\n'
            '<project xmlns="http://maven.apache.org/POM/4.0.0">\n'
            '  <modelVersion>4.0.0</modelVersion>\n'
            '  <groupId>local</groupId>\n'
            '  <artifactId>$slug</artifactId>\n'
            '  <version>0.1.0</version>\n'
            '  <properties><maven.compiler.release>17</maven.compiler.release></properties>\n'
            '</project>\n',
        'src/main/java/Main.java':
            'public class Main {\n'
            '  public static void main(String[] args) {\n'
            '    System.out.println("$slug");\n'
            '  }\n'
            '}\n',
      };
    case ProjectKind.asm:
      return {
        'hello.asm':
            'section .data\n'
            '  msg db "$slug", 10\n'
            'section .text\n'
            '  global _start\n'
            '_start:\n'
            '  mov rax, 1\n  mov rdi, 1\n  mov rsi, msg\n'
            '  mov rdx, ${slug.length + 1}\n  syscall\n'
            '  mov rax, 60\n  xor rdi, rdi\n  syscall\n',
      };
    case ProjectKind.web:
      return {
        'index.html':
            '<!doctype html>\n'
            '<html lang="it">\n'
            '<head>\n'
            '  <meta charset="utf-8">\n'
            '  <meta name="viewport" content="width=device-width, initial-scale=1">\n'
            '  <title>$slug</title>\n'
            '  <link rel="stylesheet" href="style.css">\n'
            '</head>\n'
            '<body>\n'
            '  <main><h1>$slug</h1></main>\n'
            '  <script src="script.js"></script>\n'
            '</body>\n'
            '</html>\n',
        'style.css':
            ':root { color-scheme: light dark; }\n'
            'body { font-family: system-ui, sans-serif; margin: 2rem; }\n',
        'script.js': "console.log('$slug');\n",
      };
    case ProjectKind.generic:
      // «Qualsiasi cosa»: nessun toolchain, nessuna finzione. Un README con
      // il nome, e il resto lo mettono git e le regole di progetto.
      return {'README.md': '# $slug\n\n${desc.isEmpty ? '' : '$desc\n'}'};
    case ProjectKind.unknown:
      return const {};
  }
}

/// Com'è andata la creazione.
