Set-StrictMode -Version 2.0

. (Join-Path $PSScriptRoot 'install-store.ps1')
. (Join-Path $PSScriptRoot '..\..\..\bootstrap\windows\_\builder\path-budget.ps1')
. (Join-Path $PSScriptRoot '..\rust\_\install.ps1')
. (Join-Path $PSScriptRoot '..\msvc\_\install.ps1')

. (Join-Path $PSScriptRoot 'manifest.ps1')

function Initialize-OnzoaToolchainWorkRoot {
    param(
        [Parameter(Mandatory = $true)][object]$Context,
        [Parameter(Mandatory = $true)][string]$Name
    )

    $WorkRoot = Assert-OnzoaPathInsideRoot `
        -Path (Join-Path $Context.StageRoot $Name) `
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

function Publish-OnzoaToolchainComponent {
    param($Context, $Contract, [ValidateSet('rust','msvc')][string]$Name, $Record, $Stage)

    $Stage = Assert-OnzoaPathInsideRoot $Stage $Context.StageRoot 'publishing a toolchain release'
    $Target = Get-OnzoaToolchainReleasePath $Context $Contract $Name
    $Manifest = New-OnzoaToolchainManifest $Contract $Name $Record
    $Path = Join-Path $Stage 'onzoa.tool.json'
    if (Test-OnzoaPathExists $Path) {
        throw "Reserved manifest path already exists: $Path"
    }
    Write-OnzoaTextAtomic -Path $Path -Content (ConvertTo-OnzoaJsonText $Manifest) `
        -ControlledRoot $Context.StageRoot

    # Check both locations before the atomic directory rename.
    $Longest = Assert-OnzoaNativeTreePathBudget -Root $Stage -Description 'Staged Tool Release'
    [void](Assert-OnzoaNativePathBudget -Paths @($Target + $Longest.Substring($Stage.Length)) `
        -Description 'Installed Tool Release')
    $ComponentName = $Name
    $ValidateRelease = {
        param($Candidate)
        [void](Read-OnzoaToolchainRelease $Context $Contract $ComponentName $Candidate `
            -Full:($Candidate -ceq $Stage))
        return $true
    }
    Publish-OnzoaInstallDirectory -StagedPath $Stage -TargetPath $Target `
        -ControlledRoot $Context.OnzoaRoot -Name 'toolchain release' -Validate $ValidateRelease
    return Read-OnzoaToolchainRelease $Context $Contract $Name $Target
}

function Get-OnzoaToolchainComponent {
    param($Context, $Contract, [ValidateSet('rust','msvc')][string]$Name,
        [switch]$Install, [switch]$Full)

    $Target = Get-OnzoaToolchainReleasePath $Context $Contract $Name
    if (-not $Install -or (Test-OnzoaPathExists $Target)) {
        return Read-OnzoaToolchainRelease $Context $Contract $Name $Target -Full:$Full
    }
    # Serialize assembly and publication of this component only.
    $Lock = Enter-OnzoaFileLock -Path (Join-Path $Context.LockRoot "toolchain-$Name.lock") `
        -ControlledRoot $Context.DataRepo -TimeoutSeconds 1800
    try {
        if (Test-OnzoaPathExists $Target) {
            return Read-OnzoaToolchainRelease $Context $Contract $Name $Target -Full:$Full
        }
        $Work = Initialize-OnzoaToolchainWorkRoot $Context $Name
        try {
            $Publish = Join-Path $Work 'publish'
            [void][IO.Directory]::CreateDirectory($Publish)
            if ($Name -ceq 'rust') {
                $Record = Install-OnzoaRustIntoToolchainStage $Context $Contract $Publish $Context.RustupStageRoot
                $Stage = Join-Path $Publish 'r'
            } else {
                $Record = Install-OnzoaMsvcIntoToolchainStage $Context $Contract $Publish (Join-Path $Work 'msi')
                $Stage = Join-Path $Publish 'm'
            }
            return Publish-OnzoaToolchainComponent $Context $Contract $Name $Record $Stage
        } finally {
            Remove-OnzoaControlledResidues -ControlledRoot $Context.StageRoot `
                -Paths @($Work) -Activity 'cleaning staged toolchain data'
        }
    } finally {
        $Lock.Dispose()
    }
}

function Get-OnzoaBootstrapToolchain {
    param($Context, $Contract, [switch]$ReadOnly, [switch]$Full)

    Assert-OnzoaToolchainInstallPathBudget -Context $Context -Contract $Contract
    $Msvc = Get-OnzoaToolchainComponent $Context $Contract msvc -Install:(-not $ReadOnly) -Full:$Full
    $Rust = Get-OnzoaToolchainComponent $Context $Contract rust -Install:(-not $ReadOnly) -Full:$Full
    return [pscustomobject]@{
        Rust = $Rust
        Msvc = $Msvc
        RustRoot = $Rust.Root
        MsvcRoot = $Msvc.Root
    }
}

function Get-OnzoaValidToolchain {
    param($Context, $Contract)

    try {
        return Get-OnzoaBootstrapToolchain $Context $Contract -ReadOnly
    } catch {
        return $null
    }
}

function Test-OnzoaToolchainFullInventory {
    param($Context, $Contract, [switch]$Detailed)

    try {
        [void](Get-OnzoaBootstrapToolchain $Context $Contract -ReadOnly -Full)
        return $true
    } catch {
        if ($Detailed) { throw }
        return $false
    }
}
