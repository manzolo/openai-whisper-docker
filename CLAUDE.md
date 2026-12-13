# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project Overview

Containerized deployment of OpenAI's Whisper automatic speech recognition (ASR) system. Provides both GPU and CPU execution modes through Docker and Docker Compose, based on Ubuntu 24.04 with Python 3.12.

## Build Commands

```bash
# Build Docker image
docker build -t openai-whisper .

# Build with Docker Compose (CPU profile)
docker compose --profile cpu build
```

## Running Whisper

**GPU Mode (requires NVIDIA GPU + Container Toolkit):**
```bash
docker compose run --rm whisper-gpu whisper audio-file.mp3 --output_format txt
```

**CPU Mode:**
```bash
docker compose run --rm whisper-cpu whisper audio-file.mp3 --output_format txt
```

**Direct Docker (GPU):**
```bash
docker run --gpus all -v ./models:/root/.cache/whisper -v ./audio-files:/app openai-whisper whisper audio-file.mp3 --output_format txt
```

## Single-File Script

`transcribe.sh FILE [whisper options]`: the newcomer's route. Mounts the file's folder, keeps models in `./models`, picks GPU (`docker info` lists the NVIDIA runtime) or the CPU image, runs as the caller, checks that a new transcript was written. Must keep working on the bash 3.2 of macOS. Tested in `tests/run-tests.sh single`.

## Batch Scripts

`transcribe-audio-files.sh` and `transcribe-audio-files.ps1` transcribe every media file in `./audio-files`
(queue, skip of already transcribed files, `*.whisper-lock` directories against concurrent runs). Options are
environment variables, documented in the README. The two scripts must stay equivalent: `tests/run-tests.sh`
runs the same scenarios on both against a fake `docker` (`tests/stubs/docker`); CI also runs the bash one
for real on the CPU image, on the two recordings in `tests/samples/`. Behaviour and known limits:
`docs/batch-transcription.md`. A change to one script goes into the other too, with its scenario in the tests.

```bash
tests/run-tests.sh          # bash + PowerShell (PowerShell skipped if pwsh is missing)
tests/run-tests.sh sh       # bash only
```

## Architecture

- **Dockerfile**: Ubuntu 24.04 base with Python 3, pip, ffmpeg, and openai-whisper package
- **docker-compose.yml**: Two service profiles (`gpu` and `cpu`) with identical volume mappings
- **Volume mounts**:
  - `./models` → `/root/.cache/whisper` (model cache persistence)
- **Non-root**: the image runs as any user (`--user "$(id -u):$(id -g)"`): `HOME` is fixed to `/root` and the cache is world-writable, so the mount path above stays the same. The bash batch script does it by default (`CONTAINER_USER`)
  - `./audio-files` → `/app` (working directory for input/output)

## Model Options

- `large-v3`: Most accurate, requires 10-15 GB VRAM
- `turbo` (large-v3-turbo): Memory-efficient, requires ~8 GB VRAM

## CI/CD

GitHub Actions workflow (`.github/workflows/docker-build-test.yml`) runs on pushes/PRs to main:
- Builds Docker image
- Verifies whisper, ffmpeg, and Python installations
- Builds Docker Compose CPU profile
