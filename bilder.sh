#!/bin/zsh
# Zeichnet die Bilder in Bilder/ neu: Header, Looks, Blasen und Einstellungen.
# Vorher ./build.sh. Die Einstellungen kommen aus der installierten App, weil nur sie die Freigabe
# unter Bedienungshilfen hat (sonst steht im Bild ein Hinweis). Benutzt eine eigene, leere Einstellungs-Ablage.
set -euo pipefail
cd "${0:A:h}"
SUITE=glubschi.bilder
defaults delete $SUITE 2>/dev/null || true
mkdir -p Bilder

GLUBSCHI_PREFS_SUITE=$SUITE GLUBSCHI_PRESS="$PWD/Bilder" build/Glubschi.app/Contents/MacOS/Glubschi

defaults write $SUITE followCaret -bool true
defaults write $SUITE spellCheck -bool true
tab=0
for name in aussehen verhalten schreiben vorschlaege system; do
  [[ $name == vorschlaege ]] && defaults write $SUITE complete -bool true || defaults write $SUITE complete -bool false
  open -n -W --env GLUBSCHI_PREFS_SUITE=$SUITE --env GLUBSCHI_SETTINGS_SNAPSHOT="$PWD/Bilder/einstellungen-$name.png" \
    --env GLUBSCHI_SETTINGS_TAB=$tab /Applications/Glubschi.app --args -AppleInterfaceStyle Dark
  tab=$((tab + 1))
done
defaults delete $SUITE 2>/dev/null || true
