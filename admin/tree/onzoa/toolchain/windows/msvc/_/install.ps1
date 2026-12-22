Set-StrictMode -Version 2.0

. (Join-Path $PSScriptRoot '..\..\..\..\bootstrap\windows\_\builder\filesystem.ps1')
. (Join-Path $PSScriptRoot 'manifest.ps1')
. (Join-Path $PSScriptRoot 'assembly.ps1')
. (Join-Path $PSScriptRoot 'inventory.ps1')

function Get-OnzoaMsvcSdkPayload {
    param(
        [Parameter(Mandatory = $true)][object]$Recipe,
        [Parameter(Mandatory = $true)][string]$LeafName
    )

    $Matches = @($Recipe.SdkPayloads | Where-Object {
        [string]$_.LeafName -ieq $LeafName
    })
    if ($Matches.Count -ne 1) {
        throw (
            "Windows SDK manifest must contain one '$LeafName' payload; " +
            "found $($Matches.Count)."
        )
    }
    return $Matches[0]
}

function Install-OnzoaMsvcIntoToolchainStage {
    param(
        [Parameter(Mandatory = $true)][object]$Context,
        [Parameter(Mandatory = $true)][object]$Contract,
        [Parameter(Mandatory = $true)][string]$StagedToolchainRoot,
        [Parameter(Mandatory = $true)][string]$MsiSourceRoot
    )

    $MsvcRoot = Assert-OnzoaPathInsideRoot `
        -Path (Join-Path $StagedToolchainRoot 'm') `
        -Root $Context.StageRoot `
        -Activity 'staging the MSVC toolchain'
    if (Test-OnzoaPathExists -Path $MsvcRoot) {
        throw "MSVC stage must not already exist: $MsvcRoot"
    }
    Write-Host (
        '[LICENSE] Continuing this non-interactive Bootstrap install ' +
        'constitutes acceptance of the Microsoft Build Tools license: ' +
        [string]$Contract.MsvcLicenseUrl
    ) -ForegroundColor Cyan
    $Recipe = Get-OnzoaMsvcInstallRecipe `
        -Context $Context `
        -Contract $Contract
    Write-Host (
        "[INFO] MSVC package $($Recipe.ToolPackageVersion), " +
        "SDK $($Recipe.SdkPackageId)"
    ) -ForegroundColor DarkGray

    $MsiSourceRoot = Assert-OnzoaPathInsideRoot `
        -Path $MsiSourceRoot `
        -Root $Context.StageRoot `
        -Activity 'staging Windows SDK installer sources'
    if (Test-OnzoaPathExists -Path $MsiSourceRoot) {
        throw "MSVC source stage must not already exist: $MsiSourceRoot"
    }
    $UsedPayloads = [Collections.Generic.List[object]]::new()
    [void][IO.Directory]::CreateDirectory($MsvcRoot)
    try {
        foreach ($Payload in [object[]]$Recipe.ToolPayloads) {
            $Verified = Get-OnzoaMsvcVerifiedPayload `
                -Context $Context `
                -Payload $Payload
            $UsedPayloads.Add($Verified)
            Write-Host "[EXT] $($Payload.LeafName)" -ForegroundColor DarkGray
            Expand-OnzoaMsvcVsix `
                -ArchivePath ([string]$Verified.Path) `
                -Destination $MsvcRoot `
                -ControlledRoot $Context.StageRoot
        }

        $MsiPaths = [Collections.Generic.List[string]]::new()
        $CabNames = [Collections.Generic.HashSet[string]]::new(
            [StringComparer]::OrdinalIgnoreCase
        )
        $CabCandidates = [string[]]@($Recipe.SdkPayloads |
            Where-Object {
                [IO.Path]::GetExtension([string]$_.LeafName) -ieq '.cab'
            } |
            ForEach-Object { [string]$_.LeafName })
        if ($CabCandidates.Count -eq 0) {
            throw 'Windows SDK package exposes no CAB payloads.'
        }
        foreach ($Payload in [object[]]$Recipe.MsiPayloads) {
            $Verified = Get-OnzoaMsvcVerifiedPayload `
                -Context $Context `
                -Payload $Payload
            $UsedPayloads.Add($Verified)
            $MsiPath = Copy-OnzoaMsvcPayloadToSourceRoot `
                -Context $Context `
                -Payload $Payload `
                -VerifiedPath ([string]$Verified.Path) `
                -SourceRoot $MsiSourceRoot
            $MsiPaths.Add($MsiPath)
            foreach ($CabName in Get-OnzoaMsvcCabNames `
                -MsiPath $MsiPath `
                -CandidateNames $CabCandidates) {
                [void]$CabNames.Add($CabName)
            }
        }
        if ($CabNames.Count -eq 0) {
            throw 'Selected Windows SDK MSIs reference no known CAB payloads.'
        }
        foreach ($CabName in $CabNames) {
            $Payload = Get-OnzoaMsvcSdkPayload `
                -Recipe $Recipe `
                -LeafName $CabName
            $Verified = Get-OnzoaMsvcVerifiedPayload `
                -Context $Context `
                -Payload $Payload
            $UsedPayloads.Add($Verified)
            [void](Copy-OnzoaMsvcPayloadToSourceRoot `
                -Context $Context `
                -Payload $Payload `
                -VerifiedPath ([string]$Verified.Path) `
                -SourceRoot $MsiSourceRoot)
        }

        foreach ($MsiPath in $MsiPaths) {
            Write-Host (
                "[MSI] $([IO.Path]::GetFileName($MsiPath))"
            ) -ForegroundColor DarkGray
            Invoke-OnzoaMsvcAdministrativeInstall `
                -Context $Context `
                -MsiPath $MsiPath `
                -Destination $MsvcRoot
            # Administrative installs emit a mutable MSI database beside the SDK.
            # Only the extracted files belong to the portable payload.
            $Database = Join-Path $MsvcRoot ([IO.Path]::GetFileName($MsiPath))
            [void](Assert-OnzoaRegularFile -Path $Database -Description 'staged SDK database')
            Remove-OnzoaControlledPathWithRetry -Path $Database `
                -ControlledRoot $MsvcRoot -Activity 'discarding the staged SDK database'
        }

        $Versions = Complete-OnzoaMsvcAssembly `
            -Context $Context `
            -InstallRoot $MsvcRoot
        $Record = New-OnzoaMsvcInstallRecord `
            -Contract $Contract `
            -Recipe $Recipe `
            -Versions $Versions `
            -UsedPayloads ([object[]]$UsedPayloads.ToArray()) `
            -MsvcRoot $MsvcRoot `
            -ControlledRoot $Context.StageRoot
        if (-not (Test-OnzoaMsvcInstallRecord `
            -Record $Record `
            -Contract $Contract `
            -MsvcRoot $MsvcRoot `
            -ControlledRoot $Context.StageRoot `
            -Detailed
        )) {
            throw 'Staged MSVC installation failed its receipt check.'
        }
        return $Record
    } finally {
        Remove-OnzoaControlledResidues `
            -ControlledRoot $Context.StageRoot `
            -Paths @($MsiSourceRoot) `
            -Activity 'cleaning MSVC installation work data'
    }
}
