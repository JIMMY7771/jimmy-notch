# Jimmy Notch for Windows — uninstaller
# Usage (PowerShell):
#   irm https://github.com/JIMMY7771/jimmy-notch/releases/latest/download/uninstall.ps1 | iex
$ErrorActionPreference = "SilentlyContinue"

$InstallDir = Join-Path $env:LOCALAPPDATA "JimmyNotch"
$DataDir    = Join-Path $env:APPDATA "JimmyNotch"
$Shortcut   = Join-Path (Join-Path $env:APPDATA "Microsoft\Windows\Start Menu\Programs") "Jimmy Notch.lnk"

Write-Host "[1/4] Closing Jimmy Notch..." -ForegroundColor Cyan
Get-Process -Name "JimmyNotch" | Stop-Process -Force
Start-Sleep -Milliseconds 600

Write-Host "[2/4] Removing startup entry..." -ForegroundColor Cyan
Remove-ItemProperty -Path "HKCU:\Software\Microsoft\Windows\CurrentVersion\Run" -Name "JimmyNotch"

Write-Host "[3/4] Removing installed files and settings..." -ForegroundColor Cyan
Remove-Item -Path $InstallDir -Recurse -Force
Remove-Item -Path $DataDir -Recurse -Force
Remove-Item -Path $Shortcut -Force

Write-Host "[4/4] Done. Jimmy Notch was removed." -ForegroundColor Green