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

No build needed: the image is published on GitHub Container Registry.

1. Create the two folders and put your audio files in the first one: `mkdir -p audio-files models`
2. Run one of the commands below from the folder that contains them
3. Find the transcript next to the audio file, in `audio-files/`

**CPU:**
```bash
docker run --rm -v ${PWD}/models:/root/.cache/whisper -v ${PWD}/audio-files:/app ghcr.io/manzolo/openai-whisper-docker:cpu whisper audio-file.mp3 --model turbo --language Italian --output_dir /app --output_format txt
```

**GPU:**
```bash
docker run --rm --gpus all -v ${PWD}/models:/root/.cache/whisper -v ${PWD}/audio-files:/app ghcr.io/manzolo/openai-whisper-docker:latest whisper audio-file.mp3 --device cuda --model turbo --language Italian --output_dir /app --output_format txt
```

> **Note:** the first run takes a while: Whisper downloads the selected model (~1.6 GB for `turbo`, ~3 GB for `large-v3`) into `models/` before transcribing. The following runs reuse it and start right away.

## Usage

### Image Tags

| Tag | Size | Use |
|-----|------|-----|
| `latest` | ~13 GB | GPU (PyTorch with CUDA); works on CPU too |
| `cpu` | ~3.5 GB | CPU only |
| `20260705`, `cpu-20260705`, … | | A specific build, if you want to pin one |

The images are rebuilt on every push to `main` and on the first day of every month.

### Transcripts Owned by Your User (Linux)

By default the container runs as `root`, and so the transcripts belong to `root`. Add `--user` right after `docker run` (or `docker compose run`) to have them belong to you:

```bash
docker run --rm --user "$(id -u):$(id -g)" -v ${PWD}/models:/root/.cache/whisper -v ${PWD}/audio-files:/app ghcr.io/manzolo/openai-whisper-docker:cpu whisper audio-file.mp3 --model turbo --output_dir /app --output_format txt
```

`models/` and `audio-files/` must belong to you: if an earlier run created them as `root`, run `sudo chown -R "$(id -u):$(id -g)" models audio-files` once. On Windows and macOS, Docker Desktop already gives the files to your user.

### Batch Transcription

Transcribe every audio/video file in `./audio-files` in one go; files already transcribed are skipped:

```bash
./transcribe-audio-files.sh                                              # CPU
GPUS=all MODEL=turbo WHISPER_LANGUAGE=Italian ./transcribe-audio-files.sh  # GPU
```

On Windows: `transcribe-audio-files.ps1`. All the options are in [docs/batch-transcription.md](docs/batch-transcription.md).

### Build It Yourself

Clone this repository, then:

```bash
docker build -t openai-whisper .                                      # GPU image
docker build --build-arg TORCH_VARIANT=cpu -t openai-whisper:cpu .    # CPU-only image
```

and use `openai-whisper` (or `openai-whisper:cpu`) in place of the published name in the commands above.

With Docker Compose, which builds the image and mounts `./models` and `./audio-files` for you:

```bash
docker compose run --rm whisper-gpu whisper audio-file.mp3 --device cuda --model turbo --language Italian --output_dir /app --output_format txt
docker compose run --rm whisper-cpu whisper audio-file.mp3 --model turbo --language Italian --output_dir /app --output_format txt
```

## Volume Mounts

| Local Path | Container Path | Description |
|------------|----------------|-------------|
| `./models` | `/root/.cache/whisper` | Cached Whisper models (persisted between runs) |
| `./audio-files` | `/app` | Input audio files and output transcriptions |

## Models

| Model | VRAM Required | Description |
|-------|---------------|-------------|
| `large-v3` | 10-15 GB | Most accurate, recommended for powerful GPUs |
| `turbo` | ~8 GB | Memory-efficient, near-comparable accuracy |

## Useful Commands

Check GPU information:
```bash
docker run --rm --gpus all ghcr.io/manzolo/openai-whisper-docker:latest nvidia-smi
```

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
