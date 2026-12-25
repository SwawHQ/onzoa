[CmdletBinding()]
param([string]$DataRepo = '')

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 2.0

function Assert-ToolchainConcurrencyTest {
    param([bool]$Condition, [string]$Message)

    if (-not $Condition) {
        throw "Toolchain concurrency test failed: $Message"
    }
}

$WindowsRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$RepositoryRoot = & (Join-Path $WindowsRoot 'root.ps1')
. (Join-Path $WindowsRoot 'builder\context.ps1')
. (Join-Path $WindowsRoot 'builder\contract.ps1')
$ToolchainRoot = & (Join-Path $WindowsRoot 'toolchain-root.ps1')
. (Join-Path $ToolchainRoot '_\lifecycle.ps1')
. (Join-Path $PSScriptRoot 'paths.ps1')

$DataRepo = Resolve-OnzoaWindowsTestDataRepo `
    -DataRepo $DataRepo `
    -RepositoryRoot $RepositoryRoot
$MakePath = Join-Path $ToolchainRoot '_make\_\main.ps1'
$Jobs = @(1..2 | ForEach-Object {
    Start-Job -ScriptBlock {
        param($ScriptPath)

        $Output = @(& pwsh `
            -NoLogo `
            -NoProfile `
            -File $ScriptPath `
            2>&1)
        [pscustomobject]@{
            ExitCode = $LASTEXITCODE
            Output = [string]::Join("`n", [string[]]$Output)
        }
    } -ArgumentList $MakePath
})
try {
    [void](Wait-Job -Job $Jobs -Timeout 1800)
    $Results = @($Jobs | Receive-Job -ErrorAction Stop)
    Assert-ToolchainConcurrencyTest `
        -Condition (
            $Results.Count -eq 2 -and
            @($Results | Where-Object { $_.ExitCode -ne 0 }).Count -eq 0
        ) `
        -Message (
            'concurrent _make process failed: ' +
            [string]::Join(' | ', [string[]]@($Results.Output))
        )

    $Context = New-OnzoaWindowsBootstrapContext -DataRepo $DataRepo
    $Contract = Read-OnzoaWindowsBootstrapContract `
        -Path (Join-Path $WindowsRoot 'contract.json')
    $Installed = Get-OnzoaBootstrapToolchain $Context $Contract -ReadOnly
    foreach ($Release in @($Installed.Rust, $Installed.Msvc)) {
        $MatchingRoots = @(Get-ChildItem -LiteralPath $Context.PayloadRoot -Directory -Force |
            Where-Object {
                $_.Name -cmatch '^[a-f0-9]{7,12}$' -and
                    $Release.Manifest.payload.payloadId.StartsWith($_.Name, [StringComparison]::Ordinal) -and
                    (Get-OnzoaPayloadLocatorIdentity $_.FullName $Context $Contract.PlatformTargetId) -ceq
                        $Release.Manifest.payload.payloadId
            })
        Assert-ToolchainConcurrencyTest ($MatchingRoots.Count -eq 1) 'duplicate payload'
    }

    Write-Host '[PASS] Windows Bootstrap concurrent toolchain _make' `
        -ForegroundColor Green
} finally {
    $Jobs | Remove-Job -Force -ErrorAction SilentlyContinue
}
