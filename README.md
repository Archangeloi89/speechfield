# Speechfield

Dictation for the Mac that writes into the text field where you started, even while you look something up elsewhere. Everything is recognized on your Mac, in German, English and a mix of both.

- **Start and stop** with ⌥ Space, a mouse button or a key on a remote. A thin frame shows the field that receives the text.
- **Two models:** the GPU for the best accuracy, the Neural Engine for speed and low power.
- **Names and jargon** are learned from your corrections and shared between your Macs through iCloud Drive.
- **Only allowed speakers** leaves out everyone else in the room.
- **Recordings** become text with speaker names and times.

Needs an Apple silicon Mac with macOS 14 or newer.

## Privacy

Audio, text and voice profiles stay on your Mac. The vocabulary goes to your own iCloud Drive if you use it. The only connection the app makes itself is the update check: once a day it asks GitHub for the latest release and downloads it if there is one. Turn it off in the gear menu under **Update automatically**. An update is installed only if its checksum, signature and Apple's notarization are valid.

## Building

`scripts/build-runtime.sh` builds the speech runtime, `scripts/build-app.sh` the app. The models are not in this repository; [THIRD-PARTY.md](THIRD-PARTY.md) lists where they come from. `scripts/release.sh` makes a release.

## License

Free to use, also at work. The source is available, but it is not open source: see [LICENSE](LICENSE). Third-party parts keep [their own licenses](THIRD-PARTY.md).

© 2026 Jiri Arion Rose
