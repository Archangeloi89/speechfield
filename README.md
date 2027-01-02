<p align="center">
  <a href="https://speechfield.app">
    <picture>
      <source media="(prefers-reduced-motion: reduce)" srcset="docs/assets/hero-still.webp">
      <img src="docs/assets/hero.webp" width="100%" alt="Speechfield. Talk. Your Mac types. A voice, drawn as a stream of bars, flies into a message window and becomes words. It keeps landing there while another window is in front, and while a record is playing.">
    </picture>
  </a>
</p>

<p align="center">
  <a href="https://github.com/Archangeloi89/speechfield/releases/latest"><img src="docs/assets/button-download.png" height="42" alt="Download for Mac"></a>
  &nbsp;
  <a href="https://speechfield.app"><img src="docs/assets/button-website.png" height="42" alt="Watch the film on speechfield.app"></a>
</p>

<p align="center">Free, no account. For Macs with Apple silicon, macOS 14 or later.</p>

Speechfield is dictation that runs entirely on your Mac. Click into a text field, press ⌥ Space and talk. The words appear while you speak, with punctuation, and they keep going to that field, whatever you do in the meantime.

<p align="center">
  <a href="https://www.youtube.com/watch?v=wJ5L1hOqR3Q"><img src="docs/assets/video.webp" width="80%" alt="Watch the video on YouTube: I Waited Years for This Mac Dictation App, So I Built It. 6 minutes."></a>
  <br>
  <sub>Watch me use it: six minutes on my own Mac, on YouTube.</sub>
</p>

<table>
  <tr>
    <td width="50%" valign="top">
      <picture><source media="(prefers-reduced-motion: reduce)" srcset="docs/assets/film-anywhere-still.webp"><img src="docs/assets/film-anywhere.webp" width="100%" alt="A message window that is being dictated into. In front of it, a list of train arrivals with the pointer on it."></picture>
      <h3>Go anywhere. Your words stay.</h3>
      <p>Switch apps, read, look something up. Every word still lands in the field where you began. A thin frame shows you which one.</p>
    </td>
    <td width="50%" valign="top">
      <picture><source media="(prefers-reduced-motion: reduce)" srcset="docs/assets/film-move-still.webp"><img src="docs/assets/film-move.webp" width="100%" alt="The text has moved from a message window into a Notes window."></picture>
      <h3>Or take them with you.</h3>
      <p>Click into another field and press the hotkey again. Everything you’ve said moves over.</p>
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <picture><source media="(prefers-reduced-motion: reduce)" srcset="docs/assets/film-languages-still.webp"><img src="docs/assets/film-languages.webp" width="100%" alt="Greetings in fourteen languages circle a window whose text mixes English, Korean, German and Spanish."></picture>
      <h3>Change languages mid-sentence.</h3>
      <p>Fourteen languages, from one word to the next. There’s nothing to switch.</p>
    </td>
    <td width="50%" valign="top">
      <picture><source media="(prefers-reduced-motion: reduce)" srcset="docs/assets/film-voice-still.webp"><img src="docs/assets/film-voice.webp" width="100%" alt="Two streams of sound reach a window. Only one of them becomes text; the words of the other one fall down."></picture>
      <h3>It listens to you. Not to Jonas.</h3>
      <p>Save your voice once, and Speechfield leaves out everyone else in the room. Even the radio.</p>
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <picture><source media="(prefers-reduced-motion: reduce)" srcset="docs/assets/film-music-still.webp"><img src="docs/assets/film-music.webp" width="100%" alt="A record is playing. Its sound breaks off at the edge of the window and falls down, while dictated words keep arriving."></picture>
      <h3>The music can stay on.</h3>
      <p>Speechfield leaves out what your Mac is playing. A song, a podcast, a video, even through the speakers.</p>
    </td>
    <td width="50%" valign="top">
      <img src="docs/assets/film-mac.webp" width="100%" alt="The window with the dictated text on the screen of a laptop.">
      <h3>It never leaves your Mac.</h3>
      <p>No cloud, no account, no subscription. What you say becomes text right here.</p>
    </td>
  </tr>
</table>

<a id="side-by-side"></a>
<p align="center">
  <picture>
    <source media="(max-width: 600px) and (prefers-color-scheme: dark)" srcset="docs/assets/compare-phone-dark.webp">
    <source media="(max-width: 600px)" srcset="docs/assets/compare-phone-light.webp">
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/compare-dark.webp">
    <img src="docs/assets/compare-light.webp" width="100%" alt="Side by side. A table with three columns: Speechfield, Apple’s Dictation, and the best of five others. Stays in your text field: only Speechfield has a tick. The music can stay on: Speechfield yes; Apple’s Dictation goes silent, others pause or mute it. Listens only to you: Speechfield yes, Apple no, one of five partly. Mixes languages in a sentence: Speechfield in 14 languages; with Apple you switch by hand; two of five. Never leaves your Mac: Speechfield always, Apple in most languages, three of five as an option. Transcribes recordings: Speechfield yes, and who said what; Apple no; three of five. Free: Speechfield yes, Apple yes, others with limits. Writes the email for you: Speechfield no, that’s a job for your own AI; Apple no; the five others yes, mostly in the cloud. On your phone, too: Speechfield no, maybe one day; Apple yes, mostly on the phone itself; the five others yes, mostly in the cloud.">
  </picture>
</p>

The five others are Wispr Flow, Superwhisper, VoiceInk, Aqua Voice and Monologue. A tick means at least one of them does it. A dash means no, or not mentioned.

<details>
<summary><b>Who does what</b></summary>
<br>

From the makers’ own pages and my own tests, December 2026. If something has changed, [tell me](https://github.com/Archangeloi89/speechfield/issues).

- **Listens only to you:** [Aqua Voice](https://aquavoice.com/llms.txt) says its model can drop other voices.
- **Mixes languages:** [Monologue](https://www.monologue.to/), and [Superwhisper](https://superwhisper.com/docs/common-issues/language-detection) with its language set to Automatic. Wispr Flow [keeps to one language per dictation](https://docs.wisprflow.ai/articles/3191899797-use-flow-with-multiple-languages).
- **Never leaves your Mac:** Superwhisper, [VoiceInk](https://tryvoiceink.com/) and Monologue, if you choose a model that runs on the Mac. Wispr Flow and Aqua Voice work in the cloud.
- **Transcribes recordings:** [Superwhisper](https://superwhisper.com/docs/get-started/transcribe-files) and VoiceInk, and Aqua Voice from the command line.
- **Writes the email for you:** all five. Superwhisper and VoiceInk can also use a model on the Mac.
- **On your phone, too:** all five on the iPhone, some also on Android. VoiceInk and Superwhisper can also work on the iPhone itself.
- **Music:** [Superwhisper](https://superwhisper.com/docs/get-started/essential-settings), [Wispr Flow](https://docs.wisprflow.ai/articles/7231650589-auto-mute-music-while-dictating-on-macos-how-audio-detection-works) and VoiceInk pause it, mute it or let it play, but don’t say that they leave it out of the text.
- **Free:** Wispr Flow, Superwhisper, Aqua Voice and Monologue have a free version with limits. VoiceInk costs $25 once, after a trial.
- **Apple’s Dictation:** [how it works](https://support.apple.com/guide/mac-help/use-dictation-mh40584/mac), [its languages](https://www.apple.com/macos/feature-availability/), [on the iPhone](https://support.apple.com/guide/iphone/dictate-text-iph2c0651d2/ios). Recordings are transcribed in [Voice Memos](https://support.apple.com/guide/voice-memos/view-a-transcription-of-a-recording-vm4a03609f0d/mac). That it silences the Mac’s sound and leaves the text field when you click away comes from my own test on macOS 27.2.

</details>

<br>

## It lives in your menu bar

Click the small icon, and one panel opens. That’s the whole app.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/app-dark.webp">
    <img src="docs/assets/app-light.webp" width="100%" alt="A Mac’s screen. Speechfield is a small icon in the menu bar, and its panel hangs open below it: Start dictation, the choice between GPU and Neural Engine, microphone, languages, noise reduction and allowed voices, with the note that this also keeps out music from other devices. Beside it the searchable history, the vocabulary with correct spellings, and the voices that are allowed to dictate.">
  </picture>
  <br><sub>The app’s real windows, with invented content.</sub>
</p>

## And the small things

- **Starts at once.** The microphone is ready before you press the key, so the first word isn’t lost.
- **Writes while you speak.** Words appear at once and correct themselves as the sentence takes shape. A soft glow marks the ones that may still change.
- **Lets you think.** Pause in the middle of a sentence for as long as you like. When you go on, so does the sentence.
- **Learns your words.** Correct a name in the text, and it’s spelled that way from then on. Or let your own AI write the whole list.
- **Turns recordings into text.** One file or a whole folder, with speakers and times.
- **Cleans up.** “Um” and repeated words are left out, unless you want them.
- **Answers to any key.** A key combination, the fn key, a mouse button or a button on a remote. Add as many as you like.
- **Listens for other apps.** An assistant or a notes app can receive your words through Speechfield, if you allow it.
- **Keeps a history.** Every dictation can be searched and copied, on your Mac only.

## Install

You need a Mac with Apple silicon, macOS 14 or later and about 1 GB of free space, or 2.5 GB with the GPU model.

1. Download the **.dmg** from the [latest release](https://github.com/Archangeloi89/speechfield/releases/latest), open it and drag Speechfield onto Applications.
2. Open it and allow **Microphone** and **Accessibility**. macOS needs the second one to let an app write into other apps.
3. Speechfield now sits in the **menu bar** at the top right, not in the Dock. Click its icon and wait for “Ready”.
4. Click into a text field, press **⌥ Space** and talk.

Speechfield is signed with a Developer ID and notarized by Apple. It opens at login and updates itself in a quiet moment, never during a dictation. Both can be turned off in the gear menu.

## How it all works

<details>
<summary><b>Dictating</b></summary>
<br>

- **Start and stop** with the same shortcut. Click into another field and press it there, and the dictation moves along. Its words leave the old field, unless you have changed them or the app doesn’t allow it.
- **Unfinished words** appear at once, with a soft glow, and may still change. In a pause, the full stop or question mark appears too. If you go on, it makes way for the rest of the sentence. The glow can be turned off in the gear menu.
- **Return** waits for the last word and its full stop, then sends the message or begins the new line.
- **Nothing interrupts you.** When a menu, a picture or another page takes the field away, Speechfield keeps listening. Your words wait. Click back into the field to go on, or into another one and press the shortcut. Stopped already? The shortcut always begins a new dictation.
- **Nothing is lost.** If a field cannot take text in the background, the words wait until you click back into it. Every dictation is also in the searchable **History**.
- **Skip “um” and repeats** gives you clean sentences. Turn it off for a word-for-word record.
- **Reduce noise and echo** is on from the start. It takes out background noise and whatever your Mac is playing, even through the speakers, and nothing has to be paused. Your first dictation shows Speechfield how loud you are; until then, a few words of a video can slip in. For music from another device, turn on **Only allowed voices**.

Speechfield never writes into password fields.

</details>

<details>
<summary><b>Names and special terms</b></summary>
<br>

Enter them under **Vocabulary**, or simply correct them in the text after dictating. Unusual names and words you join, such as “speech field” into “Speechfield”, are learned at once. Ordinary words need two corrections, or one click in the window.

**Let your AI fill it.** Your AI assistant may already know the names in your life and work. Click **Copy prompt** and send it to your assistant. If it can edit files on your Mac, it adds the words itself: the vocabulary is a plain text file in your iCloud Drive, `Speechfield/Vocabulary.txt`. Otherwise copy its answer, click **Paste** and choose which words to keep. Speechfield itself sends nothing.

The list syncs between your Macs through your own iCloud Drive.

</details>

<details>
<summary><b>Voices</b></summary>
<br>

Read a short text aloud for 15 seconds and turn on **Only allowed voices**. Save the people around you too: Speechfield then tells you apart more reliably, and leaves them out until you tick their name. This also keeps out music and podcasts from other devices, such as a phone or a Bluetooth speaker. The text then appears a little later, because each voice is checked first. The filter is good, not perfect: some words of others can still come through, above all when you speak at the same time.

Saved voices sync between your Macs through your own iCloud Drive. You can turn this off under **Voices**.

</details>

<details>
<summary><b>Recordings</b></summary>
<br>

Choose **Transcribe recordings…** and pick files or a folder. Each recording gets a text file (Markdown) beside it, with speaker names and times. Saved voices are recognized; others are called Speaker 1, Speaker 2 until you name them. Common formats work, including WAV, MP3, M4A, FLAC and AIFF.

</details>

<details>
<summary><b>Other apps</b></summary>
<br>

Another app on your Mac can let Speechfield do the listening: an assistant you talk to, for example. It asks once, and you decide. While it listens, the pill shows its name. The app receives the words, never the sound, and nothing goes into the history.

- **Tap** the shortcut, and you dictate as always. The app waits until you are done.
- **Hold** it for half a second, and you call the app that waits for you, or end its listening.

If no app asks, none of this appears, and the shortcut only dictates. To take a permission back, open the gear menu.

**For developers:** two messages over a local socket are enough, and there is nothing to install. See [Use Speechfield in your app](docs/app-access.md).

</details>

## Languages and models

Arabic, Chinese, Dutch, English, French, German, Greek, Italian, Japanese, Korean, Polish, Portuguese, Spanish and Vietnamese.

**Mix them as you like**, even within a sentence: “Ich habe gestern den Branch gemerged, please check the logs, danach machen wir Feierabend.” Speechfield hears which language each word belongs to, with nothing to set. The Neural Engine already does this well, the GPU model better still.

German and English are tested in daily use. The other languages come with the models; French, Spanish, Arabic, Chinese, Japanese, Korean and Vietnamese had a short check.

Choose what **you speak** in the panel. With one language, short sentences are recognized more reliably, and words from other languages still work. With several, or with **Any**, the language is detected as you speak. Scripts that none of your languages use stay out, so an unclear sound doesn’t turn into Japanese or Chinese. Languages that share your alphabet can still appear.

| Used for | Model | Size | Downloaded |
| :-- | :-- | --: | :-- |
| Neural Engine: fast, low power | [Cohere Transcribe 2.0 Nano](https://huggingface.co/CohereLabs/cohere-transcribe-2.0-nano) | 454 MB | On first launch |
| Telling voices apart | [Community-1](https://huggingface.co/pyannote/speaker-diarization-community-1) by pyannote | 21 MB | On first launch |
| GPU: best accuracy, and recordings | [Cohere Transcribe 2.0](https://huggingface.co/CohereLabs/cohere-transcribe-2.0), 4-bit | 1.4 GB | Only if you use it |

The app itself is small. On first launch it downloads the Neural Engine model, which is all you need to dictate, and then the small one for telling voices apart. The GPU model stays away until you choose **GPU** or transcribe a recording. All of them come from Hugging Face, and every file is checked.

The GPU model is worth its size if you mix languages: in [Cohere's own tests](https://huggingface.co/CohereLabs/cohere-transcribe-2.0) of speech mixed with English it makes about half as many mistakes. You can keep dictating while it downloads. To remove it again, right-click the button.

Newer models come with app updates, once they have been tested with Speechfield.

## Private by design

- **Your voice stays on your Mac**, and so do the text and the history. Dictated audio is not saved.
- **To spell names correctly**, Speechfield reads the visible text of the window you dictate into. To learn from corrections, it looks at that field for up to five minutes afterwards. Only the words it learned are kept.
- **Other apps** hear nothing unless you allow them, one by one. They receive words, never sound.
- **Two connections, nothing else:** Hugging Face for the models, and GitHub once a day for updates. Neither receives anything about you beyond what any download reveals, such as your IP address. There are no analytics.
- **The vocabulary and saved voices** go to your own iCloud Drive if you use it. Voices stay on this Mac if you turn off syncing.

## Good to know

- Microsoft Word does not reveal its text to other apps. Dictation works there, but words appear only once they are final, and Speechfield cannot learn from corrections or add the space before the first word.
- Speech recognition makes mistakes. Read important text once more before you send it.

## Something isn’t working?

Choose **Report a problem…** in the gear menu. It opens a report on GitHub with your Speechfield build, macOS version, Mac, keyboard layout and speech model filled in. You read it before you submit it, and it never contains anything you dictated.

## Support my work

Speechfield is free, and it stays free. If it saves you some typing, you can keep the work going: testing, new models, signed builds and what comes next.

<p>
  <a href="https://buymeacoffee.com/HsERf62fiZ"><img src="docs/assets/button-coffee.png" height="42" alt="Buy me a coffee"></a>
</p>

By card or Apple Pay, once or monthly. Or use [PayPal](https://www.paypal.me/JiriArion), [Wise](https://wise.com/pay/me/jiriarionr) or [Bitcoin](https://speechfield.app/#support). Every way reaches me directly.

Without money: tell a friend, or [tell me what’s missing](https://github.com/Archangeloi89/speechfield/issues). That helps too.

## Building it yourself

`scripts/build-runtime.sh` builds the speech runtime and `scripts/build-app.sh` the app. Signing needs your own certificate. `scripts/release.sh` makes a release.

Want to send a fix or a change? Please read [CONTRIBUTING.md](CONTRIBUTING.md) first.

## License

Speechfield is free to use, also at work. The source is available, but it is not open source: see [LICENSE](LICENSE). The models and libraries belong to their makers and keep [their own licenses](THIRD-PARTY.md).

© 2026 Jiri Arion Rose
