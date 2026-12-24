#!/bin/zsh
# Builds dist/Speechfield.app. Models are cloned (no extra disk space) from $MODELS.
set -euo pipefail
cd "$(dirname "$0")/.."; MODELS="${MODELS:-$HOME/Code/dictation-build/models}"
ID="Developer ID Application: Jiri Rose (CT4CF9Z423)"
# "quick" compiles only what changed, for design work.
if [[ "${1:-}" == quick ]]; then export QUICK=1; B=.build/quick; else B=.build; fi
swift build -c release --scratch-path $B
A=dist/Speechfield.app; C=$A/Contents; rm -rf $A; mkdir -p $C/MacOS $C/Frameworks $C/Resources
# The updater reuses the installed models as long as this fingerprint stays the same.
FP=$(cd $MODELS && find -L cohere-transcribe-2.0-Q4_K_M.gguf nano/q8 voices -type f ! -name .DS_Store -print0 | sort -z | xargs -0 shasum -a 256 | shasum -a 256 | cut -c1-16)
cp $B/release/Sprechfeld $C/MacOS/Speechfield; cp Vendor/lib/libtranscribe.dylib $C/Frameworks/; cp Resources/Info.plist $C/
plutil -replace SFModels -string $FP $C/Info.plist; [[ -z "${BUILD:-}" ]] || plutil -replace CFBundleVersion -string $BUILD $C/Info.plist
install_name_tool -delete_rpath "$PWD/Vendor/lib" $C/MacOS/Speechfield
cp -R $B/release/*.bundle $C/Resources/ 2>/dev/null || true
mkdir $C/Resources/Licenses; cp LICENSE* THIRD-PARTY.md Vendor/LICENSE-* Vendor/NOTICE-* Vendor/THIRD-PARTY-* $C/Resources/Licenses/
cp -cR $MODELS/nano/q8 $C/Resources/nano; cp -cR $MODELS/voices $C/Resources/voices; cp -c $MODELS/cohere-transcribe-2.0-Q4_K_M.gguf $C/Resources/
T=$(mktemp -d); mkdir $T/i.iconset; $B/release/Sprechfeld --icon $T/i.iconset; iconutil -c icns -o $C/Resources/Speechfield.icns $T/i.iconset; rm -rf $T
codesign --force --options runtime --timestamp -s "$ID" $C/Frameworks/libtranscribe.dylib
codesign --force --options runtime --timestamp --entitlements Resources/entitlements.plist -s "$ID" $A
codesign --verify --deep --strict $A && du -sh $A
