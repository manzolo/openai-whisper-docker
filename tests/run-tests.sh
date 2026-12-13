#!/usr/bin/env bash
#
# Tests for transcribe-audio-files.sh, transcribe-audio-files.ps1 and transcribe.sh.
# They exercise the batch logic (queue, skip, locks, failures, exit codes) against
# a fake `docker` (tests/stubs/docker): no image needed, a few seconds per script.
# The same scenarios run on both scripts, except the interruption one (bash only).
#
# Usage:  tests/run-tests.sh [sh|ps1|single|all]      (default: all)
# The ps1 tests need PowerShell (`pwsh`): without it they are skipped, or fail
# when REQUIRE_PWSH=1.

set -uo pipefail

repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
which="${1:-all}"
failures=0
checks=0

ok()   { checks=$((checks + 1)); echo "  ok    $1"; }
fail() {
  checks=$((checks + 1)); failures=$((failures + 1)); echo "  FAIL  $1"
  local out; out="$(cat "$work/out" 2>/dev/null)"
  [[ -n "$out" ]] && echo "        | ${out//$'\n'/$'\n'        | }"
  return 0
}
check() { local name="$1"; shift; if "$@"; then ok "$name"; else fail "$name"; fi; }

# The options of the scripts and of the fake docker: never inherited from the
# caller's shell, or a test could write into somebody's real audio folder.
script_vars=(INPUT_DIR MODEL_CACHE_DIR IMAGE_NAME MODEL WHISPER_LANGUAGE OUTPUT_FORMAT MAX_PARALLEL GPUS
  CONTAINER_USER FAKE_SLEEP FAKE_FAIL FAKE_SILENT FAKE_NO_IMAGE FAKE_OLD_IMAGE FAKE_GPU)
clean_env=(env)
for name in "${script_vars[@]}"; do clean_env+=( -u "$name" ); done

# --- one sandbox per scenario -------------------------------------------------
new_sandbox() {
  work="$(mktemp -d)"
  mkdir -p "$work/audio-files" "$work/state"
  cp "$repo/transcribe-audio-files.sh" "$repo/transcribe-audio-files.ps1" "$work/"
  : > "$work/audio-files/one.mp3"
  : > "$work/audio-files/two.WAV"
  : > "$work/audio-files/notes.md"          # not a media file: must be ignored
  export FAKE_DOCKER_LOG="$work/docker.log" FAKE_DOCKER_STATE="$work/state"
  : > "$FAKE_DOCKER_LOG"
}

script_cmd() {
  if [[ "$impl" == sh ]]; then cmd=(bash "$work/transcribe-audio-files.sh")
  else cmd=(pwsh -NoProfile -NonInteractive -File "$work/transcribe-audio-files.ps1"); fi
}

# run_script VAR=value...   -> output in $work/out, exit code in $rc
run_script() {
  local cmd; script_cmd
  "${clean_env[@]}" PATH="$repo/tests/stubs:$PATH" "$@" "${cmd[@]}" > "$work/out" 2>&1
  rc=$?
}

out_has()      { grep -qF -- "$1" "$work/out"; }
log_count()    { grep -c -- "$1" "$FAKE_DOCKER_LOG" || true; }
no_locks()     { ! compgen -G "$work/audio-files/*.whisper-lock" > /dev/null; }
has_file()     { [[ -s "$work/audio-files/$1" ]]; }
max_parallel() { cat "$work/state/max" 2>/dev/null || echo 0; }

run_suite() {
  impl="$1"
  echo "== transcribe-audio-files.$impl"

  echo " first run, default format"
  new_sandbox; run_script
  check "exit code 0" test "$rc" -eq 0
  check "both media files transcribed" out_has "Done. Processed: 2, skipped: 0, failed: 0"
  check "one.txt written" has_file one.txt
  check "two.txt written (extension match is case-insensitive)" has_file two.txt
  check "notes.md ignored" test "$(log_count 'notes')" -eq 0
  check "language auto-detected by default" test "$(log_count '--language')" -eq 0
  check "no GPU requested by default" test "$(log_count '--gpus')" -eq 0
  check "image neither built nor pulled when present" test "$(log_count '^build\|^pull')" -eq 0
  check "no lock left behind" no_locks

  echo " second run: nothing to do"
  : > "$FAKE_DOCKER_LOG"; run_script
  check "both files skipped" out_has "Done. Processed: 0, skipped: 2"
  check "whisper not started again" test "$(log_count ' whisper ')" -eq 0
  check "duration not probed for skipped files" test "$(log_count ' ffprobe ')" -eq 0
  rm -rf "$work"

  echo " OUTPUT_FORMAT=srt"
  new_sandbox; run_script OUTPUT_FORMAT=srt
  check "one.srt written" has_file one.srt
  : > "$FAKE_DOCKER_LOG"; run_script OUTPUT_FORMAT=srt
  check "second run skips on the .srt, not on a .txt" out_has "Done. Processed: 0, skipped: 2"
  check "whisper not started again" test "$(log_count ' whisper ')" -eq 0
  rm -rf "$work"

  echo " OUTPUT_FORMAT=all"
  new_sandbox; run_script OUTPUT_FORMAT=all
  for ext in txt vtt srt tsv json; do
    check "one.$ext and two.$ext written" test -s "$work/audio-files/one.$ext" -a -s "$work/audio-files/two.$ext"
  done
  run_script OUTPUT_FORMAT=all
  check "second run skips" out_has "Done. Processed: 0, skipped: 2"
  rm -rf "$work"

  echo " invalid OUTPUT_FORMAT"
  new_sandbox; run_script OUTPUT_FORMAT=../x
  check "refused" test "$rc" -ne 0
  check "nothing started" test "$(log_count ' whisper ')" -eq 0
  rm -rf "$work"

  echo " every file locked by another run"
  new_sandbox; mkdir "$work/audio-files/one.whisper-lock" "$work/audio-files/two.whisper-lock"
  run_script
  check "exit code 0, no crash" test "$rc" -eq 0
  check "both files skipped" out_has "Done. Processed: 0, skipped: 2"
  check "the other run's locks are untouched" test -d "$work/audio-files/one.whisper-lock" -a -d "$work/audio-files/two.whisper-lock"
  check "duration not probed for locked files" test "$(log_count ' ffprobe ')" -eq 0
  rm -rf "$work"

  echo " one file locked, the other free"
  new_sandbox; mkdir "$work/audio-files/one.whisper-lock"
  run_script MAX_PARALLEL=2
  check "one transcribed, one skipped" out_has "Done. Processed: 1, skipped: 1"
  check "two.txt written" has_file two.txt
  check "the other run's lock is untouched" test -d "$work/audio-files/one.whisper-lock"
  rm -rf "$work"

  echo " two files that would write the same transcript"
  new_sandbox; : > "$work/audio-files/one.wav"
  run_script
  check "refused" test "$rc" -ne 0
  check "both names in the message" out_has "one.mp3 and one.wav"
  check "nothing started" test "$(log_count ' whisper ')" -eq 0
  rm -rf "$work"

  echo " file name with spaces and quotes"
  new_sandbox; : > "$work/audio-files/my talk (part 1) 'x'.m4a"
  run_script
  check "transcribed" has_file "my talk (part 1) 'x'.txt"
  check "all three transcribed" out_has "Done. Processed: 3, skipped: 0, failed: 0"
  rm -rf "$work"

  echo " language"
  new_sandbox; run_script WHISPER_LANGUAGE=Italian LANGUAGE=it:en
  check "WHISPER_LANGUAGE is passed to whisper" test "$(log_count '--language Italian')" -eq 2
  check "the system LANGUAGE variable is not" test "$(log_count 'it:en')" -eq 0
  rm -rf "$work"

  echo " GPUS=all"
  new_sandbox; run_script GPUS=all
  check "--gpus all passed to both transcriptions" test "$(log_count '--gpus all .* whisper ')" -eq 2
  check "both transcribed" out_has "Done. Processed: 2, skipped: 0"
  rm -rf "$work"

  echo " image missing"
  new_sandbox; run_script FAKE_NO_IMAGE=1
  check "default on CPU: the published :cpu image is pulled" \
    test "$(log_count '^pull ghcr.io/manzolo/openai-whisper-docker:cpu$')" -eq 1
  check "default: nothing is built" test "$(log_count '^build')" -eq 0
  check "transcriptions run on that image" test "$(log_count ' ghcr.io/manzolo/openai-whisper-docker:cpu whisper ')" -eq 2
  rm -rf "$work"
  new_sandbox; run_script FAKE_NO_IMAGE=1 GPUS=all
  check "default with GPUS: the published :latest image is pulled" \
    test "$(log_count '^pull ghcr.io/manzolo/openai-whisper-docker:latest$')" -eq 1
  rm -rf "$work"
  new_sandbox; run_script FAKE_NO_IMAGE=1 IMAGE_NAME=openai-whisper
  check "local name: built" test "$(log_count '^build -t openai-whisper ')" -eq 1
  check "local name: not pulled" test "$(log_count '^pull')" -eq 0
  rm -rf "$work"
  new_sandbox; run_script FAKE_NO_IMAGE=1 IMAGE_NAME=ghcr.io/example/whisper:latest
  check "registry name: pulled" test "$(log_count '^pull ghcr.io/example/whisper:latest')" -eq 1
  check "registry name: not built" test "$(log_count '^build')" -eq 0
  rm -rf "$work"

  if [[ "$impl" == sh ]]; then
    echo " container user (bash script only)"
    new_sandbox; run_script
    check "by default the container runs as the caller" \
      test "$(log_count "--user $(id -u):$(id -g) .* whisper ")" -eq 2
    rm -rf "$work"
    new_sandbox; run_script CONTAINER_USER=1234:5678
    check "CONTAINER_USER is passed to the transcriptions" test "$(log_count '--user 1234:5678 .* whisper ')" -eq 2
    check "and the model cache is probed once as that user" test "$(log_count '--user 1234:5678 .* test -w ')" -eq 1
    rm -rf "$work"
    new_sandbox; run_script CONTAINER_USER=1234:5678 FAKE_OLD_IMAGE=1
    check "image that cannot write as that user: exit code not 0" test "$rc" -ne 0
    check "the message says how to go on" out_has "CONTAINER_USER=0:0"
    check "nothing is transcribed" test "$(log_count ' whisper ')" -eq 0
    check "no lock left behind" no_locks
    rm -rf "$work"
    new_sandbox; run_script CONTAINER_USER=0:0 FAKE_OLD_IMAGE=1
    check "as root the probe is skipped and the files are transcribed" out_has "Done. Processed: 2, skipped: 0, failed: 0"
    check "root is asked for explicitly" test "$(log_count '--user 0:0 .* whisper ')" -eq 2
    rm -rf "$work"
  fi

  echo " a transcription fails"
  new_sandbox; run_script FAKE_FAIL=one.mp3
  check "exit code is not 0" test "$rc" -ne 0
  check "the failure names the file" out_has "Failed one.mp3"
  check "whisper's own error is shown" out_has "fake whisper: cannot decode one.mp3"
  check "counted as failed" out_has "Done. Processed: 1, skipped: 0, failed: 1"
  check "the other file is still transcribed" has_file two.txt
  check "no lock left behind" no_locks
  rm -rf "$work"

  echo " whisper exits with 0 but writes nothing"
  new_sandbox; run_script FAKE_SILENT=one.mp3
  check "exit code is not 0" test "$rc" -ne 0
  check "reported as a failure" out_has "ended without writing one.txt"
  check "counted as failed, not processed" out_has "Done. Processed: 1, skipped: 0, failed: 1"
  check "no lock left behind" no_locks
  rm -rf "$work"

  if [[ "$(id -u)" -ne 0 ]]; then
    echo " input folder not writable"
    new_sandbox; chmod a-w "$work/audio-files"
    run_script
    check "exit code is not 0" test "$rc" -ne 0
    check "reported as a failure, not as a lock" out_has "cannot create"
    check "counted as failed" out_has "skipped: 0, failed: 2"
    chmod u+w "$work/audio-files"; rm -rf "$work"
  else
    echo " input folder not writable: SKIPPED (running as root)"
  fi

  echo " one job at a time"
  new_sandbox; run_script MAX_PARALLEL=1 FAKE_SLEEP=1
  check "both transcribed" out_has "Done. Processed: 2, skipped: 0"
  check "never two transcriptions together" test "$(max_parallel)" -eq 1
  rm -rf "$work"

  echo " parallel run"
  new_sandbox; : > "$work/audio-files/three.ogg"
  run_script MAX_PARALLEL=2 FAKE_SLEEP=2
  check "all three transcribed" out_has "Done. Processed: 3, skipped: 0"
  check "two transcriptions together, never three" test "$(max_parallel)" -eq 2
  check "no lock left behind" no_locks
  rm -rf "$work"

  echo " invalid MAX_PARALLEL"
  new_sandbox; run_script MAX_PARALLEL=zero
  check "refused" test "$rc" -ne 0
  check "nothing started" test "$(log_count ' whisper ')" -eq 0
  rm -rf "$work"

  if [[ "$impl" == sh ]]; then
    echo " interrupted run (SIGTERM)"
    new_sandbox
    local cmd fake_pid; script_cmd
    "${clean_env[@]}" PATH="$repo/tests/stubs:$PATH" FAKE_SLEEP=30 "${cmd[@]}" > "$work/out" 2>&1 &
    pid=$!
    for _ in $(seq 100); do compgen -G "$work/state/*.pid" > /dev/null && break; sleep 0.1; done
    fake_pid="$(cat "$work"/state/*.pid 2>/dev/null | head -1)"
    check "a transcription is running" test -n "$fake_pid"
    check "its lock is held" test "$(compgen -G "$work/audio-files/*.whisper-lock" | wc -l)" -eq 1
    kill -TERM "$pid"; wait "$pid" 2>/dev/null
    check "the running container is stopped" bash -c "! kill -0 ${fake_pid:-0} 2>/dev/null"
    check "docker rm -f was used for it" test "$(log_count '^rm -f whisper-batch-')" -ge 1
    check "lock released" no_locks
    check "no transcript appears afterwards" bash -c "! compgen -G '$work/audio-files/*.txt' > /dev/null"
    check "the second file was never started" test "$(log_count ' whisper ')" -eq 1
    rm -rf "$work"
  fi
}

case "$which" in sh|ps1|single|all) ;; *) echo "usage: $0 [sh|ps1|single|all]" >&2; exit 2 ;; esac

# --- transcribe.sh: one file ---------------------------------------------------
run_single() {
  "${clean_env[@]}" PATH="$repo/tests/stubs:$PATH" "$@" > "$work/out" 2>&1
  rc=$?
}

single_suite() {
  echo "== transcribe.sh"
  local s="$repo/transcribe.sh" me; me="$(id -u):$(id -g)"

  echo " no argument"
  new_sandbox; run_single bash "$s"
  check "exit code 2" test "$rc" -eq 2
  check "usage shown" out_has "Usage:  ./transcribe.sh FILE"
  check "usage shown whole" out_has "IMAGE_NAME  Docker image"
  rm -rf "$work"

  echo " file not found"
  new_sandbox; run_single bash "$s" "$work/nope.mp3"
  check "exit code not 0" test "$rc" -ne 0
  check "says so" out_has "File not found"
  check "docker not started" test "$(log_count 'run ')" -eq 0
  rm -rf "$work"

  echo " plain run, no GPU in Docker"
  new_sandbox; run_single bash "$s" "$work/audio-files/one.mp3"
  check "exit code 0" test "$rc" -eq 0
  check "one.txt next to the file" has_file one.txt
  check "CPU image, txt, no FP16" test "$(log_count ' ghcr.io/manzolo/openai-whisper-docker:cpu whisper /app/one.mp3 --output_format txt --fp16 False$')" -eq 1
  check "no --gpus" test "$(log_count '--gpus')" -eq 0
  check "runs as the caller" test "$(log_count "--user $me ")" -eq 1
  check "the file's folder is mounted" test "$(log_count "-v $work/audio-files:/app ")" -eq 1
  check "the done line names the transcript" out_has "$work/audio-files/one.txt"
  rm -rf "$work"

  echo " GPU available"
  new_sandbox; run_single FAKE_GPU=1 bash "$s" "$work/audio-files/one.mp3"
  check "--gpus all on the :latest image" test "$(log_count '--gpus all .* ghcr.io/manzolo/openai-whisper-docker:latest whisper ')" -eq 1
  check "FP16 left alone on GPU" test "$(log_count 'fp16')" -eq 0
  rm -rf "$work"
  new_sandbox; run_single FAKE_GPU=1 GPUS=none bash "$s" "$work/audio-files/one.mp3"
  check "GPUS=none forces the CPU image" test "$(log_count '--gpus')" -eq 0
  check "on :cpu" test "$(log_count ':cpu whisper ')" -eq 1
  rm -rf "$work"

  echo " whisper options"
  new_sandbox; run_single bash "$s" "$work/audio-files/one.mp3" --language Italian --output_format srt
  check "passed on" test "$(log_count 'whisper /app/one.mp3 --fp16 False --language Italian --output_format srt$')" -eq 1
  check "the default txt is dropped" test "$(log_count 'output_format txt')" -eq 0
  check "one.srt written, checked as the transcript" has_file one.srt
  check "exit code 0" test "$rc" -eq 0
  rm -rf "$work"

  echo " file in another folder, name with spaces, called from elsewhere"
  new_sandbox; mkdir -p "$work/my music"; : > "$work/my music/my talk 'x'.m4a"
  (cd / && run_single bash "$s" "$work/my music/my talk 'x'.m4a")
  check "transcript next to it" test -s "$work/my music/my talk 'x'.txt"
  check "models stay in the repo" test "$(log_count "-v $repo/models:/root/.cache/whisper ")" -eq 1
  rm -rf "$work"

  echo " failures"
  new_sandbox; run_single FAKE_FAIL=one.mp3 bash "$s" "$work/audio-files/one.mp3"
  check "whisper error: exit code not 0" test "$rc" -ne 0
  check "whisper's message shown" out_has "fake whisper: cannot decode one.mp3"
  rm -rf "$work"
  new_sandbox; echo old > "$work/audio-files/one.txt"; touch -d '1 hour ago' "$work/audio-files/one.txt"
  run_single FAKE_SILENT=one.mp3 bash "$s" "$work/audio-files/one.mp3"
  check "exit 0 without output: exit code not 0, an old one.txt does not count" test "$rc" -ne 0
  check "says so" out_has "ended without writing"
  rm -rf "$work"
  if [[ "$(id -u)" -ne 0 ]]; then
    new_sandbox; chmod a-w "$work/audio-files"
    run_single bash "$s" "$work/audio-files/one.mp3"
    check "folder not writable: exit code not 0" test "$rc" -ne 0
    check "says how to fix it" out_has "sudo chown"
    check "docker not started" test "$(log_count 'run ')" -eq 0
    chmod u+w "$work/audio-files"; rm -rf "$work"
  fi
}

[[ "$which" == sh || "$which" == all ]] && run_suite sh
[[ "$which" == single || "$which" == all ]] && single_suite

if [[ "$which" == ps1 || "$which" == all ]]; then
  if command -v pwsh > /dev/null 2>&1; then
    run_suite ps1
  elif [[ "${REQUIRE_PWSH:-0}" == 1 || "$which" == ps1 ]]; then
    echo "pwsh not found" >&2; failures=$((failures + 1))
  else
    echo "== transcribe-audio-files.ps1: SKIPPED (pwsh not found)"
  fi
fi

echo
echo "$checks checks, $failures failed"
[[ $failures -eq 0 ]]
