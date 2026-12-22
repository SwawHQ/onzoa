Set-StrictMode -Version 2.0

. (Join-Path $PSScriptRoot 'install-store.ps1')
. (Join-Path $PSScriptRoot 'locator.ps1')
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

    $Stage = Assert-OnzoaPathInsideRoot $Stage $Context.StageRoot 'publishing a payload'
    $Target = Get-OnzoaToolchainReleasePath $Context $Contract $Name
    $Platform = $Contract.PlatformTargetId
    $Id = Get-OnzoaPayloadId $Platform $Record.inventory.sha256
    $Physical = [ordered]@{
        schema = 'onzoa.tool-payload/v1'
        payloadId = $Id
        platformTargetId = $Platform
        inventory = $Record.inventory
    }
    $Path = Join-Path $Stage 'onzoa.payload.json'
    if (Test-OnzoaPathExists $Path) { throw "Reserved payload member: $Path" }
    Write-OnzoaTextAtomic -Path $Path -Content (ConvertTo-OnzoaJsonText $Physical) `
        -ControlledRoot $Context.StageRoot
    Assert-OnzoaToolchainRecord $Name $Record $Contract $Stage $Context.StageRoot -Full
    [void](Assert-OnzoaNativeTreePathBudget -Root $Stage -Description 'Staged payload')
    [void](Assert-OnzoaPathInsideRoot $Context.PayloadRoot $Context.OnzoaRoot 'opening payload pool')
    [void][IO.Directory]::CreateDirectory($Context.PayloadRoot)
    $Lock = Enter-OnzoaFileLock -Path (Join-Path $Context.PayloadRoot '.payload.lock') `
        -ControlledRoot $Context.ToolsRoot -TimeoutSeconds 1800
    try {
        $Slot = Get-OnzoaPayloadSelection $Context $Id
        if (Test-OnzoaPathExists $Slot.Path) {
            $Existing = Read-OnzoaPayloadManifest $Slot.Path $Platform $Id
            if ($Existing.inventory.fileCount -ne $Record.inventory.fileCount -or
                $Existing.inventory.totalLength -ne $Record.inventory.totalLength) {
                throw "Inconsistent payload summary: $($Slot.Path)"
            }
            Assert-OnzoaToolchainRecord $Name $Record $Contract $Slot.Path $Context.PayloadRoot -Full
        } else {
            $ValidatePayload = {
                param($Candidate)
                [void](Read-OnzoaPayloadManifest $Candidate $Platform $Id)
                return $true
            }
            Publish-OnzoaInstallDirectory -StagedPath $Stage -TargetPath $Slot.Path `
                -ControlledRoot $Context.OnzoaRoot -Name 'tool payload' -Validate $ValidatePayload
        }

        $Logical = New-OnzoaToolchainManifest $Contract $Name $Record $Slot.Locator $Id
        if (Test-OnzoaPathExists $Target) {
            $Existing = Read-OnzoaToolchainRelease $Context $Contract $Name $Target
            if ((ConvertTo-Json $Existing.Manifest -Depth 12 -Compress) -cne
                (ConvertTo-Json $Logical -Depth 12 -Compress)) {
                throw "Immutable toolchain release conflict: $Target"
            }
            return $Existing
        }
        $Temp = Join-Path $Context.ToolsRoot ".publish-$([guid]::NewGuid().ToString('N')).tmp"
        [void][IO.Directory]::CreateDirectory($Temp)
        try {
            Write-OnzoaTextAtomic -Path (Join-Path $Temp 'onzoa.tool.json') `
                -Content (ConvertTo-OnzoaJsonText $Logical) -ControlledRoot $Context.ToolsRoot
            $ComponentName = $Name
            $ValidateRelease = {
                param($Candidate)
                [void](Read-OnzoaToolchainRelease $Context $Contract $ComponentName $Candidate)
                return $true
            }
            Publish-OnzoaInstallDirectory -StagedPath $Temp -TargetPath $Target `
                -ControlledRoot $Context.ToolsRoot -Name 'toolchain release' -Validate $ValidateRelease
        } finally {
            if (Test-OnzoaPathExists $Temp) {
                Remove-OnzoaControlledPathWithRetry $Temp $Context.ToolsRoot 'cleaning release staging'
            }
        }
        return Read-OnzoaToolchainRelease $Context $Contract $Name $Target
    } finally {
        $Lock.Dispose()
    }
}

function Get-OnzoaToolchainComponent {
    param($Context, $Contract, [ValidateSet('rust','msvc')][string]$Name,
        [switch]$Install, [switch]$Full)

    $Target = Get-OnzoaToolchainReleasePath $Context $Contract $Name
    if (-not $Install -or (Test-OnzoaPathExists $Target)) {
        return Read-OnzoaToolchainRelease $Context $Contract $Name $Target -Full:$Full
    }
    # Serialize assembly of this component only. The pool lock is taken after downloads.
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
        RustRoot = $Rust.PayloadRoot
        MsvcRoot = $Msvc.PayloadRoot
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
