#Requires -Version 5.1
<#
.SYNOPSIS
  Starts the backend on the LAN (0.0.0.0:8000) for local development
  with the Flutter app / ESP32.

  Checks, in order: backend/.venv, backend/.env, face model files.
  Prints this machine's LAN IPv4 addresses and a Windows Firewall
  reminder, then runs: uvicorn main:app --host 0.0.0.0 --port 8000
#>
$ErrorActionPreference = 'Stop'

$repoRoot = Split-Path -Parent $PSScriptRoot
$backendDir = Join-Path $repoRoot 'backend'
$venvDir = Join-Path $backendDir '.venv'
$venvPython = Join-Path $venvDir 'Scripts\python.exe'
$activateScript = Join-Path $venvDir 'Scripts\Activate.ps1'

function Stop-WithMessage([string]$Message) {
    Write-Host ''
    Write-Host "ERROR: $Message" -ForegroundColor Red
    exit 1
}

# --- 1. Virtual environment -------------------------------------------
if (-not (Test-Path -LiteralPath $venvPython)) {
    Stop-WithMessage @"
backend virtualenv not found at:
  $venvPython
Create it first (from the backend folder):
  py -m venv .venv
  .\.venv\Scripts\Activate.ps1
  pip install -r requirements.txt
"@
}

if (Test-Path -LiteralPath $activateScript) {
    . $activateScript
    Write-Host "Activated backend virtualenv: $venvDir"
} else {
    Write-Host "Using venv Python directly: $venvPython"
}
& $venvPython --version

# --- 2. .env ------------------------------------------------------------
$envFile = Join-Path $backendDir '.env'
if (-not (Test-Path -LiteralPath $envFile)) {
    Stop-WithMessage @"
backend/.env not found. Copy the template and fill in real secrets:
  Copy-Item backend\.env.example backend\.env
  # then edit backend\.env: set JWT_SECRET (>= 32 chars) and
  # APP_ENCRYPTION_KEY (a Fernet key). Never commit .env.
"@
}
Write-Host "Found backend/.env"

# --- 3. Face model files --------------------------------------------------
$modelDir = Join-Path $backendDir 'models'
$models = @(
    'face_detection_yunet_2023mar.onnx',
    'face_recognition_sface_2021dec.onnx'
)
$missing = @()
foreach ($model in $models) {
    if (-not (Test-Path -LiteralPath (Join-Path $modelDir $model))) {
        $missing += $model
    }
}
if ($missing.Count -gt 0) {
    Stop-WithMessage @"
Face model file(s) missing in backend\models:
  $($missing -join "`n  ")
Download/verify them (checks SHA-256 against models.lock.json):
  cd backend
  .\.venv\Scripts\python.exe -m scripts.download_models
"@
}
Write-Host "Found face model files in backend\models"

# --- 4. LAN addresses + firewall reminder --------------------------------
Write-Host ''
Write-Host 'LAN IPv4 addresses (use one of these as the app/server URL host):'
try {
    $addresses = Get-NetIPAddress -AddressFamily IPv4 -ErrorAction Stop |
        Where-Object { $_.IPAddress -notlike '127.*' -and $_.PrefixOrigin -ne 'WellKnown' } |
        Select-Object -ExpandProperty IPAddress -Unique
    if ($addresses) {
        foreach ($address in $addresses) {
            Write-Host "  http://${address}:8000"
        }
    } else {
        Write-Host '  (none found - check Wi-Fi/Ethernet connection)'
    }
} catch {
    Write-Host '  (could not enumerate addresses; run ipconfig)'
}

Write-Host ''
Write-Host 'Windows Firewall reminder: if the Flutter app (phone) or ESP32 cannot'
Write-Host 'reach this machine, allow inbound TCP 8000 (or allow Python through'
Write-Host 'the firewall) for the Private network profile. Example (admin shell):'
Write-Host '  New-NetFirewallRule -DisplayName "Dual-Factor Backend 8000" -Direction Inbound -LocalPort 8000 -Protocol TCP -Action Allow -Profile Private'

# --- 5. Run ---------------------------------------------------------------
Write-Host ''
Write-Host 'Starting backend: uvicorn main:app --host 0.0.0.0 --port 8000'
Write-Host '(Android emulator default backend URL is http://10.0.2.2:8000)'
Set-Location -LiteralPath $backendDir
& $venvPython -m uvicorn main:app --host 0.0.0.0 --port 8000
