# Windows Toolbox (`win-toolbox`)

[![PowerShell](https://img.shields.io/badge/PowerShell-5.1%20%7C%207%2B-blue.svg)](https://microsoft.com/PowerShell)
[![Platform](https://img.shields.io/badge/Platform-Windows%2010%20%7C%2011-0078D6.svg)](https://www.microsoft.com/windows)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](LICENSE)

An all-in-one, standalone PowerShell suite for Windows maintenance, developer workflows, gaming performance, network troubleshooting, and security auditing.

Everything is completely self-contained: **clone and run**. No manual installation, external PowerShell Gallery modules, or copying scripts to external directories needed.

---

## Quick Start

### 1. Clone the repository
```powershell
git clone https://github.com/7Manan7/win-toolbox.git
cd win-toolbox
```

### 2. Launch the Control Center

#### Graphical User Interface (GUI)
Double-click `launch-gui.bat` or run:
```powershell
.\launch-gui.bat
```

#### Interactive CLI Menu
Double-click `launch.bat` or run:
```powershell
.\launch.bat
```
*(Pass `-gui` to `launch.bat`, or press `[G]` inside the CLI menu at any time to open the GUI).*

> [!NOTE]
> Launchers prefer **PowerShell 7+ (`pwsh.exe`)** when installed and fall back cleanly to **Windows PowerShell 5.1 (`powershell.exe`)**.
> Neither launcher forces UAC elevation at startup — elevation is requested **on demand** only when running a script marked `#Requires -RunAsAdministrator`.

---

## Repository Structure

```
win-toolbox/
├── launch.bat                  # Instant double-click CLI launcher (pass -gui for GUI)
├── launch-gui.bat              # Instant double-click WPF GUI launcher
├── config.example.json         # Template for user-customizable script overrides
├── Core/
│   ├── Script-Launcher.ps1     # Interactive categorized CLI menu (elevates per-script)
│   ├── Toolbox-GUI.ps1         # Native WPF Graphical Control Center
│   └── Toolbox.Common.psm1     # Shared cross-version helpers & config/report loaders
├── Scripts/
│   ├── Backup/                 # Backup, file organization, duplicate detection
│   ├── Dev/                    # Ports, JDK, PATH, build caches, WSL/Docker VHDX, services, Git
│   ├── Gaming/                 # Game Mode power/service tuning, shader cache cleanup
│   ├── Maintenance/            # System diagnostics, health checks, disk usage, temp, updates, startup
│   ├── Network/                # Hosts editor, DNS presets (DoH/WARP), diagnostics
│   ├── Security/               # Open ports audit, Defender scans, privacy/history cleanup
│   └── Utilities/              # Winget installer/updater, env backup/restore, file lock finder
├── .gitignore
├── .gitattributes
├── LICENSE
└── README.md
```

---

## Configuration & Reports

### Customizing Defaults (`config.local.json`)
To customize default paths, app lists, services, or JDK search roots without creating merge conflicts:
1. Copy `config.example.json` to `config.local.json` in the repository root.
2. Edit `config.local.json` (`config.local.json` is git-ignored).
3. Supported sections: `Backup`, `InstallApps`, `DevServices`, `GameMode`, and `SwitchJDK`.

### Standardized Reports Output
All generated logs, CSVs, and environment backups are stored cleanly in:
```
Documents\WinToolbox-Reports\
```
Subfolders are created automatically per tool (`Backups`, `Diagnostics`, `Duplicates`, `EnvBackups`, `HealthCheck`, `Network`, `PathBackups`, `Security`).

---

## Script Catalog

> **Legend:** `Admin` = Requires Administrator privileges (auto-elevated by launchers). `WhatIf` = Supports `-WhatIf` dry-run preview.

### Developer Tools (`Scripts/Dev/`)
| Script | Flags | Description | Example Usage |
|---|---|---|---|
| `Clean-BuildCaches.ps1` | — | Cleans Maven (`.m2`), Gradle, npm/pnpm/Yarn, pip/uv, NuGet, and Docker build caches. | `.\Clean-BuildCaches.ps1 -Mode 9` |
| `Clean-PathVariable.ps1` | `WhatIf` | Audits User & Machine `PATH` for duplicates/missing folders, backs up `PATH`, and cleans entries. | `.\Clean-PathVariable.ps1 -WhatIf` |
| `Compact-WslDocker.ps1` | `Admin`, `WhatIf` | Shuts down WSL2, finds `ext4.vhdx` / `docker_data.vhdx`, compacts via `Optimize-VHD` or `diskpart`. | `.\Compact-WslDocker.ps1 -DockerPrune` |
| `Dev-Services.ps1` | — | Starts/stops/checks local DB Windows services and Docker containers (prompts for elevation only for Windows services). | `.\Dev-Services.ps1 -Action status` |
| `Git-BulkUpdate.ps1` | — | Recursively scans repositories under a root folder and runs `status`, `fetch`, or `pull --ff-only`. | `.\Git-BulkUpdate.ps1 -Action pull` |
| `Kill-Port.ps1` | `WhatIf` | Identifies processes holding TCP ports and optionally terminates the process tree. | `.\Kill-Port.ps1 -Ports 8080,3306` |
| `Switch-JDK.ps1` | `Admin` | Lists installed JDKs and switches `JAVA_HOME` & `PATH` across system/user environments. | `.\Switch-JDK.ps1` |

### System Maintenance (`Scripts/Maintenance/`)
| Script | Flags | Description | Example Usage |
|---|---|---|---|
| `Clean-TempCache.ps1` | `Admin`, `WhatIf` | Clears temp folders, Windows Update cache, browser caches, and Recycle Bin; reports exact freed space. | `.\Clean-TempCache.ps1 -WhatIf` |
| `Disk-SpaceReport.ps1` | — | Scans drive usage and identifies the largest folders and files under a given path. | `.\Disk-SpaceReport.ps1 -Path C:\Users` |
| `Get-SystemDiagnostics.ps1` | — | Summarizes OS/CPU/RAM/GPU driver, disk SMART health/wear, battery health, uptime, critical events, and BSOD dumps. | `.\Get-SystemDiagnostics.ps1 -ExportReport` |
| `New-RestorePoint.ps1` | `Admin` | Creates a System Restore point via CIM (`root/default:SystemRestore`), compatible with PS 5.1 & 7+. | `.\New-RestorePoint.ps1` |
| `Startup-Manager.ps1` | `Admin` | Toggles Registry/Startup folder items (reversible via `StartupApproved`) and lists non-Microsoft Scheduled Tasks. | `.\Startup-Manager.ps1` |
| `System-HealthCheck.ps1` | `Admin` | Runs physical disk health, DISM `/RestoreHealth`, SFC `/scannow`, and online `CHKDSK /scan` with full logging. | `.\System-HealthCheck.ps1` |
| `Windows-Update.ps1` | `Admin` | Checks and installs Windows updates via native `Microsoft.Update.Session` COM API (zero external modules). | `.\Windows-Update.ps1 -ListOnly` |

### Gaming & Performance (`Scripts/Gaming/`)
| Script | Flags | Description | Example Usage |
|---|---|---|---|
| `Clear-ShaderCache.ps1` | `WhatIf` | Clears NVIDIA, AMD, and DirectX D3D shader caches and reports actual freed space. | `.\Clear-ShaderCache.ps1 -WhatIf` |
| `Game-Mode.ps1` | `Admin` | Toggles High Performance power plan (gracefully handles Modern Standby), Game Mode, and pauses running background services. | `.\Game-Mode.ps1 -Mode On` |

### Network & Diagnostics (`Scripts/Network/`)
| Script | Flags | Description | Example Usage |
|---|---|---|---|
| `Hosts-Manager.ps1` | `Admin` | Interactive `hosts` file manager with automatic timestamped backups and restore support. | `.\Hosts-Manager.ps1` |
| `Network-Check.ps1` | — | Tests ping, jitter, packet loss, DNS resolution time, and download speed; appends to CSV log. | `.\Network-Check.ps1` |
| `Network-Reset.ps1` | `Admin` | Flushes DNS, clears ARP/NetBIOS caches, renews DHCP lease, and optionally resets Winsock & TCP/IP (`-Full`). | `.\Network-Reset.ps1 -Full` |
| `Set-Dns.ps1` | `Admin` | Configures DNS presets (Cloudflare, Google, Quad9, AdGuard, Mullvad, WARP) with optional DNS-over-HTTPS (`-EnableDoH`). | `.\Set-Dns.ps1 -Provider AdGuard -EnableDoH` |

### Security & Privacy (`Scripts/Security/`)
| Script | Flags | Description | Example Usage |
|---|---|---|---|
| `Clear-WindowsHistory.ps1` | `WhatIf` | Clears recent files, jump lists, Explorer address/search history, and optional thumbnails/Prefetch/Search Index. | `.\Clear-WindowsHistory.ps1 -WhatIf` |
| `Defender-Scan.ps1` | `Admin` | Updates Microsoft Defender signatures, runs a Quick or Full scan, and lists recent threat detections. | `.\Defender-Scan.ps1 -Type Quick` |
| `Open-Ports-Report.ps1` | — | Audits all listening TCP/UDP ports, maps owning processes/services, flags network exposure, and saves CSV. | `.\Open-Ports-Report.ps1` |

### Backup & File Management (`Scripts/Backup/`)
| Script | Flags | Description | Example Usage |
|---|---|---|---|
| `Backup-Folders.ps1` | — | Multi-threaded `robocopy` backup with deduplicated default paths and artifact exclusions (`node_modules`, `target`, etc.). | `.\Backup-Folders.ps1 -Destination E:\Backups` |
| `Find-Duplicates.ps1` | — | Size-grouped SHA-256 duplicate file finder with CSV export and optional Recycle Bin cleanup. | `.\Find-Duplicates.ps1 -Path C:\Data` |
| `Organize-Downloads.ps1` | `WhatIf` | Categorizes files into subfolders (`Images`, `Documents`, `Installers`, etc.) and archives old files safely using `-LiteralPath`. | `.\Organize-Downloads.ps1 -WhatIf` |

### Utilities (`Scripts/Utilities/`)
| Script | Flags | Description | Example Usage |
|---|---|---|---|
| `Export-Environment.ps1` | — | Exports user/machine env vars, `PATH`, installed programs CSV, and `winget` manifest (`apps.json`). | `.\Export-Environment.ps1` |
| `Find-FileLock.ps1` | `WhatIf` | Uses Windows Restart Manager (`rstrtmgr.dll`) to identify processes locking a file or folder and optionally kill them. | `.\Find-FileLock.ps1 -Path C:\Temp\app.log` |
| `Install-Apps.ps1` | — | Batch-installs developer and workstation apps via `winget` (customizable via `config.local.json`). | `.\Install-Apps.ps1` |
| `Restore-Environment.ps1` | `WhatIf` | Restores user env vars from an `EnvBackup_*` folder (with safety backup & diff preview) and optionally runs `winget import`. | `.\Restore-Environment.ps1 -WhatIf` |
| `Update-Apps.ps1` | — | Lists and bulk-upgrades outdated installed applications through `winget`. | `.\Update-Apps.ps1 -ListOnly` |

---

## Requirements
- **OS**: Windows 10 or Windows 11 (64-bit)
- **Shell**: Windows PowerShell 5.1 or PowerShell 7+
- **Package Manager**: `winget` (built into Windows 10/11)

---

## License
This project is open-source under the [MIT License](LICENSE).
