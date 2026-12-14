@echo off
setlocal
if not exist "%~dp0WorldClock.exe" (
    echo Please extract the ZIP archive first, then run Install-to-Desktop.bat.
    pause
    exit /b 1
)
set "WC_TARGET=%LocalAppData%\WorldClock"
if not exist "%WC_TARGET%" mkdir "%WC_TARGET%"
taskkill /F /IM WorldClock.exe >nul 2>&1
copy /Y "%~dp0WorldClock.exe" "%WC_TARGET%\WorldClock.exe" >nul
if errorlevel 1 (
    echo Failed to copy WorldClock.exe to %WC_TARGET%.
    pause
    exit /b 1
)
powershell -NoProfile -Command "$t = $env:WC_TARGET; $ws = New-Object -ComObject WScript.Shell; $s = $ws.CreateShortcut((Join-Path ([Environment]::GetFolderPath('Desktop')) 'WorldClock.lnk')); $s.TargetPath = (Join-Path $t 'WorldClock.exe'); $s.WorkingDirectory = $t; $s.IconLocation = ((Join-Path $t 'WorldClock.exe') + ',0'); $s.Description = 'WorldClock Desktop Widget'; $s.Save()"
start "" "%WC_TARGET%\WorldClock.exe"
echo Installed WorldClock to %WC_TARGET% and created Desktop shortcut.
pause
