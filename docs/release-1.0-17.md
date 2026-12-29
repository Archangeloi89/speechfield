## Speechfield 1.0, build 17

Dictation for the Mac that stays in its field. For Apple silicon Macs with macOS 14 or later. Signed with a Developer ID and notarized by Apple.

### New in build 17
- **Words appear at once.** You see them while you are still in the middle of the sentence, about 0.6 seconds sooner than before, and they correct themselves as the sentence takes shape.
- **A soft glow** marks the words that may still change. You can turn it off in the gear menu.
- **The full stop is there when you pause.** The question mark too. If you go on, it makes way for the rest of the sentence. Whether you press Return or click Send, the message leaves with its mark.
- **No double marks.** If you type a full stop or question mark yourself, Speechfield doesn't add another.
- **Better in browsers.** Search fields that show suggestions, such as the one on YouTube, no longer stop your words from appearing or keep the dictation from ending.
- **Other apps can listen through Speechfield**, if you allow them: an assistant you talk to, for example. Hold ⌥ Space to call such an app, tap it to dictate as always. Without such an app, nothing changes.
- **For developers:** two messages over a local socket, and your Mac app receives words instead of shipping a speech model. See [Use Speechfield in your app](https://github.com/Archangeloi89/speechfield/blob/main/docs/app-access.md).
- **Safer when sound devices change.** Connecting headphones or switching the output could crash Speechfield, or quietly turn off the noise reduction until the next start. Both are fixed.

### Good to know
Build 16 was withdrawn a few minutes after it came out, because it could freeze when the sound device changed. Build 17 has everything from it, without that fault.

Microsoft Word does not let other apps read its text, so words appear there only once they are final. In a browser's address bar the words appear at once, but without the glow.

### Install
Already using Speechfield? It updates itself in a quiet moment, or choose **Check for updates…** in the gear menu.

New here? Download **Speechfield-1.0-17.dmg**, drag Speechfield onto Applications, open it and allow Microphone and Accessibility. Wait for “Ready”, click into a text field and press ⌥ Space.

All features are shown in the [README](https://github.com/Archangeloi89/speechfield#readme).

### Checksums
See **SHA256SUMS.txt** in the assets. The .zip is for the in-app updater.
