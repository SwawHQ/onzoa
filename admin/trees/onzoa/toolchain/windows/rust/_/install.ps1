Set-StrictMode -Version 2.0

. (Join-Path $PSScriptRoot '..\..\_\download-cache.ps1')
. (Join-Path $PSScriptRoot '..\..\..\..\bootstrap\windows\_\builder\filesystem.ps1')
. (Join-Path $PSScriptRoot 'process.ps1')
. (Join-Path $PSScriptRoot 'inventory.ps1')

function Install-OnzoaRustIntoToolchainStage {
    param(
        [Parameter(Mandatory = $true)][object]$Context,
        [Parameter(Mandatory = $true)][object]$Contract,
        [Parameter(Mandatory = $true)][string]$StagedToolchainRoot,
        [Parameter(Mandatory = $true)][string]$RustInstallRoot
    )

    $RustRoot = Assert-OnzoaPathInsideRoot `
        -Path (Join-Path $StagedToolchainRoot 'r') `
        -Root $Context.StageRoot `
        -Activity 'staging the Rust toolchain'
    if (Test-OnzoaPathExists -Path $RustRoot) {
        throw "Rust stage must not already exist: $RustRoot"
    }
    $Installer = Get-OnzoaVerifiedArtifact `
        -Context $Context `
        -Source ([string]$Contract.RustupInitUrl) `
        -ExpectedLength ([long]$Contract.RustupInitLength) `
        -ExpectedSha256 ([string]$Contract.RustupInitSha256) `
        -Description 'rustup-init executable'
    $RustInstallRoot = Assert-OnzoaPathInsideRoot `
        -Path $RustInstallRoot `
        -Root $Context.StageRoot `
        -Activity 'installing a normalized Rust toolchain'
    $InstallLock = Enter-OnzoaFileLock `
        -Path (Join-Path $Context.LockRoot 'rust-install.lock') `
        -ControlledRoot $Context.DataRepo `
        -TimeoutSeconds 1800
    try {
        if (Test-OnzoaPathExists -Path $RustInstallRoot) {
            Remove-OnzoaControlledPathWithRetry `
                -Path $RustInstallRoot `
                -ControlledRoot $Context.StageRoot `
                -Activity 'cleaning interrupted Rust installation work'
        }
        [void][IO.Directory]::CreateDirectory(
            (Join-Path $RustInstallRoot 'c')
        )
        [void][IO.Directory]::CreateDirectory(
            (Join-Path $RustInstallRoot 'r')
        )

        Write-Host (
            "[STEP] Installing Rust $($Contract.RustToolchain) " +
            "($($Contract.RustProfile))..."
        ) -ForegroundColor Cyan
        Invoke-OnzoaRustupInstaller `
            -Contract $Contract `
            -InstallerPath $Installer `
            -RustRoot $RustInstallRoot
        $Probe = Get-OnzoaRustProbe `
            -Contract $Contract `
            -RustRoot $RustInstallRoot
        $ToolchainName = Get-OnzoaRustToolchainName -Contract $Contract
        $InstalledSysroot = Assert-OnzoaPathInsideRoot `
            -Path (Join-Path $RustInstallRoot "r\toolchains\$ToolchainName") `
            -Root $Context.StageRoot `
            -Activity 'normalizing the Rust sysroot'
        [void](Assert-OnzoaControlledRoot `
            -Root $InstalledSysroot `
            -Description 'installed Rust sysroot')
        Move-OnzoaControlledPathWithRetry `
            -Source $InstalledSysroot `
            -Destination $RustRoot `
            -ControlledRoot $Context.StageRoot `
            -Activity 'normalizing the Rust sysroot'
        $Record = New-OnzoaRustInstallRecord `
            -Contract $Contract `
            -Probe $Probe `
            -RustRoot $RustRoot `
            -ControlledRoot $Context.StageRoot
        if (-not (Test-OnzoaRustInstallRecord `
            -Record $Record `
            -Contract $Contract `
            -RustRoot $RustRoot `
            -ControlledRoot $Context.StageRoot `
            -Detailed
        )) {
            throw 'Staged Rust installation failed its receipt check.'
        }
        return $Record
    } finally {
        try {
            if (Test-OnzoaPathExists -Path $RustInstallRoot) {
                Remove-OnzoaControlledPathWithRetry `
                    -Path $RustInstallRoot `
                    -ControlledRoot $Context.StageRoot `
                    -Activity 'cleaning Rust installation work'
            }
        } finally {
            $InstallLock.Dispose()
        }
    }
}
