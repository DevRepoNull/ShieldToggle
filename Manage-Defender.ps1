<#
.SYNOPSIS
    Safely inspects, disables, or restores Windows Defender and Windows Security UI.

.DESCRIPTION
    Optimized unified replacement for the legacy Disable-Defender.ps1 / Enable-Defender.ps1 scripts.
    Fixes Safe Mode detection, Tamper Protection checks, silent error masking, bcdedit exit code
    checks, wrong Security Center policy paths, destructive policy deletion, and duplicate systray entries.

.PARAMETER Action
    Status  - Read-only report of current Defender, Safe Mode, Tamper Protection, and systray state.
    Disable - Applies policies, removes systray autostart, backs up service Start values, and sets Start=4 in Safe Mode.
    Enable  - Removes only policies set by this script, restores backed-up service Start values, and restores standard systray autostart.

.PARAMETER NoRebootPrompt
    Skips the interactive reboot prompt after applying changes.

.EXAMPLE
    .\Manage-Defender.ps1 -Action Status
    .\Manage-Defender.ps1 -Action Disable -WhatIf
    .\Manage-Defender.ps1 -Action Disable
    .\Manage-Defender.ps1 -Action Enable
#>
[CmdletBinding(SupportsShouldProcess = $true)]
param(
    [Parameter(Position = 0)]
    [ValidateSet('Status', 'Disable', 'Enable')]
    [string]$Action = 'Status',

    [switch]$NoRebootPrompt
)

$ErrorActionPreference = 'Continue'

# ============================================================
#  Configuration
# ============================================================
$ScriptDir    = if ($PSScriptRoot) { $PSScriptRoot } else { (Get-Location).Path }
$BackupFile   = Join-Path $ScriptDir 'defender-service-backup.json'
$LogFile      = Join-Path $ScriptDir 'defender-toggle.log'
$SystrayPath  = Join-Path $env:SystemRoot 'System32\SecurityHealthSystray.exe'
$SystrayValue = '%windir%\system32\SecurityHealthSystray.exe'

$TargetServices = @(
    'WinDefend',
    'WdFilter',
    'WdBoot',
    'WdNisSvc',
    'WdNisDrv',
    'Sense',
    'MDCoreSvc',
    'SecurityHealthService',
    'wscsvc'
)

$DefaultServiceStarts = [ordered]@{
    'WinDefend'             = 2  # Automatic
    'WdFilter'              = 3  # Manual
    'WdBoot'                = 0  # Boot
    'WdNisSvc'              = 3  # Manual
    'WdNisDrv'              = 3  # Manual
    'Sense'                 = 3  # Manual
    'MDCoreSvc'             = 2  # Automatic
    'SecurityHealthService' = 3  # Manual
    'wscsvc'                = 2  # Automatic
}

# Exact policy entries managed by this script (modern Windows 10/11 paths)
$ManagedPolicies = @(
    @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows Defender'; Name = 'DisableAntiSpyware'; Value = 1 }
    @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows Defender'; Name = 'DisableAntiVirus'; Value = 1 }
    @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows Defender'; Name = 'ServiceKeepAlive'; Value = 0 }
    @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows Defender\Real-Time Protection'; Name = 'DisableRealtimeMonitoring'; Value = 1 }
    @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows Defender\Real-Time Protection'; Name = 'DisableBehaviorMonitoring'; Value = 1 }
    @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows Defender\Real-Time Protection'; Name = 'DisableIOAVProtection'; Value = 1 }
    @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows Defender\Real-Time Protection'; Name = 'DisableOnAccessProtection'; Value = 1 }
    @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows Defender Security Center\Notifications'; Name = 'DisableNotifications'; Value = 1 }
    @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows Defender Security Center\Notifications'; Name = 'DisableEnhancedNotifications'; Value = 1 }
    @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows Defender Security Center\Systray'; Name = 'HideSystray'; Value = 1 }
    @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows Defender Security Center\Virus and threat protection'; Name = 'UILockdown'; Value = 1 }
)

# Policy subkeys that may be removed on Enable ONLY when completely empty (deepest first)
$CleanupPolicyKeys = @(
    'HKLM:\SOFTWARE\Policies\Microsoft\Windows Defender\Real-Time Protection',
    'HKLM:\SOFTWARE\Policies\Microsoft\Windows Defender\Security Center\Virus and threat protection',
    'HKLM:\SOFTWARE\Policies\Microsoft\Windows Defender\Security Center',
    'HKLM:\SOFTWARE\Policies\Microsoft\Windows Defender Security Center\Notifications',
    'HKLM:\SOFTWARE\Policies\Microsoft\Windows Defender Security Center\Systray',
    'HKLM:\SOFTWARE\Policies\Microsoft\Windows Defender Security Center\Virus and threat protection',
    'HKLM:\SOFTWARE\Policies\Microsoft\Windows Defender Security Center'
)

# Track operation summary
$script:Stats = @{ Ok = 0; Warn = 0; Fail = 0; Skip = 0 }

# ============================================================
#  Logging & Helpers
# ============================================================
function Write-Log {
    param(
        [ValidateSet('INFO', 'OK', 'WARN', 'FAIL', 'SKIP')]
        [string]$Level,
        [string]$Message
    )
    $timestamp = Get-Date -Format 'yyyy-MM-dd HH:mm:ss'
    $line = "[$timestamp] [$Level] $Message"

    switch ($Level) {
        'INFO' { Write-Host "  [*] $Message" -ForegroundColor Cyan }
        'OK'   { Write-Host "  [OK] $Message" -ForegroundColor Green;      $script:Stats.Ok++ }
        'WARN' { Write-Host "  [!] $Message" -ForegroundColor Yellow;      $script:Stats.Warn++ }
        'FAIL' { Write-Host "  [FAIL] $Message" -ForegroundColor Red;      $script:Stats.Fail++ }
        'SKIP' { Write-Host "  [-] $Message" -ForegroundColor DarkGray;    $script:Stats.Skip++ }
    }

    try {
        Add-Content -Path $LogFile -Value $line -Encoding UTF8 -ErrorAction Stop
    } catch {
        # Ignore log write errors if running from a read-only location
    }
}

function Test-IsAdmin {
    $identity  = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = [Security.Principal.WindowsPrincipal]$identity
    return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Test-SafeMode {
    if (Test-Path 'HKLM:\SYSTEM\CurrentControlSet\Control\SafeBoot\Option') {
        return $true
    }
    try {
        $bootState = (Get-CimInstance -ClassName Win32_ComputerSystem -ErrorAction Stop).BootupState
        return (-not [string]::IsNullOrWhiteSpace($bootState) -and $bootState -ne 'Normal boot')
    } catch {
        return $false
    }
}

function Get-TamperProtectionState {
    $path = 'HKLM:\SOFTWARE\Microsoft\Windows Defender\Features'
    try {
        $val = (Get-ItemProperty -Path $path -Name 'TamperProtection' -ErrorAction Stop).TamperProtection
        switch ($val) {
            5       { return @{ Enabled = $true;  Raw = $val; Text = 'Enabled (5)' } }
            4       { return @{ Enabled = $false; Raw = $val; Text = 'Disabled (4)' } }
            1       { return @{ Enabled = $true;  Raw = $val; Text = 'Enabled (1)' } }
            0       { return @{ Enabled = $false; Raw = $val; Text = 'Disabled (0)' } }
            default { return @{ Enabled = $false; Raw = $val; Text = "Unknown ($val)" } }
        }
    } catch {
        return @{ Enabled = $false; Raw = $null; Text = 'Unavailable' }
    }
}

function Get-BitLockerStatus {
    try {
        if (Get-Command Get-BitLockerVolume -ErrorAction SilentlyContinue) {
            $vol = Get-BitLockerVolume -MountPoint $env:SystemDrive -ErrorAction Stop
            return $vol.ProtectionStatus.ToString()
        }
        return 'Unknown'
    } catch {
        return 'Unknown'
    }
}

function Invoke-BcdEdit {
    param([string[]]$Arguments)
    try {
        $output = & bcdedit.exe @Arguments 2>&1
        $code   = $LASTEXITCODE
        return [PSCustomObject]@{
            Success  = ($code -eq 0)
            ExitCode = $code
            Output   = ($output -join ' ').Trim()
        }
    } catch {
        return [PSCustomObject]@{
            Success  = $false
            ExitCode = -1
            Output   = $_.Exception.Message
        }
    }
}

function Backup-ServiceStarts {
    if (Test-Path $BackupFile) {
        Write-Log 'SKIP' "Backup already exists at $BackupFile (keeping original values)."
        return
    }

    $backup = [ordered]@{}
    foreach ($svc in $TargetServices) {
        $regPath = "HKLM:\SYSTEM\CurrentControlSet\Services\$svc"
        if (Test-Path $regPath) {
            try {
                $props = Get-ItemProperty -Path $regPath -ErrorAction Stop
                $startVal = $props.Start
                if ($null -ne $startVal -and $startVal -ne 4) {
                    $backup[$svc] = [int]$startVal
                }
            } catch {
                Write-Log 'WARN' "Could not read Start value for $svc : $($_.Exception.Message)"
            }
        }
    }

    if ($backup.Count -gt 0) {
        if ($PSCmdlet.ShouldProcess($BackupFile, 'Save original service Start values')) {
            try {
                $backup | ConvertTo-Json -Depth 2 | Set-Content -Path $BackupFile -Encoding UTF8 -ErrorAction Stop
                Write-Log 'OK' "Backed up $($backup.Count) service Start values to $BackupFile"
            } catch {
                Write-Log 'WARN' "Failed to write backup file: $($_.Exception.Message)"
            }
        }
    } else {
        Write-Log 'WARN' 'All target services are already set to 4 (Disabled) or unreadable; backup skipped.'
    }
}

function Get-RestoreServiceStarts {
    $result = [ordered]@{}
    foreach ($k in $DefaultServiceStarts.Keys) {
        $result[$k] = $DefaultServiceStarts[$k]
    }

    if (Test-Path $BackupFile) {
        try {
            $saved = Get-Content -Path $BackupFile -Raw -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop
            foreach ($prop in $saved.PSObject.Properties) {
                $val = [int]$prop.Value
                if ($val -in 0, 1, 2, 3) {
                    $result[$prop.Name] = $val
                }
            }
            Write-Log 'INFO' "Loaded original service Start values from $BackupFile"
        } catch {
            Write-Log 'WARN' "Could not parse backup file, using Windows defaults: $($_.Exception.Message)"
        }
    } else {
        Write-Log 'INFO' 'No backup file found; using Windows default service Start values.'
    }

    return $result
}

function Remove-LegacySystrayArtifacts {
    # Remove duplicate HKCU Run entry and Scheduled Task created by older script versions
    $hkcuRun = 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run'
    if (Test-Path $hkcuRun) {
        $existing = Get-ItemProperty -Path $hkcuRun -Name 'SecurityHealth' -ErrorAction SilentlyContinue
        if ($null -ne $existing -and $PSCmdlet.ShouldProcess("$hkcuRun\SecurityHealth", 'Remove legacy HKCU Run value')) {
            try {
                Remove-ItemProperty -Path $hkcuRun -Name 'SecurityHealth' -ErrorAction Stop
                Write-Log 'OK' 'Removed legacy HKCU SecurityHealth Run entry.'
            } catch {
                Write-Log 'WARN' "Failed to remove HKCU SecurityHealth entry: $($_.Exception.Message)"
            }
        }
    }

    try {
        $task = Get-ScheduledTask -TaskName 'SecurityHealthSystray-AutoStart' -ErrorAction SilentlyContinue
        if ($task -and $PSCmdlet.ShouldProcess('SecurityHealthSystray-AutoStart', 'Unregister legacy scheduled task')) {
            Unregister-ScheduledTask -TaskName 'SecurityHealthSystray-AutoStart' -Confirm:$false -ErrorAction Stop
            Write-Log 'OK' 'Removed legacy SecurityHealthSystray-AutoStart scheduled task.'
        }
    } catch {
        Write-Log 'WARN' "Failed to remove legacy scheduled task: $($_.Exception.Message)"
    }
}

function Remove-SecuritySystray {
    param([switch]$ImmediateStop)

    $hklmRun = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run'
    if (Test-Path $hklmRun) {
        $existing = Get-ItemProperty -Path $hklmRun -Name 'SecurityHealth' -ErrorAction SilentlyContinue
        if ($null -ne $existing) {
            if ($PSCmdlet.ShouldProcess("$hklmRun\SecurityHealth", 'Remove HKLM SecurityHealth Run value')) {
                try {
                    Remove-ItemProperty -Path $hklmRun -Name 'SecurityHealth' -ErrorAction Stop
                    Write-Log 'OK' 'Removed HKLM SecurityHealth Run entry.'
                } catch {
                    Write-Log 'FAIL' "Failed to remove HKLM SecurityHealth entry: $($_.Exception.Message)"
                }
            }
        } else {
            Write-Log 'SKIP' 'HKLM SecurityHealth Run entry was not present.'
        }
    }

    Remove-LegacySystrayArtifacts

    if ($ImmediateStop) {
        $procs = Get-Process -Name 'SecurityHealthSystray' -ErrorAction SilentlyContinue
        if ($procs) {
            if ($PSCmdlet.ShouldProcess('SecurityHealthSystray.exe', 'Stop process')) {
                try {
                    $procs | Stop-Process -Force -ErrorAction Stop
                    Write-Log 'OK' 'Stopped SecurityHealthSystray.exe.'
                } catch {
                    Write-Log 'WARN' "Could not stop SecurityHealthSystray.exe: $($_.Exception.Message)"
                }
            }
        } else {
            Write-Log 'SKIP' 'SecurityHealthSystray.exe was not running.'
        }
    }
}

function Restore-SecuritySystray {
    param([switch]$ImmediateStart)

    if (-not (Test-Path $SystrayPath)) {
        Write-Log 'FAIL' "SecurityHealthSystray.exe not found at $SystrayPath"
        return
    }

    # Standard Windows entry: single HKLM Run key (ExpandString)
    $hklmRun = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run'
    if ($PSCmdlet.ShouldProcess("$hklmRun\SecurityHealth", "Set value to $SystrayValue")) {
        try {
            if (-not (Test-Path $hklmRun)) {
                New-Item -Path $hklmRun -Force -ErrorAction Stop | Out-Null
            }
            New-ItemProperty -Path $hklmRun -Name 'SecurityHealth' -Value $SystrayValue -PropertyType ExpandString -Force -ErrorAction Stop | Out-Null
            Write-Log 'OK' 'Restored standard HKLM SecurityHealth Run entry.'
        } catch {
            Write-Log 'FAIL' "Failed to restore HKLM SecurityHealth Run entry: $($_.Exception.Message)"
        }
    }

    # Clean up redundant entries from legacy Enable-Defender.ps1
    Remove-LegacySystrayArtifacts

    if ($ImmediateStart) {
        $waited = 0
        while ($waited -lt 10) {
            $svc = Get-Service -Name 'SecurityHealthService' -ErrorAction SilentlyContinue
            if ($svc -and $svc.Status -eq 'Running') { break }
            Start-Sleep -Seconds 1
            $waited++
        }

        $running = Get-Process -Name 'SecurityHealthSystray' -ErrorAction SilentlyContinue
        if ($running) {
            Write-Log 'SKIP' 'SecurityHealthSystray.exe is already running.'
        } elseif ($PSCmdlet.ShouldProcess($SystrayPath, 'Start SecurityHealthSystray.exe')) {
            try {
                Start-Process -FilePath $SystrayPath -ErrorAction Stop
                Start-Sleep -Seconds 2
                if (Get-Process -Name 'SecurityHealthSystray' -ErrorAction SilentlyContinue) {
                    Write-Log 'OK' 'Started SecurityHealthSystray.exe.'
                } else {
                    Write-Log 'WARN' 'SecurityHealthSystray.exe did not stay running; it should start at next logon.'
                }
            } catch {
                Write-Log 'WARN' "Could not start SecurityHealthSystray.exe now: $($_.Exception.Message)"
            }
        }
    }
}

function Remove-EmptyRegistryKey {
    param([string]$Path)
    if (-not (Test-Path $Path)) { return }
    try {
        $key = Get-Item -Path $Path -ErrorAction Stop
        if ($key.ValueCount -eq 0 -and $key.SubKeyCount -eq 0) {
            if ($PSCmdlet.ShouldProcess($Path, 'Remove empty policy key')) {
                Remove-Item -Path $Path -ErrorAction Stop
                Write-Log 'INFO' "Removed empty key: $Path"
            }
        }
    } catch {
        # Ignore cleanup failures
    }
}

function Invoke-SafeReboot {
    param(
        [int]$DelaySeconds = 0,
        [string]$Reason = 'ShieldToggle reboot'
    )
    $shutdownExe = Join-Path $env:SystemRoot 'System32\shutdown.exe'
    if (Test-Path $shutdownExe) {
        & $shutdownExe /r /t $DelaySeconds /f /c $Reason
        if ($LASTEXITCODE -eq 0) {
            return $true
        }
        Write-Log 'WARN' "shutdown.exe exited with code $LASTEXITCODE; trying Restart-Computer..."
    }
    try {
        Restart-Computer -Force -ErrorAction Stop
        return $true
    } catch {
        Write-Log 'FAIL' "Automatic reboot failed: $($_.Exception.Message). Please restart manually."
        return $false
    }
}

function Enable-TokenPrivilege {
    param([string[]]$Privileges)

    if (-not ('ShieldToggle.TokenPrivilege' -as [type])) {
        $csharp = @'
using System;
using System.Runtime.InteropServices;

namespace ShieldToggle {
    public static class TokenPrivilege {
        [DllImport("advapi32.dll", SetLastError = true)]
        private static extern bool OpenProcessToken(IntPtr ProcessHandle, uint DesiredAccess, out IntPtr TokenHandle);

        [DllImport("advapi32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
        private static extern bool LookupPrivilegeValue(string lpSystemName, string lpName, out long lpLuid);

        [DllImport("advapi32.dll", SetLastError = true)]
        private static extern bool AdjustTokenPrivileges(IntPtr TokenHandle, bool DisableAllPrivileges, ref TOKEN_PRIVILEGES NewState, int BufferLength, IntPtr PreviousState, IntPtr ReturnLength);

        [DllImport("kernel32.dll")]
        private static extern IntPtr GetCurrentProcess();

        [DllImport("kernel32.dll", SetLastError = true)]
        private static extern bool CloseHandle(IntPtr hObject);

        [StructLayout(LayoutKind.Sequential, Pack = 1)]
        private struct TOKEN_PRIVILEGES {
            public int PrivilegeCount;
            public long Luid;
            public int Attributes;
        }

        private const uint TOKEN_ADJUST_PRIVILEGES = 0x0020;
        private const uint TOKEN_QUERY = 0x0008;
        private const int SE_PRIVILEGE_ENABLED = 0x00000002;

        public static bool Enable(string privilege) {
            IntPtr hToken;
            if (!OpenProcessToken(GetCurrentProcess(), TOKEN_ADJUST_PRIVILEGES | TOKEN_QUERY, out hToken)) {
                return false;
            }
            try {
                long luid;
                if (!LookupPrivilegeValue(null, privilege, out luid)) {
                    return false;
                }
                TOKEN_PRIVILEGES tp = new TOKEN_PRIVILEGES();
                tp.PrivilegeCount = 1;
                tp.Luid = luid;
                tp.Attributes = SE_PRIVILEGE_ENABLED;
                AdjustTokenPrivileges(hToken, false, ref tp, 0, IntPtr.Zero, IntPtr.Zero);
                return Marshal.GetLastWin32Error() == 0;
            } finally {
                CloseHandle(hToken);
            }
        }
    }
}
'@
        Add-Type -TypeDefinition $csharp -Language CSharp -ErrorAction Stop | Out-Null
    }

    $allOk = $true
    foreach ($p in $Privileges) {
        if (-not [ShieldToggle.TokenPrivilege]::Enable($p)) {
            $allOk = $false
        }
    }
    return $allOk
}

function Set-ProtectedRegistryDword {
    param(
        [Parameter(Mandatory)]
        [string]$SubKeyPath,
        [Parameter(Mandatory)]
        [string]$ValueName,
        [Parameter(Mandatory)]
        [int]$ValueData
    )

    if (-not (Enable-TokenPrivilege -Privileges @('SeTakeOwnershipPrivilege', 'SeRestorePrivilege'))) {
        throw 'Could not enable SeTakeOwnershipPrivilege / SeRestorePrivilege on the current token.'
    }

    $adminsSid = New-Object System.Security.Principal.SecurityIdentifier('S-1-5-32-544')
    $origOwner = $null
    $origDaclSddl = $null
    $ownerChanged = $false
    $daclChanged = $false

    try {
        # 1. Read original owner & DACL
        $readKey = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey(
            $SubKeyPath,
            [Microsoft.Win32.RegistryKeyPermissionCheck]::ReadSubTree,
            [System.Security.AccessControl.RegistryRights]::ReadPermissions
        )
        if (-not $readKey) {
            throw "Registry key HKLM:\$SubKeyPath could not be opened for reading permissions."
        }
        try {
            $secOwner = $readKey.GetAccessControl([System.Security.AccessControl.AccessControlSections]::Owner)
            $origOwner = $secOwner.GetOwner([System.Security.Principal.SecurityIdentifier])
            $secDacl = $readKey.GetAccessControl([System.Security.AccessControl.AccessControlSections]::Access)
            $origDaclSddl = $secDacl.GetSecurityDescriptorSddlForm([System.Security.AccessControl.AccessControlSections]::Access)
        } finally {
            $readKey.Close()
        }

        # 2. Take temporary ownership as Administrators
        $ownKey = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey(
            $SubKeyPath,
            [Microsoft.Win32.RegistryKeyPermissionCheck]::ReadWriteSubTree,
            [System.Security.AccessControl.RegistryRights]::TakeOwnership
        )
        try {
            $newOwnerSec = $ownKey.GetAccessControl([System.Security.AccessControl.AccessControlSections]::Owner)
            $newOwnerSec.SetOwner($adminsSid)
            $ownKey.SetAccessControl($newOwnerSec)
            $ownerChanged = $true
        } finally {
            $ownKey.Close()
        }

        # 3. Grant temporary FullControl to Administrators
        $permKey = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey(
            $SubKeyPath,
            [Microsoft.Win32.RegistryKeyPermissionCheck]::ReadWriteSubTree,
            [System.Security.AccessControl.RegistryRights]::ChangePermissions -bor [System.Security.AccessControl.RegistryRights]::ReadPermissions
        )
        try {
            $acl = $permKey.GetAccessControl([System.Security.AccessControl.AccessControlSections]::Access)
            $rule = New-Object System.Security.AccessControl.RegistryAccessRule(
                $adminsSid,
                [System.Security.AccessControl.RegistryRights]::FullControl,
                [System.Security.AccessControl.InheritanceFlags]::None,
                [System.Security.AccessControl.PropagationFlags]::None,
                [System.Security.AccessControl.AccessControlType]::Allow
            )
            $acl.AddAccessRule($rule)
            $permKey.SetAccessControl($acl)
            $daclChanged = $true
        } finally {
            $permKey.Close()
        }

        # 4. Write the DWORD value
        $writeKey = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey(
            $SubKeyPath,
            [Microsoft.Win32.RegistryKeyPermissionCheck]::ReadWriteSubTree,
            [System.Security.AccessControl.RegistryRights]::SetValue -bor [System.Security.AccessControl.RegistryRights]::QueryValues
        )
        try {
            $writeKey.SetValue($ValueName, [int]$ValueData, [Microsoft.Win32.RegistryValueKind]::DWord)
        } finally {
            $writeKey.Close()
        }
    } finally {
        # 5. Always restore original DACL & owner
        if ($daclChanged -and $origDaclSddl) {
            try {
                $restorePermKey = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey(
                    $SubKeyPath,
                    [Microsoft.Win32.RegistryKeyPermissionCheck]::ReadWriteSubTree,
                    [System.Security.AccessControl.RegistryRights]::ChangePermissions
                )
                if ($restorePermKey) {
                    try {
                        $restoreAcl = New-Object System.Security.AccessControl.RegistrySecurity
                        $restoreAcl.SetSecurityDescriptorSddlForm($origDaclSddl, [System.Security.AccessControl.AccessControlSections]::Access)
                        $restorePermKey.SetAccessControl($restoreAcl)
                    } finally {
                        $restorePermKey.Close()
                    }
                }
            } catch {
                Write-Log 'WARN' "Could not restore original DACL on HKLM:\$SubKeyPath : $($_.Exception.Message)"
            }
        }

        if ($ownerChanged -and $origOwner) {
            try {
                $restoreOwnKey = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey(
                    $SubKeyPath,
                    [Microsoft.Win32.RegistryKeyPermissionCheck]::ReadWriteSubTree,
                    [System.Security.AccessControl.RegistryRights]::TakeOwnership
                )
                if ($restoreOwnKey) {
                    try {
                        $restoreOwnerSec = New-Object System.Security.AccessControl.RegistrySecurity
                        $restoreOwnerSec.SetOwner($origOwner)
                        $restoreOwnKey.SetAccessControl($restoreOwnerSec)
                    } finally {
                        $restoreOwnKey.Close()
                    }
                }
            } catch {
                Write-Log 'WARN' "Could not restore original owner on HKLM:\$SubKeyPath : $($_.Exception.Message)"
            }
        }
    }
}

function Set-ServiceStartValue {
    param(
        [Parameter(Mandatory)]
        [string]$ServiceName,
        [Parameter(Mandatory)]
        [int]$TargetStart,
        [ValidateSet('Disable', 'Enable')]
        [string]$Mode
    )

    $subKeyPath = "SYSTEM\CurrentControlSet\Services\$ServiceName"
    $regPath = "HKLM:\$subKeyPath"
    if (-not (Test-Path $regPath)) {
        Write-Log 'SKIP' "$ServiceName is not installed."
        return
    }

    $currentStart = (Get-ItemProperty -Path $regPath -Name 'Start' -ErrorAction SilentlyContinue).Start
    if ($currentStart -eq $TargetStart) {
        Write-Log 'SKIP' "$ServiceName is already set to Start=$TargetStart."
        return
    }

    $actionLabel = if ($Mode -eq 'Disable') { "Set Start=$TargetStart (Disabled)" } else { "Restore Start=$TargetStart" }
    if (-not $PSCmdlet.ShouldProcess($regPath, $actionLabel)) {
        return
    }

    $verb = if ($Mode -eq 'Disable') { 'set to' } else { 'restored to' }

    try {
        Set-ItemProperty -Path $regPath -Name 'Start' -Value $TargetStart -Type DWord -Force -ErrorAction Stop
        $verify = (Get-ItemProperty -Path $regPath -Name 'Start' -ErrorAction Stop).Start
        if ($verify -eq $TargetStart) {
            Write-Log 'OK' "$ServiceName $verb Start=$TargetStart (verified)."
        } else {
            Write-Log 'FAIL' "$ServiceName Start value remained $verify after write."
        }
        return
    } catch {
        $errMsg = $_.Exception.Message
        $isAccessDenied = ($_.Exception -is [System.Security.SecurityException]) -or
                          ($_.Exception -is [System.UnauthorizedAccessException]) -or
                          ($errMsg -match 'not allowed|Access is denied|denied')

        if (-not $isAccessDenied) {
            $op = if ($Mode -eq 'Disable') { 'disable' } else { 'restore' }
            Write-Log 'FAIL' "Failed to $op $ServiceName : $errMsg"
            return
        }

        # Fallback for TrustedInstaller-protected keys (e.g., SecurityHealthService, wscsvc)
        try {
            Set-ProtectedRegistryDword -SubKeyPath $subKeyPath -ValueName 'Start' -ValueData $TargetStart
            $verify = (Get-ItemProperty -Path $regPath -Name 'Start' -ErrorAction Stop).Start
            if ($verify -eq $TargetStart) {
                Write-Log 'OK' "$ServiceName $verb Start=$TargetStart (ACL restored, verified)."
            } else {
                Write-Log 'FAIL' "$ServiceName Start value remained $verify after protected write."
            }
        } catch {
            $op = if ($Mode -eq 'Disable') { 'disable' } else { 'restore' }
            Write-Log 'FAIL' "Failed to $op protected service $ServiceName : $($_.Exception.Message)"
        }
    }
}

function Request-SafeModeReboot {
    param([string]$Reason)

    if ($NoRebootPrompt) {
        Write-Log 'INFO' 'NoRebootPrompt specified; skipping Safe Mode reboot.'
        return
    }

    $bl = Get-BitLockerStatus
    if ($bl -eq 'On') {
        Write-Host "`n  [WARNING] BitLocker is ON on $env:SystemDrive. Make sure you have your BitLocker Recovery Key before entering Safe Mode!" -ForegroundColor Red
    }
    Write-Host "  [NOTE] Safe Mode may ask for your Windows account PASSWORD (not your Windows Hello PIN)." -ForegroundColor Yellow

    Write-Host "`n$Reason" -ForegroundColor Cyan
    $choice = Read-Host 'Configure Safe Mode and reboot now? (Y/N)'
    if ($choice -notmatch '^[Yy]$') {
        Write-Log 'INFO' 'Reboot cancelled by user. Run this script in Safe Mode manually when ready.'
        return
    }

    if ($PSCmdlet.ShouldProcess('BCD {current}', 'Set safeboot minimal')) {
        $bcd = Invoke-BcdEdit -Arguments @('/set', '{current}', 'safeboot', 'minimal')
        if (-not $bcd.Success) {
            Write-Log 'FAIL' "bcdedit failed (exit $($bcd.ExitCode)): $($bcd.Output). Aborting reboot!"
            return
        }
        Write-Log 'OK' 'Safe Mode boot flag configured.'
    }

    if ($PSCmdlet.ShouldProcess($env:COMPUTERNAME, 'Restart computer into Safe Mode')) {
        Write-Host 'Rebooting into Safe Mode in 5 seconds... (Ctrl+C to cancel)' -ForegroundColor Yellow
        Start-Sleep -Seconds 5
        [void](Invoke-SafeReboot -DelaySeconds 0 -Reason 'ShieldToggle: entering Safe Mode')
    }
}

function Exit-SafeModeReboot {
    if ($PSCmdlet.ShouldProcess('BCD {current}', 'Delete safeboot value')) {
        $bcd = Invoke-BcdEdit -Arguments @('/deletevalue', '{current}', 'safeboot')
        if (-not $bcd.Success) {
            Write-Log 'FAIL' "Failed to remove Safe Mode flag (exit $($bcd.ExitCode)): $($bcd.Output)"
            Write-Host '  Run manually before restarting: bcdedit /deletevalue "{current}" safeboot' -ForegroundColor Red
            return
        }
        Write-Log 'OK' 'Safe Mode boot flag removed.'
    }

    if ($NoRebootPrompt) {
        Write-Log 'INFO' 'NoRebootPrompt specified; restart normally when ready.'
        return
    }

    $choice = Read-Host 'Restart normally now? (Y/N)'
    if ($choice -match '^[Yy]$') {
        if ($PSCmdlet.ShouldProcess($env:COMPUTERNAME, 'Restart computer normally')) {
            [void](Invoke-SafeReboot -DelaySeconds 0 -Reason 'ShieldToggle: exiting Safe Mode')
        }
    } else {
        Write-Log 'INFO' 'Please restart your computer manually to finish.'
    }
}

function Show-Summary {
    Write-Host "`n--- Summary ---" -ForegroundColor Cyan
    Write-Host "  OK: $($script:Stats.Ok) | Warn: $($script:Stats.Warn) | Fail: $($script:Stats.Fail) | Skip: $($script:Stats.Skip)" -ForegroundColor White
    Write-Host "  Log: $LogFile`n" -ForegroundColor DarkGray
}

# ============================================================
#  Status Mode (Read-Only)
# ============================================================
if ($Action -eq 'Status') {
    $isSafe   = Test-SafeMode
    $isAdmin  = Test-IsAdmin
    $tp       = Get-TamperProtectionState
    $bl       = Get-BitLockerStatus

    Write-Host "`n=== Windows Defender Status ===" -ForegroundColor Cyan
    Write-Host "  Administrator     : $isAdmin"
    Write-Host "  Safe Mode         : $isSafe"
    Write-Host "  Tamper Protection : $($tp.Text)"
    Write-Host "  BitLocker ($env:SystemDrive)    : $bl"
    Write-Host "  Backup File       : $(if (Test-Path $BackupFile) { "Present ($BackupFile)" } else { 'None' })"

    Write-Host "`n--- Services ---" -ForegroundColor Cyan
    $rows = foreach ($svc in $TargetServices) {
        $regPath = "HKLM:\SYSTEM\CurrentControlSet\Services\$svc"
        $startVal = $null
        $state = 'Not installed'
        if (Test-Path $regPath) {
            $startVal = (Get-ItemProperty -Path $regPath -Name 'Start' -ErrorAction SilentlyContinue).Start
            $svcObj = Get-Service -Name $svc -ErrorAction SilentlyContinue
            $state = if ($svcObj) { $svcObj.Status.ToString() } else { 'Driver' }
        }
        [PSCustomObject]@{
            Service = $svc
            Start   = $startVal
            Status  = $state
        }
    }
    $rows | Format-Table -AutoSize

    Write-Host "--- Managed Policy Values ---" -ForegroundColor Cyan
    $polSet = 0
    foreach ($p in $ManagedPolicies) {
        $val = (Get-ItemProperty -Path $p.Path -Name $p.Name -ErrorAction SilentlyContinue).($p.Name)
        if ($null -ne $val) {
            Write-Host "  $($p.Name) = $val  ($($p.Path))" -ForegroundColor Yellow
            $polSet++
        }
    }
    if ($polSet -eq 0) {
        Write-Host '  None set.' -ForegroundColor Green
    }

    Write-Host "`n--- Systray Autostart ---" -ForegroundColor Cyan
    $hklmVal = (Get-ItemProperty -Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run' -Name 'SecurityHealth' -ErrorAction SilentlyContinue).SecurityHealth
    $hkcuVal = (Get-ItemProperty -Path 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run' -Name 'SecurityHealth' -ErrorAction SilentlyContinue).SecurityHealth
    $proc    = Get-Process -Name 'SecurityHealthSystray' -ErrorAction SilentlyContinue
    Write-Host "  HKLM Run : $(if ($hklmVal) { $hklmVal } else { '(not set)' })"
    Write-Host "  HKCU Run : $(if ($hkcuVal) { $hkcuVal } else { '(not set)' })"
    Write-Host "  Running  : $([bool]$proc)`n"
    exit 0
}

# ============================================================
#  Self-Elevation for Disable / Enable
# ============================================================
if (-not (Test-IsAdmin)) {
    if ([string]::IsNullOrEmpty($PSCommandPath)) {
        Write-Host 'ERROR: Please save and run this script from a file as Administrator.' -ForegroundColor Red
        exit 1
    }

    $argList = @(
        '-NoProfile',
        '-ExecutionPolicy', 'Bypass',
        '-File', "`"$PSCommandPath`"",
        '-Action', $Action
    )
    if ($NoRebootPrompt) { $argList += '-NoRebootPrompt' }
    if ($WhatIfPreference) { $argList += '-WhatIf' }

    try {
        Start-Process -FilePath 'powershell.exe' -Verb RunAs -ArgumentList ($argList -join ' ') -ErrorAction Stop
        exit 0
    } catch {
        Write-Host "Elevation cancelled or failed: $($_.Exception.Message)" -ForegroundColor Red
        exit 1
    }
}

$isSafeMode = Test-SafeMode
$tp = Get-TamperProtectionState

Write-Host "`n=== Manage-Defender [$Action] | SafeMode: $isSafeMode ===" -ForegroundColor Cyan
Write-Log 'INFO' "Starting Action=$Action, SafeMode=$isSafeMode, TamperProtection=$($tp.Text)"

# ============================================================
#  ACTION: DISABLE
# ============================================================
if ($Action -eq 'Disable') {
    if ($tp.Enabled) {
        Write-Log 'WARN' 'Tamper Protection is ENABLED. Windows may block or revert changes. Disable it first in: Windows Security -> Virus & threat protection -> Manage settings.'
    }

    if (-not $isSafeMode) {
        # 1. Disable Defender scheduled tasks
        try {
            $tasks = Get-ScheduledTask -TaskPath '\Microsoft\Windows\Windows Defender\' -ErrorAction SilentlyContinue
            if ($tasks) {
                $disabledCount = 0
                foreach ($t in $tasks) {
                    if ($PSCmdlet.ShouldProcess($t.TaskName, 'Disable scheduled task')) {
                        Disable-ScheduledTask -InputObject $t -ErrorAction Stop | Out-Null
                        $disabledCount++
                    }
                }
                Write-Log 'OK' "Disabled $disabledCount Defender scheduled task(s)."
            } else {
                Write-Log 'SKIP' 'No Defender scheduled tasks found.'
            }
        } catch {
            Write-Log 'WARN' "Some scheduled tasks could not be disabled: $($_.Exception.Message)"
        }

        # 2. Remove systray autostart & stop running tray process
        Remove-SecuritySystray -ImmediateStop

        # 3. Stop Security Health services if possible
        foreach ($svcName in @('SecurityHealthService', 'wscsvc')) {
            $svc = Get-Service -Name $svcName -ErrorAction SilentlyContinue
            if ($svc -and $svc.Status -eq 'Running') {
                if ($PSCmdlet.ShouldProcess($svcName, 'Stop service')) {
                    try {
                        Stop-Service -Name $svcName -Force -ErrorAction Stop
                        Write-Log 'OK' "Stopped $svcName."
                    } catch {
                        Write-Log 'WARN' "Could not stop $svcName in Normal Mode (normal for protected services): $($_.Exception.Message)"
                    }
                }
            }
        }

        # 4. Apply modern Group Policy values
        foreach ($p in $ManagedPolicies) {
            if ($PSCmdlet.ShouldProcess("$($p.Path)\$($p.Name)", "Set DWORD=$($p.Value)")) {
                try {
                    if (-not (Test-Path $p.Path)) {
                        New-Item -Path $p.Path -Force -ErrorAction Stop | Out-Null
                    }
                    New-ItemProperty -Path $p.Path -Name $p.Name -Value $p.Value -PropertyType DWord -Force -ErrorAction Stop | Out-Null
                    Write-Log 'OK' "Set $($p.Name) = $($p.Value)"
                } catch {
                    Write-Log 'FAIL' "Failed to set $($p.Name): $($_.Exception.Message)"
                }
            }
        }

        # 5. Backup current real service Start values BEFORE Safe Mode changes
        Backup-ServiceStarts

        Show-Summary
        Request-SafeModeReboot -Reason '[Phase 2] Safe Mode is required to set Defender service Start values to 4 (Disabled).'
    }
    else {
        # Safe Mode: backup (if not already done) and set Start=4
        Backup-ServiceStarts

        foreach ($svc in $TargetServices) {
            Set-ServiceStartValue -ServiceName $svc -TargetStart 4 -Mode 'Disable'
        }

        Remove-SecuritySystray
        Show-Summary
        Exit-SafeModeReboot
    }
}

# ============================================================
#  ACTION: ENABLE
# ============================================================
elseif ($Action -eq 'Enable') {
    if (-not $isSafeMode) {
        # 1. Remove ONLY policy values created by this script (preserves unrelated org/user policies)
        foreach ($p in $ManagedPolicies) {
            if (Test-Path $p.Path) {
                $existing = Get-ItemProperty -Path $p.Path -Name $p.Name -ErrorAction SilentlyContinue
                if ($null -ne $existing) {
                    if ($PSCmdlet.ShouldProcess("$($p.Path)\$($p.Name)", 'Remove policy value')) {
                        try {
                            Remove-ItemProperty -Path $p.Path -Name $p.Name -ErrorAction Stop
                            Write-Log 'OK' "Removed $($p.Name)"
                        } catch {
                            Write-Log 'FAIL' "Failed to remove $($p.Name): $($_.Exception.Message)"
                        }
                    }
                }
            }
        }

        # Clean up empty policy subkeys created by this script
        foreach ($keyPath in $CleanupPolicyKeys) {
            Remove-EmptyRegistryKey -Path $keyPath
        }

        # 2. Re-enable Defender scheduled tasks
        try {
            $tasks = Get-ScheduledTask -TaskPath '\Microsoft\Windows\Windows Defender\' -ErrorAction SilentlyContinue
            if ($tasks) {
                $enabledCount = 0
                foreach ($t in $tasks) {
                    if ($PSCmdlet.ShouldProcess($t.TaskName, 'Enable scheduled task')) {
                        Enable-ScheduledTask -InputObject $t -ErrorAction Stop | Out-Null
                        $enabledCount++
                    }
                }
                Write-Log 'OK' "Re-enabled $enabledCount Defender scheduled task(s)."
            } else {
                Write-Log 'SKIP' 'No Defender scheduled tasks found.'
            }
        } catch {
            Write-Log 'WARN' "Some scheduled tasks could not be enabled: $($_.Exception.Message)"
        }

        # 3. Re-register Windows Security AppX if present
        $secAppManifest = Join-Path $env:SystemRoot 'SystemApps\Microsoft.Windows.SecHealthUI_cw5n1h2txyewy\AppXManifest.xml'
        if (Test-Path $secAppManifest) {
            if ($PSCmdlet.ShouldProcess('Microsoft.Windows.SecHealthUI', 'Re-register AppX package')) {
                try {
                    Add-AppxPackage -Register -DisableDevelopmentMode $secAppManifest -ErrorAction Stop
                    Write-Log 'OK' 'Windows Security app re-registered.'
                } catch {
                    Write-Log 'WARN' "Could not re-register Windows Security app: $($_.Exception.Message)"
                }
            }
        } else {
            Write-Log 'SKIP' 'Windows Security AppX manifest not found.'
        }

        # 4. Check whether any services are still set to 4 (Disabled)
        $disabledServices = @()
        foreach ($svc in $TargetServices) {
            $regPath = "HKLM:\SYSTEM\CurrentControlSet\Services\$svc"
            if (Test-Path $regPath) {
                $val = (Get-ItemProperty -Path $regPath -Name 'Start' -ErrorAction SilentlyContinue).Start
                if ($val -eq 4) { $disabledServices += $svc }
            }
        }

        if ($disabledServices.Count -gt 0) {
            Write-Log 'WARN' "Still disabled (Start=4): $($disabledServices -join ', '). Safe Mode pass required."
            Restore-SecuritySystray
            Show-Summary
            Request-SafeModeReboot -Reason '[Phase 2] Safe Mode is required to restore disabled Defender services.'
        } else {
            # Start Security Health services and systray immediately
            foreach ($svcName in @('SecurityHealthService', 'wscsvc')) {
                $svc = Get-Service -Name $svcName -ErrorAction SilentlyContinue
                if ($svc -and $svc.Status -ne 'Running') {
                    if ($PSCmdlet.ShouldProcess($svcName, 'Start service')) {
                        try {
                            Start-Service -Name $svcName -ErrorAction Stop
                            Write-Log 'OK' "Started $svcName."
                        } catch {
                            Write-Log 'WARN' "Could not start $svcName : $($_.Exception.Message)"
                        }
                    }
                }
            }

            Restore-SecuritySystray -ImmediateStart
            Show-Summary
            Write-Log 'INFO' 'Service Start values are normal. A regular reboot is recommended to finish restoration.'
        }
    }
    else {
        # Safe Mode: restore Start values from backup (or Windows defaults)
        $restoreMap = Get-RestoreServiceStarts

        foreach ($svc in $restoreMap.Keys) {
            $targetStart = [int]$restoreMap[$svc]
            Set-ServiceStartValue -ServiceName $svc -TargetStart $targetStart -Mode 'Enable'
        }

        Restore-SecuritySystray
        Show-Summary
        Exit-SafeModeReboot
    }
}
