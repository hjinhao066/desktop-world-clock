# WorldClock Desktop Widget (macOS + Windows)

A lightweight desktop world-clock & weather widget with a sun & moon path, sunrise/sunset animation, temperature range bar, and custom city selection.

## One-Line Install

### Windows (PowerShell)
```powershell
irm https://raw.githubusercontent.com/hjinhao066/desktop-world-clock/main/install.ps1 | iex
```

### macOS (Terminal)
```bash
curl -fsSL https://raw.githubusercontent.com/hjinhao066/desktop-world-clock/main/install.sh | bash
```

Or download the installers directly from [Releases](https://github.com/hjinhao066/desktop-world-clock/releases/latest):
- **Windows**: `WorldClock-Windows-Portable.zip` (extract and run `WorldClock.exe`, or `Install-to-Desktop.bat`)
- **macOS**: `WorldClock-macOS.dmg` (drag `WorldClock.app` to `Applications`)

## Features

- **Customizable Cities**: Add, remove (at least 1), and reorder cities freely. Includes an offline 121-city catalog (with English & Chinese aliases) plus live global search via Open-Meteo Geocoding.
- **Adaptive Layout**: Shows 1–5 cities side-by-side (`94×164` per column), or scrolls/pages cleanly when more than 5 cities are selected.
- **Sun & Moon Path & Weather**: macOS follows the local clock (noon highest, 6:00/18:00 on the horizon, midnight lowest) with sunrise, sunset and moonrise animation; Windows uses the NOAA solar elevation curve; WMO weather icons, °C/°F daily min/max bar (`-20°C` to `40°C`), and 12/24-hour clock format.
- **Desktop Integration**:
  - **macOS (`macos/`)**: Universal Binary (`arm64` + `x86_64`), Menu Bar globe icon, right-click menu, desktop-level pinning or floating mode, Launch at Login (`SMAppService`).
  - **Windows (`windows/`)**: Self-contained `.NET 9` WPF single-file `WorldClock.exe`, System Tray icon, right-click menu, DPI-aware multi-monitor clamping, desktop pinning (`Win+D` resilient) or floating mode, optional startup & desktop shortcut.

## Build & Self-Test

- **macOS**:
  ```bash
  bash macos/build-mac.sh
  ```
- **Windows** (on Windows with .NET 9 SDK):
  ```bat
  cd windows
  dotnet publish -c Release -r win-x64 --self-contained true -p:PublishSingleFile=true -p:IncludeNativeLibrariesForSelfExtract=true -o ..\win-dist
  ..\win-dist\WorldClock.exe --test
  ```
