# Batch-transcribe every audio/video file in .\audio-files with Whisper in Docker.
#
# Usage:  .\transcribe-audio-files.ps1
#
# Environment variables (all optional):
#   IMAGE_NAME        Docker image (default: the published one, ghcr.io/manzolo/openai-whisper-docker,
#                     :cpu or with GPUS :latest; a name without a registry, e.g.
#                     openai-whisper, is built from this repo if missing)
#   MODEL             Whisper model                    (default: small)
#   WHISPER_LANGUAGE  spoken language, e.g. Italian    (default: auto-detect)
#   OUTPUT_FORMAT     txt, vtt, srt, tsv, json or all  (default: txt)
#   MAX_PARALLEL      files transcribed at once        (default: 2)
#   GPUS              passed to `docker run --gpus`, e.g. all (default: none, CPU)
#
# A file is skipped when its transcript already exists, or when another run is
# working on it (<name>.whisper-lock directory next to it).
# Details and known limits: docs/batch-transcription.md

$ErrorActionPreference = "Stop"

$scriptStartedAt = Get-Date

$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$inputDir = Join-Path $scriptDir "audio-files"
$modelCacheDir = Join-Path $scriptDir "models"
$defaultMaxParallel = 2
$model = if ($env:MODEL) { $env:MODEL } else { "small" }
$language = if ($env:WHISPER_LANGUAGE) { $env:WHISPER_LANGUAGE } else { "" }
$outputFormat = if ($env:OUTPUT_FORMAT) { $env:OUTPUT_FORMAT } else { "txt" }
$maxParallelRaw = if ($env:MAX_PARALLEL) { $env:MAX_PARALLEL } else { $defaultMaxParallel.ToString() }
$gpus = if ($env:GPUS) { $env:GPUS } else { "" }
$publishedImage = "ghcr.io/manzolo/openai-whisper-docker"
$imageName = if ($env:IMAGE_NAME) { $env:IMAGE_NAME } elseif ($gpus) { "${publishedImage}:latest" } else { "${publishedImage}:cpu" }
if (@("txt", "vtt", "srt", "tsv", "json", "all") -notcontains $outputFormat) {
  throw "OUTPUT_FORMAT must be one of: txt, vtt, srt, tsv, json, all"
}
# With OUTPUT_FORMAT=all Whisper writes every format: the .txt marks the file as done.
$transcriptExt = if ($outputFormat -eq "all") { "txt" } else { $outputFormat }

$supportedExtensions = @(
  ".mp3",
  ".m4a",
  ".wav",
  ".flac",
  ".ogg",
  ".mp4",
  ".mov",
  ".mkv",
  ".webm",
  ".aac",
  ".opus",
  ".wma",
  ".alac",
  ".3gp"
)

function Format-Hms {
  param([int]$TotalSeconds)

  $hours = [int][Math]::Floor($TotalSeconds / 3600)
  $minutes = [int][Math]::Floor(($TotalSeconds % 3600) / 60)
  $seconds = [int]($TotalSeconds % 60)
  return ("{0:D2}:{1:D2}:{2:D2}" -f $hours, $minutes, $seconds)
}

function Format-Timestamp {
  param([datetime]$DateTime)

  return $DateTime.ToString("yyyy-MM-dd HH:mm:ss zzz")
}

function Get-MediaDurationLabel {
  param(
    [string]$ImageName,
    [string]$InputMount,
    [string]$BaseName
  )

  $ffprobeArgs = @(
    "run",
    "--rm",
    "-v", "${InputMount}:/app",
    $ImageName,
    "ffprobe",
    "-v", "error",
    "-show_entries", "format=duration",
    "-of", "default=noprint_wrappers=1:nokey=1",
    "/app/$BaseName"
  )

  try {
    $durationOutput = (& docker @ffprobeArgs 2>$null | Out-String).Trim()
    if ([string]::IsNullOrWhiteSpace($durationOutput)) {
      return "unknown"
    }

    $durationSeconds = 0.0
    if (-not [double]::TryParse($durationOutput, [System.Globalization.NumberStyles]::Float, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$durationSeconds)) {
      return "unknown"
    }

    return (Format-Hms -TotalSeconds ([int][Math]::Round($durationSeconds)))
  }
  catch {
    return "unknown"
  }
}

function Remove-LockDirectory {
  param([string]$LockPath)

  if (Test-Path -LiteralPath $LockPath) {
    Remove-Item -LiteralPath $LockPath -Recurse -Force -ErrorAction SilentlyContinue
  }
}

$maxParallel = 0
if (-not [int]::TryParse($maxParallelRaw, [ref]$maxParallel) -or $maxParallel -lt 1) {
  throw "MAX_PARALLEL must be a positive integer"
}

if (-not (Get-Command docker -ErrorAction SilentlyContinue)) {
  throw "docker not found in PATH"
}

if (-not (Test-Path -LiteralPath $inputDir)) {
  throw "Input directory not found: $inputDir"
}

New-Item -ItemType Directory -Force -Path $modelCacheDir | Out-Null

$inputMount = ((Resolve-Path -LiteralPath $inputDir).Path -replace '\\', '/')
$modelMount = ((Resolve-Path -LiteralPath $modelCacheDir).Path -replace '\\', '/')

Write-Host "Input directory: $inputDir"
Write-Host "Model cache: $modelCacheDir"
Write-Host "Whisper model: $model"
Write-Host ("Language: {0}" -f $(if ($language) { $language } else { "auto-detect" }))
Write-Host "Output format: $outputFormat"
Write-Host "Max parallel jobs: $maxParallel"
Write-Host ("GPUs: {0}" -f $(if ($gpus) { $gpus } else { "none (CPU)" }))
Write-Host "Docker image: $imageName"
Write-Host ("Script started at: {0}" -f (Format-Timestamp -DateTime $scriptStartedAt))

$imageExists = $true
try {
  & docker image inspect $imageName 1>$null 2>$null
  $imageExists = ($LASTEXITCODE -eq 0)
}
catch {
  $imageExists = $false
}

if (-not $imageExists) {
  if ($imageName.Contains("/")) {
    Write-Host "Pulling Docker image: $imageName"
    & docker pull $imageName
    if ($LASTEXITCODE -ne 0) {
      throw "Docker pull failed with exit code $LASTEXITCODE"
    }
  }
  else {
    Write-Host "Building Docker image: $imageName"
    & docker build -t $imageName $scriptDir
    if ($LASTEXITCODE -ne 0) {
      throw "Docker build failed with exit code $LASTEXITCODE"
    }
  }
}

$processed = 0
$skipped = 0
$failed = @()

function Write-Summary {
  $scriptFinishedAt = Get-Date
  $totalElapsedSeconds = [int][Math]::Round(($scriptFinishedAt - $scriptStartedAt).TotalSeconds)
  Write-Host ("Script finished at: {0}" -f (Format-Timestamp -DateTime $scriptFinishedAt))
  Write-Host ("Done. Processed: {0}, skipped: {1}, failed: {2}, total runtime: {3}" -f $processed, $skipped, $failed.Count, (Format-Hms -TotalSeconds $totalElapsedSeconds))
}

$files = @(Get-ChildItem -LiteralPath $inputDir -File |
  Where-Object { $supportedExtensions -contains $_.Extension.ToLowerInvariant() } |
  Sort-Object Name)

if ($files.Count -eq 0) {
  Write-Host "No supported audio/video files found in: $inputDir"
  Write-Summary
  exit 0
}

# meeting.mp3 and meeting.wav would both write meeting.txt: refuse instead of losing one.
$collisions = @($files | Group-Object { [System.IO.Path]::GetFileNameWithoutExtension($_.Name) } | Where-Object { $_.Count -gt 1 })
if ($collisions.Count -gt 0) {
  foreach ($group in $collisions) {
    $names = ($group.Group | ForEach-Object { $_.Name }) -join " and "
    Write-Host "$names would write the same transcript ($($group.Name).$transcriptExt)"
  }
  throw "Rename the files above so that each one has its own name, then run again."
}

$queue = [System.Collections.Queue]::new()
$activeJobs = @()
# Every lock this run has taken and not yet released: the finally block removes them all.
$ownedLocks = [System.Collections.Generic.List[string]]::new()

for ($i = 0; $i -lt $files.Count; $i++) {
  $baseName = $files[$i].Name
  $stem = [System.IO.Path]::GetFileNameWithoutExtension($baseName)
  $transcriptPath = Join-Path $inputDir ($stem + "." + $transcriptExt)

  if (Test-Path -LiteralPath $transcriptPath) {
    Write-Host "Skipping $baseName because $stem.$transcriptExt already exists"
    $skipped++
    continue
  }

  $queue.Enqueue([pscustomobject]@{
      Index          = $i + 1
      BaseName       = $baseName
      Stem           = $stem
      TranscriptPath = $transcriptPath
      LockPath       = Join-Path $inputDir ($stem + ".whisper-lock")
      ContainerName  = "whisper-batch-$PID-$i"
    })
}

if ($queue.Count -eq 0) {
  Write-Summary
  exit 0
}

$jobScript = {
  param(
    [string]$ImageName,
    [string]$ModelMount,
    [string]$InputMount,
    [string]$BaseName,
    [string]$Model,
    [string]$OutputFormat,
    [string]$Language,
    [string]$Gpus,
    [string]$ContainerName
  )

  $ErrorActionPreference = "Continue"
  $PSNativeCommandUseErrorActionPreference = $false
  $fileStartedAt = Get-Date
  $dockerArgs = @("run", "--rm", "--name", $ContainerName)
  if (-not [string]::IsNullOrWhiteSpace($Gpus)) {
    $dockerArgs += @("--gpus", $Gpus)
  }
  $dockerArgs += @(
    "-v", "${ModelMount}:/root/.cache/whisper",
    "-v", "${InputMount}:/app",
    $ImageName,
    "whisper",
    "/app/$BaseName",
    "--model", $Model,
    "--output_dir", "/app",
    "--output_format", $OutputFormat
  )

  if (-not [string]::IsNullOrWhiteSpace($Language)) {
    $dockerArgs += @("--language", $Language)
  }

  $exitCode = -1
  $errorMessage = $null
  $output = ""
  try {
    # Kept, not shown: it is printed only if the transcription fails.
    $output = (& docker @dockerArgs 2>&1 | Out-String)
    $exitCode = $LASTEXITCODE
  }
  catch {
    $errorMessage = $_.Exception.Message
  }

  [pscustomobject]@{
    ExitCode       = $exitCode
    ElapsedSeconds = [int][Math]::Round(((Get-Date) - $fileStartedAt).TotalSeconds)
    ErrorMessage   = $errorMessage
    Output         = $output
  }
}

try {
  while ($queue.Count -gt 0 -or $activeJobs.Count -gt 0) {
    while ($queue.Count -gt 0 -and $activeJobs.Count -lt $maxParallel) {
      $item = $queue.Dequeue()

      try {
        New-Item -ItemType Directory -Path $item.LockPath -ErrorAction Stop | Out-Null
      }
      catch {
        if (Test-Path -LiteralPath $item.LockPath) {
          Write-Host "Skipping $($item.BaseName) because lock exists: $($item.LockPath)"
          $skipped++
        }
        else {
          Write-Host "Failed $($item.BaseName): cannot create $($item.LockPath) (is the folder writable?)"
          $failed += [pscustomobject]@{ BaseName = $item.BaseName }
        }
        continue
      }
      $ownedLocks.Add($item.LockPath)

      # Another run may have transcribed this file while it was waiting in our queue.
      if (Test-Path -LiteralPath $item.TranscriptPath) {
        Remove-LockDirectory -LockPath $item.LockPath
        [void]$ownedLocks.Remove($item.LockPath)
        Write-Host "Skipping $($item.BaseName) because $($item.Stem).$transcriptExt already exists"
        $skipped++
        continue
      }

      # Probed only now, for files that are really going to be transcribed.
      $durationLabel = Get-MediaDurationLabel -ImageName $imageName -InputMount $inputMount -BaseName $item.BaseName
      Write-Host ("[{0}/{1}] Starting {2} at {3} (duration {4})" -f $item.Index, $files.Count, $item.BaseName, (Format-Timestamp -DateTime (Get-Date)), $durationLabel)

      $job = Start-Job -ScriptBlock $jobScript -ArgumentList @(
        $imageName,
        $modelMount,
        $inputMount,
        $item.BaseName,
        $model,
        $outputFormat,
        $language,
        $gpus,
        $item.ContainerName
      )

      $activeJobs += [pscustomobject]@{
        Item = $item
        Job  = $job
      }
    }

    # Every remaining file was skipped (lock held by another run): nothing to wait for.
    if ($activeJobs.Count -eq 0) { continue }

    $readyJob = Wait-Job -Job ($activeJobs.Job) -Any
    $jobInfo = $activeJobs | Where-Object { $_.Job.Id -eq $readyJob.Id } | Select-Object -First 1
    $item = $jobInfo.Item
    $result = Receive-Job -Job $readyJob | Select-Object -Last 1
    Remove-Job -Job $readyJob
    $activeJobs = @($activeJobs | Where-Object { $_.Job.Id -ne $readyJob.Id })

    $problem = $null
    if (-not $result) {
      $problem = "the job returned nothing"
    }
    elseif ($result.ErrorMessage) {
      $problem = $result.ErrorMessage
    }
    elseif ($result.ExitCode -ne 0) {
      $problem = "docker exited with code $($result.ExitCode)"
    }
    elseif (-not (Test-Path -LiteralPath $item.TranscriptPath)) {
      # Whisper reports some errors (e.g. an unreadable file) and still exits with 0.
      $problem = "Whisper ended without writing $($item.Stem).$transcriptExt"
    }

    if ($problem) {
      Write-Host ("Failed {0}: {1}" -f $item.BaseName, $problem)
      if ($result -and $result.Output) {
        $lastLines = @($result.Output.TrimEnd() -split "`r?`n" | Select-Object -Last 15)
        $lastLines | ForEach-Object { Write-Host "    $_" }
      }
      $failed += [pscustomobject]@{ BaseName = $item.BaseName }
    }
    else {
      Write-Host ("Finished {0} in {1}" -f $item.BaseName, (Format-Hms -TotalSeconds $result.ElapsedSeconds))
      $processed++
    }

    Remove-LockDirectory -LockPath $item.LockPath
    [void]$ownedLocks.Remove($item.LockPath)
  }
}
finally {
  # Ctrl+C or an error: stop the containers still running, then release every lock
  # this run holds, otherwise the next run would skip those files forever.
  foreach ($jobInfo in $activeJobs) {
    try { & docker rm -f $jobInfo.Item.ContainerName *> $null } catch { }
    Stop-Job -Job $jobInfo.Job -ErrorAction SilentlyContinue
    Remove-Job -Job $jobInfo.Job -Force -ErrorAction SilentlyContinue
  }
  foreach ($lockPath in @($ownedLocks)) {
    Remove-LockDirectory -LockPath $lockPath
  }
}

Write-Summary

if ($failed.Count -gt 0) {
  $failedNames = ($failed | ForEach-Object { $_.BaseName }) -join ", "
  throw "Transcription failed for: $failedNames"
}
