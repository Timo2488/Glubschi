#!/bin/zsh
# Baut Glubschi und packt es als ZIP für ein GitHub-Release in dist/
set -euo pipefail
cd "${0:A:h}"

./build.sh
VERSION=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" build/Glubschi.app/Contents/Info.plist)
mkdir -p dist
ZIP="dist/Glubschi-$VERSION.zip"
rm -f "$ZIP"
# ditto behält Signatur und Rechte; ohne Zusatz-Attribute landen keine „._“-Dateien im ZIP
ditto -c -k --norsrc --noextattr --noqtn --keepParent build/Glubschi.app "$ZIP"
echo
echo "Release-Paket: $PWD/$ZIP ($(du -h "$ZIP" | cut -f1))"
echo "SHA-256:       $(shasum -a 256 "$ZIP" | cut -d' ' -f1)"
