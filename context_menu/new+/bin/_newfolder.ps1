<#
.SYNOPSIS
    Creates a new folder in the given directory and, best-effort, puts it into
    inline-rename mode — mirroring Explorer's native "New > Folder" behavior.

.DESCRIPTION
    Backing script for the "New Folder" context menu entry (Background scope).
    Explorer invokes this with the folder currently being viewed (%V). The script
    picks a non-colliding name starting at "New Folder" (then "New Folder (2)",
    "New Folder (3)", ...), creates the directory, then tries to locate the
    Explorer window showing that folder and select the new item in edit/rename
    mode via Shell.Application COM automation. The rename step is best-effort:
    any failure there is swallowed silently and the folder is left created (but
    not auto-renamed) — the same net result as manually pressing F2 afterward.

.PARAMETER Path
    The directory the new folder should be created in (Explorer's %V).

.EXAMPLE
    .\_newfolder.ps1 -Path "C:\Users\me\Desktop"
#>

[CmdletBinding()]
param(
    # Not Mandatory: some virtual/special Explorer views can expand %V to an
    # empty string, which must fall through to the quiet no-op path below rather
    # than fail during parameter binding.
    [Parameter()]
    [AllowEmptyString()]
    [string]$Path
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'


function script:New-UniqueFolder {
    <#
    .SYNOPSIS
        Atomically reserves and creates a unique folder name.

    .DESCRIPTION
        Uses a temporary marker file inside each candidate directory to resolve
        simultaneous folder creation. A process that loses the name race increments
        to the next available suffix.
    #>
    param(
        [Parameter(Mandatory)]
        [string]$Directory,

        [Parameter(Mandatory)]
        [string]$BaseName
    )

    $suffix = 1
    while ($suffix -le 999) {
        $candidate = if ($suffix -eq 1) {
            $BaseName
        } else {
            "$BaseName ($suffix)"
        }
        $candidatePath = Join-Path $Directory $candidate
        $lockPath = Join-Path $Directory ".$candidate.gt-devtools-create-lock"

        if (Test-Path -LiteralPath $candidatePath) {
            $suffix++
            continue
        }

        $lockFile = $null
        try {
            $lockFile = [System.IO.File]::Open(
                $lockPath,
                [System.IO.FileMode]::CreateNew,
                [System.IO.FileAccess]::Write,
                [System.IO.FileShare]::None
            )

            if (Test-Path -LiteralPath $candidatePath) {
                $suffix++
                continue
            }

            [System.IO.Directory]::CreateDirectory($candidatePath) | Out-Null
            if (-not (Test-Path -LiteralPath $candidatePath -PathType Container)) {
                throw "Failed to create folder: $candidatePath"
            }
            return $candidate
        }
        catch [System.IO.IOException] {
            $suffix++
        }
        catch {
            throw
        }
        finally {
            if ($lockFile) {
                $lockFile.Dispose()
            }
            if (Test-Path -LiteralPath $lockPath) {
                Remove-Item -LiteralPath $lockPath -Force -ErrorAction SilentlyContinue
            }
        }
    }

    throw "Could not find an available '$BaseName' name in '$Directory'."
}


function script:Invoke-BestEffortRename {
    <#
    .SYNOPSIS
        Best-effort: selects a newly created item and puts it into edit mode.

    .DESCRIPTION
        Locates the open Explorer window whose current folder matches $Directory
        and uses ShellFolderView.SelectItem to select the item and then switch it
        into inline-edit mode, matching native Explorer's "New > Folder" behavior.
        Intended to be called from inside a try/catch that treats this as purely
        optional — any failure here (no matching window, timing, COM errors) is
        left for the caller to swallow.

    .PARAMETER Directory
        The folder whose Explorer window should be located.

    .PARAMETER ItemName
        The name of the child item (within $Directory) to select and rename.

    #>
    param(
        [Parameter(Mandatory)]
        [string]$Directory,

        [Parameter(Mandatory)]
        [string]$ItemName
    )

    $normalizedTarget = $Directory.TrimEnd('\').ToLowerInvariant()
    $shellApp = New-Object -ComObject Shell.Application

    $targetWindow = $null
    foreach ($window in @($shellApp.Windows())) {
        try {
            $windowPath = $window.Document.Folder.Self.Path
        }
        catch {
            continue
        }
        if ($windowPath -and $windowPath.TrimEnd('\').ToLowerInvariant() -eq $normalizedTarget) {
            $targetWindow = $window
            break
        }
    }

    if (-not $targetWindow) {
        return
    }

    $item = $targetWindow.Document.Folder.ParseName($ItemName)
    if (-not $item) {
        return
    }

    # ShellFolderView.SelectItem flags (documented, not independent bit flags):
    #   1 = select, 4 = deselect all others, 8 = ensure visible -- combined below.
    #   3 = a distinct documented value meaning "put the item in edit mode".
    $targetWindow.Document.SelectItem($item, 1 -bor 4 -bor 8)
    Start-Sleep -Milliseconds 250
    $targetWindow.Document.SelectItem($item, 3)
}


try {
    if ([string]::IsNullOrWhiteSpace($Path) -or -not (Test-Path -LiteralPath $Path -PathType Container)) {
        # Not a real filesystem directory (e.g. a virtual/search folder) -- nothing
        # sensible to create a subfolder in, so exit quietly.
        exit 0
    }

    $folderName = script:New-UniqueFolder -Directory $Path -BaseName 'New Folder'

    try {
        script:Invoke-BestEffortRename -Directory $Path -ItemName $folderName
    }
    catch {
        # Renaming is a nicety, not the goal -- the folder above was already
        # created successfully, so any COM/automation failure here is ignored.
    }
}
catch {
    Add-Type -AssemblyName System.Windows.Forms
    [System.Windows.Forms.MessageBox]::Show(
        "Failed to create new folder:`n`n$_",
        'New Folder',
        [System.Windows.Forms.MessageBoxButtons]::OK,
        [System.Windows.Forms.MessageBoxIcon]::Error
    ) | Out-Null
    exit 1
}
