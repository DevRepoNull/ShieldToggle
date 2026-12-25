<#
.SYNOPSIS
    Wrapper for Manage-Defender.ps1 -Action Enable
#>
[CmdletBinding(SupportsShouldProcess = $true)]
param(
    [switch]$NoRebootPrompt
)

$engine = Join-Path $PSScriptRoot 'Manage-Defender.ps1'
& $engine -Action Enable -NoRebootPrompt:$NoRebootPrompt -WhatIf:$WhatIfPreference
