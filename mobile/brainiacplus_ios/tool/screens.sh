#!/usr/bin/env bash
# Fotografa le schermate dell'app nel Simulatore, con le risposte di esempio
# delle fixture al posto di un computer. Solo su un Mac con Xcode.
#
#   tool/screens.sh <BrainiacPlus.app (Debug, simulatore)> <cartella>
set -euo pipefail

app="$1"
out="$2"
bundle="com.cm999club.brainiacplus"
fixtures="Tests/BrainiacLinkTests/Fixtures"
mkdir -p "$out"

demo="$(jq -cn \
  --slurpfile models "$fixtures/session_models_get.json" \
  --slurpfile status "$fixtures/session_status.json" \
  --slurpfile projects "$fixtures/session_projects_list.json" \
  --slurpfile recipes "$fixtures/session_project_recipes.json" \
  '{models: $models[0].message.result, status: $status[0].message.result, projects: $projects[0].message.result, recipes: $recipes[0].message.result}')"
# «Nuovo progetto» aperto: la galleria, e le due domande per un reel.
demo_new="$(jq -c '. + {new: true}' <<<"$demo")"
demo_idea="$(jq -c '. + {new: true, outcome: "reel"}' <<<"$demo")"
answers="$demo"

# Il primo simulatore disponibile il cui nome comincia così.
udid_of() {
  xcrun simctl list devices available --json |
    jq -r --arg name "$1" '[.devices[][] | select(.name | startswith($name))][0].udid // empty'
}

# shoot <udid> <file> <sezione> [landscape]
shoot() {
  local udid="$1" file="$out/$2.png" section="$3" side="${4:-}"
  xcrun simctl terminate "$udid" "$bundle" 2>/dev/null || true
  export SIMCTL_CHILD_BRAINIAC_DEMO="$answers"
  export SIMCTL_CHILD_BRAINIAC_DEMO_SECTION="$section"
  if [ -n "$side" ]; then
    export SIMCTL_CHILD_BRAINIAC_DEMO_LANDSCAPE=1
  else
    unset SIMCTL_CHILD_BRAINIAC_DEMO_LANDSCAPE
  fi
  xcrun simctl launch "$udid" "$bundle"
  sleep 6
  xcrun simctl io "$udid" screenshot "$file"
  # Lo schermo si fotografa sempre in verticale: si raddrizza il file.
  if [ -n "$side" ]; then sips -r 270 "$file" >/dev/null; fi
}

prepare() {
  xcrun simctl bootstatus "$1" -b
  xcrun simctl install "$1" "$app"
}

ipad="$(udid_of 'iPad Pro 13-inch')"
iphone="$(udid_of 'iPhone 1')"
if [ -z "$ipad" ] || [ -z "$iphone" ]; then
  echo "error: manca un simulatore iPad Pro o iPhone" >&2
  xcrun simctl list devices available >&2
  exit 1
fi

prepare "$ipad"
shoot "$ipad" ipad-modelli-verticale models
shoot "$ipad" ipad-voce-verticale voice
shoot "$ipad" ipad-computer-verticale computer
shoot "$ipad" ipad-dentro-verticale tablet
export SIMCTL_CHILD_BRAINIAC_DEMO_CHAT=1
shoot "$ipad" ipad-dentro-chat tablet landscape
unset SIMCTL_CHILD_BRAINIAC_DEMO_CHAT
shoot "$ipad" ipad-modelli-orizzontale models landscape
shoot "$ipad" ipad-computer-orizzontale computer landscape
answers="$demo_new"
shoot "$ipad" ipad-nuovo-progetto computer
answers="$demo"

prepare "$iphone"
shoot "$iphone" iphone-modelli models
shoot "$iphone" iphone-computer computer
answers="$demo_new"
shoot "$iphone" iphone-nuovo-progetto computer
answers="$demo_idea"
shoot "$iphone" iphone-nuovo-progetto-domande computer
ls -la "$out"
