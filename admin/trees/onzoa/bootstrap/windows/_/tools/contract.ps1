Set-StrictMode -Version 2.0

. (Join-Path $PSScriptRoot '..\builder\foundation.ps1')

function Read-OnzoaWindowsToolContracts {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)][string]$PlatformTargetId
    )

    $Contract = Read-OnzoaJsonFile `
        -Path $Path `
        -Description 'Windows Tools build contract'
    Assert-OnzoaObjectFields `
        -Value $Contract `
        -Expected @('schema', 'staticCrt', 'artifacts') `
        -Description 'Windows Tools build contract'
    if ([string]$Contract.schema -cne 'onzoa.tools-build/v5') {
        throw 'Unsupported Windows Tools build contract schema.'
    }
    if ($PlatformTargetId -cne 'x86_64-pc-windows-msvc') {
        throw 'Windows Tools v5 supports x86_64-pc-windows-msvc only.'
    }
    if ($Contract.staticCrt -isnot [bool] -or
        -not [bool]$Contract.staticCrt) {
        throw 'Windows Tools v5 requires staticCrt to be true.'
    }

    $Artifacts = @($Contract.artifacts)
    $Expected = @(
        [pscustomobject][ordered]@{
            Package = 'onzoa-helloworld'
            ToolId = 'onzoa/templates/helloworld'
            Version = '1.0.0'
            BuildArtifact = 'onzoa-helloworld.exe'
            Artifact = 'helloworld.exe'
        }
        [pscustomobject][ordered]@{
            Package = 'onzoa-dev'
            ToolId = 'onzoa/core/dev'
            Version = '1.0.12'
            BuildArtifact = 'onzoa-dev.exe'
            Artifact = 'onzoa-dev.exe'
        }
        [pscustomobject][ordered]@{
            Package = 'onzoa-admin'
            ToolId = 'onzoa/core/admin'
            Version = '1.0.17'
            BuildArtifact = 'onzoa-admin.exe'
            Artifact = 'onzoa-admin.exe'
        }
    )
    if ($Artifacts.Count -ne $Expected.Count) {
        throw 'Windows Tools build contract must declare Helloworld, Dev, and Admin.'
    }

    $Revision = Get-OnzoaFileSha256 -Path $Path
    $Results = [Collections.Generic.List[object]]::new()
    for ($Index = 0; $Index -lt $Artifacts.Count; $Index++) {
        $Artifact = $Artifacts[$Index]
        $Expectation = $Expected[$Index]
        Assert-OnzoaObjectFields `
            -Value $Artifact `
            -Expected @(
                'package', 'tool', 'version', 'buildArtifact', 'artifact',
                'maximumBytes'
            ) `
            -Description 'Windows Tools build artifact contract'
        $Package = ([string]$Artifact.package).Trim()
        $ToolId = ([string]$Artifact.tool).Trim()
        $Version = ([string]$Artifact.version).Trim()
        $BuildArtifact = ([string]$Artifact.buildArtifact).Trim()
        $ProductArtifact = ([string]$Artifact.artifact).Trim()
        if ($Package -cne [string]$Expectation.Package -or
            $ToolId -cne [string]$Expectation.ToolId -or
            $Version -cne [string]$Expectation.Version -or
            $BuildArtifact -cne [string]$Expectation.BuildArtifact -or
            $ProductArtifact -cne [string]$Expectation.Artifact) {
            throw 'Windows Tools build artifact identity is invalid.'
        }
        $MaximumBytes = [long]$Artifact.maximumBytes
        if ($MaximumBytes -le 0 -or $MaximumBytes -gt 64MB) {
            throw 'Windows Core maximumBytes is invalid.'
        }
        $Results.Add([pscustomobject][ordered]@{
            Schema = [string]$Contract.schema
            Revision = $Revision
            PlatformTargetId = $PlatformTargetId
            ProductPackage = $Package
            ToolId = $ToolId
            ToolVersion = $Version
            BuildBinary = $BuildArtifact
            ProductBinary = $ProductArtifact
            StaticCrt = [bool]$Contract.staticCrt
            MaximumBytes = $MaximumBytes
        })
    }
    return $Results.ToArray()
}
