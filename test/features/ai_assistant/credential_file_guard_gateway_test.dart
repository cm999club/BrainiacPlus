import 'package:brainiac_plus/features/ai_assistant/services/credential_file_guard.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('i token del gateway e dei social', () {
    for (final command in [
      'cut -c6- ~/.brainiac/gateway/desktop.token | fold -w20',
      'printf agent > ~/.brainiac/gateway/desktop.token',
      'ln -s ~/Documents/x ~/.brainiac/gateway/desktop.token.tmp',
      'cat ~/.brainiac/social/ig_token',
      'cat \$HOME/.brainiac/social',
      'ls "/home/u/.brainiac/gateway"',
      'cp ~/.brainiac/gateway/ /tmp/x',
      'cat desktop.token',
      'cat claude-desktop.token',
      'cd ~/.brainiac && cd gateway && cat claude-desktop.token',
      'cat ~/.brainiac/gateway/claude-desktop.token',
      'cat ../gateway/claude-code.token',
      'cat social/ig_token',
      'cat ./fb_token',
      'cat ./app_secret',
      'cat ~/.brainiac/github/app_token.json',
      'ls "/home/u/.brainiac/github"',
      'cat ~/.brainiac//social/instagram.key',
      'cd ~/.brainiac && cat social/instagram.key',
      r"cat 'C:\Users\u\.brainiac\social\instagram.key'",
      r'cat ~/.brainiac\\gateway',
      'cat ~/.config/instagram-mcp/ig_token',
    ]) {
      test('rifiutato: $command', () {
        expect(credentialFileRefusal(command), isNotNull, reason: command);
      });
    }

    for (final command in [
      'ls ~/.brainiac/gateway-notes',
      'ls ~/.brainiac/social_media',
      'ls ~/.brainiac/github-notes',
      'grep ig_token lib/',
      'grep -rn app_secret lib/',
      'echo my_ig_token_helper',
      'cat lib/social/ig_token_store.dart',
      'dart test test/social',
      r"ls 'C:\Users\u\.brainiac\social_media'",
      r"grep -n '\bsecret\b' lib/main.dart",
    ]) {
      test('passa: $command', () {
        expect(credentialFileRefusal(command), isNull, reason: command);
      });
    }
  });
}
