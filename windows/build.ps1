# Build a standalone JimmyNotch.exe on Windows (PowerShell)
$ErrorActionPreference = "Stop"

python -m pip install --upgrade pip
pip install -r requirements.txt pyinstaller

pyinstaller `
  --noconfirm `
  --clean `
  --windowed `
  --name "JimmyNotch" `
  --add-data "qml;qml" `
  --hidden-import "pycaw.pycaw" `
  --hidden-import "comtypes.stream" `
  --hidden-import "winrt.windows.media.control" `
  main.py

Write-Host "`nDone! Run: dist\JimmyNotch\JimmyNotch.exe" -ForegroundColor Green
