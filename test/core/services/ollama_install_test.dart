import 'package:brainiac_plus/core/platform/host_os.dart';
import 'package:brainiac_plus/core/services/ollama_install.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('trova ollama nel PATH', () {
    expect(
      isOllamaInstalled(
        os: HostOs.linux,
        environment: {'PATH': '/home/x/.local/bin:/opt/x'},
        isFile: (p) => p == '/opt/x/ollama',
      ),
      isTrue,
    );
  });

  test("trova ollama dove lo mette l'installatore anche fuori dal PATH", () {
    expect(
      isOllamaInstalled(
        os: HostOs.linux,
        environment: {'PATH': '/bin'},
        isFile: (p) => p == '/usr/local/bin/ollama',
      ),
      isTrue,
    );
  });

  test('PC senza ollama', () {
    expect(
      isOllamaInstalled(
        os: HostOs.linux,
        environment: {'PATH': '/bin'},
        isFile: (_) => false,
      ),
      isFalse,
    );
  });

  group('macOS', () {
    test("l'app in /Applications conta anche senza PATH (Finder)", () {
      expect(
        isOllamaInstalled(
          os: HostOs.macos,
          environment: {'PATH': '/usr/bin:/bin', 'HOME': '/Users/x'},
          isFile: (p) =>
              p == '/Applications/Ollama.app/Contents/Resources/ollama',
        ),
        isTrue,
      );
    });

    test('Homebrew su Apple Silicon', () {
      expect(
        isOllamaInstalled(
          os: HostOs.macos,
          environment: {'PATH': '/usr/bin:/bin'},
          isFile: (p) => p == '/opt/homebrew/bin/ollama',
        ),
        isTrue,
      );
    });

    test('Mac senza Ollama: non risponde più sempre sì', () {
      expect(
        isOllamaInstalled(
          os: HostOs.macos,
          environment: {'PATH': '/usr/bin:/bin', 'HOME': '/Users/x'},
          isFile: (_) => false,
        ),
        isFalse,
      );
    });
  });

  group('Windows', () {
    test("la cartella dell'installatore, senza HOME", () {
      expect(
        isOllamaInstalled(
          os: HostOs.windows,
          environment: {
            'Path': r'C:\Windows\System32',
            'LOCALAPPDATA': r'C:\Users\x\AppData\Local',
          },
          isFile: (p) =>
              p == r'C:\Users\x\AppData\Local\Programs\Ollama\ollama.exe',
        ),
        isTrue,
      );
    });

    test('nel Path, diviso da ; e con .exe', () {
      expect(
        isOllamaInstalled(
          os: HostOs.windows,
          environment: {'Path': r'C:\a;D:\tools'},
          isFile: (p) => p == r'D:\tools\ollama.exe',
        ),
        isTrue,
      );
    });

    test('PC Windows senza Ollama', () {
      expect(
        isOllamaInstalled(
          os: HostOs.windows,
          environment: {'Path': r'C:\Windows'},
          isFile: (_) => false,
        ),
        isFalse,
      );
    });
  });
}
