$ErrorActionPreference = "Stop"

# =========================
# FFmpeg check / install
# =========================
function Ensure-FFmpeg {

    $ffmpeg = Get-Command ffmpeg -ErrorAction SilentlyContinue
    $ffprobe = Get-Command ffprobe -ErrorAction SilentlyContinue

    if ($ffmpeg -and $ffprobe) { return }

    Write-Host "FFmpeg not found."

    if (Get-Command winget -ErrorAction SilentlyContinue) {
        Write-Host "Installing FFmpeg via winget..."
        winget install -e --id Gyan.FFmpeg | Out-Null
    } else {
        throw "FFmpeg not found. Install manually."
    }
}

Ensure-FFmpeg

$root = Get-Location
$vp9Dir = Join-Path $root "vp9"
if (!(Test-Path $vp9Dir)) {
    New-Item -ItemType Directory -Path $vp9Dir | Out-Null
}

# =========================
# Helpers
# =========================
function Get-Codec($file) {
    return (ffprobe -v error -select_streams v:0 -show_entries stream=codec_name -of default=nw=1:nk=1 "$file").Trim()
}

function Get-Duration($file) {
    return [double](ffprobe -v error -show_entries format=duration -of default=nw=1:nk=1 "$file")
}

function Get-FPS($file) {
    $r = ffprobe -v error -select_streams v:0 -show_entries stream=avg_frame_rate -of default=nw=1:nk=1 "$file"
    if ($r -match "/") {
        $p = $r.Split("/")
        return [double]$p[0] / [double]$p[1]
    }
    return [double]$r
}

# =========================
# GPU detection
# =========================
function Get-Encoder {

    $gpu = (Get-WmiObject Win32_VideoController | Select-Object -ExpandProperty Name) -join " "

    if ($gpu -match "NVIDIA") { return "h264_nvenc" }
    if ($gpu -match "Intel")  { return "h264_qsv" }
    if ($gpu -match "AMD")    { return "h264_amf" }

    return "libx264"
}

$encoder = Get-Encoder

# =========================
# MAIN LOOP
# =========================
Get-ChildItem -File -Filter "*.mp4" | ForEach-Object {

    $file = $_.FullName
    $name = $_.Name

    $codec = Get-Codec $file

    if ($codec -ne "vp9") {
        Write-Host "Skipping: $name ($codec)"
        return
    }

    Write-Host ""
    Write-Host "===================================="
    Write-Host "Converting: $name"
    Write-Host "Encoder: $encoder"
    Write-Host "===================================="

    $duration = Get-Duration $file
    $fps = Get-FPS $file
    if ($fps -le 0) { $fps = 30 }

    $totalFrames = [math]::Round($duration * $fps)

    $tmp = Join-Path $root ($_.BaseName + ".tmp.mp4")

    # ffmpeg process
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = "ffmpeg"
    $psi.Arguments = "-y -i `"$file`" -map_metadata 0 -c:v $encoder -preset fast -crf 18 -pix_fmt yuv420p -c:a aac -b:a 192k -movflags +faststart `"$tmp`""
    $psi.RedirectStandardError = $true
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true

    $p = New-Object System.Diagnostics.Process
    $p.StartInfo = $psi
    $p.Start() | Out-Null

    $reader = $p.StandardError

    $currentFrame = 0
    $lastUpdate = Get-Date

    while (!$p.HasExited) {

        $line = $reader.ReadLine()

        if ($line -match "frame=\s*(\d+)") {
            $currentFrame = [int]$matches[1]
        }

        # update only once per second
        if (((Get-Date) - $lastUpdate).TotalSeconds -ge 1) {

            $percent = [math]::Min(100, ($currentFrame / $totalFrames) * 100)

            $progressText = ("Progress: {0:N1}% (frame {1}/{2})   " -f $percent, $currentFrame, $totalFrames)
            Write-Host -NoNewline "`r$progressText"

            $lastUpdate = Get-Date
        }
    }

    $p.WaitForExit()

    Write-Host ""

    if ($p.ExitCode -ne 0) {
        Write-Host "ERROR: conversion failed."

        if (Test-Path $tmp) { Remove-Item $tmp }
        return
    }

    Move-Item "$file" (Join-Path $vp9Dir $name)
    Move-Item "$tmp" "$file"

    Write-Host "Done: $name"
}

Write-Host ""
Write-Host "All conversions completed."