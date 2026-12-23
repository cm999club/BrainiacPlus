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

"$hand" widen
sleep 3

app=$(find app -maxdepth 2 -name '*.app' | head -1)
xattr -cr "$app"
# On the virtual Macs of GitHub the window can stay black. The app is opened
# with each setting in turn, as it was released first, and given a minute and
# a half; the first opening that shows the app is the one that is filmed.
drawn=
for setting in $SETTINGS; do
  case $setting in
    FLTDisablePartialRepaint) plutil -replace $setting -bool true "$app/Contents/Info.plist" ;;
    FLTEnableImpeller) plutil -replace $setting -bool false "$app/Contents/Info.plist" ;;
  esac
  [ $setting = as-released ] || codesign --force --sign - "$app"
  open --stdout "$PWD/$out/$setting.log" --stderr "$PWD/$out/$setting.log" "$app"
  for seconds in 15 30 45 60 75 90; do
    sleep 14
    "$hand" list | grep -qi "progett" && drawn="$setting, by $seconds s" && break
  done
  shot "avvio-$setting"
  echo "== $setting: ${drawn:-black after 90 s}"
  cat "$out/$setting.log"
  [ -n "$drawn" ] && break
  sample brainiac_plus 2 -file "$out/$n-$setting.sample.txt" >/dev/null 2>&1
  cp ~/Library/Logs/DiagnosticReports/brainiac* "$out/" 2>/dev/null
  pkill -x brainiac_plus
  sleep 3
done
echo "drawn with: ${drawn:-nothing}"
[ -z "${ONLY_OPEN:-}" ] || exit 0
[ -n "$drawn" ] || exit 1
osascript -e 'tell application "System Events" to tell (first process whose bundle identifier is "'$domain'")
  set frontmost to true
  set position of window 1 to {60, 40}
  set size of window 1 to {1480, 960}
end tell' || echo "window not moved"
sleep 4
shot plancia

wide=$("$hand" list | wc -l)
echo "texts on the screen: $wide"

# Writes [1] in the field that is asking, and proves it is there.
write() {
  "$hand" type "$1"
  sleep 1
  if ! "$hand" list | grep -qi "$2"; then
    echo "typing did not arrive: pasting"
    printf %s "$1" | pbcopy
    "$hand" key 9 cmd
    sleep 1
  fi
}

screencapture -v -V 240 "$out/uso.mov" &
film=$!
sleep 3
"$hand" click "Chiedi, o scrivi"
sleep 2
write "Ho zucchine, uova e pecorino. Cosa cucino stasera? Rispondi in breve." zucchine
shot chat-domanda
"$hand" key 36
sleep 8
shot chat-risponde
sleep 35
shot chat-risposta
"$hand" key 53
sleep 3
shot dopo-chat
"$hand" click ricettario
sleep 5
shot progetto-scelto
"$hand" click Apri
sleep 8
shot progetto
"$hand" click "ricette.dart" || "$hand" click "lib" -1
sleep 4
shot progetto-file
"$hand" click "ricette.dart" -1
sleep 5
shot progetto-codice
"$hand" key 53
sleep 3
shot dopo-progetto
"$hand" click CPU
sleep 8
shot processore
wait $film
ls -la "$out"
