Set-StrictMode -Version 2.0

. (Join-Path $PSScriptRoot 'inventory.ps1')

function Get-OnzoaPayloadId {
    param([string]$PlatformTargetId, [string]$InventorySha256)

    return Get-OnzoaTextSha256 -Value ([string]::Join("`n", @(
        'onzoa.tool-payload/v1'
        "platformTargetId=$PlatformTargetId"
        "inventory.sha256=$InventorySha256"
    )))
}

function Read-OnzoaPayloadManifest {
    param([string]$Root, [string]$PlatformTargetId, [string]$PayloadId)

    $Manifest = Read-OnzoaJsonFile -Path (Join-Path $Root 'onzoa.payload.json') `
        -Description 'Tool payload' -MaximumBytes 16KB
    $Fields = @('schema', 'platformTargetId', 'payloadId', 'inventory')
    if ($null -ne $Manifest.PSObject.Properties['hint']) {
        $Fields += 'hint'
        if ($Manifest.hint -isnot [string] -or $Manifest.hint.Length -gt 256) {
            throw 'Invalid payload hint.'
        }
    }
    Assert-OnzoaObjectFields $Manifest $Fields 'Tool payload'
    Assert-OnzoaFileInventorySummary $Manifest.inventory 'Payload inventory'
    if ($Manifest.schema -isnot [string] -or $Manifest.platformTargetId -isnot [string] -or
        $Manifest.payloadId -isnot [string] -or
        $Manifest.schema -cne 'onzoa.tool-payload/v1' -or
        $Manifest.platformTargetId -cne $PlatformTargetId -or
        $Manifest.payloadId -cne $PayloadId -or
        $PayloadId -cne (Get-OnzoaPayloadId $PlatformTargetId $Manifest.inventory.sha256)) {
        throw "Invalid payload identity: $Root"
    }
    return $Manifest
}

function Get-OnzoaToolchainReleasePath {
    param($Context, $Contract, [ValidateSet('rust','msvc')][string]$Name)

    $Version = $Contract.($Name + 'ReleaseVersion')
    $Relative = "onzoa\toolchain\$Name\$($Contract.PlatformTargetId)\$Version"
    return Assert-OnzoaPathInsideRoot -Path (Join-Path $Context.ToolsRoot $Relative) `
        -Root $Context.OnzoaRoot -Activity 'locating toolchain release'
}

function New-OnzoaToolchainManifest {
    param($Contract, $Name, $Record, $Locator, $PayloadId)

    $Metadata = [ordered]@{}
    foreach ($Property in $Record.PSObject.Properties) {
        if ($Property.Name -cnotin @('inventory', 'criticalFiles')) {
            $Metadata[$Property.Name] = $Property.Value
        }
    }
    $Entries = [ordered]@{}
    $Files = foreach ($File in $Record.criticalFiles) {
        $Path = $File.path.Replace('\', '/')
        if ($Path.EndsWith('.exe', [StringComparison]::Ordinal)) {
            $Entries[[IO.Path]::GetFileName($Path)] = $Path
        }
        [ordered]@{ path = $Path; length = $File.length; sha256 = $File.sha256 }
    }
    return [ordered]@{
        schema = 'onzoa.tool/v2'
        tool = "onzoa/toolchain/$Name"
        version = $Contract.($Name + 'ReleaseVersion')
        platformTargetId = $Contract.PlatformTargetId
        payload = [ordered]@{ locator = $Locator; payloadId = $PayloadId }
        executables = $Entries
        criticalFiles = @($Files)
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
    $Manifest = Read-OnzoaJsonFile -Path $Members[0].FullName `
        -Description 'Toolchain release' -MaximumBytes 1MB
    Assert-OnzoaObjectFields $Manifest @(
        'schema', 'tool', 'version', 'platformTargetId', 'payload',
        'executables', 'criticalFiles', 'metadata'
    ) 'Toolchain release'
    Assert-OnzoaObjectFields $Manifest.payload @('locator', 'payloadId') 'Payload reference'
    $Locator = $Manifest.payload.locator
    $Id = $Manifest.payload.payloadId
    if ($Manifest.schema -isnot [string] -or $Manifest.tool -isnot [string] -or
        $Manifest.version -isnot [string] -or $Manifest.platformTargetId -isnot [string] -or
        $Manifest.schema -cne 'onzoa.tool/v2' -or
        $Manifest.tool -cne "onzoa/toolchain/$Name" -or
        $Manifest.version -cne $Contract.($Name + 'ReleaseVersion') -or
        $Manifest.platformTargetId -cne $Contract.PlatformTargetId -or
        $Locator -isnot [string] -or $Locator -cnotmatch '\A[a-f0-9]{7,12}\z' -or
        $Id -isnot [string] -or $Id -cnotmatch '\A[a-f0-9]{64}\z' -or
        -not $Id.StartsWith($Locator, [StringComparison]::Ordinal)) {
        throw "Invalid toolchain release identity: $ReleaseRoot"
    }
    $Root = Assert-OnzoaPathInsideRoot -Path (Join-Path $Context.PayloadRoot $Locator) `
        -Root $Context.OnzoaRoot -Activity 'reading a toolchain payload'
    $Payload = Read-OnzoaPayloadManifest $Root $Contract.PlatformTargetId $Id

    # Rebuild the domain receipt for the existing recipe and file validators.
    if ($null -ne $Manifest.metadata.PSObject.Properties['inventory'] -or
        $null -ne $Manifest.metadata.PSObject.Properties['criticalFiles']) {
        throw 'Tool metadata must not duplicate the payload inventory or critical files.'
    }
    $Record = $Manifest.metadata.PSObject.Copy()
    $Record | Add-Member -NotePropertyName inventory -NotePropertyValue $Payload.inventory
    $Entries = @{}
    if ($Manifest.criticalFiles -isnot [array]) { throw 'Expected criticalFiles array.' }
    $Files = foreach ($File in $Manifest.criticalFiles) {
        Assert-OnzoaObjectFields $File @('path','length','sha256') 'Critical file'
        if ($File.path -isnot [string] -or $File.path.Contains('\') -or
            $File.sha256 -isnot [string] -or
            ($File.length -isnot [long] -and $File.length -isnot [int])) {
            throw 'Invalid critical file.'
        }
        if ($File.path.EndsWith('.exe', [StringComparison]::Ordinal)) {
            $Entries.Add([IO.Path]::GetFileName($File.path), $File.path)
        }
        [pscustomobject]@{
            path = $File.path.Replace('/', '\')
            length = $File.length
            sha256 = $File.sha256
            kind = 'file'
            target = ''
        }
    }
    Assert-OnzoaObjectFields $Manifest.executables @($Entries.Keys) 'Toolchain executables'
    foreach ($Entry in $Entries.Keys) {
        if ($Manifest.executables.$Entry -isnot [string] -or
            $Manifest.executables.$Entry -cne $Entries[$Entry]) {
            throw "Invalid executable binding: $Entry"
        }
    }
    $Record | Add-Member -NotePropertyName criticalFiles -NotePropertyValue @($Files)
    Assert-OnzoaToolchainRecord $Name $Record $Contract $Root $Context.PayloadRoot -Full:$Full
    return [pscustomobject]@{
        Root = $ReleaseRoot
        PayloadRoot = $Root
        Manifest = $Manifest
    }
}
