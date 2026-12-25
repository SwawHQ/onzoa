Set-StrictMode -Version 2.0

. (Join-Path $PSScriptRoot '..\..\..\..\bootstrap\windows\_\builder\foundation.ps1')
. (Join-Path $PSScriptRoot '..\..\_\inventory.ps1')
. (Join-Path $PSScriptRoot 'definition.ps1')

function Get-OnzoaRustFileShape {
    param(
        [Parameter(Mandatory = $true)][IO.FileInfo]$Item,
        [Parameter(Mandatory = $true)][string]$RelativePath
    )

    if (($Item.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
        throw "Normalized Rust sysroot contains a reparse point: $RelativePath"
    } elseif ($Item.Length -le 0 -or $Item.Length -gt 4GB) {
        throw "Rust installed file is empty or oversized: $RelativePath"
    }
    return [pscustomobject][ordered]@{
        kind = 'file'
        target = ''
        length = [long]$Item.Length
    }
}

function Get-OnzoaRustFileRecords {
    param(
        [Parameter(Mandatory = $true)][string]$RustRoot,
        [Parameter(Mandatory = $true)][string]$ControlledRoot
    )

    $RustRoot = Get-OnzoaFullPath -Path $RustRoot
    $Prefix = $RustRoot.TrimEnd('\', '/') +
        [IO.Path]::DirectorySeparatorChar
    $Records = [Collections.Generic.List[object]]::new()
    foreach ($Item in Get-OnzoaTreeFileItems `
        -Root $RustRoot `
        -ControlledRoot $ControlledRoot `
        -Description 'Rust installation') {
        $FullPath = Get-OnzoaFullPath -Path $Item.FullName
        if (-not $FullPath.StartsWith(
            $Prefix,
            [StringComparison]::OrdinalIgnoreCase
        )) {
            throw "Rust inventory escaped its root: $FullPath"
        }
        $RelativePath = $FullPath.Substring($Prefix.Length)
        [void](Resolve-OnzoaChildPath `
            -Root $RustRoot `
            -RelativePath $RelativePath `
            -Description 'Rust inventory file')
        $Shape = Get-OnzoaRustFileShape `
            -Item $Item `
            -RelativePath $RelativePath
        $Records.Add([pscustomobject][ordered]@{
            path = $RelativePath
            kind = [string]$Shape.kind
            target = [string]$Shape.target
            length = [long]$Shape.length
            sha256 = Get-OnzoaFileSha256 -Path $FullPath
        })
    }
    return Sort-OnzoaPathRecords -Records $Records.ToArray()
}

function New-OnzoaRustInstallRecord {
    param(
        [Parameter(Mandatory = $true)][object]$Contract,
        [Parameter(Mandatory = $true)][object]$Probe,
        [Parameter(Mandatory = $true)][string]$RustRoot,
        [Parameter(Mandatory = $true)][string]$ControlledRoot
    )

    $Files = @(Get-OnzoaRustFileRecords `
        -RustRoot $RustRoot `
        -ControlledRoot $ControlledRoot)
    $RequiredPaths = Get-OnzoaRustRequiredPaths -Contract $Contract
    Assert-OnzoaToolchainPaths $RustRoot $ControlledRoot $RequiredPaths -Full
    return [pscustomobject][ordered]@{
        schema = 'onzoa.bootstrap.rust-install/v3'
        definitionId = Get-OnzoaRustDefinitionId -Contract $Contract
        declaredToolchain = [string]$Contract.RustToolchain
        toolchainName = Get-OnzoaRustToolchainName -Contract $Contract
        profile = [string]$Contract.RustProfile
        host = [string]$Contract.PlatformTargetId
        rustupInit = [pscustomobject][ordered]@{
            version = [string]$Contract.RustupInitVersion
            url = [string]$Contract.RustupInitUrl
            length = [long]$Contract.RustupInitLength
            sha256 = [string]$Contract.RustupInitSha256
        }
        probe = $Probe
        inventory = Get-OnzoaFileInventorySummary `
            -Records $Files `
            -Description 'Rust installation'
    }
}

function Test-OnzoaRustInstallRecord {
    param(
        [Parameter(Mandatory = $true)][object]$Record,
        [Parameter(Mandatory = $true)][object]$Contract,
        [Parameter(Mandatory = $true)][string]$RustRoot,
        [Parameter(Mandatory = $true)][string]$ControlledRoot,
        [switch]$Full,
        [switch]$Detailed
    )

    try {
        Assert-OnzoaObjectFields `
            -Value $Record `
            -Expected @(
                'schema', 'definitionId', 'declaredToolchain',
                'toolchainName', 'profile', 'host', 'rustupInit',
                'probe', 'inventory'
            ) `
            -Description 'Rust install record'
        Assert-OnzoaObjectFields `
            -Value $Record.rustupInit `
            -Expected @('version', 'url', 'length', 'sha256') `
            -Description 'Rust installer record'
        Assert-OnzoaObjectFields `
            -Value $Record.probe `
            -Expected @(
                'rustupVersion', 'rustcVersion', 'rustcCommit',
                'cargoVersion', 'host'
            ) `
            -Description 'Rust probe record'
        if ([string]$Record.schema -cne
                'onzoa.bootstrap.rust-install/v3' -or
            [string]$Record.definitionId -cne
                (Get-OnzoaRustDefinitionId -Contract $Contract) -or
            [string]$Record.declaredToolchain -cne
                [string]$Contract.RustToolchain -or
            [string]$Record.toolchainName -cne
                (Get-OnzoaRustToolchainName -Contract $Contract) -or
            [string]$Record.profile -cne [string]$Contract.RustProfile -or
            [string]$Record.host -cne [string]$Contract.PlatformTargetId -or
            [string]$Record.rustupInit.version -cne
                [string]$Contract.RustupInitVersion -or
            [string]$Record.rustupInit.url -cne
                [string]$Contract.RustupInitUrl -or
            [long]$Record.rustupInit.length -ne
                [long]$Contract.RustupInitLength -or
            [string]$Record.rustupInit.sha256 -cne
                [string]$Contract.RustupInitSha256 -or
            [string]$Record.probe.rustupVersion -cne
                [string]$Contract.RustupInitVersion -or
            [string]$Record.probe.rustcVersion -cne
                [string]$Contract.RustToolchain -or
            [string]$Record.probe.rustcCommit -cnotmatch '^[a-f0-9]{40}$' -or
            [string]$Record.probe.cargoVersion -cnotmatch '^\d+\.\d+\.\d+' -or
            [string]$Record.probe.host -cne [string]$Contract.PlatformTargetId) {
            throw 'Rust install identity record is inconsistent.'
        }

        Assert-OnzoaFileInventorySummary `
            -Summary $Record.inventory `
            -Description 'Rust inventory summary'
        $RequiredPaths = Get-OnzoaRustRequiredPaths -Contract $Contract
        Assert-OnzoaToolchainPaths $RustRoot $ControlledRoot $RequiredPaths -Full:$Full
        if ($Full) {
            $ActualSummary = Get-OnzoaFileInventorySummary `
                -Records @(Get-OnzoaRustFileRecords `
                    -RustRoot $RustRoot `
                    -ControlledRoot $ControlledRoot) `
                -Description 'Rust installation'
            if ([long]$ActualSummary.fileCount -ne
                    [long]$Record.inventory.fileCount -or
                [long]$ActualSummary.totalLength -ne
                    [long]$Record.inventory.totalLength -or
                [string]$ActualSummary.sha256 -cne
                    [string]$Record.inventory.sha256) {
                throw 'Rust full inventory summary changed.'
            }
        }
        return $true
    } catch {
        if ($Detailed) {
            throw
        }
        return $false
    }
}
