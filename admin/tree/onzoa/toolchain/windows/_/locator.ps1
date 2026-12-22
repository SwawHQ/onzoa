Set-StrictMode -Version 2.0

. (Join-Path $PSScriptRoot '..\..\..\bootstrap\windows\_\builder\foundation.ps1')

$script:OnzoaToolchainLocatorMinimumLength = 7
$script:OnzoaToolchainLocatorMaximumLength = 12

function Get-OnzoaPayloadLocatorIdentity {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)][object]$Context
    )

    $Path = Assert-OnzoaPathInsideRoot `
        -Path $Path `
        -Root $Context.PayloadRoot `
        -Activity 'inspecting a Bootstrap toolchain locator'
    $Item = Get-Item -LiteralPath $Path -Force -ErrorAction SilentlyContinue
    if ($null -eq $Item) {
        return $null
    }
    if (-not $Item.PSIsContainer -or
        ($Item.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
        throw "Bootstrap toolchain locator is not a regular directory: $Path"
    }
    $MetadataPath = Join-Path $Path 'onzoa.payload.json'
    try {
        $Metadata = Read-OnzoaJsonFile `
            -Path $MetadataPath `
            -Description 'Bootstrap toolchain locator metadata' `
            -MaximumBytes 16KB
    } catch {
        throw (
            "Bootstrap toolchain locator metadata is missing or corrupt at " +
            "'$Path'. " +
            $_.Exception.Message
        )
    }
    $IdProperty = $Metadata.PSObject.Properties['payloadId']
    if ($null -eq $IdProperty -or
        [string]$IdProperty.Value -cnotmatch '\A[a-f0-9]{64}\z' -or
        -not ([string]$IdProperty.Value).StartsWith([IO.Path]::GetFileName($Path), [StringComparison]::Ordinal)) {
        throw "Bootstrap toolchain locator has no valid complete identity: $Path"
    }
    return [string]$IdProperty.Value
}

function Get-OnzoaPayloadSelection {
    param(
        [Parameter(Mandatory = $true)][object]$Context,
        [Parameter(Mandatory = $true)][string]$PayloadId
    )

    if ($PayloadId -cnotmatch '\A[a-f0-9]{64}\z') {
        throw "Invalid complete PayloadId '$PayloadId'."
    }
    $PayloadRoot = Assert-OnzoaPathInsideRoot `
        -Path $Context.PayloadRoot `
        -Root $Context.OnzoaRoot `
        -Activity 'using the Bootstrap toolchain store'
    [void][IO.Directory]::CreateDirectory($PayloadRoot)
    [void](Assert-OnzoaControlledRoot `
        -Root $PayloadRoot `
        -Description 'Bootstrap toolchain store')
    $FirstAvailable = $null
    for (
        $Length = $script:OnzoaToolchainLocatorMinimumLength
        $Length -le $script:OnzoaToolchainLocatorMaximumLength
        $Length++
    ) {
        $Locator = $PayloadId.Substring(0, $Length)
        [void](Get-OnzoaSafeSegment `
            -Value $Locator `
            -Description 'toolchain locator')
        $Path = Assert-OnzoaPathInsideRoot `
            -Path (Join-Path $PayloadRoot $Locator) `
            -Root $PayloadRoot `
            -Activity 'selecting a Bootstrap toolchain locator'
        $ExistingId = Get-OnzoaPayloadLocatorIdentity `
            -Path $Path `
            -Context $Context
        if ($null -eq $ExistingId) {
            if ($null -eq $FirstAvailable) {
                $FirstAvailable = [pscustomobject][ordered]@{
                    Locator = $Locator
                    Path = $Path
                }
            }
            continue
        }
        if ($ExistingId -ceq $PayloadId) {
            return [pscustomobject][ordered]@{
                Locator = $Locator
                Path = $Path
            }
        }
    }
    if ($null -ne $FirstAvailable) {
        return $FirstAvailable
    }
    throw (
        'Bootstrap toolchain locator collision exhausted prefixes ' +
        "$($script:OnzoaToolchainLocatorMinimumLength) through " +
        "$($script:OnzoaToolchainLocatorMaximumLength) for " +
        "$PayloadId."
    )
}
