## Speechfield 1.0, build 18

Dictation for the Mac that stays in its field. For Apple silicon Macs with macOS 14 or later. Signed with a Developer ID and notarized by Apple.

### New in build 18
- **Sending ends the dictation, also in long conversations.** In a very long chat, Speechfield could miss that your message had been sent with a click. It kept listening, and the next click into the field wrote everything again.
- **Fixed a crash** that could happen when the sound output changed at just the wrong moment, for example while a film was starting. If macOS isn't ready, Speechfield carries on without noise reduction and tries again once things are calm.
- **No more knocking sound** when a dictation ends because you sent the message. The note in the pill stays.

### Good to know
Microsoft Word does not let other apps read its text, so words appear there only once they are final. In a browser's address bar the words appear at once, but without the glow.

Live words, the end mark in a pause and listening for other apps came with [build 17](https://github.com/Archangeloi89/speechfield/releases/tag/v1.0-17).

### Install
Already using Speechfield? It updates itself in a quiet moment, or choose **Check for updates…** in the gear menu.

New here? Download **Speechfield-1.0-18.dmg**, drag Speechfield onto Applications, open it and allow Microphone and Accessibility. Wait for “Ready”, click into a text field and press ⌥ Space.

All features are shown in the [README](https://github.com/Archangeloi89/speechfield#readme).

### Checksums
See **SHA256SUMS.txt** in the assets. The .zip is for the in-app updater.
