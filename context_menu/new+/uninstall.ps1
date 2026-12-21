#Requires -Version 5.1
<#
.SYNOPSIS
    Uninstalls the "New Folder" context menu entry for the current user.

.PARAMETER SkipExplorerRestart
    Suppresses the Explorer restart. Use when calling from setup.ps1 which
    handles the restart itself after all uninstalls/installs complete.
#>

param(
    [switch]$SkipExplorerRestart
)

$ErrorActionPreference = 'Stop'
$env:PSModulePath = "$(Join-Path $PSScriptRoot '..\..\pwsh\modules');$env:PSModulePath"
Import-Module ContextMenu -Force

$entries = @(
    @{
        Name   = 'New Folder'
        Scopes = @('Background')
    }
)

Write-Host "Removing New Folder context menu item...`n"

foreach ($entry in $entries) {
    Unregister-ContextMenuItem -Entry $entry
}

if (-not $SkipExplorerRestart) {
    Restart-WindowsExplorer
}
