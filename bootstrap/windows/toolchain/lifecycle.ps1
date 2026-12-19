Set-StrictMode -Version 2.0

. (Join-Path $PSScriptRoot 'install-store.ps1')
. (Join-Path $PSScriptRoot 'locator.ps1')
. (Join-Path $PSScriptRoot '..\builder\path-budget.ps1')
. (Join-Path $PSScriptRoot 'rust\install.ps1')
. (Join-Path $PSScriptRoot 'msvc\install.ps1')

$script:OnzoaToolchainRecipeVersion = '3'

function Get-OnzoaToolchainId {
    param([Parameter(Mandatory = $true)][object]$Contract)

    return Get-OnzoaTextSha256 -Value ([string]::Join("`n", @(
        'onzoa.bootstrap.toolchain/v4'
        "recipe=$script:OnzoaToolchainRecipeVersion"
        "target=$($Contract.PlatformTargetId)"
        "rust=$(Get-OnzoaRustDefinitionId -Contract $Contract)"
        "msvc=$(Get-OnzoaMsvcDefinitionId -Contract $Contract)"
    )))
}

function Get-OnzoaToolchainTargetPath {
    param(
        [Parameter(Mandatory = $true)][object]$Context,
        [Parameter(Mandatory = $true)][object]$Contract
    )

    $ToolchainId = Get-OnzoaToolchainId -Contract $Contract
    Assert-OnzoaToolchainInstallPathBudget `
        -Context $Context `
        -Contract $Contract `
        -ToolchainId $ToolchainId
    $Selection = Get-OnzoaToolchainTargetSelection `
        -Context $Context `
        -ToolchainId $ToolchainId
    return [string]$Selection.Path
}

function Get-OnzoaToolchainLayout {
    param(
        [Parameter(Mandatory = $true)][string]$Root,
        [Parameter(Mandatory = $true)][object]$Metadata
    )

    return [pscustomobject][ordered]@{
        Root = Get-OnzoaFullPath -Path $Root
        Metadata = $Metadata
        RustRoot = Join-Path $Root 'r'
        MsvcRoot = Join-Path $Root 'm'
    }
}

function Initialize-OnzoaToolchainWorkRoot {
    param(
        [Parameter(Mandatory = $true)][object]$Context,
        [Parameter(Mandatory = $true)][string]$Locator
    )

    $WorkRoot = Assert-OnzoaPathInsideRoot `
        -Path (Join-Path $Context.StageRoot $Locator) `
        -Root $Context.StageRoot `
        -Activity 'using Bootstrap toolchain work data'
    [void][IO.Directory]::CreateDirectory($WorkRoot)
    [void](Assert-OnzoaControlledRoot `
        -Root $WorkRoot `
        -Description 'Bootstrap toolchain work root')
    foreach ($Item in Get-ChildItem -LiteralPath $WorkRoot -Force) {
        if ([string]$Item.Name -cnotin @('publish', 'msi')) {
            throw "Unknown Bootstrap toolchain work entry: $($Item.FullName)"
        }
        Remove-OnzoaControlledPathWithRetry `
            -Path ([string]$Item.FullName) `
            -ControlledRoot $Context.StageRoot `
            -Activity 'cleaning interrupted Bootstrap toolchain work'
    }
    return $WorkRoot
}

function Get-OnzoaValidToolchain {
    param(
        [Parameter(Mandatory = $true)][object]$Context,
        [Parameter(Mandatory = $true)][object]$Contract,
        [Parameter(Mandatory = $true)][string]$InstallRoot,
        [string]$ControlledRoot = ''
    )

    try {
        if ([string]::IsNullOrWhiteSpace($ControlledRoot)) {
            $ControlledRoot = [string]$Context.ToolchainRoot
        }
        $InstallRoot = Assert-OnzoaPathInsideRoot `
            -Path $InstallRoot `
            -Root $ControlledRoot `
            -Activity 'validating a Bootstrap toolchain'
        $RootItem = Get-Item `
            -LiteralPath $InstallRoot `
            -Force `
            -ErrorAction SilentlyContinue
        if ($null -eq $RootItem -or -not $RootItem.PSIsContainer -or
            ($RootItem.Attributes -band
                [IO.FileAttributes]::ReparsePoint) -ne 0) {
            return $null
        }
        $ExpectedMembers = [ordered]@{
            'r' = 'directory'
            'm' = 'directory'
            'toolchain.json' = 'file'
        }
        $Members = @(Get-ChildItem -LiteralPath $InstallRoot -Force)
        if ($Members.Count -ne $ExpectedMembers.Count) {
            return $null
        }
        foreach ($Member in $Members) {
            $Name = [string]$Member.Name
            if ($ExpectedMembers.Keys -cnotcontains $Name -or
                ($Member.Attributes -band
                    [IO.FileAttributes]::ReparsePoint) -ne 0) {
                return $null
            }
            $ExpectedKind = [string]$ExpectedMembers[$Name]
            if (($ExpectedKind -ceq 'directory') -ne
                [bool]$Member.PSIsContainer) {
                return $null
            }
        }

        $Metadata = Read-OnzoaJsonFile `
            -Path (Join-Path $InstallRoot 'toolchain.json') `
            -Description 'Bootstrap toolchain metadata' `
            -MaximumBytes 32MB
        Assert-OnzoaObjectFields `
            -Value $Metadata `
            -Expected @('schema', 'toolchainId', 'platformTargetId', 'rust', 'msvc') `
            -Description 'Bootstrap toolchain metadata'
        if ([string]$Metadata.schema -cne
                'onzoa.bootstrap.toolchain/v4' -or
            [string]$Metadata.toolchainId -cne
                (Get-OnzoaToolchainId -Contract $Contract) -or
            [string]$Metadata.platformTargetId -cne [string]$Contract.PlatformTargetId) {
            return $null
        }
        $RustRoot = Join-Path $InstallRoot 'r'
        $MsvcRoot = Join-Path $InstallRoot 'm'
        if (-not (Test-OnzoaRustInstallRecord `
            -Record $Metadata.rust `
            -Contract $Contract `
            -RustRoot $RustRoot `
            -ControlledRoot $ControlledRoot
        ) -or -not (Test-OnzoaMsvcInstallRecord `
            -Record $Metadata.msvc `
            -Contract $Contract `
            -MsvcRoot $MsvcRoot `
            -ControlledRoot $ControlledRoot
        )) {
            return $null
        }
        return Get-OnzoaToolchainLayout `
            -Root $InstallRoot `
            -Metadata $Metadata
    } catch {
        return $null
    }
}

function Test-OnzoaToolchainFullInventory {
    param(
        [Parameter(Mandatory = $true)][object]$Context,
        [Parameter(Mandatory = $true)][object]$Contract,
        [Parameter(Mandatory = $true)][string]$InstallRoot,
        [switch]$Detailed
    )

    try {
        $Toolchain = Get-OnzoaValidToolchain `
            -Context $Context `
            -Contract $Contract `
            -InstallRoot $InstallRoot
        if ($null -eq $Toolchain) {
            throw 'Toolchain failed its fast receipt check.'
        }
        [void](Test-OnzoaRustInstallRecord `
            -Record $Toolchain.Metadata.rust `
            -Contract $Contract `
            -RustRoot $Toolchain.RustRoot `
            -ControlledRoot $Context.ToolchainRoot `
            -Full `
            -Detailed)
        [void](Test-OnzoaMsvcInstallRecord `
            -Record $Toolchain.Metadata.msvc `
            -Contract $Contract `
            -MsvcRoot $Toolchain.MsvcRoot `
            -ControlledRoot $Context.ToolchainRoot `
            -Full `
            -Detailed)
        return $true
    } catch {
        if ($Detailed) {
            throw
        }
        return $false
    }
}

function Get-OnzoaBootstrapToolchain {
    param(
        [Parameter(Mandatory = $true)][object]$Context,
        [Parameter(Mandatory = $true)][object]$Contract
    )

    $ToolchainId = Get-OnzoaToolchainId -Contract $Contract
    Assert-OnzoaToolchainInstallPathBudget `
        -Context $Context `
        -Contract $Contract `
        -ToolchainId $ToolchainId
    while ($true) {
        $Selection = Get-OnzoaToolchainTargetSelection `
            -Context $Context `
            -ToolchainId $ToolchainId
        $TargetPath = [string]$Selection.Path
        $Locator = [string]$Selection.Locator
        $Lock = Enter-OnzoaFileLock `
            -Path (Join-Path $Context.LockRoot "toolchain-$Locator.lock") `
            -ControlledRoot $Context.DataRepo `
            -TimeoutSeconds 1800
        try {
            $ExistingId = Get-OnzoaToolchainLocatorIdentity `
                -Path $TargetPath `
                -Context $Context
            if ($null -ne $ExistingId -and $ExistingId -cne $ToolchainId) {
                continue
            }
            $Ready = Get-OnzoaValidToolchain `
                -Context $Context `
                -Contract $Contract `
                -InstallRoot $TargetPath
            if ($null -ne $Ready) {
                [void](Assert-OnzoaNativeTreePathBudget `
                    -Root $Ready.Root `
                    -Description 'Installed portable toolchain path')
                return $Ready
            }
            $WorkRoot = Initialize-OnzoaToolchainWorkRoot `
                -Context $Context `
                -Locator $Locator
            if ($null -ne $ExistingId) {
                Remove-OnzoaControlledPathWithRetry `
                    -Path $TargetPath `
                    -ControlledRoot $Context.ToolchainRoot `
                    -Activity 'removing an invalid same-identity toolchain'
            }
            $StagedRoot = Join-Path $WorkRoot 'publish'
            $MsiSourceRoot = Join-Path $WorkRoot 'msi'
            $Validation = [pscustomobject]@{ Value = $null }
            $Validate = {
                param($CandidateRoot)

                $CandidateRoot = [IO.Path]::GetFullPath($CandidateRoot)
                if ($CandidateRoot.Equals(
                        [IO.Path]::GetFullPath($StagedRoot),
                        [StringComparison]::OrdinalIgnoreCase
                    )) {
                    $CandidateControlledRoot = $Context.StageRoot
                } elseif ($CandidateRoot.Equals(
                        [IO.Path]::GetFullPath($TargetPath),
                        [StringComparison]::OrdinalIgnoreCase
                    )) {
                    $CandidateControlledRoot = $Context.ToolchainRoot
                } else {
                    return $false
                }
                $Candidate = Get-OnzoaValidToolchain `
                    -Context $Context `
                    -Contract $Contract `
                    -InstallRoot $CandidateRoot `
                    -ControlledRoot $CandidateControlledRoot
                $Validation.Value = $Candidate
                return ($null -ne $Candidate)
            }
            [void][IO.Directory]::CreateDirectory($StagedRoot)
            try {
                Write-Host '[STEP] Installing portable MSVC...' -ForegroundColor Cyan
                $MsvcRecord = Install-OnzoaMsvcIntoToolchainStage `
                    -Context $Context `
                    -Contract $Contract `
                    -StagedToolchainRoot $StagedRoot `
                    -MsiSourceRoot $MsiSourceRoot
                $RustRecord = Install-OnzoaRustIntoToolchainStage `
                    -Context $Context `
                    -Contract $Contract `
                    -StagedToolchainRoot $StagedRoot `
                    -RustInstallRoot $Context.RustupStageRoot
                $Metadata = [ordered]@{
                    schema = 'onzoa.bootstrap.toolchain/v4'
                    toolchainId = $ToolchainId
                    platformTargetId = [string]$Contract.PlatformTargetId
                    rust = $RustRecord
                    msvc = $MsvcRecord
                }
                Write-OnzoaTextAtomic `
                    -Path (Join-Path $StagedRoot 'toolchain.json') `
                    -Content (ConvertTo-OnzoaJsonText -Value $Metadata) `
                    -ControlledRoot $Context.StageRoot
                Publish-OnzoaInstallDirectory `
                    -StagedPath $StagedRoot `
                    -TargetPath $TargetPath `
                    -ControlledRoot $Context.DataRepo `
                    -Name 'Bootstrap toolchain' `
                    -Validate $Validate
                if ($null -eq $Validation.Value -or
                    -not ([string]$Validation.Value.Root).Equals(
                        $TargetPath,
                        [StringComparison]::OrdinalIgnoreCase
                    )) {
                    throw 'Published toolchain validation did not return its target.'
                }
                [void](Assert-OnzoaNativeTreePathBudget `
                    -Root $Validation.Value.Root `
                    -Description 'Installed portable toolchain path')
                return $Validation.Value
            } finally {
                Remove-OnzoaControlledResidues `
                    -ControlledRoot $Context.StageRoot `
                    -Paths @($WorkRoot) `
                    -Activity 'cleaning staged Bootstrap toolchain data'
            }
        } finally {
            $Lock.Dispose()
        }
    }
}
