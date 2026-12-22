Set-StrictMode -Version 2.0

. (Join-Path $PSScriptRoot '..\..\..\..\bootstrap\windows\_\builder\foundation.ps1')

$script:OnzoaRustRecipeVersion = '2'

function Get-OnzoaRustAmbientOverrideNames {
    return [string[]]@(
        'RUSTUP_TOOLCHAIN'
        'RUSTUP_TOOLCHAIN_SOURCE'
        'RUSTUP_DIST_SERVER'
        'RUSTUP_DIST_ROOT'
        'RUSTUP_UPDATE_ROOT'
        'RUSTUP_VERSION'
        'RUSTUP_INIT_SKIP_PATH_CHECK'
    )
}

function Get-OnzoaRustToolchainName {
    param([Parameter(Mandatory = $true)][object]$Contract)

    return "$($Contract.RustToolchain)-$($Contract.PlatformTargetId)"
}

function Get-OnzoaRustDefinitionId {
    param([Parameter(Mandatory = $true)][object]$Contract)

    return Get-OnzoaTextSha256 -Value ([string]::Join("`n", @(
        'onzoa.bootstrap.rust-definition/v1'
        "recipe=$script:OnzoaRustRecipeVersion"
        "target=$($Contract.PlatformTargetId)"
        "toolchain=$($Contract.RustToolchain)"
        "profile=$($Contract.RustProfile)"
        "rustupVersion=$($Contract.RustupInitVersion)"
        "rustupUrl=$($Contract.RustupInitUrl)"
        "rustupLength=$($Contract.RustupInitLength)"
        "rustupSha256=$($Contract.RustupInitSha256)"
    )))
}

function Get-OnzoaRustRequiredPaths {
    param([Parameter(Mandatory = $true)][object]$Contract)

    return [string[]]@(
        'bin\rustc.exe'
        'bin\cargo.exe'
        'bin\rustdoc.exe'
        (
            'lib\rustlib\' +
            "manifest-rust-std-$($Contract.PlatformTargetId)"
        )
    )
}
