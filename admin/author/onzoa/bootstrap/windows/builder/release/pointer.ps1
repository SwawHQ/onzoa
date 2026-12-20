Set-StrictMode -Version 2.0

. (Join-Path $PSScriptRoot 'release.ps1')

function Read-OnzoaReleasePointerBytes {
    param([Parameter(Mandatory = $true)][string]$Path)

    $Path = Get-OnzoaFullPath -Path $Path
    $Item = Get-Item `
        -LiteralPath $Path `
        -Force `
        -ErrorAction SilentlyContinue
    if ($null -eq $Item -or $Item.PSIsContainer -or
        ($Item.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
        throw "Release pointer is missing or unsafe: $Path"
    }
    $Stream = [IO.File]::Open(
        $Path,
        [IO.FileMode]::Open,
        [IO.FileAccess]::Read,
        [IO.FileShare]::Read
    )
    try {
        if ($Stream.Length -ne 65) {
            throw "Release pointer has invalid framing: $Path"
        }
        [byte[]]$Bytes = [byte[]]::new(65)
        $Offset = 0
        while ($Offset -lt $Bytes.Length) {
            $Read = $Stream.Read($Bytes, $Offset, $Bytes.Length - $Offset)
            if ($Read -le 0) {
                break
            }
            $Offset += $Read
        }
        if ($Offset -ne $Bytes.Length -or $Stream.ReadByte() -ne -1) {
            throw "Release pointer has invalid framing: $Path"
        }
        return ,$Bytes
    } finally {
        $Stream.Dispose()
    }
}

function Read-OnzoaSelectedRelease {
    param(
        [Parameter(Mandatory = $true)][string]$ReleasesRoot,
        [Parameter(Mandatory = $true)][object[]]$Contracts
    )

    $PlatformTargetId = Get-OnzoaReleasePlatformTargetId `
        -Contracts $Contracts
    $ReleasePointerPath = Join-Path `
        $ReleasesRoot `
        "current.$PlatformTargetId"
    [byte[]]$Bytes = Read-OnzoaReleasePointerBytes `
        -Path $ReleasePointerPath
    if ($Bytes.Count -ne 65 -or $Bytes[64] -ne 10) {
        throw "Release pointer has invalid framing: $ReleasePointerPath"
    }
    $ReleaseId = [Text.Encoding]::ASCII.GetString($Bytes, 0, 64)
    if ($ReleaseId -cnotmatch '^[a-f0-9]{64}$') {
        throw "Release pointer has an invalid identity: $ReleasePointerPath"
    }
    return Read-OnzoaRelease `
        -ReleaseRoot (Join-Path $ReleasesRoot $ReleaseId) `
        -ReleaseId $ReleaseId `
        -Contracts $Contracts `
        -ReleasesRoot $ReleasesRoot
}

function Publish-OnzoaReleasePointer {
    param(
        [Parameter(Mandatory = $true)][string]$ReleasesRoot,
        [Parameter(Mandatory = $true)][string]$PlatformTargetId,
        [Parameter(Mandatory = $true)][string]$ReleaseId
    )

    $PlatformTargetId = Get-OnzoaSafeSegment `
        -Value $PlatformTargetId `
        -Description 'Release pointer target ID'
    if ($ReleaseId -cnotmatch '^[a-f0-9]{64}$') {
        throw 'Release pointer identity must be a lowercase SHA-256 digest.'
    }
    $ReleasePointerPath = Join-Path $ReleasesRoot "current.$PlatformTargetId"
    $Content = "$ReleaseId`n"
    $MatchesCurrent = $false
    try {
        [byte[]]$ExistingBytes = Read-OnzoaReleasePointerBytes `
            -Path $ReleasePointerPath
        $MatchesCurrent = [Text.Encoding]::ASCII.GetString($ExistingBytes) -ceq
            $Content
    } catch {}
    if ($MatchesCurrent) {
        return $ReleasePointerPath
    }
    Write-OnzoaTextAtomic `
        -Path $ReleasePointerPath `
        -Content $Content `
        -ControlledRoot $ReleasesRoot
    return $ReleasePointerPath
}
