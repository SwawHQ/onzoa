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
    if ($Toolchain) { $Fields += 'metadata' }
    Assert-OnzoaObjectFields $Manifest $Fields 'Tool Release manifest'
    Assert-OnzoaFileInventorySummary $Manifest.inventory 'Tool Release inventory'
    if ($Manifest.tool -isnot [string] -or $Manifest.version -isnot [string] -or
        $Manifest.platformTargetId -isnot [string]) {
        throw "Invalid Tool Release manifest: $Path"
    }
    return $Manifest
}

function Get-OnzoaToolchainId {
    param([ValidateSet('rust','msvc')][string]$Name)

    if ($Name -ceq 'msvc') { return '_/msvc_x64' }
    return 'onzoa/toolchain/rust'
}

function Get-OnzoaToolchainRelativePath {
    param($Contract, [ValidateSet('rust','msvc')][string]$Name)

    $Id = Get-OnzoaToolchainId $Name
    $Root = $Id.Replace('/', '\')
    if (-not $Id.StartsWith('_/')) {
        $Root = Join-Path $Root $Contract.PlatformTargetId
    }
    return Join-Path $Root $Contract.($Name + 'ReleaseVersion')
}

function Get-OnzoaToolchainReleasePath {
    param($Context, $Contract, [ValidateSet('rust','msvc')][string]$Name)

    $Relative = Get-OnzoaToolchainRelativePath $Contract $Name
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
    param($Contract, $Name, $Record)

    $Metadata = [ordered]@{}
    foreach ($Property in $Record.PSObject.Properties) {
        if ($Property.Name -cne 'inventory') {
            $Metadata[$Property.Name] = $Property.Value
        }
    }
    return [ordered]@{
        schema = $script:OnzoaToolSchema
        tool = Get-OnzoaToolchainId $Name
        version = $Contract.($Name + 'ReleaseVersion')
        platformTargetId = $Contract.PlatformTargetId
        inventory = $Record.inventory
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

    $ReleaseRoot = Assert-OnzoaPathInsideRoot -Path $ReleaseRoot `
        -Root $Context.OnzoaRoot -Activity 'reading the toolchain release'
    [void](Assert-OnzoaControlledRoot -Root $ReleaseRoot -Description 'Tool Release')
    $Path = Join-Path $ReleaseRoot 'onzoa.tool.json'
    [void](Assert-OnzoaRegularFile -Path $Path -Description 'Tool Release manifest' -MaximumBytes 1MB)
    $Manifest = Read-OnzoaToolManifest -Path $Path -Toolchain
    if ($Manifest.tool -cne (Get-OnzoaToolchainId $Name) -or
        $Manifest.version -cne $Contract.($Name + 'ReleaseVersion') -or
        $Manifest.platformTargetId -cne $Contract.PlatformTargetId) {
        throw "Invalid toolchain release identity: $ReleaseRoot"
    }

    # Rebuild the domain receipt for the existing recipe and file validators.
    if ($null -ne $Manifest.metadata.PSObject.Properties['inventory']) {
        throw 'Tool metadata must not duplicate the inventory.'
    }
    $Record = $Manifest.metadata.PSObject.Copy()
    $Record | Add-Member -NotePropertyName inventory -NotePropertyValue $Manifest.inventory
    Assert-OnzoaToolchainRecord $Name $Record $Contract $ReleaseRoot $Context.OnzoaRoot -Full:$Full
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
        Manifest = $Manifest
    }
}
