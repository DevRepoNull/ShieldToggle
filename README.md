<p align="center">
  <img src="./assets/logo.svg" alt="ShieldToggle Logo" width="540" />
</p>

<p align="center">
  <strong>English</strong> · <a href="./docs/README.fa.md">فارسی (Persian)</a>
</p>

<p align="center">
  <img src="https://img.shields.io/badge/PowerShell-5.1%2B-2563EB?style=flat-square&logo=powershell&logoColor=white" alt="PowerShell 5.1+" />
  <img src="https://img.shields.io/badge/Windows-10%20%7C%2011-0F172A?style=flat-square&logo=windows&logoColor=white" alt="Windows 10 and 11" />
  <img src="https://img.shields.io/badge/Dry%20Run--WhatIf-22C55E?style=flat-square" alt="Supports WhatIf" />
  <img src="https://img.shields.io/badge/License-MIT-64748B?style=flat-square" alt="MIT License" />
</p>

---

Turn Windows Defender off when you actually need to, and put it back the way you found it—without downloading random closed-source `.exe` files from shady forums.

**ShieldToggle** is a single readable PowerShell script (plus two tiny wrappers) that checks your system state, backs up your original service `Start` values, handles the Safe Mode pass properly, and logs everything it touches.

## Before you flip the switch

> [!IMPORTANT]
> **Turn off Tamper Protection first.**
> Go to **Windows Security → Virus & threat protection → Manage settings → Tamper Protection** and switch it off. If you skip this, Windows will silently ignore or revert most changes.

> [!WARNING]
> **BitLocker & Safe Mode check.**
> - If **BitLocker** is turned on, keep your **Recovery Key** handy before rebooting into Safe Mode.
> - Safe Mode usually asks for your **Windows account password**, not your Windows Hello PIN.

## Why bother with this instead of a one-liner?

Most scripts floating around online disable everything with a sledgehammer, delete entire registry trees on restore, and leave duplicate systray entries behind. ShieldToggle tries to be a decent houseguest:

- **Read-only status check:** inspect admin rights, Safe Mode, Tamper Protection, BitLocker, 9 Defender services, active policies, and tray autostart without changing a single byte.
- **Dry-run support (`-WhatIf`):** preview every action before anything runs.
- **Backs up before changing:** saves your real service `Start` values to `defender-service-backup.json` and won't overwrite an existing backup.
- **Safe Mode handled cleanly:** checks `bcdedit` exit codes before rebooting, so it won't strand you in a bad boot config.
- **Only cleans up its own mess:** on restore, it removes only the 11 policy values it added (and empty keys it created). Any existing org or personal policies stay untouched.
- **Fixes old tray clutter:** restores the single standard `HKLM` `SecurityHealth` entry and removes leftover duplicate `HKCU` entries or legacy scheduled tasks.
- **Plain text log:** everything goes to `defender-toggle.log`.

## Quick Start

Open PowerShell inside the `ShieldToggle` folder:

### 1. Check current status (safe, read-only)

```powershell
powershell -ExecutionPolicy Bypass -File ".\Manage-Defender.ps1" -Action Status
```

### 2. Test without changing anything (dry run)

```powershell
powershell -ExecutionPolicy Bypass -File ".\Manage-Defender.ps1" -Action Disable -WhatIf
powershell -ExecutionPolicy Bypass -File ".\Manage-Defender.ps1" -Action Enable -WhatIf
```

### 3. Disable Windows Defender

```powershell
powershell -ExecutionPolicy Bypass -File ".\Manage-Defender.ps1" -Action Disable
# or use the shortcut wrapper:
powershell -ExecutionPolicy Bypass -File ".\Disable-Defender.ps1"
```

This runs in two short steps:
1. **Normal Mode:** disables Defender scheduled tasks, removes tray autostart, applies policy keys, backs up service `Start` values, and offers to reboot into Safe Mode.
2. **Safe Mode:** sets the protected service `Start` values to `4` (Disabled), removes the Safe Mode boot flag, and reboots back to Normal Mode.

### 4. Re-enable & restore Windows Defender

```powershell
powershell -ExecutionPolicy Bypass -File ".\Manage-Defender.ps1" -Action Enable
# or use the shortcut wrapper:
powershell -ExecutionPolicy Bypass -File ".\Enable-Defender.ps1"
```

On restore, it removes its policy values, re-enables scheduled tasks, re-registers the Windows Security AppX package if present, restores your backed-up service `Start` values (via Safe Mode if any are still set to `4`), and brings back the system tray icon.

### Useful flags

| Flag | What it does |
| --- | --- |
| `-Action Status` | Prints a read-only overview (default). |
| `-Action Disable` | Disables Defender and the Windows Security tray icon. |
| `-Action Enable` | Restores policies, tasks, services, and tray icon. |
| `-WhatIf` | Shows what would happen without making changes. |
| `-NoRebootPrompt` | Skips the interactive reboot prompt (handy if you prefer rebooting manually). |

*(Both `Disable-Defender.ps1` and `Enable-Defender.ps1` self-elevate to Administrator automatically and accept `-NoRebootPrompt` and `-WhatIf`.)*

## Folder Layout

```text
ShieldToggle/
├── assets/
│   └── logo.svg                 # Simple vector logo
├── docs/
│   ├── README.fa.md             # Full Persian guide (RTL)
│   └── GITHUB_SETUP.md          # Repo description, tags/topics, release snippet
├── .gitignore                   # Ignores logs, local backups, OS junk
├── LICENSE                      # MIT License
├── Manage-Defender.ps1          # Main script (Status / Disable / Enable)
├── Disable-Defender.ps1         # Shortcut wrapper for Disable
├── Enable-Defender.ps1          # Shortcut wrapper for Enable
└── README.md                    # You are here
```

## Troubleshooting

<details>
<summary><strong>The Windows Security shield icon didn't come back in the tray.</strong></summary>

Press `Win + R` and run:

```text
C:\Windows\System32\SecurityHealthSystray.exe
```

If it exits right away, check `-Action Status` to confirm `SecurityHealthService` isn't still set to `Start = 4`, and reboot once.
</details>

<details>
<summary><strong>Changes got reverted after a reboot.</strong></summary>

That's almost always **Tamper Protection** still being on. Run `-Action Status` and look at the `Tamper Protection` line.
</details>

<details>
<summary><strong>Safe Mode boot flag got stuck somehow.</strong></summary>

Open an elevated Command Prompt or PowerShell in Safe Mode and run:

```cmd
bcdedit /deletevalue {current} safeboot
```

Then restart normally.
</details>

<details>
<summary><strong>How does ShieldToggle handle <code>SecurityHealthService</code> and <code>wscsvc</code> in Safe Mode?</strong></summary>

Windows locks those two registry keys under <code>TrustedInstaller</code>. When a normal write gets access denied, ShieldToggle temporarily takes ownership (via <code>SeTakeOwnershipPrivilege</code> / <code>SeRestorePrivilege</code>), updates the <code>Start</code> value, and restores the exact original DACL and owner in a <code>finally</code> block—for both Disable and Enable.
</details>

<details>
<summary><strong>I lost <code>defender-service-backup.json</code>. What happens on Enable?</strong></summary>

No problem—`Manage-Defender.ps1` falls back to standard Windows default `Start` values for all 9 services.
</details>

## What services does it manage?

`WinDefend`, `WdFilter`, `WdBoot`, `WdNisSvc`, `WdNisDrv`, `Sense`, `MDCoreSvc`, `SecurityHealthService`, and `wscsvc`.

## Disclaimer

Intended for personal lab machines, testing environments, and system administration tasks on computers you own or manage. Running without an antivirus leaves your PC exposed—remember to turn Defender back on (or use another trusted AV) when you're done.

## License

[MIT](./LICENSE) © 2026 [DevRepoNull](https://github.com/DevRepoNull). If you share, fork, or reuse this project, please keep the copyright notice and credit the original repo.
