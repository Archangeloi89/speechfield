#!/bin/zsh
# The updater's files: the app, its details, and the checksums. Usage: pack-update.sh <app> <folder>
set -euo pipefail
A=$1; R=$2; P=$A/Contents/Info.plist; get() { plutil -extract $1 raw $P }
V=$(get CFBundleShortVersionString); N=$(get CFBundleVersion)
ditto -c -k --keepParent $A $R/Speechfield-$V-$N.zip
printf '{ "version": "%s", "build": "%s", "minimumSystemVersion": "%s" }\n' $V $N $(get LSMinimumSystemVersion) > $R/speechfield-update.json
cd $R; rm -f SHA256SUMS.txt; shasum -a 256 *(.) > SHA256SUMS.txt
