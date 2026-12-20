Set-StrictMode -Version 2.0

function Get-OnzoaCargoReleaseConfiguration {
    param(
        [Parameter(Mandatory = $true)][string]$PlatformTargetId,
        [Parameter(Mandatory = $true)][Collections.IDictionary]$EnvironmentVariables
    )

    $Flags = @('-C', 'target-feature=+crt-static', '-C', 'link-arg=/Brepro')
    # Keep rustc source locations in the executable independent of the
    # checkout. Cargo still reads the real, budget-checked cache directory.
    $CargoHome = [string]$EnvironmentVariables['CARGO_HOME']
    if ($CargoHome) {
        $Flags += "--remap-path-prefix=$CargoHome=cargo"
    }
    $EncodedFlags = ConvertTo-Json -InputObject $Flags -Compress
    return "target.$PlatformTargetId.rustflags=$EncodedFlags"
}
