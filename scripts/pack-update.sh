#!/bin/zsh
# The updater's files: the app without its models, its details, and the checksums. Usage: pack-update.sh <app> <folder>
set -euo pipefail
A=$1; R=$2; P=$A/Contents/Info.plist; get() { plutil -extract $1 raw $P }
V=$(get CFBundleShortVersionString); N=$(get CFBundleVersion); T=$(mktemp -d "$R/.pack.XXXX")
M=(cohere-transcribe-2.0-Q4_K_M.gguf nano voices)
cp -cR $A $T/Speechfield.app
if [[ -n "${MODELS_TOO:-}" ]]; then mkdir $T/m; for m in $M; do cp -cR $A/Contents/Resources/$m $T/m/; done; ditto -c -k $T/m $R/Speechfield-models-$(get SFModels).zip; fi
for m in $M; do rm -rf $T/Speechfield.app/Contents/Resources/$m; done
ditto -c -k --keepParent $T/Speechfield.app $R/Speechfield-$V-$N.zip; rm -rf $T
printf '{ "version": "%s", "build": "%s", "minimumSystemVersion": "%s", "models": "%s" }\n' $V $N $(get LSMinimumSystemVersion) $(get SFModels) > $R/speechfield-update.json
cd $R; rm -f SHA256SUMS.txt; shasum -a 256 *(.) > SHA256SUMS.txt
