Set-StrictMode -Version 2.0

. (Join-Path $PSScriptRoot '..\..\..\bootstrap\windows\_\builder\foundation.ps1')

function Get-OnzoaTreeFileItemsInternal {
    param([Parameter(Mandatory = $true)][string]$Root)

    foreach ($Path in [IO.Directory]::EnumerateFileSystemEntries($Root)) {
        $Item = Get-Item -LiteralPath $Path -Force -ErrorAction Stop
        $IsReparse = ($Item.Attributes -band
            [IO.FileAttributes]::ReparsePoint) -ne 0
        if ($Item.PSIsContainer) {
            if ($IsReparse) {
                throw "Inventory cannot traverse a directory reparse point: $Path"
            }
            Get-OnzoaTreeFileItemsInternal -Root $Item.FullName
        } else {
            Write-Output $Item
        }
    }
}

function Get-OnzoaTreeFileItems {
    param(
        [Parameter(Mandatory = $true)][string]$Root,
        [Parameter(Mandatory = $true)][string]$ControlledRoot,
        [Parameter(Mandatory = $true)][string]$Description
    )

    $Root = Assert-OnzoaPathInsideRoot `
        -Path $Root `
        -Root $ControlledRoot `
        -Activity "inventorying $Description"
    $Item = Get-Item -LiteralPath $Root -Force -ErrorAction SilentlyContinue
    if ($null -eq $Item -or -not $Item.PSIsContainer -or
        ($Item.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
        throw "$Description root must be a regular directory: $Root"
    }
    foreach ($File in Get-OnzoaTreeFileItemsInternal -Root $Root) {
        # Only the release root's own manifest is outside the program inventory.
        if ($File.DirectoryName -ieq $Root -and $File.Name -ieq 'onzoa.tool.json') {
            if ($File.Name -cne 'onzoa.tool.json' -or
                ($File.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
                throw "Invalid Tool Release manifest: $($File.FullName)"
            }
            continue
        }
        $File
    }
}

function Get-OnzoaToolFileRecords {
    param(
        [Parameter(Mandatory = $true)][string]$Root,
        [Parameter(Mandatory = $true)][string]$ControlledRoot
    )

    $Root = Get-OnzoaFullPath -Path $Root
    $Prefix = $Root.TrimEnd('\', '/') +
        [IO.Path]::DirectorySeparatorChar
    $Records = [Collections.Generic.List[object]]::new()
    foreach ($Item in Get-OnzoaTreeFileItems `
        -Root $Root `
        -ControlledRoot $ControlledRoot `
        -Description 'Tool installation') {
        $FullPath = Get-OnzoaFullPath -Path $Item.FullName
        if (($Item.Attributes -band
            [IO.FileAttributes]::ReparsePoint) -ne 0) {
            throw "Tool installation cannot contain a reparse point: $FullPath"
        }
        if ($Item.Length -lt 0 -or $Item.Length -gt 4GB) {
            throw "Installed tool file is oversized: $FullPath"
        }
        if (-not $FullPath.StartsWith(
            $Prefix,
            [StringComparison]::OrdinalIgnoreCase
        )) {
            throw "Tool inventory escaped its root: $FullPath"
        }
        $RelativePath = $FullPath.Substring($Prefix.Length)
        [void](Resolve-OnzoaChildPath `
            -Root $Root `
            -RelativePath $RelativePath `
            -Description 'Tool inventory file')
        $Records.Add([pscustomobject][ordered]@{
            path = $RelativePath
            kind = 'file'
            target = ''
            length = [long]$Item.Length
            sha256 = Get-OnzoaFileSha256 -Path $FullPath
        })
    }
    return Sort-OnzoaPathRecords -Records $Records.ToArray()
}

function Sort-OnzoaPathRecords {
    param(
        [Parameter(Mandatory = $true)]
        [AllowEmptyCollection()]
        [object[]]$Records
    )

    $Sorted = [object[]]@($Records)
    if ($Sorted.Count -gt 1) {
        # Windows paths compare case-insensitively; the ordinal tie-breaker
        # keeps inventory hashes stable across PowerShell/.NET runtimes.
        $Comparison = [Comparison[object]]{
            param($Left, $Right)

            $Result = [StringComparer]::OrdinalIgnoreCase.Compare(
                [string]$Left.path,
                [string]$Right.path
            )
            if ($Result -eq 0) {
                $Result = [StringComparer]::Ordinal.Compare(
                    [string]$Left.path,
                    [string]$Right.path
                )
            }
            return $Result
        }
        [Array]::Sort($Sorted, $Comparison)
    }
    return $Sorted
}

function Assert-OnzoaFileInventoryRecord {
    param(
        [Parameter(Mandatory = $true)][object]$Record,
        [Parameter(Mandatory = $true)][string]$Description
    )

    Assert-OnzoaObjectFields `
        -Value $Record `
        -Expected @('path', 'kind', 'target', 'length', 'sha256') `
        -Description $Description
    $Path = [string]$Record.path
    $Kind = [string]$Record.kind
    $Target = [string]$Record.target
    $Length = [long]$Record.length
    $Sha256 = [string]$Record.sha256
    if ([string]::IsNullOrWhiteSpace($Path) -or
        $Kind -cnotin @('file', 'symlink') -or
        $Length -lt 0 -or $Length -gt 4GB -or
        $Sha256 -cnotmatch '^[a-f0-9]{64}$' -or
        ($Kind -ceq 'file' -and
            -not [string]::IsNullOrEmpty($Target)) -or
        ($Kind -ceq 'symlink' -and
            [string]::IsNullOrWhiteSpace($Target))) {
        throw "$Description is invalid."
    }
}

function Add-OnzoaInventoryDigestValue {
    param(
        [Parameter(Mandatory = $true)][Text.StringBuilder]$Builder,
        [Parameter(Mandatory = $true)][string]$Name,
        [Parameter(Mandatory = $true)][AllowEmptyString()][string]$Value
    )

    $Length = [Text.Encoding]::UTF8.GetByteCount($Value).ToString(
        [Globalization.CultureInfo]::InvariantCulture
    )
    [void]$Builder.Append($Name)
    [void]$Builder.Append('=')
    [void]$Builder.Append($Length)
    [void]$Builder.Append(':')
    [void]$Builder.Append($Value)
    [void]$Builder.Append("`n")
}

function Get-OnzoaFileInventorySummary {
    param(
        [Parameter(Mandatory = $true)]
        [AllowEmptyCollection()]
        [object[]]$Records,
        [Parameter(Mandatory = $true)][string]$Description
    )

    if ($Records.Count -eq 0 -or $Records.Count -gt 200000) {
        throw "$Description file count is invalid."
    }
    $Sorted = @(Sort-OnzoaPathRecords -Records $Records)
    $Seen = [Collections.Generic.HashSet[string]]::new(
        [StringComparer]::OrdinalIgnoreCase
    )
    $Builder = [Text.StringBuilder]::new()
    [void]$Builder.Append("onzoa.file-inventory/v1`n")
    [long]$TotalLength = 0
    foreach ($Record in $Sorted) {
        Assert-OnzoaFileInventoryRecord `
            -Record $Record `
            -Description "$Description file record"
        if (-not $Seen.Add([string]$Record.path)) {
            throw "$Description contains a duplicate path: $($Record.path)"
        }
        $TotalLength += [long]$Record.length
        Add-OnzoaInventoryDigestValue `
            -Builder $Builder -Name 'path' -Value (([string]$Record.path).Replace('\', '/'))
        Add-OnzoaInventoryDigestValue `
            -Builder $Builder -Name 'kind' -Value ([string]$Record.kind)
        Add-OnzoaInventoryDigestValue `
            -Builder $Builder -Name 'target' -Value ([string]$Record.target)
        Add-OnzoaInventoryDigestValue `
            -Builder $Builder -Name 'length' -Value (
                ([long]$Record.length).ToString(
                    [Globalization.CultureInfo]::InvariantCulture
                )
            )
        Add-OnzoaInventoryDigestValue `
            -Builder $Builder -Name 'sha256' -Value ([string]$Record.sha256)
    }
    return [pscustomobject][ordered]@{
        schema = 'onzoa.file-inventory/v1'
        fileCount = [long]$Sorted.Count
        totalLength = $TotalLength
        sha256 = Get-OnzoaTextSha256 -Value $Builder.ToString()
    }
}

function Assert-OnzoaFileInventorySummary {
    param(
        [Parameter(Mandatory = $true)][object]$Summary,
        [Parameter(Mandatory = $true)][string]$Description
    )

    Assert-OnzoaObjectFields `
        -Value $Summary `
        -Expected @('schema', 'fileCount', 'totalLength', 'sha256') `
        -Description $Description
    if ($Summary.schema -isnot [string] -or $Summary.sha256 -isnot [string] -or
        ($Summary.fileCount -isnot [int] -and $Summary.fileCount -isnot [long]) -or
        ($Summary.totalLength -isnot [int] -and $Summary.totalLength -isnot [long]) -or
        [string]$Summary.schema -cne
            'onzoa.file-inventory/v1' -or
        [long]$Summary.fileCount -le 0 -or
        [long]$Summary.fileCount -gt 200000 -or
        [long]$Summary.totalLength -le 0 -or
        [string]$Summary.sha256 -cnotmatch '\A[a-f0-9]{64}\z') {
        throw "$Description is invalid."
    }
}

function Assert-OnzoaToolchainPaths {
    param(
        [Parameter(Mandatory = $true)][string]$Root,
        [Parameter(Mandatory = $true)][string]$ControlledRoot,
        [Parameter(Mandatory = $true)][string[]]$RequiredPaths,
        [switch]$Full
    )

    $Root = Assert-OnzoaPathInsideRoot $Root $ControlledRoot 'checking the toolchain root'
    foreach ($Relative in $RequiredPaths) {
        if (-not $Full -and -not $Relative.EndsWith('.exe', [StringComparison]::Ordinal)) {
            continue
        }
        $Path = Resolve-OnzoaChildPath $Root $Relative 'toolchain file'
        $Path = Assert-OnzoaPathInsideRoot $Path $Root 'checking a toolchain file'
        [void](Assert-OnzoaRegularFile -Path $Path -Description 'Toolchain file' -MaximumBytes 4GB)
    }
}
