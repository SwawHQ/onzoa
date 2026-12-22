Set-StrictMode -Version 2.0

. (Join-Path $PSScriptRoot 'builder\foundation.ps1')
. (Join-Path $PSScriptRoot 'builder\filesystem.ps1')
. (Join-Path $PSScriptRoot 'tools\contract.ps1')
. (Join-Path $PSScriptRoot 'host\contract.ps1')

$script:OnzoaToolSchema = 'onzoa.tool/v1'

function Assert-OnzoaToolDirectory {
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

function Get-OnzoaToolIdSegments {
    param([Parameter(Mandatory = $true)][string]$ToolId)

    [string[]]$Segments = @($ToolId.Split('/'))
    if ($Segments.Count -ne 3) {
        throw "ToolId must contain Publisher/Group/Tool: $ToolId"
    }
    foreach ($Segment in $Segments) {
        if ($Segment -cnotmatch '^[a-z0-9][a-z0-9._+-]*$') {
            throw "ToolId contains an invalid segment: $ToolId"
        }
    }
    return $Segments
}

function Initialize-OnzoaCanonicalToolDirectory {
    param(
        [Parameter(Mandatory = $true)][string]$Parent,
        [Parameter(Mandatory = $true)][string]$Segment,
        [Parameter(Mandatory = $true)][string]$Description
    )

    [void](Assert-OnzoaToolDirectory `
        -Path $Parent `
        -Description "$Description parent")
    $MatchingItems = @(Get-ChildItem -LiteralPath $Parent -Force | Where-Object {
        [string]::Equals(
            [string]$_.Name,
            $Segment,
            [StringComparison]::OrdinalIgnoreCase
        )
    })
    if ($MatchingItems.Count -gt 1) {
        throw "$Description has ambiguous case variants below: $Parent"
    }
    if ($MatchingItems.Count -eq 1) {
        if ([string]$MatchingItems[0].Name -cne $Segment) {
            throw (
                "$Description has non-canonical name '$($MatchingItems[0].Name)'; " +
                "expected '$Segment': $($MatchingItems[0].FullName)"
            )
        }
        return Assert-OnzoaToolDirectory `
            -Path ([string]$MatchingItems[0].FullName) `
            -Description $Description
    }

    $Path = Join-Path $Parent $Segment
    [void][IO.Directory]::CreateDirectory($Path)
    $Item = Get-Item -LiteralPath $Path -Force
    if ([string]$Item.Name -cne $Segment) {
        throw (
            "$Description has non-canonical name '$($Item.Name)'; " +
            "expected '$Segment': $($Item.FullName)"
        )
    }
    return Assert-OnzoaToolDirectory `
        -Path ([string]$Item.FullName) `
        -Description $Description
}

function Assert-OnzoaToolVersion {
    param([Parameter(Mandatory = $true)][string]$Version)

    if ($Version -cnotmatch '^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$') {
        throw "Tool Version must be exact MAJOR.MINOR.PATCH: $Version"
    }
    return $Version
}

function Assert-OnzoaToolExecutableLength {
    param(
        [Parameter(Mandatory = $true)]$Value,
        [Parameter(Mandatory = $true)][string]$ManifestPath
    )

    if (($Value -isnot [int]) -and ($Value -isnot [long])) {
        throw (
            'Tool Release manifest executable length must be a JSON integer: ' +
            $ManifestPath
        )
    }
    $Length = [long]$Value
    if ($Length -le 0) {
        throw (
            'Tool Release manifest executable length must be positive: ' +
            $ManifestPath
        )
    }
    return $Length
}

function Read-OnzoaToolRelease {
    param(
        [Parameter(Mandatory = $true)][string]$ReleaseRoot,
        [Parameter(Mandatory = $true)][object]$Contract,
        [Parameter(Mandatory = $true)][object]$SourceArtifact,
        [Parameter(Mandatory = $true)][string]$ToolsRoot
    )

    $ReleaseRoot = Assert-OnzoaPathInsideRoot `
        -Path $ReleaseRoot `
        -Root $ToolsRoot `
        -Activity 'reading an Admin Tool Release'
    [void](Assert-OnzoaToolDirectory `
        -Path $ReleaseRoot `
        -Description 'Tool Release root')
    [string[]]$ExpectedNames = @(
        'onzoa.tool.json',
        [string]$Contract.ProductBinary
    )
    [string[]]$ActualNames = @(
        Get-ChildItem -LiteralPath $ReleaseRoot -Force |
            ForEach-Object { [string]$_.Name }
    )
    if ($ActualNames.Count -ne $ExpectedNames.Count) {
        throw "Tool Release membership is invalid: $ReleaseRoot"
    }
    foreach ($Name in $ExpectedNames) {
        if ($ActualNames -cnotcontains $Name) {
            throw "Tool Release membership is invalid: $ReleaseRoot"
        }
    }

    $ManifestPath = Join-Path $ReleaseRoot 'onzoa.tool.json'
    $Manifest = Read-OnzoaJsonFile `
        -Path $ManifestPath `
        -Description 'Tool Release manifest'
    Assert-OnzoaObjectFields `
        -Value $Manifest `
        -Expected @(
            'schema', 'tool', 'version', 'platformTargetId', 'executable'
        ) `
        -Description 'Tool Release manifest'
    Assert-OnzoaObjectFields `
        -Value $Manifest.executable `
        -Expected @('name', 'length', 'sha256') `
        -Description 'Tool Release executable record'
    $ManifestExecutableLength = Assert-OnzoaToolExecutableLength `
        -Value $Manifest.executable.length `
        -ManifestPath $ManifestPath
    $ExecutablePath = Resolve-OnzoaChildPath `
        -Root $ReleaseRoot `
        -RelativePath ([string]$Contract.ProductBinary) `
        -Description 'Tool Release executable'
    $Executable = Assert-OnzoaRegularFile `
        -Path $ExecutablePath `
        -Description 'Tool Release executable' `
        -MaximumBytes ([long]$Contract.MaximumBytes)
    $Sha256 = Get-OnzoaFileSha256 -Path $ExecutablePath
    if ([string]$Manifest.schema -cne $script:OnzoaToolSchema -or
        [string]$Manifest.tool -cne [string]$Contract.ToolId -or
        [string]$Manifest.version -cne [string]$Contract.ToolVersion -or
        [string]$Manifest.platformTargetId -cne
            [string]$Contract.PlatformTargetId -or
        [string]$Manifest.executable.name -cne
            [string]$Contract.ProductBinary -or
        $ManifestExecutableLength -ne [long]$Executable.Length -or
        [string]$Manifest.executable.sha256 -cne $Sha256 -or
        [long]$SourceArtifact.Length -ne [long]$Executable.Length -or
        [string]$SourceArtifact.Sha256 -cne $Sha256) {
        throw "Tool Release validation failed: $ReleaseRoot"
    }

    return [pscustomobject][ordered]@{
        ToolId = [string]$Contract.ToolId
        Version = [string]$Contract.ToolVersion
        PlatformTargetId = [string]$Contract.PlatformTargetId
        Root = $ReleaseRoot
        ManifestPath = $ManifestPath
        ExecutablePath = $ExecutablePath
        Length = [long]$Executable.Length
        Sha256 = $Sha256
    }
}

function Publish-OnzoaWindowsBootstrapTools {
    param(
        [Parameter(Mandatory = $true)][object]$Context,
        [Parameter(Mandatory = $true)][object]$BootstrapRelease
    )

    $PlatformContract = Read-OnzoaWindowsBootstrapContract `
        -Path (Join-Path $PSScriptRoot 'contract.json')
    $Contracts = @(
        Read-OnzoaWindowsToolContracts `
            -Path (Join-Path $PSScriptRoot 'tools\contract.json') `
            -PlatformTargetId $PlatformContract.PlatformTargetId
        Read-OnzoaWindowsHostContract `
            -Path (Join-Path $PSScriptRoot 'host\contract.json') `
            -PlatformTargetId $PlatformContract.PlatformTargetId
    )
    if ([string]$BootstrapRelease.PlatformTargetId -cne
        [string]$PlatformContract.PlatformTargetId) {
        throw 'Bootstrap Release target does not match Tool publication target.'
    }

    Publish-OnzoaWindowsToolArtifacts -Context $Context -Contracts $Contracts `
        -Artifacts $BootstrapRelease.Artifacts -PlatformTargetId $PlatformContract.PlatformTargetId
}

# Both full releases and single-product builds pass verified, immutable inputs.
function Publish-OnzoaWindowsToolArtifacts {
    param(
        [Parameter(Mandatory = $true)][object]$Context,
        [Parameter(Mandatory = $true)][object[]]$Contracts,
        [Parameter(Mandatory = $true)][object[]]$Artifacts,
        [Parameter(Mandatory = $true)][string]$PlatformTargetId
    )

    $OnzoaRoot = Assert-OnzoaToolDirectory `
        -Path ([string]$Context.OnzoaRoot) `
        -Description 'OnzoaRoot'
    $AdminRoot = Assert-OnzoaToolDirectory `
        -Path (Join-Path $OnzoaRoot 'admin') `
        -Description 'Admin UserHome'
    $ToolsRoot = Join-Path $AdminRoot 'tools'
    [void][IO.Directory]::CreateDirectory($ToolsRoot)
    $ToolsRoot = Assert-OnzoaToolDirectory `
        -Path $ToolsRoot `
        -Description 'Admin tool root'

    $Lock = Enter-OnzoaFileLock `
        -Path (Join-Path $ToolsRoot (
            ".publish-$($PlatformTargetId).lock"
        )) `
        -ControlledRoot $ToolsRoot `
        -TimeoutSeconds 1800
    try {
        foreach ($WorkItem in Get-ChildItem -LiteralPath $ToolsRoot -Force) {
            if ([string]$WorkItem.Name -cmatch
                '^\.publish-[a-f0-9]{32}\.tmp$') {
                Remove-OnzoaControlledPathWithRetry `
                    -Path ([string]$WorkItem.FullName) `
                    -ControlledRoot $ToolsRoot `
                    -Activity 'cleaning interrupted Tool publication'
            }
        }

        $Published = [Collections.Generic.List[object]]::new()
        foreach ($Contract in $Contracts) {
            [string[]]$Segments = Get-OnzoaToolIdSegments `
                -ToolId ([string]$Contract.ToolId)
            $Version = Assert-OnzoaToolVersion `
                -Version ([string]$Contract.ToolVersion)
            $SourceArtifacts = @($Artifacts | Where-Object {
                [string]$_.Name -ceq [string]$Contract.ProductBinary
            })
            if ($SourceArtifacts.Count -ne 1) {
                throw (
                    'Publication input does not contain exactly one tool ' +
                    "artifact: $($Contract.ProductBinary)"
                )
            }
            $SourceArtifact = $SourceArtifacts[0]
            $ToolParent = $ToolsRoot
            foreach ($Segment in @(
                $Segments[0], $Segments[1], $Segments[2],
                [string]$Contract.PlatformTargetId
            )) {
                $ToolParent = Initialize-OnzoaCanonicalToolDirectory `
                    -Parent $ToolParent `
                    -Segment $Segment `
                    -Description 'Tool identity directory'
            }
            $ReleaseRoot = Join-Path $ToolParent $Version
            if (Test-OnzoaPathExists -Path $ReleaseRoot) {
                $Published.Add((Read-OnzoaToolRelease `
                    -ReleaseRoot $ReleaseRoot `
                    -Contract $Contract `
                    -SourceArtifact $SourceArtifact `
                    -ToolsRoot $ToolsRoot))
                continue
            }

            $StageRoot = Join-Path $ToolsRoot (
                '.publish-' + [Guid]::NewGuid().ToString('N') + '.tmp'
            )
            [void][IO.Directory]::CreateDirectory($StageRoot)
            try {
                $Destination = Join-Path `
                    $StageRoot `
                    ([string]$Contract.ProductBinary)
                [IO.File]::Copy(
                    [string]$SourceArtifact.Path,
                    $Destination,
                    $false
                )
                $Executable = Assert-OnzoaRegularFile `
                    -Path $Destination `
                    -Description 'staged tool executable' `
                    -MaximumBytes ([long]$Contract.MaximumBytes)
                $Sha256 = Get-OnzoaFileSha256 -Path $Destination
                if ([long]$Executable.Length -ne [long]$SourceArtifact.Length -or
                    $Sha256 -cne [string]$SourceArtifact.Sha256) {
                    throw "Staged tool executable is corrupt: $Destination"
                }
                $Manifest = [ordered]@{
                    schema = $script:OnzoaToolSchema
                    tool = [string]$Contract.ToolId
                    version = $Version
                    platformTargetId = [string]$Contract.PlatformTargetId
                    executable = [ordered]@{
                        name = [string]$Contract.ProductBinary
                        length = [long]$Executable.Length
                        sha256 = $Sha256
                    }
                }
                [IO.File]::WriteAllText(
                    (Join-Path $StageRoot 'onzoa.tool.json'),
                    (ConvertTo-OnzoaJsonText -Value $Manifest),
                    [Text.UTF8Encoding]::new($false)
                )
                [void](Read-OnzoaToolRelease `
                    -ReleaseRoot $StageRoot `
                    -Contract $Contract `
                    -SourceArtifact $SourceArtifact `
                    -ToolsRoot $ToolsRoot)
                Move-OnzoaControlledPathWithRetry `
                    -Source $StageRoot `
                    -Destination $ReleaseRoot `
                    -ControlledRoot $ToolsRoot `
                    -Activity 'publishing an immutable Tool Release'
                $Published.Add((Read-OnzoaToolRelease `
                    -ReleaseRoot $ReleaseRoot `
                    -Contract $Contract `
                    -SourceArtifact $SourceArtifact `
                    -ToolsRoot $ToolsRoot))
                Write-Host (
                    "[TOOL] $($Contract.ToolId) $Version " +
                    $Contract.PlatformTargetId
                ) -ForegroundColor Green
            } finally {
                if (Test-OnzoaPathExists -Path $StageRoot) {
                    Remove-OnzoaControlledPathWithRetry `
                        -Path $StageRoot `
                        -ControlledRoot $ToolsRoot `
                        -Activity 'cleaning Tool publication work'
                }
            }
        }
        return $Published.ToArray()
    } finally {
        $Lock.Dispose()
    }
}
