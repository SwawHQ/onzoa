Set-StrictMode -Version 2.0

. (Join-Path $PSScriptRoot '..\builder\foundation.ps1')

function Get-OnzoaUserCliContractStrings {
    param(
        [Parameter(Mandatory = $true)][object[]]$Values,
        [Parameter(Mandatory = $true)][string]$Description,
        [Parameter(Mandatory = $true)][string]$Pattern
    )

    if ($Values.Count -eq 0 -or $Values.Count -gt 32) {
        throw "$Description must contain between 1 and 32 values."
    }
    $Result = [Collections.Generic.List[string]]::new()
    foreach ($Value in $Values) {
        $Text = [string]$Value
        if ($Text -cnotmatch $Pattern) {
            throw "$Description contains an invalid value: $Text"
        }
        $Result.Add($Text)
    }
    return [string[]]$Result.ToArray()
}

function Read-OnzoaWindowsUserCliContract {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)][string]$PlatformTargetId
    )

    $Contract = Read-OnzoaJsonFile `
        -Path $Path `
        -Description 'Windows User CLI build contract'
    Assert-OnzoaObjectFields `
        -Value $Contract `
        -Expected @(
            'schema', 'buildArtifact', 'artifact', 'sources', 'compilerArguments',
            'linkerArguments', 'libraries', 'maximumBytes'
        ) `
        -Description 'Windows User CLI build contract'
    if ([string]$Contract.schema -cne 'onzoa.user-cli-build/v1') {
        throw 'Unsupported Windows User CLI build contract schema.'
    }
    if ($PlatformTargetId -cne 'x86_64-pc-windows-msvc') {
        throw 'Windows User CLI v1 supports x86_64-pc-windows-msvc only.'
    }
    $BuildArtifact = ([string]$Contract.buildArtifact).Trim()
    if ($BuildArtifact -cne 'onzoa-user.exe') {
        throw 'Windows User CLI build artifact is invalid.'
    }
    $Artifact = ([string]$Contract.artifact).Trim()
    if ($Artifact -cne 'user.exe') {
        throw 'Windows User CLI artifact must be user.exe.'
    }
    [string[]]$Sources = Get-OnzoaUserCliContractStrings `
        -Values @($Contract.sources) `
        -Description 'Windows User CLI sources' `
        -Pattern '^[A-Za-z0-9][A-Za-z0-9._-]{0,127}\.c$'
    if ($Sources.Count -ne 4 -or
        $Sources[0] -cne 'host.c' -or
        $Sources[1] -cne 'identity.c' -or
        $Sources[2] -cne 'protocol.c' -or
        $Sources[3] -cne 'user.c') {
        throw 'Windows User CLI sources are invalid.'
    }
    [string[]]$CompilerArguments = Get-OnzoaUserCliContractStrings `
        -Values @($Contract.compilerArguments) `
        -Description 'Windows User CLI compiler arguments' `
        -Pattern '^/[A-Za-z0-9:._+-]+$'
    [string[]]$LinkerArguments = Get-OnzoaUserCliContractStrings `
        -Values @($Contract.linkerArguments) `
        -Description 'Windows User CLI linker arguments' `
        -Pattern '^/[A-Za-z0-9:._+-]+$'
    [string[]]$Libraries = Get-OnzoaUserCliContractStrings `
        -Values @($Contract.libraries) `
        -Description 'Windows User CLI libraries' `
        -Pattern '^[A-Za-z0-9][A-Za-z0-9._+-]{0,127}\.lib$'
    $MaximumBytes = [long]$Contract.maximumBytes
    if ($MaximumBytes -le 0 -or $MaximumBytes -gt 1MB) {
        throw 'Windows User CLI maximumBytes is invalid.'
    }

    return [pscustomobject][ordered]@{
        Schema = [string]$Contract.schema
        Revision = Get-OnzoaFileSha256 -Path $Path
        PlatformTargetId = $PlatformTargetId
        BuildBinary = $BuildArtifact
        ProductBinary = $Artifact
        Sources = $Sources
        CompilerArguments = $CompilerArguments
        LinkerArguments = $LinkerArguments
        Libraries = $Libraries
        MaximumBytes = $MaximumBytes
    }
}
