# Contributing to Speechfield

Ideas and fixes are welcome, with or without the help of an AI. Found a problem but don't write code? **Report a problem…** in the gear menu is all it takes.

## Before you start

Speechfield is meant to stay small, calm and private. For anything larger than a fix, [open an issue](https://github.com/Archangeloi89/speechfield/issues) first, so that your work isn't in vain. Not every good idea fits, and I may say no.

## Building your own copy

1. Run `scripts/build-runtime.sh` with the path to a checkout of transcribe.cpp 0.6.0. It needs the Xcode command line tools and [uv](https://docs.astral.sh/uv/).
2. Put your own signing certificate into the line `ID=` of `scripts/build-app.sh`, then run it. The app is in `dist`. Please leave that line out of your pull request.
3. Turn off **Update automatically** in the gear menu. Otherwise the next official version replaces yours.

You may change your own copy and share it for noncommercial purposes, as [LICENSE-SOURCE.txt](LICENSE-SOURCE.txt) describes.

## Sending a pull request

- One change per pull request. Say what was wrong, what is different now and how you tested it, with your Mac and macOS version.
- Read and try everything you send, also what an AI wrote.
- Speechfield hears the microphone and writes into other apps. Changes that send anything over the internet, store or log what was said, or add a library need a good reason and an issue first.
- Never include real dictations, recordings or other private data.

I read every line before it goes in, so it can take a while.

## Your code and the license

You keep the copyright to what you write. So that Speechfield can go on as one project, you agree to the following when you send a contribution:

- You give Jiri Arion Rose a permanent, irrevocable, worldwide, free and nonexclusive right to use, change, publish, distribute and sublicense your contribution as part of Speechfield or in other projects, under any license, including commercially. This covers any patents of yours that the contribution needs.
- You wrote it yourself or have the right to pass it on under these terms. Code from elsewhere is named, together with its license.
- There is no payment for it, and it comes without a warranty.

Please write this sentence in your pull request: **“I agree to the terms in CONTRIBUTING.md.”** Without it, I can't accept the code.
