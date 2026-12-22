# Third-party notices

Yapper's own code is under the [MIT License](LICENSE). That license doesn't cover the third-party parts below: each stays under its own license.

The full license texts ship inside the app, in [`Yapper/Resources/Credits.txt`](Yapper/Resources/Credits.txt) (Settings → About → *Licenses & Credits*). `scripts/check-credits.sh` checks a built app against the packages it was built from.

## In the app

| Component | Use in Yapper | License |
|---|---|---|
| [WhisperKit](https://github.com/argmaxinc/WhisperKit) | Speech to text (Whisper models) | MIT |
| [swift-transformers](https://github.com/huggingface/swift-transformers), [swift-jinja](https://github.com/huggingface/swift-jinja) | Used by WhisperKit | Apache-2.0 |
| [swift-collections](https://github.com/apple/swift-collections), [swift-crypto](https://github.com/apple/swift-crypto) | Used by swift-transformers | Apache-2.0 |
| [yyjson](https://github.com/ibireme/yyjson) | Used by swift-transformers | MIT |
| [FluidAudio](https://github.com/FluidInference/FluidAudio) | Speech to text on the Neural Engine, voice matching, number conversion | Apache-2.0; includes fastcluster (BSD-2-Clause) and [VBx](https://github.com/BUTSpeechFIT/VBx) (Apache-2.0) |
| [text-processing-rs](https://github.com/FluidInference/text-processing-rs) | Number conversion, inside FluidAudio | Apache-2.0; includes [NVIDIA NeMo Text Processing](https://github.com/NVIDIA/NeMo-text-processing) grammars (Apache-2.0) and Rust libraries (Apache-2.0, MIT, BSD-3-Clause) |
| [llama.cpp](https://github.com/ggml-org/llama.cpp) | Runs the on-device formatting model | MIT; includes code under MIT, Apache-2.0, BSD-2-Clause, MIT-CMU and Unicode-3.0, and in the public domain |
| [Sparkle](https://github.com/sparkle-project/Sparkle) | App updates | MIT; includes code under BSD-2-Clause, MIT and zlib |
| [mediaremote-adapter](https://github.com/ungive/mediaremote-adapter) | Pausing other apps' media | BSD-3-Clause |
| ["Evil_chuckle" by remarknl](https://freesound.org/people/remarknl/sounds/197411/) | The Loud Mouth's chuckles, edited | CC0 1.0 |

FluidAudio is built without its `TTS` trait. Yapper doesn't use that part, and it would bundle a word list made with eSpeak NG (GPL-3.0) and FrequencyWords (CC-BY-SA-4.0).

## Downloaded by the app, never bundled

| Component | Use in Yapper | License |
|---|---|---|
| [NVIDIA Parakeet TDT](https://huggingface.co/FluidInference/parakeet-tdt-0.6b-v2-coreml) | Speech model (default on Apple Silicon) | CC-BY-4.0 |
| [NVIDIA Parakeet CTC 110M](https://huggingface.co/FluidInference/parakeet-ctc-110m-coreml) | Listens for your dictionary words alongside Parakeet TDT (downloaded when the dictionary has words) | CC-BY-4.0 |
| [WeSpeaker ResNet34-LM](https://huggingface.co/pyannote/wespeaker-voxceleb-resnet34-LM) | Tells your voice from background speech | CC-BY-4.0 |
| [pyannote segmentation 3.0](https://huggingface.co/pyannote/segmentation-3.0) | Downloaded with the voice model | MIT |
| [OpenAI Whisper](https://github.com/openai/whisper), [converted by Argmax](https://huggingface.co/argmaxinc/whisperkit-coreml) | Speech models | MIT |
| [Qwen3.5 0.8B](https://huggingface.co/Qwen/Qwen3.5-0.8B), [converted by Unsloth](https://huggingface.co/unsloth/Qwen3.5-0.8B-GGUF) | On-device formatting and context-check model | Apache-2.0 |

## Training data for the mouth-shape model

| Data | Use in Yapper | License |
|---|---|---|
| [LibriTTS](https://www.openslr.org/60/) with [Montreal Forced Aligner alignments](https://huggingface.co/datasets/cdminix/libritts-aligned) | Training data for the Loud Mouth's mouth-shape model (bundled weights only, no audio) | CC-BY-4.0 |
| [Google Speech Commands v0.02](https://www.tensorflow.org/datasets/catalog/speech_commands) | Training data for the mouth-shape model (bundled weights only, no audio) | CC-BY-4.0 |
| [OpenSLR 28 room impulse responses and noises](https://www.openslr.org/28/) | Room and noise simulation while training the mouth-shape model (nothing bundled) | Apache-2.0 |

Parakeet TDT and Parakeet CTC 110M are by NVIDIA, licensed under [Creative Commons Attribution 4.0](https://creativecommons.org/licenses/by/4.0/); Yapper uses FluidAudio's Core ML conversions unmodified. WeSpeaker is by the WeSpeaker authors and pyannote, under the same license, converted to Core ML with 8-bit weights by Fluid Inference.

The Loud Mouth's mouth-shape model (`Yapper/Resources/visemes.bin`) was trained by Yapper on the dev-clean, test-clean and train-clean-100 subsets of LibriTTS by Heiga Zen et al. (Google), derived from LibriSpeech and LibriVox, licensed under [Creative Commons Attribution 4.0](https://creativecommons.org/licenses/by/4.0/), with phone alignments from cdminix/libritts-aligned (CC BY 4.0), and on Speech Commands v0.02 by Pete Warden (Google), licensed under [Creative Commons Attribution 4.0](https://creativecommons.org/licenses/by/4.0/). No audio from either corpus ships with Yapper.

## In this repository, not in the Mac app

| Component | Where | License |
|---|---|---|
| Permanent Marker, by Font Diner | `site/`, `promo/public/fonts/` | [Apache-2.0](https://www.apache.org/licenses/LICENSE-2.0) |
| Anton, by the Anton Project Authors; IBM Plex Mono, by IBM Corp. | `promo/public/fonts/` | [OFL-1.1](https://openfontlicense.org) |
| Remotion sound effects: ["Badminton Racquet" by JW_Audio](https://freesound.org/s/838766/), ["Woosh" by 1bob](https://freesound.org/s/831936/), "Switch 35" by [Kenney](https://kenney.nl) | `promo/public/sfx/` | CC0 1.0 |

`site/` and `promo/` also hold voice clips made with ElevenLabs and rendered videos. They aren't under the MIT License.
