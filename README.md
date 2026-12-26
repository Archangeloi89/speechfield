<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/hero-dark.webp">
    <img src="docs/assets/hero-light.webp" width="100%" alt="Speechfield. Dictation that stays in its field. A letter is being dictated into a text field with a thin teal frame, while a window with a planting calendar is open in front of it. A small pill under the menu bar shows that Speechfield is listening.">
  </picture>
</p>

<p align="center">
  <a href="https://speechfield.app"><b>speechfield.app</b></a>
  &nbsp;·&nbsp; <a href="https://github.com/Archangeloi89/speechfield/releases/latest"><b>Download</b></a>
  &nbsp;·&nbsp; <a href="#install">Install</a>
  &nbsp;·&nbsp; <a href="#languages-and-models">Languages and models</a>
  &nbsp;·&nbsp; <a href="#private-by-design">Privacy</a>
  &nbsp;·&nbsp; <a href="#license">License</a>
  &nbsp;·&nbsp; <a href="#support-my-work">Support</a>
</p>

**Speak, and keep looking around.** Speechfield is a small menu-bar app for the Mac by [Jiri Arion Rose](https://jiriarion.com). Click into a text field, press ⌥ Space and talk. The words appear while you speak, with punctuation, and they keep going to that same field even when you click away to look something up.

Speech is recognized on your Mac. There is no account, no subscription and no cloud.

<sub>The picture above is an illustration. The one below shows the app's real windows with invented content.</sub>

## At a glance

- **Stays in its field.** The text goes where you started, not to whichever window is in front. A thin frame shows the field.
- **Starts at once.** The microphone is ready before you press the key, so the first word is not lost.
- **Two models.** The Neural Engine for speed and low power, and an optional one on the GPU for the best accuracy.
- **14 languages, freely mixed.** Slip a word or half a sentence from another language into any sentence and keep talking. There is nothing to switch.
- **Learns your words.** Correct a name in the text, and Speechfield remembers it. Or let your own AI write the whole list.
- **Only allowed speakers.** Save your voice, and other people in the room are left out.
- **Recordings to text**, one file or a whole folder, with speakers and times.
- **Your own shortcut:** a key combination, a mouse button or a button on a remote. Add as many as you like.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/app-dark.webp">
    <img src="docs/assets/app-light.webp" width="100%" alt="Speechfield's windows. The menu-bar panel with Start dictation, the choice between GPU and Neural Engine, microphone, noise reduction and allowed speakers. Beside it the searchable history, the vocabulary with correct spellings, and the voices that are allowed to dictate.">
  </picture>
</p>

## Dictating

- **Start and stop** with the same shortcut. Click into another field and press it there, and the dictation moves along.
- **Return** waits for the last word and its full stop, then sends the message or begins the new line.
- **Menus don’t interrupt.** While a menu or dialog covers the field, your words wait and then go on in the same place.
- **Nothing is lost.** If a field cannot take text in the background, the words wait until you click back into it. Every dictation is also in the searchable **History**.
- **Skip “um” and repeats** gives you clean sentences. Turn it off for a word-for-word record.
- **Reduce noise and echo** reduces background noise and what your Mac is playing through its sound output, without pausing it. Now and then a few words of a video can still slip in, above all at the start.

Speechfield never writes into password fields.

## Names and special terms

Enter them under **Vocabulary**, or simply correct them in the text after dictating. Unusual names and words you join, such as “speech field” into “Speechfield”, are learned at once. Ordinary words need two corrections, or one click in the window.

**Let your AI fill it.** Your AI assistant may already know the names in your life and work. Click **Copy prompt**, send it to your assistant, copy its answer and click **Paste**. You choose which words to keep. Speechfield itself sends nothing.

The list syncs between your Macs through your own iCloud Drive.

## Voices

Read a short text aloud for 15 seconds and turn on **Only allowed speakers**. Save the people around you too: Speechfield then tells you apart more reliably, and leaves them out until you tick their name. The text then appears a little later, because each voice is checked first. The filter is good, not perfect: some words of others can still come through, above all when you speak at the same time.

Saved voices sync between your Macs through your own iCloud Drive. You can turn this off under **Voices**.

## Recordings

Choose **Transcribe recordings…** and pick files or a folder. Each recording gets a text file (Markdown) beside it, with speaker names and times. Saved voices are recognized; others are called Speaker 1, Speaker 2 until you name them. Common formats work, including WAV, MP3, M4A, FLAC and AIFF.

## Languages and models

Arabic, Chinese, Dutch, English, French, German, Greek, Italian, Japanese, Korean, Polish, Portuguese, Spanish and Vietnamese.

**Mix them as you like**, even within a sentence: “Ich habe gestern den Branch gemerged, please check the logs, danach machen wir Feierabend.” Speechfield hears which language each word belongs to, with nothing to set. The Neural Engine already does this well, the GPU model better still.

German and English are tested in daily use. The other languages come with the models; French, Spanish, Arabic, Chinese, Japanese, Korean and Vietnamese had a short check.

Choose what **you speak** in the panel. With one language, short sentences are recognized more reliably, and words from other languages still work. With several, or with **Any**, the language is detected as you speak.

| Used for | Model | Download |
| :-- | :-- | --: |
| Neural Engine: fast, low power | [Cohere Transcribe 2.0 Nano](https://huggingface.co/CohereLabs/cohere-transcribe-2.0-nano) | 454 MB |
| Telling voices apart | [Community-1](https://huggingface.co/pyannote/speaker-diarization-community-1) by pyannote | 21 MB |
| GPU: best accuracy, and recordings (optional) | [Cohere Transcribe 2.0](https://huggingface.co/CohereLabs/cohere-transcribe-2.0), 4-bit | 1.4 GB |

The app itself is small. On first launch it downloads the first two models from Hugging Face and checks every file.

The GPU model is worth its size if you mix languages: in [Cohere's own tests](https://huggingface.co/CohereLabs/cohere-transcribe-2.0) of speech mixed with English it makes about half as many mistakes. Click **GPU** to download it, and keep dictating meanwhile. To remove it again, right-click the button.

Newer models come with app updates, once they have been tested with Speechfield.

## Install

You need a Mac with Apple silicon, macOS 14 or later and about 1 GB of free space, or 2.5 GB with the GPU model.

1. Download the **.dmg** from the [latest release](https://github.com/Archangeloi89/speechfield/releases/latest), open it and drag Speechfield onto Applications.
2. Open it and allow **Microphone** and **Accessibility**. macOS needs the second one to let an app write into other apps.
3. Wait for “Ready”, click into a text field and press **⌥ Space**.

Speechfield is signed with a Developer ID and notarized by Apple. It opens at login and updates itself in a quiet moment, never during a dictation. Both can be turned off in the gear menu.

## Private by design

- **Your voice stays on your Mac**, and so do the text and the history. Dictated audio is not saved.
- **To spell names correctly**, Speechfield reads the visible text of the window you dictate into. To learn from corrections, it looks at that field for up to five minutes afterwards. Only the words it learned are kept.
- **Two connections, nothing else:** Hugging Face for the models, and GitHub once a day for updates. Neither receives anything about you beyond what any download reveals, such as your IP address. There are no analytics.
- **The vocabulary and saved voices** go to your own iCloud Drive if you use it. Voices stay on this Mac if you turn off syncing.

## Good to know

- Microsoft Word does not reveal its text to other apps. Dictation works there, but Speechfield cannot learn from corrections or add the space before the first word.
- Speech recognition makes mistakes. Read important text once more before you send it.

## Support my work

Speechfield is free, and it stays free. If it saves you some typing, your support keeps the work going: testing, new models, signed builds and what comes next.

<p align="center">
  <a href="https://buymeacoffee.com/HsERf62fiZ"><img src="docs/assets/support-button.svg" height="44" alt="Support my work"></a>
</p>

| Way | Good for |
| :-- | :-- |
| [Buy Me a Coffee](https://buymeacoffee.com/HsERf62fiZ) | Card or Apple Pay, once or monthly |
| [PayPal](https://www.paypal.me/JiriArion) | With a PayPal account |
| [Wise](https://wise.com/pay/me/jiriarionr) | Low fees, many currencies |
| [Bitcoin](https://lesspull.com/#support) | The address is on the website of my other app, Less Pull |

Without money: tell a friend, or [send feedback](https://github.com/Archangeloi89/speechfield/issues) that makes it better.

## Building it yourself

`scripts/build-runtime.sh` builds the speech runtime and `scripts/build-app.sh` the app. Signing needs your own certificate. `scripts/release.sh` makes a release.

## License

Speechfield is free to use, also at work. The source is available, but it is not open source: see [LICENSE](LICENSE). The models and libraries belong to their makers and keep [their own licenses](THIRD-PARTY.md).

© 2026 Jiri Arion Rose
