# Offline installer for Mehrsunai NVR on Windows (Docker Desktop with WSL2).
# Started by install.bat, which runs it as administrator.
$ErrorActionPreference = 'Stop'
$Src = Split-Path -Parent $MyInvocation.MyCommand.Path
$Dest = 'C:\Mehrsunai'

function Fail($msg) { Write-Host "ERROR: $msg" -ForegroundColor Red; exit 1 }
function Ask($prompt, $default) {
    $r = Read-Host "$prompt [$default]"
    if ([string]::IsNullOrWhiteSpace($r)) { return $default }
    return $r
}

# 1. Docker
if (-not (Get-Command docker -ErrorAction SilentlyContinue)) { Fail 'Docker Desktop is not installed' }
docker info *> $null
if ($LASTEXITCODE -ne 0) { Fail 'Docker Desktop is not running. Start it, wait until it says "running", and try again' }
docker compose version *> $null
if ($LASTEXITCODE -ne 0) { Fail 'The docker compose plugin is missing' }

# 2. GPU detection (Docker Desktop passes the GPU through WSL2)
$variant = 'cpu'
if ((Get-Command nvidia-smi -ErrorAction SilentlyContinue) -and (Test-Path "$Src\images\nvidia.tar.gz")) {
    nvidia-smi -L *> $null
    if ($LASTEXITCODE -eq 0) { $variant = 'nvidia' }
}
Write-Host "Variant: $variant"
if (-not (Test-Path "$Src\images\$variant.tar.gz")) { Fail "bundle has no $variant image" }

# 3. Load images (docker load reads .tar.gz directly)
$out = docker load -i "$Src\images\$variant.tar.gz"
if ($LASTEXITCODE -ne 0) { Fail 'could not load the Frigate image' }
$loaded = ($out | Select-String '^Loaded image: (.+)$' | Select-Object -Last 1).Matches.Groups[1].Value
if (-not $loaded) { Fail 'could not read the loaded image name' }
if (Test-Path "$Src\images\mosquitto.tar.gz") { docker load -i "$Src\images\mosquitto.tar.gz" | Out-Null }

# 4. Install files (keep existing config, .env and recordings on upgrade)
New-Item -ItemType Directory -Force "$Dest\config", "$Dest\mosquitto" | Out-Null
Copy-Item "$Src\docker-compose.yml", "$Src\docker-compose.nvidia.windows.yml" $Dest -Force
Copy-Item "$Src\mosquitto\mosquitto.conf" "$Dest\mosquitto" -Force
Copy-Item "$Src\mehrsunai.ps1", "$Src\mehrsunai.cmd" $Dest -Force

$envFile = "$Dest\.env"
if (-not (Test-Path $envFile)) {
    $media = (Ask 'Folder for recordings (use a large disk)' "$Dest\storage") -replace '\\', '/'
    $rtspUrl = Ask 'Camera RTSP URL (empty to add cameras later)' ''
    $rtspPass = Ask 'Camera password' ''
    New-Item -ItemType Directory -Force $media | Out-Null
    $lines = Get-Content "$Src\.env.example" | ForEach-Object {
        if ($_ -like 'MEDIA_PATH=*') { "MEDIA_PATH=$media" }
        elseif ($_ -like 'FRIGATE_RTSP_PASSWORD=*') { "FRIGATE_RTSP_PASSWORD=$rtspPass" }
        else { $_ }
    }
    Set-Content $envFile $lines
    if ($rtspUrl) {
        @"
mqtt:
  host: mqtt

cameras:
  camera1:
    ffmpeg:
      inputs:
        - path: $rtspUrl
          roles:
            - detect
            - record
"@ | Set-Content "$Dest\config\config.yml"
    } else {
        Copy-Item "$Src\config.yml.example" "$Dest\config\config.yml"
    }
}

$composeFile = 'docker-compose.yml'
if ($variant -eq 'nvidia') { $composeFile = 'docker-compose.yml;docker-compose.nvidia.windows.yml' }
# Docker needs an IANA name; fall back to UTC when Windows cannot map it.
try { $tz = [System.TimeZoneInfo]::Local.Id; $iana = $null
      if ([System.TimeZoneInfo]::TryConvertWindowsIdToIanaId($tz, [ref]$iana)) { $tz = $iana } else { $tz = 'UTC' } }
catch { $tz = 'UTC' }

$content = Get-Content $envFile | ForEach-Object {
    if ($_ -like 'MEHRSUNAI_IMAGE=*') { "MEHRSUNAI_IMAGE=$loaded" }
    elseif ($_ -like 'COMPOSE_FILE=*') { "COMPOSE_FILE=$composeFile" }
    elseif ($_ -like 'TZ=*') { "TZ=$tz" }
    else { $_ }
}
Set-Content $envFile $content

# 5. Start
Set-Location $Dest
docker compose up -d
if ($LASTEXITCODE -ne 0) { Fail 'docker compose failed to start the stack' }

Write-Host 'Waiting for the admin password'
$pw = $null
for ($i = 0; $i -lt 60 -and -not $pw; $i++) {
    $pw = cmd /c "docker logs mehrsunai 2>&1" | Select-String -Pattern 'password' -SimpleMatch | Select-Object -Last 1
    if (-not $pw) { Start-Sleep 2 }
}
Write-Host ''
Write-Host 'Mehrsunai NVR is running: https://localhost:8971'
if ($pw) { Write-Host $pw } else { Write-Host "Admin password: run 'mehrsunai password' in a minute" }
Write-Host "Manage it with: $Dest\mehrsunai.cmd status|logs|update|backup|password|uninstall"
Write-Host 'Tip: in Docker Desktop settings enable "Start Docker Desktop when you sign in" so the NVR comes back after a reboot.'
