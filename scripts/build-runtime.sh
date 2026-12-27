#!/bin/zsh
# Builds Vendor/lib/libtranscribe.dylib from transcribe.cpp v0.6.0. Usage: build-runtime.sh <transcribe.cpp checkout>
set -euo pipefail
OUT="$(cd "$(dirname "$0")/.." && pwd)/Vendor/lib"; cd "$1"; mkdir -p "$OUT"
# Adds speechfield_block_tokens(), unless it is in already.
grep -q speechfield_block_tokens src/arch/cohere_v2/model.cpp || git apply "$OUT/../transcribe-block-tokens.patch"
uvx --from cmake cmake -B build-app -DCMAKE_BUILD_TYPE=Release -DCMAKE_OSX_DEPLOYMENT_TARGET=14.0 -DCMAKE_OSX_ARCHITECTURES=arm64 \
  -DTRANSCRIBE_BUILD_SHARED=OFF -DTRANSCRIBE_BUILD_TESTS=OFF -DTRANSCRIBE_BUILD_EXAMPLES=OFF -DGGML_NATIVE=OFF \
  -DTRANSCRIBE_METAL=ON -DGGML_METAL_EMBED_LIBRARY=ON
uvx --from cmake cmake --build build-app --target transcribe -j 8
F=(); for a in $(find build-app -name 'libtranscribe.a' -o -name 'libggml*.a'); do F+=(-Wl,-force_load,$a); done
clang++ -dynamiclib -arch arm64 -mmacosx-version-min=14.0 $F -framework Foundation -framework Metal -framework MetalKit \
  -framework Accelerate -lz -install_name @rpath/libtranscribe.dylib -o "$OUT/libtranscribe.dylib"
