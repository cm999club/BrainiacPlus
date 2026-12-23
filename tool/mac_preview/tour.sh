#!/bin/bash
# Opens the released app on the Mac of GitHub Actions and uses it for real:
# pictures and a film of the screen end up in ./anteprima.
set -u
hand=./hand
out=anteprima
mkdir -p "$out"
n=0
shot() { n=$((n + 1)); screencapture -x "$out/$(printf %02d "$n")-$1.png"; "$hand" list >"$out/$(printf %02d "$n")-$1.txt"; }

domain=com.cm999club.brainiacPlus
defaults write $domain flutter.setup_completed -bool true
defaults write $domain flutter.app_language -string it
defaults write $domain flutter.extended_app_settings -string \
  "{\"ollamaModelName\":\"$MODEL\",\"aiBackendPreset\":\"ollama\"}"

project="$HOME/BrainiacPlus/agent_workspace/ricettario"
mkdir -p "$project/lib"
cat >"$project/pubspec.yaml" <<'Y'
name: ricettario
description: Le ricette di casa, da cercare per ingrediente.
environment:
  sdk: ^3.0.0
Y
cat >"$project/lib/ricette.dart" <<'D'
/// Una ricetta con i suoi ingredienti.
class Ricetta {
  const Ricetta(this.nome, this.ingredienti);
  final String nome;
  final List<String> ingredienti;
}

/// Le ricette che si possono fare con [ingrediente].
List<Ricetta> con(String ingrediente, List<Ricetta> tutte) => [
  for (final r in tutte)
    if (r.ingredienti.contains(ingrediente)) r,
];
D
printf '# Ricettario\n\nLe ricette di casa, da cercare per ingrediente.\n' >"$project/README.md"
(cd "$project" && git init -qb main && git add . && git -c user.name=Demo -c user.email=demo@example.com commit -qm "feat: prime ricette")

app=$(find app -maxdepth 2 -name '*.app' | head -1)
xattr -cr "$app"
system_profiler SPDisplaysDataType
echo 'import Metal; print("Metal:", MTLCreateSystemDefaultDevice()?.name ?? "none", MTLCopyAllDevices().count)' >/tmp/metal.swift
swift /tmp/metal.swift
open --stdout "$PWD/$out/app.log" --stderr "$PWD/$out/app.log" "$app"
sleep 20
cat "$out/app.log"
/usr/bin/log show --last 40s --predicate 'process == "brainiac_plus"' --style compact 2>/dev/null |
  grep -iE "flutter|metal|impeller|error|exception" | tail -40
shot avvio
osascript -e 'tell application "System Events" to tell (first process whose bundle identifier is "'$domain'")
  set frontmost to true
  set position of window 1 to {60, 40}
  set size of window 1 to {1480, 960}
end tell' || echo "window not moved"
sleep 4
shot plancia

screencapture -v -V 200 "$out/uso.mov" &
film=$!
sleep 3
"$hand" key 40 cmd # Cmd+K, «Scrivi al Core»
sleep 4
shot chat-vuota
"$hand" type "Ho zucchine, uova e pecorino. Cosa cucino stasera? Rispondi in breve."
sleep 1
"$hand" key 36
sleep 7
shot chat-risponde
sleep 40
shot chat-risposta
"$hand" key 53
sleep 3
shot dopo-chat
"$hand" click ricettario -1
sleep 7
shot progetto
"$hand" click "ricette.dart" || "$hand" click "lib"
sleep 4
shot progetto-file
"$hand" key 53
sleep 3
shot dopo-progetto
"$hand" click CPU
sleep 6
shot processore
wait $film
ls -la "$out"
