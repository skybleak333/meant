# Third-party components

| Component | License | Where it is used |
|---|---|---|
| [tinyasr](https://github.com/dkaraush/tinyasr) 39021c5 by Dmytro Karaush | GPL-3.0-or-later | `Vendor/CTinyASR.xcframework`, built from unchanged sources by `scripts/build-tinyasr.sh` |
| tinylid, the language detector of [TinyASR](https://huggingface.co/TelegramMessenger/TinyASR) | GPL-3.0-or-later | `Packages/MeantKit/Sources/MeantSpeech/Resources/` |
| [Silero VAD](https://github.com/snakers4/silero-vad), builds [ggml 5.1.2](https://huggingface.co/ggml-org/whisper-vad) and ONNX from TinyASR | MIT | the same folder |
| [transcribe.cpp](https://github.com/handy-computer/transcribe.cpp) v0.6.0 | MIT (ggml, miniz and Silero VAD inside: MIT) | `Vendor/CTranscribe.xcframework`, texts in `Vendor/licenses/` |

Because of tinyasr, Meant as a whole is under the GPL, version 3 or later. The other components keep their own licenses.

The speech models are not a part of the repository or the app: Meant downloads them once and verifies their SHA-256.

| Model | License |
|---|---|
| [GigaAM Multilingual v2](https://huggingface.co/ai-sage/GigaAM-Multilingual-v2), build [GGUF Q4_K_M](https://huggingface.co/handy-computer/gigaam-multilingual-v2-e2e-rnnt-gguf) | MIT |
| [TinyASR](https://huggingface.co/TelegramMessenger/TinyASR) language packs | GPL-3.0-or-later |

60 recordings of the [bond005/podlodka_speech](https://huggingface.co/datasets/bond005/podlodka_speech) dataset were used to test recognition. They are not a part of the repository.
