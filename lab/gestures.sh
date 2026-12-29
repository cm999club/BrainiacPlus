#!/bin/bash
# The gestures of the new bar, on a throwaway Mac of GitHub Actions.
mkdir -p out; bad=0; k=0
swiftc -O tool/mac_preview/hand.swift -o hand && swiftc -O lab/mouse.swift -o mouse || exit 1
sw_vers | tee out/log.txt; uname -m
say() { echo "$*" | tee -a out/log.txt; }
want() { if [ "$1" = 1 ]; then say "OK   $2"; else say "FAIL $2"; bad=$((bad+1)); fi; }
shot() { k=$((k+1)); perl -e 'alarm 20; exec @ARGV' screencapture -x "out/$(printf %02d $k)-$1.png"; }
near() { local d=$(( $1 - $2 )); [ ${d#-} -le ${3:-12} ] && echo 1 || echo 0; }
win() { read -r X Y WI HE < <(./mouse window); }
ax() { osascript -e "tell application \"System Events\" to tell process \"$P\" to $1" 2>&1; }
lights() { for s in AXCloseButton AXMinimizeButton AXFullScreenButton; do echo "$s $(ax "get {position, size} of (first button of window 1 whose subrole is \"$s\")" | tr -d ' ')"; done; }
./hand widen
d=com.cm999club.brainiacPlus
defaults write $d flutter.setup_completed -bool true
defaults write $d flutter.app_language -string it
app=build/macos/Build/Products/Release/brainiac_plus.app
open "$app"; P=brainiac_plus
for i in $(seq 40); do sleep 3; win; [ "$WI" -gt 300 ] && break; done; sleep 12
ax 'set frontmost to true'; sleep 2; ax 'set position of window 1 to {120, 90}'; ax 'set size of window 1 to {1280, 800}'; sleep 2
win; say "window $X,$Y ${WI}x$HE"; shot start
say "lights:"; lights | tee -a out/log.txt
read -r rx ry < <(lights | sed -n '1s/.* //p' | tr ',' ' '); read -r gx gy < <(lights | sed -n '3s/.* //p' | tr ',' ' '); read -r yx yy < <(lights | sed -n '2s/.* //p' | tr ',' ' ')
want "$( [ $((rx-X)) -ge 12 ] && [ $((gx-X)) -le 100 ] && echo 1 || echo 0)" "the lights are inside the column (red at $((rx-X)),$((ry-Y)); green at $((gx-X)),$((gy-Y)))"
ex=$((X+260)); ey=$((Y+40))

./mouse drag $ex $ey $((ex+140)) $((ey+70)); sleep 1; X0=$X; Y0=$Y; win; say "after the drag $X,$Y ${WI}x$HE"; shot dragged
want "$( [ "$(near $((X-X0)) 140 25)" = 1 ] && [ "$(near $((Y-Y0)) 70 25)" = 1 ] && echo 1 || echo 0)" "drag beside the Isola moves the window ($((X-X0)),$((Y-Y0)))"
say "lights after the drag:"; lights | tee -a out/log.txt

W0=$WI; H0=$HE; ./mouse double $((X+260)) $((Y+40)); sleep 3; win; say "double click $X,$Y ${WI}x$HE"; shot doubled
want "$([ $((WI*HE)) -gt $((W0*H0+50000)) ] && echo 1 || echo 0)" "a double click makes it large"
say "lights when large:"; lights | tee -a out/log.txt
./mouse double $((X+260)) $((Y+40)); sleep 3; win; say "again $X,$Y ${WI}x$HE"; want "$(near $WI $W0 20)" "a double click brings it back"

read -r gx gy < <(lights | sed -n '3s/.* //p' | tr ',' ' ')
./mouse move $((gx+7)) $((gy+7)); sleep 3; shot green-hover; ./mouse all > out/windows-green.txt
./mouse move $((X+600)) $((Y+500)); sleep 1

./mouse click $((X+108+(WI-108)/2)) $((Y+40)); sleep 2; shot isola; lights > out/lights-isola.txt; ./mouse esc; sleep 1
ax 'set size of window 1 to {800, 600}'; sleep 2; win; say "smallest $X,$Y ${WI}x$HE"; shot smallest; lights | tee -a out/log.txt
ax 'set size of window 1 to {1280, 800}'; sleep 2; win

defaults write -g AppleActionOnDoubleClick -string Minimize; sleep 1
./mouse double $((X+260)) $((Y+40)); sleep 3; m=$(ax 'get value of attribute "AXMinimized" of window 1'); say "double click set to minimize: $m"
want "$([ "$m" = true ] && echo 1 || echo 0)" "the double click follows the choice made in System Settings"
ax 'set value of attribute "AXMinimized" of window 1 to false'; sleep 2; defaults delete -g AppleActionOnDoubleClick
win; read -r yx yy < <(lights | sed -n '2s/.* //p' | tr ',' ' ')
./mouse click $((yx+7)) $((yy+7)); sleep 3; m=$(ax 'get value of attribute "AXMinimized" of window 1'); want "$([ "$m" = true ] && echo 1 || echo 0)" "yellow minimizes"
ax 'set value of attribute "AXMinimized" of window 1 to false'; sleep 3; shot back; say "lights after the Dock:"; lights | tee -a out/log.txt

read -r gx gy < <(lights | sed -n '3s/.* //p' | tr ',' ' ')
./mouse click $((gx+7)) $((gy+7)); sleep 5; f=$(ax 'get value of attribute "AXFullScreen" of window 1'); shot fullscreen; want "$([ "$f" = true ] && echo 1 || echo 0)" "green fills the screen"
ax 'set value of attribute "AXFullScreen" of window 1 to false'; sleep 5; win; shot after-fullscreen; say "lights after the full screen:"; lights | tee -a out/log.txt

read -r rx ry < <(lights | sed -n '1s/.* //p' | tr ',' ' ')
./mouse click $((rx+7)) $((ry+7)); sleep 5; shot closed; pgrep -l brainiac_plus && say "after red: still running" || say "after red: gone"
pkill -f brainiac_plus.app; ls ~/Library/Logs/DiagnosticReports 2>/dev/null | grep -i brainiac && bad=$((bad+1))
[ $bad = 0 ] || { echo "::error::$bad gestures failed"; exit 1; }
