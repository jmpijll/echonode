# Third-party notices

EchoNode is MIT-licensed ([LICENSE](LICENSE)). It builds on the open-source packages and the models below.

Read the bundled license texts and model attributions in **Settings → General → About → Acknowledgements**. The app includes the same [third-party notices](EchoNode/Resources/ThirdPartyNotices.txt) in its resources.

## Swift packages

Pinned exactly in `project.yml`.

| Package | Used for | License |
| --- | --- | --- |
| [FluidAudio](https://github.com/FluidInference/FluidAudio) | Parakeet, Nemotron, Silero VAD, vocabulary boosting, speaker diarization | Apache-2.0 |
| [argmax-oss-swift](https://github.com/argmaxinc/argmax-oss-swift) (WhisperKit) | Whisper speech engine | MIT |
| [KeyboardShortcuts](https://github.com/sindresorhus/KeyboardShortcuts) | Recording and storing global shortcuts | MIT |

FluidAudio's diarizer includes fastcluster (BSD-2-Clause) and VBx (Apache-2.0). ArgmaxCore includes code derived from swift-transformers (Apache-2.0).

## Models

EchoNode downloads the models and tokenizer files at runtime. The speech and speaker models are Core ML conversions for Apple silicon by FluidInference or Argmax. The licenses below come from the upstream model cards.

| Model | Used for | Made by | License |
| --- | --- | --- | --- |
| Parakeet TDT 0.6B v3 | Parakeet Speech Engine | NVIDIA | [CC-BY-4.0](https://creativecommons.org/licenses/by/4.0/) |
| Parakeet Ultra | Parakeet Ultra Speech Engine (default for new installs) | moondream, a post-training of the NVIDIA model | CC-BY-4.0 |
| Whisper large-v3-turbo | Whisper Speech Engine | OpenAI (Core ML conversion by Argmax, also MIT) | MIT |
| [Whisper large-v3 tokenizer and configuration](https://huggingface.co/openai/whisper-large-v3) | Whisper tokenization | OpenAI | Apache-2.0, as declared on the model card |
| [Nemotron Unified 0.6B](https://huggingface.co/nvidia/nemotron-labs-unified-asr-0.6b) | Nemotron Speech Engine (experimental) | NVIDIA | [OpenMDW-1.1](https://openmdw.ai/license/1-1/) (keep the NVIDIA attribution and notice) |
| [Parakeet TDT-CTC 110M](https://huggingface.co/nvidia/parakeet-tdt_ctc-110m) | Vocabulary boosting | NVIDIA NeMo and Suno.ai (Core ML conversion by Fluid Inference) | CC-BY-4.0 for the original model |
| Silero VAD | Trimming silence | Silero Team | MIT |
| pyannote segmentation 3.0 | Voice lock: who is speaking | pyannote (CNRS) | MIT |
| WeSpeaker ResNet34-LM | Voice lock: voice embedding | WeSpeaker, via pyannote | CC-BY-4.0 |

The [Parakeet CTC 110M Core ML conversion card](https://huggingface.co/FluidInference/parakeet-ctc-110m-coreml) lists CC-BY-4.0 in its metadata and Apache-2.0 in its License section. The bundled acknowledgements include the Apache-2.0 license text.

The speaker-model repository (`FluidInference/speaker-diarization-coreml`) also carries pyannote Community-1 and BUT Speech@FIT PLDA artifacts, likewise CC-BY-4.0. Meeting Notes uses the offline speaker models in a cache separate from voice lock. Apple Speech and Apple Foundation Models are part of macOS and download nothing.
