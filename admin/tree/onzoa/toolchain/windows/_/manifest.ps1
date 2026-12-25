Set-StrictMode -Version 2.0

. (Join-Path $PSScriptRoot 'inventory.ps1')

$script:OnzoaToolSchema = 'onzoa.tool/v3'

function Read-OnzoaToolManifest {
    param([string]$Path, [switch]$Toolchain)

    $Manifest = Read-OnzoaJsonFile -Path $Path -Description 'Tool Release manifest' -MaximumBytes 1MB
    if ($Manifest.schema -isnot [string] -or $Manifest.schema -cne $script:OnzoaToolSchema) {
        throw "Expected $script:OnzoaToolSchema at '$Path'. Use a fresh OnzoaRoot or a new release version."
    }
    $Fields = @('schema', 'tool', 'version', 'platformTargetId', 'executables', 'inventory')
    if ($Toolchain) { $Fields += @('payload', 'metadata') }
    Assert-OnzoaObjectFields $Manifest $Fields 'Tool Release manifest'
    Assert-OnzoaFileInventorySummary $Manifest.inventory 'Tool Release inventory'
    if ($Manifest.tool -isnot [string] -or $Manifest.version -isnot [string] -or
        $Manifest.platformTargetId -isnot [string]) {
        throw "Invalid Tool Release manifest: $Path"
    }
    return $Manifest
}

function Get-OnzoaPayloadId {
    param([string]$PlatformTargetId, [string]$InventorySha256)

    return Get-OnzoaTextSha256 -Value ([string]::Join("`n", @(
        'onzoa.tool-payload/v1'
        "platformTargetId=$PlatformTargetId"
        "inventory.sha256=$InventorySha256"
    )))
}

function Get-OnzoaToolchainReleasePath {
    param($Context, $Contract, [ValidateSet('rust','msvc')][string]$Name)

    $Version = $Contract.($Name + 'ReleaseVersion')
    $Relative = "onzoa\toolchain\$Name\$($Contract.PlatformTargetId)\$Version"
    return Assert-OnzoaPathInsideRoot -Path (Join-Path $Context.ToolsRoot $Relative) `
        -Root $Context.OnzoaRoot -Activity 'locating toolchain release'
}

function Get-OnzoaToolchainExecutables {
    param($Contract, $Name, $Record)

    $Paths = if ($Name -ceq 'rust') {
        Get-OnzoaRustRequiredPaths -Contract $Contract
    } else {
        Get-OnzoaMsvcRequiredPaths -ToolVersion $Record.toolVersion -SdkVersion $Record.sdkVersion
    }
    $Entries = [ordered]@{}
    foreach ($Path in $Paths) {
        if ($Path.EndsWith('.exe', [StringComparison]::Ordinal)) {
            $Entries.Add([IO.Path]::GetFileName($Path), $Path.Replace('\', '/'))
        }
    }
    return $Entries
}

function New-OnzoaToolchainManifest {
    param($Contract, $Name, $Record, $Locator, $PayloadId)

    $Metadata = [ordered]@{}
    foreach ($Property in $Record.PSObject.Properties) {
        if ($Property.Name -cne 'inventory') {
            $Metadata[$Property.Name] = $Property.Value
        }
    }
    return [ordered]@{
        schema = $script:OnzoaToolSchema
        tool = "onzoa/toolchain/$Name"
        version = $Contract.($Name + 'ReleaseVersion')
        platformTargetId = $Contract.PlatformTargetId
        inventory = $Record.inventory
        payload = [ordered]@{ locator = $Locator; payloadId = $PayloadId }
        executables = Get-OnzoaToolchainExecutables $Contract $Name $Record
        metadata = $Metadata
    }
}

function Assert-OnzoaToolchainRecord {
    param($Name, $Record, $Contract, $Root, $ControlledRoot, [switch]$Full)

    if ($Name -ceq 'rust') {
        [void](Test-OnzoaRustInstallRecord -Record $Record -Contract $Contract `
            -RustRoot $Root -ControlledRoot $ControlledRoot -Detailed -Full:$Full)
    } else {
        [void](Test-OnzoaMsvcInstallRecord -Record $Record -Contract $Contract `
            -MsvcRoot $Root -ControlledRoot $ControlledRoot -Detailed -Full:$Full)
    }
}

function Read-OnzoaToolchainRelease {
    param($Context, $Contract, $Name, [string]$ReleaseRoot, [switch]$Full)

    $Members = @(Get-ChildItem -LiteralPath $ReleaseRoot -Force -ErrorAction Stop)
    if ($Members.Count -ne 1 -or $Members[0].Name -cne 'onzoa.tool.json') {
        throw "Invalid Tool Release members: $ReleaseRoot"
    }
    $Manifest = Read-OnzoaToolManifest -Path $Members[0].FullName -Toolchain
    Assert-OnzoaObjectFields $Manifest.payload @('locator', 'payloadId') 'Payload reference'
    $Locator = $Manifest.payload.locator
    $Id = $Manifest.payload.payloadId
    if ($Manifest.tool -cne "onzoa/toolchain/$Name" -or
        $Manifest.version -cne $Contract.($Name + 'ReleaseVersion') -or
        $Manifest.platformTargetId -cne $Contract.PlatformTargetId -or
        $Locator -isnot [string] -or $Locator -cnotmatch '\A[a-f0-9]{7,12}\z' -or
        $Id -isnot [string] -or $Id -cnotmatch '\A[a-f0-9]{64}\z' -or
        -not $Id.StartsWith($Locator, [StringComparison]::Ordinal)) {
        throw "Invalid toolchain release identity: $ReleaseRoot"
    }
    $Root = Assert-OnzoaPathInsideRoot -Path (Join-Path $Context.PayloadRoot $Locator) `
        -Root $Context.OnzoaRoot -Activity 'reading a toolchain payload'
    if ($Id -cne (Get-OnzoaPayloadId $Contract.PlatformTargetId $Manifest.inventory.sha256)) {
        throw "Toolchain inventory does not match payload identity: $Root"
    }
    [void](Assert-OnzoaControlledRoot -Root $Root -Description 'toolchain payload')

    # Rebuild the domain receipt for the existing recipe and file validators.
    if ($null -ne $Manifest.metadata.PSObject.Properties['inventory']) {
        throw 'Tool metadata must not duplicate the inventory.'
    }
    $Record = $Manifest.metadata.PSObject.Copy()
    $Record | Add-Member -NotePropertyName inventory -NotePropertyValue $Manifest.inventory
    Assert-OnzoaToolchainRecord $Name $Record $Contract $Root $Context.PayloadRoot -Full:$Full
    $Entries = Get-OnzoaToolchainExecutables $Contract $Name $Record
    Assert-OnzoaObjectFields $Manifest.executables @($Entries.Keys) 'Toolchain executables'
    foreach ($Entry in $Entries.Keys) {
        if ($Manifest.executables.$Entry -isnot [string] -or
            $Manifest.executables.$Entry -cne $Entries[$Entry]) {
            throw "Invalid executable binding: $Entry"
        }
    }
    return [pscustomobject]@{
        Root = $ReleaseRoot
        PayloadRoot = $Root
        Manifest = $Manifest
    }
}
