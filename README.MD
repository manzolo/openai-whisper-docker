# OpenAI Whisper Docker Image (GPU Accelerated)

<a href="https://www.buymeacoffee.com/manzolo">
  <img src=".github/blue-button.png" alt="Buy Me A Coffee" width="200">
</a>

> **Disclaimer:** This is an unofficial, community-maintained Docker wrapper around [OpenAI Whisper](https://github.com/openai/whisper). It is not affiliated with or endorsed by OpenAI. This project is maintained as a personal hobby — use it as-is, no support is guaranteed.

This Docker image provides a convenient environment for running [OpenAI Whisper](https://github.com/openai/whisper), a powerful automatic speech recognition (ASR) system. Based on Ubuntu 24.04 with Python 3.12 and all necessary dependencies included.

## Prerequisites

- [Docker](https://docs.docker.com/get-docker/)
- [NVIDIA Container Toolkit](https://docs.nvidia.com/datacenter/cloud-native/container-toolkit/latest/install-guide.html) (for GPU mode only)

## Quick Start

**The easy way** (Linux and macOS, with git and Docker):

```bash
git clone https://github.com/manzolo/openai-whisper-docker.git
cd openai-whisper-docker
./transcribe.sh tests/samples/english.mp3     # two 3-second samples: try them first
./transcribe.sh tests/samples/italian.mp3
./transcribe.sh ~/path/to/audio-file.mp3      # then your own file
```

The transcript appears next to the audio file, with `.txt` in place of `.mp3`. For the samples: "The quick brown fox jumps over the lazy dog." and "Buongiorno, questa è una prova di trascrizione in italiano." (the language is detected by itself). The GPU is used when Docker can reach it; Whisper options go after the file name: `./transcribe.sh audio-file.mp3 --language Italian --output_format srt`.

**With Docker only** (any system, Windows too): create two folders, `audio-files` and `models`, put your audio in `audio-files`, and from the folder that contains them run:

```bash
# GPU
docker run --rm --gpus all -v ${PWD}/models:/root/.cache/whisper -v ${PWD}/audio-files:/app ghcr.io/manzolo/openai-whisper-docker whisper audio-file.mp3 --output_format txt
# CPU (smaller image, slower transcription)
docker run --rm -v ${PWD}/models:/root/.cache/whisper -v ${PWD}/audio-files:/app ghcr.io/manzolo/openai-whisper-docker:cpu whisper audio-file.mp3 --output_format txt
```

The transcript appears in `audio-files`, next to the audio.

The first run downloads the image and the `turbo` model (~1.6 GB, kept in `models/`); the next runs start right away. The language is detected by itself.

## Usage

### Common Options

Add them after the file name:

| Option | Example | Default |
|--------|---------|---------|
| `--language` | `--language Italian` | detected from the audio |
| `--model` | `--model small` | `turbo` |
| `--output_format` | `srt`, `vtt`, `txt`, `json`, `tsv` | `all`: one file per format |

`docker run … whisper --help` lists all the others.

| Model | Memory | |
|-------|--------|---|
| `tiny`, `small` | ~1-2 GB | Fast, fine on CPU, less accurate |
| `turbo` | ~6 GB | Default: near `large-v3` accuracy, much faster |
| `large-v3` | ~10 GB | Most accurate |

### Transcripts Owned by Your User (Linux)

On Linux the container runs as `root`, and so do its files. To have them belong to you, add `--user "$(id -u):$(id -g)"` right after `docker run`:

```bash
docker run --rm --gpus all --user "$(id -u):$(id -g)" -v ${PWD}/models:/root/.cache/whisper -v ${PWD}/audio-files:/app ghcr.io/manzolo/openai-whisper-docker whisper audio-file.mp3 --output_format txt
```

`models/` and `audio-files/` must be yours too: if an earlier run made them `root`'s, run `sudo chown -R "$(id -u):$(id -g)" models audio-files` once. On Windows and macOS the files are already yours.

### Batch Transcription

Transcribe every audio/video file in `./audio-files` in one go; files already transcribed are skipped:

```bash
./transcribe-audio-files.sh                                              # CPU
GPUS=all MODEL=turbo WHISPER_LANGUAGE=Italian ./transcribe-audio-files.sh  # GPU
```

On Windows: `transcribe-audio-files.ps1`. All the options are in [docs/batch-transcription.md](docs/batch-transcription.md).

### Image Tags

| Tag | Size | |
|-----|------|---|
| `latest` | ~13 GB | GPU (PyTorch with CUDA); works on CPU too |
| `cpu` | ~3.5 GB | CPU only |
| `20260705`, `cpu-20260705`, … | | A specific build, to pin one |

Rebuilt on every push to `main` and on the first day of every month.

### Build It Yourself

Clone this repository, then:

```bash
docker build -t openai-whisper .                                      # GPU image
docker build --build-arg TORCH_VARIANT=cpu -t openai-whisper:cpu .    # CPU-only image
```

and use `openai-whisper` (or `openai-whisper:cpu`) in place of the published name. Docker Compose builds the image and mounts the two folders for you:

```bash
docker compose run --rm whisper-gpu whisper audio-file.mp3 --output_format txt
docker compose run --rm whisper-cpu whisper audio-file.mp3 --output_format txt
```

### Troubleshooting

- **`could not select device driver "" with capabilities: [[gpu]]`**: the NVIDIA Container Toolkit is missing (see Prerequisites), or use the CPU command.
- **Check that the container sees the GPU:** `docker run --rm --gpus all ghcr.io/manzolo/openai-whisper-docker nvidia-smi`

## License

This project is licensed under the [MIT License](LICENSE). The image bundles third-party software under its own licenses: [OpenAI Whisper](https://github.com/openai/whisper) (MIT), PyTorch (BSD-3), ffmpeg (from Ubuntu packages, LGPL/GPL), and Ubuntu. The GPU image also contains the NVIDIA CUDA and cuDNN libraries that PyTorch depends on: they are proprietary, distributed under NVIDIA's own license terms.

## References

- [OpenAI Whisper GitHub Repository](https://github.com/openai/whisper)
- [NVIDIA Container Toolkit Installation Guide](https://docs.nvidia.com/datacenter/cloud-native/container-toolkit/latest/install-guide.html)
- [Docker Official Website](https://docs.docker.com/get-docker/)

---

## 🧠 Local AI Lab

[![Local AI Lab](https://img.shields.io/badge/🧠_Local_AI_Lab-member-6e40c9?style=for-the-badge)](https://github.com/manzolo/local-ai-lab)

This project is part of **[manzolo's Local AI Lab](https://github.com/manzolo/local-ai-lab)** — a family of self-hosted AI projects (LLM, voice, vision & documents) that share the same conventions and can be wired together through the shared `local-ai-net` Docker network.

Explore the whole family: [`topic:local-ai`](https://github.com/search?q=user%3Amanzolo+topic%3Alocal-ai&type=repositories)
