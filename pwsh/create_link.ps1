<#
.SYNOPSIS
    Creates a symbolic link to a target file or directory.

.DESCRIPTION
    Creates a symbolic link at the specified -Path, or derives the link
    location automatically from the current directory when -Path is omitted.

    When -Path is omitted, the symlink is created directly in the current
    directory, named after the leaf folder of -Target.

    Example (auto-path):
        Target : Z:\repo\t2\contrib\unreal_qt\py\unreal_qt
        CWD    : Z:\some\place
        Link   : Z:\some\place\unreal_qt -> <Target>

.PARAMETER Target
    The file or directory the symlink should point to.

.PARAMETER Path
    Full path for the symlink. If omitted, the symlink is placed inside a
    subdirectory of the current directory named after the leaf of -Target.

.EXAMPLE
    # Auto-derive the link location from the current directory
    .\create_link.ps1 -Target Z:\repo\t2\contrib\unreal_qt\py\unreal_qt

.EXAMPLE
    # Provide an explicit link path
    .\create_link.ps1 -Target Z:\repo\t2\contrib\unreal_qt\py\unreal_qt -Path C:\links\unreal_qt
#>
param(
    [Parameter(Mandatory, HelpMessage="Path to the target file or directory.")]
    [string]$Target,

    [Parameter(HelpMessage="Full path for the symlink. Defaults to <CWD>\<TargetLeaf>.")]
    [string]$Path
)

function Test-DeveloperModeEnabled {
    <#
    .SYNOPSIS
        Returns $true if Windows Developer Mode is enabled.

    .DESCRIPTION
        Developer Mode grants the "Create symbolic links" privilege to
        standard (non-admin) users. Checking this up front lets symlink
        creation skip straight to elevation only when it's actually
        necessary, instead of always attempting non-elevated first and
        reacting to the failure.

    .OUTPUTS
        bool: $true if Developer Mode is enabled.

    #>
    [CmdletBinding()]
    [OutputType([bool])]
    param()

    $key = Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\AppModelUnlock' -ErrorAction SilentlyContinue
    return [bool]($key -and $key.AllowDevelopmentWithoutDevLicense -eq 1)
}


function Test-IsElevated {
    <#
    .SYNOPSIS
        Returns $true if the current process is running with administrator rights.

    .OUTPUTS
        bool: $true if elevated.

    #>
    [CmdletBinding()]
    [OutputType([bool])]
    param()

    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = [Security.Principal.WindowsPrincipal]::new($identity)
    return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function ConvertTo-UncPath {
    <#
    .SYNOPSIS
        Converts a mapped drive path to a UNC path when a mapping is available.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [string]$Path
    )

    if ($Path.Length -lt 2 -or $Path[1] -ne ':') {
        return $Path
    }

    $drive = $Path.Substring(0, 2).ToUpperInvariant()
    $remainder = $Path.Substring(2)
    $uncRoot = $null

    try {
        $uncRoot = (Get-CimInstance -ClassName Win32_MappedLogicalDisk `
            -Filter "DeviceID='$drive'" -ErrorAction Stop).ProviderName
    } catch {
        $uncRoot = $null
    }

    if (-not $uncRoot) {
        $driveLetter = $drive.Substring(0, 1)
        $networkKey = "HKCU:\Network\$driveLetter"
        $networkProperties = Get-ItemProperty -LiteralPath $networkKey `
            -Name 'RemotePath' -ErrorAction SilentlyContinue
        if ($networkProperties) {
            $uncRoot = $networkProperties.RemotePath
        }
    }

    if (-not $uncRoot) {
        return $Path
    }

    return ($uncRoot.TrimEnd('\') + $remainder)
}

# Resolve target to an absolute path and verify it exists
$resolvedTarget = ConvertTo-UncPath `
    -Path (Resolve-Path $Target -ErrorAction Stop).ProviderPath

# Determine the symlink path
if ($Path) {
    $linkPath = $Path
} else {
    $targetLeaf = Split-Path -Leaf $resolvedTarget
    $linkPath   = Join-Path (Get-Location) $targetLeaf
}
$linkPath = ConvertTo-UncPath -Path $linkPath

# Create parent directory if it doesn't already exist
$parentDir = Split-Path -Parent $linkPath
if ($parentDir -and -not (Test-Path $parentDir)) {
    New-Item -ItemType Directory -Path $parentDir -Force | Out-Null
    Write-Host "Created directory : $parentDir"
}

# Bail out if the link already exists
if (Test-Path $linkPath) {
    Write-Error "A file or directory already exists at: $linkPath"
    exit 1
}

# Create the symbolic link. Developer Mode or an already-elevated session
# both grant the "Create symbolic links" privilege without a UAC prompt --
# check for either up front rather than reactively elevating on failure, so
# an already-elevated caller never gets hit with a redundant second prompt.
if ((Test-DeveloperModeEnabled) -or (Test-IsElevated)) {
    try {
        New-Item -ItemType SymbolicLink -Path $linkPath -Target $resolvedTarget -ErrorAction Stop | Out-Null
        Write-Host "Created symlink   : $linkPath"
        Write-Host "          -> $resolvedTarget"
    } catch {
        Write-Error "Failed to create symlink: $_"
        exit 1
    }
} else {
    Write-Warning "Developer Mode is not enabled and this session isn't elevated. Requesting elevation (you'll see a UAC prompt)..."
    $escapedLink = $linkPath.Replace("'", "''")
    $escapedTarget = $resolvedTarget.Replace("'", "''")
    $escapedParent = if ($parentDir) { $parentDir.Replace("'", "''") } else { '' }
    $inner = "try {"
    if ($parentDir) {
        $inner += " [void][System.IO.Directory]::CreateDirectory('$escapedParent');"
    }
    $inner += " if (Test-Path -LiteralPath '$escapedLink') { throw 'A file or directory already exists at: $escapedLink' };"
    $inner += " New-Item -ItemType SymbolicLink -Path '$escapedLink' -Target '$escapedTarget' -ErrorAction Stop | Out-Null"
    $inner += "} catch { Write-Error `$_; exit 1 }"
    $encoded = [Convert]::ToBase64String(
        [Text.Encoding]::Unicode.GetBytes($inner)
    )
    $process = Start-Process -FilePath 'powershell.exe' -Verb RunAs `
        -ArgumentList "-NoProfile -NonInteractive -EncodedCommand $encoded" -Wait -PassThru
    if ($null -eq $process) {
        Write-Error "Elevation was cancelled or the elevated process could not be started."
        exit 1
    }
    if ($process.ExitCode -ne 0) {
        Write-Error "Elevated symlink creation failed with exit code $($process.ExitCode)."
        exit $process.ExitCode
    }
    if (-not (Test-Path -LiteralPath $linkPath)) {
        Write-Error "Elevated process completed but the symlink was not created: $linkPath"
        exit 1
    }
    Write-Host "Created symlink   : $linkPath"
    Write-Host "          -> $resolvedTarget"
}
