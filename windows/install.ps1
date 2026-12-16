# Jimmy Notch for Windows — One-line installer (No Python required!)
# Usage:
#   irm https://github.com/JIMMY7771/jimmy-notch/releases/latest/download/install.ps1 | iex
$ErrorActionPreference = "Stop"

$Repo = if ($env:JIMMY_REPO) { $env:JIMMY_REPO } else { "__GITHUB_REPOSITORY__" }
# The release build bakes in "owner/repo" here, so only validate the shape.
if ($Repo -notmatch "^[^/\s]+/[^/\s]+$") {
    Write-Host "Set `$env:JIMMY_REPO = 'owner/repo' first, or run install.ps1 from GitHub Releases." -ForegroundColor Yellow
    exit 1
}

$InstallDir = Join-Path $env:LOCALAPPDATA "JimmyNotch"
$ZipUrl     = "https://github.com/$Repo/releases/latest/download/JimmyNotch-Windows.zip"
$TmpZip     = Join-Path $env:TEMP "JimmyNotch-Windows.zip"

Write-Host "[1/4] Stopping running JimmyNotch (if any)..." -ForegroundColor Cyan
Get-Process -Name "JimmyNotch" -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
Start-Sleep -Milliseconds 400

Write-Host "[2/4] Downloading standalone JimmyNotch from GitHub Releases..." -ForegroundColor Cyan
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
Invoke-WebRequest -Uri $ZipUrl -OutFile $TmpZip -UseBasicParsing

Write-Host "[3/4] Installing to $InstallDir..." -ForegroundColor Cyan
if (Test-Path $InstallDir) {
    Remove-Item -Path $InstallDir -Recurse -Force
}
New-Item -ItemType Directory -Path $InstallDir -Force | Out-Null
Expand-Archive -Path $TmpZip -DestinationPath $InstallDir -Force
Remove-Item -Path $TmpZip -Force -ErrorAction SilentlyContinue

# Remove the "downloaded from internet" mark so SmartScreen stays quiet
Get-ChildItem -Path $InstallDir -Recurse -File | Unblock-File -ErrorAction SilentlyContinue

$ExePath = Join-Path $InstallDir "JimmyNotch.exe"
if (-not (Test-Path $ExePath)) {
    throw "JimmyNotch.exe not found inside archive."
}

# Create Start Menu shortcut
try {
    $StartMenu = Join-Path $env:APPDATA "Microsoft\Windows\Start Menu\Programs"
    $LnkPath   = Join-Path $StartMenu "Jimmy Notch.lnk"
    $WshShell  = New-Object -ComObject WScript.Shell
    $Shortcut  = $WshShell.CreateShortcut($LnkPath)
    $Shortcut.TargetPath = $ExePath
    $Shortcut.WorkingDirectory = $InstallDir
    $Shortcut.Description = "Jimmy Notch for Windows 11"
    $Shortcut.Save()
} catch {
    # Shortcut creation is optional
}

# Register auto-start on Windows login (can be toggled anytime inside Control Hub)
try {
    $RunKey = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Run"
    Set-ItemProperty -Path $RunKey -Name "JimmyNotch" -Value "`"$ExePath`"" -ErrorAction SilentlyContinue
} catch {
}

Write-Host "[4/4] Launching JimmyNotch..." -ForegroundColor Green
Start-Process -FilePath $ExePath -WorkingDirectory $InstallDir
Write-Host "Done! Hover the top-center pill or press Alt+Space to toggle Jimmy Notch." -ForegroundColor Green
