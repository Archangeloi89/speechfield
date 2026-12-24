#!/bin/zsh
# Packs dist/Sprechfeld.app into dist/Sprechfeld.dmg for another Mac (Apple silicon, macOS 14 or newer).
set -euo pipefail
cd "$(dirname "$0")/.."; T=$(mktemp -d)
cp -cR dist/Sprechfeld.app $T/; ln -s /Applications $T/Applications
rm -f dist/Sprechfeld.dmg; hdiutil create -quiet -volname Sprechfeld -srcfolder $T -fs APFS -format ULFO dist/Sprechfeld.dmg; rm -rf $T
codesign --timestamp -s "Developer ID Application: Jiri Rose (CT4CF9Z423)" dist/Sprechfeld.dmg
