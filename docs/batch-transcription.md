# Batch transcription

`transcribe-audio-files.sh` (Linux/macOS, bash 4.4 or newer) and `transcribe-audio-files.ps1` (Windows)
transcribe every audio/video file found in `./audio-files`, one after the other or a few at a time.

```bash
./transcribe-audio-files.sh                                   # CPU, model "small", language auto-detected
GPUS=all MODEL=turbo WHISPER_LANGUAGE=Italian ./transcribe-audio-files.sh
OUTPUT_FORMAT=srt MAX_PARALLEL=2 ./transcribe-audio-files.sh
```

```powershell
$env:GPUS = "all"; $env:MODEL = "turbo"; .\transcribe-audio-files.ps1
```

Without building anything, with the published image (`:latest` for GPU, `:cpu` is much smaller):

```bash
IMAGE_NAME=ghcr.io/manzolo/openai-whisper-docker:cpu ./transcribe-audio-files.sh
```

## Options

All optional, set as environment variables.

| Variable | Default | Meaning |
|---|---|---|
| `IMAGE_NAME` | `openai-whisper` | Image to run. If it is not on the machine: a plain name is built from this repo, a name with a registry (`ghcr.io/…`) is pulled |
| `MODEL` | `small` | Whisper model |
| `WHISPER_LANGUAGE` | auto-detect | Spoken language, e.g. `Italian` |
| `OUTPUT_FORMAT` | `txt` | `txt`, `vtt`, `srt`, `tsv`, `json` or `all` |
| `MAX_PARALLEL` | `1` (`2` on Windows) | Files transcribed at the same time |
| `GPUS` | none (CPU) | Value for `docker run --gpus`, e.g. `all` |
| `INPUT_DIR`, `MODEL_CACHE_DIR` | `./audio-files`, `./models` | Bash script only |

## What to expect

- **Resuming.** A file is skipped when its transcript already exists, so an interrupted batch can simply
  be started again.
- **Two runs at once.** While a file is being transcribed a `<name>.whisper-lock` directory sits next to
  it: a second run skips that file instead of doing it twice.
- **Failures.** A file whose transcription fails, or for which Whisper ends without writing the
  transcript (it does so for unreadable files), is reported as failed and the script exits with an error.
  The other files are transcribed anyway.
- **Same name, different extension.** `meeting.mp3` and `meeting.wav` would write the same
  `meeting.txt`: the script stops and asks to rename one.
- **Ctrl+C.** The running containers are stopped and the locks released.

## Known limits

- The first time a model is used it is downloaded. With `MAX_PARALLEL` above 1 and an empty `./models`,
  several jobs download it together: run one file first, or start with `MAX_PARALLEL=1`.
- "Already transcribed" means "the transcript file exists". After a run with `OUTPUT_FORMAT=txt`, a run
  with `all` skips those files; a transcript left half-written by a crash is taken for good. Delete the
  file to have it done again.
- On Windows the lock is not strictly atomic: two runs started in the very same instant could pick the
  same file.
- Transcripts are written by the container, so on Linux they belong to `root`.
- A folder whose path contains `:` cannot be mounted with `docker run -v`.

## Tests

`tests/run-tests.sh` runs the same scenarios on both scripts against a fake `docker`
(`tests/stubs/docker`): it needs neither the image nor a model. The interruption scenario runs on the
bash script only. CI also runs the bash script for real on the CPU image, on the two short recordings
in `tests/samples/` (English and Italian, generated with eSpeak NG).
