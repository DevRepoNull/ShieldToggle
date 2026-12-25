<#
.SYNOPSIS
    Wrapper for Manage-Defender.ps1 -Action Disable
#>
[CmdletBinding(SupportsShouldProcess = $true)]
param(
    [switch]$NoRebootPrompt
)

$engine = Join-Path $PSScriptRoot 'Manage-Defender.ps1'
& $engine -Action Disable -NoRebootPrompt:$NoRebootPrompt -WhatIf:$WhatIfPreference
