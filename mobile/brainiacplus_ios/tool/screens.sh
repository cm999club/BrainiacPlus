#!/usr/bin/env bash
# Fotografa le schermate dell'app nel Simulatore, con le risposte di esempio
# delle fixture al posto di un computer. Solo su un Mac con Xcode.
#
#   tool/screens.sh <BrainiacPlus.app (Debug, simulatore)> <cartella>
#
# Con ONLY=<espressione> solo le foto col nome che le somiglia.
set -euo pipefail

app="$1"
out="$2"
bundle="com.cm999club.brainiacplus"
fixtures="Tests/BrainiacLinkTests/Fixtures"
mkdir -p "$out"

# Le risposte di un computer d'esempio, metodo per metodo; la galleria di
# «Nuovo progetto» è la fixture, che è quella vera.
answers="$(jq -c --slurpfile recipes "$fixtures/session_project_recipes.json" \
  '. + {"project.recipes": $recipes[0].message.result}' tool/demo.json)"

# Il primo simulatore disponibile il cui nome comincia così.
udid_of() {
  xcrun simctl list devices available --json |
    jq -r --arg name "$1" '[.devices[][] | select(.name | startswith($name))][0].udid // empty'
}

# shoot <udid> <file> <sezione> [pagina] [landscape]
# Senza risposte ($answers vuoto) l'app è ancora da collegare a un computer.
# $settle: quanti secondi aspettare prima della foto.
shoot() {
  local udid="$1" file="$out/$2.png" section="$3" page="${4:-}" side="${5:-}"
  if [ -n "${ONLY:-}" ] && ! [[ "$2" =~ $ONLY ]]; then return; fi
  if [ "$ready" != "$udid" ]; then prepare "$udid"; fi
  xcrun simctl terminate "$udid" "$bundle" 2>/dev/null || true
  export SIMCTL_CHILD_BRAINIAC_DEMO="$answers"
  export SIMCTL_CHILD_BRAINIAC_DEMO_SECTION="$section"
  if [ -n "$page" ]; then
    export SIMCTL_CHILD_BRAINIAC_DEMO_ROUTE="$page"
  else
    unset SIMCTL_CHILD_BRAINIAC_DEMO_ROUTE
  fi
  if [ -n "$side" ]; then
    export SIMCTL_CHILD_BRAINIAC_DEMO_LANDSCAPE=1
  else
    unset SIMCTL_CHILD_BRAINIAC_DEMO_LANDSCAPE
  fi
  local pid
  pid="$(xcrun simctl launch "$udid" "$bundle" | awk '{ print $NF }')"
  sleep "${settle:-5}"
  # Nel simulatore l'app è un processo del Mac: se non c'è più si è chiusa da
  # sola, e la foto mostrerebbe la schermata Home senza dirlo a nessuno.
  if ! kill -0 "$pid" 2>/dev/null; then
    closed+=("$2")
    return
  fi
  xcrun simctl io "$udid" screenshot "$file"
  # Lo schermo si fotografa sempre in verticale: si raddrizza il file.
  if [ -n "$side" ]; then sips -r 270 "$file" >/dev/null; fi
}

prepare() {
  xcrun simctl bootstatus "$1" -b
  xcrun simctl install "$1" "$app"
  # Il primo avvio dopo l'accensione è lento: senza questo la prima foto può
  # venire nera.
  xcrun simctl launch "$1" "$bundle"
  sleep 20
  ready="$1"
}

# Quello che la pagina di un'app creativa ha detto finché era aperta.
said() {
  if [ "$ready" != "$1" ]; then return 0; fi
  local notes
  notes="$(xcrun simctl get_app_container "$1" "$bundle" data)/Documents/app-creativa.txt"
  if [ -f "$notes" ]; then cp "$notes" "$out/$2.txt" && cat "$notes" && rm "$notes"; fi
}

ipad="$(udid_of 'iPad Pro 13-inch')"
iphone="$(udid_of 'iPhone 1')"
if [ -z "$ipad" ] || [ -z "$iphone" ]; then
  echo "error: manca un simulatore iPad Pro o iPhone" >&2
  xcrun simctl list devices available >&2
  exit 1
fi

linked="$answers"
ready=""
closed=()

shoot "$ipad" ipad-01-plancia dashboard "" landscape
shoot "$ipad" ipad-02-progetti projects "" landscape
shoot "$ipad" ipad-03-nuovo-progetto projects new landscape
shoot "$ipad" ipad-04-idea projects idea landscape
shoot "$ipad" ipad-05-progetto projects project landscape
shoot "$ipad" ipad-06-file projects files landscape
shoot "$ipad" ipad-07-lavoro projects thread landscape
shoot "$ipad" ipad-08-chat chat "" landscape
shoot "$ipad" ipad-09-chat-aperta chat chat landscape
shoot "$ipad" ipad-10-chat-ipad chat tablet-chat landscape
shoot "$ipad" ipad-11-agenti agents "" landscape
shoot "$ipad" ipad-12-automazioni automations "" landscape
shoot "$ipad" ipad-13-modelli models "" landscape
shoot "$ipad" ipad-14-macchina machine "" landscape
shoot "$ipad" ipad-15-voce voice "" landscape
shoot "$ipad" ipad-20-plancia-verticale dashboard
shoot "$ipad" ipad-21-anteprima-verticale projects file
shoot "$ipad" ipad-22-identita-verticale projects identity
shoot "$ipad" ipad-23-skill-verticale projects skills
shoot "$ipad" ipad-24-nuova-attivita-verticale automations new-automation
shoot "$ipad" ipad-25-modelli-verticale models
shoot "$ipad" ipad-26-computer-verticale dashboard link
answers=""
shoot "$ipad" ipad-30-da-collegare dashboard "" landscape
shoot "$ipad" ipad-31-collegamento dashboard link
shoot "$ipad" ipad-32-modelli-dentro models
shoot "$ipad" ipad-33-progetto-dentro projects tablet-project landscape
shoot "$ipad" ipad-34-file-dentro projects tablet-project-file landscape
shoot "$ipad" ipad-35-lavoro-dentro projects tablet-project-chat landscape
shoot "$ipad" ipad-40-app-creative apps "" landscape
# Una pagina che perde la grafica: l'app lo dice e propone di riaprirla.
export SIMCTL_CHILD_BRAINIAC_DEMO_CRAFT=lost
settle=60 shoot "$ipad" ipad-41-grafica-persa apps
said "$ipad" ipad-41-grafica-persa
# La prova vera: scarica PhotoCraft, lo serve in loopback e lo apre. Nei Mac
# di GitHub il programma che presta la grafica al simulatore finisce la
# memoria al primo disegno e porta giù l'app: restano le parole della pagina.
export SIMCTL_CHILD_BRAINIAC_DEMO_CRAFT=1
settle=60 shoot "$ipad" ipad-42-photocraft apps
said "$ipad" ipad-42-photocraft
unset SIMCTL_CHILD_BRAINIAC_DEMO_CRAFT
answers="$linked"

shoot "$iphone" iphone-01-plancia dashboard
shoot "$iphone" iphone-02-progetti projects
shoot "$iphone" iphone-03-nuovo-progetto projects new
shoot "$iphone" iphone-04-idea projects idea
shoot "$iphone" iphone-05-progetto projects project
shoot "$iphone" iphone-06-chat chat
shoot "$iphone" iphone-07-chat-aperta chat chat
shoot "$iphone" iphone-08-modelli models
shoot "$iphone" iphone-09-voce voice
shoot "$iphone" iphone-10-agenti agents
shoot "$iphone" iphone-11-macchina machine
answers=""
shoot "$iphone" iphone-20-da-collegare dashboard

# Un'app che si chiude da sola è un difetto, salvo quando è caduta la grafica
# del simulatore, che su un iPad vero non c'è. Lo dice il rapporto del Mac,
# che arriva anche due minuti dopo.
if [ "${#closed[@]}" -gt 0 ]; then
  echo "si è chiusa da sola in: ${closed[*]}"
  mkdir -p "$HOME/Library/Logs/DiagnosticReports"
  for _ in $(seq 1 18); do
    find "$HOME/Library/Logs/DiagnosticReports" -name 'BrainiacPlus*.ips' -exec cp {} "$out" \;
    reports="$(find "$out" -name 'BrainiacPlus*.ips' | wc -l)"
    if [ "$reports" -ge "${#closed[@]}" ]; then break; fi
    sleep 10
  done
  ours="$(find "$out" -name 'BrainiacPlus*.ips' ! -exec grep -q 'Connection to SimMetalHost' {} \; -print)"
  if [ "$reports" -lt "${#closed[@]}" ] || [ -n "$ours" ]; then
    echo "error: l'app si è chiusa per un difetto suo: guarda i rapporti .ips" >&2
    exit 1
  fi
fi
ls -la "$out"
