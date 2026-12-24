# Third-party components

Speechfield runs entirely on models and code made available by others. They keep their own licenses.

| Component | Made by | License |
| :-- | :-- | :-- |
| [Cohere Transcribe 2.0](https://huggingface.co/CohereLabs/cohere-transcribe-2.0), [4-bit GGUF conversion](https://huggingface.co/handy-computer/cohere-transcribe-2.0-gguf) | Cohere Labs, Handy | Apache 2.0 |
| [Cohere Transcribe 2.0 Nano](https://huggingface.co/CohereLabs/cohere-transcribe-2.0-nano), [Core ML conversion](https://huggingface.co/FluidInference/cohere-transcribe-2.0-nano-coreml) | Cohere Labs, Fluid Inference | Apache 2.0 |
| [Speaker models](https://huggingface.co/FluidInference/speaker-diarization-coreml), modified Core ML conversions of [Community-1](https://huggingface.co/pyannote/speaker-diarization-community-1) | pyannote, WeSpeaker, BUT Speech@FIT, Fluid Inference | [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/), see [the notice](Vendor/NOTICE-speaker-models.md) |
| [FluidAudio](https://github.com/FluidInference/FluidAudio) | Fluid Inference | Apache 2.0, see [the license](Vendor/LICENSE-FluidAudio) |
| [transcribe.cpp](Vendor/LICENSE-transcribe.cpp) with ggml, Silero VAD and miniz | The transcribe.cpp authors and others | MIT, see [the notices](Vendor/THIRD-PARTY-transcribe.cpp.md) |

The models are neither in the app nor in this repository. The app downloads them from Hugging Face on first launch, in the exact versions listed in [models.json](Resources/models.json).
