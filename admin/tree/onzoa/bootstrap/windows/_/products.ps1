Set-StrictMode -Version 2.0

. (Join-Path $PSScriptRoot 'builder\context.ps1')
. (Join-Path $PSScriptRoot 'builder\process.ps1')
. (Join-Path $PSScriptRoot 'builder\path-budget.ps1')
. (Join-Path $PSScriptRoot 'builder\build\candidate.ps1')
. (Join-Path $PSScriptRoot 'builder\build\cargo.ps1')
. (Join-Path $PSScriptRoot 'builder\build\rust.ps1')

# Keep the startup set explicit. Candidate order must match publication order.
function Get-OnzoaWindowsBuildScripts {
    param([ValidateSet('tools', 'host', 'user', 'all')][string]$Group = 'all')

    $Core = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\..\..\core'))
    if ($Group -in 'tools', 'all') {
        Join-Path $Core '_\tools\templates\helloworld\windows\build.ps1'
        Join-Path $Core 'dev\_make\_\windows\build.ps1'
        Join-Path $Core 'admin\_make\_\windows\build.ps1'
    }
    if ($Group -in 'host', 'all') {
        Join-Path $Core 'host\_make\_\windows\build.ps1'
    }
    if ($Group -in 'user', 'all') {
        Join-Path $Core 'user\_make\_\windows\build.ps1'
    }
}

function Get-OnzoaWindowsProductContracts {
    param(
        [Parameter(Mandatory = $true)][string]$PlatformTargetId,
        [string]$Group = 'all'
    )

    foreach ($ScriptPath in Get-OnzoaWindowsBuildScripts -Group $Group) {
        & $ScriptPath -PlatformTargetId $PlatformTargetId -ContractOnly
    }
}

function Invoke-OnzoaWindowsProductBuild {
    param(
        [Parameter(Mandatory = $true)][string]$ScriptPath,
        [Parameter(Mandatory = $true)][string]$PlatformTargetId,
        [Parameter(Mandatory = $true)]$Context,
        [Parameter(Mandatory = $true)]$Plan,
        [IO.FileStream]$CandidateLifecycleLock = $null
    )

    $Build = @{
        Context = $Context
        Plan = $Plan
        CandidateLifecycleLock = $CandidateLifecycleLock
    }
    # Share the builder script scope (path budgets and candidate identity).
    $Result = @(. $ScriptPath -PlatformTargetId $PlatformTargetId -Build $Build)
    if ($Result.Count -ne 1 -or [string]::IsNullOrWhiteSpace($Result[0])) {
        throw "Expected one immutable candidate root from $ScriptPath."
    }
    return $Result[0]
}

function New-OnzoaWindowsCandidates {
    param(
        [Parameter(Mandatory = $true)][string]$PlatformTargetId,
        [Parameter(Mandatory = $true)]$Context,
        [Parameter(Mandatory = $true)]$Plan,
        [IO.FileStream]$CandidateLifecycleLock = $null
    )

    $Tools = foreach ($ScriptPath in Get-OnzoaWindowsBuildScripts -Group tools) {
        Invoke-OnzoaWindowsProductBuild -ScriptPath $ScriptPath @PSBoundParameters
    }
    return @{
        ToolsCandidateRoots = [string[]]$Tools
        HostCandidateRoot = Invoke-OnzoaWindowsProductBuild @PSBoundParameters `
            -ScriptPath (Get-OnzoaWindowsBuildScripts -Group host)
        UserCliCandidateRoot = Invoke-OnzoaWindowsProductBuild @PSBoundParameters `
            -ScriptPath (Get-OnzoaWindowsBuildScripts -Group user)
    }
}
