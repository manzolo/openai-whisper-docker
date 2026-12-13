#!/usr/bin/env bash
#
# Transcribe one audio/video file with Whisper in Docker.
#
# Usage:  ./transcribe.sh FILE [whisper options...]
#
#   ./transcribe.sh interview.mp3
#   ./transcribe.sh ~/Music/talk.m4a --language Italian --output_format srt
#
# The transcript is written next to the file (FILE with .txt in place of its
# extension, unless --output_format says otherwise). The GPU is used when Docker
# can reach it, otherwise the smaller CPU image. Models are kept in ./models.
#
# Environment variables (all optional):
#   GPUS        all = use the GPU, none = CPU only   (default: automatic)
#   IMAGE_NAME  Docker image                         (default: the published one)

set -euo pipefail

usage() { awk 'NR > 2 && !/^#/ { exit } NR > 2 { sub(/^# ?/, ""); print }' "$0"; }

if [[ $# -lt 1 || "$1" == -h || "$1" == --help ]]; then
  usage
  [[ $# -ge 1 ]] && exit 0 || exit 2
fi

file="$1"; shift
if [[ ! -f "$file" ]]; then
  echo "File not found: $file" >&2
  exit 1
fi
if ! command -v docker >/dev/null 2>&1; then
  echo "docker not found: install it from https://docs.docker.com/get-docker/" >&2
  exit 1
fi

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
dir="$(cd "$(dirname "$file")" && pwd)"
name="$(basename "$file")"
models="$script_dir/models"
mkdir -p "$models"

for folder in "$dir" "$models"; do
  if [[ ! -w "$folder" ]]; then
    echo "Cannot write to $folder" >&2
    echo "If an earlier run made it root's: sudo chown -R \"\$(id -u):\$(id -g)\" \"$folder\"" >&2
    exit 1
  fi
done

# GPU or CPU: the NVIDIA runtime registered in Docker means the Container Toolkit is there.
gpus="${GPUS:-}"
if [[ -z "$gpus" ]]; then
  if docker info --format '{{json .Runtimes}}' 2>/dev/null | grep -q nvidia; then
    gpus=all
  else
    gpus=none
  fi
fi
published="ghcr.io/manzolo/openai-whisper-docker"
gpu_args=()
if [[ "$gpus" == none ]]; then
  image="${IMAGE_NAME:-$published:cpu}"
else
  image="${IMAGE_NAME:-$published:latest}"
  gpu_args=(--gpus "$gpus")
fi

# Plain text unless the caller chose a format; on CPU no FP16 (Whisper would warn
# and fall back to FP32 anyway).
format=txt
format_args=(--output_format txt)
fp16_args=()
[[ "$gpus" == none ]] && fp16_args=(--fp16 False)
args=("$@")
for ((i = 0; i < $#; i++)); do
  case "${args[i]}" in
    --output_format|-f) format="${args[i+1]:-}"; format_args=() ;;
    --output_format=*)  format="${args[i]#*=}";  format_args=() ;;
    --fp16|--fp16=*)    fp16_args=() ;;
  esac
done
[[ "$format" == all ]] && format=txt
transcript="$dir/${name%.*}.$format"

# Only a transcript written by this run counts, not one left by an earlier run:
# remember when the old one was written, if there is one.
marker=""
if [[ -e "$transcript" ]]; then
  marker="$(mktemp)"
  trap 'rm -f "$marker"' EXIT
  touch -r "$transcript" "$marker"
fi

echo "Transcribing $name on $([[ "$gpus" == none ]] && echo CPU || echo GPU) ($image)"
echo "The first run downloads the image and the model: it takes a while."

started=$(date +%s)
# ${a[@]+"${a[@]}"}: an empty array under set -u, also in the bash 3.2 of macOS.
docker run --rm ${gpu_args[@]+"${gpu_args[@]}"} --user "$(id -u):$(id -g)" \
  -v "$models:/root/.cache/whisper" \
  -v "$dir:/app" \
  "$image" whisper "/app/$name" ${format_args[@]+"${format_args[@]}"} ${fp16_args[@]+"${fp16_args[@]}"} "$@"

if [[ ! -s "$transcript" ]] || { [[ -n "$marker" ]] && [[ ! "$transcript" -nt "$marker" ]]; }; then
  echo "Whisper ended without writing $transcript (is $name a readable audio/video file?)" >&2
  exit 1
fi
echo "Done in $(( $(date +%s) - started )) s: $transcript"
