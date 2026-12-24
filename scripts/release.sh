#!/bin/zsh
# Makes a release in dist/release: notarized disk image for people, small zip for the in-app updater.
#   scripts/release.sh            builds, notarizes, checks
#   scripts/release.sh publish    puts exactly those files on GitHub (tag v<version>-<build>)
# Raise CFBundleVersion in Resources/Info.plist first. The models only go along when they changed: MODELS_TOO=1.
set -euo pipefail
cd "$(dirname "$0")/.."
V=$(plutil -extract CFBundleShortVersionString raw Resources/Info.plist); N=$(plutil -extract CFBundleVersion raw Resources/Info.plist)
A=dist/Speechfield.app; R=dist/release; Z=Speechfield-$V-$N.zip; D=Speechfield-$V-$N.dmg
if [[ "${1:-}" == publish ]]; then
  [[ -z "$(git status --porcelain)" ]] || { echo "Commit first."; exit 1; }
  (cd $R && shasum -a 256 -c SHA256SUMS.txt); [[ -f $R/$Z ]] && xcrun stapler validate $R/$D
  git push origin HEAD; gh release create v$V-$N $R/* --target $(git rev-parse HEAD) --title "Speechfield $V, build $N" --notes-file "${NOTES:?file with the release notes}"
  exit
fi
notarize() { xcrun notarytool submit "$1" --keychain-profile "${NOTARY:-lesspull}" --wait | tee dist/notary.log; grep -q "status: Accepted" dist/notary.log; }
rm -rf $R; mkdir -p $R
scripts/build-app.sh
T=$(mktemp -d); ditto -c -k --keepParent $A $T/app.zip; notarize $T/app.zip; rm -rf $T
xcrun stapler staple $A; spctl --assess --type execute -v $A
scripts/build-dmg.sh; notarize dist/Speechfield.dmg; xcrun stapler staple dist/Speechfield.dmg; mv dist/Speechfield.dmg $R/$D
scripts/pack-update.sh $A $R
(cd $R; echo; cat SHA256SUMS.txt; ls -lh)
