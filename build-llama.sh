#!/bin/zsh
# Baut den Modell-Server von llama.cpp (MIT-Lizenz) für „Wörter vorschlagen“.
# Ergebnis: .llama/llama-server-<Version> – eine einzelne Datei ohne Fremd-Bibliotheken,
# die build.sh nach Glubschi.app/Contents/Helpers/ kopiert. Wird nur einmal gebaut und dann wiederverwendet.
# Braucht: cmake (brew install cmake) und die Xcode-Befehlszeilenwerkzeuge.
set -euo pipefail
cd "${0:A:h}"

# Neue Version? Dann auch Resources/Lizenzen-Drittanbieter.txt erneuern (Texte aus .llama/build/license.cpp)
VERSION=v1.2.0
OUT=.llama/llama-server-$VERSION
[[ -x "$OUT" ]] && { echo "$OUT"; exit 0; }

command -v cmake >/dev/null || { echo "cmake fehlt: brew install cmake" >&2; exit 1; }
mkdir -p .llama
SRC=.llama/llama.cpp-${VERSION#v}
if [[ ! -d "$SRC" ]]; then
  curl -sSL "https://github.com/ggml-org/llama.cpp/archive/refs/tags/$VERSION.tar.gz" -o .llama/src.tar.gz
  tar -xzf .llama/src.tar.gz -C .llama
  rm .llama/src.tar.gz
fi

# Nur Apple Silicon (Metal). Statisch gebaut, Metal-Shader eingebettet, kein curl/SSL: Der Server lädt nichts nach.
# file-prefix-map: keine Pfade dieses Macs (mit Benutzernamen) in der fertigen Datei.
MAP="-ffile-prefix-map=$PWD/="
cmake -S "$SRC" -B .llama/build -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_C_FLAGS="$MAP" -DCMAKE_CXX_FLAGS="$MAP" -DCMAKE_OBJC_FLAGS="$MAP" -DCMAKE_ASM_FLAGS="$MAP" \
  -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_OSX_DEPLOYMENT_TARGET=13.3 \
  -DBUILD_SHARED_LIBS=OFF -DGGML_NATIVE=OFF -DGGML_METAL=ON -DGGML_METAL_EMBED_LIBRARY=ON \
  -DLLAMA_CURL=OFF -DLLAMA_OPENSSL=OFF -DLLAMA_BUILD_TESTS=OFF -DLLAMA_BUILD_EXAMPLES=OFF \
  -DLLAMA_BUILD_SERVER=ON -DLLAMA_BUILD_TOOLS=ON >/dev/null
cmake --build .llama/build --target llama-server -j "$(sysctl -n hw.ncpu)" >/dev/null
cp .llama/build/bin/llama-server "$OUT"
strip -x "$OUT"
echo "$OUT"
