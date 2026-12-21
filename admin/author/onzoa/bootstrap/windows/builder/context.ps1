Set-StrictMode -Version 2.0

. (Join-Path $PSScriptRoot 'foundation.ps1')
. (Join-Path $PSScriptRoot 'filesystem.ps1')

function New-OnzoaWindowsBootstrapContext {
    param(
        [Parameter(Mandatory = $true)]
        [string]$DataRepo
    )

    Assert-OnzoaWindowsX64
    $DataRepo = Assert-OnzoaControlledRoot `
        -Root $DataRepo `
        -Description 'DataRepo'
    [void][IO.Directory]::CreateDirectory($DataRepo)
    [void](Assert-OnzoaControlledRoot `
        -Root $DataRepo `
        -Description 'DataRepo')

    $Roots = [ordered]@{
        BootstrapReleaseRoot = 'windows.release'
        BuildRoot = 'windows.build'
        StageRoot = 'windows.stage'
        CacheRoot = 'windows.cache'
        LockRoot = 'windows.locks'
        LogRoot = 'windows.logs'
    }
    foreach ($Name in @($Roots.Keys)) {
        $Roots[$Name] = Assert-OnzoaPathInsideRoot `
            -Path (Join-Path $DataRepo $Roots[$Name]) `
            -Root $DataRepo `
            -Activity "using Windows Bootstrap $Name"
        if ([IO.Directory]::Exists($Roots[$Name])) {
            [void](Assert-OnzoaControlledRoot `
                -Root $Roots[$Name] `
                -Description $Name)
        } elseif (Test-OnzoaPathExists -Path $Roots[$Name]) {
            throw "$Name must be a regular directory: $($Roots[$Name])"
        }
    }

    $OnzoaRoot = Split-Path -Path $DataRepo -Parent
    $ToolsRoot = Assert-OnzoaPathInsideRoot `
        -Path (Join-Path $OnzoaRoot 'admin\tools') `
        -Root $OnzoaRoot -Activity 'locating the Tool Library'
    return [pscustomobject][ordered]@{
        OnzoaRoot = $OnzoaRoot
        DataRepo = $DataRepo
        BootstrapReleaseRoot = $Roots.BootstrapReleaseRoot
        BuildRoot = $Roots.BuildRoot
        ToolsRoot = $ToolsRoot
        PayloadRoot = Join-Path $ToolsRoot '_'
        StageRoot = $Roots.StageRoot
        CacheRoot = $Roots.CacheRoot
        LockRoot = $Roots.LockRoot
        LogRoot = $Roots.LogRoot
        RustupStageRoot = Join-Path $Roots.StageRoot 'rustup'
        CargoHome = Join-Path $Roots.CacheRoot 'cargo'
        DownloadRoot = Join-Path $Roots.CacheRoot 'downloads'
    }
}
