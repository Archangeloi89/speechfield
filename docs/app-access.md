# Use Speechfield in your app

Your Mac app can let Speechfield do the listening. You ask, the user speaks, and you receive the words while they are being said, with punctuation, in 14 languages. No speech model to ship, no microphone permission to ask for, no cloud. The words come with the user's own vocabulary, allowed voices and noise reduction.

It is there for every app, since build 17. Without such an app, nothing about Speechfield changes.

**What the user sees.** The first time, Speechfield asks whether your app may listen. The answer can be changed in the gear menu at any time. While you listen, the pill shows "Listening for" and your app's name, and its button ends it. The user's own dictation always comes first. Your app receives words, never sound, and nothing of it goes into Speechfield's history.

## Quick start

Two messages are enough: `{"do":"listen"}` to begin, `{"do":"stop"}` to end. This is all the code it takes:

```swift
import Foundation

final class Listener: @unchecked Sendable {
    /// Final words, to be appended as they are, and the guess for what follows them.
    var onWords: (String, String) -> Void = { _, _ in }
    var onState: (String, String?) -> Void = { _, _ in }
    private var fd: Int32 = -1

    /// False when Speechfield is not running, or older than build 17.
    func connect() -> Bool {
        let path = NSHomeDirectory() + "/Library/Application Support/Speechfield/listen.socket"
        fd = socket(AF_UNIX, SOCK_STREAM, 0)
        var on: Int32 = 1, a = sockaddr_un()
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        a.sun_family = sa_family_t(AF_UNIX)
        guard path.utf8.count < MemoryLayout.size(ofValue: a.sun_path) else { return false }
        withUnsafeMutableBytes(of: &a.sun_path) { $0.copyBytes(from: path.utf8) }
        let ok = withUnsafePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
            Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }
        guard ok == 0 else { close(fd); return false }
        Thread.detachNewThread { [self] in read() }
        return true
    }
    /// "listen", "stop", "wait" or "rest"
    func send(_ what: String) { let m = Array("{\"do\":\"\(what)\"}\n".utf8); _ = write(fd, m, m.count) }

    private func read() {
        var rest = Data(), part = [UInt8](repeating: 0, count: 4096)
        while case let n = Darwin.read(fd, &part, part.count), n > 0 {
            rest += part[0..<n]
            while let end = rest.firstIndex(of: 10) {
                let line = rest[rest.startIndex..<end]; rest = Data(rest[(end + 1)...])
                guard let m = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { continue }
                DispatchQueue.main.async { [self] in
                    if let w = m["words"] as? String { onWords(w, m["provisional"] as? String ?? "") }
                    if let s = m["state"] as? String { onState(s, m["reason"] as? String) }
                    if let e = m["error"] as? String { onState("error", e) }
                }
            }
        }
        close(fd)
        DispatchQueue.main.async { [self] in onState("disconnected", nil) }
    }
}
```

```swift
let speech = Listener()
var text = ""
speech.onWords = { words, guess in text += words; show(text + (words.isEmpty && text.isEmpty ? "" : " ") + guess) }
speech.onState = { state, reason in print(state, reason ?? "") }
if speech.connect() { speech.send("listen") }      // later: speech.send("stop")
```

Not connected? Look for the app with `NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.jirirose.sprechfeld")`. If it is missing, send people to [speechfield.app](https://speechfield.app). If it is there, open it and try again after a few seconds.

**Shipping it together.** Any app may connect. You may also pass on the unmodified Speechfield free of charge. Including it in something you sell needs written permission: see the [license](../LICENSE-APP.txt).

## Who may ask

An app bundle signed with a Developer ID and the hardened runtime. These entitlements must not be set: `get-task-allow`, `cs.allow-dyld-environment-variables`, `cs.disable-library-validation`, `cs.disable-executable-page-protection`. The main program of the app has to connect itself, not a helper or a script. Anything else gets an `error` and is disconnected.

This way the name in the question to the user is the true one, and no other program can hide behind an app that was allowed.

- **While developing**, Xcode adds `get-task-allow` to its builds. Sign with your Developer ID and set `CODE_SIGN_INJECT_BASE_ENTITLEMENTS` to `NO`, or connect from an exported build. Notarization is not needed for this.
- **Apps in the App Sandbox** cannot reach the socket.

## Connection

A Unix stream socket: `~/Library/Application Support/Speechfield/listen.socket`. One line of JSON per message, UTF-8, ending in a line feed. No socket, or no answer to the connection, means Speechfield is not running or is older than this feature.

Keep the connection open while listening. Closing it ends the listening. Ignore fields and messages you don't know.

### To Speechfield

| Message | Meaning |
|---|---|
| `{"do":"listen"}` | Start listening. |
| `{"do":"stop"}` | Stop. The last words are still delivered, then `ended`. |
| `{"do":"wait"}` | Wait to be called with the shortcut, see below. |
| `{"do":"rest"}` | No longer wait. Has no answer. |

### From Speechfield

| Message | Meaning |
|---|---|
| `{"state":"asking"}` | The user is being asked for permission. This can take as long as they like. |
| `{"state":"listening"}` | The microphone is on. |
| `{"words":" open","provisional":"the project."}` | `words` are final: append them exactly as they come, spaces included. `provisional` is the current guess for what follows and replaces the previous guess. Either can be empty. |
| `{"quiet":1.5,"mark":"."}` | Nobody has spoken for this many seconds, counted once something has been said. Comes about every 0.2 seconds from 0.4 on, about every second after 5. `mark` is the punctuation after the last word as the model hears it, or empty. |
| `{"quiet":0}` | Somebody is speaking again. |
| `{"state":"ended","reason":"stopped","text":"…"}` | Over. `text` is everything final. `listen` can be sent again on the same connection. |
| `{"state":"waiting"}` | Your app can be called now. |
| `{"state":"called"}` | The user holds the shortcut. `listening` or `ended` follows at once. |
| `{"released":true}` | The user has let go of the shortcut after speaking: they are finished. |
| `{"state":"paused"}`, `{"state":"resumed"}` | The user dictates in between, see below. |
| `{"state":"replaced"}` | Another app, or another connection, waits instead. A listening is not affected. |
| `{"error":"…"}` | The app is not accepted, or the message was not understood. |

Reasons for `ended`:

| Reason | Meaning |
|---|---|
| `stopped` | You sent `stop`. |
| `dictation` | The user began to dictate while your last words were still on their way. Don't start again by yourself. |
| `closed` | The user held the shortcut or pressed the button on the pill. Don't start again by yourself. |
| `denied` | The user has not allowed the app, or took the permission back. Also the answer to `wait`, which then ends too. |
| `busy` | A dictation or another app is using Speechfield, or the last one is just finishing. |
| `microphone`, `not ready`, `failed` | No microphone, the speech model is still downloading, or an error. |

`text` is only there if listening had begun.

## Being called with the shortcut

An app that waits is called when the user keeps a keyboard shortcut of Speechfield, usually ⌥ Space, down for half a second. A tap still dictates.

1. Send `wait` once and leave the connection open. It stays in force after a listening has ended, until `rest`, until the connection closes or until the user takes the permission back. One app waits at a time, the last one wins.
2. `wait` never asks the user for permission. An app that has not been allowed yet gets `ended` with `denied`: send `listen` first, at a moment when the question makes sense, and `wait` once `listening` has come.
3. On a hold you get `called`, then `listening` and the words, beginning with the moment the key went down. Nothing of it reaches a text field or the history. Don't send `listen` yourself.
4. If the user keeps the key down while speaking and lets go more than 1.5 seconds after pressing it, you get `released`. Send `stop` to receive the last words. It only comes once something has been said, so holding the key in silence and then speaking does not cut anybody off. Without it, decide by the silence.

A tap always dictates, a hold always means the app:

- **A tap while Speechfield listens for an app** starts a dictation, and the app gets `{"state":"paused"}`. What was still provisional comes as `words` right before that. Until the dictation is over there are no words and no `quiet`. Don't play any sound meanwhile, because the microphone would write it into the user's text.
- **When that dictation has ended**, `{"state":"resumed"}` follows on the same connection, and the words go on. `stop` also works while paused.
- **A hold while Speechfield listens** ends the listening: `ended` with `closed`. As a press may still become a tap, `paused` comes first. A hold during the dictation ends both, without `resumed`.
- If the connection closes while paused, the dictation goes on and the listening is over.

Without a listening app, holding the shortcut to end a dictation only ends the dictation. Mouse buttons and remotes tap, they don't hold.

When Speechfield restarts, for an update for example, the connection closes. Connect again after a few seconds and send `wait` again. A version without this feature answers `wait` with `error`.

## Has the person finished speaking?

Speechfield does not decide this, because people pause to think. Go by `quiet`, and read `words` together with `provisional`: the last words are often still provisional. Below about one second you will cut people off. `mark` is only how the model writes what it has heard so far: in a test with a generated voice it also put a full stop or a question mark at 37 of 38 pauses in the middle of a sentence. So never take it as a sign that the person has finished. Whether the text itself sounds complete is the better question. The final sentence mark is in the `text` of `ended`.
