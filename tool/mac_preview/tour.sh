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

# Asks the app for a page, through the folder it watches (UiAction).
data="$HOME/Library/Application Support/$domain"
ask() {
  mkdir -p "$data/ui-commands"
  printf '{"action":"%s","requestedAt":"%s","source":"anteprima"}' "$1" "$(date -u +%FT%TZ)" >"$data/ui-commands/.$n.part"
  mv "$data/ui-commands/.$n.part" "$data/ui-commands/$(date +%s)-$n.json"
  sleep 3
}

# Opens the sidebar and the page called [1], and takes a picture named [2].
page() {
  ask openSidebar
  "$hand" click "$1" "${3:-0}"
  sleep 5
  shot "$2"
}

# The page under the window's centre, [2] steps further down.
down() {
  "$hand" scroll 900 600 "$2"
  sleep 2
  shot "$1"
}

pages() {
  ask openSidebar
  shot "$1-menu"
  "$hand" key 53
  sleep 1
  ask openSettings
  shot "$1-motore"
  down "$1-motore-2" 20
  down "$1-motore-3" 20
  # The tabs by their place: the same words are in the pages below.
  for tab in Agente:445 Strumenti:682 Voce:918 Telefoni:1155 Sistema:1392; do
    "$hand" at "${tab#*:}" 195
    tab=${tab%:*}
    sleep 4
    shot "$1-$(tr A-Z a-z <<<"$tab")"
    down "$1-$(tr A-Z a-z <<<"$tab")-2" 20
  done
  ask goHome
  # The reader takes the last «i» for an «l».
  page Conness "$1-connessioni"
  down "$1-connessioni-2" 20
  down "$1-connessioni-3" 20
  ask goHome
}

# The packages page: its row is the one under «Registro attività», since the
# reading of the screen does not always get the word right.
packages() {
  ask openSidebar
  local row
  row=$("$hand" list | awk '/Registro/ { print $2; exit }')
  "$hand" at 141 "$((${row:-229} + 34))"
  sleep 5
  shot pacchetti
  # Homebrew takes its time on a busy virtual Mac.
  sleep 40
  shot pacchetti-app
  "$hand" click "Solo app"
  sleep 3
  shot pacchetti-tutti
}

if [ -n "${ONLY_PACKAGES:-}" ]; then
  packages
  osascript -e 'tell application "System Events" to tell appearance preferences to set dark mode to true'
  sleep 4
  shot pacchetti-scuro
  exit 0
fi

if [ -n "${PAGES:-}" ]; then
  # The bottom of the board, then every page of the menu.
  down plancia-2 20
  "$hand" scroll 900 600 -40
  pages chiaro
  page Processore processore
  ask goHome
  page Memoria memoria
  ask goHome
  page "Scheda grafica" grafica
  ask goHome
  page Disco disco
  ask goHome
  page "Workspace V.3D" stanza
  sleep 5
  shot stanza-dopo
  ask goHome
  page Automazioni automazioni
  ask goHome
  page "Grafo della" grafo
  ask goHome
  page "Storico" storico
  ask goHome
  page "Registro" registro
  ask goHome
  packages
  ask goHome
  page "Scorciatoie da" scorciatoie
  "$hand" key 53
  "$hand" click Consumi
  sleep 4
  shot consumi
  ask goHome
  ask openCraftApps
  shot app-creative
  ask goHome
  ask newProject
  shot nuovo-progetto
  "$hand" key 53
  sleep 2
  osascript -e 'tell application "System Events" to tell appearance preferences to set dark mode to true'
  sleep 4
  ask goHome
  shot scuro-plancia
  pages scuro
  osascript -e 'tell application "System Events" to tell appearance preferences to set dark mode to false'
  sleep 3
fi

screencapture -v -V 330 "$out/uso.mov" &
film=$!
sleep 3
"$hand" click "ricettario Dart"
sleep 10
shot progetto
"$hand" key 53
sleep 2
ask goHome
ask openChat
shot chat-vuota
# The chat starts in Agent, which reads a long prompt before each answer:
# too slow for this small Mac. «Chat» is the first of the three signs.
"$hand" at 607 194
sleep 2
shot chat-modo
sleep 2
"$hand" click "Chiedi, o scrivi"
sleep 2
write "Ho zucchine, uova e pecorino. Cosa cucino stasera? Rispondi in breve." zucchine
shot chat-domanda
"$hand" key 36
for wait in 10 40 60 60 60; do
  sleep $wait
  shot "chat-risposta-$wait"
done
wait $film
ls -la "$out"
