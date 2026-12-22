#Requires -Version 5.1
<#
.SYNOPSIS
    Installs the "New Folder" context menu entry for the current user.

.DESCRIPTION
    Adds a "New Folder" entry to the context menu shown when right-clicking empty
    space inside an Explorer window (a folder's background). Selecting it creates
    a new folder in the folder currently being viewed, named "New Folder" (or
    "New Folder (2)", "New Folder (3)", ... if that name is already taken), and
    best-effort selects it in inline-rename mode, matching native Explorer's own
    "New > Folder" behavior.

.PARAMETER SkipExplorerRestart
    Suppresses the Explorer restart. Use when calling from setup.ps1 which
    handles the restart itself after all installs complete.
#>

param(
    [switch]$SkipExplorerRestart
)

$ErrorActionPreference = 'Stop'
$env:PSModulePath = "$(Join-Path $PSScriptRoot '..\..\pwsh\modules');$env:PSModulePath"
Import-Module ContextMenu -Force

$newFolderPs1 = Join-Path $PSScriptRoot 'bin\_newfolder.ps1'

$entries = @(
    @{
        Name        = 'New Folder'
        DisplayName = 'New Folder'
        Command     = "conhost.exe --headless pwsh -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$newFolderPs1`" -Path `"%V`""
        Icon        = '%SystemRoot%\System32\shell32.dll,3'
        Scopes      = @('Background')
    }
)

Write-Host "Installing New Folder context menu item...`n"

foreach ($entry in $entries) {
    Register-ContextMenuItem -Entry $entry
}

if (-not $SkipExplorerRestart) {
    Restart-WindowsExplorer
}
