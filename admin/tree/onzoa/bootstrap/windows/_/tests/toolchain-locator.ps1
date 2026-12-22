[CmdletBinding()]
param([string]$DataRepo = '')

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 2.0

function Assert-ToolchainLocatorTest {
    param([bool]$Condition, [string]$Message)

    if (-not $Condition) {
        throw "Toolchain locator test failed: $Message"
    }
}

function Write-ToolchainLocatorIdentity {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)][string]$PayloadId
    )

    [void][IO.Directory]::CreateDirectory($Path)
    [IO.File]::WriteAllText(
        (Join-Path $Path 'onzoa.payload.json'),
        (ConvertTo-OnzoaJsonText -Value ([ordered]@{
            payloadId = $PayloadId
        })),
        [Text.UTF8Encoding]::new($false)
    )
}

$WindowsRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$RepositoryRoot = & (Join-Path $WindowsRoot 'root.ps1')
. (Join-Path $WindowsRoot 'builder\context.ps1')
$ToolchainRoot = & (Join-Path $WindowsRoot 'toolchain-root.ps1')
. (Join-Path $ToolchainRoot '_\lifecycle.ps1')
. (Join-Path $PSScriptRoot 'paths.ps1')

$DataRepo = Resolve-OnzoaWindowsTestDataRepo `
    -DataRepo $DataRepo `
    -RepositoryRoot $RepositoryRoot
$TestRoot = New-OnzoaWindowsTestRunRoot -DataRepo $DataRepo
try {
    $Context = New-OnzoaWindowsBootstrapContext -DataRepo (Join-Path $TestRoot 'data.repo')

    $PayloadId = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa'
    $Selection = Get-OnzoaPayloadSelection `
        -Context $Context `
        -PayloadId $PayloadId
    Assert-ToolchainLocatorTest `
        -Condition ([string]$Selection.Locator -ceq 'aaaaaaa') `
        -Message 'an empty store did not choose seven hexadecimal characters'

    $CollidingId = 'aaaaaaab00000000000000000000000000000000000000000000000000000000'
    Write-ToolchainLocatorIdentity `
        -Path (Join-Path $Context.PayloadRoot 'aaaaaaa') `
        -PayloadId $CollidingId
    $Selection = Get-OnzoaPayloadSelection `
        -Context $Context `
        -PayloadId $PayloadId
    Assert-ToolchainLocatorTest `
        -Condition ([string]$Selection.Locator -ceq 'aaaaaaaa') `
        -Message 'a complete-ID collision did not grow the locator'

    Write-ToolchainLocatorIdentity `
        -Path ([string]$Selection.Path) `
        -PayloadId $PayloadId
    Remove-OnzoaControlledPathWithRetry `
        -Path (Join-Path $Context.PayloadRoot 'aaaaaaa') `
        -ControlledRoot $Context.OnzoaRoot `
        -Activity 'preparing locator reuse coverage'
    $Reused = Get-OnzoaPayloadSelection `
        -Context $Context `
        -PayloadId $PayloadId
    Assert-ToolchainLocatorTest `
        -Condition ([string]$Reused.Locator -ceq 'aaaaaaaa') `
        -Message 'an existing complete identity was not reused'

    $MalformedId = 'cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc'
    $MalformedRoot = Join-Path $Context.PayloadRoot 'ccccccc'
    [void][IO.Directory]::CreateDirectory($MalformedRoot)
    [IO.File]::WriteAllText(
        (Join-Path $MalformedRoot 'onzoa.payload.json'),
        '{}',
        [Text.UTF8Encoding]::new($false)
    )
    $MalformedRejected = $false
    try {
        [void](Get-OnzoaPayloadSelection `
            -Context $Context `
            -PayloadId $MalformedId)
    } catch {
        $MalformedRejected = $_.Exception.Message -like (
            'Bootstrap toolchain locator has no valid complete identity*'
        )
    }
    Assert-ToolchainLocatorTest `
        -Condition $MalformedRejected `
        -Message 'malformed locator metadata was treated as an available slot'

    $ExhaustedId = 'dddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddd'
    for ($Length = 7; $Length -le 12; $Length++) {
        $Locator = $ExhaustedId.Substring(0, $Length)
        $OtherId = $Locator + 'e' + ('0' * (63 - $Length))
        Write-ToolchainLocatorIdentity `
            -Path (Join-Path $Context.PayloadRoot $Locator) `
            -PayloadId $OtherId
    }
    $ExhaustionRejected = $false
    try {
        [void](Get-OnzoaPayloadSelection `
            -Context $Context `
            -PayloadId $ExhaustedId)
    } catch {
        $ExhaustionRejected = $_.Exception.Message -like (
            'Bootstrap toolchain locator collision exhausted prefixes 7 through 12*'
        )
    }
    Assert-ToolchainLocatorTest `
        -Condition $ExhaustionRejected `
        -Message 'locator selection exceeded its 12-character bound'

    Write-Host '[PASS] Windows Bootstrap toolchain locator' `
        -ForegroundColor Green
} finally {
    if ([IO.Directory]::Exists($TestRoot)) {
        [IO.Directory]::Delete($TestRoot, $true)
    }
}
