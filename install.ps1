# WorldClock Desktop Widget - One-line Windows Installer
# Usage: irm https://raw.githubusercontent.com/hjinhao066/desktop-world-clock/main/install.ps1 | iex

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

$repo = 'hjinhao066/desktop-world-clock'
$zipUrl = "https://github.com/$repo/releases/latest/download/WorldClock-Windows-Portable.zip"
$tmpZip = Join-Path $env:TEMP ("WorldClock-" + [Guid]::NewGuid().ToString("N") + ".zip")
$target = Join-Path $env:LOCALAPPDATA 'WorldClock'

Write-Host "Downloading WorldClock for Windows..." -ForegroundColor Cyan
Invoke-WebRequest -Uri $zipUrl -OutFile $tmpZip -UseBasicParsing

Get-Process -Name 'WorldClock' -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
Start-Sleep -Milliseconds 300

New-Item -ItemType Directory -Force -Path $target | Out-Null
Expand-Archive -Path $tmpZip -DestinationPath $target -Force
Remove-Item $tmpZip -Force -ErrorAction SilentlyContinue

$exePath = Join-Path $target 'WorldClock.exe'
if (-not (Test-Path $exePath)) {
    throw "WorldClock.exe not found after extraction."
}

$desktop = [Environment]::GetFolderPath('Desktop')
$lnkPath = Join-Path $desktop 'WorldClock.lnk'
$ws = New-Object -ComObject WScript.Shell
$sc = $ws.CreateShortcut($lnkPath)
$sc.TargetPath = $exePath
$sc.WorkingDirectory = $target
$sc.IconLocation = "$exePath,0"
$sc.Description = 'WorldClock Desktop Widget'
$sc.Save()

Start-Process -FilePath $exePath -WorkingDirectory $target
Write-Host "Installed WorldClock to $target and created a Desktop shortcut." -ForegroundColor Green
Write-Host "Right-click the widget or tray icon -> Manage Cities & Settings to pick your cities." -ForegroundColor Gray
