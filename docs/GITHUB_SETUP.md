# GitHub Repository Setup & Tags

Everything ready to paste into your GitHub repo settings after pushing `ShieldToggle`.

## 1. About / Description (134 chars)

```text
Readable PowerShell tool to safely disable and restore Windows Defender on Windows 10/11 — with -WhatIf dry run, backups, and Safe Mode handling.
```

## 2. Topics / Tags (20 curated GitHub topics)

Paste these into **Settings → General → Topics** (all lowercase, hyphenated, max 20):

```text
powershell powershell-script windows windows-10 windows-11 windows-defender microsoft-defender windows-security safe-mode registry system-administration sysadmin automation dry-run backup-restore toggle cli-tool utility it-tools open-source
```

## 3. Initial Commit & Release Tag (`v1.0.0`)

Run these inside the `ShieldToggle/` folder:

```bash
git init
git add .
git commit -m "Initial release of ShieldToggle"
git branch -M main
git tag -a v1.0.0 -m "ShieldToggle v1.0.0"
git remote add origin https://github.com/DevRepoNull/ShieldToggle.git
git push -u origin main --tags
```

## 4. Release Notes Template (`v1.0.0`)

```markdown
## ShieldToggle v1.0.0

First public release.

### Included
- `Manage-Defender.ps1` with `Status`, `Disable`, and `Enable` actions
- `Disable-Defender.ps1` and `Enable-Defender.ps1` shortcut wrappers (auto-elevate, support `-WhatIf` and `-NoRebootPrompt`)
- Original service `Start` value backup (`defender-service-backup.json`) with Windows defaults fallback
- Clean Safe Mode handling with `bcdedit` exit code checks and BitLocker/password reminders
- Only removes the 11 policy entries it creates and cleans up legacy duplicate tray entries
- Bilingual docs: English (`README.md`) and Persian RTL (`docs/README.fa.md`)
```
