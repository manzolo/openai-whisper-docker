#!/usr/bin/env bash
#
# Batch-transcribe every audio/video file in a folder with Whisper in Docker.
#
# Usage:  ./transcribe-audio-files.sh
#
# Environment variables (all optional):
#   INPUT_DIR         folder with the media files      (default: ./audio-files)
#   MODEL_CACHE_DIR   Whisper model cache              (default: ./models)
#   IMAGE_NAME        Docker image (default: the published one, ghcr.io/manzolo/openai-whisper-docker,
#                     :cpu or with GPUS :latest; a name without a registry, e.g.
#                     openai-whisper, is built from this repo if missing)
#   MODEL             Whisper model                    (default: small)
#   WHISPER_LANGUAGE  spoken language, e.g. Italian    (default: auto-detect)
#   OUTPUT_FORMAT     txt, vtt, srt, tsv, json or all  (default: txt)
#   MAX_PARALLEL      files transcribed at once        (default: 1)
#   GPUS              passed to `docker run --gpus`, e.g. all (default: none, CPU)
#   CONTAINER_USER    user the container runs as        (default: you, so that the
#                     transcripts are yours; 0:0 = root)
#
# A file is skipped when its transcript already exists, or when another run is
# working on it (<name>.whisper-lock directory next to it).
# Details and known limits: docs/batch-transcription.md

if [ -z "${BASH_VERSINFO:-}" ] || [ "${BASH_VERSINFO[0]}" -lt 4 ] ||
   { [ "${BASH_VERSINFO[0]}" -eq 4 ] && [ "${BASH_VERSINFO[1]}" -lt 4 ]; }; then
  echo "This script needs bash 4.4 or newer (found ${BASH_VERSION:-unknown}). On macOS: brew install bash" >&2
  exit 1
fi

set -euo pipefail

script_started_epoch="$(date +%s)"
script_started_at="$(date '+%Y-%m-%d %H:%M:%S %z')"
script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
input_dir="${INPUT_DIR:-"$script_dir/audio-files"}"
model_cache_dir="${MODEL_CACHE_DIR:-"$script_dir/models"}"
default_max_parallel=1
model="${MODEL:-small}"
language="${WHISPER_LANGUAGE:-}"
output_format="${OUTPUT_FORMAT:-txt}"
max_parallel="${MAX_PARALLEL:-$default_max_parallel}"
gpus="${GPUS:-}"
published_image="ghcr.io/manzolo/openai-whisper-docker"
if [[ -n "$gpus" ]]; then
  image_name="${IMAGE_NAME:-$published_image:latest}"
else
  image_name="${IMAGE_NAME:-$published_image:cpu}"
fi
container_user="${CONTAINER_USER:-$(id -u):$(id -g)}"

docker_gpu_args=()
if [[ -n "$gpus" ]]; then
  docker_gpu_args=(--gpus "$gpus")
fi

case "$output_format" in
  txt|vtt|srt|tsv|json) transcript_ext="$output_format" ;;
  # Whisper writes every format: the .txt marks the file as done.
  all) transcript_ext="txt" ;;
  *) echo "OUTPUT_FORMAT must be one of: txt, vtt, srt, tsv, json, all" >&2; exit 1 ;;
esac

supported_extensions=(
  mp3
  m4a
  wav
  flac
  ogg
  mp4
  mov
  mkv
  webm
  aac
  opus
  wma
  alac
  3gp
)

if ! [[ "$max_parallel" =~ ^[1-9][0-9]*$ ]]; then
  echo "MAX_PARALLEL must be a positive integer" >&2
  exit 1
fi

if ! command -v docker >/dev/null 2>&1; then
  echo "docker not found in PATH" >&2
  exit 1
fi

if [[ ! -d "$input_dir" ]]; then
  echo "Input directory not found: $input_dir" >&2
  exit 1
fi

mkdir -p "$model_cache_dir"

# Absolute paths: a relative one after `docker run -v` would name a Docker volume.
input_dir="$(cd "$input_dir" && pwd)"
model_cache_dir="$(cd "$model_cache_dir" && pwd)"

echo "Input directory: $input_dir"
echo "Model cache: $model_cache_dir"
echo "Whisper model: $model"
if [[ -n "$language" ]]; then
  echo "Language: $language"
else
  echo "Language: auto-detect"
fi
echo "Output format: $output_format"
echo "Max parallel jobs: $max_parallel"
echo "GPUs: ${gpus:-none (CPU)}"
echo "Docker image: $image_name"
echo "Script started at: $script_started_at"

if ! docker image inspect "$image_name" >/dev/null 2>&1; then
  if [[ "$image_name" == */* ]]; then
    echo "Pulling Docker image: $image_name"
    docker pull "$image_name"
  else
    echo "Building Docker image: $image_name"
    docker build -t "$image_name" "$script_dir"
  fi
fi

# The container runs as the caller, so the transcripts are theirs. That user must be
# able to write the model cache: an image built before this was supported cannot.
if [[ "$container_user" != 0 && "$container_user" != 0:* ]]; then
  if ! docker run --rm --user "$container_user" \
    -v "$model_cache_dir:/root/.cache/whisper" \
    "$image_name" test -w /root/.cache/whisper >/dev/null 2>&1; then
    echo "User $container_user cannot write the model cache inside $image_name." >&2
    echo "Either the image is too old to run as a normal user (update it: docker pull, or docker build)," >&2
    echo "or $model_cache_dir is not writable by that user." >&2
    echo "CONTAINER_USER=0:0 runs the container as root, as it used to." >&2
    exit 1
  fi
fi

processed=0
skipped=0
failed=0

human_duration() {
  local total_seconds="$1"
  local hours=$((total_seconds / 3600))
  local minutes=$(((total_seconds % 3600) / 60))
  local seconds=$((total_seconds % 60))
  printf '%02d:%02d:%02d' "$hours" "$minutes" "$seconds"
}

print_summary() {
  local total_elapsed=$(($(date +%s) - script_started_epoch))
  echo "Script finished at: $(date '+%Y-%m-%d %H:%M:%S %z')"
  echo "Done. Processed: $processed, skipped: $skipped, failed: $failed, total runtime: $(human_duration "$total_elapsed")"
}

find_expr=()
for ext in "${supported_extensions[@]}"; do
  if [[ ${#find_expr[@]} -gt 0 ]]; then
    find_expr+=( -o )
  fi
  find_expr+=( -iname "*.${ext}" )
done

file_list="$(mktemp)"
if ! find "$input_dir" -maxdepth 1 -type f \( "${find_expr[@]}" \) -print0 > "$file_list"; then
  rm -f "$file_list"
  echo "Cannot list the files in: $input_dir" >&2
  exit 1
fi
mapfile -d '' -t files < <(sort -z "$file_list")
rm -f "$file_list"

if [[ ${#files[@]} -eq 0 ]]; then
  echo "No supported audio/video files found in: $input_dir"
  print_summary
  exit 0
fi

# meeting.mp3 and meeting.wav would both write meeting.txt: refuse instead of losing one.
declare -A stem_owner=()
collisions=0
for input_file in "${files[@]}"; do
  base_name="$(basename "$input_file")"
  stem_key="stem:${base_name%.*}"
  if [[ -n "${stem_owner[$stem_key]:-}" ]]; then
    echo "${stem_owner[$stem_key]} and $base_name would write the same transcript (${base_name%.*}.$transcript_ext)" >&2
    collisions=$((collisions + 1))
  else
    stem_owner[$stem_key]="$base_name"
  fi
done
if [[ $collisions -gt 0 ]]; then
  echo "Rename the files above so that each one has its own name, then run again." >&2
  exit 1
fi

pending_base_names=()
pending_display_indexes=()

for i in "${!files[@]}"; do
  base_name="$(basename "${files[$i]}")"
  stem="${base_name%.*}"

  if [[ -f "$input_dir/$stem.$transcript_ext" ]]; then
    echo "Skipping $base_name because $stem.$transcript_ext already exists"
    skipped=$((skipped + 1))
    continue
  fi
  pending_base_names+=( "$base_name" )
  pending_display_indexes+=( "$((i + 1))" )
done

if [[ ${#pending_base_names[@]} -eq 0 ]]; then
  print_summary
  exit 0
fi

get_media_duration_label() {
  local base_name="$1"
  local duration_output duration_seconds

  duration_output="$(
    docker run --rm --user "$container_user" \
      -v "$input_dir:/app" \
      "$image_name" \
      ffprobe \
      -v error \
      -show_entries format=duration \
      -of default=noprint_wrappers=1:nokey=1 \
      "/app/$base_name" 2>/dev/null || true
  )"

  duration_output="${duration_output//$'\r'/}"
  duration_output="${duration_output//$'\n'/}"
  if [[ -z "$duration_output" ]]; then
    echo "unknown"
    return
  fi

  duration_seconds="${duration_output%.*}"
  if ! [[ "$duration_seconds" =~ ^[0-9]+$ ]]; then
    echo "unknown"
    return
  fi

  human_duration "$duration_seconds"
}

# Everything about a running job is kept here, in the parent: the worker only
# reports two numbers (seconds, exit code), and only the parent removes locks.
active_pids=()
active_result_files=()
active_base_names=()
active_lock_dirs=()
active_containers=()

forget_job() {
  local idx="$1"
  unset 'active_pids[idx]' 'active_result_files[idx]' 'active_base_names[idx]' \
    'active_lock_dirs[idx]' 'active_containers[idx]'
  active_pids=( "${active_pids[@]}" )
  active_result_files=( "${active_result_files[@]}" )
  active_base_names=( "${active_base_names[@]}" )
  active_lock_dirs=( "${active_lock_dirs[@]}" )
  active_containers=( "${active_containers[@]}" )
}

# On exit, Ctrl+C or SIGTERM: stop the containers still running, wait for their
# workers, and only then release the locks.
cleanup() {
  local idx pid tries
  trap - EXIT INT TERM
  for idx in "${!active_pids[@]}"; do
    pid="${active_pids[$idx]}"
    tries=0
    while kill -0 "$pid" 2>/dev/null; do
      docker rm -f "${active_containers[$idx]}" >/dev/null 2>&1 || true
      tries=$((tries + 1))
      if [[ $tries -ge 50 ]]; then
        kill "$pid" 2>/dev/null || true
        break
      fi
      sleep 0.2
    done
    wait "$pid" 2>/dev/null || true
    rm -f "${active_result_files[$idx]}"
    rm -rf "${active_lock_dirs[$idx]}"
  done
}

trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

start_job() {
  local queue_index="$1"
  local base_name="${pending_base_names[$queue_index]}"
  local display_index="${pending_display_indexes[$queue_index]}"
  local stem="${base_name%.*}"
  local lock_dir="$input_dir/$stem.whisper-lock"
  local container_name="whisper-batch-$$-$queue_index"
  local duration_label result_file

  if ! mkdir "$lock_dir" 2>/dev/null; then
    if [[ -d "$lock_dir" ]]; then
      echo "Skipping $base_name because lock exists: $lock_dir"
      skipped=$((skipped + 1))
    else
      echo "Failed $base_name: cannot create $lock_dir (is the folder writable?)" >&2
      failed=$((failed + 1))
    fi
    return
  fi

  # Another run may have transcribed this file while it was waiting in our queue.
  if [[ -f "$input_dir/$stem.$transcript_ext" ]]; then
    rm -rf "$lock_dir"
    echo "Skipping $base_name because $stem.$transcript_ext already exists"
    skipped=$((skipped + 1))
    return
  fi

  result_file="$(mktemp)"
  active_pids+=( "" )
  active_result_files+=( "$result_file" )
  active_base_names+=( "$base_name" )
  active_lock_dirs+=( "$lock_dir" )
  active_containers+=( "$container_name" )

  # Probed only now, for files that are really going to be transcribed.
  duration_label="$(get_media_duration_label "$base_name")"
  echo "[$display_index/${#files[@]}] Starting $base_name at $(date '+%Y-%m-%d %H:%M:%S %z') (duration $duration_label)"

  (
    trap - EXIT INT TERM
    job_started="${SECONDS}"
    whisper_args=(whisper "/app/$base_name" --model "$model" --output_dir /app --output_format "$output_format")
    if [[ -n "$language" ]]; then
      whisper_args+=(--language "$language")
    fi

    if docker run --rm --name "$container_name" --user "$container_user" "${docker_gpu_args[@]}" \
      -v "$model_cache_dir:/root/.cache/whisper" \
      -v "$input_dir:/app" \
      "$image_name" "${whisper_args[@]}"; then
      exit_code=0
    else
      exit_code=$?
    fi

    printf '%s\n%s\n' "$((SECONDS - job_started))" "$exit_code" > "$result_file"
  ) &

  active_pids[${#active_pids[@]} - 1]="$!"
}

reap_one_job() {
  local idx pid base_name stem file_elapsed exit_code

  while true; do
    for idx in "${!active_pids[@]}"; do
      pid="${active_pids[$idx]}"
      if ! kill -0 "$pid" 2>/dev/null; then
        wait "$pid" || true
        base_name="${active_base_names[$idx]}"
        stem="${base_name%.*}"

        file_elapsed=""
        exit_code=""
        { IFS= read -r file_elapsed && IFS= read -r exit_code; } < "${active_result_files[$idx]}" || true
        [[ "$file_elapsed" =~ ^[0-9]+$ ]] || file_elapsed=0
        [[ "$exit_code" =~ ^[0-9]+$ ]] || exit_code=1
        rm -f "${active_result_files[$idx]}"

        if [[ "$exit_code" != "0" ]]; then
          echo "Failed $base_name with exit code $exit_code" >&2
          failed=$((failed + 1))
        elif [[ ! -f "$input_dir/$stem.$transcript_ext" ]]; then
          # Whisper reports some errors (e.g. an unreadable file) and still exits with 0.
          echo "Failed $base_name: Whisper ended without writing $stem.$transcript_ext" >&2
          failed=$((failed + 1))
        else
          echo "Finished $base_name in $(human_duration "$file_elapsed")"
          processed=$((processed + 1))
        fi

        rm -rf "${active_lock_dirs[$idx]}"
        forget_job "$idx"
        return
      fi
    done

    sleep 1
  done
}

queue_index=0
while [[ $queue_index -lt ${#pending_base_names[@]} || ${#active_pids[@]} -gt 0 ]]; do
  while [[ $queue_index -lt ${#pending_base_names[@]} && ${#active_pids[@]} -lt $max_parallel ]]; do
    start_job "$queue_index"
    queue_index=$((queue_index + 1))
  done

  if [[ ${#active_pids[@]} -gt 0 ]]; then
    reap_one_job
  fi
done

print_summary

if [[ $failed -gt 0 ]]; then
  exit 1
fi
