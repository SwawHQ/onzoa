Set-StrictMode -Version 2.0

. (Join-Path $PSScriptRoot '..\builder\foundation.ps1')

function Read-OnzoaWindowsHostContract {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)][string]$PlatformTargetId
    )

    $Contract = Read-OnzoaJsonFile `
        -Path $Path `
        -Description 'Windows Host build contract'
    Assert-OnzoaObjectFields `
        -Value $Contract `
        -Expected @(
            'schema', 'package', 'tool', 'version', 'staticCrt',
            'buildArtifact', 'artifact', 'maximumBytes'
        ) `
        -Description 'Windows Host build contract'
    if ([string]$Contract.schema -cne 'onzoa.host-build/v2') {
        throw 'Unsupported Windows Host build contract schema.'
    }
    if ($PlatformTargetId -cne 'x86_64-pc-windows-msvc') {
        throw 'Windows Host v2 supports x86_64-pc-windows-msvc only.'
    }
    if ([string]$Contract.package -cne 'onzoa-host' -or
        [string]$Contract.tool -cne 'onzoa/core/host' -or
        [string]$Contract.version -cne '1.0.10' -or
        [string]$Contract.buildArtifact -cne 'onzoa-host.exe' -or
        [string]$Contract.artifact -cne 'onzoa-host.exe' -or
        $Contract.staticCrt -isnot [bool] -or
        -not [bool]$Contract.staticCrt) {
        throw 'Windows Host build identity is invalid.'
    }
    $MaximumBytes = [long]$Contract.maximumBytes
    if ($MaximumBytes -le 0 -or $MaximumBytes -gt 64MB) {
        throw 'Windows Host maximumBytes is invalid.'
    }
    return [pscustomobject][ordered]@{
        Schema = [string]$Contract.schema
        Revision = Get-OnzoaFileSha256 -Path $Path
        PlatformTargetId = $PlatformTargetId
        ProductPackage = [string]$Contract.package
        ToolId = [string]$Contract.tool
        ToolVersion = [string]$Contract.version
        BuildBinary = [string]$Contract.buildArtifact
        ProductBinary = [string]$Contract.artifact
        StaticCrt = [bool]$Contract.staticCrt
        MaximumBytes = $MaximumBytes
    }
}
