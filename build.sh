#!/bin/zsh
# Baut Glubschi.app neben diesem Skript in build/
set -euo pipefail
cd "${0:A:h}"

APP=build/Glubschi.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"

# Universal: läuft auf Apple-Silicon- und Intel-Macs (beide gleichzeitig übersetzen, dann auf beide warten)
pids=()
for arch in arm64 x86_64; do
  swiftc -O -wmo -swift-version 5 -target $arch-apple-macos13 Sources/*.swift -o build/Glubschi-$arch -Xlinker -weak_framework -Xlinker FoundationModels &
  pids+=($!)
done
for pid in $pids; do wait $pid; done
lipo -create build/Glubschi-arm64 build/Glubschi-x86_64 -output "$APP/Contents/MacOS/Glubschi"
rm -f build/Glubschi-arm64 build/Glubschi-x86_64

# App-Icon aus Resources/AppIcon.png (1024×1024)
mkdir -p "$APP/Contents/Resources" build/AppIcon.iconset
for s in 16 32 128 256 512; do
  sips -z $s $s Resources/AppIcon.png --out build/AppIcon.iconset/icon_${s}x${s}.png >/dev/null
  sips -z $((s*2)) $((s*2)) Resources/AppIcon.png --out build/AppIcon.iconset/icon_${s}x${s}@2x.png >/dev/null
done
iconutil -c icns build/AppIcon.iconset -o "$APP/Contents/Resources/AppIcon.icns"
cp train-style.py "$APP/Contents/Resources/train-style.py"   # Stil-Training (Experiment)
cp LICENSE "$APP/Contents/Resources/LICENSE.txt"
rm -rf build/AppIcon.iconset

cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>local.glubschi</string>
  <key>CFBundleName</key><string>Glubschi</string>
  <key>CFBundleExecutable</key><string>Glubschi</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>2.1</string>
  <key>CFBundleVersion</key><string>3</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSHumanReadableCopyright</key><string>© 2026 Timo Heinsohn · MIT-Lizenz</string>
</dict>
</plist>
PLIST

# Modell-Server für „Wörter vorschlagen“ (llama.cpp, nur Apple Silicon) einpacken.
# Ohne: GLUBSCHI_NO_LLAMA=1 ./build.sh
if [[ -z "${GLUBSCHI_NO_LLAMA:-}" ]]; then
  if SERVER=$(./build-llama.sh); then
    mkdir -p "$APP/Contents/Helpers"
    cp "$SERVER" "$APP/Contents/Helpers/llama-server"
    cp Resources/Lizenzen-Drittanbieter.txt "$APP/Contents/Resources/"   # llama.cpp und seine Bausteine
  else
    echo "Hinweis: llama.cpp nicht gebaut – „Wörter vorschlagen“ fehlt in dieser App" >&2
  fi
fi

# Signatur: standardmäßig nur lokal („ad hoc“) – das braucht macOS, damit die App startet.
# Mit eigenem Zertifikat signieren: GLUBSCHI_SIGN_IDENTITY="Name des Zertifikats" ./build.sh
if [[ -n "${GLUBSCHI_SIGN_IDENTITY:-}" ]]; then
  [[ -f "$APP/Contents/Helpers/llama-server" ]] && codesign --force --options runtime --sign "$GLUBSCHI_SIGN_IDENTITY" "$APP/Contents/Helpers/llama-server" >/dev/null 2>&1
  codesign --force --sign "$GLUBSCHI_SIGN_IDENTITY" "$APP" >/dev/null 2>&1
  echo "Signiert mit: $GLUBSCHI_SIGN_IDENTITY"
else
  [[ -f "$APP/Contents/Helpers/llama-server" ]] && codesign --force --sign - "$APP/Contents/Helpers/llama-server" >/dev/null 2>&1
  codesign --force --sign - "$APP" >/dev/null 2>&1
  echo "Signiert: ad hoc"
fi
echo "Fertig: $PWD/$APP"
