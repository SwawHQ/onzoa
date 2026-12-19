Set-StrictMode -Version 2.0

. (Join-Path $PSScriptRoot 'builder\foundation.ps1')
. (Join-Path $PSScriptRoot 'builder\filesystem.ps1')
. (Join-Path $PSScriptRoot 'host\contract.ps1')
. (Join-Path $PSScriptRoot 'user\contract.ps1')

function Assert-OnzoaAdminInitializationDirectory {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)][string]$Description
    )

    $Item = Get-Item -LiteralPath $Path -Force -ErrorAction SilentlyContinue
    if ($null -eq $Item -or -not $Item.PSIsContainer -or
        ($Item.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
        throw "$Description must be a regular directory: $Path"
    }
    return [string]$Item.FullName
}

function Read-OnzoaHostVersionPointer {
    param([Parameter(Mandatory = $true)][string]$Path)

    $Pointer = Assert-OnzoaRegularFile `
        -Path $Path `
        -Description 'Host version pointer' `
        -MaximumBytes 128
    [byte[]]$Bytes = [IO.File]::ReadAllBytes([string]$Pointer.FullName)
    if ($Bytes.Count -lt 6 -or $Bytes[$Bytes.Count - 1] -ne 10 -or
        @($Bytes | Where-Object { $_ -gt 127 }).Count -ne 0) {
        throw "Host version pointer has invalid framing: $Path"
    }
    $ContentLength = $Bytes.Count - 1
    if ($ContentLength -gt 0 -and $Bytes[$ContentLength - 1] -eq 13) {
        $ContentLength--
    }
    $Version = [Text.Encoding]::ASCII.GetString($Bytes, 0, $ContentLength)
    if ($Version -cnotmatch
        '^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$') {
        throw "Host version pointer is not an exact version: $Path"
    }
    return $Version
}

function Publish-OnzoaAdminHostVersionPointer {
    param(
        [Parameter(Mandatory = $true)][object]$Context,
        [Parameter(Mandatory = $true)][object]$HostToolRelease
    )

    $PlatformContract = Read-OnzoaWindowsBootstrapContract `
        -Path (Join-Path $PSScriptRoot 'contract.json')
    $Contract = Read-OnzoaWindowsHostContract `
        -Path (Join-Path $PSScriptRoot 'host\contract.json') `
        -PlatformTargetId $PlatformContract.PlatformTargetId
    if ([string]$HostToolRelease.ToolId -cne $Contract.ToolId -or
        [string]$HostToolRelease.Version -cne $Contract.ToolVersion -or
        [string]$HostToolRelease.PlatformTargetId -cne
            $Contract.PlatformTargetId) {
        throw 'Host Tool Release does not match its build contract.'
    }

    $DataHome = Assert-OnzoaAdminInitializationDirectory `
        -Path (Join-Path $Context.OnzoaRoot 'data') `
        -Description 'DataHome'
    $AdminRoot = Assert-OnzoaAdminInitializationDirectory `
        -Path (Join-Path $DataHome 'admin') `
        -Description 'Admin UserHome'
    $HostRoot = Join-Path $AdminRoot 'host'
    [void][IO.Directory]::CreateDirectory($HostRoot)
    $HostRoot = Assert-OnzoaAdminInitializationDirectory `
        -Path $HostRoot `
        -Description 'Admin Host selection root'
    $PointerPath = Join-Path `
        $HostRoot `
        "current.$($Contract.PlatformTargetId)"
    $Lock = Enter-OnzoaFileLock `
        -Path (Join-Path $HostRoot (
            ".select-$($Contract.PlatformTargetId).lock"
        )) `
        -ControlledRoot $HostRoot `
        -TimeoutSeconds 1800
    try {
        $Matches = $false
        try {
            $Matches = (Read-OnzoaHostVersionPointer `
                -Path $PointerPath) -ceq $Contract.ToolVersion
        } catch {}
        if (-not $Matches) {
            Write-OnzoaTextAtomic `
                -Path $PointerPath `
                -Content "$($Contract.ToolVersion)`n" `
                -ControlledRoot $HostRoot
        }
        if ((Read-OnzoaHostVersionPointer `
            -Path $PointerPath) -cne $Contract.ToolVersion) {
            throw 'Host version pointer publication failed.'
        }
        return $PointerPath
    } finally {
        $Lock.Dispose()
    }
}

function Publish-OnzoaAdminUserCli {
    param(
        [Parameter(Mandatory = $true)][object]$Context,
        [Parameter(Mandatory = $true)][object]$BootstrapRelease
    )

    $PlatformContract = Read-OnzoaWindowsBootstrapContract `
        -Path (Join-Path $PSScriptRoot 'contract.json')
    $Contract = Read-OnzoaWindowsUserCliContract `
        -Path (Join-Path $PSScriptRoot 'user\contract.json') `
        -PlatformTargetId $PlatformContract.PlatformTargetId
    $Sources = @($BootstrapRelease.Artifacts | Where-Object {
        [string]$_.Name -ceq [string]$Contract.ProductBinary
    })
    if ($Sources.Count -ne 1) {
        throw 'Bootstrap Release must contain exactly one User CLI.'
    }
    $Source = $Sources[0]
    $DataHome = Assert-OnzoaAdminInitializationDirectory `
        -Path (Join-Path $Context.OnzoaRoot 'data') `
        -Description 'DataHome'
    $Destination = Join-Path $DataHome 'admin.exe'
    $Existing = Get-Item -LiteralPath $Destination -Force -ErrorAction SilentlyContinue
    if ($null -ne $Existing -and
        -not $Existing.PSIsContainer -and
        ($Existing.Attributes -band [IO.FileAttributes]::ReparsePoint) -eq 0 -and
        [long]$Existing.Length -eq [long]$Source.Length -and
        (Get-OnzoaFileSha256 -Path $Destination) -ceq
            [string]$Source.Sha256) {
        return $Destination
    }
    $Stage = Join-Path $DataHome (
        '.admin-' + [Guid]::NewGuid().ToString('N') + '.tmp'
    )
    $Backup = "$Stage.backup"
    try {
        [IO.File]::Copy([string]$Source.Path, $Stage, $false)
        $Staged = Assert-OnzoaRegularFile `
            -Path $Stage `
            -Description 'staged Admin User CLI' `
            -MaximumBytes $Contract.MaximumBytes
        if ([long]$Staged.Length -ne [long]$Source.Length -or
            (Get-OnzoaFileSha256 -Path $Stage) -cne
                [string]$Source.Sha256) {
            throw 'Staged Admin User CLI is corrupt.'
        }
        $DestinationItem = Get-Item `
            -LiteralPath $Destination `
            -Force `
            -ErrorAction SilentlyContinue
        if ($null -eq $DestinationItem) {
            try {
                [IO.File]::Move($Stage, $Destination)
            } catch {
                $Concurrent = Get-Item `
                    -LiteralPath $Destination `
                    -Force `
                    -ErrorAction SilentlyContinue
                if ($null -eq $Concurrent -or $Concurrent.PSIsContainer -or
                    ($Concurrent.Attributes -band
                        [IO.FileAttributes]::ReparsePoint) -ne 0 -or
                    [long]$Concurrent.Length -ne [long]$Source.Length -or
                    (Get-OnzoaFileSha256 -Path $Destination) -cne
                        [string]$Source.Sha256) {
                    throw
                }
            }
        } elseif ($DestinationItem.PSIsContainer -or
            ($DestinationItem.Attributes -band
                [IO.FileAttributes]::ReparsePoint) -ne 0) {
            throw "Admin User CLI destination is not a regular file: $Destination"
        } else {
            [IO.File]::Replace($Stage, $Destination, $Backup, $true)
        }
        $Published = Assert-OnzoaRegularFile `
            -Path $Destination `
            -Description 'published Admin User CLI' `
            -MaximumBytes $Contract.MaximumBytes
        if ([long]$Published.Length -ne [long]$Source.Length -or
            (Get-OnzoaFileSha256 -Path $Destination) -cne
                [string]$Source.Sha256) {
            throw 'Published Admin User CLI is corrupt.'
        }
    } finally {
        foreach ($WorkPath in @($Stage, $Backup)) {
            if (-not (Test-OnzoaPathExists -Path $WorkPath)) {
                continue
            }
            Remove-OnzoaControlledPathWithRetry `
                -Path $WorkPath `
                -ControlledRoot $DataHome `
                -Activity 'cleaning Admin User CLI publication work'
        }
    }
    return $Destination
}

function Initialize-OnzoaWindowsAdmin {
    param(
        [Parameter(Mandatory = $true)][object]$Context,
        [Parameter(Mandatory = $true)][object]$BootstrapRelease,
        [Parameter(Mandatory = $true)][object]$HostToolRelease
    )

    $UserCliPath = Publish-OnzoaAdminUserCli `
        -Context $Context `
        -BootstrapRelease $BootstrapRelease
    $VersionPointerPath = Publish-OnzoaAdminHostVersionPointer `
        -Context $Context `
        -HostToolRelease $HostToolRelease
    return [pscustomobject][ordered]@{
        UserId = 'admin'
        UserCliPath = $UserCliPath
        HostToolRelease = $HostToolRelease
        HostVersionPointerPath = $VersionPointerPath
    }
}
