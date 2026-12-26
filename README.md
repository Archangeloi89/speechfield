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
- **Learns your words.** Correct a name in the text, and it’s spelled that way from then on. Or let your own AI write the whole list.
- **Turns recordings into text.** One file or a whole folder, with speakers and times.
- **Cleans up.** “Um” and repeated words are left out, unless you want them.
- **Answers to any key.** A key combination, a mouse button or a button on a remote. Add as many as you like.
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

- **Start and stop** with the same shortcut. Click into another field and press it there, and the dictation moves along.
- **Return** waits for the last word and its full stop, then sends the message or begins the new line.
- **Menus don’t interrupt.** While a menu or dialog covers the field, your words wait and then go on in the same place.
- **Nothing is lost.** If a field cannot take text in the background, the words wait until you click back into it. Every dictation is also in the searchable **History**.
- **Skip “um” and repeats** gives you clean sentences. Turn it off for a word-for-word record.
- **Reduce noise and echo** is on from the start. It takes out background noise and whatever your Mac is playing, even through the speakers, and nothing has to be paused. Your first dictation shows Speechfield how loud you are; until then, a few words of a video can slip in. For music from another device, turn on **Only allowed voices**.

Speechfield never writes into password fields.

</details>

<details>
<summary><b>Names and special terms</b></summary>
<br>

Enter them under **Vocabulary**, or simply correct them in the text after dictating. Unusual names and words you join, such as “speech field” into “Speechfield”, are learned at once. Ordinary words need two corrections, or one click in the window.

**Let your AI fill it.** Your AI assistant may already know the names in your life and work. Click **Copy prompt**, send it to your assistant, copy its answer and click **Paste**. You choose which words to keep. Speechfield itself sends nothing.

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

## Languages and models

Arabic, Chinese, Dutch, English, French, German, Greek, Italian, Japanese, Korean, Polish, Portuguese, Spanish and Vietnamese.

**Mix them as you like**, even within a sentence: “Ich habe gestern den Branch gemerged, please check the logs, danach machen wir Feierabend.” Speechfield hears which language each word belongs to, with nothing to set. The Neural Engine already does this well, the GPU model better still.

German and English are tested in daily use. The other languages come with the models; French, Spanish, Arabic, Chinese, Japanese, Korean and Vietnamese had a short check.

Choose what **you speak** in the panel. With one language, short sentences are recognized more reliably, and words from other languages still work. With several, or with **Any**, the language is detected as you speak.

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
- **Two connections, nothing else:** Hugging Face for the models, and GitHub once a day for updates. Neither receives anything about you beyond what any download reveals, such as your IP address. There are no analytics.
- **The vocabulary and saved voices** go to your own iCloud Drive if you use it. Voices stay on this Mac if you turn off syncing.

## Good to know

- Microsoft Word does not reveal its text to other apps. Dictation works there, but Speechfield cannot learn from corrections or add the space before the first word.
- Speech recognition makes mistakes. Read important text once more before you send it.

## Support my work

Speechfield is free, and it stays free. If it saves you some typing, you can keep the work going: testing, new models, signed builds and what comes next.

<p>
  <a href="https://buymeacoffee.com/HsERf62fiZ"><img src="docs/assets/button-coffee.png" height="42" alt="Buy me a coffee"></a>
</p>

By card or Apple Pay, once or monthly. Or use [PayPal](https://www.paypal.me/JiriArion), [Wise](https://wise.com/pay/me/jiriarionr) or [Bitcoin](https://speechfield.app/#support). Every way reaches me directly.

Without money: tell a friend, or [tell me what’s missing](https://github.com/Archangeloi89/speechfield/issues). That helps too.

## Building it yourself

`scripts/build-runtime.sh` builds the speech runtime and `scripts/build-app.sh` the app. Signing needs your own certificate. `scripts/release.sh` makes a release.

## License

Speechfield is free to use, also at work. The source is available, but it is not open source: see [LICENSE](LICENSE). The models and libraries belong to their makers and keep [their own licenses](THIRD-PARTY.md).

© 2026 Jiri Arion Rose
