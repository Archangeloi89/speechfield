#!/bin/zsh
# Packs dist/Speechfield.app into dist/Speechfield.dmg for another Mac (Apple silicon, macOS 14 or newer).
set -euo pipefail
cd "$(dirname "$0")/.."; T=$(mktemp -d)
cp -cR dist/Speechfield.app $T/; ln -s /Applications $T/Applications
rm -f dist/Speechfield.dmg; hdiutil create -quiet -volname Speechfield -srcfolder $T -fs APFS -format ULFO dist/Speechfield.dmg; rm -rf $T
codesign --timestamp -s "Developer ID Application: Jiri Rose (CT4CF9Z423)" dist/Speechfield.dmg
